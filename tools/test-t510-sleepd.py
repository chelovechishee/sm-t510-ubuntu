#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-2.0-or-later
"""PC test of t510-sleepd (overlay/usr/sbin/t510-sleepd): its loop with a
fake sysfs, logind, session and clock, and its parsers. The tablet's copy
of the phone port's test-a13-sleepd.py.

    python3 -IB tools/test-t510-sleepd.py
"""
import importlib.machinery
import importlib.util
import json
import os
import tempfile
import threading
import time
import types

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '../overlay/usr/sbin/t510-sleepd')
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
    arm=lambda at: world.setdefault('armed', []).append(at), drain=lambda: False)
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
_suspend = m.suspend


def suspend(count, mode, sleep_mode):
    r = _suspend(count, mode, sleep_mode)
    world['sleeps'].append(time.monotonic())
    if world['down_at_wake']:
        world['up'] = False
    open(m.WAKEUP_IRQ, 'w').write(world['irq'] + '\n')
    fake_kmsg.new = list(world['kmsg'])
    return r


m.suspend = suspend
log = []
m.say = log.append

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
