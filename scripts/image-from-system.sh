#!/bin/bash
# Make the SM-T510 system image from a working tablet: its root file system
# as it is set up and tested, cleaned of everything that belongs to that one
# tablet and the people using it, with our packages on top. The result is the
# same as from build-image.sh and installs with install.sh: no user account,
# no keys or passwords, no Samsung firmware, English, UTC.
#
# The copy, made on the tablet (as root, the system running):
#   tar --one-file-system --numeric-owner --xattrs --xattrs-include='*' --acls \
#       -C / -cpf - . | zstd -T0 > rootfs.tar.zst
#
# What goes: every user account and home, /root, SSH host keys, the machine
# id, Wi-Fi networks (NetworkManager, netplan, wpa_supplicant), VPNs, Bluetooth
# pairings, printers, the Ubuntu Pro attachment, logs, caches, crash reports,
# backups in /var/backups, GDM's automatic login, face unlock's faces and
# models, the boot images and Samsung's recovery kept in /var/lib/t510, the
# packages of scripts/image-remove.txt (games, development tools, Xfce,
# LightDM, Onboard, Chrome, Russian) and those image-packages.txt keeps out,
# Samsung firmware in /lib/firmware (the audio DSP files become links to the
# tablet's own VENDOR partition).
# What stays: the installed system and its settings, our packages (out/debs/,
# scripts/make-debs.sh: the newest build of each) with the services and the
# GNOME defaults for a tablet; the first start's steps of image/.
# Google Chrome and its apt source go: the person installs Google's package
# if they want it (README.md).
#
# Needs root (chroot) and, on an x86 PC, qemu-user with binfmt for arm64;
# the network (apt).
#
# Usage: sudo scripts/image-from-system.sh ROOTFS.tar.zst
# Result: out/sm-t510-ubuntu.img (ext4), .img.zst, .manifest, .sha256
set -euo pipefail
# what the script writes is root's alone to change, whatever the umask of
# the account that runs it (002 gave 0664 files)
umask 022

T=$(cd "$(dirname "$0")/.." && pwd)
R=$T/out/rootfs
IMG=$T/out/sm-t510-ubuntu.img

[ $# = 1 ] && [ -f "$1" ] || { sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 1; }
SRC=$(realpath "$1")
[ "$(id -u)" = 0 ] || { echo "run as root: sudo $0 $1"; exit 1; }
"$T/scripts/make-debs.sh" --check

# no terminal inside: apt otherwise gives dpkg a pty of its own, and under
# qemu-user behind sudo's pty apt-get ended up stopped (state T) for good
in_root() { chroot "$R" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin \
	LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive "$@" < /dev/null; }

cleanup() {
	# daemons a maintainer script left running inside the tree
	for p in /proc/[0-9]*; do
		[ "$(readlink "$p/root" 2>/dev/null)" = "$R" ] && kill "${p#/proc/}" 2>/dev/null
	done
	for m in dev/pts dev proc sys; do
		mountpoint -q "$R/$m" && umount -l "$R/$m"
	done
	return 0
}
trap cleanup EXIT

# a run that died may have left /dev, /proc... bound under $R: never let
# rm reach the host through them
mkdir -p "$T/out"
findmnt -rn -o TARGET | { grep "^$R/" || true; } | sort -r | while read -r m; do umount -l "$m"; done
if findmnt -rn -o TARGET | grep -q "^$R/"; then
	echo "still mounted under $R, not removing it"; exit 1
fi
rm -rf --one-file-system "$R"
mkdir -p "$R"
echo "unpacking $SRC"
# numeric: the owners of the tablet, not this PC's names for them; of the
# extended attributes only file capabilities (and ACLs): SELinux labels or
# user.* ones may not be settable here and mean nothing on the tablet
zstd -dc "$SRC" | tar -x --numeric-owner --xattrs --xattrs-include='security.capability' \
	--acls -p -C "$R"
[ -x "$R/usr/bin/apt-get" ] && [ -f "$R/etc/os-release" ] ||
	{ echo "$SRC holds no root file system"; exit 1; }

mount --bind /dev "$R/dev"
mount --bind /dev/pts "$R/dev/pts"
mount -t proc proc "$R/proc"
mount -t sysfs sys "$R/sys"
# files below are replaced, not written through: a symlink in the tree must
# never lead a write out to the build machine
rm -f "$R/etc/resolv.conf"
cp -L /etc/resolv.conf "$R/etc/resolv.conf"
# no services start inside the build
printf '#!/bin/sh\nexit 101\n' > "$R/usr/sbin/policy-rc.d"
chmod 755 "$R/usr/sbin/policy-rc.d"
echo 'Dpkg::Use-Pty "0";' > "$R/etc/apt/apt.conf.d/99build-nopty"

# --- people: accounts, homes, what they left in the system
USERS=$(awk -F: '$3 >= 1000 && $3 < 60000 { print $1 }' "$R/etc/passwd")
for u in $USERS; do
	echo "removing user $u"
	in_root userdel -r -f "$u" 2>/dev/null || in_root userdel -f "$u"
done
rm -rf "$R"/home/* "$R"/var/mail/* "$R"/var/spool/cron/crontabs/*
# shadow's backups of the account files still list the removed users
rm -f "$R"/etc/passwd- "$R"/etc/shadow- "$R"/etc/group- "$R"/etc/gshadow- \
	"$R"/etc/subuid- "$R"/etc/subgid-
find "$R/root" -mindepth 1 -maxdepth 1 ! -name .bashrc ! -name .profile -exec rm -rf {} +
rm -rf "$R"/var/lib/AccountsService/users/* "$R"/var/lib/AccountsService/icons/* \
	"$R"/var/lib/lightdm-data/* "$R"/var/lib/sudo/lectured/*
[ -d "$R/var/lib/lightdm" ] && find "$R/var/lib/lightdm" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
# what Xfce's rotation (t510-rotate, up to 0.15.0) wrote for Xorg and LightDM
rm -f "$R"/etc/lightdm/lightdm.conf.d/60-t510-rotate-autologin.conf "$R"/var/lib/t510/rotation \
	"$R"/etc/X11/t510/kms.conf "$R"/etc/X11/t510/fbdev.conf "$R"/etc/X11/xorg.conf.d/30-t510-touch.conf
# GDM: the automatic login of the removed account (t510-login-setup sets it
# for the new tablet's one), what its greeter kept
[ -f "$R/etc/gdm3/custom.conf" ] && sed -i -e 's/^AutomaticLoginEnable=.*/AutomaticLoginEnable=False/' \
	-e '/^AutomaticLogin=/d' -e '/^TimedLogin/d' "$R/etc/gdm3/custom.conf"
rm -rf "$R"/var/lib/gdm3/.cache "$R"/var/lib/gdm3/.local/share/gnome-shell \
	"$R"/var/lib/gdm3/.local/share/keyrings "$R"/var/lib/gdm3/.local/state
# face unlock: the faces of the removed account and the models added in
# Settings (the person adds their own)
rm -rf "$R"/var/lib/a13-face/*
# this tablet's boot images and Samsung's recovery (t510-boot-image keeps
# them per tablet), the marks of its first start
find "$R/var/lib/t510" -mindepth 1 -maxdepth 1 ! -name desktop-installed -exec rm -rf {} + 2>/dev/null || true

# networks, keys, pairings, printers, the Ubuntu Pro token
rm -rf "$R"/etc/NetworkManager/system-connections/* "$R"/var/lib/NetworkManager/* \
	"$R"/etc/netplan/90-NM-* "$R"/etc/wpa_supplicant/wpa_supplicant-*.conf \
	"$R"/var/lib/dhcp/* "$R"/var/lib/dhcpcd/* \
	"$R"/etc/openvpn/client/* "$R"/etc/openvpn/server/* \
	"$R"/var/lib/bluetooth/* \
	"$R"/etc/cups/printers.conf* "$R"/etc/cups/classes.conf* \
	"$R"/etc/cups/subscriptions.conf* "$R"/etc/cups/ppd/* "$R"/var/spool/cups/* \
	"$R"/var/cache/cups/* \
	"$R"/etc/apt/auth.conf.d/90ubuntu-advantage "$R"/var/lib/ubuntu-advantage \
	"$R"/etc/ssh/ssh_host_* "$R"/etc/ssl/private/ssl-cert-snakeoil.key \
	"$R"/etc/ssl/certs/ssl-cert-snakeoil.pem \
	"$R"/var/lib/polkit-1/localauthority/50-local.d/*
# the setup's own ssh access (key login for its user)
rm -f "$R"/etc/ssh/sshd_config.d/20-t510-* "$R"/etc/NetworkManager/dispatcher.d/50-t510-ssh-*

# apt: Ubuntu's archive, nothing else (Chrome's package wrote Google's source
# and key; they go with it)
# (sources.list and its leftovers .disabled, .distUpgrade...: files only,
# sources.list.d is a directory)
find "$R/etc/apt" -maxdepth 1 -type f -name 'sources.list*' -delete
rm -f "$R"/etc/apt/sources.list.d/* "$R"/etc/apt/preferences.d/mozilla \
	"$R"/etc/apt/keyrings/packages.mozilla.org.asc "$R"/usr/share/keyrings/google-chrome.gpg
sources() {
	cat > "$R/etc/apt/sources.list.d/ubuntu.sources" <<-EOF
	Types: deb
	URIs: $1
	Suites: resolute resolute-updates resolute-backports
	Components: main restricted universe multiverse
	Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

	Types: deb
	URIs: $2
	Suites: resolute-security
	Components: main restricted universe multiverse
	Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
	EOF
}
sources http://archive.ubuntu.com/ubuntu http://security.ubuntu.com/ubuntu
install -D -m 644 -t "$R/etc/apt/preferences.d" "$T"/overlay/etc/apt/preferences.d/*
in_root apt-get update --error-on=any

# --- packages: what the image is made of stays, the rest of the list goes
pkgs() { sed 's/#.*//' "$1" | xargs; }
# the installed packages that match the names and patterns of a list file;
# the patterns go to dpkg as they are, never to the shell's globbing
installed() {
	local -
	set -f
	# shellcheck disable=SC2046
	{ in_root dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' $(pkgs "$1") 2>/dev/null || true; } |
		awk '$1 == "ii" { print $2 }' | xargs
}
# the system as it was tested: nothing new is installed, what the image is
# made of is only kept (autoremove spares it). A name of the list ending in
# "-" is one the image keeps out: purged with image-remove.txt's
LIST=$(pkgs "$T/scripts/image-packages.txt")
OUT=$(printf '%s\n' $LIST | sed -n 's/-$//p')
KEEP="$(printf '%s\n' $LIST | grep -v -- '-$' | xargs) $(cd "$T/out/debs" && ls *.deb | sed 's/_.*//' | sort -u | xargs)"
# shellcheck disable=SC2086
KEEP=$(in_root dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' $KEEP 2>/dev/null |
	awk '$1 == "ii" { print $2 }' | xargs || true)
# shellcheck disable=SC2086
in_root apt-mark manual $KEEP >/dev/null
# what the list has and the tablet had not (GNOME Web on a tablet moved to
# GNOME from Xfce): installed, without what it only recommends
MISSING=$(printf '%s\n' $LIST | grep -v -- '-$' | grep -vxF -f <(printf '%s\n' $KEEP) | xargs || true)
if [ -n "$MISSING" ]; then
	echo "installing what the list adds: $MISSING"
	# shellcheck disable=SC2086
	in_root apt-get -y --no-install-recommends install $MISSING
	KEEP="$KEEP $MISSING"
fi
REMOVE=$(installed "$T/scripts/image-remove.txt")
# (never dpkg-query without names: it would list every package)
if [ -n "$OUT" ]; then
	# shellcheck disable=SC2086
	REMOVE=$(echo $REMOVE $(in_root dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' $OUT 2>/dev/null |
		awk '$1 == "ii" { print $2 }' | xargs || true))
fi
if [ -n "$REMOVE" ]; then
	# shellcheck disable=SC2086
	GONE=$(in_root apt-get -s purge $REMOVE | awk '$1 == "Purg" { print $2 }')
	for p in $KEEP; do
		if echo "$GONE" | grep -qx "$p"; then
			echo "purging $REMOVE would remove $p too"; exit 1
		fi
	done
	# what depends on the list goes with it: in the log, to check
	echo "also removed with them:" $(echo "$GONE" | grep -vxF -f <(echo "$REMOVE" | tr ' ' '\n') | xargs)
	# shellcheck disable=SC2086
	in_root apt-get -y purge $REMOVE
fi

in_root apt-get -y autoremove --purge
# configuration files of packages removed before this copy was made
RC=$(in_root dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' | awk '$1 == "rc" { print $2 }' | xargs)
# shellcheck disable=SC2086
[ -z "$RC" ] || in_root dpkg --purge $RC

# programs outside the packages: none (ours are t510-support now)
rm -rf "$R"/opt/* "$R/mnt/android-vendor" "$R/snap" "$R/var/snap" \
	"$R"/etc/apparmor.d/claude-desktop "$R"/etc/apparmor.d/Discord \
	"$R"/etc/systemd/system/happd.service "$R"/etc/systemd/system/*.wants/happd.service
rm -rf "$R"/usr/local/bin/* "$R"/usr/local/sbin/*
[ -e "$R/usr/bin/firefox" ] || rm -rf "$R/etc/firefox"
# what purged packages left behind ("directory not empty" in the log): gdb's
# bytecode of the old Python 3.12
[ -e "$R/usr/bin/gdb" ] || rm -rf "$R/usr/share/gdb/python"

# Samsung firmware: none in the image. t510-support links the audio DSP files to
# the tablet's own VENDOR partition, the ACPM plugin comes from the installer
# (scripts/seed-image.sh) or t510-firmware-fetch
rm -f "$R"/usr/lib/firmware/calliope_*.bin "$R"/usr/lib/firmware/exynos7885_acpm_fvp.fw

# the files of the image only (the speakers' channel order, the
# hardware name; the first start's steps), then our packages as the apt
# repository has them (scripts/make-debs.sh). On a 0.7.0 system t510-support's preinst moves its
# old files away; what someone had changed it keeps as *.t510-0.7.0, and an
# image keeps none of that
tar -C "$T/image" --owner=0 --group=0 --mode=go-w -cf - . | tar -x -C "$R" --no-overwrite-dir
(cd "$T/image" && find . -mindepth 1 -type d) | while read -r d; do chmod go-w "$R/$d"; done
mkdir -p "$R/tmp/debs"
# the newest build of each package (camera/build-libcamera.sh leaves the
# older ones of libcamera there). libgbm-dev, of our Mesa, only takes the
# place of Ubuntu's where the system has that
for f in "$T"/out/debs/*.deb; do
	echo "$(dpkg-deb -f "$f" Package) $(dpkg-deb -f "$f" Version) $f"
done | sort -k1,1 -k2,2V | awk '{ last[$1] = $3 } END { for (p in last) print p, last[p] }' |
	while read -r p f; do
		[ "$p" != libgbm-dev ] || in_root dpkg-query -W -f '${db:Status-Abbrev}' libgbm-dev 2>/dev/null |
			grep -q '^ii' || continue
		cp "$f" "$R/tmp/debs/"
	done
# --force-confnew: the packaged /etc files, not what the tree had there
in_root sh -c 'apt-get -y --no-install-recommends -o Dpkg::Options::=--force-confnew install /tmp/debs/*.deb'
find "$R/etc" "$R/usr/local" -name '*.t510-0.7.0' -print -delete
# the copied tablet's keyboard layouts (t510-login-setup)
rm -f "$R/usr/share/glib-2.0/schemas/95-t510-layouts.gschema.override"
in_root glib-compile-schemas /usr/share/glib-2.0/schemas
in_root systemctl enable systemd-networkd
in_root systemctl disable openvpn.service 2>/dev/null || true
in_root systemctl mask systemd-networkd-wait-online.service systemd-firstboot.service
# the first start's steps of image/ (build-image.sh says which)
in_root systemctl enable t510-login-setup.service a13-lang-pack.service a13-lang-pack.path
DM=$(cat "$R/etc/X11/default-display-manager" 2>/dev/null || true)
[ "$DM" = /usr/sbin/gdm3 ] || { echo "display manager is '$DM', not GDM"; exit 1; }
OTHER=$(in_root dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' |
	awk '$1 == "ii" && $2 ~ /^(xubuntu-|xfce4|libxfce4|xfwm4|xfdesktop4|thunar|lightdm|light-locker|onboard|ubuntu-session$)/ { print $2 }' | xargs)
[ -z "$OTHER" ] || { echo "the image still has $OTHER: not the tablet's desktop"; exit 1; }
install -m 755 "$T/scripts/trim-services.sh" "$R/tmp/trim-services.sh"
in_root sh /tmp/trim-services.sh
# systemd applies the presets on the first boot (machine-id "uninitialized"),
# and Ubuntu's enable everything: what is off in the image would be on again
# (it was: apport, ModemManager, plocate, Ubuntu Pro timers...). A preset
# keeps every unit off that is off here
mkdir -p "$R/etc/systemd/system-preset"
{
	echo "# image build: units off in the image stay off on the first boot"
	systemctl --root="$R" list-unit-files --type=service,socket,timer,path \
		--state=disabled --no-legend | awk '{ print "disable " $1 }'
} > "$R/etc/systemd/system-preset/80-t510-image.preset"

# English, US keyboard, UTC; the installer's cloud-init seed may change them.
# debconf first: the packages write these files from its answers again on
# every upgrade (the copy had Russian, us,ru and Moscow there)
# (a file: in_root feeds its commands /dev/null)
cat > "$R/tmp/selections" <<-'EOF'
	locales locales/default_environment_locale select en_US.UTF-8
	locales locales/locales_to_be_generated multiselect en_US.UTF-8 UTF-8
	tzdata tzdata/Areas select Etc
	tzdata tzdata/Zones/Etc select UTC
	tzdata tzdata/Zones/Europe select
	keyboard-configuration keyboard-configuration/layoutcode string us
	keyboard-configuration keyboard-configuration/variantcode string
	keyboard-configuration keyboard-configuration/optionscode string
	keyboard-configuration keyboard-configuration/layout select English (US)
	keyboard-configuration keyboard-configuration/variant select English (US)
	keyboard-configuration keyboard-configuration/toggle select No toggling
	console-setup console-setup/codesetcode string guess
	console-setup console-setup/codeset47 select Guess optimal character set
	EOF
in_root debconf-set-selections /tmp/selections
rm "$R/tmp/selections"
sed -i 's/^CODESET=.*/CODESET="guess"/' "$R/etc/default/console-setup"
sed -i 's/^\([^#].*\)/# \1/; s/^# *\(en_US.UTF-8 UTF-8\)/\1/' "$R/etc/locale.gen"
rm -f "$R/usr/lib/locale/locale-archive"
in_root locale-gen
rm -f "$R/etc/default/locale" "$R/etc/locale.conf" "$R/etc/timezone" \
	"$R/etc/localtime" "$R/etc/hostname" "$R/etc/hosts" "$R/etc/fstab"
# one file for the language (build-image.sh says why)
echo LANG=en_US.UTF-8 > "$R/etc/locale.conf"
ln -s ../locale.conf "$R/etc/default/locale"
sed -i 's/^XKBLAYOUT=.*/XKBLAYOUT="us"/; s/^XKBVARIANT=.*/XKBVARIANT=""/; s/^XKBOPTIONS=.*/XKBOPTIONS=""/' \
	"$R/etc/default/keyboard"
ln -sf /usr/share/zoneinfo/Etc/UTC "$R/etc/localtime"
echo Etc/UTC > "$R/etc/timezone"
echo t510 > "$R/etc/hostname"
printf '127.0.0.1\tlocalhost\n127.0.1.1\tt510\n::1\tlocalhost ip6-localhost ip6-loopback\n' > "$R/etc/hosts"
# Android's VENDOR partition stays on the tablet: Wi-Fi firmware is read from
# /vendor/etc/wifi there, the audio DSP from /vendor/firmware (ro,noload:
# never writes, not even a journal replay)
cat > "$R/etc/fstab" <<'EOF'
# / is mounted by the initramfs
/dev/mmcblk0p3	/efs	ext4	ro,nofail	0 0
/dev/mmcblk0p26	/vendor	ext4	ro,noload,nofail	0 0
EOF
mkdir -p "$R/vendor" "$R/system"

# nothing of this tablet: every tablet gets its own
in_root passwd -l root
# "uninitialized" (not empty) makes the next boot a first boot: systemd sets
# ConditionFirstBoot, so sshd-keygen makes this tablet's SSH host keys
echo uninitialized > "$R/etc/machine-id"
rm -f "$R/var/lib/dbus/machine-id"
ln -s /etc/machine-id "$R/var/lib/dbus/machine-id"
# the snakeoil TLS key comes back per tablet (ssl-cert.service); cloud-init
# must run again for the installer's seed, and resize-rootfs must grow the
# file system to the new tablet's partition (the copy's mark said it was done:
# the image stayed at its own size and the disk was full at once);
# a13-first-update (t510-updates) must bring the new install up to date: its
# mark, the old t510-update's and unattended-upgrades' stamp (which it takes
# for a run of the usual updates) are the copy's too, and so are the copy's
# snapshots of a13-updates (its /etc, its package versions)
rm -rf "$R/var/lib/cloud" "$R/var/lib/resize-rootfs.done" "$R/.boot-attempt" \
	"$R/var/lib/t510/updated" "$R/var/lib/a13-first-update" \
	"$R/var/lib/apt/periodic/unattended-upgrades-stamp" "$R/var/backups/a13-updates"
# it turned itself off after its run on the copied tablet: on again (also
# started by NetworkManager's dispatcher when a network comes up)
if [ -f "$R/usr/lib/systemd/system/a13-first-update.service" ]; then
	mkdir -p "$R/etc/systemd/system/multi-user.target.wants"
	ln -sfn /usr/lib/systemd/system/a13-first-update.service \
		"$R/etc/systemd/system/multi-user.target.wants/a13-first-update.service"
fi

in_root dpkg-query -W -f '${Package} ${Version}\n' > "$IMG.manifest"
cp "$R/bin/busybox" "$T/out/busybox"
in_root apt-get clean
rm -f "$R/etc/apt/apt.conf.d/99build-nopty"
rm -rf "$R"/var/lib/apt/lists/* "$R"/var/cache/debconf/*-old "$R"/tmp/* "$R"/var/tmp/* \
	"$R"/var/crash/* "$R"/var/backups/* "$R"/var/cache/apt/* "$R"/var/cache/man/* \
	"$R"/var/cache/fontconfig/* "$R"/var/lib/systemd/pstore/* \
	"$R"/var/lib/systemd/coredump/* "$R"/var/lib/systemd/random-seed \
	"$R"/var/lib/systemd/timesync/* "$R"/var/lib/plocate/plocate.db \
	"$R"/var/lib/PackageKit/transactions.db "$R"/var/lib/colord/*.db \
	"$R"/var/lib/geoclue/* "$R"/var/lib/upower/* \
	"$R"/etc/.resolv.conf.systemd-resolved.bak "$R/usr/sbin/policy-rc.d" \
	"$R"/var/lib/systemd/network/* "$R"/root/.cache
find "$R/var/log" -type f -exec truncate -s 0 {} +
find "$R/var/log" -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
rm -rf "$R"/var/log/journal/*
ln -sf ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"

# what still names a removed user: shown, so the next run can clean it too
LEFT=0
for u in $USERS; do
	if grep -rIlw --exclude-dir=dpkg -- "$u" "$R/etc" "$R/var/lib" 2>/dev/null; then
		LEFT=1
	fi
done
[ "$LEFT" = 0 ] || echo "warning: the files above still name a removed user"

cleanup
trap - EXIT

rm -f "$IMG" "$IMG.zst"
SIZE_MB=$(( $(du -sm "$R" | cut -f1) * 11 / 10 + 256 ))
mkfs.ext4 -q -F -L ubuntu -d "$R" "$IMG" "${SIZE_MB}M"
e2fsck -fy "$IMG" >/dev/null || true
zstd -q -T0 -19 "$IMG" -o "$IMG.zst"
(cd "$T/out" && sha256sum "$(basename "$IMG")" "$(basename "$IMG").zst" > "$(basename "$IMG").sha256")
[ -n "${SUDO_UID:-}" ] && chown "$SUDO_UID:$SUDO_GID" "$IMG" "$IMG".* "$T/out/busybox"
ls -la "$IMG" "$IMG".*
echo IMAGE_DONE
