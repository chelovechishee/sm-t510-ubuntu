#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""The shim's build-time checks and its config.h (SPEC.md, 3.4, 3.5 and 4).

    layout.py --image Image --dtb ours.dtb --ramdisk-start A --ramdisk-size N
              --dest A [--fb A --fb-mark 0|1] -o config.h

Reads the arm64 Image header (Documentation/arch/arm64/booting.rst) and the
memory banks and reserved regions of our DTB, and fails when the kernel's
window [dest + text_offset, + image_size) is not 2 MiB aligned, not inside
one memory bank, or overlaps a reserved region, S-Boot's ECT or the
ramdisk; the same for the spare DTB slot the shim uses when its own copy of
the DTB is not 8-byte aligned at run time."""

import argparse
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fdtread  # noqa: E402

SZ_2M = 2 << 20
SZ_1G = 1 << 30
# S-Boot's ECT table: ACPM reads it later; never write it (SPEC.md, 2)
ECT = (0x90000000, 0x19000, "S-Boot's ECT (PARA002s)")
DTB_MAX = SZ_2M


def die(msg):
    sys.exit("sboot-shim layout: " + msg)


def num(s):
    return int(s, 0)


def overlaps(a, b):
    return a[0] < b[0] + b[1] and b[0] < a[0] + a[1]


def inside_bank(start, size, banks):
    return any(b[0] <= start and start + size <= b[0] + b[1] for b in banks)


def check_window(what, start, size, banks, avoid):
    if not inside_bank(start, size, banks):
        die("%s [0x%x, 0x%x) is not inside one memory bank %s"
            % (what, start, start + size, ["0x%x+0x%x" % b for b in banks]))
    for a, s, name in avoid:
        if overlaps((start, size), (a, s)):
            die("%s [0x%x, 0x%x) overlaps %s [0x%x, 0x%x)"
                % (what, start, start + size, name, a, a + s))


def image_header(path):
    with open(path, "rb") as f:
        h = f.read(64)
    length = os.path.getsize(path)
    if len(h) < 64:
        die("%s: shorter than the arm64 Image header" % path)
    _c0, _c1, text_offset, image_size, flags = struct.unpack_from("<2I3Q", h, 0)
    magic = struct.unpack_from("<I", h, 0x38)[0]
    if magic != 0x644D5241:
        die("%s: no arm64 Image magic ARM\\x64 at 0x38" % path)
    if flags & 1:
        die("%s: a big-endian kernel (flags bit 0)" % path)
    if image_size == 0:
        die("%s: image_size 0 (a kernel before 3.17): not supported" % path)
    if text_offset % 4096 or text_offset >= SZ_2M:
        die("%s: text_offset 0x%x" % (path, text_offset))
    if length > image_size:
        die("%s: %d bytes, more than its image_size %d" % (path, length, image_size))
    return text_offset, image_size, flags, length


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", required=True)
    ap.add_argument("--dtb", required=True)
    ap.add_argument("--ramdisk-start", type=num, required=True)
    ap.add_argument("--ramdisk-size", type=num, required=True)
    ap.add_argument("--dest", type=num, required=True)
    ap.add_argument("--fb", default="")
    ap.add_argument("--fb-mark", type=int, default=0)
    ap.add_argument("-o", required=True)
    a = ap.parse_args()

    text_offset, image_size, flags, length = image_header(a.image)
    if a.dest % SZ_2M:
        die("the kernel's base 0x%x is not 2 MiB aligned" % a.dest)
    if a.ramdisk_size <= 0:
        die("no ramdisk size")

    with open(a.dtb, "rb") as f:
        data = f.read()
    try:
        tree = fdtread.Tree(data)
        banks = fdtread.memory_banks(tree)
        reserved = fdtread.reserved_regions(tree)
    except (ValueError, IndexError, struct.error) as e:
        die("%s: %s" % (a.dtb, e))
    if len(data) > DTB_MAX:
        die("%s: %d bytes, more than 2 MiB" % (a.dtb, len(data)))
    if not banks:
        die("%s: no memory banks" % a.dtb)

    ramdisk = (a.ramdisk_start, a.ramdisk_size, "the ramdisk")
    kernel = (a.dest + text_offset, image_size)
    avoid = reserved + [ECT, ramdisk]
    check_window("the kernel's window", kernel[0], kernel[1], banks, avoid)
    # booting.rst: the initrd and the kernel inside one 1 GB aligned window
    # of up to 32 GB
    lo = min(kernel[0], ramdisk[0]) & ~(SZ_1G - 1)
    hi = max(kernel[0] + kernel[1], ramdisk[0] + ramdisk[1])
    if hi - lo > 32 * SZ_1G:
        die("the ramdisk and the kernel are not inside one 32 GB window")
    # the spare DTB slot: the next 2 MiB after the kernel's window
    dtb_alt = (kernel[0] + kernel[1] + SZ_2M - 1) & ~(SZ_2M - 1)
    check_window("the spare DTB slot", dtb_alt, DTB_MAX, banks,
                 avoid + [(kernel[0], kernel[1], "the kernel's window")])

    fb = num(a.fb) if a.fb else None
    if a.fb_mark and fb is None:
        die("FB_MARK=1 needs FB=address")

    lines = [
        "/* made by layout.py from %s and %s */" % (os.path.basename(a.image), os.path.basename(a.dtb)),
        "#define SHIM_DEST 0x%xUL" % a.dest,
        "#define SHIM_TEXT_OFFSET 0x%xUL" % text_offset,
        "#define SHIM_IMAGE_SIZE 0x%xUL" % image_size,
        "#define SHIM_IMAGE_LEN 0x%xUL" % length,
        "#define SHIM_DTB_LEN 0x%xUL" % len(data),
        "#define SHIM_DTB_ALT 0x%xUL" % dtb_alt,
    ]
    if fb is not None:
        lines.append("#define SHIM_FB 0x%xUL" % fb)
    lines.append("#define SHIM_FB_MARK %d" % (1 if a.fb_mark else 0))
    text = "\n".join(lines) + "\n"
    with open(a.o, "w") as f:
        f.write(text)
    print("sboot-shim: Image %d bytes (image_size 0x%x, text_offset 0x%x, flags 0x%x) to 0x%x; "
          "DTB %d bytes, spare slot 0x%x; ramdisk 0x%x+0x%x"
          % (length, image_size, text_offset, flags, kernel[0], len(data), dtb_alt,
             ramdisk[0], ramdisk[1]))


if __name__ == "__main__":
    main()
