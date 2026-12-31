#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""PC test: the lit lock screen goes dark again by itself.

A headless GNOME Shell with the a13-phone extension and the real gsd-power,
on buses of their own (nothing here reaches the PC's session or its system
bus, no window, no sound), with stand-ins for UPower (the charger), logind
and gnome-session (inhibitors, the idle presence). Each scenario starts a
Shell of its own; what is watched is mutter's PowerSaveMode (0 lit, 3 dark).

    tools/test-screen-relock.py [--ext DIR] [--device tablet|phone]
                                [--log DIR] [-j N] [SCENARIO...]
    tools/test-screen-relock.py --list

A scenario takes 30-120 s, in real time (gsd-power's times are fixed).
Needs gnome-shell 50, gnome-settings-daemon, dbus-daemon, python3-gi.
"""
import argparse
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

import warnings

import gi
gi.require_version('Gio', '2.0')
from gi.repository import Gio, GLib  # noqa: E402

warnings.filterwarnings('ignore', category=DeprecationWarning)
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
EXTS = [os.path.join(REPO, p) for p in (
    'image/overlay/usr/share/gnome-shell/extensions/a13-phone@a13', 'desktop/extension/a13-phone@a13')]
SCHEMAS = [os.path.join(REPO, p) for p in (
    'image/overlay/usr/share/glib-2.0/schemas', 'desktop/extension/schemas')]

BUS_CONF = '''<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig><type>session</type><listen>unix:path=%s</listen><auth>EXTERNAL</auth>
<servicedir>%s</servicedir>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/>
<allow own="*"/></policy></busconfig>'''

UPOWER = '''<node><interface name="org.freedesktop.UPower">
<method name="EnumerateDevices"><arg type="ao" direction="out"/></method>
<method name="GetDisplayDevice"><arg type="o" direction="out"/></method>
<method name="GetCriticalAction"><arg type="s" direction="out"/></method>
<property name="DaemonVersion" type="s" access="read"/><property name="OnBattery" type="b" access="read"/>
<property name="LidIsClosed" type="b" access="read"/><property name="LidIsPresent" type="b" access="read"/>
<signal name="DeviceAdded"><arg type="o"/></signal></interface></node>'''
UPDEV = '''<node><interface name="org.freedesktop.UPower.Device">
<property name="Type" type="u" access="read"/><property name="State" type="u" access="read"/>
<property name="Percentage" type="d" access="read"/><property name="IsPresent" type="b" access="read"/>
<property name="PowerSupply" type="b" access="read"/><property name="WarningLevel" type="u" access="read"/>
<property name="TimeToEmpty" type="x" access="read"/><property name="TimeToFull" type="x" access="read"/>
<property name="IconName" type="s" access="read"/></interface></node>'''
LOGIN = '''<node><interface name="org.freedesktop.login1.Manager">
<method name="Inhibit"><arg type="s" direction="in"/><arg type="s" direction="in"/>
<arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="h" direction="out"/></method>
<method name="ListInhibitors"><arg type="a(ssssuu)" direction="out"/></method>
<method name="GetSession"><arg type="s" direction="in"/><arg type="o" direction="out"/></method>
<property name="LidClosed" type="b" access="read"/><property name="BlockInhibited" type="s" access="read"/>
<signal name="PrepareForSleep"><arg type="b"/></signal></interface></node>'''
GDM = '''<node><interface name="org.gnome.DisplayManager.Manager">
<property name="Version" type="s" access="read"/></interface></node>'''
SESSION = '''<node><interface name="org.gnome.SessionManager">
<method name="RegisterClient"><arg type="s" direction="in"/><arg type="s" direction="in"/>
<arg type="o" direction="out"/></method>
<method name="Inhibit"><arg type="s" direction="in"/><arg type="u" direction="in"/><arg type="s" direction="in"/>
<arg type="u" direction="in"/><arg type="u" direction="out"/></method>
<method name="Uninhibit"><arg type="u" direction="in"/></method>
<method name="IsInhibited"><arg type="u" direction="in"/><arg type="b" direction="out"/></method>
<method name="GetInhibitors"><arg type="ao" direction="out"/></method>
<method name="CanShutdown"><arg type="b" direction="out"/></method>
<property name="SessionIsActive" type="b" access="read"/><property name="InhibitedActions" type="u" access="read"/>
<property name="SessionName" type="s" access="read"/>
<signal name="InhibitorAdded"><arg type="o"/></signal><signal name="InhibitorRemoved"><arg type="o"/></signal>
</interface></node>'''
INHIBITOR = '''<node><interface name="org.gnome.SessionManager.Inhibitor">
<method name="GetAppId"><arg type="s" direction="out"/></method>
<method name="GetReason"><arg type="s" direction="out"/></method>
<method name="GetFlags"><arg type="u" direction="out"/></method></interface></node>'''
PRESENCE = '''<node><interface name="org.gnome.SessionManager.Presence">
<method name="SetStatus"><arg type="u" direction="in"/></method><property name="status" type="u" access="read"/>
<signal name="StatusChanged"><arg type="u"/></signal></interface></node>'''

V = GLib.Variant


class Fail(Exception):
    pass


class Bed:
    """The buses, the stand-ins, the Shell and gsd-power."""

    def __init__(self, ext, schemas, device, log, idle_delay=60, locked=False):
        self.t0 = time.monotonic()
        self.procs = []
        self.tmp = tempfile.mkdtemp(prefix='relock.', dir=os.environ.get('RELOCK_TMP'))
        self.log = open(log, 'w')
        self.changes = []          # (t, mode)
        self.inhibitors = {}
        self.slow = 0              # s that gnome-session's Inhibit takes to answer
        self.cookie = 0
        self.fds = []
        try:
            self._start(ext, schemas, device, idle_delay, locked)
        except BaseException:
            self.close()
            raise

    def _start(self, ext, schemas, device, idle_delay, locked):
        d = {n: os.path.join(self.tmp, n) for n in ('home', 'run', 'config', 'cache', 'services', 'schemas')}
        for p in d.values():
            os.makedirs(p, mode=0o700)
        # only what the scenario needs may start by itself
        for n in ('org.gnome.ScreenSaver.service', 'ca.desrt.dconf.service'):
            text = open(f'/usr/share/dbus-1/services/{n}').read()
            open(f'{d["services"]}/{n}', 'w').write(
                '\n'.join(x for x in text.splitlines() if not x.startswith('SystemdService')) + '\n')
        for f in os.listdir(schemas):
            if f.endswith('.gschema.xml'):
                shutil.copy(os.path.join(schemas, f), d['schemas'])
        subprocess.run(['glib-compile-schemas', d['schemas']], check=True)
        exts = f'{d["home"]}/.local/share/gnome-shell/extensions'
        shutil.copytree(ext, f'{exts}/a13-phone@a13')
        shutil.copytree(os.path.join(HERE, 'screen-relock'), f'{exts}/relocktest@test')
        env = {k: v for k, v in os.environ.items() if k not in (
            'DISPLAY', 'WAYLAND_DISPLAY', 'DBUS_SESSION_BUS_ADDRESS', 'DBUS_SYSTEM_BUS_ADDRESS',
            'XDG_SESSION_ID', 'PULSE_SERVER')}
        env.update(HOME=d['home'], XDG_CONFIG_HOME=d['config'], XDG_CACHE_HOME=d['cache'],
                   XDG_DATA_HOME=f'{d["home"]}/.local/share', XDG_RUNTIME_DIR=d['run'],
                   GSETTINGS_SCHEMA_DIR=d['schemas'], LIBGL_ALWAYS_SOFTWARE='1',
                   CANBERRA_DRIVER='null', G_MESSAGES_DEBUG='power-plugin')
        self.env = env
        self.conns = {}
        for bus in ('SESSION', 'SYSTEM'):
            path = f'{d["run"]}/{bus.lower()}'
            conf = f'{self.tmp}/{bus}.conf'
            open(conf, 'w').write(BUS_CONF % (path, d['services'] if bus == 'SESSION' else self.tmp))
            env[f'DBUS_{bus}_BUS_ADDRESS'] = f'unix:path={path}'
            self.spawn(['dbus-daemon', f'--config-file={conf}', '--nofork'])
            self.until(lambda: os.path.exists(path), 5, 'a bus')
            self.conns[bus] = Gio.DBusConnection.new_for_address_sync(
                env[f'DBUS_{bus}_BUS_ADDRESS'],
                Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
                None, None)
        self.ses, self.sys = self.conns['SESSION'], self.conns['SYSTEM']
        self.props = {
            'org.freedesktop.UPower': {
                'DaemonVersion': V('s', '1.91.1'), 'OnBattery': V('b', False), 'LidIsClosed': V('b', False),
                'LidIsPresent': V('b', False)},
            'org.freedesktop.UPower.Device': {
                'Type': V('u', 2), 'State': V('u', 1), 'Percentage': V('d', 80.0), 'IsPresent': V('b', True),
                'PowerSupply': V('b', True), 'WarningLevel': V('u', 1), 'TimeToEmpty': V('x', 0),
                'TimeToFull': V('x', 0), 'IconName': V('s', 'battery-good-symbolic')},
            'org.freedesktop.login1.Manager': {'LidClosed': V('b', False), 'BlockInhibited': V('s', '')},
            # (the Shell locks only where GDM can unlock)
            'org.gnome.DisplayManager.Manager': {'Version': V('s', '50.0')},
            'org.gnome.SessionManager': {
                'SessionIsActive': V('b', True), 'InhibitedActions': V('u', 0), 'SessionName': V('s', 'ubuntu')},
            'org.gnome.SessionManager.Presence': {'status': V('u', 0)}}
        self.export(self.sys, '/org/freedesktop/UPower', UPOWER)
        self.export(self.sys, '/org/freedesktop/UPower/devices/DisplayDevice', UPDEV)
        self.export(self.sys, '/org/freedesktop/login1', LOGIN)
        self.export(self.sys, '/org/gnome/DisplayManager/Manager', GDM)
        self.export(self.ses, '/org/gnome/SessionManager', SESSION)
        self.export(self.ses, '/org/gnome/SessionManager/Presence', PRESENCE)
        for c, n in ((self.sys, 'org.freedesktop.UPower'), (self.sys, 'org.freedesktop.login1'),
                     (self.sys, 'org.gnome.DisplayManager'),
                     (self.ses, 'org.gnome.SessionManager')):
            Gio.bus_own_name_on_connection(c, n, 0, None, None)
        self.run_for(0.2)
        for key, value in (
                ('/org/gnome/shell/enabled-extensions', "['a13-phone@a13','relocktest@test']"),
                ('/org/gnome/shell/welcome-dialog-last-shown-version', "'999'"),
                ('/org/a13/phone/device', f"'{device}'"),
                ('/org/gnome/desktop/session/idle-delay', f'uint32 {idle_delay}'),
                ('/org/gnome/desktop/screensaver/lock-delay', 'uint32 0'),
                ('/org/gnome/settings-daemon/plugins/power/sleep-inactive-battery-type', "'nothing'"),
                ('/org/gnome/settings-daemon/plugins/power/sleep-inactive-ac-type', "'nothing'")):
            p = self.spawn(['dconf', 'write', key, value])
            self.until(lambda: p.poll() is not None, 10, 'dconf')
        size = '1200x1920' if device == 'tablet' else '1080x2408'
        self.shell = self.spawn(['gnome-shell', '--headless', '--wayland', '--no-x11', '--virtual-monitor', size,
                                 f'--wayland-display=relock-{os.getpid()}', '--force-animations'])
        self.until(lambda: self.owned('org.a13.RelockTest'), 40, 'the Shell')
        self.ses.signal_subscribe('org.gnome.Mutter.DisplayConfig', 'org.freedesktop.DBus.Properties',
                                  'PropertiesChanged', None, None, 0, self._display)
        self.mode = self.get_mode()
        self.gsd = self.spawn(['/usr/libexec/gsd-power', '--verbose'])
        self.until(lambda: self.owned('org.gnome.SettingsDaemon.Power'), 15, 'gsd-power')
        self._presence(idle_delay)
        self.idle_delay = idle_delay
        # (the extension locks the session at its start, the lock screen lit)
        if locked:
            if not self.js('return Main.sessionMode.isLocked') or not self.lit:
                raise Fail('not locked and lit at the start')
            self.run_for(2)
            return
        self.run_for(3)
        self.unlock()

    # ---- processes and the loop --------------------------------------------

    def spawn(self, argv):
        p = subprocess.Popen(argv, env=self.env, stdin=subprocess.DEVNULL, stdout=self.log, stderr=self.log,
                             start_new_session=True)
        self.procs.append(p)
        return p

    def note(self, text):
        self.log.write(f'RELOCK {time.monotonic() - self.t0:7.2f} {text}\n')
        self.log.flush()

    def run_for(self, s):
        self.until(lambda: False, s, None)

    def until(self, cond, s, what):
        end = time.monotonic() + s
        ctx = GLib.MainContext.default()
        while time.monotonic() < end:
            while ctx.iteration(False):
                pass
            if cond():
                return True
            time.sleep(0.02)
        if what:
            raise Fail(f'timed out: {what}')
        return False

    def close(self):
        for p in reversed(self.procs):
            if p.poll() is None:
                try:
                    os.killpg(p.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
        end = time.monotonic() + 4
        while time.monotonic() < end and any(p.poll() is None for p in self.procs):
            time.sleep(0.05)
        for p in self.procs:
            if p.poll() is None:
                os.killpg(p.pid, signal.SIGKILL)
            p.wait()
        self.log.close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    # ---- the stand-ins ------------------------------------------------------

    def export(self, conn, path, xml):
        iface = Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0]
        return conn.register_object(path, iface, self._call, lambda c, s, p, i, n: self.props[i][n], None)

    def _call(self, conn, sender, path, iface, method, args, inv):
        a = args.unpack()
        out = None
        if method == 'EnumerateDevices':
            out = V('(ao)', ([],))
        elif method == 'GetDisplayDevice':
            out = V('(o)', ('/org/freedesktop/UPower/devices/DisplayDevice',))
        elif method == 'GetCriticalAction':
            out = V('(s)', ('PowerOff',))
        elif method == 'RegisterClient':
            out = V('(o)', ('/org/gnome/SessionManager/Client1',))
        elif method == 'ListInhibitors':
            out = V('(a(ssssuu))', ([],))
        elif method == 'GetSession':
            out = V('(o)', ('/org/freedesktop/login1/session/_1',))
        elif method == 'CanShutdown':
            out = V('(b)', (True,))
        elif iface.startswith('org.freedesktop.login1') and method == 'Inhibit':
            r, w = os.pipe()
            fds = Gio.UnixFDList.new_from_array([w])
            self.fds.append(r)
            inv.return_value_with_unix_fd_list(V('(h)', (0,)), fds)
            return
        elif method == 'Inhibit':
            self.cookie += 1
            opath = f'/org/gnome/SessionManager/Inhibitor{self.cookie}'
            reg = self.export(self.ses, opath, INHIBITOR)
            self.inhibitors[self.cookie] = (a[0], a[2], a[3], opath, reg)
            self.note(f'inhibit {self.cookie}: {a[2]}')
            self._inhibited('InhibitorAdded', opath)
            out = V('(u)', (self.cookie,))
            if self.slow:
                # gnome-session busy: held at once, the answer late
                GLib.timeout_add(int(self.slow * 1000), lambda: inv.return_value(out))
                return
        elif method == 'Uninhibit':
            i = self.inhibitors.pop(a[0], None)
            self.note(f'uninhibit {a[0]}')
            if i:
                self.ses.unregister_object(i[4])
                self._inhibited('InhibitorRemoved', i[3])
        elif method == 'IsInhibited':
            out = V('(b)', (bool(self.props['org.gnome.SessionManager']['InhibitedActions'].unpack() & a[0]),))
        elif method == 'GetInhibitors':
            out = V('(ao)', ([i[3] for i in self.inhibitors.values()],))
        elif method in ('GetAppId', 'GetReason', 'GetFlags'):
            i = next((i for i in self.inhibitors.values() if i[3] == path), ('', '', 0))
            out = {'GetAppId': V('(s)', (i[0],)), 'GetReason': V('(s)', (i[1],)),
                   'GetFlags': V('(u)', (i[2],))}[method]
        inv.return_value(out)

    def set(self, conn, path, iface, name, value):
        self.props[iface][name] = value
        conn.emit_signal(None, path, 'org.freedesktop.DBus.Properties', 'PropertiesChanged',
                         V('(sa{sv}as)', (iface, {name: value}, [])))

    def _inhibited(self, sig, opath):
        actions = 0
        for i in self.inhibitors.values():
            actions |= i[2]
        if actions != self.props['org.gnome.SessionManager']['InhibitedActions'].unpack():
            self.set(self.ses, '/org/gnome/SessionManager', 'org.gnome.SessionManager', 'InhibitedActions',
                     V('u', actions))
        self.ses.emit_signal(None, '/org/gnome/SessionManager', 'org.gnome.SessionManager', sig,
                             V('(o)', (opath,)))

    def app_inhibits(self, on=True):
        """An app (a player, a browser) that keeps the session from idling."""
        if on:
            self.cookie += 1
            opath = f'/org/gnome/SessionManager/Inhibitor{self.cookie}'
            self.app = self.cookie
            self.inhibitors[self.cookie] = ('org.app', 'playing', 8, opath, self.export(self.ses, opath, INHIBITOR))
            self.note(f'inhibit {self.cookie}: an app')
            self._inhibited('InhibitorAdded', opath)
        else:
            i = self.inhibitors.pop(self.app)
            self.ses.unregister_object(i[4])
            self._inhibited('InhibitorRemoved', i[3])

    # gnome-session's presence: idle after idle-delay, available on activity
    def _presence(self, delay):
        path = '/org/gnome/Mutter/IdleMonitor/Core'
        iface = 'org.gnome.Mutter.IdleMonitor'

        def call(method, sig=None, *args):
            return self.ses.call_sync('org.gnome.Mutter.IdleMonitor', path, iface, method,
                                      V(sig, args) if sig else None, None, 0, 3000, None)

        idle = call('AddIdleWatch', '(t)', delay * 1000).unpack()[0]
        active = [0]

        def status(n):
            self.note(f'presence {n}')
            self.set(self.ses, '/org/gnome/SessionManager/Presence', 'org.gnome.SessionManager.Presence',
                     'status', V('u', n))
            self.ses.emit_signal(None, '/org/gnome/SessionManager/Presence',
                                 'org.gnome.SessionManager.Presence', 'StatusChanged', V('(u)', (n,)))

        def fired(_c, _s, _p, _i, _n, args):
            w = args.unpack()[0]
            if w == idle:
                active[0] = call('AddUserActiveWatch').unpack()[0]
                status(3)
            elif w == active[0]:
                active[0] = 0
                status(0)
        self.ses.signal_subscribe('org.gnome.Mutter.IdleMonitor', iface, 'WatchFired', path, None, 0, fired)

    # ---- the Shell -----------------------------------------------------------

    def owned(self, name):
        return self.ses.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                                  'NameHasOwner', V('(s)', (name,)), None, 0, 3000, None).unpack()[0]

    def _display(self, _c, _s, _p, _i, _n, args):
        changed = args.unpack()[1]
        if 'PowerSaveMode' in changed and changed['PowerSaveMode'] != self.mode:
            self.mode = changed['PowerSaveMode']
            self.changes.append((time.monotonic(), self.mode))
            self.note(f'SCREEN {"on" if self.mode == 0 else "off"}')

    def get_mode(self):
        return self.ses.call_sync(
            'org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig', 'org.freedesktop.DBus.Properties',
            'Get', V('(ss)', ('org.gnome.Mutter.DisplayConfig', 'PowerSaveMode')), None, 0, 3000, None).unpack()[0]

    def js(self, code):
        box = []
        self.ses.call('org.a13.RelockTest', '/org/a13/RelockTest', 'org.a13.RelockTest', 'Eval',
                      V('(s)', (code,)), None, 0, 30000, None,
                      lambda c, r: box.append(c.call_finish(r).unpack()[0]))
        self.until(lambda: box, 30, f'js: {code}')
        out = json.loads(box[0])
        if isinstance(out, dict) and 'error' in out:
            raise Fail(f'js: {code}: {out["error"]}')
        return out

    @property
    def lit(self):
        return self.mode == 0

    def power(self):
        self.note('the power key')
        self.js('await key(Clutter.KEY_PowerOff)')

    def unlock(self):
        self.js('if (Main.sessionMode.isLocked) Main.screenShield.deactivate(false); await wait(1200)')

    def lock(self, settle=35):
        """Locked by the power key, dark, and left alone past gsd-power's 30 s."""
        self.power()
        self.until(lambda: not self.lit, 3, 'dark after the power key')
        self.run_for(1)
        if not self.js('return Main.sessionMode.isLocked'):
            raise Fail('not locked')
        self.run_for(settle)
        if self.lit:
            raise Fail('lit again by itself after the lock')

    def cable(self, on):
        self.note(f'cable {"in" if on else "out"}')
        self.set(self.sys, '/org/freedesktop/UPower/devices/DisplayDevice', 'org.freedesktop.UPower.Device',
                 'State', V('u', 1 if on else 2))
        self.set(self.sys, '/org/freedesktop/UPower', 'org.freedesktop.UPower', 'OnBattery', V('b', not on))

    def dark_in(self, low, high, what):
        """The screen, lit now, goes dark low..high s from now, and stays so."""
        t = time.monotonic()
        if not self.lit:
            raise Fail(f'{what}: not lit')
        if not self.until(lambda: not self.lit, high, None):
            raise Fail(f'{what}: still lit after {high} s')
        took = time.monotonic() - t
        if took < low:
            raise Fail(f'{what}: dark after {took:.1f} s already')
        self.run_for(4)
        if self.lit:
            raise Fail(f'{what}: lit again')
        return f'{what}: dark after {took:.1f} s'

    def stays_lit(self, s, what):
        if not self.lit:
            raise Fail(f'{what}: not lit')
        if self.until(lambda: not self.lit, s, None):
            raise Fail(f'{what}: went dark')
        return f'{what}: lit for {s} s'


SCENARIOS = {}
START_IDLE = 40     # idle-delay of the start scenarios (gsd-power dims at half of it)


def scenario(f):
    SCENARIOS[f.__name__] = f
    return f


def start_scenario(f):
    """a scenario that begins in a session locked at its start and never unlocked"""
    f.locked = True
    return scenario(f)


@scenario
def unplug(b):
    """locked by the power key, the cable pulled"""
    b.lock()
    b.cable(False)
    b.until(lambda: b.lit, 3, 'lit by the cable')
    return b.dark_in(5, 60, 'cable out')


@scenario
def app(b):
    """the same while an app holds an idle inhibitor (mutter's idle watches stand still)"""
    b.app_inhibits()
    b.lock(5)
    b.cable(False)
    b.until(lambda: b.lit, 3, 'lit by the cable')
    return b.dark_in(5, 60, 'cable out, an app inhibits')


@scenario
def slow(b):
    """the same with gnome-session answering our inhibitor after 4 s (just after a resume)"""
    b.lock(5)
    b.slow = 4
    b.cable(False)
    b.until(lambda: b.lit, 3, 'lit by the cable')
    out = b.dark_in(5, 60, 'cable out, a slow gnome-session')
    if b.inhibitors:
        raise Fail(f'inhibitors left: {[i[1] for i in b.inhibitors.values()]}')
    return out


@scenario
def freeze(b):
    """the cable pulled, Shell and gsd-power stopped 10 s with the news waiting (a sleep)"""
    b.lock(5)
    for p in (b.gsd, b.shell):
        os.killpg(p.pid, signal.SIGSTOP)
    b.cable(False)
    b.run_for(10)
    for p in (b.gsd, b.shell):
        os.killpg(p.pid, signal.SIGCONT)
    b.until(lambda: b.lit, 5, 'lit by the cable')
    return b.dark_in(5, 60, 'cable out over a sleep')


def lit_by_cable(b):
    """Locked, dark, an app inhibits (GNOME alone would never go dark), lit by the cable."""
    b.app_inhibits()
    b.lock(3)
    b.cable(False)
    b.until(lambda: b.lit, 3, 'lit by the cable')


@scenario
def plug(b):
    """the cable plugged in while locked"""
    b.cable(False)
    b.run_for(1)
    b.lock(5)
    b.cable(True)
    b.until(lambda: b.lit, 3, 'lit by the cable')
    return b.dark_in(9, 20, 'cable in')


@scenario
def resume(b):
    """a resume that logind tells of"""
    b.app_inhibits()
    b.lock(3)
    for asleep in (True, False):
        b.sys.emit_signal(None, '/org/freedesktop/login1', 'org.freedesktop.login1.Manager', 'PrepareForSleep',
                          V('(b)', (asleep,)))
        b.run_for(0.5)
    b.until(lambda: b.lit, 3, 'lit by the resume')
    return b.dark_in(9, 20, 'resume')


@scenario
def notification(b):
    """a notification's own wake: lit for its time, then dark"""
    b.app_inhibits()
    b.lock(3)
    b.js("""const s = new MessageTray.Source({title: 'T', iconName: 'mail-unread-symbolic'});
        Main.messageTray.add(s);
        s.addNotification(new MessageTray.Notification({source: s, title: 'N', body: 'B',
            urgency: MessageTray.Urgency.HIGH}))""")
    b.until(lambda: b.lit, 3, 'lit by the notification')
    return b.dark_in(12, 20, 'notification')


@scenario
def touch(b):
    """a touch on the lit lock screen: a person's time counts from it"""
    lit_by_cable(b)
    b.run_for(4)
    b.js('await tap(300, 300)')
    out = b.stays_lit(35, 'after a touch')
    return f"{out}; {b.dark_in(0, 20, 'left alone')}"


@scenario
def early_touch(b):
    """a touch within the first second counts too"""
    lit_by_cable(b)
    b.run_for(0.5)
    b.js('await tap(300, 300)')
    return b.stays_lit(35, 'after a touch')


@scenario
def typing(b):
    """taps every 8 s, as on the PIN pad"""
    lit_by_cable(b)
    for _ in range(6):
        b.js('await tap(300, 1500)')
        b.stays_lit(8, 'typing')
    return b.stays_lit(20, 'after 48 s of taps')


@scenario
def volume(b):
    """a hardware key (volume) on the lit lock screen"""
    lit_by_cable(b)
    b.run_for(5)
    b.js('await key(Clutter.KEY_AudioRaiseVolume)')
    return b.stays_lit(35, 'after a volume key')


@scenario
def power_key(b):
    """lit by the power key: a person's time, then dark; never GNOME's job left undone"""
    b.app_inhibits()
    b.lock(3)
    b.power()
    b.until(lambda: b.lit, 3, 'lit by the key')
    out = b.stays_lit(35, 'the power key')
    return f"{out}; {b.dark_in(0, 20, 'left alone')}"


@scenario
def lift(b):
    """lit by a lift (powerKey.js wake('lift')), not touched: GNOME's own 15 s, not cut short"""
    b.app_inhibits()
    b.lock(3)
    b.js("a13._powerKey.wake('lift')")
    b.until(lambda: b.lit, 3, 'lit by the lift')
    return b.dark_in(14, 20, 'a lift')


@scenario
def alarm(b):
    """an alarm rings: lit until it is over, then dark"""
    lit_by_cable(b)
    b.js("""const w = a13._relock._calls; globalThis._al = {actions: [], title: ''};
        w._alarms.add(globalThis._al); w._changed()""")
    out = b.stays_lit(30, 'an alarm')
    b.js('const w = a13._relock._calls; w._alarms.delete(globalThis._al); w._changed()')
    return f"{out}; {b.dark_in(9, 20, 'over')}"


@scenario
def call(b):
    """a call is on: lit until it ends, then dark"""
    lit_by_cable(b)
    b.js("Object.defineProperty(a13._relock._calls, 'inCall', {get: () => true, configurable: true})")
    out = b.stays_lit(30, 'a call')
    b.js("const w = a13._relock._calls; delete w.inCall; w._changed()")
    return f"{out}; {b.dark_in(9, 20, 'over')}"


@scenario
def face(b):
    """a face is being looked for"""
    lit_by_cable(b)
    b.js('a13._faceUnlock._running = true')
    out = b.stays_lit(25, 'face unlock')
    b.js('a13._faceUnlock._running = false')
    return f"{out}; {b.dark_in(0, 20, 'over')}"


@scenario
def unlocked(b):
    """unlocked during the lit time, and the cable while unlocked: left alone"""
    lit_by_cable(b)
    b.run_for(4)
    b.unlock()
    b.cable(True)
    return b.stays_lit(50, 'unlocked')


# ---- the power key with a finger on the glass

QS = 'Main.panel.statusArea.quickSettings.menu'
DOWN = 'touch.notify_touch_down(us(), 0, 400, 900); await wait(100);'
UP = 'touch.notify_touch_up(us(), 0);'
# the pull-down of the quick settings, the finger still on its way
PULL = """touch.notify_touch_down(us(), 0, 900, 4);
    for (let y = 4; y < 500; y += 25) { await wait(8); touch.notify_touch_motion(us(), 0, 900, y); }"""


def dark_after_key(b, before, after, what, s=5):
    """The power key between two pieces of touch: off once, and it stays off."""
    b.changes.clear()
    b.note(f'the power key, {what}')
    b.js(f'{before} await key(Clutter.KEY_PowerOff); {after}')
    b.run_for(s)
    modes = [m for _t, m in b.changes]
    if modes != [3]:
        raise Fail(f'{what}: power-save modes {modes}, not [3]')
    if not b.js('return Main.sessionMode.isLocked && Main.screenShield.active'):
        raise Fail(f'{what}: GNOME was not told of the lock')
    return f'{what}: dark'


@scenario
def key_menu(b):
    """the power key with the quick settings opening, open, closing, over the overview; no finger"""
    out = []
    for what, before in (('opening', f'{QS}.open(true); await wait(80);'),
                         ('open', f'{QS}.open(true); await wait(900);'),
                         ('closing', f'{QS}.open(false); await wait(600); {QS}.close(true); await wait(40);')):
        b.js('Main.overview.show(); await wait(900)')
        out.append(dark_after_key(b, before, '', what))
        b.power()
        b.unlock()
    return '; '.join(out)


@scenario
def key_pull(b):
    """the power key while a finger pulls the quick settings down over the overview"""
    b.js('Main.overview.show(); await wait(900)')
    return dark_after_key(b, PULL, """for (let y = 500; y < 700; y += 25) {
        await wait(16); touch.notify_touch_motion(us(), 0, 900, y); }""" + UP, 'a pull')


@scenario
def key_finger(b):
    """the power key with a resting finger, lifted 0, 50 and 2000 ms after it"""
    out = []
    for ms in (0, 50, 2000):
        out.append(dark_after_key(b, DOWN, f'await wait({ms}); {UP}', f'a finger up {ms} ms later'))
        b.power()
        b.unlock()
    return '; '.join(out)


@scenario
def key_finger_wake(b):
    """lit again with the finger still down: by the key, by a notification's wake; then the finger up"""
    for what, wake in (('the key', 'await key(Clutter.KEY_PowerOff)'),
                       ('a notification', "Main.screenShield._dialog.emit('wake-up-screen')")):
        b.js(f'{DOWN} await key(Clutter.KEY_PowerOff)')
        b.run_for(1)
        if b.lit:
            raise Fail(f'{what}: not dark before')
        b.js(wake)
        b.run_for(1)
        if not b.js('return Main.screenShield.active && !Main.screenShield._shortLightbox.active'):
            raise Fail(f'{what}: black, or GNOME not told')
        b.stays_lit(1, what)
        b.js(UP)
        b.stays_lit(3, f'{what}, the finger up')
        b.unlock()
    return 'lit by the key and by a notification'


@scenario
def key_finger_sleep(b):
    """a suspend with the finger still down: GNOME is told before it"""
    b.js(f'{DOWN} await key(Clutter.KEY_PowerOff)')
    b.run_for(1)
    b.sys.emit_signal(None, '/org/freedesktop/login1', 'org.freedesktop.login1.Manager', 'PrepareForSleep',
                      V('(b)', (True,)))
    b.run_for(0.5)
    if b.lit or not b.js('return Main.screenShield.active'):
        raise Fail('lit, or GNOME not told')
    b.js(UP)
    return 'told'


@start_scenario
def start_finger(b):
    """the power key with a finger on the glass in a session locked at its start"""
    return dark_after_key(b, DOWN, f'await wait(300); {UP}', 'locked at the start')


@start_scenario
def start(b):
    """locked at the start, nobody comes: lit for the idle time, GNOME's dim, then off"""
    return b.dark_in(START_IDLE - 8, START_IDLE + 13, 'since the start')


@start_scenario
def start_app(b):
    """the same while an app inhibits: GNOME does nothing, relock.js does"""
    b.app_inhibits()
    return b.dark_in(START_IDLE - 8, START_IDLE + 30, 'since the start, an app inhibits')


@start_scenario
def start_cable(b):
    """the cable pulled while still lit from the start: the idle time anew, then off"""
    b.run_for(5)
    b.cable(False)
    return b.dark_in(START_IDLE - 8, START_IDLE + 13, 'since the cable')


@start_scenario
def start_key(b):
    """off and on by the power key, never unlocked"""
    b.power()
    b.until(lambda: not b.lit, 3, 'dark by the key')
    b.run_for(3)
    b.power()
    b.until(lambda: b.lit, 3, 'lit by the key')
    if not b.js('return Main.screenShield.active'):
        raise Fail('GNOME was not told that the lock screen is on')
    return b.dark_in(25, 50, 'the power key')


@start_scenario
def start_night(b):
    """the tablet's night: off by the power key, never unlocked, the cable pulled past gsd's dim"""
    b.power()
    b.until(lambda: not b.lit, 3, 'dark by the key')
    b.run_for(START_IDLE / 2 + 4)
    if b.lit:
        raise Fail('lit by itself')
    b.cable(False)
    b.until(lambda: b.lit, 3, 'lit by the cable')
    return b.dark_in(9, 20, 'cable out')


@scenario
def black(b):
    """the net: a black locked picture with the panel lit is off in 2 s, but not in a call"""
    lit_by_cable(b)
    b.js("""Object.defineProperty(a13._relock._calls, 'inCall', {get: () => true, configurable: true});
        Main.screenShield._longLightbox.lightOn(0)""")
    out = b.stays_lit(6, 'black in a call')
    b.js("const w = a13._relock._calls; delete w.inCall; w._changed()")
    return f"{out}; {b.dark_in(0, 3.5, 'black')}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--ext', default=next((e for e in EXTS if os.path.isdir(e)), None))
    ap.add_argument('--schemas', default=next((e for e in SCHEMAS if os.path.isdir(e)), None))
    ap.add_argument('--device', default='tablet' if os.path.isdir(EXTS[1]) else 'phone')
    ap.add_argument('--log', default=None, help='keep the logs in this folder')
    ap.add_argument('-j', type=int, default=4)
    ap.add_argument('--list', action='store_true')
    ap.add_argument('--one', action='store_true', help=argparse.SUPPRESS)
    ap.add_argument('names', nargs='*')
    a = ap.parse_args()
    if a.list:
        for n, f in SCENARIOS.items():
            print(f'{n:14} {f.__doc__}')
        return 0
    names = a.names or list(SCENARIOS)
    logs = a.log or tempfile.mkdtemp(prefix='relock-log.')
    os.makedirs(logs, exist_ok=True)
    if a.one:
        name = names[0]
        bed = None
        try:
            locked = getattr(SCENARIOS[name], 'locked', False)
            bed = Bed(a.ext, a.schemas, a.device, os.path.join(logs, f'{name}.log'),
                      START_IDLE if locked else 60, locked)
            print(f'PASS {name}: {SCENARIOS[name](bed)}')
            return 0
        except Fail as e:
            print(f'FAIL {name}: {e}')
            return 1
        finally:
            if bed:
                bed.close()
    left, running, fails = list(names), [], 0
    while left or running:
        while left and len(running) < a.j:
            running.append(subprocess.Popen(
                [sys.executable, os.path.abspath(__file__), '--one', '--ext', a.ext, '--schemas', a.schemas,
                 '--device', a.device, '--log', logs, left.pop(0)]))
        time.sleep(0.2)
        for p in [p for p in running if p.poll() is not None]:
            running.remove(p)
            fails += p.returncode != 0
    print(f'{len(names) - fails} of {len(names)} passed; logs in {logs}')
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
