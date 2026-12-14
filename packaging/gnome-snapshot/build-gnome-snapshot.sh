#!/bin/bash
# «Камера» for the tablet: Ubuntu's GNOME Snapshot 50.0-0ubuntu1 with the
# patches of the SM-A137F (phone) port of the same author and one of the
# tablet's own, built for arm64 on the PC without root. The package goes
# to our apt repository as Ubuntu's version + "+t510.N"
# (overlay/etc/apt/preferences.d/t510-gnome-snapshot keeps it also when
# Ubuntu publishes a newer one, until we rebuild on top). It is the
# tablet's only camera program (the Xfce session's t510-camera went in
# 0.15.0).
#
# The patches (packaging/gnome-snapshot/*.patch), in this order:
#  - snapshot-a13-names.patch: IMG_20261207_184719.jpg and
#    VID_20261207_184719.webm, _1, _2 in the same second
#  - snapshot-a13-trash.patch: Delete moves to the Trash, the toast has
#    Undo
#  - snapshot-a13-shotwell.patch: the thumbnail opens the newest picture
#    in Shotwell's library if a Shotwell of ours is there; otherwise (the
#    tablet now) Snapshot's own viewer, as before
#  - snapshot-a13-modes.patch: Photo / Video as words above the shutter,
#    QR as a button of its own
#  - snapshot-a13-still.patch: full-size photos and tap to focus through
#    libcamera's still socket and a13-still (the tablet's libcamera has
#    them since +t510.7; without the socket the photo is a frame of the
#    viewfinder, as upstream's, and a tap does nothing); nothing waits in
#    the window (a spinner on the thumbnail, a close hides at once)
#  - snapshot-t510-cameras.patch: the tablet's own: the viewfinder at
#    1280x720 (30 frames a second), VP8 in real time (no H.264 encoder
#    here), the picture and the files turned with the screen (landscape)
#  - snapshot-t510-still.patch: the tablet's own: the photo developed by
#    /usr/libexec/snapshot/t510-still (tools/t510-still.c, built here by
#    debian/rules; libjpeg-dev added to the build dependencies), turned
#    with the screen; a tap to focus through the turned picture
#  - snapshot-t510-viewfinder.patch: the tablet's own: the viewfinder's
#    frames turned (and a front camera's mirrored) on the CPU by a filter
#    of ours, T510Turn, so GTK's cairo renderer draws them upright (a
#    turned texture cost it 210 ms a frame); the files' turn by it too
# The phone's snapshot-a13-no-ru-mo.patch is left out: the phone's image
# brings its own snapshot.mo, the tablet gets it from the package: ru.po
# (the phone's translation) replaces upstream's po/ru.po.
#
#   packaging/gnome-snapshot/build-gnome-snapshot.sh
#
# Needs: Ubuntu Base 26.04.1 for arm64 in dl/ (BASE= for another path),
# qemu-user-binfmt (qemu-aarch64 in /proc/sys/fs/binfmt_misc), user
# namespaces with subuids (unshare --map-auto), network for Ubuntu's
# archive. Cost: about 30 minutes on 16 threads (Rust under qemu), 350 MB
# of downloads (kept in out/gnome-snapshot/apt-cache), 3 GB of disk while
# it runs (KEEP=1 keeps the chroot).
#
# Result in out/gnome-snapshot/: gnome-snapshot_<ver>_arm64.deb and its
# SHA256SUMS; scripts/make-debs.sh copies it to out/debs/.
#
# A new Ubuntu version of Snapshot: set UBUNTU_VER and the three sums below
# (from resolute-updates' Sources index, which the archive key signs), set
# T510REV back to 1, check that the patches still apply. The same Ubuntu
# version built again: T510REV + 1.
set -euo pipefail

T=$(cd "$(dirname "$0")/../.." && pwd)
HERE=$T/packaging/gnome-snapshot
BASE=${BASE:-$T/dl/ubuntu-base-26.04.1-base-arm64.tar.gz}
UBUNTU_VER=50.0-0ubuntu1
T510REV=${T510REV:-3}
VER=$UBUNTU_VER+t510.$T510REV
PATCHES="snapshot-a13-names.patch
snapshot-a13-trash.patch
snapshot-a13-shotwell.patch
snapshot-a13-modes.patch
snapshot-a13-still.patch
snapshot-t510-cameras.patch
snapshot-t510-still.patch
snapshot-t510-viewfinder.patch"
O=$T/out/gnome-snapshot
POOL=http://archive.ubuntu.com/ubuntu/pool/main/g/gnome-snapshot
SUMS="323bb12f091967124db0a2e6922c33df64630df2c5e8cc402b591782f06d50c4  gnome-snapshot_50.0.orig.tar.bz2
a41b278a9cbe1a42ae70961232153800bb2cb73903483bbb3d43496a017e938e  gnome-snapshot_$UBUNTU_VER.debian.tar.xz
69f148ae8e27416a3267c76c6a0ff8b6c12e38ab9f0f228cdb1d341279b5951d  gnome-snapshot_$UBUNTU_VER.dsc"
R=$O/chroot

die() { echo "build-gnome-snapshot: $*" >&2; exit 1; }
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
gnome-snapshot ($VER) resolute; urgency=medium

  * SM-T510 (Galaxy Tab A 10.1) port, debian/patches/t510/:
    - snapshot-a13-names.patch, snapshot-a13-trash.patch,
      snapshot-a13-shotwell.patch, snapshot-a13-modes.patch,
      snapshot-a13-still.patch: the SM-A137F port's (file names, the
      Trash, Shotwell, the modes as words, full-size stills where
      libcamera has its still socket)
    - snapshot-t510-cameras.patch: the viewfinder at 1280x720 (30
      frames a second), VP8 in real time, the picture and the files
      turned with the screen
    - snapshot-t510-still.patch: photos at the sensors' full size,
      developed by t510-still and turned with the screen; tap to focus
      on the turned picture
    - snapshot-t510-viewfinder.patch: the viewfinder's frames turned and
      mirrored on the CPU (aperture's T510Turn filter) and drawn upright,
      as GTK's cairo renderer draws a turned texture about nine times
      slower; the files turned by the same filter
  * debian/t510/t510-still.c (the port's tools/t510-still.c), built into
    /usr/libexec/snapshot/t510-still; Build-Depends: libjpeg-dev
  * po/ru.po: the SM-A137F port's Russian

 -- SM-T510 port <root@localhost>  $(LC_ALL=C TZ=UTC date -R)
EOF
)

# Ubuntu Base in a user namespace (root inside, the user outside), the
# build in it through qemu-user; no tests, no documentation
unshare --map-auto --map-root-user --mount --pid --fork --kill-child \
	env HERE="$HERE" STILL="$T/tools/t510-still.c" O="$O" BASE="$BASE" R="$R" VER="$VER" UBUNTU_VER="$UBUNTU_VER" \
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
cp "$O"/dl/gnome-snapshot_* "$R/build/"
ch sh -c "cd /build && dpkg-source --no-check -x gnome-snapshot_$UBUNTU_VER.dsc src"
S=$R/build/src
mkdir -p "$S/debian/patches/t510"
for p in $PATCHES; do
	cp "$HERE/$p" "$S/debian/patches/t510/"
	echo "t510/$p" >> "$S/debian/patches/series"
done
cp "$HERE/ru.po" "$S/po/ru.po"
# the developer of the photos, built with the package flags; its libjpeg
# dependency comes from dh_shlibdeps
mkdir -p "$S/debian/t510"
cp "$STILL" "$S/debian/t510/"
sed -i "s/^ libseccomp-dev,\$/ libseccomp-dev,\n libjpeg-dev,/" "$S/debian/control"
grep -q "^ libjpeg-dev,\$" "$S/debian/control"
cat >> "$S/debian/rules" <<"RULES"

execute_after_dh_auto_install:
	mkdir -p debian/gnome-snapshot/usr/libexec/snapshot
	$(CC) $(CPPFLAGS) $(CFLAGS) -Wall $(LDFLAGS) \
		-o debian/gnome-snapshot/usr/libexec/snapshot/t510-still \
		debian/t510/t510-still.c -ljpeg -lm -lpthread
RULES
{ printf "%s\n\n" "$ENTRY"; cat "$S/debian/changelog"; } > "$S/debian/changelog.new"
mv "$S/debian/changelog.new" "$S/debian/changelog"
step "build dependencies"
ch apt-get -y -q build-dep --no-install-recommends -P nocheck,nodoc /build/src
step "build ($JOBS jobs)"
ch sh -c "cd /build/src && DEB_BUILD_OPTIONS=\"nocheck nodoc parallel=$JOBS\" dpkg-buildpackage -B -us -uc -Pnocheck,nodoc" \
	> "$O/build.log" 2>&1 || { tail -60 "$O/build.log"; exit 1; }
rm -f "$O"/*.deb "$O"/*.ddeb
cp "$R"/build/*_"$VER"_arm64.*deb "$R"/build/gnome-snapshot_"$VER"_arm64.buildinfo "$O/"
step "done"
'
# the chroot belongs to subuids: delete it from a namespace of its own
[ "${KEEP:-0}" = 1 ] || unshare --map-auto --map-root-user find "$R" -xdev -mindepth 1 -delete
(cd "$O" && sha256sum ./gnome-snapshot_"${VER}"_arm64.deb > "SHA256SUMS-$VER" && cat "SHA256SUMS-$VER")
echo SNAPSHOT_DONE
