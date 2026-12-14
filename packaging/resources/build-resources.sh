#!/bin/bash
# «Ресурсы» / Resources for the tablet: Ubuntu's resources 1.10.2-0ubuntu3.1
# with patches that make it see an Arm SoC (the same patches are in the
# SM-A137F (phone) port's pkg/resources), built for arm64 on the PC without
# root. The package goes to our apt repository as Ubuntu's version +
# "+t510.N" (overlay/etc/apt/preferences.d/t510-gnome keeps it also when
# Ubuntu publishes a newer one, until we rebuild on top).
#
# The patches (packaging/resources/*.patch), in this order:
#  - resources-cpu-clusters.patch: "6× Cortex-A53 + 2× Cortex-A73", all 8
#    physical cores, the big cores' max clock (lscpu prints a block per
#    core type; upstream read the first one only)
#  - resources-cpu-soc-thermal.patch: the CPU temperature also from zones
#    named cpu*-thermal or soc-thermal (the phone has soc-thermal only)
#  - resources-gpu-render-only.patch: no display controller (exynos7885-
#    decon, mediatek-drm) in the GPU list, only cards with a render node
#  - resources-gpu-panfrost.patch: "Mali-G71 MP2" by Arm, the clock and
#    the max clock from devfreq, the temperature from gpu*-thermal, no
#    video memory or video engine of its own
#  - resources-processes-panfrost.patch: the apps' and processes' GPU
#    memory from panfrost's fdinfo, their GPU usage too while panfrost's
#    profiling is on (a13-gpu-top turns it on), else N/A, never a false 0 %
#  - resources-drives-mmc.patch: the eMMC's and the SD card's names, the SD
#    card as flash storage, not eMMC
#  - resources-print-hardware.patch: `resources --print-hardware` prints
#    the CPU, GPU and drive pages as text and exits (no window)
# No new translatable strings: the Russian comes from Ubuntu's language
# packs as before.
#
#   packaging/resources/build-resources.sh
#
# Needs: Ubuntu Base 26.04.1 for arm64 in dl/ (BASE= for another path),
# qemu-user-binfmt (qemu-aarch64 in /proc/sys/fs/binfmt_misc), user
# namespaces with subuids (unshare --map-auto), network for Ubuntu's
# archive. Cost: Rust under qemu, about an hour on 16 threads, the
# downloads kept in out/resources/apt-cache, about 5 GB of disk while it
# runs (KEEP=1 keeps the chroot).
#
# Result in out/resources/: resources_<ver>_arm64.deb and its SHA256SUMS;
# scripts/make-debs.sh copies it to out/debs/.
#
# A new Ubuntu version of Resources: set UBUNTU_VER and the three sums
# below (from resolute-updates' Sources index, which the archive key signs),
# set T510REV back to 1, check that the patches still apply. The same Ubuntu
# version built again: T510REV + 1.
set -euo pipefail
T=$(cd "$(dirname "$0")/../.." && pwd)
HERE=$T/packaging/resources
BASE=${BASE:-$T/dl/ubuntu-base-26.04.1-base-arm64.tar.gz}
UBUNTU_VER=1.10.2-0ubuntu3.1
T510REV=${T510REV:-1}
VER=$UBUNTU_VER+t510.$T510REV
PATCHES="resources-cpu-clusters.patch
resources-cpu-soc-thermal.patch
resources-gpu-render-only.patch
resources-gpu-panfrost.patch
resources-processes-panfrost.patch
resources-drives-mmc.patch
resources-print-hardware.patch"
O=$T/out/resources
POOL=http://archive.ubuntu.com/ubuntu/pool/main/r/resources
SUMS="aeaa9440831d1a2b839b5f005854a11d0becc9f2fc14e997b7f4166bf27b4c41  resources_1.10.2.orig.tar.gz
c974baa8daf5b7869e9780f471e56b7d49e9c7ffa537187950b24f865bc1eb6f  resources_$UBUNTU_VER.debian.tar.xz
77f66037d178add27fd461e3d5babdf6c9e0c0ec5fca69fb1672a14299629c82  resources_$UBUNTU_VER.dsc"
R=$O/chroot

die() { echo "build-resources: $*" >&2; exit 1; }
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
resources ($VER) resolute; urgency=medium

  * SM-T510 (Galaxy Tab A 10.1) and SM-A137F ports, debian/patches/t510/:
    - resources-cpu-clusters.patch: every core type of a hybrid CPU
    - resources-cpu-soc-thermal.patch: zones named cpu*-thermal or
      soc-thermal for the CPU temperature
    - resources-gpu-render-only.patch: no display controllers as GPUs
    - resources-gpu-panfrost.patch: Arm Mali GPUs driven by panfrost
    - resources-processes-panfrost.patch: panfrost's fdinfo for the apps'
      and processes' GPU usage and memory
    - resources-drives-mmc.patch: MMC names, SD cards as flash storage
    - resources-print-hardware.patch: --print-hardware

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
cp "$O"/dl/resources_* "$R/build/"
ch sh -c "cd /build && dpkg-source --no-check -x resources_$UBUNTU_VER.dsc src"
S=$R/build/src
mkdir -p "$S/debian/patches/t510"
for p in $PATCHES; do
	cp "$HERE/$p" "$S/debian/patches/t510/"
	echo "t510/$p" >> "$S/debian/patches/series"
done
{ printf "%s\n\n" "$ENTRY"; cat "$S/debian/changelog"; } > "$S/debian/changelog.new"
mv "$S/debian/changelog.new" "$S/debian/changelog"
step "build dependencies"
ch apt-get -y -q build-dep --no-install-recommends -P nocheck,nodoc /build/src
step "build ($JOBS jobs)"
ch sh -c "cd /build/src && DEB_BUILD_OPTIONS=\"nocheck nodoc parallel=$JOBS\" dpkg-buildpackage -B -us -uc -Pnocheck,nodoc" \
	> "$O/build.log" 2>&1 || { tail -60 "$O/build.log"; exit 1; }
rm -f "$O"/*.deb "$O"/*.ddeb
cp "$R"/build/*_"$VER"_arm64.*deb "$R"/build/resources_"$VER"_arm64.buildinfo "$O/"
step "done"
'
# the chroot belongs to subuids: delete it from a namespace of its own
[ "${KEEP:-0}" = 1 ] || unshare --map-auto --map-root-user find "$R" -xdev -mindepth 1 -delete
(cd "$O" && sha256sum ./resources_"${VER}"_arm64.deb > "SHA256SUMS-$VER" && cat "SHA256SUMS-$VER")
echo RESOURCES_DONE
