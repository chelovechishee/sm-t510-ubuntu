#!/bin/bash
# Ubuntu's mutter with three fixes for the tablet's GNOME session, built for
# arm64 on the PC without root. The packages go to our apt repository with
# the version Ubuntu's + "+t510.N", so apt prefers them to the archive's of
# the same Ubuntu version (overlay/etc/apt/preferences.d/t510-mutter keeps
# them also when Ubuntu publishes a newer one, until we rebuild on top).
#
# The fixes (packaging/mutter/*.patch):
#  - wayland-touch-Do-not-crash-on-empty-focus-surface.patch: upstream's
#    commit 13ed6caed458 (LP: #2169630). A touch that GNOME Shell takes
#    over for a gesture leaves a touch without a surface; an app that then
#    asks for a grab with its serial (dragging a header bar by touch)
#    crashed the whole session. On a touch-only tablet that is a daily
#    gesture.
#  - constraints-Keep-popups-that-fit-nowhere-on-the-work-area.patch: a
#    popup with no room on either side of its parent (a submenu of a wide
#    menu on a narrow screen) got a garbage position and closed at once;
#    it is slid back onto the screen instead.
#  - cursor-renderer-Show-nothing-for-a-hidden-pointer.patch: on a
#    touch-only screen an arrow stayed at the pointer's start position
#    (the lock screen too), though the pointer was hidden: the renderer
#    was handed the sprite's cursor along a path that did not ask whether
#    the pointer is shown.
# All come from the SM-A137F (phone) port of the same author, where they
# run since 2026-11-27.
#
#   packaging/mutter/build-libmutter.sh
#
# Needs: Ubuntu Base 26.04.1 for arm64 in dl/ (BASE= for another path),
# qemu-user-binfmt (qemu-aarch64 in /proc/sys/fs/binfmt_misc), user
# namespaces with subuids (unshare --map-auto), network for Ubuntu's
# archive. Cost: about 30 minutes on 16 threads, 280 MB of downloads (kept
# in out/mutter/apt-cache), 2.2 GB of disk while it runs (KEEP=1 keeps the
# chroot).
#
# Result in out/mutter/: every binary package of the source and its
# SHA256SUMS. The repository gets two of them (scripts/make-debs.sh copies
# them to out/debs/):
#   libmutter-18-0_<ver>_arm64.deb   the library with the fixes
#   gir1.2-mutter-18_<ver>_arm64.deb its introspection data: Depends on
#                                    libmutter-18-0 (= <ver>), so it has to
#                                    come with it
# mutter-common and mutter-common-bin only need ">= 50~beta" and stay
# Ubuntu's.
#
# A new Ubuntu version of mutter: set UBUNTU_VER and the three sums below
# (from resolute-updates' Sources index, which the archive key signs), set
# T510REV back to 1, check that both patches still apply, and read Ubuntu's
# changelog: once it closes LP: #2169630 the touch patch goes. The same
# Ubuntu version built again: T510REV + 1.
set -euo pipefail

T=$(cd "$(dirname "$0")/../.." && pwd)
HERE=$T/packaging/mutter
BASE=${BASE:-$T/dl/ubuntu-base-26.04.1-base-arm64.tar.gz}
UBUNTU_VER=50.1-0ubuntu2.6
T510REV=${T510REV:-2}
VER=$UBUNTU_VER+t510.$T510REV
PATCHES="wayland-touch-Do-not-crash-on-empty-focus-surface.patch
constraints-Keep-popups-that-fit-nowhere-on-the-work-area.patch
cursor-renderer-Show-nothing-for-a-hidden-pointer.patch"
O=$T/out/mutter
POOL=http://archive.ubuntu.com/ubuntu/pool/main/m/mutter
SUMS="9344502ce473f788795f26b45f8b8ff53c0a36b867470d705a11a3ee0911021e  mutter_50.1.orig.tar.xz
12e9a0e691777d84ed13d6c228afb293bf70eef3c658add12f2c4e18a5493d4b  mutter_$UBUNTU_VER.debian.tar.xz
f8fb3759c5f1739b5df6e90013f7873dc22639060868cb3a6517e78870cb574c  mutter_$UBUNTU_VER.dsc"
R=$O/chroot

die() { echo "build-libmutter: $*" >&2; exit 1; }
[ -f "$BASE" ] || die "no $BASE (cdimage.ubuntu.com/ubuntu-base/releases/26.04/release, check its SHA256SUMS)"
[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "no qemu-aarch64 binfmt (sudo apt install qemu-user-binfmt)"

mkdir -p "$O/dl" "$O/apt-cache/partial"
(cd "$O/dl" &&
	for f in $(awk '{ print $2 }' <<<"$SUMS"); do
		[ -f "$f" ] || curl -fsS -o "$f" "$POOL/$f"
	done &&
	sha256sum -c --quiet <<<"$SUMS") || die "the sources do not match their sums"

# a changelog entry of ours on top of Ubuntu's
ENTRY=$(cat <<EOF
mutter ($VER) resolute; urgency=medium

  * SM-T510 (Galaxy Tab A 10.1) port, debian/patches/t510/:
    - wayland-touch-Do-not-crash-on-empty-focus-surface.patch (upstream
      13ed6caed458): no NULL dereference in touch_can_grab_surface()
      after a touch cancel (LP: #2169630)
    - constraints-Keep-popups-that-fit-nowhere-on-the-work-area.patch: a
      popup with no room on either side of its parent is slid onto the
      work area instead of getting a garbage position and being dismissed
    - cursor-renderer-Show-nothing-for-a-hidden-pointer.patch: no arrow
      left on a touch-only screen (the lock screen) while the pointer is
      hidden

 -- SM-T510 port <root@localhost>  $(LC_ALL=C TZ=UTC date -R)
EOF
)

# Ubuntu Base in a user namespace (root inside, the user outside), the
# build in it through qemu-user; no tests, no documentation
unshare --map-auto --map-root-user --mount --pid --fork --kill-child \
	env HERE="$HERE" O="$O" BASE="$BASE" R="$R" VER="$VER" UBUNTU_VER="$UBUNTU_VER" \
	PATCHES="$PATCHES" ENTRY="$ENTRY" JOBS="$(nproc)" \
	bash -euo pipefail -c '
umask 022
step() { echo "== $(date +%H:%M:%S) $*"; }
[ ! -d "$R" ] || find "$R" -xdev -mindepth 1 -delete
mkdir -p "$R"
step "Ubuntu Base"
tar -xzpf "$BASE" -C "$R" --numeric-owner
mount --rbind /dev "$R/dev"
mount -t proc proc "$R/proc"
mount -t tmpfs tmpfs "$R/tmp"
mount -t tmpfs tmpfs "$R/run"
mount --bind "$O/apt-cache" "$R/var/cache/apt/archives"
cp -L /etc/resolv.conf "$R/etc/resolv.conf"
printf "#!/bin/sh\nexit 101\n" > "$R/usr/sbin/policy-rc.d"
chmod 755 "$R/usr/sbin/policy-rc.d"
ch() { chroot "$R" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin \
	DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 HOME=/root "$@"; }
step "apt"
ch sed -i "s/^Components: main restricted$/Components: main restricted universe/" /etc/apt/sources.list.d/ubuntu.sources
ch apt-get update -q
ch apt-get -y -q dist-upgrade
ch apt-get -y -q install --no-install-recommends build-essential dpkg-dev
step "source $UBUNTU_VER -> $VER"
mkdir -p "$R/build"
cp "$O"/dl/mutter_* "$R/build/"
ch sh -c "cd /build && dpkg-source --no-check -x mutter_$UBUNTU_VER.dsc src"
S=$R/build/src
mkdir -p "$S/debian/patches/t510"
for p in $PATCHES; do
	cp "$HERE/$p" "$S/debian/patches/t510/"
	echo "t510/$p" >> "$S/debian/patches/series"
done
{ printf "%s\n\n" "$ENTRY"; cat "$S/debian/changelog"; } > "$S/debian/changelog.new"
mv "$S/debian/changelog.new" "$S/debian/changelog"
step "build dependencies"
ch apt-get -y -q build-dep --no-install-recommends -P nocheck /build/src
step "build ($JOBS jobs)"
ch sh -c "cd /build/src && DEB_BUILD_OPTIONS=\"nocheck nodoc parallel=$JOBS\" dpkg-buildpackage -B -us -uc -Pnocheck" \
	> "$O/build.log" 2>&1 || { tail -40 "$O/build.log"; exit 1; }
rm -f "$O"/*.deb "$O"/*.ddeb
cp "$R"/build/*_"$VER"_arm64.*deb "$R"/build/mutter_"$VER"_arm64.buildinfo "$O/"
step "done"
'
# the chroot belongs to subuids: delete it from a namespace of its own
[ "${KEEP:-0}" = 1 ] || unshare --map-auto --map-root-user find "$R" -xdev -mindepth 1 -delete
(cd "$O" && sha256sum ./*"_${VER}_arm64.deb" > "SHA256SUMS-$VER" && cat "SHA256SUMS-$VER")
echo MUTTER_DONE
