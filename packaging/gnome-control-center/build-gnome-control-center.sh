#!/bin/bash
# Settings (gnome-control-center) with the phone port's own pages, for the
# tablet: Ubuntu's 1:50.3-0ubuntu0.3 with two patches, built for arm64 on
# the PC without root, the way packaging/mutter/build-libmutter.sh builds
# mutter (Ubuntu Base in a user namespace, the build through qemu-user).
# The version is Ubuntu's + "+t510.N"; overlay/etc/apt/preferences.d/
# t510-gnome keeps it also when Ubuntu publishes a newer one, until it is
# rebuilt on top of that.
#
# The patches (packaging/gnome-control-center/*.patch, in this order):
#  - cc-a13-panels.patch: the phone port's pages, the same file as the
#    phone's pkg/gnome-control-center/cc-a13-panels.patch (DEP-3 header
#    there): Appearance > Lock screen (none, a still, a moving loop or the
#    person's video; the tone), Face and unlock (org.a13.Face), Battery
#    (what used it: a13-battery-report --panel), and the phone's other
#    pages, which the tablet does not show.
#  - cc-t510-tablet.patch: the device profile decides (org.a13.phone
#    "device"): on the tablet no Assistant, Extras, Find my phone or lift
#    to wake; "tablet" where the phone's pages say "phone"; the face and
#    battery rows' desktop files and icons in this package.
# A page still shows only when what it talks to is installed: Face and
# unlock with the tablet's face service (org.a13.Face's D-Bus service
# file), Battery with t510-desktop's a13-battery-report.
#
#   packaging/gnome-control-center/build-gnome-control-center.sh
#
# Needs: Ubuntu Base 26.04.1 for arm64 in dl/ (BASE= for another path),
# qemu-user-binfmt, user namespaces with subuids (unshare --map-auto),
# network for Ubuntu's archive. Cost: about 30 minutes, 2.5 GB of disk
# while it runs (KEEP=1 keeps the chroot), JOBS= parallel jobs (default 6).
#
# Result in out/gnome-control-center/: the source's binary packages and
# their SHA256SUMS. The repository gets two of them (scripts/make-debs.sh
# copies them to out/debs/):
#   gnome-control-center_<ver>_arm64.deb      Settings with our pages
#   gnome-control-center-data_<ver>_all.deb   its data: the package depends
#                                             on it at >= its own version,
#                                             so both are ours
#
# A new Ubuntu version: set UBUNTU_VER and the three sums below (from
# resolute-updates' Sources index, which the archive key signs), T510REV
# back to 1, refresh both patches (the phone's README says how). The same
# Ubuntu version built again: T510REV + 1.
set -euo pipefail

T=$(cd "$(dirname "$0")/../.." && pwd)
HERE=$T/packaging/gnome-control-center
BASE=${BASE:-$T/dl/ubuntu-base-26.04.1-base-arm64.tar.gz}
EPOCH=1:
UBUNTU_VER=50.3-0ubuntu0.3
T510REV=${T510REV:-1}
VER=$UBUNTU_VER+t510.$T510REV
PATCHES="cc-a13-panels.patch
cc-t510-tablet.patch"
O=$T/out/gnome-control-center
POOL=http://archive.ubuntu.com/ubuntu/pool/main/g/gnome-control-center
SUMS="06eebb0fd3056c4d8d78bbd3754c96108f381d70b760da423c5024946944287c  gnome-control-center_50.3.orig.tar.xz
50b63fdfb8c51056fc9230120d0f6c6af66190271ec918806d05c7cd633f9bcd  gnome-control-center_$UBUNTU_VER.debian.tar.xz
28a04dcfb4cb8762749e24a2c59c66ea4ae588f3cec5c8cbc98641a2274610bf  gnome-control-center_$UBUNTU_VER.dsc"
R=$O/chroot

die() { echo "build-gnome-control-center: $*" >&2; exit 1; }
[ -f "$BASE" ] || die "no $BASE (cdimage.ubuntu.com/ubuntu-base/releases/26.04/release, check its SHA256SUMS)"
[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "no qemu-aarch64 binfmt (sudo apt install qemu-user-binfmt)"

mkdir -p "$O/dl" "$O/apt-cache/partial"
(cd "$O/dl" &&
	for f in $(awk '{ print $2 }' <<<"$SUMS"); do
		[ -f "$f" ] || curl -fsS -o "$f" "$POOL/$f"
	done &&
	sha256sum -c --quiet <<<"$SUMS") || die "the sources do not match their sums"

ENTRY=$(cat <<EOF
gnome-control-center ($EPOCH$VER) resolute; urgency=medium

  * SM-T510 (Galaxy Tab A 10.1) port, debian/patches/t510/:
    - cc-a13-panels.patch: the SM-A137F phone port's own pages (Lock
      screen, Face and unlock, Battery and the phone's others)
    - cc-t510-tablet.patch: on the tablet (org.a13.phone device) no
      Assistant, Extras, Find my phone or lift to wake; "tablet" in the
      pages' words; the face and battery rows' desktop files and icons

 -- SM-T510 port <root@localhost>  $(LC_ALL=C TZ=UTC date -R)
EOF
)

unshare --map-auto --map-root-user --mount --pid --fork --kill-child \
	env HERE="$HERE" O="$O" BASE="$BASE" R="$R" VER="$VER" UBUNTU_VER="$UBUNTU_VER" \
	PATCHES="$PATCHES" ENTRY="$ENTRY" JOBS="${JOBS:-6}" REUSE="${REUSE:-0}" \
	bash -euo pipefail -c '
umask 022
step() { echo "== $(date +%H:%M:%S) $*"; }
if [ "$REUSE" = 1 ] && [ -x "$R/usr/bin/dpkg-buildpackage" ]; then
	step "chroot kept from the last run"
	NEW=0
else
	[ ! -d "$R" ] || find "$R" -xdev -mindepth 1 -delete
	mkdir -p "$R"
	step "Ubuntu Base"
	tar -xzpf "$BASE" -C "$R" --numeric-owner
	NEW=1
fi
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
if [ "$NEW" = 1 ]; then
	ch sed -i "s/^Components: main restricted$/Components: main restricted universe/" /etc/apt/sources.list.d/ubuntu.sources
	ch apt-get update -q
	ch apt-get -y -q dist-upgrade
	ch apt-get -y -q install --no-install-recommends build-essential dpkg-dev
else
	ch apt-get update -q
fi
step "source $UBUNTU_VER -> $VER"
rm -rf "$R/build"
mkdir -p "$R/build"
cp "$O"/dl/gnome-control-center_* "$R/build/"
ch sh -c "cd /build && dpkg-source --no-check -x gnome-control-center_$UBUNTU_VER.dsc src"
S=$R/build/src
mkdir -p "$S/debian/patches/t510"
for p in $PATCHES; do
	cp "$HERE/$p" "$S/debian/patches/t510/"
	echo "t510/$p" >> "$S/debian/patches/series"
done
{ printf "%s\n\n" "$ENTRY"; cat "$S/debian/changelog"; } > "$S/debian/changelog.new"
mv "$S/debian/changelog.new" "$S/debian/changelog"
ch sh -c "cd /build/src && dpkg-source --before-build ." > "$O/patch.log" 2>&1 ||
	{ cat "$O/patch.log"; exit 1; }
step "build dependencies"
ch apt-get -y -q build-dep --no-install-recommends -P nocheck,nodoc /build/src
step "build ($JOBS jobs)"
ch sh -c "cd /build/src && DEB_BUILD_OPTIONS=\"nocheck nodoc parallel=$JOBS\" dpkg-buildpackage -b -us -uc -Pnocheck,nodoc" \
	> "$O/build.log" 2>&1 || { tail -60 "$O/build.log"; exit 1; }
rm -f "$O"/*.deb "$O"/*.ddeb
cp "$R"/build/*_"$VER"_*.deb "$R"/build/gnome-control-center_"$VER"_arm64.buildinfo "$O/"
step "done"
'
# the chroot belongs to subuids: delete it from a namespace of its own
[ "${KEEP:-0}" = 1 ] || unshare --map-auto --map-root-user find "$R" -xdev -mindepth 1 -delete
(cd "$O" && sha256sum ./*"_${VER}"_*.deb > "SHA256SUMS-$VER" && cat "SHA256SUMS-$VER")
echo GCC_DONE
