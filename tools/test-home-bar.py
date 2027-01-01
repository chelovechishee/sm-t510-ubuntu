#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""PC test: touches on the bottom bar's handle, as a finger gives them.

A headless GNOME Shell with the a13-phone extension (the bed of
test-app-grid.py: nothing here reaches the PC's session) and its virtual
touchscreen. What is asked: a tap on the handle goes a step home, also when
the finger slipped up to 4 mm (1.0.3: lost from 1.5 mm up, 2 mm sideways),
and while the overview closes (1.0.3: lost);
real swipes, up and sideways, do what they did; the handle lights up for its
own touches only (1.0.3: for any touch in the overview).

    tools/test-home-bar.py [--ext DIR] [--device tablet|phone] [--turned] [--log FILE]

About 75 s and 0.5 GB; upright and --turned may run side by side.
"""
import argparse
import importlib.util
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('grid', os.path.join(HERE, 'test-app-grid.py'))
grid = importlib.util.module_from_spec(spec)
spec.loader.exec_module(grid)

SETUP = """const G = await mod('gestures.js'), {mm} = await mod('unfold.js');
    const gs = a13._gestures, m = Main.layoutManager.primaryMonitor, wm = global.workspace_manager;
    const [left, centre, right] = G.barZones(m);
    const y = m.y + m.height - G.BAR_HEIGHT / 2, x = (centre[0] + centre[1]) / 2;
    const state = () => Main.overview.visible
        ? +Main.overview._overview.controls._stateAdjustment.value.toFixed(2) : 0;
    const go = async to => {
        if (to === 0) Main.overview.hide();
        // (GNOME's show() does nothing in a shown overview)
        else if (Main.overview.visible) Main.overview.dash.showAppsButton.checked = to === 2;
        else Main.overview.show(to);
        wm.get_workspace_by_index(1).activate(global.get_current_time());
        await wait(600);
        if (state() !== to) throw new Error(`at ${state()}, not ${to}`);
    };
    // [lit at once, lit on the way, the state after, still lit, the screen]
    const finger = async (x, y, dx, dy, ms, n = 1) => {
        const at = (f, k) => [x + f * 60 + dx * k, y + dy * k];
        for (let f = 0; f < n; f++) touch.notify_touch_down(us(), f, ...at(f, 0));
        await wait(25);
        const first = !!gs._pressed;
        let way = first;
        const steps = Math.max(4, Math.round(ms / 15));
        for (let i = 1; i <= steps; i++) {
            await wait(ms / steps);
            if (dx || dy)
                for (let f = 0; f < n; f++) touch.notify_touch_motion(us(), f, ...at(f, i / steps));
            way ||= !!gs._pressed;
        }
        await wait(25);
        way ||= !!gs._pressed;
        for (let f = 0; f < n; f++) touch.notify_touch_up(us(), f);
        await wait(800);
        return [first, way, state(), !!gs._pressed, wm.get_active_workspace_index()];
    };
"""

# what, from the state, the touch (js), lit at once, lit on the way, the state after, the screen after
TAPS = [(f'a tap, slipped {dx}, {dy} mm, from {s}', s, f'x, y, mm({dx}), mm({dy}), {ms}', True, True, (s + 1) % 3, 1)
        for s in (0, 1, 2)
        for dx, dy, ms in ((0, 0, 80), (0, -1.2, 90), (0, -2, 90), (0, -3.5, 120), (2.5, 0, 90), (-3.5, 0, 120),
                           (2, -2, 90), (0, -2, 300))
        if s < 2 or not dx and dy >= -2]
BESIDE = '(left[1] + centre[0]) / 2, y'
SWIPES = [
    ('a swipe up, 30 mm', 0, 'x, y, 0, -mm(34), 500', True, True, 1, 1),
    ('a swipe up, 12 mm, slow: back', 0, 'x, y, 0, -mm(12), 900', True, True, 0, 1),
    ('a slow slip, 3 mm: back', 0, 'x, y, 0, -mm(3), 900', True, True, 0, 1),
    ('a swipe sideways, 35 mm, to the next screen', 0, 'x, y, -mm(35), 0, 400', True, True, 0, 2),
    ('a swipe sideways, 35 mm, to the screen before', 0, 'x, y, mm(35), 0, 400', True, True, 0, 0),
]
OTHERS = [(f'{n} finger(s) on the background, {what}, from {s}', s, f'm.x + mm(5), m.y + m.height * 0.55, {move}, {n}',
           False, False, None, None)
          for s in (1, 2) for n, what, move in ((1, 'a tap', '0, 0, 80'), (1, 'down', '0, mm(20), 200'),
                                                (3, 'up', '0, -mm(25), 200'))]
# two taps: from the state, ms between them, the state after (the second
# lands while the overview opens, closes or is closed)
AGAIN = [(0, 60, 2), (0, 400, 2), (2, 20, 1), (2, 100, 1), (2, 160, 1), (2, 400, 1)]
TABLET = [
    ('a tap beside the handle', 0, f'{BESIDE}, 0, 0, 80', False, False, 0, 1),
    ('a swipe up beside the handle', 0, f'{BESIDE}, 0, -mm(34), 500', False, True, 1, 1),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--ext', default=next((e for e in grid.relock.EXTS if os.path.isdir(e)), None))
    ap.add_argument('--schemas', default=next((e for e in grid.relock.SCHEMAS if os.path.isdir(e)), None))
    ap.add_argument('--device', choices=grid.MODE, default='tablet')
    ap.add_argument('--turned', action='store_true')
    ap.add_argument('--log', default=None)
    a = ap.parse_args()
    log = a.log or tempfile.mkstemp(prefix='home-bar.', suffix='.log')[1]
    cases = TAPS + SWIPES + OTHERS + (TABLET if a.device == 'tablet' else [])
    failed = 0
    bed = grid.Bed(a.ext, a.schemas, a.device, log, items=12, turned=a.turned)
    try:
        bed.js("""new Gio.Settings({schema_id: 'org.gnome.mutter'}).set_boolean('dynamic-workspaces', false);
            new Gio.Settings({schema_id: 'org.gnome.desktop.wm.preferences'}).set_int('num-workspaces', 3);
            await wait(300)""")
        for start, pause, state in AGAIN:
            got = bed.js(f'{SETUP} await go({start}); await tap(x, y); await wait({pause}); await tap(x, y);'
                         ' await wait(900); return state()')
            if got != state:
                failed += 1
                print(f'FAIL two taps from {start}, {pause} ms apart: {got}, wanted {state}')
        for what, start, touch, lit, way, state, screen in cases:
            got = bed.js(f'{SETUP} await go({start}); return await finger({touch})')
            want = [lit, way, got[2] if state is None else state, False, got[4] if screen is None else screen]
            if got != want:
                failed += 1
                print(f'FAIL {what}: {got}, wanted {want}')
    finally:
        bed.close()
    errors = sum('JS ERROR' in x or 'overview: the swipe' in x for x in open(log, errors='replace'))
    total = len(cases) + len(AGAIN)
    print(f'{total - failed} of {total} as wanted, {errors} JS errors; log {log}')
    return 1 if failed or errors else 0


if __name__ == '__main__':
    sys.exit(main())
