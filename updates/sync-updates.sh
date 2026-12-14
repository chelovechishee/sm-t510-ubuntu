#!/bin/bash
# Take the phone port's update mechanism from a checkout of it
# (github.com/chelovechishee/sm-a137f-ubuntu, any branch or worktree) into
# updates/phone/, the tablet's own copy that t510-updates ships, as
# desktop/sync-extension.sh does for the extension. It records where it
# came from in updates/SOURCE; commit the result in one commit that names
# that source. The tablet's own files (its repository's origin for
# unattended-upgrades, update-notifier kept out of the session) are in
# updates/overlay/ and are not touched.
#
#   updates/sync-updates.sh PHONE_TREE
#
# Copied, under the same paths (updates/phone/usr/...):
#   image/overlay/usr/sbin/a13-updates          what the automatic updates
#                                               changed, and the way back
#   image/overlay/usr/sbin/a13-update-snapshot  the state before them
#   image/overlay/usr/lib/systemd/system/apt-daily-upgrade.service.d/10-a13.conf
#                                               the snapshot first; no sleep
#                                               while they install
#   image/overlay-release/usr/sbin/a13-first-update
#   image/overlay-release/usr/lib/a13-first-update/{apt.conf,last.conf,dpkg-state.sh}
#   image/overlay-release/usr/lib/systemd/system/a13-first-update.service
#   image/overlay-release/usr/lib/NetworkManager/dispatcher.d/61-a13-first-update
#                                               the first updates of a new
#                                               install, once, the first
#                                               time it is online
set -euo pipefail

T=$(cd "$(dirname "$0")/.." && pwd)
D=$T/updates/phone
die() { echo "sync-updates: $*" >&2; exit 1; }
[ $# = 1 ] || { sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 1; }
P=$(cd "$1" && pwd) || die "no directory $1"
FILES="overlay/usr/sbin/a13-updates
overlay/usr/sbin/a13-update-snapshot
overlay/usr/lib/systemd/system/apt-daily-upgrade.service.d/10-a13.conf
overlay-release/usr/sbin/a13-first-update
overlay-release/usr/lib/a13-first-update/apt.conf
overlay-release/usr/lib/a13-first-update/last.conf
overlay-release/usr/lib/a13-first-update/dpkg-state.sh
overlay-release/usr/lib/systemd/system/a13-first-update.service
overlay-release/usr/lib/NetworkManager/dispatcher.d/61-a13-first-update"
for f in $FILES; do
	[ -f "$P/image/$f" ] || die "$P is not the phone port's tree (no image/$f)"
done

commit=$(git -C "$P" rev-parse HEAD 2>/dev/null || echo unknown)
branch=$(git -C "$P" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)
dirty=$(git -C "$P" status --porcelain -- $(printf 'image/%s ' $FILES) 2>/dev/null | head -c1)

rm -rf "$D.new"
for f in $FILES; do
	install -D -m 644 "$P/image/$f" "$D.new/${f#*/}"
done
chmod 755 "$D.new/usr/sbin/a13-updates" "$D.new/usr/sbin/a13-update-snapshot" \
	"$D.new/usr/sbin/a13-first-update" "$D.new/usr/lib/NetworkManager/dispatcher.d/61-a13-first-update"
# the copy is checked before it replaces the old one
python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$D.new/usr/sbin/a13-updates" ||
	die "a13-updates does not parse"
for s in usr/sbin/a13-update-snapshot usr/sbin/a13-first-update usr/lib/a13-first-update/dpkg-state.sh \
	usr/lib/NetworkManager/dispatcher.d/61-a13-first-update; do
	sh -n "$D.new/$s" 2>/dev/null || bash -n "$D.new/$s" || die "$s does not parse"
done
rm -rf "$D"
mv "$D.new" "$D"
cat > "$T/updates/SOURCE" <<EOS
# updates/sync-updates.sh: the phone port's tree this copy came from
commit $commit
branch $branch
changed ${dirty:+yes (uncommitted changes in the copied paths)}${dirty:-no}
EOS
echo "updates/phone: the update mechanism from $branch $commit${dirty:+ (with uncommitted changes)}"
