#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# The shim's charging decision (SPEC.md, 5, test 5): device trees made with
# dtc in place of S-Boot's, and our DTB with t510.boot=normal; only a tree
# that asks for the charging mode, at a valid address, turns it into
# t510.boot=charge.
#   test/charger-test.sh BINARY WORKDIR      (make test)
set -euo pipefail

BIN=$1
W=$2
mkdir -p "$W"
fails=0

sboot() {	# NAME BOOTARGS-LINE (dts text inside /chosen)
	printf '/dts-v1/;\n/ {\n\tmodel = "fake S-Boot tree";\n\tchosen {\n%b\n\t};\n};\n' "$2" |
		dtc -q -I dts -O dtb -o "$W/$1.dtb" -
}

ours() {	# NAME BOOTARGS
	printf '/dts-v1/;\n/ {\n\tchosen {\n\t\tbootargs = "%s";\n\t\tlinux,initrd-start = <0x89000000>;\n\t};\n};\n' "$2" |
		dtc -q -I dts -O dtb -o "$W/$1.dtb" -
}

check() {	# WHAT S-BOOT.dtb PHYS OURS EXPECT(charge|normal) EXPECTED-BOOTARGS
	local got args
	got=$("$BIN" "$W/$2" "$3" "$W/$4.dtb" "$W/out.dtb")
	args=$(fdtget "$W/out.dtb" /chosen bootargs)
	if [ "$got" = "$5" ] && [ "$args" = "$6" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1: $got, bootargs \"$args\""
		fails=$((fails + 1))
	fi
}

N="console=tty0 loglevel=4 panic=10 t510.boot=normal"
C="console=tty0 loglevel=4 panic=10 t510.boot=charge"
ours ours "$N"
ours mid "t510.boot=normal console=tty0"
ours none "console=tty0 loglevel=4"
ours near "t510.boot=normally console=tty0"

sboot charger '\t\tbootargs = "console=ram loglevel=4 androidboot.mode=charger androidboot.bootloader=T510XXU5CWA1";'
sboot charger-last '\t\tbootargs = "console=ram androidboot.mode=charger";'
sboot normal '\t\tbootargs = "console=ram loglevel=4 androidboot.mode=normal androidboot.bootloader=T510XXU5CWA1";'
sboot nomode '\t\tbootargs = "console=ram loglevel=4";'
sboot prefix '\t\tbootargs = "console=ram androidboot.mode=chargerx";'
sboot glued '\t\tbootargs = "console=ram xandroidboot.mode=charger";'
# no /chosen/bootargs: the blob's bytes are searched (SPEC.md, 3.2)
sboot elsewhere '\t\tsomething = "androidboot.mode=charger";'
sboot elsewhere-normal '\t\tsomething = "androidboot.mode=normal";'
# /chosen/bootargs says normal; the word elsewhere in the tree does not count
sboot args-win '\t\tbootargs = "androidboot.mode=normal";\n\t\tnote = "androidboot.mode=charger";'
# a bad magic, a tree larger than 1 MiB, one that is only a header
cp "$W/charger.dtb" "$W/badmagic.dtb"
printf '\xd0\x0d\xfe\xee' | dd of="$W/badmagic.dtb" bs=1 count=4 conv=notrunc status=none
cp "$W/charger.dtb" "$W/huge.dtb"
printf '\x00\x10\x00\x01' | dd of="$W/huge.dtb" bs=1 seek=4 count=4 conv=notrunc status=none
head -c 40 "$W/charger.dtb" > "$W/short.dtb"

A=0x88000000
check "charger mode, mid-line"          charger.dtb      $A ours charge "$C"
check "charger mode, last word"         charger-last.dtb $A ours charge "$C"
check "normal mode"                     normal.dtb       $A ours normal "$N"
check "no mode"                         nomode.dtb       $A ours normal "$N"
check "chargerx is not charger"         prefix.dtb       $A ours normal "$N"
check "a word must start the token"     glued.dtb        $A ours normal "$N"
check "no bootargs: byte search finds"  elsewhere.dtb    $A ours charge "$C"
check "no bootargs: byte search, none"  elsewhere-normal.dtb $A ours normal "$N"
check "bootargs read, not the bytes"    args-win.dtb     $A ours normal "$N"
check "bad magic"                       badmagic.dtb     $A ours normal "$N"
check "totalsize over 1 MiB"            huge.dtb         $A ours normal "$N"
check "header only, zeros after it"    short.dtb        $A ours normal "$N"
check "pointer below DRAM"              charger.dtb      0x10000000 ours normal "$N"
check "pointer NULL"                    charger.dtb      0 ours normal "$N"
check "pointer above DRAM"              charger.dtb      0x100000000 ours normal "$N"
check "tree past the end of DRAM"       charger.dtb      0xFFFFFFF0 ours normal "$N"
check "unaligned pointer: byte search"  charger.dtb      0x88000004 ours charge "$C"
check "token first in our line"         charger.dtb      $A mid charge "t510.boot=charge console=tty0"
check "no token in our line"            charger.dtb      $A none charge "console=tty0 loglevel=4"
check "normally is not normal"          charger.dtb      $A near charge "t510.boot=normally console=tty0"

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "charger-test: all passed"
