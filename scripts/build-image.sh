#!/bin/bash
# Build the SM-T510 system image: Ubuntu 26.04 arm64 from a dated snapshot of
# the Ubuntu archive (snapshot.ubuntu.com), the packages of
# scripts/image-packages.txt (GNOME with GDM, GNOME Web), our packages
# (out/debs/, scripts/make-debs.sh: the newest build of each) and the files
# of image/.
# The image holds no user account, no keys and no Samsung firmware: the person
# installing adds an account through cloud-init (scripts/seed-image.sh), the
# tablet takes its firmware from its own VENDOR partition (t510-firmware). No
# Google Chrome: the person installs Google's package if they want it.
# Needs no root: the tree is built as root of a user namespace (unshare, with
# the subordinate ids of /etc/subuid and /etc/subgid), as the phone port's
# image is; run with sudo it works as before. On an x86 PC also qemu-user
# with binfmt for arm64 (the "F" flag: qemu-user-binfmt does it).
#
# Usage: scripts/build-image.sh [--snapshot 20261214T000000Z] [--with-firmware]
#   --with-firmware  put firmware/ (scripts/get-firmware.sh) into /lib/firmware:
#                    for your own tablet only, never for an image you publish
# T510_APT_CACHE=dir: .deb files apt may take from there instead of
#                  downloading them (snapshot.ubuntu.com is slow at times):
#                  apt-style names, each checked beforehand against the
#                  SHA256 of the snapshot's signed index (the same files are
#                  on ports.ubuntu.com); apt downloads what is missing
# T510_BASE_CACHE=dir (default out/cache) or off: the tree after Ubuntu's
#                  packages are installed, kept as base-KEY.tar.zst; the
#                  next build with the same snapshot, package list, apt
#                  preferences and base-stage code unpacks it instead
#                  (one entry: a new key replaces it)
# T510_ZSTD_THREADS=n: threads for the .img.zst (default 8; same output)
# Result: out/sm-t510-ubuntu.img (ext4), .img.zst, .manifest, .sha256. The
# tree it was made from, out/rootfs, belongs to the namespace's ids: remove
# it with  unshare --map-auto --map-root-user rm -rf out/rootfs
set -euo pipefail
# what the script writes is root's alone to change, whatever the umask of
# the account that runs it (002 gave 0664 files)
umask 022

T=$(cd "$(dirname "$0")/.." && pwd)
# our builds of mutter, Settings, Snapshot and Resources need Ubuntu's
# updates of 2026-12: an older snapshot leaves them uninstallable
SNAPSHOT=20261214T000000Z
WITH_FIRMWARE=0
while [ $# -gt 0 ]; do
	case $1 in
	--snapshot) SNAPSHOT=$2; shift 2 ;;
	--with-firmware) WITH_FIRMWARE=1; shift ;;
	*) sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 1 ;;
	esac
done

BASE=ubuntu-base-26.04.1-base-arm64.tar.gz
BASE_URL=https://cdimage.ubuntu.com/ubuntu-base/releases/26.04.1/release/$BASE
BASE_SHA256=5a1906794ced63a71a8119c3f211ef5f0bbe0a243001b4bbd41fdf80c5b219fd
MIRROR=https://snapshot.ubuntu.com/ubuntu/$SNAPSHOT
R=$T/out/rootfs
IMG=$T/out/sm-t510-ubuntu.img
# the same bytes with any number of threads (zstd's multi-threaded format
# does not depend on it); 8 leaves the PC usable
ZSTD_THREADS=${T510_ZSTD_THREADS:-8}

# The build runs in namespaces of its own, as this script again: STAGE=tree
# (a mount, PID and UTS namespace: the chroot's mounts and daemons go with
# it, the host name is the tablet's), then STAGE=image (the ext4 image of
# the tree, without the chroot's mounts). Without root both also get a user
# namespace in which this user is root and the subordinate ids are the
# tree's other owners.
if [ -z "${STAGE:-}" ]; then
	"$T/scripts/make-debs.sh" --check
	mkdir -p "$T/dl" "$T/out"
	[ -f "$T/dl/$BASE" ] || curl -fL "$BASE_URL" -o "$T/dl/$BASE"
	echo "$BASE_SHA256  $T/dl/$BASE" | sha256sum -c --quiet
	USERNS=()
	if [ "$(id -u)" != 0 ]; then
		grep -q "^$(id -un):" /etc/subuid && grep -q "^$(id -un):" /etc/subgid ||
			{ echo "no subordinate ids for $(id -un) in /etc/subuid and /etc/subgid: run as root (sudo $0)"; exit 1; }
		USERNS=(--map-auto --map-root-user)
	fi
	STAGE=tree unshare "${USERNS[@]}" --mount --pid --uts --fork --kill-child --mount-proc \
		"$0" --snapshot "$SNAPSHOT" $([ "$WITH_FIRMWARE" = 1 ] && echo --with-firmware)
	if [ ${#USERNS[@]} -gt 0 ]; then
		exec env STAGE=image unshare "${USERNS[@]}" "$0"
	fi
	exec env STAGE=image "$0"
fi
[ "$(id -u)" = 0 ] || { echo "STAGE=$STAGE: not root of the namespace"; exit 1; }

if [ "$STAGE" = tree ]; then

# no terminal inside: apt otherwise gives dpkg a pty of its own, and under
# qemu-user behind sudo's pty apt-get ended up stopped (state T) for good
# (T510_NO_FLASH: t510-kernel never writes a boot partition from here)
in_root() { chroot "$R" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin \
	LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive T510_NO_FLASH=1 "$@" < /dev/null; }

cleanup() {
	# daemons a maintainer script left running inside the tree
	for p in /proc/[0-9]*; do
		[ "$(readlink "$p/root" 2>/dev/null)" = "$R" ] && kill "${p#/proc/}" 2>/dev/null || true
	done
	# (in a user namespace the bound /sys may refuse: it goes with the
	# namespace)
	for m in dev proc sys; do
		mountpoint -q "$R/$m" && umount -l "$R/$m" 2>/dev/null || true
	done
	return 0
}
trap cleanup EXIT

hostname t510
# a run that died may have left /dev, /proc... bound under $R: never let
# rm reach the host through them
findmnt -rn -o TARGET | { grep "^$R/" || true; } | sort -r | while read -r m; do umount -l "$m"; done
if findmnt -rn -o TARGET | grep -q "^$R/"; then
	echo "still mounted under $R, not removing it"; exit 1
fi
rm -rf --one-file-system "$R"
mkdir -p "$R"
# base stage: begin
# recursive binds: a user namespace may not bind /dev or /sys without the
# mounts under them
bind_tree() {
	mount --rbind /dev "$R/dev"
	mount -t proc proc "$R/proc"
	mount --rbind /sys "$R/sys"
}

# the archive as it was at $SNAPSHOT: the same packages on every build
sources() {
	cat > "$R/etc/apt/sources.list.d/ubuntu.sources" <<-EOT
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
	EOT
}
# the list with its recommends; a name ending in "-" keeps that one out
PACKAGES=$(sed 's/#.*//' "$T/scripts/image-packages.txt" | xargs)
# T510_APT_CACHE: into the tree's apt cache (apt-get clean empties it)
apt_cache() {
	if [ -n "${T510_APT_CACHE:-}" ]; then
		find "$T510_APT_CACHE" -maxdepth 1 -name '*.deb' -exec cp -t "$R/var/cache/apt/archives/" {} +
	fi
}
# dpkg without an fsync for every file it unpacks: a power cut during the
# build costs the build, nothing more (removed before the image is made)
unsafe_io() { echo force-unsafe-io > "$R/etc/dpkg/dpkg.cfg.d/99build-unsafe-io"; }
# the base cache: the tree after the base stage below, under a key of all
# that decides it (the snapshot, the ubuntu-base tarball, the package list,
# apt's preferences, the code from "base stage: begin" to "base stage: end"
# and the machine, whose qemu runs the maintainer scripts). One entry, the
# last one; the namespace's ids and modes, xattrs (file capabilities) and
# ACLs go through tar as they are
TAR_OPTS=(--format=posix --numeric-owner --xattrs --xattrs-include='*' --acls)
BASE_KEY=$({
	echo "$SNAPSHOT $BASE_SHA256 $(uname -m)"
	echo "$PACKAGES"
	cat "$T"/overlay/etc/apt/preferences.d/*
	sed -n '/^# base stage: begin/,/^# base stage: end/p' "$0"
} | sha256sum | cut -c1-16)
BASE_TAR=
if [ "${T510_BASE_CACHE:-}" != off ]; then
	BASE_TAR=${T510_BASE_CACHE:-$T/out/cache}/base-$BASE_KEY.tar.zst
fi
if [ -n "$BASE_TAR" ] && [ -f "$BASE_TAR" ]; then
	echo "base tree from $BASE_TAR"
	zstd -dcq -T"$ZSTD_THREADS" "$BASE_TAR" | tar -x -C "$R" "${TAR_OPTS[@]}"
	bind_tree
	# what the base stage takes from this machine: its resolv.conf (unless a
	# package made it a link) and its CA bundle
	if [ ! -L "$R/etc/resolv.conf" ]; then
		rm -f "$R/etc/resolv.conf"
		cp -L /etc/resolv.conf "$R/etc/resolv.conf"
	fi
	install -m 644 /etc/ssl/certs/ca-certificates.crt "$R/tmp/build-ca.crt"
	unsafe_io
	apt_cache
else
	tar -xpzf "$T/dl/$BASE" -C "$R" --numeric-owner
	bind_tree
	rm -f "$R/etc/resolv.conf"
	cp -L /etc/resolv.conf "$R/etc/resolv.conf"
	# no services start inside the build
	printf '#!/bin/sh\nexit 101\n' > "$R/usr/sbin/policy-rc.d"
	chmod 755 "$R/usr/sbin/policy-rc.d"
	unsafe_io
	rm -f "$R/etc/apt/sources.list"
	sources "$MIRROR" "$MIRROR"
	install -D -m 644 -t "$R/etc/apt/preferences.d" "$T"/overlay/etc/apt/preferences.d/*
	echo 'Dpkg::Use-Pty "0";' > "$R/etc/apt/apt.conf.d/99build-nopty"
	# snapshot.ubuntu.com is https-only and ubuntu-base has no CA certificates
	# yet: apt uses the build machine's bundle until the image has its own
	install -m 644 /etc/ssl/certs/ca-certificates.crt "$R/tmp/build-ca.crt"
	echo 'Acquire::https::CaInfo "/tmp/build-ca.crt";' > "$R/etc/apt/apt.conf.d/99build-ca"
	in_root apt-get update --error-on=any
	apt_cache
	in_root apt-get -y upgrade
	# shellcheck disable=SC2086
	in_root apt-get -y install $PACKAGES
	if [ -n "$BASE_TAR" ]; then
		# without the chroot's mounts and daemons, the downloaded packages
		# (T510_APT_CACHE has them) or an older entry
		cleanup
		mkdir -p "$(dirname "$BASE_TAR")"
		tar -c -C "$R" "${TAR_OPTS[@]}" --one-file-system \
			--exclude='./var/cache/apt/archives/*.deb' . |
			zstd -q -T"$ZSTD_THREADS" -3 -o "$BASE_TAR.part"
		find "$(dirname "$BASE_TAR")" -maxdepth 1 -name 'base-*.tar.zst*' ! -name "$(basename "$BASE_TAR").part" -delete
		mv "$BASE_TAR.part" "$BASE_TAR"
		echo "base tree saved: $BASE_TAR"
		bind_tree
	fi
fi
# base stage: end

# the files of the image only (the speakers' channel order, the
# hardware name; the first start's steps), then our packages as the apt
# repository has them (scripts/make-debs.sh): root-owned, existing
# directories left as they are
tar -C "$T/image" --owner=0 --group=0 --mode=go-w -cf - . | tar -x -C "$R" --no-overwrite-dir
(cd "$T/image" && find . -mindepth 1 -type d) | while read -r d; do chmod go-w "$R/$d"; done
mkdir -p "$R/tmp/debs"
# the newest build of each package (camera/build-libcamera.sh leaves the
# older ones of libcamera there). libgbm-dev, of our Mesa, only takes the
# place of Ubuntu's where that is installed: the image has none
for f in "$T"/out/debs/*.deb; do
	echo "$(dpkg-deb -f "$f" Package) $(dpkg-deb -f "$f" Version) $f"
done | sort -k1,1 -k2,2V | awk '{ last[$1] = $3 } END { for (p in last) print p, last[p] }' |
	while read -r p f; do
		[ "$p" != libgbm-dev ] || in_root dpkg-query -W -f '${db:Status-Abbrev}' libgbm-dev 2>/dev/null |
			grep -q '^ii' || continue
		cp "$f" "$R/tmp/debs/"
	done
# --force-confnew: the packaged /etc files, not what the tree had there.
# Without recommends: what the desktop needs is in the list above, and
# what GNOME only recommends stays as the list chose
in_root sh -c 'apt-get -y --no-install-recommends -o Dpkg::Options::=--force-confnew install /tmp/debs/*.deb'
in_root glib-compile-schemas /usr/share/glib-2.0/schemas
in_root systemctl enable systemd-networkd
in_root systemctl mask systemd-networkd-wait-online.service systemd-firstboot.service
# the first start's steps of image/: the account's session and automatic
# login, the language package (t510-login-setup, a13-lang-pack)
in_root systemctl enable t510-login-setup.service a13-lang-pack.service a13-lang-pack.path
# the tablet starts GDM with GNOME's session (t510-desktop gnome, run by
# its package): a recommends chain that brings back another display
# manager, Xfce, Onboard or Ubuntu's session makes a different desktop
DM=$(cat "$R/etc/X11/default-display-manager" 2>/dev/null || true)
[ "$DM" = /usr/sbin/gdm3 ] || { echo "display manager is '$DM', not GDM"; exit 1; }
[ "$(readlink "$R/etc/systemd/system/display-manager.service")" = /usr/lib/systemd/system/gdm3.service ] ||
	{ echo "display-manager.service is not gdm3.service"; exit 1; }
OTHER=$(in_root dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' |
	awk '$1 == "ii" && $2 ~ /^(xubuntu-|xfce4|libxfce4|xfwm4|xfdesktop4|thunar|lightdm|light-locker|onboard|ubuntu-session$)/ { print $2 }' | xargs)
[ -z "$OTHER" ] || { echo "the image has $OTHER: not the tablet's desktop"; exit 1; }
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

# English, UTC; the installer's cloud-init seed may change both
in_root sed -i 's/^# *\(en_US.UTF-8\)/\1/' /etc/locale.gen
in_root locale-gen
# files below are replaced, not written through: a symlink in the tree must
# never lead a write out to the build machine
rm -f "$R/etc/locale.conf" "$R/etc/default/locale" "$R/etc/timezone" "$R/etc/hostname" \
	"$R/etc/hosts" "$R/etc/fstab"
# one file for the language, as an Ubuntu desktop has it: systemd reads
# locale.conf, Debian's tools (update-locale, so cloud-init's locale)
# write default/locale
echo LANG=en_US.UTF-8 > "$R/etc/locale.conf"
ln -s ../locale.conf "$R/etc/default/locale"
ln -sf /usr/share/zoneinfo/Etc/UTC "$R/etc/localtime"
echo Etc/UTC > "$R/etc/timezone"

echo t510 > "$R/etc/hostname"
printf '127.0.0.1\tlocalhost\n127.0.1.1\tt510\n::1\tlocalhost ip6-localhost ip6-loopback\n' > "$R/etc/hosts"
# Android's VENDOR partition stays on the tablet: Wi-Fi firmware is read from
# /vendor/etc/wifi there (ro,noload: never writes, not even a journal replay)
cat > "$R/etc/fstab" <<'EOF'
# / is mounted by the initramfs
/dev/mmcblk0p3	/efs	ext4	ro,nofail	0 0
/dev/mmcblk0p26	/vendor	ext4	ro,noload,nofail	0 0
EOF
# mount point for VENDOR; SCSC looks for firmware only when /system exists
mkdir -p "$R/vendor" "$R/system"
if [ "$WITH_FIRMWARE" = 1 ]; then
	install -D -m 644 -t "$R/lib/firmware" "$T"/firmware/*
fi

# nothing of this machine or of the build: every tablet gets its own
in_root passwd -l root
# "uninitialized" (not empty) makes the next boot a first boot: systemd sets
# ConditionFirstBoot, so sshd-keygen makes this tablet's SSH host keys
echo uninitialized > "$R/etc/machine-id"
rm -f "$R/var/lib/dbus/machine-id" "$R"/etc/ssh/ssh_host_*
# the TLS key ssl-cert made at build time would be the same on every tablet:
# ssl-cert.service makes the tablet's own when it is missing
rm -f "$R"/etc/ssl/private/ssl-cert-snakeoil.key "$R"/etc/ssl/certs/ssl-cert-snakeoil.pem
# nothing of the build machine's network (its resolv.conf, kept by resolved's postinst)
rm -f "$R"/etc/.resolv.conf.systemd-resolved.bak
ln -s /etc/machine-id "$R/var/lib/dbus/machine-id"
sources http://archive.ubuntu.com/ubuntu http://security.ubuntu.com/ubuntu

in_root dpkg-query -W -f '${Package} ${Version}\n' > "$IMG.manifest"
cp "$R/bin/busybox" "$T/out/busybox"
in_root apt-get clean
rm -f "$R/etc/apt/apt.conf.d/99build-ca" "$R/etc/apt/apt.conf.d/99build-nopty" \
	"$R/etc/dpkg/dpkg.cfg.d/99build-unsafe-io"
rm -rf "$R"/var/lib/apt/lists/* "$R"/var/cache/debconf/*-old "$R"/tmp/* "$R"/var/tmp/* \
	"$R"/root/.bash_history "$R/usr/sbin/policy-rc.d"
find "$R/var/log" -type f -exec truncate -s 0 {} +
find "$R/run" -mindepth 1 -xdev -delete
ln -sf ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"

cleanup
trap - EXIT
exit 0
fi	# STAGE=tree

# STAGE=image
rm -f "$IMG" "$IMG.zst"
SIZE_MB=$(( $(du -sm "$R" | cut -f1) * 11 / 10 + 256 ))
mkfs.ext4 -q -F -L ubuntu -d "$R" "$IMG" "${SIZE_MB}M"
e2fsck -fy "$IMG" >/dev/null || true
zstd -q -T"$ZSTD_THREADS" -19 "$IMG" -o "$IMG.zst"
(cd "$T/out" && sha256sum "$(basename "$IMG")" "$(basename "$IMG").zst" > "$(basename "$IMG").sha256")
[ -n "${SUDO_UID:-}" ] && chown "$SUDO_UID:$SUDO_GID" "$IMG" "$IMG".* "$T/out/busybox"
ls -la "$IMG" "$IMG".*
echo IMAGE_DONE
