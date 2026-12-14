#!/bin/bash
# Take the GNOME Shell extension a13-phone@a13 from a checkout of the phone
# port (github.com/chelovechishee/sm-a137f-ubuntu, any branch or worktree)
# into desktop/extension/, the tablet's own copy that t510-desktop ships.
# The two projects share no package: the tablet carries a copy, and this
# script is how the copy follows the phone's. It records where it came from
# in desktop/extension/SOURCE; commit the result in one commit that names
# that source.
#
#   desktop/sync-extension.sh PHONE_TREE
#
# Copied:
#   image/overlay/usr/share/gnome-shell/extensions/a13-phone@a13/
#                                      -> desktop/extension/a13-phone@a13/
#   image/overlay/usr/share/glib-2.0/schemas/org.a13.phone*.gschema.xml
#                                      -> desktop/extension/schemas/
#   image/locale/*/a13-phone.po        -> desktop/extension/po/
#   the root helper of the top bar's stats panel (the GPU's load and its
#   apps), under the same paths:
#   image/overlay/usr/libexec/a13-gpu-top,
#   image/overlay/usr/lib/systemd/system/a13-gpu-top.service,
#   image/overlay/usr/share/dbus-1/system-services/org.a13.GpuTop.service,
#   image/overlay/usr/share/dbus-1/system.d/org.a13.GpuTop.conf,
#   image/overlay/usr/share/polkit-1/actions/org.a13.gputop.policy
#                                      -> desktop/extension/system/
# The extension keeps its UUID (its schemas, its D-Bus names and its
# translations are named after it); only metadata.json's name and
# description say "tablet".
set -euo pipefail

T=$(cd "$(dirname "$0")/.." && pwd)
D=$T/desktop/extension
die() { echo "sync-extension: $*" >&2; exit 1; }
[ $# = 1 ] || { sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 1; }
P=$(cd "$1" && pwd) || die "no directory $1"
EXT=$P/image/overlay/usr/share/gnome-shell/extensions/a13-phone@a13
[ -f "$EXT/metadata.json" ] && [ -f "$EXT/extension.js" ] || die "$P is not the phone port's tree (no $EXT)"
ls "$P"/image/overlay/usr/share/glib-2.0/schemas/org.a13.phone*.gschema.xml >/dev/null 2>&1 ||
	die "no org.a13.phone schemas in $P"
SYSTEM="usr/libexec/a13-gpu-top
usr/lib/systemd/system/a13-gpu-top.service
usr/share/dbus-1/system-services/org.a13.GpuTop.service
usr/share/dbus-1/system.d/org.a13.GpuTop.conf
usr/share/polkit-1/actions/org.a13.gputop.policy"
for f in $SYSTEM; do
	[ -f "$P/image/overlay/$f" ] || die "no $f in $P/image/overlay"
done

commit=$(git -C "$P" rev-parse HEAD 2>/dev/null || echo unknown)
branch=$(git -C "$P" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)
dirty=$(git -C "$P" status --porcelain -- image/overlay/usr/share/gnome-shell/extensions/a13-phone@a13 \
	image/overlay/usr/share/glib-2.0/schemas image/locale \
	$(printf 'image/overlay/%s ' $SYSTEM) 2>/dev/null | head -c1)

rm -rf "$D.new"
mkdir -p "$D.new/schemas" "$D.new/po"
cp -a "$EXT" "$D.new/a13-phone@a13"
find "$D.new" -name __pycache__ -prune -exec rm -rf {} +
cp "$P"/image/overlay/usr/share/glib-2.0/schemas/org.a13.phone*.gschema.xml "$D.new/schemas/"
for po in "$P"/image/locale/*/a13-phone.po; do
	[ -f "$po" ] || continue
	lang=$(basename "$(dirname "$po")")
	cp "$po" "$D.new/po/$lang.po"
done
for f in $SYSTEM; do
	install -D -m 644 "$P/image/overlay/$f" "$D.new/system/$f"
done
chmod 755 "$D.new/system/usr/libexec/a13-gpu-top"
# the tablet's name and description; everything else as the phone has it
python3 - "$D.new/a13-phone@a13/metadata.json" <<'EOF'
import json, sys
p = sys.argv[1]
m = json.load(open(p))
m["name"] = "A13 tablet"
m["description"] = ("The Galaxy Tab A 10.1 (SM-T510) as a touch tablet: the phone port's "
                    "interface (swipes, the curtain and PIN pad on the lock screen, the "
                    "power key, the quick settings) on a 10-inch screen in portrait "
                    "and landscape, with ordinary GNOME windows")
json.dump(m, open(p, "w"), indent=2, ensure_ascii=False)
open(p, "a").write("\n")
EOF
cat > "$D.new/SOURCE" <<EOF
# desktop/sync-extension.sh: the phone port's tree this copy came from
commit $commit
branch $branch
changed ${dirty:+yes (uncommitted changes in the copied paths)}${dirty:-no}
EOF
# the copy is checked before it replaces the old one
for f in "$D.new"/schemas/*.gschema.xml; do
	xmllint --noout "$f" 2>/dev/null || python3 -c 'import sys, xml.dom.minidom as x; x.parse(sys.argv[1])' "$f" ||
		die "$f is not well-formed"
done
for po in "$D.new"/po/*.po; do
	[ -f "$po" ] || continue
	msgfmt -c -o /dev/null "$po" || die "$po does not compile"
done
glib-compile-schemas --strict --dry-run "$D.new/schemas" || die "the schemas do not compile"
python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$D.new/system/usr/libexec/a13-gpu-top" ||
	die "a13-gpu-top does not parse"
for f in "$D.new"/system/usr/share/dbus-1/system.d/*.conf "$D.new"/system/usr/share/polkit-1/actions/*.policy; do
	python3 -I -c 'import sys, xml.dom.minidom as x; x.parse(sys.argv[1])' "$f" 2>/dev/null ||
		die "$f is not well-formed"
done
rm -rf "$D"
mv "$D.new" "$D"
echo "desktop/extension: a13-phone@a13 from $branch $commit${dirty:+ (with uncommitted changes)}"
