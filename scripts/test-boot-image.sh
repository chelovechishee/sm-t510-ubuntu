#!/bin/bash
# Test packaging/t510-kernel/t510-boot-image on a PC: BOOT is a 32 MiB file,
# RECOVERY a 45 MiB one, the state a directory, /proc/version, the boot id
# and /.boot-attempt files of the test.
# Needs two boot images of different kernel builds (make-boot.sh output);
# a third build and a repack of the new one are made from them. RECOVERY
# starts as Samsung's recovery: STOCK_RECOVERY=recovery.img (the tablet's,
# e.g. from a dump; never in the repository), or else the new image under
# another kernel name as a stand-in.
# Usage: [STOCK_RECOVERY=FILE] scripts/test-boot-image.sh OLD.img NEW.img
set -euo pipefail

T=$(cd "$(dirname "$0")/.." && pwd)
TOOL=$T/packaging/t510-kernel/t510-boot-image
OLD=$(realpath "$1") NEW=$(realpath "$2")
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
export T510_BOOT_DEV=$W/boot T510_RECOVERY_DEV=$W/recovery T510_BOOT_STATE=$W/state \
	T510_PROC_VERSION=$W/version T510_BOOT_ATTEMPT=$W/boot-attempt \
	T510_POWER_SUPPLY=$W/power_supply T510_BOOT_ID=$W/boot_id \
	T510_PARAM_DEV=$W/param T510_MISC_DEV=$W/misc T510_BOOT_DEFAULT=$W/default \
	T510_BOOT_REBOOT_FLAG=$W/reboot-required T510_BOOT_PACKAGE_IMAGE=$W/package.img
unset T510_KERNEL_SPARE T510_BOOT_FAULT
# the battery and the charger, as the kernels bring them up
mkdir -p "$W/power_supply/s2mu005-fuel-gauge" "$W/power_supply/s2mu005-charger"
echo Battery > "$W/power_supply/s2mu005-fuel-gauge/type"
echo USB > "$W/power_supply/s2mu005-charger/type"

banner() { LC_ALL=C grep -a -o 'Linux version [ -~]*#[0-9][0-9]* SMP PREEMPT [ -~]*' "$1" | head -n1; }
holds() { cmp -s -n "$(stat -c %s "$1")" "$1" "${2:-$T510_BOOT_DEV}"; }
# RECOVERY holds the image, then only zeros
rec_holds() {
	holds "$1" "$T510_RECOVERY_DEV" &&
		[ -z "$(tail -c +"$(($(stat -c %s "$1") + 1))" "$T510_RECOVERY_DEV" | tr -d '\0' | head -c 1)" ]
}
put_boot() { truncate -s 0 "$W/boot" && truncate -s 32M "$W/boot" && dd if="$1" of="$W/boot" conv=notrunc status=none; }
n=0
ok() { n=$((n + 1)); echo "ok $n - $*"; }
no() { echo "FAIL - $*"; exit 1; }
run() { "$TOOL" "$@" 2>&1; }
boot() { # a restart into the kernel of image $1 (the initramfs marks the attempt)
	banner "$1" > "$W/version"
	head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$W/boot_id"
	touch "$W/boot-attempt"
}
up() { rm -f "$W/boot-attempt"; }

# the third build (NEW's banner with another build number), a repack of NEW
# (the same banner, other bytes) and a stand-in for Samsung's recovery
python3 - "$NEW" "$W" "${STOCK_RECOVERY:-}" <<'EOF'
import re, struct, sys
new, w, stock = sys.argv[1], sys.argv[2], sys.argv[3]
d = open(new, "rb").read()
k, _, r, _, s = struct.unpack_from("<5I", d, 8)
page = struct.unpack_from("<I", d, 36)[0]
d = d[:page * (1 + sum((x + page - 1) // page for x in (k, r, s)))]
m = re.search(rb"Linux version [ -~]+? #(\d+) SMP PREEMPT", d)
b = m.group(1)
other = str(int(b) + 1).encode()
if len(other) != len(b):
    other = b"1" * len(b)
open(w + "/third.img", "wb").write(d[:m.start(1)] + other + d[m.end(1):])
open(w + "/repack.img", "wb").write(d[:-1] + bytes([d[-1] ^ 0xff]))
if stock:
    st = open(stock, "rb").read()
else:
    st = d.replace(b"-t510", b"-sams") + b"SEANDROIDENFORCE"
open(w + "/stock.img", "wb").write(st)
EOF
THIRD=$W/third.img REPACK=$W/repack.img

put_boot "$OLD"
truncate -s 45M "$W/recovery"
dd if="$W/stock.img" of="$W/recovery" conv=notrunc status=none
cp "$W/recovery" "$W/recovery.stock"
boot "$OLD"; up

# running OLD, which came up; NEW installed: OLD kept as good and previous,
# Samsung's recovery kept, OLD into RECOVERY (the spare), then NEW to BOOT
out=$(run install "$NEW")
[[ $out == *"came up: kept as"* && $out == *"Samsung's recovery"*"kept in"* &&
	$out == *"written to RECOVERY and read back"* && $out == *"written to BOOT"* ]] || no "install: $out"
holds "$NEW" && cmp -s "$W/state/boot-good.img" "$OLD" && cmp -s "$W/state/boot-previous.img" "$OLD" ||
	no "install: BOOT or kept images wrong"
rec_holds "$OLD" && cmp -s "$W/state/recovery-stock.img" "$W/recovery.stock" ||
	no "install: RECOVERY or the stock copy wrong"
ok "install keeps the running image, makes it the spare (Samsung's recovery kept), writes the new one"

out=$(run install "$NEW")
[[ $out == *"already holds"* ]] || no "reinstall: $out"
ok "the same image again writes nothing"

out=$(run mark-ok)
[[ $out == *"already the confirmed one"* && $out == *"for the next start"* ]] && holds "$NEW" &&
	cmp -s "$W/state/boot-good.img" "$OLD" || no "mark-ok before the restart: $out"
ok "mark-ok before the restart confirms the kernel that started, leaves the new one in BOOT"

# restart into NEW: the initramfs marks the attempt
boot "$NEW"
out=$(run mark-ok)
[[ $out == *"has not come up"* ]] && cmp -s "$W/state/boot-good.img" "$OLD" || no "mark-ok, not up: $out"
ok "mark-ok during a boot that has not come up confirms nothing"
up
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
[[ $out == *"came up: kept as"* ]] && cmp -s "$W/state/boot-good.img" "$NEW" && rec_holds "$OLD" ||
	no "mark-ok, up: $out"
ok "mark-ok after the boot came up keeps BOOT as good; RECOVERY keeps its spare"

out=$(run rollback previous)
holds "$OLD" && [[ $out == *"previous kernel"*"written to BOOT"* ]] || no "rollback previous: $out"
cmp -s "$W/state/boot-previous.img" "$NEW" || no "rollback previous: BOOT's image not kept"
ok "rollback previous writes the old image, keeps the replaced one"
out=$(run rollback)
holds "$NEW" && rec_holds "$OLD" || no "rollback good: $out"
ok "rollback (good) writes the confirmed image back, RECOVERY untouched"

# a write that does not read back: BOOT gets its image back, exit 1 (the
# spare became the running, confirmed NEW first)
rc=0
out=$(T510_BOOT_FAULT=readback "$TOOL" install "$OLD" 2>&1) || rc=$?
[ "$rc" = 1 ] && [[ $out == *"previous image was put back"* ]] && holds "$NEW" && rec_holds "$NEW" ||
	no "fault: rc $rc: $out"
ok "a write that does not read back restores BOOT (the spare is now the running kernel)"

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

# --- the spare starts in place of a kernel that does not come up
out=$(run install "$THIRD")
[[ $out == *"the way back: RECOVERY holds kernel"* && $out == *"written to BOOT"* ]] && holds "$THIRD" ||
	no "install third: $out"
boot "$NEW"; up      # THIRD hangs; Volume Up + Power starts the spare (NEW)
out=$(run mark-ok)
[[ $out == *"BOOT holds it again"* ]] && holds "$NEW" && cmp -s "$W/state/boot-previous.img" "$THIRD" &&
	grep -q "$(sha256sum < "$THIRD" | cut -c1-64)" "$W/state/boot-failed" || no "mark-ok from the spare: $out"
ok "a start of the spare writes it back to BOOT and lists the kernel that did not come up"
out=$(run mark-ok)
[[ $out == *"left alone"* ]] && holds "$NEW" || no "mark-ok from the spare, again: $out"
ok "the same boot again: BOOT holds a confirmed kernel, left alone"
out=$(run install "$THIRD")
[[ $out == *"did not come up here"* ]] && holds "$NEW" || no "install failed: $out"
ok "install leaves a kernel that did not come up out of BOOT"
out=$(run install --force "$THIRD")
[[ $out == *"written to BOOT"* ]] && holds "$THIRD" || no "install --force: $out"
run rollback >/dev/null && holds "$NEW" || no "rollback after --force"
ok "install --force writes it anyway"

# the spare started by the keys while BOOT holds a confirmed kernel
put_boot "$OLD"
boot "$NEW"; up
out=$(run mark-ok)
[[ $out == *"runs the spare"*"left alone"* ]] && holds "$OLD" || no "spare with BOOT confirmed: $out"
out=$(run status)
[[ $out == *"started:  from RECOVERY"* ]] || no "status, from RECOVERY: $out"
ok "the spare started by hand while BOOT holds a confirmed kernel: BOOT left alone"

# the same build in BOOT and RECOVERY as two images: nothing is guessed
put_boot "$REPACK"
boot "$NEW"; up
out=$(run mark-ok)
[[ $out == *"cannot be told"* ]] && holds "$REPACK" && rec_holds "$NEW" || no "repack: $out"
ok "BOOT and RECOVERY with the same build as two images: nothing confirmed or written"

# --- no spare yet: install waits, mark-ok writes the spare and then BOOT
export T510_BOOT_STATE=$W/state2
cp "$W/recovery.stock" "$W/recovery"
put_boot "$NEW"
cp "$OLD" "$W/package.img"
boot "$NEW"           # within two minutes of the start: not up yet
rc=0; out=$(run install "$OLD") || rc=$?
[ "$rc" = 3 ] && [[ $out == *"BOOT NOT written"* ]] && holds "$NEW" && cmp -s "$W/recovery" "$W/recovery.stock" &&
	[ -f "$W/state2/boot-deferred" ] || no "deferred install: rc $rc: $out"
out=$(run status)
[[ $out == *"waiting:  kernel"* && $out == *"Samsung's recovery"*"no spare"* ]] || no "status, waiting: $out"
ok "without a spare install writes nothing and waits (exit 3)"
up
out=$(run mark-ok)
[[ $out == *"came up: kept as"* && $out == *"written to RECOVERY"* && $out == *"written to BOOT"* ]] &&
	holds "$OLD" && rec_holds "$NEW" && [ ! -f "$W/state2/boot-deferred" ] && [ -f "$W/reboot-required" ] ||
	no "mark-ok writes the waiting kernel: $out"
ok "mark-ok confirms the running kernel, makes it the spare and writes the kernel that waited"

# --- RECOVERY writes that do not read back
out=$(run spare stock)
cmp -s "$W/recovery" "$W/recovery.stock" && [[ $out == *"Samsung's recovery again"* ]] || no "spare stock: $out"
ok "spare stock puts Samsung's recovery back"
put_boot "$NEW"
out=$(T510_BOOT_FAULT=recovery:1 "$TOOL" spare 2>&1)
[[ $out == *"try 1"* && $out == *"read back, sha256"* ]] && rec_holds "$NEW" || no "recovery fault 1: $out"
ok "a RECOVERY write that reads back wrong once is written again"
cp "$W/recovery.stock" "$W/recovery"
rc=0; out=$(T510_BOOT_FAULT=recovery:2 "$TOOL" spare 2>&1) || rc=$?
[ "$rc" = 1 ] && [[ $out == *"what it held before is back"* ]] && cmp -s "$W/recovery" "$W/recovery.stock" &&
	[ ! -f "$W/state2/recovery-writing" ] || no "recovery fault 2: rc $rc: $out"
ok "a RECOVERY write that never reads back puts back what it held"
rc=0; out=$(T510_BOOT_FAULT=recovery:4 "$TOOL" install "$OLD" 2>&1) || rc=$?
[ "$rc" = 1 ] && [[ $out == *"half written"* ]] && holds "$NEW" && [ -f "$W/state2/recovery-writing" ] ||
	no "recovery fault 4: rc $rc: $out"
out=$(run status)
[[ $out == *"a write that did not finish"* ]] || no "status, half written: $out"
ok "a RECOVERY that reads back neither says so, keeps its mark, and BOOT is not written"
out=$(run install "$OLD")
[[ $out == *"written to RECOVERY"* && $out == *"written to BOOT"* ]] && holds "$OLD" && rec_holds "$NEW" &&
	[ ! -f "$W/state2/recovery-writing" ] || no "install after a half write: $out"
ok "the next install writes RECOVERY whole again, then BOOT"

# --- T510_KERNEL_SPARE=no: RECOVERY is never written
cp "$W/recovery.stock" "$W/recovery"
echo 'T510_KERNEL_SPARE="no"' > "$W/default"
boot "$OLD"; up
out=$(run install "$NEW")
[[ $out == *"written to BOOT"* && $out != *"RECOVERY"* ]] && holds "$NEW" && cmp -s "$W/recovery" "$W/recovery.stock" ||
	no "spare off: $out"
rm "$W/default"
ok "T510_KERNEL_SPARE=no writes BOOT and leaves RECOVERY alone"

out=$("$TOOL" status)
[[ $out == *"BOOT:"* && $out == *"RECOVERY:"* && $out == *"good:"* && $out == *"previous:"* &&
	$out == *"stock:"*"kept in"* ]] || no "status: $out"
ok "status"
echo "$out"
echo "ALL $n PASSED"
