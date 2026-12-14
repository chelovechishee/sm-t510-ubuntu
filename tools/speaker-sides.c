// SPDX-License-Identifier: GPL-2.0-only
/*
 * speaker-sides: the speakers' left and right follow the screen's turn.
 *
 * /usr/libexec/t510/speaker-sides, run by the user unit
 * t510-speaker-sides.service in the desktop session.
 *
 * The two speakers are fixed in the case, so on a screen turned half way
 * round (and in one landscape) the left one plays on the right. Xfce's
 * t510-rotate wrote the channel order into the sink's configuration and
 * restarted PipeWire; under GNOME the screen turns live (mutter: the
 * extension's rotate button and tile, or Auto Rotate), and so does this.
 *
 * Events only, nothing polled:
 * - mutter's DisplayConfig MonitorsChanged on the session bus (and its
 *   name's new owner, a new Shell): the built-in panel's transform, from
 *   GetCurrentState;
 * - /run/t510-audio/output, written by t510-audio ("speakers" or
 *   "headphones"): headphones keep their order whatever the screen does
 *   (the speakers and the headphones share the sink, RDMA0), by inotify;
 * - the sink is set when this starts, which it does again with PipeWire
 *   (PartOf=pipewire.service: a new PipeWire makes the sink with the
 *   configuration's order).
 *
 * The swap: the ALSA sink's "audio.position" (one of its Props params)
 * names the hardware channels, and the adapter's converter maps every
 * stream onto them by name, so [ FR FL ] sends a stream's left to the
 * second channel. A new order takes effect when the sink opens the PCM
 * again: a Suspend does that at once (a moment's gap if something plays;
 * idle, nothing happens). The adapter's ports and the streams' links stay.
 * pw-cli does the two steps: they are rare, and a PipeWire client of our
 * own would cost more than it saves.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/epoll.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#include <systemd/sd-bus.h>
#include <systemd/sd-event.h>

extern char **environ;

#define NODE "t510-output"
#define RUN_DIR "/run"
#define OUTPUT_DIR "/run/t510-audio"
#define OUTPUT_NAME "output"
#define OUTPUT_STATE OUTPUT_DIR "/" OUTPUT_NAME

#define DC_NAME "org.gnome.Mutter.DisplayConfig"
#define DC_PATH "/org/gnome/Mutter/DisplayConfig"

/*
 * mutter's transform (quarter turns of the picture, counter-clockwise; the
 * flipped ones 4-7 as their turn) -> the speakers' channels in hardware
 * order. Verified under Xfce in landscape with the picture turned to the
 * left (transform 1); upright the same, the other two swapped
 * (t510-rotate's table, 0.7.0 to 0.15.0).
 */
static const char *const SIDES[4] = { "FL FR", "FL FR", "FR FL", "FR FL" };
/* the configuration's order (t510-audio.conf), the headphones' */
#define UNSWAPPED "FL FR"

/* at a start the sink may not be there yet (PipeWire still loading, or
 * ABOX off: then it never comes, and the next event tries again) */
#define START_TRIES 20
#define START_INTERVAL_US 500000

static unsigned transform;
static bool headphones;
static int tries;
static sd_bus *bus;
static int ino = -1;
static int run_wd = -1, out_wd = -1;

#define log(...) fprintf(stderr, "speaker-sides: " __VA_ARGS__)

/* pw-cli ARGS, its output (stdout and stderr) into buf; false if it could
 * not run */
static bool pw_cli(char *buf, size_t size, const char *const *args)
{
	const char *argv[8] = { "pw-cli" };
	posix_spawn_file_actions_t fa;
	size_t len = 0;
	int p[2], st;
	pid_t pid;
	ssize_t n;

	for (int i = 0; args[i] && i < 6; i++)
		argv[i + 1] = args[i];
	if (pipe2(p, O_CLOEXEC) < 0)
		return false;
	posix_spawn_file_actions_init(&fa);
	posix_spawn_file_actions_adddup2(&fa, p[1], 1);
	posix_spawn_file_actions_adddup2(&fa, p[1], 2);
	int r = posix_spawnp(&pid, "pw-cli", &fa, NULL, (char **)argv, environ);
	posix_spawn_file_actions_destroy(&fa);
	close(p[1]);
	if (r) {
		close(p[0]);
		log("pw-cli: %s\n", strerror(r));
		return false;
	}
	while ((n = read(p[0], buf + len, size - 1 - len)) > 0 ||
	       (n < 0 && errno == EINTR))
		if (n > 0 && (len += n) == size - 1)
			break;
	buf[len] = 0;
	/* the rest, if any, unread: pw-cli gets EPIPE and ends */
	close(p[0]);
	while (waitpid(pid, &st, 0) < 0 && errno == EINTR)
		;
	return true;
}

/* the sink's order now into have ("FL FR"); false without the sink */
static bool sink_order(char *have, size_t size)
{
	static char out[65536];
	const char *args[] = { "e", NODE, "Props", NULL };
	const char *key = "String \"audio.position\"";
	char *s, *v, *end;
	size_t len = 0;

	if (!pw_cli(out, sizeof(out), args) || !(s = strstr(out, key)))
		return false;
	/* the next line: String "[ FL, FR ]" */
	if (!(v = strstr(s + strlen(key), "String \"")))
		return false;
	v += strlen("String \"");
	if (!(end = strchr(v, '"')))
		return false;
	for (; v < end && len + 1 < size; v++) {
		if (*v == '[' || *v == ']' || *v == ',' || *v == ' ') {
			if (len && have[len - 1] != ' ')
				have[len++] = ' ';
		} else {
			have[len++] = *v;
		}
	}
	while (len && have[len - 1] == ' ')
		len--;
	have[len] = 0;
	return true;
}

/* the order wanted now on the sink; false without the sink */
static bool apply(void)
{
	const char *want = headphones ? UNSWAPPED : SIDES[transform];
	char have[64], param[96], out[4096];

	if (!sink_order(have, sizeof(have)))
		return false;
	if (!strcmp(have, want))
		return true;
	snprintf(param, sizeof(param), "{ \"params\": [ \"audio.position\", \"[ %s ]\" ] }", want);
	const char *set[] = { "s", NODE, "Props", param, NULL };
	const char *suspend[] = { "c", NODE, "Suspend", "{ \"type\": \"Spa:Pod:Object:Command:Node\" }", NULL };
	pw_cli(out, sizeof(out), set);
	pw_cli(out, sizeof(out), suspend);
	log("%s (screen %u, %s)\n", want, transform * 90, headphones ? "headphones" : "speakers");
	return true;
}

static int wait_for_sink(sd_event_source *s, uint64_t usec, void *data)
{
	if (apply())
		return 0;
	if (++tries >= START_TRIES) {
		log("no " NODE ": waiting for the screen or the jack to change\n");
		return 0;
	}
	if (sd_event_source_set_time_relative(s, START_INTERVAL_US) >= 0)
		sd_event_source_set_enabled(s, SD_EVENT_ONESHOT);
	return 0;
}

/* --- the screen ---------------------------------------------------------- */

static int got_state(sd_bus_message *m, void *data, sd_bus_error *err)
{
	char builtin[8][64];
	int nbuiltin = 0, r;
	const char *c;
	uint32_t serial;

	if (sd_bus_message_is_method_error(m, NULL)) {
		log("GetCurrentState: %s\n", sd_bus_message_get_error(m)->message);
		return 0;
	}
	if ((r = sd_bus_message_read(m, "u", &serial)) < 0)
		goto bad;
	/* monitors: ((connector, vendor, product, serial), modes, props) */
	if ((r = sd_bus_message_enter_container(m, 'a', "((ssss)a(siiddada{sv})a{sv})")) < 0)
		goto bad;
	while ((r = sd_bus_message_enter_container(m, 'r', "(ssss)a(siiddada{sv})a{sv}")) > 0) {
		if ((r = sd_bus_message_read(m, "(ssss)", &c, NULL, NULL, NULL)) < 0 ||
		    (r = sd_bus_message_skip(m, "a(siiddada{sv})")) < 0 ||
		    (r = sd_bus_message_enter_container(m, 'a', "{sv}")) < 0)
			goto bad;
		char connector[64];
		snprintf(connector, sizeof(connector), "%s", c);
		while ((r = sd_bus_message_enter_container(m, 'e', "sv")) > 0) {
			const char *key;
			int b = 0;

			if ((r = sd_bus_message_read(m, "s", &key)) < 0)
				goto bad;
			if (!strcmp(key, "is-builtin")) {
				if ((r = sd_bus_message_read(m, "v", "b", &b)) < 0)
					goto bad;
				if (b && nbuiltin < 8)
					snprintf(builtin[nbuiltin++], 64, "%s", connector);
			} else if ((r = sd_bus_message_skip(m, "v")) < 0) {
				goto bad;
			}
			if ((r = sd_bus_message_exit_container(m)) < 0)
				goto bad;
		}
		if (r < 0 || (r = sd_bus_message_exit_container(m)) < 0 ||
		    (r = sd_bus_message_exit_container(m)) < 0)
			goto bad;
	}
	if (r < 0 || (r = sd_bus_message_exit_container(m)) < 0)
		goto bad;
	/* logical monitors: (x, y, scale, transform, primary, monitors, props) */
	if ((r = sd_bus_message_enter_container(m, 'a', "(iiduba(ssss)a{sv})")) < 0)
		goto bad;
	while ((r = sd_bus_message_enter_container(m, 'r', "iiduba(ssss)a{sv}")) > 0) {
		uint32_t t;
		bool ours = !nbuiltin;

		if ((r = sd_bus_message_read(m, "iidub", NULL, NULL, NULL, &t, NULL)) < 0 ||
		    (r = sd_bus_message_enter_container(m, 'a', "(ssss)")) < 0)
			goto bad;
		while ((r = sd_bus_message_read(m, "(ssss)", &c, NULL, NULL, NULL)) > 0)
			for (int i = 0; i < nbuiltin; i++)
				ours |= !strcmp(c, builtin[i]);
		if (r < 0 || (r = sd_bus_message_exit_container(m)) < 0 ||
		    (r = sd_bus_message_skip(m, "a{sv}")) < 0 ||
		    (r = sd_bus_message_exit_container(m)) < 0)
			goto bad;
		if (ours) {
			if (t % 4 != transform) {
				transform = t % 4;
				apply();
			}
			return 0;
		}
	}
	if (r >= 0)
		return 0;
bad:
	log("GetCurrentState: %s\n", strerror(-r));
	return 0;
}

static int ask_state(void)
{
	return sd_bus_call_method_async(bus, NULL, DC_NAME, DC_PATH, DC_NAME, "GetCurrentState",
					got_state, NULL, NULL);
}

static int monitors_changed(sd_bus_message *m, void *data, sd_bus_error *err)
{
	ask_state();
	return 0;
}

static int name_owner_changed(sd_bus_message *m, void *data, sd_bus_error *err)
{
	const char *name, *old, *new;

	if (sd_bus_message_read(m, "sss", &name, &old, &new) >= 0 && *new)
		ask_state();
	return 0;
}

/* --- the jack ------------------------------------------------------------ */

static void read_output(void)
{
	char buf[32] = "";
	FILE *f = fopen(OUTPUT_STATE, "re");

	if (f) {
		if (!fgets(buf, sizeof(buf), f))
			buf[0] = 0;
		fclose(f);
	}
	/* no t510-audio: the speakers */
	headphones = !strncmp(buf, "headphones", 10);
}

static void watch_output_dir(void)
{
	out_wd = inotify_add_watch(ino, OUTPUT_DIR,
				   IN_CLOSE_WRITE | IN_MOVED_TO | IN_DELETE | IN_DELETE_SELF | IN_ONLYDIR);
	if (out_wd >= 0 && run_wd >= 0) {
		inotify_rm_watch(ino, run_wd);
		run_wd = -1;
	} else if (out_wd < 0 && run_wd < 0) {
		/* t510-audio has not made it yet: wait for it in /run */
		run_wd = inotify_add_watch(ino, RUN_DIR, IN_CREATE | IN_MOVED_TO | IN_ONLYDIR);
	}
}

static int inotify_event(sd_event_source *s, int fd, uint32_t revents, void *data)
{
	char buf[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
	bool changed = false, dir = false;
	ssize_t n;

	while ((n = read(fd, buf, sizeof(buf))) > 0) {
		for (char *p = buf; p < buf + n;) {
			struct inotify_event *e = (struct inotify_event *)p;

			if (e->wd == run_wd && e->len && !strcmp(e->name, "t510-audio"))
				dir = true;
			if (e->wd == out_wd && (e->mask & (IN_DELETE_SELF | IN_IGNORED)))
				out_wd = -1, dir = true;
			if (e->wd == out_wd && e->len && !strcmp(e->name, OUTPUT_NAME))
				changed = true;
			p += sizeof(*e) + e->len;
		}
	}
	if (dir) {
		if (out_wd < 0)
			watch_output_dir();
		changed = true;
	}
	if (changed) {
		bool before = headphones;

		read_output();
		if (headphones != before)
			apply();
	}
	return 0;
}

int main(int argc, char **argv)
{
	sd_event *ev;
	sd_event_source *timer;
	int r;

	if (argc > 1) {
		fprintf(stderr, "usage: %s (t510-speaker-sides.service runs it)\n", argv[0]);
		return 2;
	}
	if ((r = sd_event_default(&ev)) < 0 || (r = sd_bus_open_user(&bus)) < 0 ||
	    (r = sd_bus_attach_event(bus, ev, 0)) < 0)
		goto fail;
	if ((r = sd_bus_match_signal_async(bus, NULL, DC_NAME, DC_PATH, DC_NAME, "MonitorsChanged",
					   monitors_changed, NULL, NULL)) < 0 ||
	    (r = sd_bus_add_match_async(bus, NULL,
					"type='signal',sender='org.freedesktop.DBus',"
					"interface='org.freedesktop.DBus',member='NameOwnerChanged',"
					"arg0='" DC_NAME "'", name_owner_changed, NULL, NULL)) < 0)
		goto fail;

	if ((ino = inotify_init1(IN_NONBLOCK | IN_CLOEXEC)) < 0) {
		r = -errno;
		goto fail;
	}
	watch_output_dir();
	if ((r = sd_event_add_io(ev, NULL, ino, EPOLLIN, inotify_event, NULL)) < 0)
		goto fail;
	read_output();

	/* the sink as the session starts: the screen's turn follows from
	 * GetCurrentState (it may come before or after the sink) */
	ask_state();
	if (!apply() &&
	    (r = sd_event_add_time_relative(ev, &timer, CLOCK_MONOTONIC, START_INTERVAL_US, 0,
					    wait_for_sink, NULL)) < 0)
		goto fail;

	r = sd_event_loop(ev);
	if (r >= 0)
		return 0;
fail:
	log("%s\n", strerror(-r));
	return 1;
}
