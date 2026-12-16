#!/bin/bash
# A Mesa build of build-mesa.sh tried on the tablet without installing it:
# its libgallium in a directory of its own (LD_LIBRARY_PATH, as
# tools/gpu/gsk-render-all.sh does), tools/gpu/gles-deriv-exact.c with all
# its cases, then the kernel log for GPU faults. Nothing else: nothing is
# installed, nothing restarted, the session's own Mesa stays.
#
# On the PC, put the test together (gles-deriv-exact cross-compiled, the
# mesa-libgallium package of out/mesa/debs and its sum, this script):
#   packaging/mesa/test-mesa-g71.sh --prepare [DEBDIR [OUTDIR]]
#       DEBDIR default out/mesa/debs, OUTDIR default out/mesa/tablet-test
# On the tablet, as the user, in a copy of OUTDIR:
#   bash test-mesa-g71.sh
# Exit 0: all cases agree and the kernel logged nothing of the GPU;
# 1: a case failed or the GPU faulted; 2: the test could not run.
set -u

die() { echo "test-mesa-g71: $*" >&2; exit 2; }

if [ "${1:-}" = --prepare ]; then
	T=$(cd "$(dirname "$0")/../.." && pwd)
	D=${2:-$T/out/mesa/debs} OUT=${3:-$T/out/mesa/tablet-test}
	deb=$(ls "$D"/mesa-libgallium_*+t510.*_arm64.deb 2>/dev/null | sort -V | tail -n1)
	[ -n "$deb" ] || die "no mesa-libgallium in $D"
	mkdir -p "$OUT" || exit 2
	rm -f "$OUT"/mesa-libgallium_*.deb
	cp "$deb" "$OUT/" && cp "$0" "$OUT/test-mesa-g71.sh" || exit 2
	(cd "$D" && grep " ${deb##*/}\$" SHA256SUMS) > "$OUT/SHA256SUMS" || die "${deb##*/} is not in $D/SHA256SUMS"
	aarch64-linux-gnu-gcc -O1 -o "$OUT/gles-deriv-exact" "$T/tools/gpu/gles-deriv-exact.c" \
		-L/usr/lib/aarch64-linux-gnu -lEGL -lGLESv2 -lm || die "gles-deriv-exact does not build"
	(cd "$OUT" && sha256sum -c --quiet SHA256SUMS) || die "the package does not match its sum"
	ls -la "$OUT"
	exit 0
fi

cd "${1:-$(dirname "$0")}" || exit 2
deb=$(ls mesa-libgallium_*_arm64.deb 2>/dev/null | tail -n1)
[ -n "$deb" ] || die "no mesa-libgallium package here"
[ -x ./gles-deriv-exact ] || die "no gles-deriv-exact here (--prepare on the PC)"
sha256sum -c --quiet SHA256SUMS || die "the package does not match its sum"

# the library must have the name the installed libEGL_mesa loads
rm -rf x lib
dpkg-deb -x "$deb" x || die "cannot unpack $deb"
lib=$(ls x/usr/lib/aarch64-linux-gnu/libgallium-*.so 2>/dev/null)
[ -n "$lib" ] || die "no libgallium in $deb"
[ -e "/usr/lib/aarch64-linux-gnu/${lib##*/}" ] ||
	die "the installed Mesa is another Ubuntu version than ${lib##*/}"
mkdir lib && mv "$lib" lib/ && rm -rf x
L=$PWD/lib

echo "== $(date '+%F %T') $(dpkg-deb -f "$deb" Package) $(dpkg-deb -f "$deb" Version)"
echo "   installed: $(dpkg-query -W -f '${Version}' "mesa-libgallium:$(dpkg --print-architecture)" 2>/dev/null)"
echo "   kernel: $(uname -r)"
since=$(date '+%F %T')
# (without the right to read it journalctl prints nothing and still succeeds)
[ -n "$(journalctl -k -b -n 1 -q 2>/dev/null)" ] || die "cannot read the kernel log (journalctl -k)"

# that the test's own library is the one loaded
used=$(timeout 20 env LD_LIBRARY_PATH="$L" MESA_SHADER_CACHE_DISABLE=true LD_DEBUG=libs \
	./gles-deriv-exact varying 2>&1 | sed -n 's/.*calling init: \(.*libgallium-.*\.so\).*/\1/p' | head -n1)
echo "   library: ${used:-not found}"
[ "$used" = "$L/${lib##*/}" ] || die "gles-deriv-exact did not load $L/${lib##*/}"

echo "== gles-deriv-exact"
out=$(timeout 60 env LD_LIBRARY_PATH="$L" MESA_SHADER_CACHE_DISABLE=true ./gles-deriv-exact 2>&1)
rc=$?
grep -v '^MESA\|pci id' <<<"$out"
echo "exit $rc"

sleep 1
echo "== kernel since $since"
k=$(journalctl -k --since "$since" --no-pager -q 2>/dev/null | grep -vi 's2m-charger\|s2mu005')
gpu=$(grep -Ei 'panfrost|mali|gpu|mmu|fault|sched|timeout' <<<"$k")
[ -n "$k" ] && echo "$k" || echo "(nothing)"

fail=0
[ "$rc" = 0 ] || fail=1
grep -q '^0 of [0-9]* cases failed$' <<<"$out" || fail=1
[ -z "$gpu" ] || { echo "!! GPU messages in the kernel log"; fail=1; }
echo "== $([ $fail = 0 ] && echo PASS || echo FAIL)"
exit $fail
