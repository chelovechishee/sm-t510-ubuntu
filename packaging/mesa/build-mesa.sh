#!/bin/bash
# Ubuntu's Mesa with shader derivatives that work on the Mali-G71 and window
# buffers it renders whole, built for arm64 on the PC without root. The packages go to our apt repository with
# Ubuntu's version + "+t510.N" (overlay/etc/apt/preferences.d/t510-gnome keeps
# them, as for mutter).
#
# The fix: on the G71 r0p0 (Bifrost v6) the lane exchange the compiler uses
# for dFdx/dFdy/fwidth (CLPER_OLD) reads 0, so every derivative was -value:
# GTK4's GL renderer lost all text (its glyph coverage divides by fwidth) and
# drew blurred squares for rounded corners; WebKitGTK and Firefox draw with
# the same kind of shaders. The G71 has derivative instructions of its own,
# DELTA (the fine derivative along an axis) and DAVG (its average over the
# quad, the coarse one). Three patches, in this order:
#   mesa-kusma-560899f1-g71-delta-davg.patch
#                     Erik Faye-Lund's Mesa commit 560899f1 (branch
#                     pan-g71-derivatives of gitlab.freedesktop.org/kusma/mesa)
#                     as he wrote it: the encoding of DELTA_X/Y and DAVG_X/Y,
#                     their scheduling and helper-invocation metadata
#   mesa-26.2-g71-delta-derivatives.patch
#                     ours: quirk BIFROST_NO_CLPER (G71 only), fine dFdx/dFdy
#                     = DELTA_axis, coarse = DAVG_axis(DELTA_axis)
#   mesa-26.2-g71-no-wide-afbc-rt.patch
#                     ours (+t510.4): on v6 render targets get 16x16 AFBC,
#                     not 32x8; with 32x8 a window whose width has an odd
#                     number of 16-pixel columns faulted the fragment job
#                     (DATA_INVALID_FAULT) and showed black 16x16 squares
#                     along its right and bottom edge
# Before +t510.3 the derivative fix was a NIR pass that evaluated the
# operand again for the neighbouring pixel (+t510.1, 1.0.0), which left a
# value carried through a loop with the derivative 0.
#
#   packaging/mesa/build-mesa.sh
#
# Steps: Ubuntu's source package (sums below), the patches, Mesa's native CL
# tools (mesa_clc, panfrost_compile) for the PC, then libgallium for arm64
# cross-compiled (Panfrost, llvmpipe, softpipe; LLVM 22 for arm64 from
# Ubuntu's llvm-22/llvm-22-dev unpacked into out/mesa/sysroot-llvm, its
# llvm-config run through qemu-aarch64). Only libgallium differs from
# Ubuntu's build; Ubuntu's own arm64 packages are repacked around it:
#   mesa-libgallium   the library, ours (same file name, so Ubuntu's
#                     libEGL_mesa/libGLX_mesa/libgbm load it)
#   libegl-mesa0 libgbm1 libglx-mesa0 libgl1-mesa-dri libgbm-dev
#                     Ubuntu's files unchanged; they depend on each other
#                     with "(= version)", so they get the new version too
# Our libgallium has the drivers the tablet uses: panfrost (with kmsro for
# the Exynos display), llvmpipe and softpipe; Ubuntu's also has radeonsi,
# nouveau, zink, freedreno, etc. for other hardware. mesa-libgallium keeps
# Ubuntu's Depends, a superset of what ours links.
#
# Needs (PC): meson, ninja, aarch64-linux-gnu-gcc/g++, llvm/clang/libclc/
# SPIRV-LLVM-Translator/spirv-tools 21 (amd64), libllvm22:arm64 (the
# runtime that llvm-config and the link need), qemu-user-binfmt, gpgv +
# ubuntu-keyring, and the arm64 -dev packages listed in mainline/README.md
# (libdrm, expat, zlib, zstd, xcb/X11, xshmfence, wayland,
# wayland-egl-backend, glvnd). Cost: about 10 minutes on 16 threads, 140 MB
# of downloads, 3 GB of disk in out/mesa.
#
# Result in out/mesa/debs: the six packages and SHA256SUMS; scripts/make-debs.sh
# takes them from there (MESA_DEBS=DIR for another place), and t510-desktop
# depends on their version. The steps of an Ubuntu update: docs/maintenance.md,
# "Mesa".
#
# A new Ubuntu version of Mesa: set UBUNTU_VER, the source sums (its .dsc)
# and the binary package sums (resolute-updates' main/binary-arm64/Packages
# of ports.ubuntu.com, signed by InRelease), check that the patches apply
# and which LLVM libgallium links (LLVM_VER, LLVM_SUMS from universe), set
# T510REV back to 1. The same Ubuntu version built again: T510REV + 1.
set -euo pipefail

T=$(cd "$(dirname "$0")/../.." && pwd)
HERE=$T/packaging/mesa
O=${MESA_BUILD:-$T/out/mesa}
UBUNTU_VER=26.2.4-1ubuntu1~26.04.1
UPSTREAM=${UBUNTU_VER%%-*}
# +t510.2 was a hybrid (DELTA for dFdy, the NIR pass for dFdx), never built
T510REV=${T510REV:-4}
VER=$UBUNTU_VER+t510.$T510REV
LLVM_VER=1:22.1.2-1ubuntu1
PATCHES=("$HERE/mesa-kusma-560899f1-g71-delta-davg.patch" "$HERE/mesa-26.2-g71-delta-derivatives.patch"
	"$HERE/mesa-26.2-g71-no-wide-afbc-rt.patch")
ARCHIVE=http://archive.ubuntu.com/ubuntu
PORTS=http://ports.ubuntu.com/ubuntu-ports
SRC_SUMS="bce5f7fbebb934373b86c999a064d52fb5065878dc57f287f95346648ec832e9  mesa_$UPSTREAM.orig.tar.xz
6d28d333fca5ca097e9a0066aaa33a6d9543d401477c78bb7af79c8f5ddca077  mesa_$UBUNTU_VER.debian.tar.xz
ecdaf1d2c13b2acf51245b88d56f2bcade8af029e3cf1a8224bfaeb936bf0705  mesa_$UBUNTU_VER.dsc"
DEB_SUMS="8d8547f8ab31c496c1fd371fad5ee90ce9ca5a1c8ef1bc9a6f8edaba3f7e78ba  mesa-libgallium_${UBUNTU_VER}_arm64.deb
1fb26d33eeff3675c60e7d803cfda1d831a8e73ff8021658ce641d022ebcdb2a  libegl-mesa0_${UBUNTU_VER}_arm64.deb
420989c823c229e127addd7fe0ade5cd64680684aaedd27b833102edd3ce1824  libgbm1_${UBUNTU_VER}_arm64.deb
7bde562758aa577dbf116de59ba9b6f63eaec370f7806048fe1c119bbd55a4d3  libglx-mesa0_${UBUNTU_VER}_arm64.deb
f0571ed50b2df358d4cd1532967083c932be52ce162a3d81bd5c668118f3aecb  libgl1-mesa-dri_${UBUNTU_VER}_arm64.deb
e01304873727f1d18702f637b5277418404f7bbd62284b16239c97593490fc3a  libgbm-dev_${UBUNTU_VER}_arm64.deb"
LLVM_SUMS="bdc25e6e8de8130b65ed4fba7a81294931b9de5003afecd22f997e49c6f33c20  llvm-22-dev_${LLVM_VER#1:}_arm64.deb
9dbf788533259b3e262708873462e5653661d145d0fd440322288bfe302b42d6  llvm-22_${LLVM_VER#1:}_arm64.deb"

die() { echo "build-mesa: $*" >&2; exit 1; }
step() { echo "== $(date +%H:%M:%S) $*"; }
[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "no qemu-aarch64 binfmt (sudo apt install qemu-user-binfmt)"
[ "$(dpkg-query -W -f '${Version}' libllvm22:arm64 2>/dev/null)" = "$LLVM_VER" ] ||
	die "needs libllvm22:arm64 $LLVM_VER on the PC (sudo apt install libllvm22:arm64)"

# fetch DIR URL SUMS: the files named in SUMS from URL into DIR, checked
fetch() {
	local dir=$1 url=$2 sums=$3 f
	mkdir -p "$dir"
	(cd "$dir" &&
		for f in $(awk '{ print $2 }' <<<"$sums"); do
			[ -f "$f" ] || curl -fsS -o "$f" "$url/${f//\~/%7E}"
		done &&
		sha256sum -c --quiet <<<"$sums")
}

step "Ubuntu's source $UBUNTU_VER"
fetch "$O/dl" "$ARCHIVE/pool/main/m/mesa" "$SRC_SUMS" || die "the sources do not match their sums"
if [ ! -f "$O/src/.t510-patched" ]; then
	rm -rf "$O/src" "$O/build-native" "$O/build-arm64"
	dpkg-source --no-check -x "$O/dl/mesa_$UBUNTU_VER.dsc" "$O/src" >/dev/null
	for p in "${PATCHES[@]}"; do patch -d "$O/src" -p1 --quiet --no-backup-if-mismatch < "$p"; done
	# Ubuntu's debian/rules writes the full version, which also names the
	# library: libgallium-<version>.so
	echo "$UBUNTU_VER" > "$O/src/VERSION"
	touch "$O/src/.t510-patched"
fi

step "LLVM 22 for arm64"
fetch "$O/dl-llvm" "$PORTS/pool/universe/l/llvm-toolchain-22" "$LLVM_SUMS" || die "the LLVM packages do not match their sums"
SYS=$O/sysroot-llvm
if [ ! -x "$SYS/usr/lib/llvm-22/bin/llvm-config" ]; then
	for f in "$O"/dl-llvm/*.deb; do dpkg -x "$f" "$SYS"; done
	# the library itself is the PC's libllvm22:arm64, the same version
	mkdir -p "$SYS/usr/lib/aarch64-linux-gnu"
	ln -sf /usr/lib/aarch64-linux-gnu/libLLVM.so.22.1 "$SYS/usr/lib/aarch64-linux-gnu/libLLVM.so.22.1"
fi
[ "$("$SYS/usr/lib/llvm-22/bin/llvm-config" --shared-mode)" = shared ] || die "llvm-config does not find libLLVM"

step "native CL tools"
if [ ! -x "$O/native-inst/bin/mesa_clc" ]; then
	[ -d "$O/build-native" ] || meson setup "$O/build-native" "$O/src" --prefix "$O/native-inst" \
		-Dbuildtype=release -Dllvm=enabled \
		-Dgallium-drivers=panfrost -Dvulkan-drivers= -Dplatforms= \
		-Dglx=disabled -Degl=disabled -Dgbm=disabled -Dopengl=false -Dgles2=disabled \
		-Dmesa-clc=enabled -Dinstall-mesa-clc=true \
		-Dprecomp-compiler=enabled -Dinstall-precomp-compiler=true >/dev/null
	ninja -C "$O/build-native" >/dev/null
	ninja -C "$O/build-native" install >/dev/null
fi

step "libgallium for arm64"
cat > "$O/cross-arm64.ini.new" <<EOF
[binaries]
c = 'aarch64-linux-gnu-gcc'
cpp = 'aarch64-linux-gnu-g++'
ar = 'aarch64-linux-gnu-ar'
strip = 'aarch64-linux-gnu-strip'
pkg-config = 'pkg-config'
llvm-config = '$SYS/usr/lib/llvm-22/bin/llvm-config'
mesa_clc = '$O/native-inst/bin/mesa_clc'
vtn_bindgen2 = '$O/native-inst/bin/vtn_bindgen2'
panfrost_compile = '$O/native-inst/bin/panfrost_compile'

[properties]
pkg_config_libdir = '/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig'

[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'cortex-a73'
endian = 'little'
EOF
# replaced only when it changes: meson reconfigures after any write
if cmp -s "$O/cross-arm64.ini.new" "$O/cross-arm64.ini"; then
	rm "$O/cross-arm64.ini.new"
else
	mv "$O/cross-arm64.ini.new" "$O/cross-arm64.ini"
fi
export PATH="$O/native-inst/bin:$PATH"
[ -d "$O/build-arm64" ] || meson setup "$O/build-arm64" "$O/src" --cross-file "$O/cross-arm64.ini" \
	--prefix /usr --libdir lib/aarch64-linux-gnu \
	-Dbuildtype=release -Db_ndebug=true \
	-Dllvm=enabled -Dshared-llvm=enabled \
	-Ddri-drivers-path=/usr/lib/aarch64-linux-gnu/dri \
	-Dgallium-drivers=panfrost,llvmpipe,softpipe -Dvulkan-drivers= \
	-Dplatforms=x11,wayland -Dglvnd=enabled -Dglx-direct=true -Dgbm=enabled \
	-Dgles1=disabled -Dgles2=enabled -Dgallium-va=disabled -Dteflon=false \
	-Dgallium-extra-hud=true -Dmesa-clc=system -Dprecomp-compiler=system >/dev/null
LIB=libgallium-$UBUNTU_VER.so
ninja -C "$O/build-arm64" "src/gallium/targets/dri/$LIB" >/dev/null

step "packages $VER"
P=$O/pkg
rm -rf "$P" "$O/debs"
mkdir -p "$P" "$O/debs"
fetch "$O/dl-debs" "$PORTS/pool/main/m/mesa" "$DEB_SUMS" || die "Ubuntu's packages do not match their sums"
for f in $(awk '{ print $2 }' <<<"$DEB_SUMS"); do
	name=${f%%_*}
	d=$P/$name
	dpkg-deb -R "$O/dl-debs/$f" "$d"
	if [ "$name" = mesa-libgallium ]; then
		aarch64-linux-gnu-strip --strip-unneeded -o "$d/usr/lib/aarch64-linux-gnu/$LIB" \
			"$O/build-arm64/src/gallium/targets/dri/$LIB"
		chmod 644 "$d/usr/lib/aarch64-linux-gnu/$LIB"
		# Ubuntu's VA-API drivers (radeonsi, r600, nouveau, d3d12,
		# virtio_gpu) are links to its library; ours has none of them
		rm -f "$d"/usr/lib/aarch64-linux-gnu/dri/*_drv_video.so
		rmdir --ignore-fail-on-non-empty "$d/usr/lib/aarch64-linux-gnu/dri"
		(cd "$d" && find usr -type f -print0 | sort -z | xargs -0 md5sum > DEBIAN/md5sums)
		sed -i "s/^Installed-Size: .*/Installed-Size: $(du -sk --exclude=DEBIAN "$d" | cut -f1)/" \
			"$d/DEBIAN/control"
	fi
	# the version, and the exact dependencies between the six
	sed -i -e "s/^Version: .*/Version: $VER/" \
		-e "s/(= $UBUNTU_VER)/(= $VER)/g" \
		-e "s/^\(Description: .*\)$/\1 (SM-T510: G71 derivatives, AFBC)/" "$d/DEBIAN/control"
	dpkg-deb --root-owner-group -Zxz -b "$d" "$O/debs/${name}_${VER}_arm64.deb" >/dev/null
done
(cd "$O/debs" && sha256sum *.deb > SHA256SUMS)
ls -la "$O/debs"
echo "build-mesa: done, $VER"
