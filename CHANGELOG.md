# Changes

The versions before publication were put together afterwards from the stages
of development. Every kernel build is listed under its stage, the ones that
did not boot or hung included, so the way there shows; the build number is
the kernel build counter (`uname -v`, `#N`). It counts every compile: a few
builds left no record of what they changed and are marked so.

Versions are x.y.z: x a very large update (a new Ubuntu base, a reinstall),
y a large feature update, z security and bug fixes
([docs/maintenance.md](docs/maintenance.md)).

## 1.0.4 — the app grid whole again, the home handle answers every tap

Comes as an update, by itself on the charger or with `sudo apt
full-upgrade`; the image stays that of 1.0.0. The kernel stays build #121.
The tablet's interface changes with the next restart.

### Apps

- The app grid no longer shows a cut fourth row after the tablet was
  turned: icons that had moved to the next page stayed drawn where they
  were. The same happened after a change of the text size.

### The home handle (the bar at the bottom)

- A tap counts also when the finger slips a little (up to 4 mm, within half
  a second): from 1.5 mm up or 2 mm sideways it did nothing.
- A tap while the overview is closing opens it again; it was lost.
- The handle lights up only for a touch on it or a swipe from the bottom
  edge, no longer for every touch in the overview, a swipe with three
  fingers, or a tap on the edge beside it, which does nothing.

### Updates

- After this version there will be two branches of updates: stable, which
  every tablet stays on by itself, and experimental, for those who want to
  try new functions early. Nothing changes unless you choose it (README.md,
  "Updates").

## 1.0.3 — no more freezes on the shared bus, the locked screen goes dark, deep sleep (build #121)

Comes as an update, by itself on the charger or with `sudo apt
full-upgrade`; the image stays that of 1.0.0. The kernel is new (build
#121): it starts with the next restart, and the kernel before it stays in
RECOVERY as the spare. The lock screen and the overview change with that
restart too.

### Freezes

- The tablet no longer freezes when the kernel and the power firmware use
  the PMIC's bus at the same moment (a clock read while the processor
  changes its speed, for one). Found and fixed by Expatrocious (pull
  request #1): the firmware now does all transfers on that bus (patch
  0082), and the clocks of the ADC, which it reads too, stay on (0083).
  On the owner's tablet a development kernel froze within 5 seconds of
  such reads; with the two patches it did 24,605 of them in a minute.

### Battery and sleep

- Deep sleep: asleep, the tablet now takes the whole chip's clocks down, not
  only the processor's cores, slows the memory's and the other buses and
  stops the display controller and its link (patches 0084-0123). Measured on
  the owner's tablet with development kernels, Wi-Fi and Bluetooth off: 10
  hours at 22.7 mA, where the sleep of 1.0.2 took about 114 mA. With Wi-Fi
  connected, 20 minutes at about 54 mA; no whole night has been measured so.
- It goes to sleep 15 seconds after the screen went off, on battery, in place
  of 5 minutes after the last touch, and by itself: the new service
  `t510-sleepd` (t510-support). Wi-Fi stays connected; after a wake by a
  message or a timer the tablet goes back to sleep within seconds and leaves
  the screen dark. Sound, a Bluetooth headset playing, an app that asks for
  it, an ssh connection in use and the charger keep it awake. The power key
  lights the screen at once.
- Settings: `/etc/default/t510-sleepd` (`T510_SLEEP=off`: it sleeps only when
  asked; `T510_SLEEP_MODE=s2idle`: the lighter sleep); what it did:
  `journalctl -u t510-sleepd`. Until the restart into the new kernel
  the tablet sleeps as before: the lighter sleep, 5 minutes awake before each.
- A sleep waits for Bluetooth to finish turning off or on. Should one hang on
  its way in or out, the watchdog restarts the tablet by itself within a
  minute and a half: a development kernel without the two patches above hung
  3 times in about 190 deep sleeps, the one with them not once in 430.
- Clocks' alarms do not wake a sleeping tablet, as before.

### Lock screen

- After a start the locked screen really goes off, after the time set in
  Settings › Power. Until the first unlock it only turned black: the panel
  stayed lit, the tablet did not sleep, and the battery ran down; the same
  after the charger's cable or the power key.
- A locked screen lit by nobody (the charger's cable, a notification) goes
  dark after 15 s, one that was used 45 s after the last touch or key at the
  latest, also while an app keeps the session awake; not during
  an alarm or face unlock.
- The screen stays off when the power key is pressed with a finger on the
  glass (a swipe not yet over, the hand that holds the tablet). It came on
  again at once, by the finger's next move, and stayed lit for 40 s.

### Overview

- The overview no longer stays half open and deaf to swipes and the power
  key: after a swipe home during which a window opened, and after a swipe
  down begun while the overview was still moving.
- A window or an app's icon being dragged goes back to its place when a
  system dialog or the lock comes over it; touches and keys go on working.

### Packages

- `t510-kernel` `7.3.0+121`; `t510-support`, `t510-desktop`, `t510-shell`,
  `t510-battery`, `t510-updates` and `t510-face` `1.0.3`. The other packages
  stay those of 1.0.2.

Builds: #105–#119 (development: deep sleep, the freezes), #120 (1.0.2's
kernel with patches 0082 and 0083, never run on a tablet), #121 (patches
0082–0123 and `CONFIG_UNIX_DIAG`; tested on the owner's tablet as
`7.3.0+121~rc1`).

## 1.0.2 — no black squares, a lighter sleep, a smoother unlock (build #104)

Comes as an update, by itself on the charger or with `sudo apt
full-upgrade`; the image stays that of 1.0.0. The kernel is new (build
#104): it starts with the next restart, and the kernel before it stays in
RECOVERY as the spare. The new graphics, lock screen and kernel all take
effect with that restart.

### Graphics

- Mesa `26.2.4-1ubuntu1~26.04.1+t510.4`: no more black squares along the
  right and bottom edge of app windows (Ptyxis or Calculator maximized in
  portrait, for one), and no GPU fault in the kernel log with them. The
  GPU now draws app windows in 16x16 compressed blocks (AFBC) in place of
  32x8 ones, which the Mali-G71 cannot draw whole when a window's width
  ends inside such a block. Installed on the owner's tablet on 12-17: no
  squares, no GPU faults.

### Battery and sleep

- With the screen off, the screen is really off: the panel goes to sleep
  (it stayed on, showing black) and the display controller no longer reads
  the picture from memory 60 times a second. The touchscreen is powered off
  while the tablet sleeps and set up again when it wakes.
- Bluetooth goes off while the tablet sleeps when no device is connected,
  and on again when it wakes; a connected device (headphones, a keyboard)
  keeps it on.
- Measured on the owner's tablet: one night's sleep of 19.3 hours took
  the battery from 70 % to 33 %, about 115 mA or 1.9 % an hour (before:
  about 230 mA, as much as awake with the screen off); awake with the
  screen off about 160 mA (before: about 233 mA).

### Lock screen

- Unlocking no longer stutters: the face unlock's light and the lock
  screen's motion (the swipe, the PIN pad sliding away, GNOME's unlock) no
  longer run in the same frames. The light comes once the motion is done
  and goes once the screen is still.
- A new light for face unlock in the dark: in place of a glowing band along
  the screen's edges, the PIN pad's page turns a soft warm white (its text
  dark) and grows brighter, with the backlight, until the camera finds the
  face, and holds there; at the end it fades out slowly and evenly.
- Face unlock no longer has the light test (a band of light running along
  the edge, whose reflection told a face from a photo; off since 1.0.0):
  the small turn of the head is the check that the face is alive.
- The swipe on the lock screen works again in two cases where it did
  nothing until the next login: the tablet locked with the power key right
  after the right PIN, and an unlock whose last step was lost (seen after
  an idle lock and a sleep).

### Packages

- The camera's packages (our libcamera, its GStreamer and PipeWire
  plugins) are now required by `t510-desktop`, which brings the camera
  app, and no longer by `t510-support`. Nothing is installed or removed by
  this.
- `t510-kernel` `7.3.0+104`; `t510-support`, `t510-desktop`, `t510-shell`,
  `t510-battery`, `t510-updates` and `t510-face` `1.0.2`. The other packages
  stay those of 1.0.1.

Builds: #104 (patches 0079–0081: the panel asleep while the screen is
blanked, no scan-out DMA while the display is off, the touchscreen off in
system sleep; tested on the owner's tablet as `7.3.0+104~sleep1`).

## 1.0.1 — the GPU's own shader derivatives

Comes as an update, by itself on the charger or with `sudo apt
full-upgrade`; the kernel and the image stay those of 1.0.0. Apps look
the same as on 1.0.0: what changed is how the GPU computes the edges of
text, rounded corners and shadows.

### Graphics

- Mesa `26.2.4-1ubuntu1~26.04.1+t510.3`: shader derivatives come from the
  Mali-G71's own instructions, DELTA (the fine derivative) and DAVG (the
  coarse one, the average over the 2x2 quad), in place of the extra
  shader code that evaluated each value again for the neighbouring pixel.
  A value built in a loop or a divergent branch now has its derivative
  too (it was 0), and shaders are shorter. The instructions' encoding is
  Erik Faye-Lund's Mesa commit 560899f1, carried as his patch.
  (`+t510.2` was never built.) Installed on the owner's tablet on 12-16:
  GTK's GL renderer draws what cairo draws (mean difference 0.16–0.22 of
  255) and no new GPU faults.

## 1.0.0 — GNOME in place of Xfce (build #103)

For tablets coming from 0.13.0, in short:

- **The desktop is GNOME** on Wayland with GDM, with the tablet's own
  interface (the Galaxy A13 phone port's, set up for a 10" screen) in
  place of Xfce with LightDM and Onboard.
- **It comes with the update**: `sudo apt update && sudo apt
  full-upgrade`, then t510-support installs GNOME (the package
  t510-desktop, with the keyboard's words and face unlock) in the
  background, which needs the network for a while (about 115 packages,
  66 MB to download, 285 MB on disk). GNOME starts at the next
  restart once that is done: `systemctl status t510-desktop-install`
  shows how far it is. Xfce stays installed, without the tablet's
  settings for it, and can be removed with apt.
- **Updates install by themselves** on the charger from now on (ours and
  Ubuntu's security updates), with a way back (`sudo a13-updates`).
- **New:** GTK and the shell draw with the GPU, camera photos at the
  sensors' full size with tap to focus, word suggestions on the on-screen
  keyboard, face unlock, the headset jack, both microphones, a spare
  kernel for a kernel that does not start, faster eMMC and microSD.
- **New installs** start from a new system image (GNOME, GNOME Web as the
  browser, no Google Chrome); `install.sh` downloads it.

The 0.14.x and 0.15.0 versions were test builds on the owner's tablet
and were never published; everything they brought is below.

### The desktop

- GNOME Shell on Wayland with GDM, with the interface of the Galaxy A13
  port on top of it (the extension a13-phone@a13, the tablet's copy):
  swipes along the edges, a lock screen with a clock and a PIN pad, the
  quick settings, the power key (a short press locks and turns the
  screen off, held for a second it opens the power menu: Power Off,
  Restart, Log Out), ordinary windows with maximize and close (a double
  tap on a header maximizes). Everything is at scale 5/3 (720 x 1152
  points in portrait), the text a bit larger than GNOME's (1.4),
  changed with the slider in the quick settings. The screen goes off
  after 3 minutes; on battery the tablet sleeps after 5.
- An app's window opens maximized, filling the screen below the top bar;
  dialogs keep their size, and a window un-maximized by hand stays so.
  A window comes loose from its tile or maximized state after ~6 mm.
  Closing an app's window is immediate, without GNOME's fade and zoom;
  closing the last one leaves the desktop, not the overview.
- The screen turns by a button that shows in the corner when the tablet
  is turned; the quick settings' Rotate tile makes it follow the tablet
  by itself. No app turns the screen on its own.
- Several screens, as on the phone: the swipe along the bottom edge
  slides to the neighbouring screen under the finger, an empty one
  always waits at the end; windows move between screens in the overview.
- The top bar: the clock with the date, a dot for each app with unread
  notifications, the processor's temperature and load; a tap on them
  opens the stats panel (temperatures, memory, each core's load, the
  GPU's load, frequency and temperature, and the apps using it).
- The lock screen has its own moving backgrounds, Mist and Ripples, or
  the person's own video or picture (Settings' lock screen page, or
  `a13-wallpaper-import`); it reads its loop a frame at a time. Its
  notifications show with their text, and a tap opens one.
- The pointer is hidden while the screen is touched, and no arrow is
  left on the lock screen.
- The account's password may be a PIN of six digits or more, as on the
  phone; a password with letters works on the PIN pad through its ABC
  key. Installs in Settings and Software ask for the same PIN.
- The phone port's icons and fonts: the A13 theme (Numix Circle's round
  app icons with Adwaita's one-colour ones), Adwaita Sans, and Ubuntu's
  wallpaper, light and dark.
- The system's tools start hidden from the app grid (drivers, software
  sources, updates, Synaptic, network connections, languages, Disks,
  Disk Usage, Help...); hold an app's icon › Hide from apps to hide
  another one, and the Hidden tile at the end of the list shows them.
- Settings is our build of Ubuntu's (gnome-control-center
  50.3-0ubuntu0.3+t510.1) with the phone port's pages: the lock screen's
  background, Face and Unlock (with face unlock installed) and Battery,
  the battery's use by app (the phone port's sampler and report with the
  tablet's figures, package t510-battery). Power › Preserve Battery
  Health holds the battery between 80 and 85 %.
- The camera is GNOME Snapshot, our build of it (below); the system
  monitor is Resources, our build of Ubuntu's (1.10.2-0ubuntu3.1+t510.1),
  which knows the tablet's chip: both CPU clusters, the Mali GPU with its
  clock, temperature and the apps' GPU memory, the eMMC and the SD card.
- The terminal is Ptyxis, as on the phone. It starts login shells, so a
  new terminal shows the tablet's short report (version, battery, memory,
  disks, temperatures; `touch ~/.hushlogin` hides it). GNOME Terminal's
  place in the dash goes to it; GNOME Terminal stays installed until its
  owner removes it.
- mutter, GNOME's window manager, is our build (50.1-0ubuntu2.6+t510.2):
  Ubuntu's with the phone port's fixes for a crash when a touch started
  on a surface that went away, for menus that fit nowhere on the screen,
  and for a hidden pointer.
- Once per account, the GNOME settings that Xfce's settings daemon wrote
  while the tablet ran Xfce go back to the defaults, those only that
  still hold Xfce's value: its 32-point drag threshold, its icon theme
  (red "missing" marks in Settings), 'Sans 10', a 48-point cursor, the
  title bars' extra buttons, the middle click lowering a window, Onboard
  as the lock screen's keyboard. Xfce's camera leaves the dash.

### The on-screen keyboard

- It suggests words, as on the phone: three words over the keys while
  typing and the next word after a space, a mistyped word corrected at
  the space (backspace undoes it), in Russian and English as the layout
  is. A new package, t510-words-ru: the phone port's engine, built for
  the tablet's cores, and its word list of 200 000 Russian and 30 000
  English words (25 MB, CC BY-SA 4.0). It runs only while the keyboard
  is used (it stops after 15 idle minutes) and keeps nothing typed but
  word counts.
- In landscape it is split into two halves for the thumbs that mirror
  each other (the same width and margins, a space bar on each side);
  the square key in the gap joins them.

### Graphics

- GTK draws with the GPU, and its text shows: the tablet's Mesa is our
  build of Ubuntu's (26.2.4-1ubuntu1~26.04.1+t510.1, pinned), which
  computes shader derivatives without the lane exchange the Mali-G71
  gets wrong. With Ubuntu's, GTK4's GL renderer lost all text and
  blurred rounded corners and shadows, so since 0.6.0 GTK drew with
  cairo, on the CPU. t510-desktop depends on our Mesa and sets
  GSK_RENDERER=gl in /etc/environment (cairo again should Ubuntu's Mesa
  be installed or t510-desktop removed). Ubuntu's updates of Mesa now
  wait for our rebuild on top of them.

### Cameras

- Photos at the sensors' full size: 8 MP (3264x2448) at the back, 5 MP
  (2592x1944) at the front, made from the sensor's raw frame with less
  noise and colour speckle, hot pixels removed and a light sharpening, a
  second or two after the shutter (the shutter is free again at once).
- Tap to focus on the rear camera: a tap on the picture focuses there and
  sets the exposure by that point; a square shows where, yellow when
  sharp, red when nothing could be focused. The rear camera keeps its
  focus by itself when the scene changes.
- The viewfinder runs at a steady 30 frames a second without lag,
  upright in portrait and landscape (the frames are turned, and the
  front camera's mirrored, by a small filter of Snapshot's own); videos
  are 1280x720 VP8 in real time (there is no H.264 encoder). Snapshot's
  Russian is the phone port's; file names, Delete to the Trash and the
  modes as words come from the phone port too.
- A camera that cannot start for want of contiguous memory (CMA) tries
  again with fewer buffers and otherwise reports the error to the app;
  before, libcamera aborted the program it ran in, and through PipeWire
  took the sound down with it (libcamera 0.7.0-1ubuntu2+t510.8). The
  rear camera starts with 15 MB less CMA, and its focus motor is off
  while the camera is closed.
- Face unlock: a new package, t510-face, the phone port's a13-faced with
  the tablet's front camera (640x480, 30 frames a second), its engine
  built for the tablet's cores. Settings › Face and Unlock sets it up;
  the two models are the person's own (`a13-face-models` adds them).
  After a restart, once a day and after a few failed tries the PIN is
  needed. Stay on while I look keeps the screen on while someone looks
  at it.
- The old camera program of the Xfce session, t510-camera, is gone with
  its photo retouching model; t510-support no longer pulls in ONNX
  Runtime and GStreamer's GTK and GL sinks for it.

### Sound

- The speakers' left and right follow the screen: turned half way round
  or to the other landscape, the sound's left still comes from the left,
  without restarting the sound; headphones are never swapped. A small
  program of the session (`speaker-sides`) waits for the screen's and
  the jack's changes and does nothing in between.
- The headset jack works: headphones and headsets are detected when
  plugged in, the sound and the microphone switch to them and back, and
  a headset's buttons work (play/pause, voice command, volume).
- Both built-in microphones record: the bottom one on the left channel,
  the back one on the right. A headset's microphone replaces both. The
  microphone starts at x2 (+6 dB) for every account unless the account
  has set a level of its own.

### The hardware and the kernel

- The internal storage is faster: the eMMC runs in the mode Android uses
  (HS400; before, HS200). A microSD card runs at its UHS speed when it
  can.
- Charging follows Samsung's policy: up to 4.30 V, less current and a
  lower voltage when the battery is cool or warm, none below 0 or above
  50 °C. A USB-C charger that offers 3 A charges at 2 A instead of
  0.5 A.
- The clock can wake the tablet (`rtcwake`, or an app that sets its wake
  alarm). After a short dip of the battery's power the tablet starts
  again by itself and keeps the time, as under Android.
- The kernel has energy-aware scheduling and utilization clamping,
  AppArmor, Landlock and Yama as in Ubuntu's kernels, the hardware
  watchdog, the thermistors as thermal zones, the accelerometer's mount
  matrix, and sets the Wi-Fi country (`/etc/default/t510-wifi`, else the
  time zone's) each time Wi-Fi connects.
- GNOME Shell gets the phone port's CPU floor (a big core whenever it
  draws, all of it while a finger is down) and its memory is protected
  up to 512 MB; systemd-oomd stops an app that keeps the system waiting
  for memory for 20 s instead of the tablet freezing. Memory is freed
  earlier and in the background, and real-time threads no longer run
  the CPU at its top clock each time they wake.
- power-profiles-daemon: the Balanced and Power Saver modes of the quick
  settings, and the power saver at low battery, work.
- The charging screen has the phone port's look: a glass orb that fills
  with the charge and keeps level with the ground, the charge and its
  state below it, fading out and back with a key or a lift. Holding the
  power key there now restarts the tablet into the system (Samsung's
  warning comes again) instead of starting it from S-Boot's charging
  mode, which froze once (t510-kernel 7.3.0+103.2).
- The weekly trim now trims the system's partition too.

### Kernel updates and the way back

- A spare kernel, as on the phone: before a new kernel goes in, the one
  that worked on this tablet is copied to the RECOVERY partition. When
  the new kernel does not start, switch the tablet off (hold Volume Down
  + Power until the screen goes dark), then hold Volume Up + Power: the
  spare starts, puts itself back in place of the new kernel within two
  minutes, and plain restarts start it from then on. Samsung's recovery
  that the partition held is kept on the tablet.
- `sudo t510-boot-image rollback` writes back the last kernel that came
  up, for one that starts but misbehaves.
- A new kernel is written only once the spare is in place; until then
  it waits for the next start that works. That makes kernel updates safe
  to take by themselves.

### Updates

- Updates as on the phone (the new package t510-updates, the phone
  port's files): they install by themselves on the charger and not on a
  metered connection, ours and Ubuntu's security updates, never with a
  restart, after a snapshot of the package versions and /etc
  (`sudo a13-updates` shows what changed and goes back). A new install
  takes them once the first time it is online (a13-first-update, in
  place of t510-update.service). Ubuntu's update notifier no longer
  starts and nothing pops up; Ubuntu's other updates stay by hand
  (`sudo apt full-upgrade`).
- The desktop comes in packages of their own, as on the phone port:
  t510-desktop (GNOME and the session's settings) depends on t510-shell
  (the extension, its stats panel's helper), t510-battery and
  t510-wallpaper (the lock screen's loops, 12 MB, with a version of their
  own so that other updates do not download them again); t510-words-ru
  and t510-face are packages of their own too.
- Our builds of Ubuntu's packages (mutter, Settings, Snapshot, Resources,
  Mesa, libcamera) are pinned above Ubuntu's: Ubuntu's updates of them
  wait for our rebuild (docs/maintenance.md).

### Gone with Xfce

- t510-support no longer has the settings and helpers of Xfce, LightDM
  and Onboard (the panel and its defaults, Onboard's start and keyboard
  button, the power key, right click by holding and screen rotation
  programs of the Xfce session, the login screen's X server setup, the
  password window's workaround for Onboard) and no longer needs Onboard's
  data or the X11 libraries. The update removes those files unless their
  owner changed them (then they stay as `*.dpkg-bak`), so Xfce, LightDM,
  Onboard and GNOME Terminal can be removed with apt without taking any
  of the tablet's packages along. There is no way back to Xfce through
  our packages.
- Google Chrome is no longer installed by itself the first time a new
  install is online: whoever wants Chrome installs Google's package
  (README.md). The update stops and removes that service; a Chrome
  already installed stays.
- A tablet that runs the GNOME trial of December (gnome-trial-install.sh)
  needs `sudo gnome-trial-remove.sh` first: until then the switch to
  GNOME waits.

### The system image and the installer

- The image for new installs is GNOME: GDM, the tablet's GNOME
  (t510-desktop and its modules), GNOME Web as the browser, no Xfce,
  LightDM, Onboard or Google Chrome, built from a snapshot of Ubuntu's
  archive of 2026-12-14. On the first start the account made by the
  installer logs in by itself and GNOME opens at its lock screen, which
  asks for the account's password; the keyboard layouts chosen at
  install become GNOME's.
- The image is English: the installer (`scripts/seed-image.sh`) asks for
  the language and the keyboard layouts, and the tablet fetches Ubuntu's
  translations for that language the first time it is online (and later
  for a language chosen in Settings).
- `scripts/build-image.sh` no longer needs root. `install.sh --dry-run`
  goes through everything the PC does (the downloads, the image's
  checks, the account's seed) and stops before the tablet is touched.
- `scripts/build-image.sh` builds faster again: a base cache of the tree
  with Ubuntu's packages installed (`T510_BASE_CACHE`), `.deb` files
  fetched elsewhere and checked (`T510_APT_CACHE`), dpkg without an fsync
  per file and zstd on 8 threads; the image's contents stay the same.
  `mainline/make-boot.sh` finds the charging screen's font without
  `out/rootfs`.

### The licence

- Our own code is GPL-2.0-or-later (the README said GPL-2.0 before); the
  kernel patches are GPL-2.0-only, the drivers ported from Samsung's GPL
  kernel keep Samsung's notices, and the patches to other projects take
  those projects' licences: REUSE.toml, LICENSES/ and NOTICE say which
  file has which. Our packages carry a copyright file (t510-archive-keyring
  2 and t510-wallpaper 2 change only by it).
- Our own S-Boot shim (`mainline/sboot-shim`) replaces
  minimal_sboot_wrapper, which had no licence, in front of the kernel
  (t510-kernel 7.3.0+103.1 on; the first published is 7.3.0+103.2).

Builds: #98 (energy-aware scheduling and utilization clamping, AppArmor,
Landlock and Yama as in Ubuntu's kernels, the accelerometer's mount
matrix), #99 (the general purpose ADC and the thermistors as thermal
zones, the charging policy, the Type-C current, the charge thresholds,
the hardware watchdog, the RTC in sysfs, the Wi-Fi country command; the
power supplies stayed empty), #100 (the power supplies without a probe
cycle; t510-boot-image confirms a boot only with the battery and the
charger), #101 (a test build: HS400, UHS-I, the rear camera's rotation of
270, no "PA" thermal zone: that thermistor is not fitted), #102 (#101 with
the PMIC's interrupt, the RTC's wake alarm and SMPL, the headset jack and
its buttons; patches 0065-0075), #103 (the rear focus motor powered only
with its sensor, no spare frame in the camera receiver, the clock's update
waited for; patches 0076-0078; built again with its time in UTC and
packed with our S-Boot shim as t510-kernel 7.3.0+103.1, and with the new
charging screen as 7.3.0+103.2). The jack's own
test builds were compiled in a copy of the tree and are not listed.

## 0.13.0 — the tablet as a USB disk, a charging screen (build #97)

- A charger plugged into a tablet that is off no longer starts the
  system. After Samsung's battery icon comes a charging screen: the
  battery with its charge in per cent and a flash while it charges. The
  screen goes off after 15 s, a press of the power key turns it on again,
  holding the key for 1.5 s starts the system, and unplugging the charger
  turns the tablet off. Shutting down while charging leads to the same
  screen instead of starting the system again.
- The tablet can be a USB disk for a PC, for example to install a system
  on a PC that has none and no flash drive at hand:
  `t510-usb-disk ubuntu-26.04.1-live-server-amd64.iso`, connect the cable
  and boot the PC from the USB disk. Read-only by default; `--rw` lets the
  PC write, `--cdrom` makes it a CD-ROM drive, a block device (a microSD
  card) works like an image file, `t510-usb-disk --off` brings the USB
  network and console back, and without arguments it tells what is shared.
  The tablet's own eMMC is refused.
- While a disk is shared the tablet stays awake: sleep is inhibited, and a
  short press of the power key locks it and turns the screen off without
  suspending, so the PC keeps its disk.
- The journal keeps the kernel's messages again (`journalctl -k`, and
  `install.sh --logs` collects them). They were left out because of a
  logging loop with the charger driver of Samsung's 4.4 kernel; the
  mainline drivers do not cause it.
- The kernel works around the hardware errata of the tablet's processor
  cores: a wrong address after certain instructions on the Cortex-A53
  (843419) and a wrong timer count on the Cortex-A73 once every 165 s
  (858921), which could show as a jump in time or a rare hang. Both are on
  by default in Linux and were in Samsung's kernel or not needed there;
  our minimal configuration had left them out. For the same reason there
  was no memory compaction and no I/O scheduler: they are on now
  (mq-deadline, so that a long write such as an update no longer holds up
  reads from the eMMC). BPF is for root only.
- The temperatures on the panel cost fifteen times less processor time
  (they were the largest steady load of an idle desktop).
- Memory: swapping to zram is preferred over dropping files the eMMC has
  to read again (swappiness 180, no watermark boost), and the print queue
  applet (22 MB) no longer starts; printing works as before.
- A panic restarts the tablet after 10 s, its log kept for
  `/var/lib/systemd/pstore`, instead of staying on screen until a forced
  reset; a task stuck for two minutes (a slow USB disk or card) is only
  reported. The kernel schedules per CPU cluster (`SCHED_MC`), has stack
  protection, and `/dev/mem` no longer reaches system RAM.
- Gone, as they only served Samsung's 4.4 kernel of the time before 0.1.0:
  `t510-display.service` and `fbtool` (waking Samsung's framebuffer; the
  service still ran at every boot), `t510-no-lmk.service` (Android's
  low-memory killer), and the mask of udev's `60-persistent-v4l.rules`
  (`v4l_id` crashed Samsung's camera driver; on the cameras' own drivers
  here it works, so `/dev/v4l/by-path` and the `ID_V4L_*` properties are
  back, for USB webcams too). The update removes the units' links and the
  mask by itself.
- `mainline/make-boot.sh` takes `KERNEL_SRC` like the other build scripts;
  `install.sh` checks an own image against all the sources of
  `t510-support`'s programs, the camera included.

Builds: #95 (the USB mass storage function,
`CONFIG_USB_CONFIGFS_MASS_STORAGE`; the kernel sources are those of #94.
Built on the tablet itself and used there to share an installer ISO), #96
(the errata workarounds, compaction, mq-deadline, slab merging and no
unprivileged BPF: defaults of the kernel that `allnoconfig` had turned off,
`mainline/README.md`), #97 (patch 0053: "reboot charge" for the charging
screen; `SCHED_MC`, `STACKPROTECTOR_STRONG`, `STRICT_DEVMEM`, no panic for
a hung task, a panic restarts after 10 s).

## 0.12.3 — front camera photos upright (build #94)

- Camera: photos and videos of the front camera came out upside down
  with the desktop in portrait (either way up). They are now upright,
  the preview without its mirror.
- Camera: with the desktop in landscape the front preview was upside
  down (its files were right); it is upright now. A tap on the front
  preview meters at the point tapped, not at the opposite one.

The kernel is unchanged (build #94).

## 0.12.2 — Enhance for photos (build #94)

- Camera: an Enhance box under Photo/Video. With it on, each photo gets a
  learned retouch of colour and tone (LUTwithBGrid, Kim and Cho, ECCV
  2024, trained on photographers' edits of the MIT-Adobe FiveK photos):
  brighter, cleaner colours, deeper blacks, in about half a second on
  the tablet. Videos are not touched. The box is remembered.
- It runs on ONNX Runtime from Ubuntu (`libonnxruntime1.23`, recommended
  by `t510-support`, so `apt upgrade` brings it); without it the box
  stays off. The model (1.9 MB, Apache-2.0) is in
  `/usr/share/t510/models` with its licence and where it comes from.

The kernel is unchanged (build #94).

## 0.12.1 — tap to focus (build #94)

- Camera: a tap on the preview picks the point of interest. The exposure
  is metered there, and the rear camera focuses on it (contrast autofocus,
  about two seconds): a yellow square when it is sharp, red when nothing
  around the point is sharp enough to focus on (the lens then stays where
  it was). A plain surface focuses by what is around it. The front camera
  has a fixed focus and only meters.
- Camera: the preview, photos and videos follow the desktop's rotation.
  They were upright only with the desktop upside down; what the screen
  shows upright is now upright in the files too, whichever way the
  desktop is turned.
- The built-in microphone is about twice as loud (the codec's microphone
  amplifier one step higher, about +6 dB).
- libcamera `0.7.0-1ubuntu2+t510.6`: the software ISP meters the exposure
  in a window the program gives (the `AfWindows` control); without one,
  over the whole picture as before.

The kernel is unchanged (build #94).

## 0.12.0 — cameras (build #94)

- Both cameras work: the rear one (8 MP, S5K4HA) and the front one (5 MP,
  S5K5E9). Pictures come out of the sensors raw and are developed by
  libcamera's software ISP on the GPU; Samsung's camera ISP and its closed
  library are not used.
- A camera program, Camera (`t510-camera`), in the menu and on the dock:
  a smooth preview, photos at full size (3248×2436 and 2576×1932) and
  videos with sound (960×1280, WebM; H.264 in MP4 when
  gstreamer1.0-plugins-ugly is installed), all in Pictures/Camera.
  Existing users get the dock button at their next login, once.
- Other programs reach the cameras through PipeWire and libcamera (tried
  with GNOME Snapshot); they see two cameras, turned upright.
- The rear camera has no autofocus: its lens stays at one position, set
  for room distances and beyond.
- libcamera is our build now, `0.7.0-1ubuntu2+t510.5`, kept above
  Ubuntu's: it knows the receiver and the two sensors and fixes three
  faults of the software ISP (a green tint on 10 bit sensors, magenta
  highlights, lines of swapped colours in scaled pictures).
- Folders open in the file manager (Thunar) again, not in the Disk Usage
  Analyzer.
- In the kernel: the camera clocks, I2C buses and receivers (CSIS) of the
  SoC, an own driver for the receivers and their DMA, drivers for both
  sensors, power for the rear focus motor, and 256 MB of contiguous
  memory (CMA) for full size photos.

Builds:

- #85 — the camera clocks and I2C buses; the rear sensor answers.
- #86 — the rear sensor driver complete (modes, exposure, gain).
- #87 — the receiver and its DMA: the first frames, the sensor's colour
  bars at 30 frames a second; the DMA wrote two bytes a pixel where one
  and a quarter were expected, past the end of the buffers.
- #88 — two bytes a pixel; the first real picture.
- #89 — buffers for libcamera's software ISP (dma-buf heaps, udmabuf).
- #90 — the front camera.
- #91 — both cameras turned upright, the focus motor on its bus; it timed
  out when the sensor was off.
- #92 — the lens fixed at the sharpest position, powered with the sensor.
- #93 — the focus motor's bus supply: no more timeouts.
- #94 — 256 MB of CMA: photos at full size.

## 0.11.0 — microphone (build #84)

- The built-in microphone works: "Built-in Microphone" in the sound
  settings, for calls, voice messages and recording. Its volume starts at
  126 % (software gain on top of the codec's own, which is at its top);
  existing users get that at their next login, once, and can change it.
- In the kernel: the audio codec inside the PMIC (COD3035X), ported from
  Samsung's kernel, and a capture path through the audio DSP. The sound
  card now has a second device, `hw:0,1`, for recording.
- Headphones: the codec's headphone output is in the driver, but nothing
  switches to it yet. Plugging headphones in is not detected (the codec's
  jack detection is not ported), and the headphone path is untried. The
  headset microphone is in the same state.

Builds:

- #83 — the codec and the capture path; recording works, one write to a
  register outside the codec's map failed at start.
- #84 — that write left out (it never reached the codec in Samsung's
  kernel either).

## 0.10.1 — no workspace switcher on the panel (build #82)

- The workspace switcher is gone from the top panel: in portrait the panel
  has little room. There is one workspace now, so that windows cannot
  vanish onto another one (a scroll on the desktop or Ctrl+Alt+arrow used
  to switch). Existing users get both at their next login, once.
- README: the Bluetooth icon in the panel's list.

The kernel is unchanged (build #82).

## 0.10.0 — Bluetooth (build #82)

- The tablet's own Bluetooth works: the adapter `hci0` with the tablet's
  factory address, BlueZ and blueman (its tray icon is back). Pairing,
  Bluetooth LE, and the tablet as a speaker for a phone (A2DP, with the
  phone's play/pause and volume over AVRCP) are tried with an iPhone;
  headphones, keyboards and mice go the same way but are untried.
- Not possible yet: calls through a Bluetooth headset (HFP/HSP). The
  firmware sends call audio to the audio DSP, whose Bluetooth side is not
  ported.
- A phone connected while the login screen is up plays to the tablet only
  after it is connected again from the session (the login screen has its
  own sound server).
- In the kernel: Samsung's Bluetooth service for the WLBT chip (the one that
  also does Wi-Fi) with a new BlueZ driver on top. The adapter appears once
  `t510-firmware` finds the Bluetooth configuration on Android's VENDOR
  partition. The Wi-Fi/Bluetooth core now reads its files from the system's
  root also when the kernel itself asks for them (kernel threads still saw
  the startup ramdisk).

Builds: #80 (the BlueZ driver), #81 (warnings fixed; the adapter appeared,
but the firmware started without its configuration and address and
failed), #82 (the files read from the system's root: works).

## 0.9.0 — USB devices on the USB-C port (build #79)

- The USB-C port works as a host: a flash drive, a keyboard, a mouse, a
  network adapter or a phone on an OTG adapter or a C-to-C cable. The
  tablet powers the device (5.1 V, up to 1.5 A, from the charger's boost).
  A PC on the cable still sees the tablet as before (the USB network).
- The port follows the USB-C controller (S2MM005): its firmware decides
  who is the host and who gives power, also with a phone over USB PD. A
  phone usually takes the host role and charges the tablet; the tablet can
  ask for the other roles itself:
  `echo host | sudo tee /sys/class/typec/port0/data_role` and
  `echo source | sudo tee /sys/class/typec/port0/power_role`.
- New in the kernel: USB storage (UAS too), keyboards, mice and game
  controllers (Logitech receivers, Xbox pads), network adapters (Realtek,
  ASIX, CDC, iPhone tethering), USB sound cards, webcams (UVC), serial
  adapters (FTDI, CP210x, CH341, PL2303), USB printers, and BlueZ with
  USB Bluetooth adapters (the tablet's own Bluetooth comes with 0.10.0).

Builds: #71, #72 (UVC webcams and Logitech receivers were missing their
dependencies; the controller stayed in the detached state with a cable
in), #73 (its state in the log), #74 (its automatic low-power mode on, as
the vendor kernel does), #75, #76 (its versions, register dump and raw
commands for the bring-up: the firmware works; a PC on a USB-A cable
leaves it detached, a phone takes it through to a PD contract), #77 (the
data and power roles apart, so a phone's role swaps are followed), #78
(the tablet asks for role swaps itself: a phone became its USB device, and
the tablet gave it power), #79 (the bring-up commands removed).

## 0.8.4 — a greeting in the terminal (build #70)

- A terminal greets you: the console, ssh and xfce4-terminal show a box
  with the system and the project's address, then the version and kernel
  build, the time, how long the boot took and the uptime, the last login
  before this one, the battery (charge, current, cable), memory, the disks
  (the microSD card and USB drives too), the temperatures, and a notice
  when an update waits for a restart. `~/.hushlogin` turns it off.
- It replaces Ubuntu's login message (help links, "this system has been
  minimized", ESM, fsck warnings about the Android partitions): its scripts
  in `/etc/update-motd.d` are moved aside, and come back when `t510-support`
  is removed. sshd no longer prints its own "Last login".
- xfce4-terminal starts login shells by default, so that `/etc/profile.d`
  runs there too.

## 0.8.3 — the charger follows the cable, asleep too (build #70)

- The charging current now changes with the cable. The charger's
  interrupts never reached the kernel (three faults: the device tree named
  the wrong interrupt line for the pin, the bootloader's pull-down held the
  pin low, and the MUIC's interrupts stayed masked), so the current was set
  once, at boot, for the cable plugged in then: a charger plugged in later
  charged at 500 mA, a PC port plugged in after a charger was asked for
  more than it gives.
- A cable plugged in or out during sleep wakes the tablet for a moment:
  the charger sets the current for it, and the tablet goes back to sleep
  with the screen off. A charger plugged in at night now charges at full
  current.
- `make-debs.sh` refuses a boot image whose initramfs does not start Ubuntu
  (`make-boot.sh` without its `initramfs` argument packs the bring-up one).

Builds: #68 (only the wakeup; the charger's interrupts still lost), #69
(the interrupt line: an interrupt storm through the pull-down), #70.

## 0.8.2 — word suggestions on the on-screen keyboard (build #67)

- Onboard suggests words above its keys as you type (English); a tap on one
  types it. A misspelt word is marked there and corrected after a space.
  The language model comes with `onboard-data`, spelling with
  `hunspell-en-us`; both are installed with this version.

## 0.8.1 — a dot under the finger instead of the pointer (build #67)

- The pointer is hidden: Chrome hid it on every touch and showed it again
  on the motion that followed, so it blinked. `longpress` hides it for the
  whole screen (XFixes) while the session runs.
- A small round dot marks the finger instead: a solid rim, inside it dark
  in the middle and light at the rim. It shows on the touch, follows the
  finger and goes a moment after the lift; touches pass through it.

## 0.8.0 — sleep (build #67)

- The tablet sleeps: a short press of the power key locks it, turns the
  screen off and suspends it (s2idle: the processes and the drivers sleep,
  the cores wait in their deepest idle state); the power key wakes it and the
  screen comes back on with the lock screen. Sound, Wi-Fi, touch and USB
  come back as they were.
- Kernel: `CONFIG_SUSPEND` and the suspend debugging switches
  (`/sys/power/pm_test`). The firmware's PSCI 0.1 has no system suspend, so
  `mem` is s2idle too; a deeper sleep (the cluster and the SoC powered down
  through the PMU) is still to come.
- polkit lets the tablet's own sessions suspend while locked (light-locker
  has then switched to the greeter, and the session is no longer active).
- The first lock after logging in: the lock screen no longer comes up black
  (started as the lock screen, the greeter turned the X screensaver on until
  a touch, `tools/noblank.c`), and the screen stays dark while it starts
  (its X server turned the backlight on: a lit black screen with a cursor).

- No new image: everything in this version is in the packages, and a new
  install starts from 0.7.4's image and takes 0.8.0 the first time it is
  online (the new kernel after the next restart).

Builds: #67.

## 0.7.5 — no sleep attempt when idle (build #66)

- After 14 minutes without a touch the power manager tried to suspend, which
  the kernel cannot do yet: while the tablet was locked it waited for the
  password, and after unlocking it showed "Sleep verb 'suspend' is not
  configured or not supported by kernel". Our setting meant "never" to an
  older Xfce; 4.20 reads it as 14 minutes. The screen still turns off after
  5 minutes on battery, 10 on mains.

## 0.7.4 — t510-update waits for the network (build #66)

- Without a network `apt-get update` only warns and succeeds: `t510-update`
  then upgraded nothing, set its mark all the same and never ran again, so
  a new install offline at its first boot stayed on the image's packages.
  It now fails until every source answers and tries again.
- A new image, the first with the apt repository (0.7.0's has none).

## 0.7.3 — first boot: one apt at a time (build #66)

- `t510-update` and `t510-chrome` both start when a new install first goes
  online, and `apt-get update` does not wait for another one's lock: the
  second failed at once and both tried again every 2 minutes. They now take
  turns (`flock /run/lock/t510-apt`).

## 0.7.2 — new installs bring themselves up to date (build #66)

- `t510-update.service`: the first time a new install is online it takes the
  newest `t510-support` and `t510-kernel` from the apt repository, once. An
  image is now made for large versions only, fixes reach new installs too.
- A new image would have come here (0.7.0's has no apt repository yet); the
  test installs found the first-boot problems of 0.7.3 and 0.7.4 first, so
  the image is 0.7.4's.

## 0.7.1 — apt repository (build #66)

- Updates come with apt: the packages `t510-support` (our services, udev
  rules, settings and programs) and `t510-kernel` (the boot image; its
  update writes BOOT and keeps the previous image in `/var/lib/t510`) from
  our repository at chelovechishee.github.io/sm-t510-ubuntu-apt, signed with
  the key in `t510-archive-keyring`. Ubuntu's kernel packages are pinned off.
  Versions and the way an update is made: `docs/maintenance.md`.
- Our files moved out of `/usr/local`: programs in `/usr/bin`, `/usr/sbin` and
  `/usr/libexec/t510`, units, udev rules and system settings in `/usr/lib`;
  `/etc` keeps what is there for the owner to change. On a 0.7.0 tablet the
  first install of `t510-support` removes the old copies (a changed one is
  kept as `*.t510-0.7.0`), and each user's panel (temperature monitor,
  rotation and keyboard buttons) is pointed at the new places at the next
  login (`/usr/libexec/t510/migrate-user`).
- The image builders install these packages instead of copying `overlay/` and
  compiling `tools/` in the image; files that change on the tablet itself
  (rotation, keyboard, hardware name) are in `image/`.

## 0.7.0 — publication (build #66)

- The published image is made from a working tablet's system
  (`scripts/image-from-system.sh`): everything set up there stays, every
  account, key, network, printer and log goes, and the packages of
  `scripts/image-remove.txt` (games, development tools, GNOME, Chrome,
  Russian).
- The audio DSP firmware is no longer copied: `/lib/firmware/calliope_*.bin`
  are links to the stock files on the VENDOR partition.
- Holding the power key takes a screenshot (Pictures/Screenshots and the
  clipboard), holding it 3 s opens the power dialog; a long press reopens the
  menu the lifted finger closed.
- Xfce defaults: the session, settings and desktop channels are complete
  files (a channel in `/etc/xdg/xdg-xfce` hides the stock one: the login ended
  in "Unable to load a failsafe session", the wallpaper was tiled); GTK4
  draws with cairo in the image too.
- The root file system grows to the whole partition again on the first boot:
  resize2fs opens the mounted device for writing, which the kernel refuses
  (`CONFIG_BLK_DEV_WRITE_MOUNTED` off); `t510-resize-rootfs` uses ext4's
  resize ioctl instead. The units the image has off stay off on the first
  boot (a systemd preset), and the panel's keyboard and rotation buttons are
  there from the start.
- The left rotation button turns the screen the way the tablet is held
  (`t510-rotate auto`) instead of always to portrait.
- No closed files in the repository: Wi-Fi firmware is read from the tablet's
  VENDOR partition (`/vendor`, read-only).
- No Samsung firmware in the kernel any more (build #66): ABOX and ACPM defer
  their probe while the files are missing from `/lib/firmware` (ACPM before it
  requests its mailbox channels); `t510-firmware.service` re-probes them once
  VENDOR is mounted, the ACPM plugin comes from the installer or from
  `t510-firmware-fetch.service` (Samsung's GPL kernel tree). The kernel and
  `boot.img` can now be distributed.
- The kernel version string no longer names the build machine
  (`build@sm-t510-ubuntu`); `mainline/export-patches.sh` exports the commits of
  the kernel tree to `patches/`.
- `mainline/build-kernel.sh`: the kernel from scratch out of the Linux 7.3
  tarball and the patches; `make-boot.sh` fetches minimal_sboot_wrapper itself.
- `scripts/build-image.sh` replaces `build-rootfs.sh`: an Ubuntu 26.04 image
  from a snapshot of the archive at one date, Xubuntu minimal, in English, with
  no user, keys or firmware; Xfce defaults for the tablet
  (`/etc/xdg/xdg-xfce`); `fbtool`, `longpress` and `t510-nograb.so` are built
  with the image. `scripts/seed-image.sh` writes the user, Wi-Fi, SSH key and
  time zone into the image for cloud-init. The browser is Google Chrome from
  Google's repository the first time the tablet is online; snaps are blocked.
- The documentation is in English.
- `install.sh`: one script from the PC — your account into the image, one
  short Download-mode session for VBMETA and an installer BOOT, then the
  system and the normal BOOT over the USB network, checked by md5 on the
  tablet. The rescue shell of the initramfs works again (busybox has no
  `mountpoint`), and `scripts/tn.py` returns the remote exit status.
- `install.sh` downloads the system image and the boot images of the release
  from GitHub and checks them against `SHA256SUMS` when there is no build of
  your own (`scripts/make-release.sh` prepares those files).

Planned: Bluetooth, the microphone and the cameras; packages and an apt
repository for updates; a first-boot wizard on the tablet (for an image
flashed without settings).

Builds:
- #65 — the first kernel without any Samsung file built in: the audio DSP
  started from `/lib/firmware`, but ACPM oopsed (a mailbox channel freed on
  deferral came back without its poll timer), so no CPU/GPU frequency
  control, and the reboot hung on the lock the crashed probe still held.
- #66 — ACPM checks for its plugin before it asks for the mailbox channels:
  sound, cpufreq and the GPU all work with the firmware from the tablet.

## 0.6.0 — charging and the desktop (build #64)

- The S2MU005 charger driver in the kernel sets the stock currents for the
  adapter type (BC1.2) instead of a userspace service.
- FUSE and desktop file systems, network printing (CUPS, driverless IPP).
- CPU and GPU temperatures on the panel.
- The long-press right click fires when the hold time is up; desktop icons
  open with one tap.
- Found the shader derivative bug of the Mali-G71; GTK4 draws with cairo.

Builds:
- #63 — the I2C bus of the S2MU005 charger switched on (the charge currents
  were still the bootloader's 500/450 mA, set from userspace for now); FUSE,
  overlay, squashfs and the desktop file systems (FAT, exFAT, NTFS, ISO, UDF,
  CIFS), uinput.
- #64 — the kernel's `s2m-charger` sets the stock currents from the adapter
  type itself; the userspace service is gone.

## 0.5.0 — power saving (build #62)

- cpuidle C2 on all 8 cores: registers around PSCI CPU_SUSPEND, the automatic
  cluster power-down armed by S-Boot switched off, the tick from the MCT.
- The display frame interrupt is masked while idle.
- MGLRU, zram with zstd, dbus/PipeWire/Xorg protected from the OOM killer,
  unneeded services off.

Builds:
- #59 — the display frame interrupt masked while nothing waits for it (60
  interrupts a second on an idle desktop before); vblank still gives 60 fps.
- #60 — first cpuidle C2 on all cores: the tablet panicked when the firmware
  refused a core's sleep (PSCI DENIED) and returned with registers clobbered.
- #61 — x19–x28 saved around the firmware call: still crashed, on cpu1 too.
- #62 — C2 works on all 8 cores: the clusters stay powered (S-Boot had armed
  a cluster power-down that lost L2 and corrupted memory), the tick moves to
  the MCT local timers.

## 0.4.0 — graphics (build #58)

- Own KMS driver `exynos7885-decon` on top of the bootloader's buffer, vblank,
  60 fps.
- Mali-G71 on upstream Panfrost with Ubuntu's Mesa, X on modesetting + glamor.
- GPU DVFS through ACPM (343–845 MHz) and throttling on the G3D sensor.

Builds:
- #56 — own KMS driver on the DECON setup the bootloader leaves running, Mali-G71
  on upstream Panfrost, X on modesetting + glamor; the first try had X fail in
  landscape (the mode was limited to 1200 px wide), fixed in this build.
- #57 — a GPU cooling device for the thermal zone.
- #58 — GPU DVFS over the ACPM G3D clock, 343–845 MHz, throttling from 75 °C.

## 0.3.0 — sound (build #55)

- ABOX ported from Samsung's kernel to ASoC in 7.3, CMU_DISPAUD clocks, SysMMU.
- TFA9896 amplifiers in `tfa989x`, the tablet's sound card, PipeWire, volume
  keys.

Builds:
- #36 — CMU_DISPAUD audio clocks (modelled on the Exynos 850's CMU_AUD) and
  the start of the ABOX port.
- #37 — no record.
- #38 — the ported ABOX driver builds on the 7.3 ASoC API.
- #39 — ABOX switched on for the first time: the tablet hung while the DSP
  started.
- #40 — a start-up race fixed; the DSP core ran its firmware and hung the
  tablet a little later.
- #41 — more diagnostics: the DSP's mapping of its firmware was right, the
  SysMMU was the problem; hung again.
- #42 — the DSP goes through the second of the SysMMU's two page tables:
  programmed it; hung again, the log was cut short.
- #43 — the same with the copies of the firmware done as iomem; not tested
  that night.
- #44 — no record.
- #45 — TUN, WireGuard, policy routing and nftables for VPNs.
- #46 — a debug kernel (netconsole, lockdep) to test ABOX safely.
- #47, #48 — a fix for the next hang found on #47, built into #48.
- #49 — the DSP crashed during the mixer setup: one of the ERAP controls.
- #50 — the DSP's own controls kept in a cache while it is off, restored after.
- #51 — hung while booting: every access restarted the already running DSP.
- #52 — the DSP stays on and is not restarted.
- #53 — sound plays through PipeWire without dropouts, volume keys work.
- #54 — the release (non-debug) kernel; some DSP components did not show up.
- #55 — DSP component registration logged; the release kernel with sound.

## 0.2.0 — Wi-Fi and the session

- Wi-Fi: Samsung SCSC (Maxwell core + `scsc_wlan`) ported to the 7.3 kernel.
- CPU DVFS through the fvp plugin of the ACPM firmware, temperature sensors.
- Panel backlight over DCS, LIS2DS12 accelerometer and screen rotation.
- Password login with the on-screen keyboard, screen lock, VPN.

Builds:
- #16 — no record.
- #17 — panel backlight over DSI commands (the brightness slider works), the
  framebuffer console takes over later, so the boot is quiet.
- #18 — CPU capacities for the scheduler (big and little cores told apart);
  the touchscreen keeps resting fingers.
- #19 — no record.
- #20 — the first CPU frequency request through ACPM crashed the APM
  firmware.
- #21 — cpufreq works: the kernel is loaded at 0xA0000000 so that it no
  longer overwrites the ECT table S-Boot leaves at 0x90000000; read-only
  temperature sensors.
- #22–#24 — the Wi-Fi/BT core (Samsung SCSC Maxwell) added: the kernel hung
  before the console even with the probe off.
- #25 — the cause: 7.3 changed how reserved memory is declared; the Wi-Fi/BT
  firmware starts.
- #26 — no record.
- #27 — the `scsc_wlan` driver: `wlan0` appears, NetworkManager brings it up.
- #28 — no record; starting Wi-Fi hung the whole tablet.
- #29 — a debug kernel with lockdep and netconsole to catch the hang.
- #30 — no record.
- #31 — the hang was NetworkManager waiting on a Wi-Fi block left without
  power: its LDO regulators are switched on now.
- #32, #33 — Wi-Fi connects to the network.
- #34 — the touchscreen releases all contacts when its event queue overflows,
  battery information for the fuel gauge.
- #35 — the LIS2DS12 accelerometer on its I2C bus: rotation follows the
  sensor.

## 0.1.0 — the mainline kernel

- Linux 7.3 boots from S-Boot through minimal_sboot_wrapper: display
  (simplefb), 8 cores, eMMC, keys.
- USB gadget (RNDIS network and console), own touchscreen driver, charge level.
- Own SPEEDY bus driver, S2MPU08 PMIC (RTC, regulators), microSD.
- Ubuntu 26.04.1 LTS.

Builds:
- #1 — the first mainline kernel on the SM-T510: 8 cores, all 2 GB, eMMC in
  HS200 with all 33 partitions, a console on the bootloader's framebuffer.
- #2 — the initramfs reads the Ubuntu partition (read-only).
- #3–#5 — USB device mode: the port stayed in the "default" state, no
  network for the PC.
- #6 — USB works (the 7885 variant of the USB PHY, its 50 MHz reference from
  the USB PLL): Ubuntu 24.04 boots on 7.3, SSH over the cable.
- #7 — no record.
- #8 — Xorg on the framebuffer.
- #9 — the desktop starts and stays up.
- #10 — own touchscreen driver (STM FTS1BA90A), battery level; no failed
  services left.
- #11–#15 — own SPEEDY bus driver to the S2MPU08 PMIC, its clock and
  regulators, the microSD slot; power-off through PS_HOLD. After these the
  system was upgraded to Ubuntu 26.04.1 (systemd 259 needs a kernel newer
  than 4.4).

## 0.0.0 — Samsung's 4.4 kernel

Before mainline the tablet ran Ubuntu 24.04 on Samsung's own 4.4 kernel
(its build counter starts again; #1 is the stock kernel). None of it is in
this repository: this kernel could not run Ubuntu 26.04 and is not
maintained.

Builds:
- #2 — the first own build: the initramfs boots Ubuntu from the data
  partition instead of Android.
- #3 — no record.
- #4, #5 — a colour framebuffer console, 100×87 characters.
- #6 — the screen comes back after it was blanked.
- #7, #8 — the colours fixed (the framebuffer is XRGB, not ABGR).
- #9, #10 — no record.
- #11 — DRM in the kernel.
- #12 — own KMS driver on top of Samsung's display driver; the desktop then
  ran on the Mali-G71 through a shim between Mesa and Samsung's GPU driver.
