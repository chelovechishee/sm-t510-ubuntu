#!/bin/bash
# Take the phone port's word engine for the on-screen keyboard (pkg/a13-words
# of github.com/chelovechishee/sm-a137f-ubuntu, any branch or worktree) into
# words/phone/, the tablet's own copy that t510-words-ru is built from, as
# desktop/sync-extension.sh does for the extension. It records where it came
# from in words/SOURCE; commit the result in one commit that names that
# source.
#
#   words/sync-words.sh PHONE_TREE
#
# Copied: every file of pkg/a13-words that the phone's git tracks (the
# engine's C, its Makefile, the user unit and D-Bus activation file of
# dist/systemd, the word list's scripts in data/, the PC's test tools, the
# README and the licences of the word list's sources), under the same
# paths. Not copied, as on the phone: the word list itself (words.a13w,
# 25 MB, made by data/build-data.sh; scripts/make-debs.sh takes it from
# out/words/ and checks it against packaging/t510-words-ru/words.sha256).
set -euo pipefail

T=$(cd "$(dirname "$0")/.." && pwd)
D=$T/words/phone
die() { echo "sync-words: $*" >&2; exit 1; }
[ $# = 1 ] || { sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 1; }
P=$(cd "$1" && pwd) || die "no directory $1"
W=pkg/a13-words
for f in Makefile engine/engine.c engine/daemon.c dist/systemd/a13-words.service \
	dist/systemd/org.a13.Words.service LICENSES.md; do
	[ -f "$P/$W/$f" ] || die "$P is not the phone port's tree (no $W/$f)"
done
FILES=$(git -C "$P" ls-files -- "$W") || die "$P is not a git checkout"
[ -n "$FILES" ] || die "git tracks nothing under $P/$W"

commit=$(git -C "$P" rev-parse HEAD)
branch=$(git -C "$P" rev-parse --abbrev-ref HEAD)
dirty=$(git -C "$P" status --porcelain -- "$W" | head -c1)

rm -rf "$D.new"
for f in $FILES; do
	install -D -m 644 "$P/$f" "$D.new/${f#"$W"/}"
done
chmod 755 "$D.new/data/build-data.sh" "$D.new/tools/eval-all.sh"
# the copy is checked before it replaces the old one: the engine compiles
# for the PC (the tablet's build is make-debs.sh's)
make -s -C "$D.new" B="$D.new/build" all >/dev/null || die "the engine does not build"
rm -rf "$D.new/build"
rm -rf "$D"
mv "$D.new" "$D"
cat > "$T/words/SOURCE" <<EOS
# words/sync-words.sh: the phone port's tree this copy came from
commit $commit
branch $branch
changed ${dirty:+yes (uncommitted changes in $W)}${dirty:-no}
EOS
echo "words/phone: the word engine from $branch $commit${dirty:+ (with uncommitted changes)}"
