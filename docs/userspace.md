# Workarounds in userspace (package `t510-support`: `overlay/`)

| Problem | Solution |
|---|---|
| SCSC Wi-Fi looks for its firmware only when `/system` exists | an empty `/system`; the firmware is `/vendor/etc/wifi` on the Android VENDOR partition (p26), mounted read-only |
| the PC must know the tablet's USB network again on every boot | RNDIS with fixed MAC addresses (`usb-gadget.sh`); `install.sh` and the rescue mode use the same |
| a charger turned the tablet on into the system (S-Boot's charging mode was ignored), and a shutdown on a charger came straight back up | the charging screen of the initramfs (`t510-charger`, mainline/README.md "The charging screen"); `/usr/lib/systemd/system-shutdown/t510-charging` restarts into it when the tablet is shut down on a charger |
| a PC without a system needs an installer, and there is no flash drive | `t510-usb-disk`: the tablet shows an ISO or a disk image to the PC as a USB disk (a second gadget in place of the network one); sleep is inhibited meanwhile |
| power key | the Shell's (`a13-phone@a13`, `powerKey.js`: lock and screen off, held for the power menu); logind ignores it (`50-t510-powerkey.conf`) |
| asleep, Bluetooth page-scanned all night with nothing connected (1–3 mA, and the WLBT's Bluetooth service kept running) | `/usr/lib/systemd/system-sleep/t510-bluetooth` turns the adapter off before a sleep when no device is connected (`bluetoothctl`), and on again at resume; an adapter that was off stays off |
| ABOX and ACPM ask for their firmware before the root file system is mounted, and it may not be built into the kernel (Samsung's code) | the drivers defer their probe; `/lib/firmware/calliope_*.bin` are links to the stock files in `/vendor/firmware`; after `/vendor` is mounted `t510-firmware.service` re-probes the drivers; the ACPM plugin comes from the installer or from `t510-firmware-fetch.service` |
| WirePlumber tries every ABOX PCM → the DSP firmware crashes | no automatic card setup (`wireplumber.conf.d/51-t510.conf`), PipeWire gets a fixed sink and source |
| audio routing (speakers/headphones/microphones) | `t510-audio.service`: setup from `mixer_paths.xml` + switching on the jack |
| Ubuntu's login message is about a server (help links, "minimized", ESM) and warns about the Android partitions' fsck; sshd adds its own "Last login" | `t510-greeting` from `/etc/profile.d` for login shells (the console, ssh, and Ptyxis: `t510-desktop` makes its profiles' `login-shell` true by default); Ubuntu's `/etc/update-motd.d` scripts are diverted to `*.distrib` (run-parts skips them), `PrintLastLog no` |
| 2 GB of RAM | 2 GB of zstd swap in zram (`zram-manual.service`; before kernel #59 zstd was not built for zram and lzo-rle was used silently), MGLRU, `vm.swappiness=100`, `page-cluster=0` (`60-t510-zram.conf`) |
| when memory ran out the OOM killer took dbus/pipewire, not the game: user services have `oom_score_adj` 200, applications 0, and GPU buffers hardly show in RSS | `user@.service` and dbus/pipewire/wireplumber at −100 (`user@.service.d/50-t510-oom.conf`, `/usr/lib/systemd/user/*.service.d/50-t510-oom.conf`) |
| desktop Ubuntu services of no use here (modem, snapd, apport, fwupd…) | `scripts/trim-services.sh` turns them off (the packages stay), journal ≤ 100 MB; printing and scanning (CUPS, cups-browsed, avahi) stay: a network printer is found and added by itself (driverless IPP), scanners through sane-airscan (eSCL) |
| the first boot (machine-id `uninitialized`) applies systemd's presets, and Ubuntu's enable everything | the image builds write `/etc/systemd/system-preset/80-t510-image.preset`: every unit off in the image stays off |
| the image's account comes from cloud-init (the installer's seed) in the first start, GNOME needs it with its session and automatic login before GDM starts, and GNOME takes its input sources from its own settings, not `/etc/default/keyboard` | `t510-login-setup.service` (image only, `image/`): after cloud-init's network and config stages, before the display manager, once the one account has a password: `t510-desktop gnome` and the seed's layouts as the default input sources (`95-t510-layouts.gschema.override`); once (`/var/lib/t510/login-setup`) |
| the image is English, its language chosen in the seed: Ubuntu's translations are in language packs, which need the network | `a13-lang-pack` (image only, the phone port's, with Ubuntu's `language-pack-LL` and `language-pack-gnome-LL`): at boot, when the system's or an account's language changes, and when a network comes up; `a13-first-update` lets it go first. `/etc/default/locale` is a link to `/etc/locale.conf` in the image, so cloud-init's `update-locale` and systemd read one file |
| fixes come from the apt repository, an image only with large versions: a new install would start with the image's packages | `a13-first-update` (`t510-updates`, the phone port's, 1.0.0; `t510-update.service` before): the first time online, the updates of ours and Ubuntu's security ones, once; then unattended-upgrades on the charger |
| `resize2fs` on the mounted root: "Device or resource busy" (the kernel has `CONFIG_BLK_DEV_WRITE_MOUNTED` off) | `t510-resize-rootfs` grows `/` with ext4's resize ioctl (`resize-rootfs.service`, first boot) |
| Android partitions show up on the desktop | `80-t510-udisks.rules`: `UDISKS_IGNORE` for `mmcblk0*` (the microSD card is shown) |
| GNOME in place of Xfce (1.0.0) comes by `apt full-upgrade`, but the old pin `no-gnome` is read when apt plans, and installed tablets have recommends on (~130 packages, pulseaudio removed) | `t510-support` 1.0.0 drops the pin (`rm_conffile`) and starts `t510-desktop-install.service`, which installs `t510-desktop` once after the update with `--no-install-recommends`, and with it `t510-words-ru` (a recommend of `t510-shell`) and `t510-face`, as the image has them (the lock of `t510-update`, then dpkg's) |
| gdm3's install leaves LightDM the display manager when it runs non-interactively | `t510-desktop gnome` (the package's first install) sets debconf, `/etc/X11/default-display-manager` and `display-manager.service`, and each account's session in AccountsService, from the next start |
| mutter needs a monitor configuration for a fractional scale on the login screen too | `/etc/xdg/monitors.xml`: DSI-1 at 5/3 (720x1152 points), `scale-monitor-framebuffer` on |
| blueman's tray applet starts in GNOME too (61 MB, no tray there) | a drop-in for `app-blueman@autostart.service` skips it when `XDG_CURRENT_DESKTOP` has GNOME |
| Xfce, LightDM and Onboard are no longer the tablet's (1.0.0), and the GNOME session has the extension's keyboard | `t510-support` 1.0.0 has none of their settings or helpers (`longpress`, `t510-powerkey`, `t510-rotate`, `t510-xorg`, the gcr prompter wrapper): its conffiles go by `rm_conffile`, the diversion of gcr's D-Bus services is removed; `apt purge` of Onboard or GNOME Terminal leaves every `t510-*` package |

## Sound

Working routes (tested):

- speakers: `RDMA0 (hw:0,0) → SPUS OUT0 → SIFS1 → UAIF3 → TFA9896 ×2`;
- headphones: `RDMA0 → SPUS OUT0 → SIFS0 → UAIF0 → COD3035 HP` (on the "SM-T510 Headset Jack" input switches, kernel #102 on; untested, no headphones; a headset's mic is MIC3 on both channels);
- microphones: `MIC1 (left) + MIC2 (right) → COD3035 ADC → UAIF0 → NSRC0 → WDMA1 (hw:0,1)`, as Android's `dev-dual-mic` (MIC1 at the bottom, MIC2 on the back; before, both channels were MIC1), boost 3 (about 26 dB) on both + ADC 150 (+12 dB, its top): speech peaks around −5 dBFS. The PipeWire source `t510-input` has `priority.session` 1001: WirePlumber counts the speakers' monitor as a source too and took it as the default on a tie. It starts at x2 (+6 dB, 1.26 in the sound settings' cubic scale) by WirePlumber's `state.default-volume`; an account's own level, once set, wins (0.11.0 to 0.13.0 Xfce's `migrate-user` set it once per account).
- left and right: the two speakers are fixed in the case, so on a screen turned half way round (and in landscape with the picture turned right, mutter's transform 270) the left one plays on the right. `speaker-sides` (`tools/speaker-sides.c`, the user unit `t510-speaker-sides.service` of the desktop session) sets the sink's channel order live: on mutter's `MonitorsChanged` it reads the built-in panel's transform, and on `/run/t510-audio/output` (t510-audio: `speakers` or `headphones`) it keeps the headphones' order. The order is the ALSA sink's `audio.position` (a Props param: `pw-cli s t510-output Props '{ "params": [ "audio.position", "[ FR FL ]" ] }'`), taken when the PCM opens again (`pw-cli c t510-output Suspend …`); the converter maps the streams onto it by name, so links and ports stay. Xfce's `t510-rotate` wrote the order into `/etc/pipewire/pipewire.conf.d/t510-audio.conf` and restarted PipeWire (and swapped the headphones too).

Android's tables (`/vendor/etc/mixer_paths.xml`) are turned into `amixer`
commands by `tools/mixer_paths2amixer.py`. RDMA7 (as in Android's
`route-spkamp-playback` path) does not move — play through RDMA0.

Keyboard layout `us` in the image (`/etc/default/keyboard`; the seed may
give others, `t510-login-setup` makes them GNOME's input sources); more
layouts in Settings › Keyboard. The Xorg files (`00-keyboard.conf`,
`30-t510-touch.conf`, `/etc/X11/t510/`) were the image's for Xfce; images
since 1.0.0 have none.
