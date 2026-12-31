#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-2.0-or-later
"""PC test of t510-sleepd (overlay/usr/sbin/t510-sleepd): its loop with a
fake sysfs, logind, session and clock, and its parsers. The tablet's copy
of the phone port's test-a13-sleepd.py. Before the loop's long run, the way
into the sleep against a kernel that counts wake events (class Kernel).

    python3 -IB tools/test-t510-sleepd.py [--src DAEMON] [--race [CASE ...]]

--src: another t510-sleepd than the overlay's, e.g. an older one from git;
--race: only the cases of the way into the sleep, all or those named, each
reported (an older daemon fails some of them).
"""
import errno
import argparse
import importlib.machinery
import importlib.util
import json
import os
import sys
import tempfile
import threading
import time
import types

HERE = os.path.dirname(os.path.abspath(__file__))
args = argparse.ArgumentParser()
args.add_argument('--src', default=os.path.join(HERE, '../overlay/usr/sbin/t510-sleepd'))
args.add_argument('--race', nargs='*')
args = args.parse_args()
SRC = args.src
os.environ.update(T510_SLEEP_OFF_DELAY='0.3', T510_SLEEP_RESUME_GRACE='0.3',
                  T510_SLEEP_WIFI_GRACE='0.3', T510_SLEEP_WIFI_MC_GRACE='0',
                  T510_SLEEP_SYNC_MIN='0', T510_SLEEP_SHORT_GRACE='0.6',
                  T510_SLEEP_WIFI_SETTLE='0.1',
                  T510_SLEEP_WIFI_BUSY='0.5', T510_SLEEP_WIFI_MAX='2.5',
                  T510_SLEEP_WIFI_RECONNECT='1.5', T510_SLEEP_SSH_IDLE='60')
os.environ.pop('T510_SLEEP_MODE', None)
loader = importlib.machinery.SourceFileLoader('sleepd', SRC)
spec = importlib.util.spec_from_loader('sleepd', loader)
m = importlib.util.module_from_spec(spec)
loader.exec_module(m)
assert m.MODE == 's2idle'

# ---- a13-alarm-wake's plan ----
pd = tempfile.mkdtemp()
m.ALARM_PLAN = pd + '/{uid}.json'
said = []
m.say = said.append
assert m.clocks_alarms([(1000, 'u')]) == []              # no plan: nothing
assert said and 'Clocks alarms do not wake the tablet' in said[-1], said
open(pd + '/1000.json', 'w').write(
    '{"lead": 45, "written": 1, "alarms": [{"at": 1000.0, "until": 1300.0, "name": "A"}]}')
got = m.clocks_alarms([(1000, 'u')])
assert got == [(1000.0, 300.0, 'alarm', 60.0)], got     # max(ALARM_EARLY 60, 45 + 15)
open(pd + '/1000.json', 'w').write('{"lead": 90, "alarms": [{"at": 1000, "until": 1300}]}')
assert m.clocks_alarms([(1000, 'u')])[0][3] == 105.0
open(pd + '/1000.json', 'w').write('{"lead": ')            # half written: skipped
assert m.clocks_alarms([(1000, 'u')]) == []
assert m.plan_stamp([(1000, 'u')]) > 0 and m.plan_stamp([(1001, 'v')]) == 0
assert m.wake_targets([(1001, 'v')]) == []

# ---- the wake interrupt: the tablet's names (kernel 7.3, the T510's DT:
# gpio-keys' labels, the PMIC's and charger's regmap-irq chips, the S2MM005
# by its I2C name, the WLBT's MBOX and WDOG lines) ----
d = tempfile.mkdtemp()
m.WAKEUP_IRQ = d + '/irq'
open(d + '/interrupts', 'w').write(
    '           CPU0       CPU1\n'
    ' 14:       1234          0     GICv3  89 Level     scsc_wlbt\n'
    ' 15:          0          0     GICv3 318 Level     scsc_wlbt\n'
    ' 90:          3          0      gpa1   7 Edge      Power\n'
    ' 91:          7          0      gpa1   5 Edge      Volume Up\n'
    ' 93:         12          0      gpa2   0 Level     s2mpu08\n'
    ' 94:          5          0      gpa2   2 Level     s2mu005\n'
    ' 95:          1          0      gpa0   2 Edge      6-0033\n'
    '120:         12          0   s2mpu08   0 Edge      s2mpu08-pmic\n'
    '130:          2          0 s2mpu08-pmic  10 Edge      rtc-alarm0\n'
    '140:          1          0   s2mu005   3 Edge      vbus\n'
    '150:          0          0      gpa2   4 Edge      s2mu005-fuel-gauge\n'
    'IPI0:       100        100       Rescheduling interrupts\n')
_open = open


def fake_open(p, *a, **k):
    return _open(d + '/interrupts' if p == '/proc/interrupts' else p, *a, **k)


m.open = fake_open
assert m.irq_name('91') == 'Volume Up', m.irq_name('91')
assert m.irq_name('95') == '6-0033'
assert m.irq_name('130') == 'rtc-alarm0'
assert m.irq_name('999') == ''
assert m.irq_counts() == {'rtc': 2, 'key': 3}, m.irq_counts()      # Volume Up: no key
WR = m.wake_reason
assert WR({}, {}, False, None, irq='90') == ('key', 'the power key')
assert WR({}, {}, False, None, irq='91')[0] == 'irq'                # (not a wake source)
assert WR({}, {}, False, None, irq='14')[0] == 'wifi'
assert WR({}, {}, False, None, irq='15')[0] == 'wifi'
assert WR({}, {}, False, None, irq='94')[0] == 'cable'
assert WR({}, {}, False, None, irq='95')[0] == 'cable'
assert WR({}, {}, False, None, irq='140')[0] == 'cable'
assert WR({}, {}, False, None, irq='150')[0] == 'irq'               # the fuel gauge: not the cable
assert WR({}, {}, False, None, irq='130')[0] == 'rtc'
assert WR({}, {}, True, 'alarm', irq='130')[0] == 'alarm'
# the PMIC's line: the RTC behind it when its count grew
R0, R1 = {'irqs': {'rtc': 2, 'key': 3}}, {'irqs': {'rtc': 3, 'key': 3}}
assert WR(R0, R1, True, 'sync', irq='93') == ('sync', 'the sync timer')
assert WR(R0, R1, False, 'sync', irq='93')[0] == 'rtc'
assert WR(R0, R0, False, None, irq='93')[0] == 'pmic'
assert WR({}, {}, False, None, irq='0') == ('other', 'nothing recorded')
assert WR({}, {}, False, None, irq='')[0] == 'other'
assert WR({}, {}, True, 'alarm', irq='0')[0] == 'alarm'             # the timer ran out
assert m.irq_is('s2mpu08-pmic', m.PMIC_IRQ) is False
assert m.irq_is('s2mpu08', m.PMIC_IRQ) and m.irq_is('6-0033', m.CABLE_IRQ)
assert not m.irq_is('power-key', m.KEY_IRQ) and m.irq_is('gpio_keys', m.KEY_IRQ)
open(m.WAKEUP_IRQ, 'w').write('90\n')
assert WR({}, {}, False, None)[0] == 'key'                          # read from the file

# ---- the grace per kind ----
assert m.grace_for('wifi') == 0.3 and m.grace_for('wifi-mc') == 0
assert m.grace_for('cable') == 0.6 and m.grace_for('key') == 0.3 and m.grace_for(None) == 0.3
assert m.grace_for('sync') == 15

# ---- the drivers' lines at the resume (scsc: kernels #107 and #111;
# exynos7885-sleep: #110) ----
MLME = 'scsc_wlbt 120c0000.wlbt: I WIFI wakeup by MLME frame 0x230d'
DATA = 'scsc_wlbt 120c0000.wlbt: I WIFI wakeup by DATA frame:'
MC = ('scsc_wlbt 120c0000.wlbt: I Received IPv4 multicast to 239.255.255.250: protocol 17,'
      ' ports 50123 > 1900, 167 bytes')
UC = 'scsc_wlbt 120c0000.wlbt: I Received IPv4 unicast: protocol 6, ports 443 > 51234, 60 bytes'
BC = 'scsc_wlbt 120c0000.wlbt: I Received IPv6 multicast to ff02::fb: next header 17 (ICMPv6 type 0), 120 bytes'
SICD = ('exynos7885-sleep: #3 resumed (0, monitor 0) after 119700123 us: wakeup stat 00000000'
        ' 00080000 00000000 00000000 eint pend 00 00 00')
assert m.wake_detail([MLME]) == {'wlbt': 'MLME frame 0x230d'}, m.wake_detail([MLME])
assert m.wake_detail([DATA]) == {'wlbt': 'DATA frame'}
assert m.wake_detail(['PM: suspend exit', MLME, MC]) == {
    'wlbt': 'MLME frame 0x230d', 'rx': 'IPv4 multicast to 239.255.255.250: protocol 17,'
    ' ports 50123 > 1900, 167 bytes', 'to': 'multicast'}, m.wake_detail([MLME, MC])
assert m.wake_detail([UC, MC])['to'] == 'unicast'                  # the first one
assert m.wake_detail([SICD]) == {'sicd': 'resumed, wakeup stat 00000000 00080000 00000000 00000000'}, \
    m.wake_detail([SICD])
assert m.wake_detail([]) == {}
W = ('wifi', 'Wi-Fi (the WLBT interrupt)')
assert m.refine(*W, {}) == W
assert m.refine(*W, m.wake_detail([MLME, MC])) == (
    'wifi-mc', 'Wi-Fi (MLME frame 0x230d; IPv4 multicast to 239.255.255.250: protocol 17,'
    ' ports 50123 > 1900, 167 bytes)'), m.refine(*W, m.wake_detail([MLME, MC]))
assert m.refine(*W, m.wake_detail([BC]))[0] == 'wifi-mc'
assert m.refine(*W, m.wake_detail([MLME, UC]))[0] == 'wifi'
assert m.refine('other', 'nothing recorded', m.wake_detail([DATA])) == ('wifi', 'Wi-Fi (DATA frame)')
assert m.refine('key', 'the power key', m.wake_detail([MLME, MC])) == ('key', 'the power key')
assert m.refine('rtc', 'x', m.wake_detail([SICD])) == ('rtc', 'x')
# /dev/kmsg: one record per read, "prio,seq,usec,flags;text\n KEY=value..."
km = m.Kmsg(tempfile.mkdtemp() + '/none')                      # none there: nothing
assert km.fd is None and km.lines() == []
r, w = os.pipe()
os.set_blocking(r, False)
km.fd = r
os.write(w, ('6,4711,1234567,-;' + MLME + '\n SUBSYSTEM=platform\n').encode())
assert km.lines() == [MLME] and km.lines() == []

# ---- a refused write goes to the kernel once (a file object's close writes again) ----
tries, os_write = [], os.write


def refuse(fd, data):
    if data != b'mem':
        return os_write(fd, data)
    tries.append(data)
    raise OSError(errno.EBUSY, 'busy')


os.write = refuse
assert m.write(tempfile.mkdtemp() + '/state', 'mem') == 'EBUSY' and tries == [b'mem'], tries
os.write = os_write

# ---- the sleep's mode: s2idle, or deep where the kernel offers it ----
ms = tempfile.mkdtemp()
open(ms + '/mem_sleep', 'w').write('[s2idle] deep\n')
sm = m.SleepMode('deep', ms + '/mem_sleep')
assert sm.offered() == (['s2idle', 'deep'], 's2idle')
assert sm.word() == 'deep'
assert sm.enter('deep', ms + '/state') is None
assert open(ms + '/state').read() == 'mem'
assert open(ms + '/mem_sleep').read() == 's2idle'               # put back as it was
assert sm.enter('s2idle', ms + '/state') is None and open(ms + '/state').read() == 'freeze'
open(ms + '/mem_sleep', 'w').write('[s2idle]\n')                 # kernel #104: no deep
said.clear()
assert sm.word() == 's2idle' and sm.word() == 's2idle'
assert len(said) == 1 and 'offers no deep sleep' in said[0], said
assert m.SleepMode('s2idle', ms + '/mem_sleep').word() == 's2idle'
# no deep sleep where it is wanted: 5 minutes awake before each sleep; not where
# s2idle is the person's choice, nor where the kernel has it
TIMES = ('OFF_DELAY', 'RESUME_GRACE', 'WIFI_GRACE', 'WIFI_MC_GRACE', 'SHORT_GRACE', 'SYNC_HOLD', 'WARN_AFTER')
times = [getattr(m, n) for n in TIMES]
m.sleep_seldom(m.SleepMode('s2idle', ms + '/mem_sleep'))
open(ms + '/deep', 'w').write('[s2idle] deep\n')
m.sleep_seldom(m.SleepMode('deep', ms + '/deep'))
assert [getattr(m, n) for n in TIMES] == times
said.clear()
m.sleep_seldom(m.SleepMode('deep', ms + '/mem_sleep'))
assert m.OFF_DELAY == 300 and m.WARN_AFTER == times[-1] + 300, m.OFF_DELAY
assert {m.grace_for(k) for k in ('wifi', 'wifi-mc', 'cable', 'sync', 'rtc', None)} == {300}
assert len(said) == 1 and '5 min awake' in said[0], said
for n, v in zip(TIMES, times):
    setattr(m, n, v)
assert m.SleepMode('deep', ms + '/none').word() == 's2idle'
assert sm.enter('s2idle', ms + '/nodir/state').startswith('the kernel refused: ')

# ---- GNOME's own idle suspend: said once per user ----
said.clear()
m.gnome_suspend_setting = lambda uid, u: "'suspend'" if u == 'u' else "'nothing'"
m.check_gnome_suspend([(1000, 'u'), (1001, 'v')])
m.check_gnome_suspend([(1000, 'u')])
assert len(said) == 1 and "is 'suspend' for u" in said[0], said
m.gnome_checked.clear()

# ---- traffic after a wake: the first WIFI_SETTLE s do not count, then
# WIFI_BUSY_PKTS (3) packets within a second do ----
tr = m.Traffic()
assert not tr.busy(5.0, 100)                    # never started: no
tr.start(10.0)
assert not tr.busy(10.02, 100)                  # the waking frame's answer, NTP:
assert not tr.busy(10.08, 140)                  # in the settle time, any number
assert not tr.busy(10.15, 141)                  # one packet: an ARP for another host
assert not tr.busy(10.65, 142)                  # the router's ARP and our answer
assert not tr.busy(11.30, 142)
assert tr.busy(11.80, 146)                      # an app at work
assert not tr.busy(12.10, 146)                  # nothing new since the last look
assert not tr.busy(13.50, 146)                  # it stopped
assert not tr.busy(14.0, None)

# ---- ssh connections in use (ss -Htni state established '( sport = :22 )') ----
SS = ('0      0         192.0.2.20:22    192.0.2.5:52475\n'
      '\t cubic wscale:9,10 rto:231 bytes_sent:1442 lastsnd:90000 lastrcv:75000 lastack:5\n'
      '0      36   [fe80::1%wlan0]:22    [fe80::2%wlan0]:40000\n'
      '\t cubic rto:201 lastsnd:1200 lastrcv:30834 lastack:117\n')
assert m.ssh_in_use(SS) == '[fe80::2%wlan0]', m.ssh_in_use(SS)
assert m.ssh_in_use(SS.split('0      36')[0]) is None             # idle 75 s
assert m.ssh_in_use('') is None
c = m.cpu_busy()
assert c is None or c > 0, c

# ---- the alarm timer: soon() breaks a sleep off on its way in, arm(0)
# ends that (an ordinary clock: the alarm one needs root) ----
m.CLOCK_REALTIME_ALARM = time.CLOCK_REALTIME
at = m.AlarmTimer()
at.arm(time.time() + 1000)
at.soon()
assert 1.0 < os.timerfd_gettime(at.fd)[0] < 2.0, os.timerfd_gettime(at.fd)
at.arm(0)
assert os.timerfd_gettime(at.fd)[0] == 0 and at.at == 0 and not at.drain()

# ---- the loop ----
m.STATE, m.WAKEUP_COUNT, m.STATS, m.WAKE_STAMP = (d + '/state', d + '/wakeup_count',
                                                  d + '/stats', d + '/wake')
m.MEM_SLEEP = d + '/mem_sleep'
open(m.MEM_SLEEP, 'w').write('[s2idle] deep\n')
m.POWER_RUN, m.POWER_LOG = d + '/power', d + '/lib/power.jsonl'
m.BATTERY = d + '/battery'
os.mkdir(m.BATTERY)
open(m.BATTERY + '/capacity', 'w').write('80\n')
open(m.BATTERY + '/current_now', 'w').write('-115000\n')
open(m.WAKEUP_COUNT, 'w').write('5')
open(m.WAKEUP_IRQ, 'w').write('0')
m.HOOK_DIRS = (d + '/hooks',)
os.mkdir(d + '/hooks')
open(d + '/hooks/h', 'w').write(f'#!/bin/sh\necho "$1 $2 $T510_SLEEPD" >> {d}/hooklog\n')
os.chmod(d + '/hooks/h', 0o755)
m.POLL = 0.05
m.POLL_FINE = 0.02
m.signal = types.SimpleNamespace(signal=lambda *a: None, SIGTERM=15, SIGINT=2, pause=lambda: None)

world = dict(screen=True, ac=False, sound=False, bt=False, block=[], targets=[], inhibited=None,
             stamp=1.0, reads=0, irq='0', kmsg=[], pk=0, up=True, down_at_wake=False, ssh=None,
             sleeps=[])
m.screen_on = lambda: world['screen']
m.on_ac = lambda: world['ac']
m.alsa_playing = lambda: world['sound']
m.bluetooth_playing = lambda users: world['bt']
m.logind_blockers = lambda: world['block']
m.session_users = lambda: [(1000, 'u')]
m.gnome_suspend_setting = lambda uid, u: "'nothing'"


def targets(users):
    world['reads'] += 1
    return world['targets']


m.wake_targets = targets
m.plan_stamp = lambda users: world['stamp']
m.gnome_inhibited = lambda users: world['inhibited']
m.AlarmTimer = lambda: types.SimpleNamespace(
    arm=lambda at: world.setdefault('armed', []).append(at), drain=lambda: False,
    soon=lambda: world.update(soon=time.monotonic()))
m.wifi_packets = lambda: world['pk']
m.wifi_connected = lambda: world['up']
m.ssh_in_use = lambda: world['ssh']
m.irq_counts = lambda: {}


class FakeKmsg:
    def __init__(self):
        self.new = []

    def skip(self):
        self.new = []

    def lines(self):
        out, self.new = self.new, []
        return out


fake_kmsg = FakeKmsg()
m.Kmsg = lambda: fake_kmsg
_enter = m.SleepMode.enter


def enter(self, mode, state=None):
    err = _enter(self, mode, state)
    if err is None:
        world['sleeps'].append(time.monotonic())
        if world['down_at_wake']:
            world['up'] = False
        open(m.WAKEUP_IRQ, 'w').write(world['irq'] + '\n')
        fake_kmsg.new = list(world['kmsg'])
    return err


m.SleepMode.enter = enter
m.TRY_WAIT, m.READ_MAX, m.WATCH_EVERY = 0.02, 0.3, 0.01
m.WAKEUP_CLASS = d + '/wakeup'
log = []
m.say = log.append


# ---- the way into the sleep, against the kernel's wake event count ----
class Kernel:
    """/sys/power/wakeup_count, /sys/power/state and /sys/class/wakeup as
    drivers/base/power/wakeup.c and kernel/power have them: an event counts
    when its source is let go; the count's read waits while one is held; a
    sleep with the count set breaks off (EBUSY) for any event."""
    WAY_IN = 0.15               # s from "mem" to the sleep; frozen after 0.1

    def __init__(self, wifi=False):
        self.lock = threading.RLock()
        self.dir = tempfile.mkdtemp()
        self.events, self.held, self.count, self.saved = {}, {}, 0, None
        self.wifi = wifi        # the driver's sleep notifier talks to the firmware
        self.on_write = self.on_enter = lambda: None
        self.asked = []         # each "mem" or "freeze": whether the count was set
        for name in ('gpio-keys', '6-0033', 's2mu005-charger', 's2mpu08-rtc', 'wlan', 'wlan_to',
                     'hip4_wake_lock', 'bt_service_wake_lock', 's2mu005-fuel-gauge', 'eventpoll'):
            os.mkdir(f'{self.dir}/{name}')
            self.events[name] = 0
            self.show(name)
            open(f'{self.dir}/{name}/name', 'w').write(name + '\n')

    def show(self, name):
        for f, v in (('event_count', self.events[name]), ('active_time_ms', int(name in self.held))):
            p = f'{self.dir}/{name}/{f}'
            open(p + '.new', 'w').write(f'{v}\n')
            os.replace(p + '.new', p)

    def event(self, name, hold=0.0):
        """a wake event; its source is held for so long"""
        with self.lock:
            self.tick()
            self.events[name] += 1
            self.held[name] = max(self.held.get(name, 0), time.monotonic() + hold)
            self.show(name)
            self.tick()

    def tick(self):
        with self.lock:
            for name in [n for n, t in self.held.items() if t <= time.monotonic()]:
                del self.held[name]
                self.count += 1
                self.show(name)

    def pending(self):
        with self.lock:
            self.tick()
            return self.saved is not None and (self.count != self.saved or bool(self.held))

    def read_count(self):
        while True:
            with self.lock:
                self.tick()
                if not self.held:
                    return str(self.count)
            time.sleep(0.005)

    def write_count(self, text):
        self.on_write()
        with self.lock:
            self.tick()
            ok = not self.held and int(text) == self.count
            self.saved = self.count if ok else None
            return None if ok else 'EINVAL'

    def sleep(self):
        self.asked.append(self.saved is not None)
        t0 = time.monotonic()
        self.on_enter()
        if self.wifi:
            self.event('wlan', 0.01)
        while time.monotonic() - t0 < self.WAY_IN:
            # an alarm due within 2 s: alarmtimer_suspend; the watch is frozen by then
            if self.pending() or t0 < world.get('soon', 0) < t0 + 0.1:
                self.saved = None
                return 'EBUSY'
            time.sleep(0.005)
        self.saved = None
        return None


kernel = None
hook_runs = []
on_hook = {}
_read, _write, _run_hooks = m.read, m.write, m.run_hooks


def race_read(path):
    return kernel.read_count() if path == m.WAKEUP_COUNT else _read(path)


def race_write(path, text):
    if path == m.WAKEUP_COUNT:
        return kernel.write_count(text)
    return kernel.sleep() if path == m.STATE else _write(path, text)


def race_hooks(phase):
    hook_runs.append(phase)
    on_hook.get(phase, lambda: None)()


def bluetooth_off():
    """as t510-bluetooth: "power off" returns, the service ends a moment later"""
    kernel.event('bt_service_wake_lock', 0.05)
    threading.Timer(0.03, kernel.event, ('bt_service_wake_lock', 0.05)).start()
    time.sleep(0.02)


def until(what, sec):
    """whether what() came true within sec s"""
    end = time.monotonic() + sec
    while time.monotonic() < end:
        if what():
            return True
        time.sleep(0.01)
    return False


def said_(text):
    return any(text in x for x in log)


def slept():
    return len(world['sleeps'])


def race_hook():
    """a hook that raises the count: it sleeps all the same, one pre and
    one post for each sleep"""
    on_hook['pre'] = bluetooth_off
    world.update(screen=False)
    assert until(lambda: slept() >= 2, 3), f'no two sleeps in 3 s, {len(hook_runs)} hook runs'
    assert hook_runs[:3] == ['pre', 'post', 'pre'], hook_runs
    assert all(kernel.asked), 'went without the count, with no need'


def race_radio():
    """a radio that keeps counting: frames all the time (wlan_to always
    held), then only the driver's own work on the way in"""
    stop = threading.Event()

    def frames():
        while not stop.wait(0.05):
            kernel.event('wlan')
            kernel.event('wlan_to', 0.2)

    kernel.wifi = True
    kernel.event('wlan_to', 0.2)
    ft = threading.Thread(target=frames, daemon=True)
    ft.start()
    world.update(screen=False)
    ok = until(lambda: slept() >= 1, 4)
    stop.set()
    ft.join()
    assert ok, 'constant frames keep it awake'
    assert kernel.asked == [False], kernel.asked        # the count never came
    assert until(lambda: said_('tries refused: wlan') and said_('without the wakeup count'), 1), log
    # a quiet network: the count is set, the notifier's request breaks the
    # sleep off, the next try goes without; the later sleeps at once
    del kernel.asked[:]
    n = slept()
    assert until(lambda: slept() >= n + 3, 4), 'the driver\'s own work keeps it awake'
    assert kernel.asked[:4] == [True, False, False, False], kernel.asked
    assert said_("for the radio's own work"), log


def race_held():
    """a source that stays held (the count's read blocks): the daemon goes
    on, says which one, warns, and sleeps once it is let go"""
    m.WARN_AFTER = 1.0
    kernel.event('eventpoll', 1e6)
    world.update(screen=False)
    assert until(lambda: said_('a wakeup source is held: eventpoll held'), 4), log
    assert hook_runs[:2] == ['pre', 'post'], hook_runs
    assert until(lambda: said_('WARNING: awake for'), 4), log
    assert not slept() and not kernel.asked, 'slept with a source held that is not the radio'
    kernel.held['eventpoll'] = 0
    assert until(slept, 4), 'no sleep after it was let go'


def race_key():
    """the power key between the hooks and the sleep: no sleep"""
    # in the hooks
    on_hook['pre'] = lambda: kernel.event('gpio-keys')
    world.update(screen=False)
    assert until(lambda: 'post' in hook_runs, 3)
    assert not slept() and not kernel.asked, 'slept over a key pressed in the hooks'
    assert until(lambda: said_('no sleep after all: the power key (gpio-keys +1)'), 1), log
    # on the way in, with the count: the kernel breaks off
    on_hook.clear()
    kernel.on_enter = lambda: threading.Timer(0.05, kernel.event, ('gpio-keys',)).start()
    assert until(lambda: kernel.asked, 3)
    time.sleep(0.25)
    assert kernel.asked == [True] and not slept(), (kernel.asked, 'slept over a key on the way in')
    # and without it, as with Wi-Fi on: the watch does
    kernel.wifi = True
    kernel.on_enter = lambda: None if kernel.saved is not None else threading.Timer(
        0.05, kernel.event, ('gpio-keys',)).start()
    assert until(lambda: False in kernel.asked, 3), kernel.asked
    time.sleep(0.25)
    assert kernel.asked[-1] is False and not slept(), 'slept over a key, without the count'
    # no key: it sleeps
    kernel.on_enter = lambda: None
    assert until(slept, 3), 'no sleep after the key'


def race_giveup():
    """another source counts at each try: it gives up after TRIES, undoes the
    hooks once, names the source, never goes without the count"""
    kernel.on_write = lambda: kernel.event('s2mu005-fuel-gauge')
    world.update(screen=False)
    assert until(lambda: hook_runs.count('post') >= 2, 4), hook_runs
    assert hook_runs[:4] == ['pre', 'post'] * 2, hook_runs
    assert not slept() and not kernel.asked, 'slept although the count was refused'
    assert until(lambda: said_('<4>no sleep (1 in a row): a wake event came in: s2mu005-fuel-gauge +1;'
                               ' 6 tries refused: s2mu005-fuel-gauge +6'), 1), log
    kernel.on_write = lambda: None
    assert until(slept, 3), 'no sleep once it was quiet'


RACES = dict(hook=race_hook, radio=race_radio, held=race_held, key=race_key, giveup=race_giveup)
m.read, m.write, m.run_hooks = race_read, race_write, race_hooks
failed = []
for name in args.race or RACES:
    kernel = Kernel()
    m.WAKEUP_CLASS = kernel.dir
    if hasattr(m, 'Attempt'):
        m.Attempt.radio_breaks = False
    m.WARN_AFTER = 180
    world.update(screen=True, sleeps=[], soon=0)
    for x in (log, hook_runs, on_hook):
        x.clear()
    m.running = True
    th = threading.Thread(target=m.main, daemon=True)
    th.start()
    time.sleep(0.1)
    try:
        RACES[name]()
        print(f'race {name}: ok')
    except AssertionError as e:
        print(f'race {name}: FAILED: {e}')
        failed.append(name)
    m.running = False
    with kernel.lock:
        kernel.held = dict.fromkeys(kernel.held, 0)
    th.join(5)
    assert not th.is_alive(), 'the daemon hangs'
if failed or args.race is not None:
    sys.exit(f'FAILED: {", ".join(failed)}' if failed else 0)
m.read, m.write, m.run_hooks = _read, _write, _run_hooks
m.WAKEUP_CLASS = d + '/wakeup'
m.Attempt.radio_breaks = False
world.update(screen=True, sleeps=[], armed=[])
log.clear()
m.running = True

th = threading.Thread(target=m.main, daemon=True)
th.start()


def step(sec, **kw):
    world.update(kw)
    time.sleep(sec)


def states():
    return open(m.STATE).read() if os.path.exists(m.STATE) else ''


step(0.5)
assert not os.path.exists(m.STATE), 'slept with the screen on'
step(0.15, screen=False)
assert not os.path.exists(m.STATE), 'slept before OFF_DELAY'
step(0.6)
assert states() == 'freeze', states()                   # s2idle by default
assert open(m.WAKEUP_COUNT).read() == '5'
assert open(m.MEM_SLEEP).read() == '[s2idle] deep\n'    # not touched for s2idle
assert any(x.startswith('sleep 1 (s2idle): ') for x in log), log
os.remove(m.STATE)
step(0.15, block=['t510-usb-disk (a USB disk)'])
step(0.6)
assert not os.path.exists(m.STATE), 'slept with a block inhibitor'
step(0.6, block=[], sound=True)
assert not os.path.exists(m.STATE), 'slept with sound'
step(0.6, sound=False, bt=True)
assert not os.path.exists(m.STATE), 'slept with Bluetooth audio'
step(0.6, bt=False, inhibited='u')
assert not os.path.exists(m.STATE), 'slept with a session inhibitor (a player)'
step(0.2, inhibited=None, ac=True)
step(0.5)
assert not os.path.exists(m.STATE), 'slept on AC'
# a Clocks alarm in 100 s, a13-alarm-wake's lead 90 (RTC 105 s before): no sleep
t = time.time()
reads = world['reads']
step(0.6, ac=False, targets=[(t + 100, 300, 'alarm', 105.0)], stamp=2.0)
assert world['reads'] > reads, 'the alarms were not read again after a plan change'
assert not os.path.exists(m.STATE), 'slept before an alarm'
# an alarm in an hour: sleep with the RTC armed its early s before it
step(0.2, screen=True, targets=[(t + 3600, 300, 'alarm', 75.0)], stamp=4.0)
step(0.8, screen=False)
assert states() == 'freeze'
assert abs(world['armed'][-1] - (t + 3600 - 75)) < 1, world['armed']
os.remove(m.STATE)


def gaps(sec, **kw):
    """the times between the sleeps within sec s"""
    world.update(kw)
    time.sleep(0.05)
    n = len(world['sleeps'])
    time.sleep(sec)
    t = world['sleeps'][n:]
    return [b - a for a, b in zip(t, t[1:])]


# a wake by the WLBT interrupt: back to sleep after WIFI_GRACE (0.3)
g = gaps(2.0, irq='14')
assert len(g) >= 3 and all(0.28 < x < 0.6 for x in g), g
assert any('woken by Wi-Fi (the WLBT interrupt); awake 0 s, Wi-Fi connected; before it awake 0.' in x
           for x in log), log[-2:]
# ... for a multicast frame (kernel #111 says so): no stay, the first look sleeps again
g = gaps(1.5, kmsg=[MLME, MC])
assert len(g) >= 4 and all(x < 0.2 for x in g), g
assert any('woken by Wi-Fi (MLME frame 0x230d; IPv4 multicast to 239.255.255.250' in x for x in log), log[-2:]
# ... for a unicast one: WIFI_GRACE as ever
g = gaps(1.5, kmsg=[MLME, UC])
assert g and all(0.28 < x < 0.6 for x in g), g
# the SICD line of a deep sleep goes into the sleep's line
g = gaps(1.0, kmsg=[SICD])
assert any('; SICD resumed, wakeup stat 00000000 00080000' in x for x in log), log[-2:]
# the cable: SHORT_GRACE (0.6)
g = gaps(2.5, irq='94', kmsg=[])
assert len(g) >= 2 and all(0.58 < x < 0.95 for x in g), g
assert any('woken by the cable' in x for x in log)
# the power key: RESUME_GRACE (0.3; the Shell lights the screen for the press,
# which then holds the tablet awake)
g = gaps(1.5, irq='90')
assert g and all(0.28 < x < 0.6 for x in g), g
assert any('woken by the power key' in x for x in log)
world.update(irq='14')
# packets going on (5 every 50 ms, 1.2 s): awake while they do, + WIFI_BUSY
stop_pk = threading.Event()


def packets():
    while not stop_pk.is_set():
        world['pk'] += 5
        time.sleep(0.05)


n = len(world['sleeps'])
pt = threading.Thread(target=packets, daemon=True)
pt.start()
time.sleep(1.2)
stop_pk.set()
pt.join()
t_end = time.monotonic()
assert len(world['sleeps']) - n <= 1, world['sleeps'][n:]
time.sleep(1.2)
after = [t for t in world['sleeps'] if t > t_end]
assert after and 0.35 < after[0] - t_end < 0.9, (after[:1], t_end)
assert any('(traffic)' in x for x in log), log[-3:]
# traffic past WIFI_MAX (2.5 s after the wake) does not hold it
n = len(world['sleeps'])
stop_pk.clear()
pt = threading.Thread(target=packets, daemon=True)
pt.start()
time.sleep(3.5)
stop_pk.set()
pt.join()
assert len(world['sleeps']) - n >= 1, 'traffic held it past WIFI_MAX'
time.sleep(0.8)
# Wi-Fi lost at a wake: awake while it connects again (up to 1.5 s), then
# WIFI_BUSY (0.5 s) for the address and the apps
n = len(world['sleeps'])
world.update(down_at_wake=True)
time.sleep(0.5)
world.update(down_at_wake=False)
time.sleep(0.6)
assert len(world['sleeps']) == n + 1, 'slept while Wi-Fi was reconnecting'
t_up = time.monotonic()
world.update(up=True)
time.sleep(0.9)
assert len(world['sleeps']) > n + 1, 'no sleep after Wi-Fi was back'
assert world['sleeps'][n + 1] - t_up > 0.4, world['sleeps'][n + 1] - t_up
assert any('awake: Wi-Fi connects again' in x for x in log)
# Wi-Fi gone for good: not held past WIFI_RECONNECT (1.5 s)
n = len(world['sleeps'])
world.update(down_at_wake=True)
time.sleep(0.3)
world.update(down_at_wake=False)
time.sleep(2.0)
assert len(world['sleeps']) > n + 1, 'held past WIFI_RECONNECT'
world.update(up=True)
time.sleep(0.5)
# an ssh connection in use: no sleep
world.update(ssh='192.0.2.5')
time.sleep(0.6)
n2 = len(world['sleeps'])
time.sleep(0.8)
assert len(world['sleeps']) == n2, 'slept with ssh in use'
assert any('an ssh connection from 192.0.2.5 in use' in x for x in log)
world.update(ssh=None)
time.sleep(0.8)
assert len(world['sleeps']) > n2
# a refused sleep (the wake count moved on: the write fails)
os.chmod(m.WAKEUP_COUNT, 0o444)
time.sleep(0.6)
os.chmod(m.WAKEUP_COUNT, 0o644)
assert os.geteuid() == 0 or any('no sleep (1 in a row): a wake event came in' in x for x in log), log[-3:]
time.sleep(0.5)
m.running = False
time.sleep(0.3)
assert log[-1] == 'stopped', log[-3:]
stats = json.load(open(m.STATS))
assert stats['wakes'].get('wifi') and stats['wakes'].get('wifi-mc') and stats['wakes'].get('cable'), stats
power = [json.loads(x) for x in open(m.POWER_LOG)]
assert power and power[0]['capacity'] == 80 and power[0]['current_now'] == -115000, power[:1]
assert {'dark', 'resume', 'light'} <= {p['ev'] for p in power}, {p['ev'] for p in power}
hooks = open(d + '/hooklog').read().split('\n')
assert hooks[0] == 'pre suspend 1' and hooks[1] == 'post suspend 1', hooks[:2]
print('\n'.join(log))
print(' | '.join(hooks[:4]))
print('PASS')
