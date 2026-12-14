#!/bin/bash
# a13-face-engine for the tablet (face/engine, own code): built on the PC
# with the arm64 cross compiler against Ubuntu's OpenCV 4.10 for arm64, the
# headers and libraries of the archive's packages fetched with
# `apt-get download` and unpacked (nothing installed: the PC's dpkg needs
# arm64 as a foreign architecture, `dpkg --add-architecture arm64`, and an
# apt source for it, which the arm64 X libraries of make-debs.sh need too).
# scripts/make-debs.sh puts the result into t510-face.
#
#   packaging/t510-face/build-engine.sh
#
# Result: out/t510-face/a13-face-engine (stripped), and
# out/t510-face/OPENCV: the OpenCV version it was built with (t510-face
# depends on its libraries).
set -euo pipefail

T=$(cd "$(dirname "$0")/../.." && pwd)
O=$T/out/t510-face
DEV="libopencv-core-dev libopencv-imgproc-dev libopencv-objdetect-dev libopencv-video-dev
libopencv-calib3d-dev libopencv-features2d-dev libopencv-flann-dev"
LIBS="libopencv-core410 libopencv-imgproc410 libopencv-objdetect410 libopencv-video410
libopencv-calib3d410"

die() { echo "build-engine: $*" >&2; exit 1; }
command -v aarch64-linux-gnu-g++ >/dev/null || die "no aarch64-linux-gnu-g++ (sudo apt install g++-aarch64-linux-gnu)"

rm -rf "$O/dl" "$O/sysroot" "$O/build"
mkdir -p "$O/dl" "$O/sysroot"
# shellcheck disable=SC2046
(cd "$O/dl" && apt-get -q download $(for p in $DEV $LIBS; do echo "$p:arm64"; done) >/dev/null) ||
	die "apt-get download failed: arm64 packages known to apt? (apt-cache policy libopencv-core410:arm64)"
for d in "$O"/dl/*.deb; do dpkg-deb -x "$d" "$O/sysroot"; done
VER=$(dpkg-deb -f "$(ls "$O"/dl/libopencv-core410_*_arm64.deb)" Version)
make -s -C "$T/face/engine" B="$O/build" INC="$O/sysroot/usr/include" \
	LIB="$O/sysroot/usr/lib/aarch64-linux-gnu" arm
install -m 755 "$O/build/arm64/a13-face-engine" "$O/a13-face-engine"
echo "$VER" > "$O/OPENCV"
rm -rf "$O/build"
file "$O/a13-face-engine"
echo "built against OpenCV $VER"
