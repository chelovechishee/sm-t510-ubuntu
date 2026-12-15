#!/bin/bash
# Build the packages of the apt repository in out/debs/ (docs/maintenance.md):
#   t510-support          overlay/ and tools/speaker-sides.c; the version is
#                         the top one of CHANGELOG.md
#   t510-kernel           mainline/out/boot-mainline.img and t510-boot-image
#                         (the way back to a kernel that came up); the
#                         version is the kernel's and its build, 7.3.0+66,
#                         or 7.3.0+66.1 for an image made again around the
#                         same build (packaging/t510-kernel/build)
#   t510-archive-keyring  the repository's apt source and public key
#   t510-updates          the automatic updates, the phone port's mechanism
#                         (updates/phone, updates/sync-updates.sh) with the
#                         tablet's own settings (updates/overlay)
#   t510-desktop          GNOME in place of Xfce: desktop/overlay/ but what
#                         goes to the three packages below; depends on them
#   t510-shell            the extension of desktop/extension/ (sync-extension.sh)
#                         with its root helper a13-gpu-top (desktop/extension/system/),
#                         its schemas' defaults (91-t510-a13-phone) and
#                         a13-wallpaper-import
#   t510-battery          the battery's use by app (a13-battery-report, its
#                         sampler and timer)
#   t510-wallpaper        the lock screen's own loops (desktop/a13-wallpaper-loops,
#                         made here: needs python3-numpy); its own version,
#                         packaging/t510-wallpaper/version: raise it when the
#                         loops change (publish.sh refuses a published
#                         version with other contents)
#                         All but t510-wallpaper have t510-support's version.
#                         The desktop's three came out of t510-desktop with
#                         0.15.0 (MODULES: their Replaces and Breaks)
#   libmutter-18-0, gir1.2-mutter-18
#                         Ubuntu's mutter with our fixes, copied from
#                         out/mutter/ (packaging/mutter/build-libmutter.sh)
#   gnome-control-center, gnome-control-center-data
#                         Ubuntu's Settings with the phone port's pages,
#                         copied from out/gnome-control-center/
#                         (packaging/gnome-control-center/build-gnome-control-center.sh)
#   gnome-snapshot        Ubuntu's GNOME Snapshot (the camera) with our
#                         patches, copied from out/gnome-snapshot/
#                         (packaging/gnome-snapshot/build-gnome-snapshot.sh)
#   resources             Ubuntu's Resources (the system monitor) with our
#                         patches for an Arm SoC, copied from out/resources/
#                         (packaging/resources/build-resources.sh)
#   mesa-libgallium, libegl-mesa0, libgbm1, libglx-mesa0, libgl1-mesa-dri,
#   libgbm-dev            Ubuntu's Mesa with shader derivatives that work on
#                         the Mali-G71, copied from out/mesa/debs/
#                         (packaging/mesa/build-mesa.sh); all six, one version
#   t510-face             face unlock (face/): a13-faced and its engine,
#                         built by packaging/t510-face/build-engine.sh into
#                         out/t510-face/; the version is t510-support's
#   t510-words-ru         the on-screen keyboard's word suggestions: the
#                         phone port's engine (words/phone, words/sync-words.sh),
#                         built here for the tablet's cores, and its word list
#                         (WORDS=FILE, default out/words/words.a13w, checked
#                         against packaging/t510-words-ru/words.sha256); its
#                         own version, packaging/t510-words-ru/version: raise
#                         it when the engine or the list changes
# Install them on your own tablet to test them: scripts/publish.sh then
# publishes exactly these files.
#
# Needs: dpkg-deb, the arm64 cross compiler and libsystemd (the word engine,
# speaker-sides)
#   sudo apt install gcc-aarch64-linux-gnu libsystemd-dev:arm64
# and the repository's key in packaging/t510-archive-keyring/ (docs/maintenance.md,
# "The signing key"; T510_KEYRING=file for another one).
#
# Usage: scripts/make-debs.sh           build them
#        scripts/make-debs.sh --no-kernel
#                                       all but t510-kernel (no kernel
#                                       build at hand, e.g. in a worktree)
#        MUTTER_DEBS=DIR scripts/make-debs.sh
#                                       our mutter debs from DIR, not out/mutter
#        GCC_DEBS=DIR scripts/make-debs.sh
#                                       our Settings debs from DIR, not
#                                       out/gnome-control-center
#        SNAPSHOT_DEBS=DIR scripts/make-debs.sh
#                                       our gnome-snapshot from DIR, not
#                                       out/gnome-snapshot
#        RESOURCES_DEBS=DIR scripts/make-debs.sh
#                                       our resources from DIR, not
#                                       out/resources
#        MESA_DEBS=DIR scripts/make-debs.sh
#                                       our six Mesa packages from DIR,
#                                       not out/mesa/debs
#        scripts/make-debs.sh --check   only check that out/debs/ holds them,
#                                       newer than their sources (the image
#                                       builders ask)
set -euo pipefail

T=$(cd "$(dirname "$0")/.." && pwd)
P=$T/packaging
O=$T/out/debs
K=${KERNEL_SRC:-$T/src/linux-7.3}
BOOT=$T/mainline/out/boot-mainline.img
KEY=${T510_KEYRING:-$P/t510-archive-keyring/t510-archive-keyring.gpg}
CC=aarch64-linux-gnu-gcc

die() { echo "make-debs: $*" >&2; exit 1; }
KERNEL=1
case ${1:-} in
'') CHECK=0 ;;
--check) CHECK=1 ;;
--no-kernel) CHECK=0; KERNEL=0 ;;
*) sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 1 ;;
esac

VERSION=$(sed -n 's/^## \([0-9][0-9.]*\) .*/\1/p' "$T/CHANGELOG.md" | head -n1)
[ -n "$VERSION" ] || die "no '## x.y.z — title' heading in CHANGELOG.md"
# the first version in which t510-desktop's files are split into t510-shell,
# t510-battery and t510-wallpaper: they replace and break the t510-desktop
# before it (its 0.14.x), so apt full-upgrade takes the files over cleanly
MODULES=0.15.0~
dpkg --compare-versions "$VERSION" ge "$MODULES" ||
	die "the version $VERSION is older than the modules' split ($MODULES): raise CHANGELOG.md's or MODULES"
WALLPAPER=$(cat "$P/t510-wallpaper/version")
WORDS_VERSION=$(cat "$P/t510-words-ru/version")
if [ "$CHECK" = 1 ]; then
	for p in t510-support_"$VERSION"_arm64 t510-desktop_"$VERSION"_all t510-kernel_*_arm64 t510-archive-keyring_*_all \
		t510-updates_"$VERSION"_all t510-shell_"$VERSION"_all t510-battery_"$VERSION"_all \
		t510-wallpaper_"$WALLPAPER"_all \
		"libmutter-18-0_*+t510.*_arm64" "gir1.2-mutter-18_*+t510.*_arm64" \
		"gnome-control-center_*+t510.*_arm64" "gnome-control-center-data_*+t510.*_all" \
		"gnome-snapshot_*+t510.*_arm64" "resources_*+t510.*_arm64" t510-face_"$VERSION"_arm64 \
		"mesa-libgallium_*+t510.*_arm64" "libegl-mesa0_*+t510.*_arm64" "libgbm1_*+t510.*_arm64" \
		"libglx-mesa0_*+t510.*_arm64" "libgl1-mesa-dri_*+t510.*_arm64" "libgbm-dev_*+t510.*_arm64" \
		t510-words-ru_"$WORDS_VERSION"_arm64; do
		ls "$O"/$p.deb >/dev/null 2>&1 || die "no $p.deb in $O: run scripts/make-debs.sh"
	done
	n=$(find "$T/overlay" "$T/tools/speaker-sides.c" "$T/desktop" "$T/updates" "$T/packaging" "$T/face/overlay" "$T/face/engine" \
		"$T/words" "$BOOT" -type f -newer "$(ls -tr "$O"/t510-*.deb | head -n1)" -print -quit)
	[ -z "$n" ] || die "the packages in $O are older than ${n#"$T"/}: run scripts/make-debs.sh"
	# built with the repository's key, not a test one (T510_KEYRING)
	[ -f "$P/t510-archive-keyring/t510-archive-keyring.gpg" ] &&
		dpkg-deb --fsys-tarfile "$(ls "$O"/t510-archive-keyring_*_all.deb)" |
		tar -xO ./usr/share/keyrings/t510-archive-keyring.gpg |
		cmp -s - "$P/t510-archive-keyring/t510-archive-keyring.gpg" ||
		die "t510-archive-keyring in $O does not carry packaging/t510-archive-keyring/t510-archive-keyring.gpg"
	exit 0
fi
command -v "$CC" >/dev/null || die "no $CC (sudo apt install gcc-aarch64-linux-gnu)"
[ -f "$KEY" ] || die "no repository key at $KEY (docs/maintenance.md, \"The signing key\")"

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
# the commit's time on every file: the same sources make the same files
SOURCE_DATE_EPOCH=$(git -C "$T" log -1 --format=%ct)
export SOURCE_DATE_EPOCH

# DIR TEMPLATE [sed expressions]: DEBIAN/control and md5sums, then the .deb
# (root-owned, nothing writable but by root)
build() {
	local d=$1 tmpl=$2
	shift 2
	mkdir -p "$d/DEBIAN"
	# the licence of our files (README.md, "License"), unless the package
	# has a copyright file of its own (packaging/PACKAGE/copyright)
	local doc
	doc=$d/usr/share/doc/$(basename "$d")
	if [ ! -f "$doc/copyright" ]; then
		install -d "$doc"
		if [ -f "$P/$(basename "$d")/copyright" ]; then
			install -m 644 "$P/$(basename "$d")/copyright" "$doc/copyright"
		else
			cat > "$doc/copyright" <<-EOF
			Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
			Upstream-Name: sm-t510-ubuntu
			Source: https://github.com/chelovechishee/sm-t510-ubuntu

			Files: *
			Copyright: 2026 chelovechishee <261262090+chelovechishee@users.noreply.github.com>
			License: GPL-2.0+
			 This program is free software; you can redistribute it and/or modify
			 it under the terms of the GNU General Public License as published by
			 the Free Software Foundation; either version 2 of the License, or (at
			 your option) any later version.
			 .
			 On Debian and Ubuntu systems the full text of the GNU General Public
			 License version 2 is in /usr/share/common-licenses/GPL-2.
			EOF
		fi
	fi
	(cd "$d" && find . -path ./DEBIAN -prune -o -type f -printf '%P\0' |
		sort -z | xargs -0r md5sum) > "$d/DEBIAN/md5sums"
	[ -s "$d/DEBIAN/md5sums" ] || rm "$d/DEBIAN/md5sums"
	sed -e "s/@SIZE@/$(du -sk --exclude=DEBIAN "$d" | cut -f1)/" "$@" "$tmpl" > "$d/DEBIAN/control"
	find "$d" -type d -exec chmod 755 {} +
	chmod -R go-w "$d"
	find "$d" -newermt "@$SOURCE_DATE_EPOCH" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
	dpkg-deb --root-owner-group -Zxz --build "$d" "$O/" >/dev/null
}

# only our own packages: libcamera's come from camera/build-libcamera.sh
rm -f "$O"/t510-*.deb "$O"/libmutter-18-0_*.deb "$O"/gir1.2-mutter-18_*.deb \
	"$O"/gnome-control-center_*.deb "$O"/gnome-control-center-data_*.deb "$O"/gnome-snapshot_*.deb \
	"$O"/resources_*.deb "$O"/mesa-libgallium_*.deb "$O"/libegl-mesa0_*.deb "$O"/libgbm1_*.deb \
	"$O"/libglx-mesa0_*.deb "$O"/libgl1-mesa-dri_*.deb "$O"/libgbm-dev_*.deb
mkdir -p "$O"

# --- t510-support
S=$W/t510-support
mkdir -p "$S"
cp -a "$T/overlay/." "$S/"
find "$S" -name __pycache__ -prune -exec rm -rf {} +
# the speakers' sides in the desktop session (t510-speaker-sides.service)
"$CC" -O2 -s -Wall -mcpu=cortex-a73.cortex-a53 -o "$W/speaker-sides" "$T/tools/speaker-sides.c" -lsystemd ||
	die "tools/speaker-sides.c does not build: sudo apt install libsystemd-dev:arm64"
install -D -m 755 "$W/speaker-sides" "$S/usr/libexec/t510/speaker-sides"
mkdir -p "$S/DEBIAN"
# every file in /etc is the owner's to change: dpkg asks before replacing it
(cd "$S" && find etc -type f | sort | sed 's|^|/|') > "$S/DEBIAN/conffiles"
# the files of 0.7.0, marked by whether the package still has them there
grep -v '^#' "$P/t510-support/legacy-0.7.0" | while read -r sum path; do
	if [ -e "$S$path" ]; then echo "same $sum $path"; else echo "moved $sum $path"; fi
done > "$W/legacy"
awk -v list="$W/legacy" '
	$0 == "@LEGACY@" { while ((getline l < list) > 0) print l; next }
	{ print }' "$P/t510-support/preinst" > "$S/DEBIAN/preinst"
install -m 755 "$P/t510-support/postinst" "$P/t510-support/postrm" "$S/DEBIAN/"
chmod 755 "$S/DEBIAN/preinst"
build "$S" "$P/t510-support/control" -e "s/@VERSION@/$VERSION/"

# --- t510-desktop: GNOME, and the extension as the tablet's copy
MUTTER=$(ls "${MUTTER_DEBS:-$T/out/mutter}"/libmutter-18-0_*+t510.*_arm64.deb 2>/dev/null | sort -V | tail -n1)
[ -n "$MUTTER" ] && [ -f "${MUTTER/libmutter-18-0_/gir1.2-mutter-18_}" ] ||
	die "no libmutter-18-0 and gir1.2-mutter-18 in ${MUTTER_DEBS:-out/mutter}: run packaging/mutter/build-libmutter.sh"
MVER=$(dpkg-deb -f "$MUTTER" Version)
cp "$MUTTER" "${MUTTER/libmutter-18-0_/gir1.2-mutter-18_}" "$O/"
GCC=$(ls "${GCC_DEBS:-$T/out/gnome-control-center}"/gnome-control-center_*+t510.*_arm64.deb 2>/dev/null | sort -V | tail -n1)
GCCDATA=$(ls "${GCC_DEBS:-$T/out/gnome-control-center}"/gnome-control-center-data_*+t510.*_all.deb 2>/dev/null | sort -V | tail -n1)
[ -n "$GCC" ] && [ -n "$GCCDATA" ] ||
	die "no gnome-control-center debs in ${GCC_DEBS:-out/gnome-control-center}: run packaging/gnome-control-center/build-gnome-control-center.sh"
GVER=$(dpkg-deb -f "$GCC" Version)
[ "$(dpkg-deb -f "$GCCDATA" Version)" = "$GVER" ] || die "gnome-control-center and its -data differ in version"
cp "$GCC" "$GCCDATA" "$O/"

# the camera of GNOME (t510-desktop depends on our build)
SNAPSHOT=$(ls "${SNAPSHOT_DEBS:-$T/out/gnome-snapshot}"/gnome-snapshot_*+t510.*_arm64.deb 2>/dev/null | sort -V | tail -n1)
[ -n "$SNAPSHOT" ] ||
	die "no gnome-snapshot in ${SNAPSHOT_DEBS:-out/gnome-snapshot}: run packaging/gnome-snapshot/build-gnome-snapshot.sh"
SVER=$(dpkg-deb -f "$SNAPSHOT" Version)
cp "$SNAPSHOT" "$O/"

# the system monitor (t510-desktop depends on our build: the SoC's CPU
# clusters, the Mali GPU, the eMMC and the SD card)
RESOURCES=$(ls "${RESOURCES_DEBS:-$T/out/resources}"/resources_*+t510.*_arm64.deb 2>/dev/null | sort -V | tail -n1)
[ -n "$RESOURCES" ] ||
	die "no resources in ${RESOURCES_DEBS:-out/resources}: run packaging/resources/build-resources.sh"
RVER=$(dpkg-deb -f "$RESOURCES" Version)
cp "$RESOURCES" "$O/"

# Mesa (t510-desktop depends on our build and switches GTK to the GPU):
# the six packages of one build, which depend on each other by version
MD=${MESA_DEBS:-$T/out/mesa/debs}
MESA=$(ls "$MD"/mesa-libgallium_*+t510.*_arm64.deb 2>/dev/null | sort -V | tail -n1)
[ -n "$MESA" ] || die "no mesa-libgallium in ${MESA_DEBS:-out/mesa/debs}: run packaging/mesa/build-mesa.sh"
MESAVER=$(dpkg-deb -f "$MESA" Version)
[ ! -f "$MD/SHA256SUMS" ] || (cd "$MD" && sha256sum -c --quiet --ignore-missing SHA256SUMS) ||
	die "the Mesa packages in ${MESA_DEBS:-out/mesa/debs} do not match their SHA256SUMS"
for p in mesa-libgallium libegl-mesa0 libgbm1 libglx-mesa0 libgl1-mesa-dri libgbm-dev; do
	f=$MD/${p}_${MESAVER}_arm64.deb
	[ -f "$f" ] || die "no ${p}_${MESAVER}_arm64.deb in ${MESA_DEBS:-out/mesa/debs} (all six of one build)"
	cp "$f" "$O/"
done
E=$T/desktop/extension
[ -f "$E/a13-phone@a13/metadata.json" ] || die "no extension in desktop/extension: run desktop/sync-extension.sh"
S=$W/t510-desktop
mkdir -p "$S"
cp -a "$T/desktop/overlay/." "$S/"
find "$S" -name __pycache__ -prune -exec rm -rf {} +
# the lock screen's own loops, made from numbers (the same files every run)
python3 -c 'import numpy' 2>/dev/null || die "desktop: no python3-numpy for the lock screen's loops"
python3 "$T/desktop/a13-wallpaper-loops" "$S/usr/share/a13-wallpaper" >/dev/null ||
	die "desktop: the lock screen's loops"
install -d "$S/usr/share/gnome-shell/extensions"
cp -a "$E/a13-phone@a13" "$S/usr/share/gnome-shell/extensions/"
install -m 644 "$E/SOURCE" "$S/usr/share/gnome-shell/extensions/a13-phone@a13/SOURCE"
# the stats panel's root helper: the GPU's load and its apps (D-Bus activated
# by the panel, its systemd unit, D-Bus policy and polkit action)
[ -f "$E/system/usr/libexec/a13-gpu-top" ] ||
	die "no a13-gpu-top in desktop/extension/system: run desktop/sync-extension.sh"
cp -a "$E/system/." "$S/"
install -m 644 "$E"/schemas/*.gschema.xml "$S/usr/share/glib-2.0/schemas/"
for po in "$E"/po/*.po; do
	[ -f "$po" ] || continue
	lang=$(basename "$po" .po)
	install -d "$S/usr/share/locale/$lang/LC_MESSAGES"
	msgfmt -c -o "$S/usr/share/locale/$lang/LC_MESSAGES/a13-phone.mo" "$po"
done
# the schemas and our overrides compile together (a key of the override the
# copied schemas lack is only a warning: the extension may lag behind)
glib-compile-schemas --dry-run "$S/usr/share/glib-2.0/schemas" ||
	die "desktop: the schemas or overrides do not compile"
find "$S" -type d -exec chmod 755 {} +
find "$S" -type f -exec chmod 644 {} +
chmod 755 "$S/usr/sbin/t510-desktop" "$S/usr/libexec/t510/gnome-from-xfce" \
	"$S/usr/bin/a13-battery-report" "$S/usr/bin/a13-wallpaper-import" "$S/usr/libexec/a13-gpu-top"
# the desktop's modules: their files leave t510-desktop's tree under the
# same paths (DEST PATH...: each path, a file, a link or a directory)
take() {
	local dest=$1 f
	shift
	for f in "$@"; do
		[ -e "$S/$f" ] || [ -L "$S/$f" ] || die "desktop: no $f to put into $(basename "$dest")"
		mkdir -p "$dest/$(dirname "$f")"
		mv "$S/$f" "$dest/$f"
	done
	find "$S" -mindepth 1 -type d -empty -delete
}
take "$W/t510-shell" usr/share/gnome-shell/extensions/a13-phone@a13 usr/bin/a13-wallpaper-import \
	usr/share/glib-2.0/schemas/91-t510-a13-phone.gschema.override \
	$(cd "$S" && ls usr/share/glib-2.0/schemas/org.a13.phone*.gschema.xml usr/share/locale/*/LC_MESSAGES/a13-phone.mo) \
	$(cd "$E/system" && find . -type f -printf '%P\n')
take "$W/t510-battery" usr/bin/a13-battery-report usr/lib/a13-battery \
	usr/lib/systemd/user/a13-battery-sample.timer usr/lib/systemd/user/a13-battery-sample@.service \
	usr/lib/systemd/user/timers.target.wants/a13-battery-sample.timer
take "$W/t510-wallpaper" usr/share/a13-wallpaper
for m in t510-shell t510-battery t510-wallpaper; do
	[ ! -d "$W/$m/etc" ] || die "$m: no file under /etc (conffiles stay in t510-desktop)"
done
mkdir -p "$S/DEBIAN"
(cd "$S" && find etc -type f | sort | sed 's|^|/|') > "$S/DEBIAN/conffiles"
install -m 755 "$P/t510-desktop/postinst" "$P/t510-desktop/prerm" "$P/t510-desktop/postrm" "$S/DEBIAN/"
build "$S" "$P/t510-desktop/control" -e "s/@VERSION@/$VERSION/g" -e "s/@MUTTER@/$MVER/g" \
	-e "s/@GCC@/$GVER/g" -e "s/@SNAPSHOT@/$SVER/g" -e "s/@RESOURCES@/$RVER/g" -e "s/@MESA@/$MESAVER/g"
for m in t510-shell t510-battery; do
	build "$W/$m" "$P/$m/control" -e "s/@VERSION@/$VERSION/g" -e "s/@MODULES@/$MODULES/g" \
		-e "s/@WALLPAPER@/$WALLPAPER/g" -e "s/@WORDS@/$WORDS_VERSION/g"
done
build "$W/t510-wallpaper" "$P/t510-wallpaper/control" -e "s/@VERSION@/$WALLPAPER/g" -e "s/@MODULES@/$MODULES/g"

# --- t510-updates: the phone port's update mechanism (updates/phone, as
# updates/sync-updates.sh copied it) and the tablet's settings of it
# (updates/overlay: its repository's origin, update-notifier off)
[ -f "$T/updates/phone/usr/sbin/a13-first-update" ] ||
	die "no updates/phone: run updates/sync-updates.sh PHONE_TREE"
S=$W/t510-updates
mkdir -p "$S"
cp -a "$T/updates/phone/." "$T/updates/overlay/." "$S/"
find "$S" -type d -exec chmod 755 {} +
find "$S" -type f -exec chmod 644 {} +
chmod 755 "$S"/usr/sbin/a13-updates "$S"/usr/sbin/a13-update-snapshot "$S"/usr/sbin/a13-first-update \
	"$S"/usr/lib/NetworkManager/dispatcher.d/61-a13-first-update
mkdir -p "$S/DEBIAN"
(cd "$S" && find etc -type f | sort | sed 's|^|/|') > "$S/DEBIAN/conffiles"
install -m 755 "$P/t510-updates/postinst" "$P/t510-updates/postrm" "$S/DEBIAN/"
build "$S" "$P/t510-updates/control" -e "s/@VERSION@/$VERSION/g"

# --- t510-words-ru: the keyboard's words (words/phone, the phone port's
# engine), built for the tablet's Cortex-A73 and A53 (ARMv8.0: the phone's
# Makefile tunes for its Cortex-A55, whose ARMv8.2 instructions, such as
# the atomics, these cores do not have), and the word list
WORDS=${WORDS:-$T/out/words/words.a13w}
[ -f "$WORDS" ] && echo "$(cat "$P/t510-words-ru/words.sha256")  $WORDS" | sha256sum -c --quiet ||
	die "no word list at $WORDS, or not the one of packaging/t510-words-ru/words.sha256 (words/phone/README.md, \"Build\")"
S=$W/t510-words-ru
make -s -C "$T/words/phone" B="$W/words-build" ARM_CFLAGS='-mcpu=cortex-a73.cortex-a53' arm >/dev/null ||
	die "the word engine does not build: sudo apt install libsystemd-dev:arm64"
aarch64-linux-gnu-objdump -d "$W/words-build/arm64/a13-words" "$W/words-build/arm64/a13-words-cli" |
	grep -qE '\s(cas|casa|casal|casl|ldadd[a-z]*|ldset[a-z]*|ldclr[a-z]*|ldeor[a-z]*|swp[a-z]*|ldapr[a-z]*|[su]dot)\s' &&
	die "the word engine has instructions the tablet's cores do not have"
install -D -m 755 "$W/words-build/arm64/a13-words" "$W/words-build/arm64/a13-words-cli" -t "$S/usr/libexec"
install -D -m 644 "$WORDS" "$S/usr/share/a13-words/words.a13w"
install -D -m 644 "$T/words/phone/dist/systemd/a13-words.service" "$S/usr/lib/systemd/user/a13-words.service"
install -D -m 644 "$T/words/phone/dist/systemd/org.a13.Words.service" \
	"$S/usr/share/dbus-1/services/org.a13.Words.service"
# the README where the unit's Documentation= points, as on the phone; the
# word list's licences and attribution with the package's copyright
install -D -m 644 "$T/words/phone/README.md" "$S/usr/share/doc/a13-words/README.md"
install -D -m 644 -t "$S/usr/share/doc/t510-words-ru" "$T/words/phone/LICENSES.md" \
	"$T/words/SOURCE" "$P/t510-words-ru/copyright"
mkdir -p "$S/DEBIAN"
install -m 755 "$P/t510-words-ru/postinst" "$P/t510-words-ru/prerm" "$S/DEBIAN/"
build "$S" "$P/t510-words-ru/control" -e "s/@VERSION@/$WORDS_VERSION/g"

# --- t510-face: face unlock (face/overlay, the engine of build-engine.sh)
F=$T/out/t510-face
[ -f "$F/a13-face-engine" ] && [ -f "$F/OPENCV" ] &&
	[ -z "$(find "$T/face/engine" -type f -newer "$F/a13-face-engine" -print -quit)" ] ||
	die "no a13-face-engine in out/t510-face, or older than face/engine: run packaging/t510-face/build-engine.sh"
S=$W/t510-face
mkdir -p "$S"
cp -a "$T/face/overlay/." "$S/"
find "$S" -name __pycache__ -prune -exec rm -rf {} +
install -m 755 "$F/a13-face-engine" "$S/usr/lib/a13-face/"
install -D -m 644 "$T/face/engine/README.models" "$S/usr/share/doc/t510-face/README.models"
find "$S" -type d -exec chmod 755 {} +
find "$S" -type f -exec chmod 644 {} +
chmod 755 "$S"/usr/lib/a13-face/{a13faced.py,a13-face-models,a13-face-pin,a13-face-engine}
python3 -m py_compile "$S"/usr/lib/a13-face/*.py && find "$S" -name __pycache__ -prune -exec rm -rf {} + ||
	die "face/overlay: a13-faced does not compile"
mkdir -p "$S/DEBIAN"
echo /etc/a13-face.conf > "$S/DEBIAN/conffiles"
install -m 755 "$P/t510-face/postinst" "$P/t510-face/prerm" "$P/t510-face/postrm" "$S/DEBIAN/"
build "$S" "$P/t510-face/control" -e "s/@VERSION@/$VERSION/g" -e "s/@OPENCV@/$(cat "$F/OPENCV")/g"

# --- t510-kernel: the boot image of the kernel tree as it is built now
if [ "$KERNEL" = 1 ]; then
IMAGE=$K/arch/arm64/boot/Image
[ -f "$BOOT" ] && [ -f "$IMAGE" ] || die "no kernel build (README.md, \"Building\")"
n=$(find "$K/.config" "$IMAGE" "$T/initramfs" "$T/tools/charger.c" "$T/tools/charger-font.c" \
	"$T/mainline/sboot-shim" -type f -newer "$BOOT" -print -quit)
[ -z "$n" ] || die "$BOOT is older than $n: run mainline/make-boot.sh initramfs"
# its initramfs starts Ubuntu: make-boot.sh without an argument packs the
# bring-up one (initramfs-phase0, stops after its report), INSTALL=1 the
# installer's; either would leave every tablet that takes the package hanging
python3 - "$BOOT" <<'EOF' || die "$BOOT does not start Ubuntu: run mainline/make-boot.sh initramfs"
import gzip, struct, sys
d = open(sys.argv[1], "rb").read()
kernel, _, ramdisk = struct.unpack_from("<3I", d, 8)
page = struct.unpack_from("<I", d, 36)[0]
off = page + (kernel + page - 1) // page * page
cpio = gzip.decompress(d[off:off + ramdisk])
files, i = {}, 0
while cpio[i:i + 6] == b"070701":  # newc: header, name, data, 4-byte aligned
    size, namesize = int(cpio[i + 54:i + 62], 16), int(cpio[i + 94:i + 102], 16)
    name = cpio[i + 110:i + 109 + namesize].decode().removeprefix("./")
    i = (i + 110 + namesize + 3) & ~3
    files[name] = cpio[i:i + size]
    i = (i + size + 3) & ~3
sys.exit(b"exec switch_root /newroot" not in files.get("init", b"") or "install" in files)
EOF
# no Samsung firmware built in: the published kernel reads it from the tablet
grep -qx 'CONFIG_EXTRA_FIRMWARE=""' "$K/.config" ||
	die "the kernel builds firmware in: $(grep '^CONFIG_EXTRA_FIRMWARE=' "$K/.config")"
KVER=$(make -s -C "$K" kernelversion)
BUILD=$(LC_ALL=C grep -a -o '#[0-9][0-9]* SMP PREEMPT' "$IMAGE" | head -n1 | tr -dc 0-9)
[ -n "$BUILD" ] || die "no build number (#N) in $IMAGE"
LC_ALL=C grep -aq "#$BUILD SMP PREEMPT" "$BOOT" || die "$BOOT does not hold build #$BUILD"
# a boot image made again around the same kernel build (another S-Boot shim
# or initramfs) is BUILD.N: packaging/t510-kernel/build says N for that build
PKGBUILD=$BUILD
R=$(sed -n 's/^\([0-9][0-9.]*\)$/\1/p' "$P/t510-kernel/build" 2>/dev/null | head -n1)
case $R in "$BUILD".[0-9]*) PKGBUILD=$R ;; esac
S=$W/t510-kernel
install -D -m 644 "$BOOT" "$S/usr/lib/t510/boot-mainline.img"
install -D -m 755 "$P/t510-kernel/postinst" "$S/DEBIAN/postinst"
install -D -m 755 "$P/t510-kernel/postrm" "$S/DEBIAN/postrm"
install -D -m 755 "$P/t510-kernel/t510-boot-image" "$S/usr/sbin/t510-boot-image"
install -D -m 644 -t "$S/usr/lib/systemd/system" \
	"$P/t510-kernel/t510-boot-confirm.service" "$P/t510-kernel/t510-boot-confirm.timer"
build "$S" "$P/t510-kernel/control" -e "s/@VERSION@/$KVER+$PKGBUILD/" \
	-e "s/@KERNEL@/$KVER/" -e "s/@BUILD@/$BUILD/"
fi

# --- t510-archive-keyring
S=$W/t510-archive-keyring
install -D -m 644 "$KEY" "$S/usr/share/keyrings/t510-archive-keyring.gpg"
install -D -m 644 "$P/t510-archive-keyring/t510.sources" "$S/etc/apt/sources.list.d/t510.sources"
mkdir -p "$S/DEBIAN"
echo /etc/apt/sources.list.d/t510.sources > "$S/DEBIAN/conffiles"
build "$S" "$P/t510-archive-keyring/control"

ls -la "$O"
echo DEBS_DONE
