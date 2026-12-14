#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Checks of a built shim payload (SPEC.md, 5, tests 2-4), run by every
build:

- the first word is an instruction (the entry), our DTB sits at an 8-byte
  aligned offset and is the one the build made, the Image is in it byte for
  byte;
- the DTB's /chosen: bootargs is the command line exactly, with
  t510.boot=normal once, linux,initrd-start/-end the ramdisk; everything
  else is the kernel's DTB as it was (dtc -O dts of both, those three
  properties taken out);
- position independence: no relocation in the linked shim that puts an
  absolute address anywhere (only PC-relative ones and branches);
- no FP/SIMD register or instruction in the code."""

import argparse
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fdtread  # noqa: E402

# PC-relative relocations and branches: none of them stores an address
PCREL = {
    "R_AARCH64_ADR_PREL_LO21", "R_AARCH64_LD_PREL_LO19", "R_AARCH64_CALL26",
    "R_AARCH64_JUMP26", "R_AARCH64_CONDBR19", "R_AARCH64_TSTBR14",
    "R_AARCH64_PREL32", "R_AARCH64_PREL16",
}
# an operand that names an FP/SIMD register (v0, q1, d2, s3, h4, b5, z, p)
FPSIMD_REG = re.compile(r"(?<![\w.#])([vqdshbz]([0-9]|[12][0-9]|3[01])|fpcr|fpsr)(?![\w])")
FPSIMD_OP = re.compile(r"^(f[a-z0-9]+|ld[1-4]r?|st[1-4]|movi|mvni|dup|ins|umov|smov|"
                       r"[su]?cvtf?\w*|ext|tbl|tbx|zip[12]|uzp[12]|trn[12]|rev64|cnt|addv)$")


def die(msg):
    sys.exit("sboot-shim verify: " + msg)


def run(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout


def symbols(readelf, elf):
    out = {}
    for line in run(readelf, "-sW", elf).splitlines():
        f = line.split()
        if len(f) >= 8 and f[0].endswith(":") and f[3] in ("NOTYPE", "FUNC", "OBJECT"):
            out[f[7]] = int(f[1], 16)
    return out


def check_relocs(readelf, elf):
    kinds = set()
    for line in run(readelf, "-rW", elf).splitlines():
        m = re.match(r"^[0-9a-f]+\s+[0-9a-f]+\s+(R_AARCH64_\w+)", line)
        if m:
            kinds.add(m.group(1))
    bad = sorted(kinds - PCREL)
    if bad:
        die("relocations that hold an absolute address: %s" % ", ".join(bad))
    return sorted(kinds)


def check_fpsimd(objdump, elf):
    n = 0
    for line in run(objdump, "-d", "--no-show-raw-insn", "-j", ".text", elf).splitlines():
        m = re.match(r"^\s*[0-9a-f]+:\s+(\S+)\s*(.*)$", line)
        if not m:
            continue
        # a branch or literal target ("b10 <sym+0x10>") is an address, not a register
        op, args = m.group(1), re.sub(r"\b[0-9a-f]+ <[^>]*>", "", m.group(2).split("//")[0])
        n += 1
        if FPSIMD_OP.match(op) or FPSIMD_REG.search(args):
            die("FP/SIMD in the code: %s" % line.strip())
        if op in (".inst", "udf"):
            die("not an instruction in the code: %s" % line.strip())
    return n


def first_insn(objdump, binfile):
    out = run(objdump, "-D", "-b", "binary", "-m", "aarch64", "--start-address=0",
              "--stop-address=4", binfile)
    m = re.search(r"^\s*0:\s+[0-9a-f]{8}\s+(\S+.*)$", out, re.M)
    if not m or m.group(1).split()[0] in (".inst", "udf"):
        die("the payload's first word is not an instruction")
    return m.group(1).strip()


def dts_without_chosen_args(dtb, tmp, name):
    """dtc -O dts of dtb with /chosen's bootargs and linux,initrd-* removed."""
    f = os.path.join(tmp, name)
    shutil.copyfile(dtb, f)
    for prop in ("bootargs", "linux,initrd-start", "linux,initrd-end"):
        subprocess.run(["fdtput", "-d", f, "/chosen", prop], capture_output=True)
    return run("dtc", "-q", "-I", "dtb", "-O", "dts", f)


def main():
    ap = argparse.ArgumentParser()
    for a in ("bin", "elf", "image", "dtb-in", "dtb-ours", "cmdline", "objdump", "readelf"):
        ap.add_argument("--" + a, required=True)
    ap.add_argument("--ramdisk-start", type=lambda s: int(s, 0), required=True)
    ap.add_argument("--ramdisk-size", type=lambda s: int(s, 0), required=True)
    a = ap.parse_args()

    payload = open(a.bin, "rb").read()
    image = open(a.image, "rb").read()
    ours = open(a.dtb_ours, "rb").read()
    sym = symbols(a.readelf, a.elf)
    if sym.get("_start") != 0:
        die("_start is not at offset 0")
    dtb_off, img_off = sym["shim_dtb"], sym["shim_image"]

    insn = first_insn(a.objdump, a.bin)
    # the DTB: the only FDT magic at an 8-byte aligned offset before the Image
    found = [o for o in range(0, img_off, 8) if payload[o:o + 4] == b"\xd0\x0d\xfe\xed"]
    if found != [dtb_off] or dtb_off % 4096:
        die("FDT magic at %s, shim_dtb at 0x%x" % ([hex(o) for o in found], dtb_off))
    if payload[dtb_off:dtb_off + len(ours)] != ours:
        die("the DTB in the payload is not ours.dtb")
    if img_off % 4096 or payload[img_off:] != image:
        die("the Image in the payload (at 0x%x, %d bytes to the end) is not %s"
            % (img_off, len(payload) - img_off, a.image))

    tree = fdtread.Tree(payload[dtb_off:dtb_off + len(ours)])
    chosen = tree.node("/chosen")
    args = chosen.string("bootargs")
    if args != a.cmdline:
        die("/chosen/bootargs is %r, not the command line %r" % (args, a.cmdline))
    if args.split().count("t510.boot=normal") != 1 or args.count("t510.boot=") != 1:
        die("the command line has t510.boot=normal not exactly once")
    start, end = chosen.u32("linux,initrd-start"), chosen.u32("linux,initrd-end")
    if start != a.ramdisk_start or end is None or end - start != a.ramdisk_size:
        die("/chosen initrd 0x%s-0x%s, the ramdisk is 0x%x+0x%x"
            % (start, end, a.ramdisk_start, a.ramdisk_size))
    with tempfile.TemporaryDirectory() as tmp:
        if dts_without_chosen_args(a.dtb_in, tmp, "in.dtb") != \
                dts_without_chosen_args(a.dtb_ours, tmp, "ours.dtb"):
            die("our DTB differs from %s outside /chosen's three properties" % a.dtb_in)

    relocs = check_relocs(a.readelf, a.elf)
    n = check_fpsimd(a.objdump, a.elf)
    print("sboot-shim: %d bytes: code and stack 0x0-0x%x (%d instructions, entry \"%s\"), "
          "DTB at 0x%x (%d bytes), Image at 0x%x (%d bytes); relocations %s"
          % (len(payload), dtb_off, n, insn, dtb_off, len(ours), img_off, len(image),
             " ".join(r.replace("R_AARCH64_", "") for r in relocs)))


if __name__ == "__main__":
    main()
