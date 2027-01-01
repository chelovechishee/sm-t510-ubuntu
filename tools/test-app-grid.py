#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""PC test: the overview's app grid, as it is drawn, after turns of the screen.

A headless GNOME Shell with the a13-phone extension, on buses, a home and a
list of dummy apps of its own (the bed of test-screen-relock.py: nothing here
reaches the PC's session, no window, no sound). Each scenario starts a Shell
of its own, turns the screen with the overview closed, open on its windows
and open on the grid, and looks at the grid after each turn: what the pages
hold, and where each icon is drawn (the two differed in 1.0.3: a fourth row
cut off at the page's bottom, 30 icons drawn on a page of 24).

    tools/test-app-grid.py [--ext DIR] [--device tablet|phone] [--log DIR]
                           [-j N] [SCENARIO...]
    tools/test-app-grid.py --list

A scenario takes about a minute and 0.5-0.6 GB; two run at a time.
Needs what test-screen-relock.py needs, but gsd-power.
"""
import argparse
import importlib.util
import os
import signal
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('relock', os.path.join(HERE, 'test-screen-relock.py'))
relock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(relock)
Fail = relock.Fail

MODE = {'tablet': (1200, 1920), 'phone': (1080, 2408)}
SCALE = {'tablet': 5 / 3, 'phone': 2}
FOLDER = 3      # apps in the one folder

# the screen's scale (the virtual monitor starts at 1)
SET_SCALE = """const call = (m, p) => new Promise((done, no) => Gio.DBus.session.call(
        'org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig', 'org.gnome.Mutter.DisplayConfig',
        m, p, null, 0, -1, null, (c, r) => { try { done(c.call_finish(r)); } catch (e) { no(e); } }));
    const [serial, [[[connector], [mode]]]] = (await call('GetCurrentState', null)).deepUnpack();
    const near = mode[5].reduce((a, b) => Math.abs(b - %f) < Math.abs(a - %f) ? b : a);
    await call('ApplyMonitorsConfig', new GLib.Variant('(uua(iiduba(ssa{sv}))a{sv})',
        [serial, 1, [[0, 0, near, 0, true, [[connector, mode[0], {}]]]], {}]));"""

# globalThis.look(): the grid once it is still, or after 4 s
LOOK = """const view = Main.overview._overview._controls._appDisplay, l = view._grid.layout_manager;
    const update = l._updatePages;
    globalThis.rounds = 0;
    l._updatePages = function () { globalThis.rounds++; update.call(this); };
    const state = () => {
        const w = l._pageWidth, h = l._pageHeight, cols = l.columnsPerPage;
        const held = l._pages.map(p => p.visibleChildren);
        const all = held.flat();
        const wrong = [];
        held.forEach((items, page) => items.forEach((item, i) => {
            const b = item.allocation;
            const row = held[page].slice(i - i % cols, i);
            if (Math.floor(b.x1 / w) !== page || b.x2 > (page + 1) * w + 1 || b.y2 > h + 1 ||
                row.some(o => o.allocation.y1 !== b.y1 || o.allocation.x1 >= b.x1) ||
                (i >= cols && items[i - cols].allocation.y1 >= b.y1))
                wrong.push(item.id);
        }));
        const drawn = held.map(() => 0);
        for (const item of l._container)
            drawn[Math.floor(item.allocation.x1 / w)]++;
        return {cols, rows: l.rowsPerPage, held: held.map(p => p.length), drawn, wrong: wrong.length,
            once: new Set(all).size === all.length && all.length === l._container.get_n_children() &&
                all.length === view._orderedItems.length && all.length === l._items.size,
            items: all.length, mapped: view.mapped, later: l._updateIconSizesLaterId,
            turned: Main.layoutManager.primaryMonitor.width > Main.layoutManager.primaryMonitor.height,
            page: view._grid.currentPage, rounds: globalThis.rounds};
    };
    globalThis.look = async () => {
        let last = '', still = 0, s;
        for (let t = 0; t < 4000 && still < 6; t += 50) {
            await wait(50);
            s = state();
            const now = JSON.stringify(s);
            still = now === last && !Main.overview.animationInProgress ? still + 1 : 0;
            last = now;
        }
        return {...s, still: still >= 6};
    };"""


class Bed(relock.Bed):
    """test-screen-relock.py's, with our apps and without gsd-power."""

    def __init__(self, ext, schemas, device, log, turned=False, text=1.2, items=36):
        self.device, self.turned, self.text, self.items = device, turned, text, items
        super().__init__(ext, schemas, device, log)
        self.js(SET_SCALE % ((SCALE[device],) * 2))
        self.js(LOOK)

    def spawn(self, argv):
        if argv[0] == 'gnome-shell':
            self._own_apps()
            folder = '/org/gnome/desktop/app-folders/'
            apps = [f'infolder{i}.desktop' for i in range(FOLDER)]
            for key, value in (('/org/gnome/desktop/interface/text-scaling-factor', str(self.text)),
                               (f'{folder}folder-children', "['Ours']"),
                               (f'{folder}folders/Ours/name', "'Ours'"),
                               (f'{folder}folders/Ours/apps', str(apps))):
                subprocess.run(['dconf', 'write', key, value], env=self.env, check=True)
            w, h = sorted(MODE[self.device], reverse=self.turned)
            argv[argv.index('--virtual-monitor') + 1] = f'{w}x{h}'
        elif argv[0].endswith('gsd-power'):
            argv = ['sleep', 'infinity']
        return super().spawn(argv)

    def owned(self, name):
        return name == 'org.gnome.SettingsDaemon.Power' or super().owned(name)

    def _own_apps(self):
        """XDG_DATA_DIRS: the PC's data, but for its applications: ours."""
        data = os.path.join(self.tmp, 'data')
        self.desktop = f'{data}/applications'
        os.makedirs(self.desktop)
        for n in os.listdir('/usr/share'):
            if n != 'applications':
                os.symlink(f'/usr/share/{n}', f'{data}/{n}')
        for i in range(FOLDER):
            self._app(f'infolder{i}', f'In folder {i}')
        # (the folder is one of the items)
        for i in range(self.items - 1):
            self._app(f'dummy{i:02}', f'App {i:02}' + (' of two lines' if i % 5 == 2 else ''))
        self.env['XDG_DATA_DIRS'] = data

    def _app(self, name, title):
        with open(f'{self.desktop}/{name}.desktop', 'w') as f:
            f.write(f'[Desktop Entry]\nType=Application\nName={title}\nExec=true\nIcon=system-run\n')

    def set_items(self, n):
        for i in range(max(n, self.items) - 1):
            p = f'{self.desktop}/dummy{i:02}.desktop'
            if i >= n - 1:
                if os.path.exists(p):
                    os.unlink(p)
            elif not os.path.exists(p):
                self._app(f'dummy{i:02}', f'App {i:02}')
        self.items = n
        for _ in range(40):
            self.run_for(0.25)
            if self.js('return Main.overview._overview._controls._appDisplay._orderedItems.length') == n:
                return
        raise Fail(f'{n} items: not taken up')

    def turn(self):
        self.turned = not self.turned
        # (upright and turned by the size the Shell started with)
        self.js("""const m = await mod('rotate.js'); await m.setTransform(await m.getTransform() ? 0 : 3);
            await wait(100)""")

    def check(self, what, shown=True):
        """The grid as held and as drawn. Returns what is wrong, or ''."""
        s = self.js('return await look()')
        self.note(f'{what}: {s}')
        per = s['cols'] * s['rows']
        bad = []
        if shown and (s['turned'] != self.turned or not s['mapped']):
            bad.append('not the grid that was asked for')
        if not s['still'] or s['later']:
            bad.append('does not settle')
        if not s['once'] or s['items'] != self.items:
            bad.append(f'{s["items"]} items of {self.items}, or one twice')
        if any(p > per for p in s['held']):
            bad.append('a page holds too many')
        if any(p != per for p in s['held'][:-1]) or not s['held'][-1]:
            bad.append('a page with holes')
        if s['drawn'] != s['held'] or s['wrong']:
            bad.append(f'drawn {s["drawn"]}, {s["wrong"]} icons out of place')
        if s['page'] >= len(s['held']):
            bad.append('on a page that is gone')
        return bad and f'{what}: {s["cols"]}x{s["rows"]}, pages {s["held"]}: {"; ".join(bad)}'


CLOSED = 'if (Main.overview.visible) { Main.overview.hide(); await wait(500); }'
WINDOWS = f'{CLOSED} Main.overview.show(); await wait(700);'
GRID = 'Main.overview.showApps(); await wait(400);'


def turns(b, what):
    """A turn there and back from each state; the grid opened after each."""
    bad = []
    for name, before, after in (('closed', CLOSED, WINDOWS + GRID), ('closed, straight to the grid', CLOSED, GRID),
                                ('on the windows', WINDOWS, WINDOWS + GRID), ('on the grid', GRID, GRID)):
        for _ in range(2):
            b.js(before)
            b.turn()
            b.js(after)
            bad.append(b.check(f'{what}, {"turned" if b.turned else "upright"}, {name}'))
    return bad


def counts(*numbers, **kw):
    def run(b):
        bad = []
        for n in numbers:
            if n != b.items:
                b.js(GRID)
                b.set_items(n)
            bad += turns(b, f'{n} items')
        return bad
    run.bed = {'items': numbers[0], **kw}
    return run


def text(b):
    """the text size changed while the grid is up, either way"""
    bad = []
    for _ in range(2):
        for size in (1.0, 1.6, 1.2, 1.6, 1.0, 1.2):
            b.js(f"{GRID} new Gio.Settings({{schema_id: 'org.gnome.desktop.interface'}})"
                 f".set_double('text-scaling-factor', {size}); await wait(300)")
            bad.append(b.check(f'text {size}, {"turned" if b.turned else "upright"}'))
        b.turn()
    return bad


def many(b):
    """24 turns, from each state in its turn"""
    return [x for i in range(3) for x in turns(b, f'round {i + 1}')]


def again(b):
    """the extension's part taken away and made again; GNOME's own methods are back in between"""
    bad = []
    for _ in range(2):
        own = b.js(f"""{GRID} const l = Main.overview._overview._controls._appDisplay._grid.layout_manager;
            a13._appGridFit.destroy();
            const own = ['adaptToSize', '_updatePages'].filter(n => Object.hasOwn(l, n));
            const {{AppGridFit}} = await mod('appGrid.js'); a13._appGridFit = new AppGridFit(); return own""")
        if own:
            bad.append(f'left behind: {own}')
        b.js(LOOK)
        bad += turns(b, 'made again')
    return bad


text.bed = many.bed = again.bed = {}
SCENARIOS = {
    'few': counts(10, 24), 'page': counts(25, 30), 'over': counts(31, 36), 'pages': counts(65, 90),
    'small_text': counts(31, 65, text=1.0), 'large_text': counts(24, 36, text=1.6),
    'start_turned': counts(36, 30, turned=True), 'text': text, 'many': many, 'again': again,
}


def run(name, a):
    """One scenario, in a process of its own (GLib's main loop is one a process)."""
    log = os.path.join(a.log, f'{name}.log')
    f = SCENARIOS[name]
    t = time.monotonic()
    bed = None
    try:
        bed = Bed(a.ext, a.schemas, a.device, log, **f.bed)
        looks = f(bed)
        bad, out = [x for x in looks if x], f'{len(looks)} looks'
    except Fail as e:
        bad, out = [str(e)], 'stopped'
    finally:
        if bed:
            bed.close()
    errors = sum('JS ERROR' in x for x in open(log, errors='replace'))
    if errors:
        bad.append(f'{errors} JS errors in {log}')
    print(f'{"FAIL" if bad else "PASS"} {name}: {out}, {len(bad)} bad, {time.monotonic() - t:.0f} s')
    for x in bad[:4]:
        print(f'       {x}')
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--ext', default=next((e for e in relock.EXTS if os.path.isdir(e)), None))
    ap.add_argument('--schemas', default=next((e for e in relock.SCHEMAS if os.path.isdir(e)), None))
    ap.add_argument('--device', choices=MODE, default='tablet' if os.path.isdir(relock.EXTS[1]) else 'phone')
    ap.add_argument('--log', default=None, help='keep the logs in this folder')
    ap.add_argument('-j', type=int, default=2)
    ap.add_argument('--list', action='store_true')
    ap.add_argument('--one', action='store_true', help=argparse.SUPPRESS)
    ap.add_argument('names', nargs='*')
    a = ap.parse_args()
    if a.list:
        print('\n'.join(SCENARIOS))
        return 0
    # (stopped from outside: the Shells go too)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))
    a.log = a.log or tempfile.mkdtemp(prefix='app-grid-log.')
    os.makedirs(a.log, exist_ok=True)
    if a.one:
        return run(a.names[0], a)
    waiting, running, failed = list(a.names or SCENARIOS), [], 0
    try:
        while waiting or running:
            while waiting and len(running) < a.j:
                running.append(subprocess.Popen(
                    [sys.executable, os.path.abspath(__file__), '--one', '--ext', a.ext, '--schemas', a.schemas,
                     '--device', a.device, '--log', a.log, waiting.pop(0)]))
            time.sleep(0.2)
            failed += sum(p.poll() not in (None, 0) for p in running)
            running = [p for p in running if p.poll() is None]
    finally:
        for p in running:
            p.terminate()
        for p in running:
            p.wait()
    print(f'{failed} failed; logs in {a.log}')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
