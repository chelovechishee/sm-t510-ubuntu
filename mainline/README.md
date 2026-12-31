# The mainline kernel on the SM-T510: technical notes

Ubuntu 26.04 (systemd 259, cgroup v2 only) does not run on the 4.4 kernel, so a
new kernel had to come first. Samsung released nothing newer than 4.4 for the
Exynos 7904, which leaves mainline. Mainline has the Exynos 7885 (Galaxy A8
2018, `jackpotlte`), and the 7904 is the same SoC: even Samsung's kernel shares
one DT, `exynos7885.dts`, between them.

## Status

| Stage | What | Status |
|---|---|---|
| 0 | 7.3 kernel, display (simplefb), 8 cores, 2 GB, eMMC HS200, keys, ramoops | **works** |
| 1 | USB gadget (dwc3 + PHY) → RNDIS, ssh; Ubuntu boots on 7.3, Xorg on fbdev | **works** |
| 2 | STM FTS1BA90A touchscreen (own `stm-fts1ba90a` driver), charge level (S2MU005 fuel gauge) | **works** |
| 3 | SPEEDY bus (own driver), S2MPU08 PMIC: RTC, regulators; microSD slot | **works** |
| 4 | sound: ABOX (Samsung's DSP subsystem) + TFA9896 amplifiers → speakers, PipeWire | **works** |
| 5 | Wi-Fi: SCSC core + `scsc_wlan` driver (cfg80211), NetworkManager, 2.4/5 GHz | **works** |
| 6 | display through KMS (own `exynos7885-decon` driver), Mali-G71 GPU on Panfrost, X on modesetting + glamor | **works** |
| — | cpuidle: idle cores powered down (C2), tick from the MCT | **works** |
| — | S2MU005 charger: stock currents by adapter type | **works** |
| — | USB-C host/OTG: S2MM005 CC controller (own `s2mm005` driver), dwc3 role switch, OTG boost of the S2MU005 | **works** |
| — | Ubuntu 26.04.1 LTS on the 7.3 kernel | **works** |
| — | Bluetooth: SCSC BT service + own BlueZ driver (`scsc_bluez`) | **works** |
| — | COD3035 codec: built-in microphones (MIC1 + MIC2); headset jack detection and buttons since #102, untried | **works** |

The volume keys work together with the sound card (without it Xfce showed
"no sound").

For the 7885, mainline 7.3 has only the CPU, GIC, clocks (core/fsys/peri/top),
pinctrl, UART, eMMC, I2C, PMU and chipid.

## USB (stage 1)

The USB block of the 7885 is built like the Exynos 850's: the same addresses
(`0x13600000` dwc3, `0x135d0000` PHY) and the same PHY register layout. The
`phy-exynos5-usbdrd` driver got a `samsung,exynos7885-usbdrd-phy` variant (the
850 code, PHY power bit in the PMU at `0x674` instead of `0x704`, HS tuning
`HSPPARACON` from Samsung's DT). For data to flow (without this the host sees
the device but fails with `error -71`):

- `phy_type = "utmi"` — the PHY has an 8-bit UTMI+ (`GUSB2PHYCFG` as in 4.4: `0x40102400`);
- the PHY reference clock is the 50 MHz USB PLL (`assigned-clocks`): on a
  normal boot S-Boot does not start it, 4.4 does so itself (`PLL_CON0 = 0xa1900d14`).

The 4.4 registers were read with the `tools/usbregs` module; the stage 1 init
prints the same registers on screen through `devmem` when it fails.

The initramfs (`initramfs/init`) takes the RNDIS interface name from configfs
(`usb0`); Ubuntu's network for it is `50-usb.network` (systemd-networkd, DHCP
server).

A running mainline system can rewrite its kernel with `dd` to `p15`.

The kernel also has the mass storage function
(`CONFIG_USB_CONFIGFS_MASS_STORAGE`, build #95 on): `t510-usb-disk FILE`
unbinds the network gadget `g1` and binds a second one, `disk`, with a single
`mass_storage.0` LUN (removable, read-only unless `--rw`, `--cdrom` for a
CD-ROM drive) backed by an image file or a block device; `--off` puts `g1`
back. One port, one gadget: the USB network and console are away meanwhile.
The PC sees a flash drive and can boot an installer ISO from it.

## USB-C roles (S2MM005)

The port is behind the S2MM005 CC controller (`i2c_6`, `0x33`, interrupt
`gpa0-2`, falling edge). Its firmware handles the CC lines and USB PD by
itself and reports the result in a status block read over I2C with 16-bit
register addresses (2 address bytes, then the data); the vendor driver is
`drivers/ccic/s2mm005*.c` of the 4.4 kernel. Our `drivers/usb/typec/s2mm005.c`
only follows it:

- `0x20` FUNC_STATE: byte 0 the policy engine state (0 detached, 3–7 source,
  17/18/21 sink, 29 error recovery, 52/64 the two halves of a power role
  swap), bit 25 source, bit 26 DFP. Source states turn the VBUS supply on,
  sink states off; DFP makes dwc3 the host (USB role switch).
- The source's Type-C current is FUNC_STATE bits 28:27 (1 default USB,
  2 1.5 A, 3 3.0 A; also under a PD contract, whose 5 V current is not read): a power supply
  `s2mm005` (`online`, `usb_type`, `current_max`, patch 0059) that the
  charger reads by name. A C-to-C charger reports 3.0 A, the MUIC sees it
  as SDP.
- `0x10` commands: `01` clears the interrupt (after reading the status
  words at `0x30`), `0f 06` turns on the automatic low-power mode (the vendor
  kernel sends it at probe and after a controller reset, bit 31 of
  FUNC_STATE), `03 10` / `03 11` ask the partner for a power / data role
  swap (`power_role` / `data_role` in `/sys/class/typec/port0`), `aa` makes the
  next read come from the firmware header (versions: chip 02.00.00 boot 7,
  firmware 10.00.4a boot 8 on this tablet). Five dummy reads of `0x08` wake
  the controller before a command.
- A PC on a USB-A cable leaves the firmware detached (state 0): dwc3 then
  keeps its default role, the device, so the USB network needs no CC event.
  A phone on a C-to-C cable goes to a PD contract (state 21) and becomes
  the host; a data role swap made it a USB device of the tablet, a power role
  swap made the tablet its source.
- VBUS comes from the S2MU005 OTG boost: an `otg-vbus` regulator of the
  charger driver (vendor sequence: switches off, OTG mode, 1 ms
  over-current debounce, boost on, 5.1 V, 1.5 A, 1 MHz).

`/sys/kernel/debug/s2mm005/regs` dumps `0x00`–`0x7f`.

## Touchscreen

STM FTS1BA90A on `i2c_4` (`0x49`), interrupt `gpa0-0` (active low), powered by
fixed regulators on `gpg3-2` (3.3 V) and `gpg3-3` (1.8 V). Its protocol is newer
than `stmfts`', hence our own `drivers/input/touchscreen/stm-fts1ba90a.c`
(commands and event format from Samsung's driver): reset `FA 20 00 00 24 81`,
wait for READY, ID `39 36`, touch type, scan `A0 00 01` with an echo, chip
interrupts `A4 01 01`; 8-byte events (`60` — one, `61` — the rest). The chip
firmware is not touched. In system sleep (patch 0081) the controller is
powered off, as Samsung's driver does with the screen off: interrupt masked,
contacts released, both supplies off, the interrupt pin an input pulled down
(pinctrl `sleep`); resume powers it up, waits for READY (up to 300 ms) and
sets it up as at probe, once more after a power cycle if that fails. Rotation: under Xfce (to 0.15.0) `t510-rotate` matched
the touchscreen with `MatchIsTouchscreen`; GNOME's mutter maps touch to the
turned panel itself.

## Battery and clock

The S2MU005 fuel gauge (`i2c_0`, `0x3b`) runs on mainline's `s2mu005-battery`
driver: `/sys/class/power_supply/s2mu005-fuel-gauge` (charge, current,
voltage, status, `temp`, `temp_ambient`). Its alert line is `gpa2-4` (both
edges, as the vendor DT); the handler clears the alert and reports a change.
A `simple-battery` node (6000 mAh, Li-ion, 3.4 V, charged to **4.30 V**,
below the cell's 4.35 V for its life; end of charge 300 mA; charging only in
0–50 °C, reduced in 15–41 °C) is the `monitored-battery` of the gauge and the
charger.

Temperatures come from the vendor's thermistors on the general purpose ADC
(`adc@120a0000`, ADC v3 of the 7885, 12 channels, raw codes; patch 0057,
its `CMU_CORE` gate in 0056): channel 1 battery, 0 next to the SoC, 6 board; 2 is
`adc-in-bat`, 3 the headset jack, 7 its ground detection. Each is a
`generic-adc-thermal` sensor with the vendor table, in a thermal zone read
on demand (`battery-thermal`, `ap-thermal`, `board-thermal`, no trips).
Channel 4, the vendor's "PA" NTC, is not fitted on this Wi-Fi board (#101
dropped its zone, which read 5–6 °C below the others): it floats about mid
scale like the unused channel 5, noisy, and follows the previously converted
channel by ~100 codes where the fitted NTCs move by ~5. The gauge reads `temp` from the `battery-thermal` zone by name
(`samsung,battery-thermal-zone`), at each read, so it never waits for the
ADC. An open thermistor reads −20 °C, a shorted one 90 °C: both stop
charging. Without the zone the gauge's `temp_ambient` (its own die,
`MONOUTSEL` `0x10`) stands in.

The ADC is shared: port S0 is the kernel's, port S1 has another reader, by all
signs the firmware of the wireless chip. With the clock of S0 gated, as the ADC
driver does in system sleep, a read through S1 never ends and stops the whole
SoC. So both port clocks are critical (patch 0083); Samsung's kernel leaves them
to the hardware (`HWACG_VCLK`).

The gauge also has `charge_control_start_threshold` /
`charge_control_end_threshold` (per cent, default 0/100: off): charging stops
at the end and starts again below the start (or 2 % below the end when the
start is 0). UPower reads them (GNOME's battery-health switch); its udev
property `CHARGE_LIMIT` sets the values it writes.

The S2MU005 charger (`0x3d`) sits on another bus, `i2c_1` (`13840000.i2c`,
`i2c-2` in Linux), node `pmic@3d` with interrupt `gpa2-2`. S-Boot leaves the
input at 500 mA (`CTRL2 = 0x08`), the charge current at 450 mA (`CTRL7`) and
4.30 V (`CTRL8`). Mainline's `s2m-charger` waited for a MUIC extcon and set
no currents; patches 0032 and 0060: without a `muic` node (the USB-C port is
behind the S2MM005 CCIC) the driver reads VBUS (`STATUS0` bit 7) and the
BC1.2 result of the MUIC (`DEV1`: `0x40` DCP, `0x20` CDP, `0x04` SDP) and the
source's Type-C current from the S2MM005 (looked up by name, below), and sets
Samsung's currents (input/charge): adapter (DCP) 1500/2300 mA, Type-C 3.0 A
2000/2300, Type-C 1.5 A and CDP 1500/1500, PC and unknown 500/500, no VBUS
500. 5 V only: the SM-T510 has `max_input_voltage = 5000`, no 9 V AFC, no PD
power contract as a sink.

No `power-supplies` between these three in the DT: the S2MM005 takes VBUS
from the charger's `otg-vbus` regulator, so with the charger also waiting
for the S2MM005 (kernel #99) neither probed, nor the gauge after them, and
there was no `/sys/class/power_supply`. The charger finds `s2mm005` with
`power_supply_get_by_name()` and its power supply notifier, and names
`s2mu005-fuel-gauge` as its supplicant (`supplied_to`): the gauge's status
and `external_power_changed` work as before, and a missing S2MM005 or ADC
blocks neither the charger nor the gauge.

Charger settings after the vendor kernel: input voltage regulation (MIVR)
4.4 V (`CTRL12` bit 7 on, `CTRL1` drop field 2), top-off from `charge-term-current`, the
top-off timer 90 min (`CTRL18`), the chip's fast-charge timer off (`TEST7`
bit 7) and the charging watchdog off; the driver keeps its own timers
instead: 10 h at 500 mA, 5 h faster, 1.5 h for a top-up, then
`health = Safety timer expire` until VBAT falls 100 mV.

The temperature policy (vendor values, every 30 s while VBUS is there and on
each gauge change): below 0 °C and above 50 °C charging stops
(`health = Cold`/`Overheat`, back at 5 °C past the limit); 41–50 °C 0.3 C
(1800 mA) to 4.15 V; 15–5 °C 0.2 C (1200 mA); 5–0 °C 0.2 C to 4.15 V. In the
4.15 V zones a battery above 4.15 V is not charged until it is below
4.0 V. Charging "off" is operating mode 0 (this board's vendor kernel has
`S2MU005_DISABLE_BUCK_MODE`), with the vendor's input current dance so the
MUIC keeps its BC1.2 result. `/sys/class/power_supply/s2mu005-charger`:
`online`, `status`, `health`, `usb_type`, `input_current_limit`,
`constant_charge_*`.

The real-time clock is the RTC in the S2MPU08 PMIC on the SPEEDY bus (below). It
has `/sys/class/rtc/rtc0` (`RTC_INTF_SYSFS`), and the kernel writes the
system time back to it every 11 minutes while NTP keeps the clock in sync
(`RTC_SYSTOHC`).

The hardware watchdog (`watchdog@10060000`, `s3c2410_wdt` with an Exynos7885
variant, patch 0061: PMU mask and auto-disable bit 24 at `0x40c`/`0x408`, the
counter on the 26 MHz oscillator, up to about 82 s) is stopped at boot and
runs only while userspace holds `/dev/watchdog0` open (systemd's
`RuntimeWatchdogSec=`, off by default; its `RebootWatchdogSec=` 10 min is
above the maximum, which the kernel refuses; the driver's shutdown stops the
counter before power-off either way). Its restart handler
(priority 128) stays below PSCI's (129), and the PMU reboot notifier writes
the "reboot charge" mark before either.

Samsung's DT has `/memreserve/ 0xe0000000 0xd00000` (secure world); in our DT
that is `secure@e0000000` with `no-map`.

## SPEEDY, PMIC, clock, microSD

SPEEDY is Samsung's one-wire bus to the S2MPU08 PMIC (and the codec inside it).
It has a second master, the ACPM firmware: it sets the DVFS voltages there, and
by all signs it also uses the bus when the wireless chip goes up or down, of
which the kernel hears nothing. The batcher's hardware semaphore does not keep
the two apart: a transfer in the middle of one of the firmware's stops the whole
SoC, and the watchdog restarts it with nothing in the log. So the driver
`drivers/i2c/busses/i2c-exynos-speedy.c` drives the bus itself (after Samsung's,
through the batcher IP) only until the ACPM driver is up, 2.2 s after the start.
From then on it hands every register to the firmware, over ACPM channel 2 (patch
0082), as Samsung's 4.4 kernel does: its `regmap-i2c.c` sends the PMIC and the
codec to `exynos_acpm_read_reg()`. (The name "speedy, COD3035X" reads like an
exception for the codec, but the `strncmp` there compares seven characters and
never matches.) A SPEEDY address is 12 bits: block number (0 TOP, 1 PMIC, 2 RTC,
3/7 codec) and register; the adapter turns the usual pair of I2C messages
"register + read" into one transfer, so regmap-i2c works without changes to the
I2C core (Samsung patched i2c-core). Debugging:
`tools/speedy-read.py BUS DEV REG [N]` (read-only).

- MFD: S2MPU08 added to `sec-*` (`samsung,s2mpu08-pmic`, node `pmic@1`).
  Interrupts: one line, `gpa2-0` (active low, pulled up), for the PMIC and
  the codec. The TOP block (device 0: source `0x01`, mask `0x02`) says which;
  I2C clients cannot have address 0, so its regmap ("common") uses SMBus
  transfers on the adapter. Two regmap IRQ chips: TOP (0 PMIC, 1 codec) in
  the domain of the PMIC's node, so the codec node takes
  `interrupts-extended = <&pmic 1>`; the PMIC's INT1–INT3 (clear on read)
  chained to it, for the MFD cells (RTC alarm 0).
- RTC: `rtc-s5m` with the S2MPU08 layout (update bits as on the S2MPS15, but
  time and alarms one register further — there is a millisecond register).
  `rtc0`; the time at boot comes from the PMIC. With the alarm interrupt it
  has `wakealarm` and wakes the system (`rtcwake`). SMPL (start again after
  a short loss of the battery) is on, as in the vendor kernel
  (`samsung,smpl-enable`); WTSR (power cycle after a watchdog reset,
  `samsung,wtsr-enable`) is off: it may turn the warm reset after a panic,
  which keeps ramoops, into a power cycle. The shutdown turns both off.
  After a write of the time or an alarm the update bit is polled every
  100 µs for up to 5 ms (#103): mainline's five back-to-back reads are over
  before the S2MPU08 clears it (its vendor driver waits 1 ms), hence
  "waiting for UDR update, reached max number of retries" at every boot
  until #102.
- Regulators: S2MPU08 in `s2mps11.c` (LDO1–14, 33–37, BUCK1–8). The DT lists
  only regulators with consumers (ldo2 `vqmmc_sd` 1.8–3.375 V as stock, ldo35
  `vmmc_sd` 3.0 V): the kernel leaves the rest alone. BUCK1–5 are the DVFS rails (MIF,
  CPU, INT, G3D) and belong to ACPM.
- microSD: `mmc@13550000` (MMC_CARD clocks, sd2 pins, card detect `gpa0-7`
  active low); needs `CONFIG_MSDOS_PARTITION` (MBR on the card). UHS-I up to
  SDR104 (#101, as stock): 3.3 V signalling, then 1.8 V from ldo2 and tuning,
  200 MHz from the 800 MHz CIU clock. Until #100 ldo2 was capped at 2.8 V,
  the 3.3 V request failed (`vqmmc_sd: unsupportable voltage range`) and the
  card stayed in high speed, 50 MHz.

Sound: without ABOX (the DSP subsystem with firmware: DMA, UAIF/I2S, routing)
mainline has no audio channel at all — the codec driver alone is useless (see
"Sound: ABOX and speakers").

## Ubuntu 26.04 on this kernel

- systemd 259: `71-seat.rules` makes fbdev the master device of a seat only
  with `nomodeset` — without `overlay/etc/udev/rules.d/72-t510-fb-seat.rules`
  seat0 is not graphical and LightDM does not start X (fbdev fallback).
- Snaps do not run here; the image blocks snapd and the snap-only debs
  (`overlay/etc/apt/preferences.d/no-snap`).

## Backlight, splash, keys

- The panel itself sets the brightness (Himax HX8279D): DCS `B0 04` (page),
  then `B8 <level>`. Mainline has no DSI host for the 7885, but after S-Boot
  the DSIM runs in video mode — `drivers/video/backlight/gta3xl_bl.c` puts short
  packets straight into the header FIFO (packet-go, as Samsung does). The table
  is the lower of Samsung's two (panel revisions), maximum 156 (199 in Samsung's
  outdoor mode only). `/sys/class/backlight/panel`, 0–255, 117 by default.
  Prototype: `tools/dsi-cmd.py`.
- The panel sleeps while the backlight is blanked (patch 0079: the DECON
  disabled its CRTC, `bl_power`, system sleep): DCS display off `28`,
  50 ms, sleep in `10`; unblank: sleep out `11`, 120 ms, display on `29`,
  40 ms, then the brightness. Standard DCS, which the HX8279D takes on any
  register page (Samsung's driver uses the vendor registers `B3`/`B2` of
  page 0 instead, and powers the panel off). The panel keeps its setup in
  sleep and the video stream keeps running, so it needs no initialisation
  again; its supplies and reset line are left alone. Probe sends sleep out
  and display on once (a restart may leave it asleep).
  `gta3xl_bl.panel_sleep=0` (`/sys/module/gta3xl_bl/parameters/`, at run
  time) keeps it awake.
- Power key: `t510-powerkey` turns the backlight off and on through `bl_power`
  (video group permissions — `70-t510-backlight.rules`); the key device is
  called `gpio-keys`.
- By default the boot shows the kernel and systemd log on screen. `SPLASH=1
  mainline/make-boot.sh` — `quiet loglevel=3 splash`: with
  `FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER` the S-Boot logo stays until Plymouth
  (xubuntu-logo theme, frame-buffer renderer, no rotation). `FB_MARK=1` — the
  shim's green mark.

## Performance

- `capacity-dmips-mhz` in the DT (A53 485, A73 1024): without it every core has
  `cpu_capacity` 1024 and heavy tasks land on the slow A53s.
- Under Xfce (to 0.15.0): X drew on the GPU (glamor), rotation was RandR on the GPU. In the fbdev
  fallback (`/etc/X11/t510/force-fbdev`) X rotated every redraw on the CPU,
  and `t510-xorg` pinned it to the big cores; xfwm4 compositing was off.
  GNOME (0.14.0 on) is Wayland: mutter composites on the GPU.
- Touchscreen: no `INPUT_MT_DROP_UNUSED` — the FTS reports changes only, and a
  finger that does not move must not be "released".

## Display (KMS) and GPU

S-Boot leaves the whole path running: DECON0 (`0x14860000`) in video mode,
DSIM, the panel; DMA channel G0 (`0x148b1000`) reads the frame from the
physical address `IDMA_IN_BASE_ADDR_Y` (`+0x40`, holding `0xEC000000`), the DPU
SysMMU in bypass. `drivers/gpu/drm/tiny/exynos7885-decon.c` (patch 0024)
reconfigures nothing: a flip writes the address to G0 and
`SHADOW_REG_UPDATE_REQ` (`0x60`, `0x8000000f`), and the DECON latches it at the
start of the next frame; the frame start interrupt (SPI 114,
`INTERRUPT_PENDING` bit 12, W1C) gives the vblank events — `kmscube` runs at
exactly 60 fps. It is enabled only while vblanks are needed or a flip is
pending (patch 0026): 0 interrupts instead of 60/s when idle. Mode and format
come from S-Boot (1200×1920, XRGB8888, line stride exactly 4800). Buffers are
GEM DMA from CMA (`CMA_SIZE_MBYTES=128`). A disabled CRTC turns the
backlight off (`backlight = <&backlight>`), which puts the panel to sleep
(see "Backlight, splash, keys"), points G0 at S-Boot's cleared buffer and
(patch 0080) switches the windows S-Boot enabled to their colour map,
opaque black (`DATA_PATH_CONTROL_0` `0x214`, `WIN_MAPCOLOR_EN`), so G0 no
longer reads ~550 MB/s from memory with the screen off; the DECON's timing
and the DSIM video stream run on (the panel's commands go out in blanking).
The first blank of a boot logs whether G0's DMA was busy before and after
(`IDMA_ENABLE` bit 2). `exynos7885_decon.stop_dma=0` keeps the DMA reading.
simplefb stays for early output and is removed through the aperture.
`/dev/fb0` is now fbdev emulation on top of DRM; devices: `card0` — display,
`card1`/`renderD128` — Panfrost (stable path for X:
`/dev/dri/by-path/platform-14860000.display-controller-card`).

The GPU is a Mali-G71 MP2 r0p0 (`0x60a00002`) on stock Panfrost and Ubuntu's
stock Mesa 26.0.8 (kmsro finds Panfrost for an unknown KMS driver by itself).
S-Boot leaves the G3D domain on (`G3D_STATUS` `0x11c840a4` = `0xf`), PLL_G3D at
343 MHz. Panfrost devfreq (simple_ondemand) changes the frequency through the
ACPM G3D clock (index 4, the same `FREQ_REQ` command as for the CPU; ACPM picks
the voltage): levels 343/450/545/676/845 MHz from Samsung's DT for the 7904
(patch 0025). PLL_G3D (`0x11400120`) matches every request; 372 runs of the GL
tests at 845 MHz without errors. The G3D sensor (`0x10074000`, started by
S-Boot) drives the `gpu-thermal` zone: GPU throttling from 75 °C
(`CONFIG_DEVFREQ_THERMAL`, cooling device `devfreq-11500000.gpu`, states 0–4 =
845…343 MHz). Manual control: `/sys/class/devfreq/11500000.gpu/{min,max}_freq`.
None of the G71 problems of the earlier kbase-shim era (IDVS, several tiler
jobs in a chain, AFBC, 4 GB shader windows) show up on Panfrost: the
`tools/gpu` tests (`gles-*`) pass without workarounds, `gles-multidraw` with
1000 draws included. One AFBC case does (below, "Wide AFBC on v6").

**Shader derivatives on the G71.** In Firefox and GTK4 (baobab, pavucontrol)
rounded corners are blurred squares: `dFdx`/`dFdy`/`fwidth` return `-value`
(`tools/gpu/gles-derivative.c`). For v6 (`BIFROST_LIMITED_CLPER`) Mesa builds
derivatives with `CLPER_OLD.i32`, which always gives 0 on the G71 r0p0 —
tested with our own lane, lane 0, an index without byte replication
(`bi_imm_u8` → `#0x1010101`) and swapped operands; the encoding was worked out
on the G72, and Panfrost does not officially support the G71. Derivatives of
0 are not enough: GTK4's GL renderer computes glyph and rectangle coverage as
`size / fwidth(pos)`, so with 0 every glyph has the alpha 0/0 = NaN and text
disappears (corners, `distance / fwidth`, turn into sharp edges and look
right).

The G71 has derivative instructions of its own instead of the lane
exchange: `DELTA_X`/`DELTA_Y` give the fine derivative along an axis,
`DAVG_X`/`DAVG_Y` average a fine derivative over the 2x2 quad, which is the
coarse one (f32 and v2f16). Their encoding is Erik Faye-Lund's
(`packaging/mesa/mesa-kusma-560899f1-g71-delta-davg.patch`, his Mesa commit
560899f1 on the branch `pan-g71-derivatives`, carried as he wrote it, MIT,
in reply to mesa#17274). Ours,
`packaging/mesa/mesa-26.2-g71-delta-derivatives.patch` (Ubuntu's Mesa
26.2.4), uses them on the G71 only (quirk `BIFROST_NO_CLPER`): a fine
`ddx`/`ddy` is `DELTA_axis(v)`, a coarse one `DAVG_axis(DELTA_axis(v))`.
On the tablet (r0p0) both came out exact in a test build: the difference of the neighbouring
pixels and the quad's average of it.

`tools/gpu/gles-deriv-exact.c` compares `dFdx`/`dFdy`/`fwidth` against the
difference of neighbouring pixels for 20 kinds of operand (varyings with
every interpolation, `gl_FragCoord`, mediump, textures, branches, a value
carried through a loop, point sprites, nested derivatives): all agree to
float rounding (fp16 precision for mediump). GTK4 4.22's GL renderer
(`tools/gpu/gsk-testnodes.py`, `tools/gpu/gsk-render-all.sh`: text,
rounded clips, borders, shadows, gradients, blur, masks, paths, transforms)
draws what cairo draws (with `+t510.3` installed: mean difference 0.16 and
0.22 of 255 for the two scenes, `+t510.1` 0.2–0.3, glyph rasterisation);
Ubuntu's Mesa: 27–47, text gone. panvk refuses v6 ("not
well-tested"), so GTK's Vulkan renderer is not an option; GTK falls back to
GL.

Until `+t510.3` (in 1.0.0, `+t510.1`) the fix was a NIR pass that evaluated
the operand of each derivative a second time as the neighbouring pixel
would (varyings extrapolated from two interpolations inside the pixel); a
value built in a loop or a divergent branch kept the derivative 0 there,
and the pass cost ~1–2 ms on a full-screen GSK frame. `+t510.2`, DELTA for
`dFdy` only, was never built.

**Wide AFBC on v6.** With GTK on the GPU, windows showed black 16x16
squares along their right and bottom edge, and the kernel logged a js
`DATA_INVALID_FAULT` for each such frame (Mesa's warning "Tile size is
smaller than AFBC superblock" with it). Panfrost gave every Wayland window
buffer 32x8 ("wide") AFBC: `panfrost_resource_create_with_modifiers` takes
the first modifier the caller accepts, and 32x8 comes first
(`PAN_MESA_DEBUG=noafbc` does not change that choice). v6 renders 16x16
tiles and has no reverse issue order (`pan_desc.c` sets it from v7), so the
fragment job faults when the render area ends inside a superblock: a width
with an odd number of 16-pixel columns (a maximized portrait window, 1200
px, is 75; seen with Ptyxis and Calculator). Ours,
`packaging/mesa/mesa-26.2-g71-no-wide-afbc-rt.patch` (`+t510.4`), skips wide
AFBC on v6 for resources bound as render targets, so they get 16x16 AFBC;
wide AFBC stays only when the caller accepts nothing else, and importing
and sampling it are unchanged. Mesa issue #16982 (a G72, v6) is likely the
same. On the tablet with `+t510.4`: no squares and no GPU faults.

`packaging/mesa/build-mesa.sh` builds it on a PC without root: Ubuntu's
source, the three patches, native `mesa_clc`/`panfrost_compile`
(llvm/clang/libclc/SPIRV-LLVM-Translator/spirv-tools-dev 21), a cross
build of `libgallium` for arm64 (Panfrost, llvmpipe, softpipe; LLVM 22 for
arm64 from Ubuntu's packages, its `llvm-config` through qemu) with arm64
`-dev` packages (libdrm, expat, zlib, zstd, xcb/X11, wayland,
wayland-egl-backend, glvnd), then Ubuntu's six arm64 packages around it as
`26.2.4-1ubuntu1~26.04.1+t510.N` (`+t510.4`). They are in our apt
repository and the image from 0.15.0, pinned above Ubuntu's (`preferences.d/t510-gnome`);
`t510-desktop` depends on them and sets `GSK_RENDERER=gl` in
`/etc/environment` (explicit, so GTK does not try Vulkan first). With
Ubuntu's Mesa GTK4 has to draw in software (`GSK_RENDERER=cairo`); Chrome
(Skia) draws correctly either way. An Ubuntu update of Mesa needs our
rebuild (docs/maintenance.md, "Mesa"). Test a build without installing:
the library in a directory of its own and `LD_LIBRARY_PATH`
(`packaging/mesa/test-mesa-g71.sh`).

Panfrost buffers are pinned in memory: a game that loads more than ~1.3 GB into
the GPU runs into the OOM killer with 2 GB.

## CPU frequency (DVFS through ACPM)

The ACPM firmware on the APM core changes frequency and voltage; Linux runs
cpufreq-dt + schedutil on top of the ACPM clocks. The protocol is mainline's
`exynos-acpm` (Google Tensor): channels in SRAM at `0x02052000` (initdata
`0x4b80`, 18 words per channel), the doorbell is the mailbox at `0x11c40000`
(`samsung,exynos850-mbox`: `INTGR0`, bit `(1 << channel) << 16`; its clock is
optional). The APM SRAM takes 32-bit accesses only.

- A channel's owner is a plugin bit mask. DVFS on 4.4 went through the
  **fvp (3)** plugin on channel 1 (`exynos-dvfs-manager`,
  `FREQ_REQ`/`POLICY_REQ`); the kernel loads fvp itself: the file
  `exynos7885_acpm_fvp.fw` (built into Samsung's kernel, published in the
  `gta3xlwifi-dev/android_kernel_gta3xlwifi` tree) is written to SRAM at the
  address from the plugin table and attached with the `DP_A` command (bit 25,
  plugin id in bits 28:26) on channel 4 — `acpm_attach_plugins()` does that.
- The plugin is not built into our kernel: it is read from `/lib/firmware`.
  Until the root file system is there, ACPM defers its probe (`-EPROBE_DEFER`)
  before it requests any mailbox channel — a channel freed on deferral comes
  back from `mbox_free_channel()` in TXDONE_BY_POLL mode, this mailbox has no
  poll timer, and the next probe crashed in `hrtimer_start()`. cpufreq and
  Panfrost wait for its clocks; once the root is mounted,
  `t510-firmware.service` re-probes it (`/sys/bus/platform/drivers_probe`).
- fvp reads the ECT table that S-Boot puts into DRAM at `0x90000000`
  (`PARA002s`). The boot wrapper of the time copied the kernel there — the
  plugin crashed (`hard_fault` in the ACPM log). Now the kernel goes to
  `0xA0000000` (the shim's `DEST`), and the ECT is reserved in the DT.
- fvp does not answer `FREQ_GET` (reply `...ffff`): `clk-acpm` remembers the
  last frequency it set, starting with S-Boot's.
- Domains: 0 MIF, 1 INT, 2 CPUCL0 = A73 (936–1768 MHz), 3 CPUCL1 = A53
  (449–1690 MHz), 4 G3D, 5 fsys, 6 cam, 7 disp, 8 aud. Levels and minimums come
  from Samsung's DT (`cpufreq` nodes).
- Temperature: `drivers/thermal/samsung/exynos7885_tmu.c` only reads the TMU
  started by S-Boot (T = code − TRIMINFO + 25 °C); zone `cpu-thermal`: 75 °C —
  big cores throttle, 90 °C — all of them, 110 °C — critical. Under full load
  with 8 cores at maximum it reaches ~76 °C in a minute.
- Debugging: `tools/acpm-probe.py`; the ACPM log is a ring in SRAM.

## Idle CPU (cpuidle)

State `c2` powers a core down (PSCI `CPU_SUSPEND`, parameter `0x10000`,
latencies from Samsung's DT), driver `psci_idle`, menu governor. Idle cores
spend more than 90 % of the time in C2. Tested: 8 cores, 2 min under load
(GPU, Wi-Fi, eMMC) — ~56 000 entries, ~790 refusals by the firmware, no
failures. What it took (patches 0027–0030):

- **PMU** (`drivers/soc/samsung/exynos7885-pmu.c`): PSCI in EL3 only does WFI;
  the core loses power if its `CLUSTERx_CPUy_CONFIGURATION[3:0]` was cleared
  before (like `cpu_disable()` on 4.4). A CPU PM notifier writes 0 on entry and
  `0xf` on exit. Registers (`0x11c8xxxx`): A73 (MPIDR Aff1 0) —
  `0x2000`/`0x2080`, A53 cpu0–3 (Aff1 1) — `0x2200`…`0x2380`, A53 cpu4–5 (Aff1
  2) — `0x2100`/`0x2180`; status at `+4` (bit 28 = core in WFI, `0x104c0000` =
  powered down). Checked by reading the status from every core.
- **Clusters**: S-Boot leaves `CLUSTERx_CPUSEQUENCER_OPTION` (`0x2488`,
  `0x24a8`, `0x24c8`) of the A73 and the second A53 at `1` — the PMU powers
  down a cluster when all its cores sleep, together with its L2, which nobody
  flushed. The result: memory corruption anywhere (crashes even on cores
  without C2). The driver sets all of them to `0x10` (the cluster stays on,
  like `cluster_enable()` on 4.4). Cluster power-down (CPD, PSCI `0x1010000`)
  is not done.
- **PSCI**: when it refuses `CPU_SUSPEND` (an interrupt came in the meantime),
  EL3 returns with x19–x28 clobbered — an SMCCC violation. The call now
  declares every register except x29 clobbered (`drivers/firmware/psci`).
- **Tick**: the arch timer stops in C2. As on 4.4, the tick comes from the MCT
  local timers (`0x10040000`, SPI 234–245, `samsung,local-timers-tick` — rated
  above the arch timer); they are always-on and wake the core with their own
  interrupt, no broadcast needed. The clocksource and `sched_clock` stay on the
  arch timer (26 MHz, the same counter as the MCT FRC).

To watch: `/sys/devices/system/cpu/cpu*/cpuidle/state1/{usage,time,rejected}`;
off at run time: `echo 1 > …/state1/disable`, off completely: `cpuidle.off=1`
in the `CMDLINE` of `make-boot.sh`. Debugging hangs: `sysctl kernel.panic=10
kernel.panic_on_rcu_stall=1` — a panic then reboots with a warm reset, and
the dump stays in `/var/lib/systemd/pstore/dmesg-ramoops-0` (a hardware reset
after a hang wipes it).

`clk_ignore_unused` cannot go without more work: 103 clocks are on without a
consumer — ACPM domains (`mif`, `int`, `aud`, `disp`…), the ABOX clocks (the
driver runs the DSP around the clk API), bus gates of unused UART/SPI/I2C/USI.
`pd_ignore_unused` changes nothing — there are no genpd domains.

## System sleep (s2idle and deep)

EL3 speaks PSCI 0.1 from the DT, without `SYSTEM_SUSPEND`, so mainline only
offers s2idle: every core in C2, the SoC running (clocks, PLLs, buses, DRAM
interface). With the screen off and patches 0079–0081 a night cost ~115 mA
(70 → 33 % in 19.3 h). Samsung's 4.4 kernel takes the SoC down itself
(`exynos-pm.c`, `exynos-powermode.c`, `cal-if/exynos7885/pmucal_system_*`):
it programs the PMU's central sequencer for a system mode, offlines the
other CPUs and calls `CPU_SUSPEND` with a vendor power state (`id << 0 |
affinity << 24`: `0x1` SICD, `0x01000000` cluster, `0x03000000` SLEEP).
Its suspend uses SLEEP (power domains, logic and the PMIC's rails down, ~290
CMU registers saved and restored, every block re-initialised); its cpuidle
uses SICD (System Idle Clock Down: domains and logic keep power and state,
the APM takes the memory interface down, DRAM in self-refresh).

The patches' numbers below are those of the series; the builds up to #119 were
test kernels, never published. Patches 0084–0093 offer `deep` in `/sys/power/mem_sleep` with SICD
(`drivers/soc/samsung/exynos7885-sleep.c`): an offline core is now powered
down (its `CONFIGURATION` cleared in a hotplug DYING state), the boot CPU
writes the SICD settings (SYS_PWR `0x1000`–`0x1418`, APM `0x8084`–`0x80c8`,
bus and wake-up options), masks the PMU's IDLE_IP inputs (downstream drivers
report "idle" there, ours do not) but the APM's DVFS one (IDLE_IP3 bit 0),
arms the TOP and MIF sequencers (`0x200`/`0x240` bit 16 = 0) and calls
`CPU_SUSPEND(0x1)`; a call that returns is an early wake-up (an interrupt
was pending). The external wake-up mask is now written (`0x648`, gpa0 bits
0–7, gpa1 8–15, gpa2 16–23), and the ACPM device shows how often the APM
took the MIF down: `/sys/bus/platform/devices/firmware:power-management/mifdn_count` (framework
header + `0x64`). s2idle stays the default (`mem_sleep_default=s2idle` in
`make-boot.sh`); `echo deep > /sys/power/mem_sleep` tries the other one until
the next boot. `exynos_pmu.sicd=0` sleeps in C2 only (other CPUs off, tick
stopped); `exynos_pmu.lpm_init=1` applies at the next sleep the PMU part of
downstream's one-time low-power setup (`pmucal_lpm_init`) where S-Boot left
it different; the boot log lists those registers (`exynos7885-sleep:`), each
sleep logs `WAKEUP_STAT`, the pending alive EINTs and, after an early
wake-up, the pending GIC interrupts. SLEEP itself would need a cold start
of the display and every other block after each night: not done.

The first test (build #105) came back from `CPU_SUSPEND(0x1)` at once with
`WAKEUP_STAT` 0 and no MIF down. `cpu_suspend()` reports a finisher that
returns 0 (the monitor returning to its caller) as `-EOPNOTSUPP`, the same
value as PSCI `NOT_SUPPORTED`, so 0089 logs the monitor's own answer, the
time the call took and the PMU status of the cores, cluster sequencers
(`0x2484 + 0x20 * Aff1`) and central/MIF/APM sequencers (`0x204`, `0x244`,
`0x8004`). Downstream's system modes also always ran with the A73 pair and
the second A53 pair powered down: its CPU_DYING arms the cluster's power
down when the cluster's last CPU leaves, before that CPU's `CPU_OFF`. 0088
does that while system sleep offlines the CPUs (`cpuhp_tasks_frozen`; the
boot cluster never empties) and keeps the cluster on again when a CPU comes
back; `exynos_pmu.cluster_off=0` turns it off, `exynos_pmu.psci_state=`
replaces the power state of the system mode for tests. The GIC lines
pending after that early wake-up were DECON's (SPI 113/114, 114 is our
frame start), DSIM's (125) and the TEE's notification (223): none enabled
in system sleep.

The second test (build #106) slept in SICD for 510 s (monitor 0, resumed
through `cpu_resume`, the non-boot clusters down) but did not wake for the
RTC alarm, missed the first power-key press, and Wi-Fi and Bluetooth were
dead after it. `WAKEUP_STAT` held bit 31 (not named downstream) and
`WAKEUP_STAT2` bit 10, `INT_MBOX_WIFI_CR4`: the WLBT firmware asked for the
host (a multicast SSDP frame, seconds into sleep), the PMU brought the SoC
out of SICD, but no CPU came up (the GIC passes only wake-up interrupts in
system sleep), and the firmware failed (panic `0x2a02`, its watchdog).
No EINT bit, though the power key was pressed twice. Downstream switches
the alive banks' EINT filters to analog for system sleep and back to
digital on resume: 0090 does so. 0091 arms the WLBT mailbox and watchdog
interrupts for wake-up in suspend (downstream's SLEEP boots the AP for
this source; `scsc_platform_mif.wake_on_wlbt=0` turns it off). Android
puts the Wi-Fi firmware in its host suspend mode (`SETSUSPENDMODE 1`,
packet filters for a sleeping host) when the screen goes off; nothing did
on Linux, so 0092 does it from a PM notifier for each system sleep
(`scsc_wlan.sleep_host_suspend=0` turns it off). The MIF down count stayed
0: 0093 logs PMU `CONNECT_REQ_STATUS` (`0xd4`, the masters' TCXO, power
and MIF requests, which downstream logs when the MIF stays up) before and
after each sleep, with `WIFI_CTRL_NS` and `WIFI_STAT`. The S2MPU08's
interrupt count (`gpa2-0`, `rtc-alarm0`) stayed 0 after resume: whether
its RTC alarm interrupt works at all is still to be checked awake.

The third test (build #107) woke for the RTC alarm awake and from SICD
(`WAKEUP_STAT` bit 0, EINT `gpa2` bit 0: the PMIC), and for the WLBT 15 s
into sleep with Wi-Fi and Bluetooth alive after it (an
`MLME_RECEIVED_FRAME_IND`, `0x230d`, carrying a DHCP frame). Two findings.
The RTC read lagged the system clock by the time since the previous read,
so `rtcwake -s 120` set its alarm 111 s too early: the S2MPU08 fills its
read buffer some time after RUDR (downstream waits 1 ms after every
update-register write) and the driver read at once, getting the previous
read's time; 0094 waits. `CONNECT_REQ_STATUS` held bit 3 before every
sleep, with Wi-Fi off too, and the MIF down count stayed 0; ABOX entered
sleep with `SYSPOWER_CTRL` 1 (the DSP's DRAM request): `abox_enable()`
sets it while it boots the DSP and downstream drops it when ABOX
runtime-suspends, which it never does here. 0095 drops it for system sleep
(`snd_soc_abox.sleep_dram_release=0` keeps it), 0096 logs CP, GNSS and the
ABOX core state next to the connect requests, 0097 logs whether the Wi-Fi
firmware took the host suspend mode.

The fourth test (build #108), with the RTC alarm really two minutes away
for the first time, did not come back at all: no RTC wake, no key, a
forced restart; also with 0095 switched off. The sleeps of #107 had ended
after 8 and 15 s through armed sources (the PMIC EINT, the WLBT mailbox).
System sleep entered SICD with SICD's own wake-up masks, made for idle:
they let nearly every source wake the PMU (USB PHY, timers, MMC, the APM,
WLBT activity), while in system sleep the GIC passes only the wake-up
interrupts, so such a source took the SoC out of SICD with no CPU to come
up, as seen in #106. 0098 writes the masks of downstream's suspend
(SLEEP: EINTs, modem, GNSS and WLBT mailboxes and resets) and logs them at
each sleep (`exynos_pmu.idle_masks=1` brings back the idle ones,
`exynos_pmu.log_masters=0` drops 0096's reads), 0099 can keep the digital
EINT filter (`pinctrl_exynos.eint_analog=0`), and 0100 leaves the DSP's
DRAM request in place by default (`snd_soc_abox.sleep_dram_release=1`
drops it): a MIF power-down still lacks downstream's PMU settings
(`exynos_pmu.lpm_init`) and the DSP's own suspend.

The fifth test (build #109) hung the same way, with the radios blocked
too. A bisection over the runtime switches, radios blocked, found it: with
`exynos_pmu.log_masters=0` every 120 s sleep came back on the RTC alarm
(SICD or not, analog filter, WLBT wake and host suspend on, cluster power
down on), and switching only it on hung the next one. So the earlier
"no wake" was a resume hanging in 0096's reads, not a missing wake-up.
The likely culprit is the modem's `CP_CTRL_NS` and `CP_STAT`: the tablet
has no modem and downstream reads them through the secure monitor on parts
with one. 0101 drops them and leaves the line (GNSS, ABOX core) off.

The sixth test (build #110) slept its full 120 s with the radios off and
with Wi-Fi on (on USB); on battery a 600 s sleep ended after 10 s on a
WLBT wake: an `MLME_RECEIVED_FRAME_IND` (`0x230d`) carrying an IPv4
frame that was not DHCP. In the host suspend mode the firmware still opts
in the multicast groups the interface is in (all-hosts 224.0.0.1 with the
router's IGMP queries, all-nodes ff02::1 with its router advertisements);
mDNS has its own filter. 0102 logs what such a frame is (protocol, ports,
the group), 0103 leaves the groups out for a system sleep
(`scsc_wlan.sleep_mc_groups=1` keeps them). `mifdn_count` stayed 0: the
DSP keeps running and its DRAM request on. 0104 can suspend it as
downstream does before its domain goes down (`ABOX_SUSPEND`, the core in
WFI, the request dropped; `ABOX_RESUME` and its settings again at resume),
`snd_soc_abox.sleep_dsp_suspend=1`, off by default; together with
`exynos_pmu.lpm_init=1` that is the test for a MIF power-down.

The seventh test (build #111, on battery, Wi-Fi on, sleeps looped to one
alarm) woke nine times in eight minutes, each time through the WLBT
mailbox for an IGMPv3 membership report of another host (to 224.0.0.22,
0102's line), although the groups were off (0103) and such a frame should
fall under the "all broadcast and multicast" filter; the firmware's IGMP
offload is the likely path. 0105 adds a filter that drops IGMP for a
system sleep and turns the offload off for it
(`scsc_wlan.sleep_igmp_offload=1` keeps it). The tenth sleep never came
back and nothing of its entry was in the journal; the ramoops record
held only errors, as the console log level (4) applies to the ramoops
console too. 0106 prints one line right before `cpu_suspend()`; with
`printk.console_suspend=0` and `printk.ignore_loglevel=1` every line up to
it lands in the ramoops console, which survived the forced reset.

That last claim was wrong. Build #112 slept a night in deep sleep (rtcwake
loop, 13.8 h, Wi-Fi associated all night) and then hung in an ordinary
s2idle sleep, and every ramoops record turned out to come from a boot of
about 3 s: Power + Volume Down is a reset that S-Boot answers with its
charging mode, the shim makes that `t510.boot=charge`, `t510-charger` sees
the power key still held and restarts, and nothing of the hung boot
survives in RAM. The night's drain (2.4-2.5 %/h, the same with and without
WLBT wake-ups) is no fair comparison with the s2idle nights (1.9 %/h): a
sleep through logind takes Wi-Fi and Bluetooth down first
(NetworkManager, the `t510-bluetooth` hook), so WLBT was off all through
those, and on all through the rtcwake one. The hung sleep began as one
from 19 Dec that had been given up: the hook's `bluetoothctl power off`
returns before the HCI core calls the driver's close, and close, which
stops the BT service and (with Wi-Fi already down) the whole WLBT core,
was still running when the sleep began; the journal ends 80 ms later,
with the stop's confirmation still missing.

Build #113 (0107-0113): a sleep waits, up to 10 s, for a Bluetooth power
change on its way (0110); the WLAN notifier holds WLAN's start/stop mutex
for its requests and logs their time (0111); no VT switch at a sleep even
with `printk.console_suspend=0`, which lit the screen up at each sleep
(0107; `exynos_pmu.vt_switch=1` gives it back). The sleep guard (0108,
0109) turns a sleep that hangs on its way down or back into a panic
whose log ramoops keeps: past `exynos_pmu.sleep_guard` seconds (60, 0 for
off) from the first PM notifier to the platform's last step before the
sleep, or from its first step after the sleep to the last notifier, it
logs the sleeping task's stack, the tasks in D state and the CPUs'
backtraces and panics, and `panic=10` restarts with a warm reset; the
watchdog, reset enabled, runs over the same steps with 20 s more for a
hang with interrupts off. The fuel gauge logs RSOC (1/16384 of full) at
each suspend and resume, and at resume the drop and the average current
over the sleep (0112, `rsoc_raw` in its device directory); the CPU
clusters sleep at their lowest levels (0113, `opp-suspend`).

Where the ~110 mA of either sleep go is not measured yet, only narrowed
down. Awake with the screen off the tablet takes ~127 mA, so a sleep saves
no more than 15-20: the rest is hardware that stays on. Two things stand
out. The rails of the memory interface (buck1, 743.75 mV) and of the buses
(buck4, 793.75 mV) never move, at the levels the firmware's table has for
the top rates (MIF 1794 or 1539 MHz, INT 533), as nothing here scales
them; Samsung's kernel suspends them at 420 and 107 MHz. And DECON and the
DSI link go on sending 60 frames a second to the sleeping panel.

Build #114 (0114-0117) has a switch for each, all off by default, so the
kernel sleeps as #113 does until one is set. They act in s2idle and in
deep, only for the sleep itself:

- `clk_acpm.sleep_rates` (0114), bits: 1 MIF 420 MHz, 2 INT 107 (only
  with MIF), 4 DISP 167, 8 FSYS 100, 16 CAM 650, the rates of Samsung's
  devfreq in suspend. The firmware picks the voltages; the log has both
  rails before, in and after the sleep, which shows whether it followed.
- `exynos7885_decon.sleep_stop` (0115, 0116): 1 stops DECON, 2 also the
  DSI link, its PLL and the D-PHY. The panel keeps its supplies and setup.
  How it takes a dead link in sleep mode is untested: if the screen stays
  black after a wake-up, a restart sets it up again.
- `exynos_pmu.sleep_domains` (0117), bits: 1 MFCMSCL, 2 CAM and ISP off,
  their clock controllers saved and restored. Not DISPAUD (audio DSP,
  display), G3D (the APM sets its PLL up) or FSYS (eMMC).

The PMIC's rails were left alone: in SICD and s2idle the PMU keeps the
PMIC in its normal mode, as Samsung's kernel does in SICD.

Build #115 (0118, 0119) repairs two of these switches; all stay off by
default.

`snd_soc_abox.sleep_dsp_suspend` (0104) got no answer from the DSP on the
tablet: `DSP did not suspend (-5, status 00000001)`. Once the last stream
has closed the driver sets the audio PLL, the parent of the DSP's clock, to
rate 0, and 0104 sent its message without raising it, where Samsung's
kernel raises it first. 0118 does that, and follows the firmware (read from
its code): it acknowledges the message in its idle loop, before it flushes
its caches and enters WFI, and stops its four timers, which only the host
starts again. So the DRAM request goes only once the core stays in WFI, and
the resume starts the timers before `ABOX_RESUME`. With a stream open the
DSP is left running. The log has each step (`samsung-abox ...: sleep: ...`).

"Rate 0" is itself an accident, left as it is here: `pll_aud_rate_table` in
`clk-exynos7885.c` has no empty last entry (nor has `pll_usb_rate_table`),
so the clock driver reads on into the next object and programs what it finds
there (P = 0). Samsung's kernel puts the PLL into bypass (26 MHz) instead. An
empty entry alone would keep the PLL running when idle; it needs the bypass
too.

`clk_acpm.sleep_rates` (0114) set fixed rates on resume. The firmware's
table names the boot rates (its `MINMAX` records: MIF 1794 MHz on every chip
version, never 1539; INT 533, DISP 267 or 333, FSYS 267, CAM 690), and 0119
reads the level each domain really stands at from its PLL, muxes and
dividers, the way Samsung's kernel does, and sets that one again. The log
shows the levels before, in and after the sleep. A domain at no level of the
table is left alone; bit 8 (add 256) lowers it all the same and takes the
table's boot rate for the way back.

Measured with #115 on battery: s2idle 113.5 mA over 11.9 h; SICD with
`clk_acpm.sleep_rates=31` and `exynos7885_decon.sleep_stop=2` 22.7 mA over
10.0 h (SICD without them 107.6). In s2idle runs of a few minutes the rates
and the display took 30 to 40 mA off each, `sleep_domains` nothing. The
picture, touch, Wi-Fi and sound were fine after these sleeps.
`sleep_dsp_suspend` still breaks the sound until a restart.

Build #116 (0120-0123) has these two on by default, in s2idle and in deep;
writing 0 to either in `/sys/module/*/parameters/` gives the old sleep back.
s2idle stays the default, the other switches stay off. Made safe for daily
use first:

- 0120: a request to the APM without an answer no longer leaves a domain low
  for good. The clock registers decide whether a rate is back; what is still
  low is raised again in the normal resume phase and after the next sleep.
  INT goes down only when the registers show MIF down.
- 0121: the DSIM setup is saved once, not at each sleep, so a link that did
  not start does not lose it and the next sleep starts it afresh.
- 0122: a sleep waits for a screen that is just going on or off, whose
  worker the freezer does not stop, before the link goes down.

With #116 and `t510-sleepd` (docs/userspace.md) the tablet slept in SICD many
times a day, Wi-Fi connected, and hung three times in about 190 sleeps: the
journal ends at "PM: suspend entry (deep)", then the watchdog restarts the
tablet. Patches 0082 and 0083 (the firmware does the transfers on SPEEDY, the
ADC's clocks stay on) came with 1.0.3 for freezes awake and in s2idle, and
both apply here: the driver of `clk_acpm.sleep_rates` reads the PMIC's rails
right after it asked the firmware for other rates, in every sleep, and the
ADC driver gated its clock in every sleep. Build #119 is #116 with the two.
A run of 400 deep sleeps on it, Bluetooth turned off before every other one,
was clean for its first 270 when this was written. That the two are the cause
of the three hangs fits, but is not shown.

Build #121 is the one of the release: the source of #119 and
`CONFIG_UNIX_DIAG`. The kernel's own default stays s2idle, for a sleep that
somebody else asks for (logind); `t510-sleepd` sets `deep` for each of its own
sleeps and puts the default back after it.

## Wi-Fi: SCSC (Maxwell WLBT) and the scsc_wlan driver

**Works**: `wlan0` comes up at boot and NetworkManager connects by itself
(WPA2-PSK, 2.4 and 5 GHz, HT/VHT). Chip S612 EVT1.0, firmware
`S612_E788X_C1_Y21W42A`.

- Samsung's SCSC core — `drivers/misc/samsung/scsc/` (headers in
  `include/scsc/`): `scsc_mx` (mxman, firmware loading), `platform_mif` (WLBT
  power/reset, shared memory, mailbox), a test client. The cfg80211 driver —
  `drivers/net/wireless/scsc/` (without Android: GSCAN, NCHO, KMO off).
  Incompatible interfaces are covered by the forced includes
  `misc/.../compat/scsc_compat_inc.h` and `net/.../wlan_compat.h`.
- DT: `wlbt@120c0000` (AP and M4 mailboxes, IRQ MBOX 57 / ALIVE 21 / WDOG 286,
  PMU syscon), `compatible = "exynos,wifibt_if"` on the `0xE9000000` reserve
  (4 MB; `memremap(WC)`, it is `no-map`), and **LDO33/34/36/37 always-on** (as
  in Samsung's DT). S-Boot does not turn them on; without them the radio is
  almost deaf: the network shows at −84 dBm and authentication fails
  (`Connect failed, 0x800c`).
- Firmware and configuration — `/vendor/etc/wifi` (`mx140.bin`,
  `mx140_wlan.hcf`, flat layout): the Android VENDOR partition (p26) mounted
  read-only at `/vendor`; MAC address — `/efs/wifi/.mac.info`.
- Debugging: `scsc_platform_mif.enable=0` on the command line leaves WLBT alone
  at boot, then `echo 1 > /sys/module/scsc_platform_mif/parameters/enable;
  echo 120c0000.wlbt > /sys/bus/platform/drivers/scsc_wlbt/bind`.
  `echo 1 > /dev/mx_client_test_0` starts the firmware with the NULL service.
  `configs/debug.fragment` (`EXTRA_FRAGMENTS=` for `build-kernel.sh`):
  netconsole, lockdep, hung task 30 s. netconsole over USB: on the PC
  `socat -u UDP-RECV:6666,bind=172.16.42.104 -`, on the tablet configfs
  `/sys/kernel/config/netconsole/` (usb0 → 172.16.42.104:6666). The firmware
  event log (`MLME_EVENT_LOG_IND`) prints as `fw event N` (3 — authentication
  starts, 1 — authenticated, 21/22 — EAPOL).
- Porting pitfalls:
  - `RESERVEDMEM_OF_DECLARE` takes a `struct reserved_mem_ops *`, not a
    function — the old code jumps into garbage while the DT is parsed (stuck on
    the logo, ramoops empty). It built because of `-Wno-error`: read the
    warnings.
  - `wiphy_apply_custom_regulatory()` takes rtnl and the wiphy lock itself, and
    the driver called it from `ndo_open` (rtnl already held) — a deadlock of
    the whole network stack and userspace. The domain is now applied from a
    work item (`slsi_regd_apply()`).
  - cfg80211_ops in 7.3: link_id/radio_idx, keys and stations by
    `wireless_dev`, cfg80211 hands out the remain-on-channel/mgmt_tx cookies;
    `ieee80211_mgmt`: `action_code` moved out of the union (offsets kept).
  - qdisc: `q` is a `qdisc_skb_head`, `gso_skb` a list, `enqueue` takes `to_free`.
  - The DT no longer provides IRQ resources — `platform_get_irq_byname()`.
  - lockdep "possible recursive locking" in `slsi_tx_data` is a false alarm:
    all `slsi_spinlock`s are of one class.
  - A forced reset (power + volume down) wipes ramoops — catch the log of a
    hang with netconsole.
  - Reading the CHIPID registers (0x10000000) through `/dev/mem` hangs the tablet.
- Country code: the driver's Android private command `COUNTRY XX`
  (`SIOCDEVPRIVATE + 2`, a `struct android_wifi_priv_cmd`) sets the
  firmware's regulatory domain. Since 5.15 the kernel passes these ioctls to
  `ndo_siocdevprivate` only; patch 0062 routes that one command there (root,
  `CAP_NET_ADMIN`; the other private commands stay unreachable). Userspace
  sends it before each connection; `iw reg get` shows the domain of `phy#0`.

## Bluetooth: SCSC BT service and the scsc_bluez driver

**Works**: `hci0` (bus IPC, manufacturer 0x0075, address from
`/efs/bluetooth/bt_addr`), BlueZ 5.85 and blueman; pairing (SSP), LE,
A2DP from a phone to the speakers, AVRCP. Not possible: the headset profile
(HFP/HSP) — the firmware has no SCO transfer ring and sends call audio to the
ABOX DSP, whose Bluetooth side is not ported.

- `drivers/misc/samsung/scsc_bt/`: Samsung's BT service (`scsc_bt_module.c`)
  and its shared-memory H4 transport (`scsc_shm.c`: BSMHCP transfer rings for
  commands, events and ACL data, ACL credits as synthesized
  Number-Of-Completed-Packets events) from the downstream kernel, without ANT,
  the `/dev/scsc_h4_0` character device and ABOX audio. `scsc_bluez.c` is
  ours: an `hci_dev` whose open starts the BT service on the WLBT core, a
  kthread reads the H4 stream (several packets per read, packets split
  between reads — mainline's `h4_recv_buf()` needs an `hci_uart`) and send
  writes H4. The firmware prints `BT_STATUS: bt_start [... WLAN=1]` and sends a
  Command Complete for opcode 0 at start (the HCI core logs "unexpected event
  for opcode 0x0000"; harmless).
- `hci0` is registered by `echo 1 > /sys/module/scsc_bt/parameters/enable`
  (`t510-firmware` does it once `/vendor` and `/efs` are mounted): the HCI
  core powers a new controller on at once, and a controller whose first power
  on failed never reaches bluetoothd.
- Configuration `/vendor/etc/wifi/mx140_bt.hcf` (136 bytes, flat layout like
  Wi-Fi's).
- Pitfalls:
  - Kernel threads keep the initramfs root after busybox `switch_root` (it
    moves the real root over `/` and chroots only itself). The HCI core powers
    on from a work, so `mx140_request_file()` found neither the configuration
    nor the address (-ENOENT) and the firmware failed at start; it now opens
    files from PID 1's root (patch 0042). Wi-Fi never saw this: NetworkManager
    starts it from a process.
  - SCSC auto-recovery is off: after a firmware failure Bluetooth (and Wi-Fi)
    come back only with a reboot.
  - `mmiowb()` is gone from the kernel; `wmb()` before the doorbell.

## Sound: ABOX and speakers

- **Driver** — ABOX from the 4.4 kernel (`sound/soc/samsung/abox/`), ported to
  ASoC in 7.3 (codec/platform → component, `tools/asoc-platform-to-component.py`);
  what mainline lacks (wakelock, smc, PMU, iovmm, pm_qos…) is stubbed in
  `abox_compat.h` and `compat/`. The DSP firmware `calliope_sram.bin`/
  `calliope_dram.bin` is read from `/lib/firmware` at the very start of probe,
  before the IOMMU and the hardware: if it is not there yet, the probe is
  deferred, and `t510-firmware` repeats it after copying the files from the
  VENDOR partition (`/vendor/firmware`). Synchronously, not asynchronously:
  otherwise `abox_enable()` ran in the middle of probe.
- **Clocks** — CMU_DISPAUD (`clk-exynos7885.c`, PLL1431x with K at +0xc).
- **SysMMU** v7.2: the DSP goes through page table 1 (`samsung,sysmmu-pt-id1`,
  base also at 0x1020); the default IOMMU domain is passthrough, the 12 MB
  firmware area comes from CMA.
- **Power**: on Android the DISPAUD domain driver turns ABOX off
  (`abox_disable_callback()`); mainline has nothing like it — runtime suspend
  only cleared a flag, and every resume ran `abox_enable()` again over the
  running DSP: failsafe and random hangs when PipeWire started. ABOX stays on
  (`pm_runtime_forbid`), with the lowest DSP CPU frequency when idle.
  `snd_soc_abox.enable=0` on the command line leaves ABOX off.
- **Controls**: prefix "ABOX" (`sound-name-prefix` in the DT, like codec_conf on
  4.4). The DSP components are added after the card binds (logged as
  `abox_register_component`): `PCM ext`, and, since the DSP boots with the
  firmware loaded late, also `ERAP info` and Forte Media; the speakers need
  none of them (`ERAP info Bypass On` in the `t510-audio` log is an expected
  error). Component values, rates, RDMA synchronisation, ERAP and Sound Type
  are cached, IPC goes to a running DSP only, and `abox_restore_data()` runs
  when the DSP starts.
- **RDMA buffer** — 64 KB at most: the DSP wraps the position at 64 KB; with
  128 KB aplay clicked and PipeWire restarted the stream every 0.34 s.
- **Card** `gta3xl.c` (`samsung,gta3xlwifi-sound`): DPCM, front end RDMA0
  (`hw:0,0`) → back end UAIF3 (I2S, ABOX is master) → two TFA9896 (`tfa989x`,
  0x96 added; i2c_3: 0x34 right, 0x35 left, `SpkR`/`SpkL Amp Input`).
  `t510-audio.service` sets the route SPUS OUT0 → SIFS1 → UAIF SPK3.
  Capture: front end WDMA1 (`hw:0,1`; front ends come first, their link
  index is the PCM number) ← back end UAIF0 (I2S, ABOX is master) ← COD3035X;
  ABOX route UAIF0 → NSRC0 → WDMA1. Board widgets: built-in mic on IN1L,
  headset mic on IN3L, headphone on HPOUTLN; MIC1/MIC2 on bias 1, MIC3 on
  bias 2, as in the downstream DT.
- **Codec** COD3035X (`sound/soc/codecs/cod3035x.c`), ported from 4.4: the
  codec block of the S2MPU08 PMIC, digital part SPEEDY device 3, analog part
  device 7 (DNC/delay registers of the headphone path), both I2C clients of
  the SPEEDY driver. Controls keep their downstream names, so Android's
  mixer paths still apply. ABOX gives it MCLK (`abox_enable_mclk()`: UAIF2
  CTRL0); with ABOX never suspended and LDO36/LDO37 always on the codec
  stays powered — no runtime PM or cache restore. The mic biases are DAPM
  supplies (`MICBIAS1`/`MICBIAS2`). PMIC register 0x59 bit 7 marks the
  Lassen A02 revision (this tablet: 2). The downstream write of 0x7D is
  dropped (outside the register map, so it never reached the codec).
- **Headset jack** (own code after the vendor's state machine): the codec
  interrupt comes through the PMIC's TOP block (`interrupts-extended =
  <&pmic 1>`). On an "AP check" the driver measures the ground contact on
  ADC 7 (0x85 = 0xC0 while measuring): below 15 a plug, up to 120 a plug half
  way in (again after 1 s), up to 3280 water (the codec polls until it is
  dry), above that nothing (made sure over three readings). With a plug in,
  the mic contact on ADC 3 above 1404 means a headset (0x94 = 0x30, the
  headset mic boost gets a reset), otherwise headphones (0x94 = 0x20).
  Buttons read the mic contact: 0–376 play/pause, 377–447 voice command,
  448–627 volume up, 628–1161 volume down (`KEY_*` on BTN_0..3). The card
  makes the "Headset Jack" control and the input device "SM-T510 Headset
  Jack" (SW_HEADPHONE_INSERT / SW_MICROPHONE_INSERT and the keys);
  `t510-audio` switches the output and the mic on it. The values come from
  the vendor DT; `dmesg` shows "jack in: headset (mic contact N)" and "jack
  out". Not used: the headphone impedance measurement (the vendor's
  `jack-imp-tuning`), the mic mute during a button press.
- **PipeWire**: WirePlumber 0.5 does not read `main.lua.d` — the rule "no
  automatic card setup" is in `/etc/wireplumber/wireplumber.conf.d/51-t510.conf`,
  otherwise WirePlumber tries every format (the DSP firmware crashes) and makes
  its own sink the default. The output is the fixed node `t510-output` (`hw:0,0`).

## Cameras: receivers, sensors, the focus motor

- **Receivers** — two CSIS v5.1 (`exynos7885-csis`, patch 0051) write what
  they receive straight to memory with their own DMA: raw Bayer, RAW10 in
  16 bit words, for libcamera's simple pipeline and software ISP. CSIS0
  takes the front S5K5E9 (2 lanes), CSIS1 the rear S5K4HA (4 lanes).
- **Memory** — the buffers are vb2 dma-contig without an IOMMU, so each is
  one piece of CMA: a frame of the full readout, 3264×2448×2 = 15.2 MiB at
  the back, 2592×1944×2 = 9.6 MiB at the front. Until #102 the receiver
  also took a scratch frame of the same size at every stream start, for
  frames that came while no buffer was queued: with CMA fragmented that
  allocation failed (ENOMEM at the first QBUF, and a page allocator
  warning for an order above the largest). Since #103 such a frame goes
  into the buffer the DMA is writing: that buffer stays with the DMA, its
  frame is dropped, and it is given back with the next frame once another
  buffer has been queued. The DMA's address is changed only in the frame
  start interrupt, as before (all 8 address slots hold the same one).
- **CMA** — 256 MB (`CMA_SIZE_MBYTES`). Its users: the display's GEM DMA
  buffers (scanout, 8.8 MiB a 1200×1920 frame), the CMA dma-heap
  (libcamera's output buffers), the ABOX firmware area (12 MB) and the
  camera buffers above; Panfrost's buffers are shmem without
  `__GFP_MOVABLE`, never in CMA. `CmaFree` in `/proc/meminfo` counts only
  free pages: movable pages (user memory, page cache) fill CMA when other
  memory is short and `cma_alloc` migrates them out, so a low `CmaFree` in
  the session (2–7 MB) is not by itself memory taken (87 MB when idle on
  #102). The one failure seen (#102, the scratch frame, 3902 pages):
  24945 of 65536 pages were not allocated (158 MB were, 61 MB of it the
  camera's four buffers), in 13 pieces, the largest 9154 pages; every
  aligned window that fitted failed with EBUSY, a page in it could not be
  migrated. Which pages, and who holds the rest, needs root:
  `/sys/kernel/debug/dma_buf/bufinfo` (every dma-buf, its size and
  exporter), `/sys/kernel/debug/dri/*/framebuffer`, `/proc/pagetypeinfo`.
- **Power** — the sensors are on runtime PM, powered from the stream's
  start until 1 s after it stops. The rear module's focus motor, a DW9808
  with the DW9807's registers (`dw9807` on I2C 8), has `cam_afvdd` (2.8 V)
  and `cam_vddio` (1.8 V, its bus pull-ups); its bus works only while the
  sensor is powered, so the S5K4HA driver holds the lens (runtime PM, the
  device behind `lens-focus`) while the sensor is powered. Since #103 an
  open lens subdev no longer powers it: PipeWire and WirePlumber keep
  `/dev/v4l-subdev*` open for good, and until #102 that kept the motor,
  `cam_afvdd` and `cam_vddio` on with the camera closed (runtime usage 2,
  one per process). A focus set while it is off is written when it is
  powered; going off, it ramps the lens to 0 in steps of 16 codes
  (libcamera parks it at 0 when the camera stops). `cam_vddio`'s other
  users are the two sensors, so it is off with all three.

## Session: rotation, battery, SSH, hangs

- **Rotation** (history: Xfce, to 0.15.0; GNOME turns the screen live by
  mutter, by the extension's button or Auto Rotate, and `speaker-sides`
  swaps the speakers with it) — `t510-rotate` knew 4 orientations (`portrait`,
  `landscape-cw`, `portrait-inverted`, `landscape-ccw`); the panel has
  "Rotate by sensor" (`t510-rotate auto`: the way the tablet is held) and
  "Rotate" buttons (`t510-rotate next`, +90° clockwise). Every
  rotation restarts the X session (fbdev rotates only at start), ~7 s.
- **Accelerometer** ST LIS2DS12 (`st_accel`, IIO `iio:device0`) on USI2 HSI2C1
  (0x13990000; USI v1 `exynos8895-usi` in I2C1 mode through sysreg PERI
  +0x2008, HSI2C with 8895 timings). Axes: portrait — gravity along −x, upside
  down +x, on the right side −y (`landscape-ccw`). `t510-rotate auto` takes
  any of the four from the sensor (lying flat: no change), `portrait` and
  `landscape` pick only the side, upside down selects `portrait-inverted`, `t510-rotate status` prints the position.
  From build #98 the device tree gives the sensor's `mount-matrix`
  (`0 -1 0; 1 0 0; 0 0 1`, from these axes), which iio-sensor-proxy (GNOME's
  automatic rotation) applies; the raw values `t510-rotate` reads stay as
  they are. A
  rotation hint icon for the tray (`t510-rotate-hint`) exists but is off; its
  autostart file is in `/usr/share/t510/`.
- **Applications hanging for minutes** — PipeWire crashed in a loop: the
  fixed nodes in `/etc/pipewire/pipewire.conf.d/t510-audio*.conf` point at
  `hw:0,0`/`hw:0,9` of ABOX, and when there is no card the portal
  (`xdg-desktop-portal`) got stuck on PipeWire at session start, and every GTK
  application call waited for a 25 s timeout. The nodes now have
  `flags = [ nofail ]` (also in the `t510-rotate` template).
- **Stuck Onboard keys** — when its event queue overflows (the IRQ thread is
  late) the FTS controller loses events, releases included; a finger "hung"
  and X repeated the key. The driver now releases all contacts on the
  `QUEUE_FULL`/ESD status and when reading the queue fails (as downstream does).
- **Login and lock** (history: Xfce, to 0.15.0; now GDM and GNOME Shell's
  lock screen) — LightDM without autologin, `greeter-hide-users=false`;
  the on-screen keyboard of the login screen is in the accessibility menu
  (`/etc/lightdm/lightdm-gtk-greeter.conf.d/50-t510.conf`, `onboard --xid`,
  full width, bottom 30 % of the screen). The login screen runs with
  `GDK_SCALE=2` (`greeter-session=t510-gtk-greeter`,
  `/usr/share/xgreeters/t510-gtk-greeter.desktop`): `xft-dpi` alone enlarges
  the font while the login window and buttons stay small. Locking is
  `light-locker` (through the LightDM login screen): the power key
  (`t510-powerkey`) and `xfce4-session /general/LockCommand` call
  `light-locker-command -l`; on inactivity `xfce4-power-manager` blanks the
  screen (5 min on battery, 10 on mains). xfce4-screensaver is hidden from
  autostart: its lock window with the embedded keyboard is wider than the
  portrait screen. Rotation restarts the session — `t510-rotate` writes a
  one-time autologin (`60-t510-rotate-autologin.conf`), and
  `t510-display-setup` removes it.
- **VPN** — TUN, WireGuard, policy routing and nftables (iptables-nft) are in
  the kernel; VPN apps that need TUN work.
- (Xfce, to 0.15.0; GNOME has Bluetooth in its quick settings and Settings)
  The Bluetooth applet (blueman) was the pairing agent and the tray icon;
  0.7.0–0.9.0 hid it (without an adapter it crashed). At the login screen
  the greeter's PipeWire (user `lightdm`) holds the Bluetooth audio
  endpoints: a phone connected there plays to the tablet only after it is
  connected again from the session.
- (Xfce, to 0.15.0) `ayatana-indicator-application` was hidden from autostart
  (`/etc/xdg/xdg-xfce/autostart`, `Hidden=true`): it takes
  `org.kde.StatusNotifierWatcher` but shows icons only through the Indicators
  plugin, which is not on the panel — the network icon (nm-applet) disappeared
  from the tray when the service started before the panel.

## How it boots

S-Boot loads from `boot.img` not the kernel but our S-Boot shim
(`sboot-shim/`, written from its [SPEC.md](sboot-shim/SPEC.md); `make-boot.sh`
builds one for each boot image): a small position-independent arm64 program
that ignores S-Boot's DTB and command line, copies `Image` to `0xA0000000`
and starts it with its own DTB. S-Boot always puts the ramdisk at
`0x89000000`; its end goes into the DTB with the exact size.

What the shim does, in this order:
- `FB_MARK=1 make-boot.sh` — a green bar at the top of the screen: the shim
  got control. A red bar means it could not go on (S-Boot put it where the
  kernel goes, or the Image in it is broken) and waits there;
- S-Boot's charging mode carried over (below): `/chosen/bootargs` of S-Boot's
  DTB (x0), read with the kernel tree's libfdt after checking the pointer;
- INFORM2/INFORM3 set to "normal reboot" (did not help to get out of
  RECOVERY, see below, but does no harm);
- `Image` copied to `0xA0000000` (S-Boot's ECT at `0x90000000` stays), its
  exact length;
- the kernel and the DTB cleaned to the Point of Coherency, the instruction
  cache invalidated, interrupts masked, the MMU and D-cache turned off if
  they are on (never seen), and the kernel entered with x0 = our DTB, at the
  exception level S-Boot left.

The build (`sboot-shim/Makefile`) writes `/chosen` with `fdtput`, checks the
Image header and that the kernel's window misses the reserved regions and the
ramdisk (`layout.py`), and checks the payload it made (`verify.py`): our DTB
and the Image in it byte for byte, `/chosen`, no absolute relocations, no
FP/SIMD registers. `make -C mainline/sboot-shim test KERNEL_SRC=… O=…` tries
the charging decision on the PC with device trees made by dtc.

Before 1.0.0 the boot images carried minimal_sboot_wrapper with our patch.
Its repository states no licence, so 1.0.0 replaced it with this shim,
written from the specification only (clean room), not from its code.

### The charging screen

When a charger turns the tablet on, S-Boot shows its battery icon (no
number: that is S-Boot's own, and it stays while the battery is too low to
start a kernel) and then starts the kernel in its charging mode: the command
line in its DTB says `androidboot.mode=charger`. Samsung's own kernel then
showed the charging animation; ours started the system, so a charger turned
the tablet on by itself. The shim looks for `androidboot.mode=charger`
in S-Boot's DTB and turns `t510.boot=normal` of our command line into
`t510.boot=charge` (same length, the DTB needs no other change), and
`initramfs/init` runs `t510-charger` (`tools/charger.c`, static, built by
`make-boot.sh` with its text in the image's Adwaita Sans, rasterised at
build time by `tools/charger-font.c`) before it touches the eMMC. It has the
look of the Galaxy A13 port's charging screen: a glass orb that fills with
the charge and stays level with the ground (the accelerometer), the charge
in per cent and the state below it; the screen fades out after 10 s and
comes back with the power key, a volume key or a lift. The power key held
for 1.5 s restarts the tablet into the system; unplugging the charger
powers it off after 1.5 s and the message. `T510CH_SIM=script` runs it on
the PC on a virtual clock and writes PNG frames (the comment at its top).

The system never starts from the charging mode: the init restarts the
tablet (`reboot -f`) when the screen returns, and the shim's INFORM2 (below)
makes S-Boot take that as a reboot, so the system starts as after any
restart, Samsung's warning and all (Samsung's own charging mode also only
ever restarts). Until 103.2 the init went on with the boot from the
charging mode; on 12-15 (build #103, after a shutdown on a charger, the
first warm "reboot charge" into the system) that froze hard about 1 s into
systemd, with no panic and no message, at the point where the ACPM DVFS
plugin gets attached late (its firmware is on the root, and the bind that
attaches it came after the switch). Two key resets later the tablet looped
in S-Boot with all our images until a power-off from Samsung's recovery;
what state survived those resets is not known (no log of the loop). Since
103.2 the init logs the PMU's reset status at every start
(`journalctl -k -g RST_STAT`), to tell later which kind of reset came
before a boot.

A shutdown with a charger in did the same: the PMIC powered the tablet back
on and the system came up again. S-Boot decides between a reboot and its
charging mode by INFORM2 (`0x11C80808`): `SEC_POWER_RESET` (`0x12345678`,
which the shim sets on every boot) is a reboot. Samsung's kernel, told to
power off on a charger, clears it and resets instead. Here
`/usr/lib/systemd/system-shutdown/t510-charging` restarts with
`reboot(2)` and the argument `charge` when the charger is online, and the PMU
driver clears INFORM2 for that argument (patch 0053).

## Building and flashing

```bash
mainline/build-kernel.sh                          # Linux 7.3 + patches/ → Image and DTB
mainline/make-boot.sh initramfs                   # → mainline/out/boot-mainline.img
heimdall flash --BOOT mainline/out/boot-mainline.img   # in Download mode
```

Our kernel changes are `patches/0001…`, on top of the Linux 7.3 tag; after
changing the tree, `mainline/export-patches.sh` writes them out again. The
toolchain is the system's `aarch64-linux-gnu-gcc`.

## The configuration: allnoconfig and the kernel's defaults

The configuration is `allnoconfig` plus `configs/t510.fragment`: every
option is off unless the fragment names it, the ones the kernel turns on by
default included. Up to build #95 that left out, unnoticed, things the
tablet needs (the fragment has them from #96 on):

- **Errata of the cores.** cpu0–5 are Cortex-A53 r0p4, cpu6–7 Cortex-A73
  r0p2 (`/proc/cpuinfo`). `ARM64_ERRATUM_843419`: an A53 up to r0p4 can
  use a wrong address after an ADRP in the last bytes of a page; the kernel
  is linked with `--fix-cortex-a53-843419`. `ARM64_ERRATUM_858921`: an A73
  can return a wrong arch timer count while its low 32 bits roll over
  (every 165 s at 26 MHz), off by one such period; the kernel then reads
  the counter twice. Here the arch timer is the clocksource and
  `sched_clock`, so a wrong read is a jump in time; Samsung's 4.4 kernel
  kept time on the MCT and gave userspace no counter. With the workaround
  the kernel takes the counter out of the vDSO: `clock_gettime()` is a
  system call on every core.
- `COMPACTION` (higher-order allocations after days of uptime with 2 GB),
  `MQ_IOSCHED_DEADLINE` (there was no I/O scheduler at all: `none` for the
  eMMC, the card and USB disks), `SLAB_MERGE_DEFAULT`,
  `BPF_UNPRIV_DEFAULT_OFF` (Spectre v2 stays unmitigated on the A73: S-Boot's
  EL3 has no call for it).

Build #97 adds `SCHED_MC` (a domain per cluster under the one over all 8
cores) and `STACKPROTECTOR_STRONG`. Still off: `BLK_DEV_WRITE_MOUNTED`
(hence `t510-resize-rootfs`).

Build #98 adds energy-aware scheduling, utilization clamping and the LSMs
of Ubuntu's kernels:

- `ENERGY_MODEL`, `UCLAMP_TASK`, `UCLAMP_TASK_GROUP` (cgroup v2
  `cpu.uclamp.min`/`max`; schedutil stays the governor). EAS starts when the
  clusters differ in capacity (`capacity-dmips-mhz`, 1024 for the A73, 485
  for the A53) and cpufreq-dt registers an energy model from each CPU's
  `dynamic-power-coefficient` and the OPPs' `opp-microvolt`
  (P = C · V² · f). Neither number is measured on the 7904: ACPM picks the
  voltages at run time and Samsung's 4.4 kernel scheduled with HMP, without
  an energy table. The coefficients are the ones published for the same
  cores in the Kirin 960 (Hi3660: A53 110, A73 550); the voltages are a
  straight line per cluster between ends typical of 14 nm parts (A53
  650–1050 mV over 449–1690 MHz, A73 700–969 mV over 936–1768 MHz), on
  the PMIC's 6.25 mV steps. The voltages feed only the energy model: no
  regulator is named, ACPM still sets the real ones. The ratio between the
  clusters is what EAS uses, and it gives the expected picture (an A73 at
  its lowest OPP costs about what an A53 at its highest does, for a little
  more capacity). The real voltages per OPP can be read from the PMIC's
  BUCK2 (A73) and BUCK3 (A53) while each OPP is pinned, which would replace
  the line. `sysctl kernel.sched_energy_aware=0` turns EAS off at run time.
- `SECURITY_APPARMOR`, `SECURITY_LANDLOCK`, `SECURITY_YAMA` with
  `LSM="landlock,yama,apparmor"`, and `AUDIT` (AppArmor's messages):
  Ubuntu's profiles in `/etc/apparmor.d` load at boot, bubblewrap, snaps
  and browsers get the confinement they expect. The upstream kernel has
  no `kernel.apparmor_restrict_unprivileged_userns` (an Ubuntu patch), so
  unprivileged user namespaces stay as they were.

To see what a new kernel line turns on by default that the fragment does not
ask for (run in the kernel tree; neither touches its `.config`):

```bash
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KCONFIG_CONFIG=/tmp/no.config allnoconfig KCONFIG_ALLCONFIG=../../mainline/configs/t510.fragment
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KCONFIG_CONFIG=/tmp/def.config alldefconfig KCONFIG_ALLCONFIG=../../mainline/configs/t510.fragment
LC_ALL=C comm -13 <(grep ^CONFIG /tmp/no.config | LC_ALL=C sort) <(grep ^CONFIG /tmp/def.config | LC_ALL=C sort)
```

## Debugging without USB

- Screen: simplefb on top of the bootloader's buffer (`0xEC000000`, 1200×1920,
  stride 4800), font TER16x32. `PANIC=0 mainline/make-boot.sh` — a panic
  stays on screen (by default, since build #97, the tablet restarts 10 s
  after one and ramoops keeps the log); the test init
  (`initramfs-phase0/init`) does not reboot.
- ramoops: the same area as on the 4.4 kernel (`0x91500000`, 0x8000: record
  0x4000 + 0x4000). The mainline console lies where 4.4 expects pmsg, so after
  going back to 4.4 it shows as `pmsg-ramoops-0` (systemd-pstore moves it to
  `/var/lib/systemd/pstore`). The mainline buffer survives Download mode (4.4
  prints `found existing buffer, size 16372`) but does not appear in
  `/sys/fs/pstore` — not worked out yet; the screen is the main channel.

## Pitfalls

- **Do not put mainline into RECOVERY**: after `reboot recovery` S-Boot booted
  recovery after every reset (boot loop), and resetting INFORM3 in the boot
  wrapper did not help. Cured by flashing the stock recovery and "Reboot system now"
  in it. `param` holds only a boot log then (`N,`/`R,` around `0x700E90`).
  Since 0.15.0 RECOVERY does hold a kernel of ours, the spare, started with
  Volume Up + Power and never with `reboot recovery`
  ([docs/maintenance.md](../docs/maintenance.md), "The spare kernel in
  RECOVERY"). S-Boot's env in `param` (at `0x701000`, magic `0xcafe0003`)
  has the log of starts as a ring at `+0xb00` (`N,`/`R,`, a NUL where the
  next goes), and its word at `+0x200` is 4 in the factory copy of the env
  (`adv-env.img`, recovery once after flashing) and 0 in the live one:
  read only, never written.
- `systemctl reboot recovery` does not work, use `--reboot-argument=`.
- A background command in an ssh session dies with it — use `systemd-run`.
- The eMMC shows up ~0.3 s after init starts — wait for `/dev/mmcblk0p33`.
- eMMC: HS400 since #101 (tuned in HS200, then 200 MHz DDR on 8 bits), with
  the downstream DT's values: HS400 timing `<0 2>`, read strobe delay `0x60`,
  write CRC timer `0x13`/`0x15` and FIFO clock delay 2 (two optional
  properties of our `dw_mmc-exynos` patch; without them the values the
  bootloader left stay). Stock also used enhanced strobe and CMDQ: dw_mmc has
  neither. Until #100: HS200. Each boot logs `mmc0: unexpected status
  0x800900 after switch` once, at the step from HS200 back to HS (52 MHz)
  on the way to HS400: the card's status after that switch has bit 23,
  COM_CRC_ERROR (a command before it reached the card with a bad CRC, as
  the timing changed), in the transfer state and without SWITCH_ERROR. The
  core only warns, and the switch to HS400 that follows succeeds.
- In 7.3 `/dev/fb0` is a separate option, `CONFIG_FB_DEVICE` (Xorg fbdev does
  not start without it).
- `CONFIG_DEVMEM` is on for debugging (devmem in the bring-up init,
  `tools/acpm-probe.py`, `tools/dsi-cmd.py`); since build #97 with
  `STRICT_DEVMEM`: registers and the APM SRAM can be read, system RAM not.
- A failed device lock can hang `reboot.target` (seen after a driver oops in
  a deferred probe): a forced reset (power + volume down, 7–10 s) gets out.
