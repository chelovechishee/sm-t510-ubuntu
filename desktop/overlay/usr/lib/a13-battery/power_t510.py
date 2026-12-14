# SPDX-License-Identifier: GPL-2.0-or-later
# The SM-T510's power figures for «Батарея» (batterylib.py, the phone
# port's battery use by app, copied for the tablet): what batterylib
# splits the measured charge with. Each figure is a battery current in mA
# at the cell (about 3.85 V). The phone's own file is power_a13.py; this is
# the tablet's, with the same names.
#
# How the figures are used: the energy of a stretch of time is modelled
# from what the tablet did (asleep, awake with the screen off, the screen
# on at a brightness, CPU seconds at the clusters' frequencies); the gauge's
# measured charge is the total, and the model only splits it. A model sum
# above the measured charge is scaled down to it; a sum below it leaves the
# rest to «Система». `a13-battery-report --fit` fits the first four figures
# to the tablet's own recorded windows (least squares, pulled towards these
# values): its numbers are the way to refine the estimates below.
#
# None of the first four is measured on the tablet yet (2026-12-14): they
# are estimates, said so, from the parts and from the phone's figures.

# Asleep: s2idle only (no SoC or cluster power-down on mainline, the
# hardware audit 12-14), Wi-Fi in power save. 45 mA: an estimate (the
# phone's s2idle is 17 mA with a smaller SoC and its modem; the tablet's
# CPUs only reach per-core C2 idle).
ASLEEP_MA = 45.0

# Awake with the screen off and nothing to do: 140 mA, an estimate (the
# phone measured 112 mA; the Exynos 7904 has the same 6+2 cores and no
# deeper idle state either).
AWAKE_DARK_MA = 140.0

# The screen on, over the awake floor, at the lowest backlight: the
# 10.1" panel (HX8279D, 1200x1920 over DSI), DECON and GNOME Shell's
# composition on the Mali-G71. 110 mA: an estimate.
SCREEN_BASE_MA = 110.0

# The backlight at full brightness (sysfs 255 = panel code 156, the most
# the stock kernel set outside its outdoor mode) over the screen's base:
# 420 mA, an estimate (a 10" edge-lit panel takes about 1.5 W of LED power
# at full brightness, the boost converter about 85 % efficient,
# 1.5 W / 0.85 / 3.85 V = 460 mA, less a little for the panel code's
# limit). The LED current follows the brightness linearly.
BACKLIGHT_FULL_MA = 420.0

# The CPU: the kernel's energy model from the tablet's device tree (the
# tablet kernel's energy model patch): a busy core takes C * f * V^2 (C the
# dynamic-power-coefficient in uW per MHz per V^2, f in MHz, V in volts),
# read from the live device tree. The figures here are the same values
# (read on the tablet 12-14, kernel #100), for a device tree without them.
CPU_CLUSTERS = {
    # cpus, C, (MHz, mV) operating points
    'little': ((0, 1, 2, 3, 4, 5), 110,
               ((449, 650), (546, 681), (676, 725), (757, 750), (839, 775), (902, 793),
                (1014, 831), (1144, 875), (1248, 906), (1352, 943), (1482, 981),
                (1586, 1018), (1690, 1050))),
    'big': ((6, 7), 550,
            ((936, 700), (1144, 768), (1352, 831), (1560, 900), (1664, 931), (1768, 968))),
}
# The CPU supplies (S2MPU08 bucks): about 85 % efficient (an estimate).
BUCK_EFFICIENCY = 0.85

# The cell's nominal voltage, when the gauge gives none.
NOMINAL_V = 3.85

# The battery's capacity when the gauge gives none: the tablet's gauge
# reports charge_full_design 6000 mAh and no charge_full or charge_now, so
# the used charge comes from its percentage (1 % = 60 mAh).
DESIGN_MAH = 6000.0

# The device's word in the page's sentences («Планшет спал 80 % времени»)
DEVICE_WORD = 'Планшет'
