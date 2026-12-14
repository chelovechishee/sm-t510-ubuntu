#!/bin/bash
# gsk-render-all.sh NODE PREFIX: renders NODE with cairo, gl on the system
# Mesa and gl on the Mesa in ./lib (LD_LIBRARY_PATH), into PREFIX-*.png.
# Run on the tablet inside a session (uses the Wayland display connection,
# creates no window).
set -u
cd "$(dirname "$0")"
export WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-0} XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)} GDK_BACKEND=wayland
export MESA_SHADER_CACHE_DISABLE=true
unset GSK_RENDERER
N=$1 P=$2
timeout 60 gtk4-rendernode-tool render --renderer=cairo "$N" "$P-cairo.png"
timeout 60 gtk4-rendernode-tool render --renderer=gl "$N" "$P-gl-stock.png"
LD_LIBRARY_PATH=$PWD/lib BIFROST_DERIV_DEBUG=${BIFROST_DERIV_DEBUG:-0} \
	timeout 60 gtk4-rendernode-tool render --renderer=gl "$N" "$P-gl-patched.png" 2>&1 | sort | uniq -c
ls -la "$P"-*.png
