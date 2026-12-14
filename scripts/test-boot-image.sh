#!/bin/bash
# Test packaging/t510-kernel/t510-boot-image on a PC: BOOT is a 32 MiB file,
# the state a directory, /proc/version and /.boot-attempt files of the test.
# Needs two boot images of different kernel builds (make-boot.sh output).
# Usage: scripts/test-boot-image.sh OLD.img NEW.img
set -euo pipefail

T=$(cd "$(dirname "$0")/.." && pwd)
TOOL=$T/packaging/t510-kernel/t510-boot-image
OLD=$(realpath "$1") NEW=$(realpath "$2")
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
export T510_BOOT_DEV=$W/boot T510_BOOT_STATE=$W/state \
	T510_PROC_VERSION=$W/version T510_BOOT_ATTEMPT=$W/boot-attempt \
	T510_POWER_SUPPLY=$W/power_supply
# the battery and the charger, as the kernels bring them up
mkdir -p "$W/power_supply/s2mu005-fuel-gauge" "$W/power_supply/s2mu005-charger"
echo Battery > "$W/power_supply/s2mu005-fuel-gauge/type"
echo USB > "$W/power_supply/s2mu005-charger/type"

banner() { LC_ALL=C grep -a -o 'Linux version [ -~]*#[0-9][0-9]* SMP PREEMPT [ -~]*' "$1" | head -n1; }
holds() { cmp -s -n "$(stat -c %s "$1")" "$1" "$T510_BOOT_DEV"; }
n=0
ok() { n=$((n + 1)); echo "ok $n - $*"; }
no() { echo "FAIL - $*"; exit 1; }
run() { "$TOOL" "$@" 2>&1; }

truncate -s 32M "$W/boot"
dd if="$OLD" of="$W/boot" conv=notrunc status=none
banner "$OLD" > "$W/version"

# running OLD, which came up; NEW installed: OLD kept as good and previous
out=$(run install "$NEW")
[[ $out == *"came up: kept as"* && $out == *"written to BOOT"* ]] || no "install: $out"
holds "$NEW" && cmp -s "$W/state/boot-good.img" "$OLD" && cmp -s "$W/state/boot-previous.img" "$OLD" ||
	no "install: BOOT or kept images wrong"
ok "install keeps the running image (good, previous) and writes the new one"

out=$(run install "$NEW")
[[ $out == *"already holds"* ]] || no "reinstall: $out"
ok "the same image again writes nothing"

out=$(run mark-ok)
[[ $out == *"does not hold the running kernel"* ]] && cmp -s "$W/state/boot-good.img" "$OLD" ||
	no "mark-ok before the restart: $out"
ok "mark-ok before the restart confirms nothing"

# restart into NEW: the initramfs marks the attempt
banner "$NEW" > "$W/version"
touch "$W/boot-attempt"
out=$(run mark-ok)
[[ $out == *"has not come up"* ]] && cmp -s "$W/state/boot-good.img" "$OLD" || no "mark-ok, not up: $out"
ok "mark-ok during a boot that has not come up confirms nothing"
rm "$W/boot-attempt"
mv "$W/power_supply" "$W/power_supply.up"
mkdir "$W/power_supply"
out=$(run mark-ok)
[[ $out == *"no battery, no charger"*"not confirmed"* ]] && cmp -s "$W/state/boot-good.img" "$OLD" ||
	no "mark-ok, no power supplies: $out"
ok "mark-ok of a boot without battery and charger confirms nothing"
mkdir "$W/power_supply/s2mm005" && echo USB > "$W/power_supply/s2mm005/type"
cp -r "$W/power_supply.up/s2mu005-fuel-gauge" "$W/power_supply/"
out=$(run mark-ok)
[[ $out == *"no charger"*"not confirmed"* && $out != *"no battery"* ]] &&
	cmp -s "$W/state/boot-good.img" "$OLD" || no "mark-ok, no charger: $out"
ok "mark-ok of a boot without the charger (the USB-C supply is none) confirms nothing"
rm -r "$W/power_supply/s2mu005-fuel-gauge"
cp -r "$W/power_supply.up/s2mu005-charger" "$W/power_supply/"
out=$(run mark-ok)
[[ $out == *"no battery"*"not confirmed"* ]] && cmp -s "$W/state/boot-good.img" "$OLD" ||
	no "mark-ok, no battery: $out"
ok "mark-ok of a boot without the battery confirms nothing"
rm -r "$W/power_supply"
mv "$W/power_supply.up" "$W/power_supply"
out=$(run mark-ok)
[[ $out == *"came up: kept as"* ]] && cmp -s "$W/state/boot-good.img" "$NEW" || no "mark-ok, up: $out"
ok "mark-ok after the boot came up keeps BOOT as good"

out=$(run rollback previous)
holds "$OLD" && [[ $out == *"previous kernel"*"written to BOOT"* ]] || no "rollback previous: $out"
cmp -s "$W/state/boot-previous.img" "$NEW" || no "rollback previous: BOOT's image not kept"
ok "rollback previous writes the old image, keeps the replaced one"
out=$(run rollback)
holds "$NEW" || no "rollback good: $out"
ok "rollback (good) writes the confirmed image back"

# a write that does not read back: BOOT gets its image back, exit 1
rc=0
out=$(T510_BOOT_FAULT=readback "$TOOL" install "$OLD" 2>&1) || rc=$?
[ "$rc" = 1 ] && [[ $out == *"previous image was put back"* ]] && holds "$NEW" || no "fault: rc $rc: $out"
ok "a write that does not read back restores BOOT"

head -c 4096 /dev/urandom > "$W/junk.img"
rc=0; out=$(run install "$W/junk.img") || rc=$?
[ "$rc" = 1 ] && [[ $out == *"not an Android boot image"* ]] && holds "$NEW" || no "junk: $out"
ok "a file that is not a boot image is refused"

python3 - "$NEW" "$W/big.img" <<'EOF'
import struct, sys
d = bytearray(open(sys.argv[1], "rb").read())
struct.pack_into("<I", d, 8, 40 << 20)          # kernel_size 40 MiB
d += bytes((42 << 20) - len(d))
open(sys.argv[2], "wb").write(d)
EOF
rc=0; out=$(run install "$W/big.img") || rc=$?
[ "$rc" = 1 ] && [[ $out == *"does not fit"* ]] && holds "$NEW" || no "too big: $out"
ok "an image larger than BOOT is refused"

out=$("$TOOL" status)
[[ $out == *"BOOT:"*"(running)"* && $out == *"good:"* && $out == *"previous:"* ]] || no "status: $out"
ok "status"
echo "$out"
echo "ALL $n PASSED"
