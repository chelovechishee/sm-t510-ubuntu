#!/usr/bin/env python3
"""Measure the CPU clusters' voltage at every OPP, for the energy model.

The OPP tables in exynos7885.dtsi carry estimated opp-microvolt values
(mainline/README.md, "The configuration"); ACPM sets the real ones. This
pins each cluster to each of its frequencies in turn, keeps one core of it
busy, and reads the S2MPU08's buck that feeds it over SPEEDY (read-only):
BUCK2 = A73 (cpu6-7), BUCK3 = A53 (cpu0-5), V = 300 mV + 6.25 mV * code.
The output is the DT lines to replace the estimates with.

usage: sudo tools/cpu-volt-table.py      (takes about a minute; the
       frequency limits are put back as they were, also on Ctrl-C)
"""
import glob
import os
import sys
import time

import importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("speedy", os.path.join(HERE, "speedy-read.py"))
speedy = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(speedy)

PMIC = 0x01
# cluster: first cpu, the buck's voltage register (BnCTRL2)
CLUSTERS = {"A53 (cpu0-5)": (0, 0x19), "A73 (cpu6-7)": (6, 0x17)}


def speedy_bus():
    for d in glob.glob("/sys/bus/i2c/devices/i2c-*"):
        try:
            if "speedy" in open(d + "/name").read().lower():
                return int(d.rsplit("-", 1)[1])
        except OSError:
            pass
    sys.exit("no SPEEDY I2C adapter (i2c-exynos-speedy) found")


def read_reg(bus, reg):
    import ctypes
    import fcntl
    wbuf = (ctypes.c_uint8 * 1)(reg)
    rbuf = (ctypes.c_uint8 * 1)()
    msgs = (speedy.I2cMsg * 2)(speedy.I2cMsg(PMIC, 0, 1, wbuf),
                                speedy.I2cMsg(PMIC, speedy.I2C_M_RD, 1, rbuf))
    with open("/dev/i2c-%d" % bus, "rb+", buffering=0) as f:
        fcntl.ioctl(f, speedy.I2C_RDWR, speedy.I2cRdwr(msgs, 2))
    return rbuf[0]


def policy(cpu):
    return "/sys/devices/system/cpu/cpu%d/cpufreq" % cpu


def get(cpu, name):
    return open("%s/%s" % (policy(cpu), name)).read().split()


def put(cpu, name, value):
    with open("%s/%s" % (policy(cpu), name), "w") as f:
        f.write(str(value))


def pin(cpu, khz):
    # widen first, so that min <= max holds at every step
    put(cpu, "scaling_max_freq", get(cpu, "cpuinfo_max_freq")[0])
    put(cpu, "scaling_min_freq", khz)
    put(cpu, "scaling_max_freq", khz)


def main():
    if os.geteuid():
        sys.exit("run as root (sudo)")
    bus = speedy_bus()
    saved = {c: (get(c, "scaling_min_freq")[0], get(c, "scaling_max_freq")[0])
             for c, _ in CLUSTERS.values()}
    try:
        for name, (cpu, reg) in CLUSTERS.items():
            freqs = sorted(int(f) for f in get(cpu, "scaling_available_frequencies"))
            pid = os.fork()
            if pid == 0:  # keep one core of the cluster busy
                os.sched_setaffinity(0, {cpu})
                while True:
                    pass
            rows = []
            try:
                for khz in freqs:
                    pin(cpu, khz)
                    time.sleep(0.5)
                    cur = int(get(cpu, "scaling_cur_freq")[0])
                    codes = {read_reg(bus, reg) for _ in range(5)}
                    rows.append((khz, cur, codes))
            finally:
                os.kill(pid, 9)
                os.waitpid(pid, 0)
            print("%s, buck register 0x%02x:" % (name, reg))
            for khz, cur, codes in rows:
                uv = [300000 + 6250 * c for c in sorted(codes)]
                note = "" if cur == khz else "  (ran at %d kHz)" % cur
                note += "" if len(codes) == 1 else "  (varied: %s)" % uv
                print("\topp-%d000 { opp-microvolt = <%d>; };%s" % (khz, max(uv), note))
    finally:
        for c, (lo, hi) in saved.items():
            put(c, "scaling_max_freq", get(c, "cpuinfo_max_freq")[0])
            put(c, "scaling_min_freq", lo)
            put(c, "scaling_max_freq", hi)


if __name__ == "__main__":
    main()
