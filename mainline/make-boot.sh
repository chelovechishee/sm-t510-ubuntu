#!/bin/bash
# Pack the mainline kernel into a Samsung boot.img for SM-T510:
# S-Boot loads our shim (sboot-shim/, SPEC.md there) as the "kernel"; the shim
# ignores S-Boot's DTB and cmdline (but its charging mode) and starts Image
# with our DTB, using the ramdisk that S-Boot always places at 0x89000000.
# Usage: [SPLASH=1] [FB_MARK=1] [INSTALL=1] [PANIC=s] mainline/make-boot.sh [initramfs dir]   (default: initramfs-phase0)
# INSTALL=1: boot-install.img, whose initramfs only waits on USB for install.sh
# PANIC=0: a panic stays on screen (bring-up); default 10: the tablet restarts
# 10 s after a panic, its log kept by ramoops (/var/lib/systemd/pstore)
# KERNEL_SRC=/path: another kernel tree than src/linux-7.3
set -euo pipefail

M=$(cd "$(dirname "$0")" && pwd)
T=$(dirname "$M")
K=${KERNEL_SRC:-$T/src/linux-7.3}
O=$M/out
I=$O/initramfs
SRC=${1:-$M/initramfs-phase0}
# default: kernel warnings and systemd messages on screen (see what fails);
# SPLASH=1: S-Boot logo stays (deferred fbcon takeover), then the Plymouth splash;
# FB_MARK=1: the shim paints a green bar when it gets control (bring-up)
# t510.boot=normal: the shim makes it t510.boot=charge when S-Boot started
# the kernel in its charging mode (initramfs/init: the charging screen)
# mem_sleep_default=s2idle: deep sleep (SICD, README "System sleep") only
# when asked for, as t510-sleepd does for each of its sleeps
BASE="clk_ignore_unused pd_ignore_unused mem_sleep_default=s2idle printk.devkmsg=on fbcon=font:TER16x32 panic=${PANIC:-10} t510.boot=normal"
if [ "${SPLASH:-0}" = 1 ]; then
	CMDLINE="console=tty0 quiet loglevel=3 splash vt.global_cursor_default=0 $BASE"
else
	CMDLINE="console=tty0 loglevel=4 $BASE"
fi
rm -rf "$I"
mkdir -p "$I/bin" "$I/dev" "$I/proc" "$I/sys"
cp "$T/out/busybox" "$I/bin/busybox"
cp -a "$SRC/." "$I/"
chmod 755 "$I/init"
# the charging screen (initramfs/init runs it in S-Boot's charging mode),
# static, with its text in the system's own font: FONT, else Adwaita Sans
# of the image's build (never the PC's): out/rootfs, the base cache of
# scripts/build-image.sh (T510_BASE_CACHE, out/cache) or the package in
# T510_APT_CACHE (the version of out/sm-t510-ubuntu.img.manifest), so a boot
# image needs no image build; rasterised on the PC by tools/charger-font.c
# (needs libfreetype-dev)
F=usr/share/fonts/truetype/adwaita/AdwaitaSans-Regular.ttf
if [ -z "${FONT:-}" ]; then
	FONT=$O/AdwaitaSans-Regular.ttf
	rm -f "$FONT"
	BC=$(ls -t "${T510_BASE_CACHE:-$T/out/cache}"/base-*.tar.zst 2>/dev/null | head -n1 || true)
	V=$(sed -n 's/^fonts-adwaita-sans \(.*\)/\1/p' "$T/out/sm-t510-ubuntu.img.manifest" 2>/dev/null || true)
	DEB=${T510_APT_CACHE:-/nonexistent}/fonts-adwaita-sans_${V/:/%3a}_all.deb
	[ ! -f "$T/out/rootfs/$F" ] || cp "$T/out/rootfs/$F" "$FONT"
	[ -s "$FONT" ] || [ -z "$BC" ] ||
		{ zstd -dcq "$BC" | tar -xO --occurrence=1 "./$F" > "$FONT" || true; }
	[ -s "$FONT" ] || [ ! -f "$DEB" ] ||
		{ dpkg-deb --fsys-tarfile "$DEB" | tar -xO "./$F" > "$FONT" || true; }
	[ -s "$FONT" ] || rm -f "$FONT"
fi
[ -f "$FONT" ] || { echo "no font for t510-charger: build the image (scripts/build-image.sh), set T510_APT_CACHE or FONT=... (the image's Adwaita Sans)"; exit 1; }
gcc -O2 -o "$O/charger-font" "$T/tools/charger-font.c" $(pkg-config --cflags --libs freetype2)
"$O/charger-font" "$FONT" > "$O/charger-glyphs.h"
${CROSS_COMPILE:-aarch64-linux-gnu-}gcc -static -O2 -s -Wno-format-truncation -I"$O" \
	-o "$I/bin/t510-charger" "$T/tools/charger.c" -lm
rm -f "$O/charger-font" "$O/charger-glyphs.h" "$O/AdwaitaSans-Regular.ttf"
OUT=$O/boot-mainline.img
if [ "${INSTALL:-0}" = 1 ]; then
	touch "$I/install"
	OUT=$O/boot-install.img
fi
(cd "$I" && find . | cpio -o -H newc -R 0:0 --quiet | gzip -9) > "$O/initramfs.cpio.gz"
RD_SIZE=$(stat -c %s "$O/initramfs.cpio.gz")

# the shim, built for this image: its DTB holds the command line and this
# ramdisk's end; the kernel goes to 0xA0000000 (clear of S-Boot's ECT at
# 0x90000000); a red bar at the top of the screen means it could not go on
SHIM=$O/shim-$(basename "$OUT" .img)
rm -rf "$SHIM"
make -s -C "$M/sboot-shim" O="$SHIM" KERNEL_SRC="$K" \
	CMDLINE="$CMDLINE" RAMDISK_SIZE="$RD_SIZE" DEST=0xA0000000 \
	FB=0xEC000000 FB_MARK="${FB_MARK:-0}"

mkbootimg \
	--kernel "$SHIM/shim.bin" \
	--ramdisk "$O/initramfs.cpio.gz" \
	--cmdline "$CMDLINE" \
	--base 0x10000000 --pagesize 2048 \
	--kernel_offset 0x00008000 --ramdisk_offset 0x01000000 --tags_offset 0x00000100 \
	--os_version 11.0.0 --os_patch_level 2023-01 \
	--header_version 1 \
	-o "$OUT"

ls -la "$SHIM/shim.bin" "$O/initramfs.cpio.gz" "$OUT"
SIZE=$(stat -c %s "$OUT")
# fits both BOOT (32 MiB) and RECOVERY (45 MiB)
[ "$SIZE" -le $((32 * 1024 * 1024)) ] || { echo "$OUT too big: $SIZE"; exit 1; }
echo BOOT_DONE
