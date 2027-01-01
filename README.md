# Ubuntu on the Samsung Galaxy Tab A 10.1 (2019, SM-T510)

Native Ubuntu 26.04.1 LTS (GNOME desktop) instead of Android: no chroot and no
container, but a kernel of its own — mainline Linux 7.3 with drivers for the
Exynos 7904 — and plain Ubuntu arm64 on the `userdata` partition.

Author: [chelovechishee](https://github.com/chelovechishee), co-author: Claude (Anthropic).

> **Warning.** This needs an unlocked bootloader, which wipes all data and
> irreversibly trips the Knox fuse. Everything was tested on one tablet only,
> with stock firmware **T510XXU5CWA1** (Android 11); with other bootloader
> versions something may not work. You do this at your own risk.

**More people use this port now, and every tablet is a little different.**
Something does not work, or could work better? Please do not hesitate to
[open an issue](https://github.com/chelovechishee/sm-t510-ubuntu/issues/new), even
for a small thing or a question, and send a pull request if you have a fix
or an improvement: [Problems and suggestions](#problems-and-suggestions). I follow the
notifications and read them all.

## Quick install

On a Linux PC, with the tablet's bootloader unlocked (step 1 of
[Installing](#installing)) and a USB cable:

```bash
sudo apt install git heimdall-flash zstd curl openssl e2fsprogs python3 iproute2
git clone https://github.com/chelovechishee/sm-t510-ubuntu
cd sm-t510-ubuntu
./install.sh
```

`install.sh` downloads the system image and the boot images of the current
release (about 650 MB, [Releases](https://github.com/chelovechishee/sm-t510-ubuntu/releases)),
checks them, asks for your account and Wi-Fi and walks you through the rest.
What changed between versions: [CHANGELOG.md](CHANGELOG.md).

## About this system

| | |
|---|---|
| Device model | Samsung Galaxy Tab A 10.1 (2019) Wi-Fi, SM-T510 |
| Processor | Samsung Exynos 7904: 2× Cortex-A73 up to 1.77 GHz + 6× Cortex-A53 up to 1.69 GHz |
| Graphics | ARM Mali-G71 MP2 (Panfrost), up to 845 MHz |
| Memory | 2 GB (+ 2 GB of swap in zram) |
| Disk capacity | 32 GB eMMC + microSD |
| Display | 10.1″, 1200×1920 |
| OS name | Ubuntu 26.04.1 LTS, 64-bit |
| Desktop | GNOME 50, Wayland |
| Kernel | Linux 7.3 with the patches of this project |

## What works

| | |
|---|---|
| Display | KMS (own `exynos7885-decon` driver), 1200×1920, rotation (by a button or by the accelerometer), backlight |
| GPU | Mali-G71 on upstream Panfrost + our build of Ubuntu's Mesa (shader derivatives and window buffers fixed for the G71): GNOME Shell on Wayland and GTK4 draw with the GPU, DVFS 343–845 MHz |
| Touch | own STM FTS1BA90A driver, on-screen keyboard with word suggestions in Russian and English (the phone port's engine, `t510-words-ru`) |
| Wi-Fi | Samsung SCSC (ported Samsung driver), 2.4 and 5 GHz, NetworkManager |
| Sound | speakers: ABOX + 2×TFA9896, PipeWire, volume keys; both built-in microphones (stereo) and the headset jack with its buttons (COD3035 codec, own port) |
| Power | CPU DVFS through ACPM, cpuidle (C2) on all 8 cores, temperatures and throttling; with the screen off the panel sleeps and stops being refreshed, asleep the touchscreen and an unused Bluetooth are off; deep sleep (the SoC's clocks down, the memory's bus slow) by `t510-sleepd` |
| Battery | charge level (S2MU005), charging at stock currents by the kernel driver, set again for every cable (asleep too); a charging screen with the charge in per cent while the tablet is off |
| USB | USB-C host and device by the S2MM005 controller: flash drives, keyboards, mice, network adapters, sound cards, webcams, phones; the USB network and console to a PC, or a USB disk for it (`t510-usb-disk`) |
| Bluetooth | Samsung SCSC (ported Samsung service, own BlueZ driver), BlueZ with GNOME's Bluetooth settings: pairing, BLE, music from a phone to the speakers (A2DP; tried with an iPhone) |
| Cameras | rear 8 MP (S5K4HA) and front 5 MP (S5K5E9): own drivers for the receivers (CSIS) and sensors, libcamera's software ISP; GNOME Snapshot (Camera): photos at full size (8 and 5 MP), tap to focus on the rear camera, videos at 1280x720; other programs through PipeWire |
| Other | microSD (UHS-I), clock (RTC in the PMIC over the SPEEDY bus, wakes the tablet), network printing |

**Not working yet:** Bluetooth calls (the headset profile: the firmware sends call audio to the
audio DSP).

## Using the tablet

GNOME with the tablet's own interface (the extension `a13-phone@a13`, the
phone port's, reworked for a tablet). The system is English; Settings ›
Keyboard adds layouts (the image has those chosen at install).

**The top bar.** On the left the clock with the date, a dot for each app
with unread notifications, and the processor's temperature and load
(amber from 60 °, red from 75 °). On the right the status
icons and the battery in per cent. A tap or a pull down on the left half
opens the notifications and the calendar, on the right half the quick
settings. A tap on the temperature opens a panel with the temperatures, memory,
each core's load, the GPU's load and the apps using it.

**The quick settings:** Wi-Fi, Bluetooth, dark style (it also changes by
itself at sunset and sunrise), Do Not Disturb, Rotate and GNOME's other
tiles; sliders for brightness, volume and text size. The button at the top
opens the power menu.

**The bottom edge.** Swipe up between its two buttons for the overview of
the open windows; a longer swipe opens all apps. Swipe sideways along the
edge for the next screen (workspace). The button at its left end opens the
camera, the one at the right end shows or hides the keyboard. A swipe in
from the left or right edge goes back: it closes a menu, the keyboard or a
dialog, otherwise it is the app's Back. In the overview, swipe a window up
to close it.

**Apps and windows.** An app's window opens maximized; un-maximized it
floats and can be dragged to a half of the screen in landscape. To hide an
app from the list, hold its icon › Hide from apps; hidden apps are in the
Hidden tile at the end of the list.

**Turning the screen.** By default the screen turns by a button: turn the
tablet, and a round button appears in the top-left corner for a few
seconds; tap it to turn the screen. The Rotate tile switches between By
button and Auto (the screen follows the tablet by itself); its menu also
turns the screen to portrait or landscape. The speakers' left and right
follow the screen.

**The keyboard** appears when a text field is tapped. It suggests three
words above the keys and the next word after a space, in Russian and
English as the layout is, and corrects a mistyped word at the space
(backspace undoes it); hold a suggestion to stop it being offered. It
learns only word counts, kept in `~/.local/share/a13-words/learned.txt`.
In landscape it is split into two halves for the thumbs; the square key
between them joins them, and the one at the start of the suggestions' row
splits them again. Tap the language key to switch the layout; hold a key
for its variants; hold the space bar for Select All, Copy, Paste and the
cursor keys.

**The power key:**

| | |
|---|---|
| short press | locks the tablet and turns the screen off; on a dark screen it lights it |
| hold for a second | the power menu: Power Off, Restart, Log Out |

The screen goes off after 3 minutes without a touch. On battery the tablet
goes to sleep 15 seconds after the screen went off (`t510-sleepd`), and back
to sleep a few seconds after a wake by a Wi-Fi frame or a timer, with the
screen left dark; the power key wakes it. On the charger it stays awake.
Settings: `/etc/default/t510-sleepd`; what it did: `journalctl -u t510-sleepd`.

**The lock screen.** Swipe up for the PIN pad (ABC for a password with
letters). Notifications show there with their text; a tap opens one.
**Face unlock** is set up in Settings › Face and Unlock: add the two model
files it asks for, then your face. The front camera then looks while the
PIN pad is open (turn your head a little); in the dark the pad's page
turns white and grows brighter until the camera finds your face. After a
restart, once a day and after a few failed tries the PIN is needed. On the same page, Stay on while
I look keeps the screen on while you look at it.

**The camera** is GNOME Snapshot (Camera, in the dash and on the bottom
edge): Photo or Video above the button at the bottom, the switch between
the cameras beside it; photos go to Pictures/Camera, videos to
Videos/Camera. Tap the picture to focus the rear camera there (the square
turns yellow when it is sharp, red when nothing could be focused); the
exposure follows the same point. A photo takes the full sensor (3264x2448
at the back, 2592x1944 at the front) and is ready a second or two after
the shutter; the viewfinder shows its middle in 16:9.

Settings › Battery shows which apps used the battery.

Plugging a charger into a tablet that is off no longer starts the system:
after Samsung's battery icon comes a charging screen: a glass orb that
fills with the charge, with the charge in per cent below it. A press of the
power key turns that screen on again; holding the key for a moment and a
half restarts the tablet into the system (Samsung's warning comes again,
the power key goes past it as at any start); unplugging the charger turns
the tablet off. Shutting down while the tablet charges leads to the same
screen.

The USB-C port takes USB devices through an OTG adapter or a C-to-C cable;
the tablet powers them. A phone on a C-to-C cable usually becomes the host
and charges the tablet; to make the phone a USB device of the tablet, run
`echo host | sudo tee /sys/class/typec/port0/data_role`, and
`echo source | sudo tee /sys/class/typec/port0/power_role` to charge it from
the tablet.

The tablet can also be a USB disk for a PC, for example to install a system
on a PC that has none: `t510-usb-disk ubuntu-26.04.1-live-server-amd64.iso`,
connect the cable and boot the PC from the USB disk. The image is read-only
(`--rw` lets the PC write to it, `--cdrom` makes it a CD-ROM drive, a block
device such as a microSD card works too); `t510-usb-disk --off` brings the
USB network and console back. While the disk is shared they are off, and the
tablet stays awake: the power key only locks it and turns the screen off.

The terminal (Ptyxis), and a login on the console or over ssh, starts with
a short report: version, boot time, last login, battery, memory, disks and
temperatures. `touch ~/.hushlogin` hides it.

## How it fits together

- **Boot.** S-Boot (Samsung's bootloader) starts not the kernel from the BOOT
  partition but our small S-Boot shim (`mainline/sboot-shim/`), which hands
  over to the 7.3 kernel with its own DTB and command line (and S-Boot's
  charging mode). The initramfs (`initramfs/init`) mounts Ubuntu
  from `userdata`, or, if the previous boot failed, brings up a rescue shell
  over USB; when a charger turned the tablet on, it shows the charging screen
  first.
- **Kernel.** Linux 7.3 + `mainline/patches/` (the tablet's DT, USB, touch,
  SPEEDY/PMIC, ACPM, Wi-Fi, sound, display, cpuidle, charging). Details and the
  pitfalls found on the way: [mainline/README.md](mainline/README.md).
- **System.** Ubuntu arm64 + our package `t510-support` (`overlay/`: services,
  udev rules, workarounds; the programs of `tools/`); what each one is for:
  [docs/userspace.md](docs/userspace.md). The kernel is the package
  `t510-kernel`. GNOME and the tablet's interface come in modules, as on the
  phone port: `t510-desktop` (GNOME, the session's settings), `t510-shell`
  (the extension `a13-phone@a13`), `t510-battery`, `t510-wallpaper`,
  `t510-face`, `t510-words-ru` (the keyboard's words); the updates
  themselves are `t510-updates`. All come from our apt repository.
- **Updates.** What x.y.z mean, how a fix or a kernel security update reaches
  installed tablets, the checks before publishing:
  [docs/maintenance.md](docs/maintenance.md).

## Closed firmware

There is not a single Samsung file in this repository. Everything needed comes
from the tablet itself or from what Samsung publishes:

| File | For | From |
|---|---|---|
| `mx140.bin`, `mx140*_wlan.hcf` | Wi-Fi | the Android VENDOR partition (p26) of the tablet; the install leaves it alone and the system mounts it read-only at `/vendor` |
| `calliope_sram.bin`, `calliope_dram.bin` | audio DSP | VENDOR (p26): `/lib/firmware` holds only links to `/vendor/firmware`, the tablet's own stock files |
| `exynos7885_acpm_fvp.fw` | DVFS (frequencies and voltages) | Samsung's GPL kernel tree [gta3xlwifi-dev/android_kernel_gta3xlwifi](https://github.com/gta3xlwifi-dev/android_kernel_gta3xlwifi): put in place by `scripts/seed-image.sh`, or by `t510-firmware --fetch` the first time the tablet is online |

None of it is built into the kernel: the drivers wait for the files in
`/lib/firmware` and bind as soon as they appear, so the kernel and `boot.img`
we build carry no Samsung firmware (the drivers ported from Samsung's GPL
kernel are source code under the GPL: [NOTICE](NOTICE)).

## Building

You need: Linux on a PC, `aarch64-linux-gnu-gcc`, `make`, `git`, `curl`,
`mkbootimg`, `heimdall`, `zstd`, `debugfs` (e2fsprogs), `dpkg-deb`;
for the packages also `libsystemd-dev:arm64` (the word engine and
`speaker-sides`), `gettext` (`msgfmt`), `libglib2.0-bin`
(`glib-compile-schemas`) and `python3-numpy` (the lock screen's loops), and
for the apt repository `dpkg-dev` (`dpkg-scanpackages`) and `gpg`;
for the system image on x86 also `qemu-user` with binfmt for arm64
(`qemu-user-binfmt`) and `uidmap` (subordinate ids in `/etc/subuid` and
`/etc/subgid`, which Ubuntu gives every user): `build-image.sh` needs no root.

```bash
mainline/build-kernel.sh              # Linux 7.3 + patches → Image and DTB (in src/linux-7.3)
mainline/make-boot.sh initramfs       # → mainline/out/boot-mainline.img
INSTALL=1 mainline/make-boot.sh initramfs   # → boot-install.img for install.sh
scripts/make-debs.sh                  # our packages → out/debs/ (t510-support, t510-kernel, t510-desktop and its modules...)
scripts/build-image.sh                # the system image from scratch → out/sm-t510-ubuntu.img (+ .zst)
sudo scripts/image-from-system.sh rootfs.tar.zst   # or: the system image from a set-up tablet
scripts/make-release.sh               # checks them all → out/release/ for a GitHub release
scripts/publish.sh                    # the packages → the apt repository (docs/maintenance.md)
```

`install.sh` uses these builds when they are there and downloads the release
otherwise; its `RELEASE=` line names the version, and `make-release.sh`
refuses to go on when it does not match the newest one in `CHANGELOG.md`.

`scripts/build-image.sh` makes the system image from scratch: Ubuntu 26.04
arm64 from a snapshot of the Ubuntu archive
taken at one date (`--snapshot`, pinned in the script by default): the same
packages on every build, their versions listed in
`out/sm-t510-ubuntu.img.manifest`. Its contents: `scripts/image-packages.txt`
(GNOME with GDM, GNOME Web as the browser, and what the port needs; Xfce,
LightDM and Onboard are not in it), then the newest build of each of our
packages in `out/debs/` (`t510-support`, `t510-desktop` and its modules,
our builds of mutter, Settings, Snapshot, Resources, Mesa and libcamera)
and the files of `image/`. It runs as an ordinary user: the tree is built as root
of a user namespace (`unshare`), its files belong to subordinate ids
afterwards; remove it with `unshare --map-auto --map-root-user rm -rf
out/rootfs`. Language English, keyboard US, time zone UTC.

Rebuilds go faster with three options of `build-image.sh`.
`T510_BASE_CACHE` (default `out/cache`, `off` turns it off) keeps the tree
after Ubuntu's packages are installed as `base-KEY.tar.zst` (about 750 MB),
its key the snapshot, the package list, apt's preferences and the script's
base-stage code: the next build with the same key unpacks it instead of
installing them again under qemu, and a new key replaces it.
`T510_APT_CACHE=dir` gives apt the snapshot's `.deb` files from there
(fetched elsewhere, each checked against the SHA256 of the snapshot's
signed index beforehand). `T510_ZSTD_THREADS` (default 8) sets zstd's
threads for the `.zst`; its bytes are the same with any number. dpkg runs
with `force-unsafe-io` during the build; the image does not keep it.
`mainline/make-boot.sh` takes the charging screen's font from
`out/rootfs`, the base cache or `T510_APT_CACHE`, so a boot image needs no
image build after the tree is removed.

`scripts/image-from-system.sh` makes it from a working tablet's system
instead (as root): it takes a copy of its root file system (the command for
it is at the top of the script) and removes every user account and home,
SSH host keys, the machine ID, Wi-Fi networks, VPNs, Bluetooth pairings,
printers, the Ubuntu Pro attachment, GDM's automatic login, face unlock's
faces, the boot images kept in `/var/lib/t510`, logs and caches, the
packages of `scripts/image-remove.txt` (games, development tools, Xfce,
LightDM, Onboard, Google Chrome, the Russian language) and the Samsung
firmware; then our packages from `out/debs/` are installed, and the files
of `image/` go on top. Everything set up and tested on the tablet stays.

On the first start of either image the account of the seed (below) logs in
by itself and GNOME opens at its lock screen, which asks for the account's
password (`t510-login-setup`); the keyboard layouts of the seed become
GNOME's input sources. Once the tablet is online it brings itself up to date
and installs Ubuntu's translations for the seed's language
(`a13-lang-pack`: `language-pack-LL`, `language-pack-gnome-LL`), and later
for a language chosen in Settings.

The image has no user, no keys, no Samsung firmware and no Google Chrome:
- the user, password, language, keyboard layouts, time zone, Wi-Fi and SSH
  key are written by
  `scripts/seed-image.sh` (cloud-init settings, applied on the first boot and
  deleted afterwards);
- SSH host keys and the machine ID are made on the first boot, so each tablet
  has its own;
- Google Chrome is not part of this system. To use it, download Google's
  Linux package for ARM64 (`.deb`, arm64) from Google's own page,
  <https://www.google.com/chrome/>, and install it in a terminal:
  `sudo apt install ./google-chrome-stable_*arm64.deb`. It adds Google's
  repository for its updates, under Google's terms.

For your own tablet the Samsung firmware can go into the image right away
(`scripts/get-firmware.sh`, then `build-image.sh --with-firmware`); an image you
publish must not contain it.

## Installing

1. Flash stock T510XXU5CWA1, enable "OEM unlocking" in the developer options
   and unlock the bootloader.
2. On the PC, in a copy of this repository (your own builds are used when
   there are any, the release is downloaded otherwise):

   ```bash
   ./install.sh
   ```

   It asks for your user name, password, Wi-Fi and SSH key and tells you how
   to put the tablet into Download mode. One short session writes VBMETA
   (image verification off) and an installer BOOT; the tablet restarts into
   it, and the script sends the system and the normal BOOT over the USB
   network, checks both against their checksums and restarts the tablet.
   (Samsung's bootloader does not reliably finish a multi-gigabyte USERDATA:
   heimdall stops waiting while it is still writing, and the partition is left
   without a file system.) If anything fails, run `./install.sh` again.
   Before touching the tablet it checks the image: a downloaded one against
   the release's `SHA256SUMS`, an own build against its checksum and against
   `overlay/` and the build scripts (it must be newer), and that it is ready
   for a first boot; an image that fails is refused.

   Something wrong after installing? `./install.sh --logs` copies the logs of
   the installed system to `out/logs/` through the same installer, without
   changing anything on the tablet, and puts the normal BOOT back.
3. On the first boot the file system grows to the whole `userdata` partition,
   your account is created and the audio firmware is read from VENDOR.

From the first kernel update on, the RECOVERY partition holds a spare kernel:
the last one that came up, started with Volume Up + Power when a new one does
not ([docs/maintenance.md](docs/maintenance.md#the-spare-kernel-in-recovery)).
Samsung's recovery is kept on the tablet; going back to Android flashes the
complete stock firmware, its recovery too.

## Updates

Tablets installed from 0.7.2 on are brought up to date the first time they
are online. After that, updates install by themselves while the tablet is on
the charger and not on a metered connection, as on the phone port: Ubuntu's
security updates and every update of this project (`t510-updates`). Nothing
pops up and the tablet never restarts by itself. Each run comes after a
snapshot of the package versions and of `/etc`; `sudo a13-updates` shows what
changed and can go back. Ubuntu's other updates, or everything at once:

```bash
sudo apt update && sudo apt full-upgrade
```

A new kernel is written to the BOOT partition by the update and starts with
the next restart.

A tablet that still runs Xfce (0.13.0 or older) gets the current version (1.0.0 or newer) and GNOME with
the same `sudo apt update && sudo apt full-upgrade`, on the charger and
online: once it is done, the tablet installs GNOME (`t510-desktop`) in the
background, which takes a while, and GNOME starts at the next restart
(`systemctl status t510-desktop-install` shows how far it is). The automatic
updates come with 1.0.0 (CHANGELOG.md). A tablet installed with 0.7.0 gets
the repository once:

```bash
curl -fLo /tmp/t510-archive-keyring.deb https://chelovechishee.github.io/sm-t510-ubuntu-apt/t510-archive-keyring.deb
sudo apt install /tmp/t510-archive-keyring.deb
sudo apt update && sudo apt install t510-support t510-kernel
```

### Coming next: two branches of updates

Until now every tablet got every update at once. From the next feature
update (1.1.0) on there will be two branches in the same repository:

- **stable**: what has run on the maintainer's tablet for at least five days
  of ordinary use without trouble. Every tablet is on it and stays on it;
  there is nothing to do.
- **experimental**: new functions as they are made, as betas
  (`1.1.0~beta1`), for those who want to try them early and report what does
  not work. It is a choice you make yourself, and it will not be made for
  you by an update.

A fix that cannot wait goes to the stable branch at once, as an urgent
update with nothing else in it. Every update keeps its own version number
and its section in [CHANGELOG.md](CHANGELOG.md).

### Version numbers

What the version numbers mean and how updates are made:
[docs/maintenance.md](docs/maintenance.md).

## Access and rescue mode

- USB cable: the tablet brings up an RNDIS network at `172.16.42.1` and gives
  the PC an address over DHCP; SSH with keys only. Console on `/dev/ttyACM0`
  (`scripts/acm.py`); on the PC install `configs/70-t510-console.rules` so that
  ModemManager leaves it alone.
- Wi-Fi: the quick settings' Wi-Fi tile, or `wifi-add` on the console.
- If a boot does not reach `multi-user.target` (the `boot-ok` service did not
  remove the `/.boot-attempt` mark), the next one stops in the busybox shell of
  the initramfs: RNDIS + telnet without a password, the Ubuntu root at
  `/newroot`. To force it, create `/rescue` in the root. The kernel can be
  rewritten right from there: `dd` to `/dev/mmcblk0p15`.

## Problems and suggestions

- **A problem or a question:** [open an
  issue](https://github.com/chelovechishee/sm-t510-ubuntu/issues/new). It need not
  be perfect: a short note about a small fault helps too. Without a fix at
  hand an issue is the right place, not a pull request.
- **An idea:** an issue as well, so that we can talk it over before you put
  work into it.
- **A fix or an improvement you have made:** a [pull
  request](https://github.com/chelovechishee/sm-t510-ubuntu/pulls), one change in
  each, saying what it is for and on which device you tried it. The base
  system stays plain Ubuntu, so an addition that not everybody needs is
  best made optional.

For a problem, give the model, the version (`dpkg-query -W t510-support
t510-kernel`), what you did and what the tablet showed. The journal of the
start it happened in often helps: `journalctl -b > log.txt` (`-b -1` for the
start before). Look through the file before you attach it, it can hold your
name, the names of your Wi-Fi networks and the tablet's serial number. For a tablet that does not start
Ubuntu, a photo of the screen.

## Directories

- `camera/` — libcamera for the tablet's cameras: `build-libcamera.sh` and
  the patches it puts on Ubuntu's libcamera (sensors, the CSIS in the simple
  pipeline, full-size stills, tap to focus, a clean failure for want of
  memory).
- `configs/` — for the PC: `70-t510-console.rules` (ModemManager leaves the
  tablet's USB console alone) and `sm-t510.pit.txt`, the tablet's partition
  table as heimdall prints it.
- `desktop/` — GNOME: `overlay/` (the files of `t510-desktop` and its
  modules), `extension/` (the tablet's copy of the phone port's extension
  `a13-phone@a13`, with `sync-extension.sh`), `a13-wallpaper-loops` (the lock
  screen's loops), `test/`.
- `docs/` — `maintenance.md` (versions, updates, kernel updates, releases)
  and `userspace.md` (what each of our services and settings is for).
- `face/` — face unlock (`t510-face`): its engine (`engine/`), the
  service and its PAM step (`overlay/`), tests.
- `image/` — files only the system image gets: the hardware name, the
  speakers' channel order, the first start's account setup
  (`t510-login-setup`) and language packs (`a13-lang-pack`).
- `initramfs/init` — boots Ubuntu, the rescue mode, the charging screen.
- `mainline/` — the kernel: `patches/` (on Linux 7.3), `configs/`
  (`t510.fragment` and two for debugging), `sboot-shim/` (the S-Boot shim
  in front of the kernel, with its `SPEC.md` and tests), `build-kernel.sh`,
  `make-boot.sh`, `export-patches.sh`, the bring-up initramfs of stages 0
  and 1, and [README.md](mainline/README.md).
- `overlay/` — the files of `t510-support`: services, udev rules,
  PipeWire and WirePlumber settings, memory and swap, apt pins, and the
  programs `t510-audio`, `t510-firmware`, `t510-usb-disk`, `t510-greeting`,
  `wifi-add`, `usb-gadget.sh`.
- `packaging/` — our packages' control files and install scripts, the
  repository's public key, and the builds of the Ubuntu packages we patch
  (`mutter/`, `gnome-control-center/`, `gnome-snapshot/`, `resources/`,
  `mesa/`: a `build-*.sh` and its patches).
- `scripts/` — the packages (`make-debs.sh`), the apt repository
  (`publish.sh`), the release (`make-release.sh`), the system image
  (`build-image.sh` with `image-packages.txt` and `trim-services.sh`,
  `image-from-system.sh` with `image-remove.txt`, `seed-image.sh`), the
  firmware (`get-firmware.sh`), and helpers: `acm.py` (the USB console),
  `tn.py` (the installer's telnet), `test-boot-image.sh`.
- `tools/` — our programs: `charger.c` (the charging screen of the
  initramfs, its glyphs by `charger-font.c`), `speaker-sides.c` (in `t510-support`), `t510-still.c` (full-size
  photos, built into our Snapshot); development tools for SPEEDY, ACPM, DSI
  and ASoC (`*.py`), `usbregs/` (a module that dumps the USB registers), and
  `gpu/` (GLES and GTK renderer tests).
- `updates/` — `t510-updates`: the tablet's copy of the phone port's update
  mechanism (`phone/`, `sync-updates.sh`) and its settings of it
  (`overlay/`).
- `words/` — `t510-words-ru`: the tablet's copy of the phone port's word
  engine for the keyboard (`phone/`, `sync-words.sh`).
- `install.sh` — the installer; `vbmeta.img` — VBMETA with verification
  off, which `install.sh` writes.

## Thanks

- Exynos 7885 support in mainline Linux (Galaxy A8 2018, `jackpotlte`) — the base of the kernel.
- [VDavid003/minimal_sboot_wrapper](https://github.com/VDavid003/minimal_sboot_wrapper) — the approach of starting mainline from S-Boot was first shown by minimal_sboot_wrapper (our boot images before 1.0.0 carried it; since then our own shim, which has no code from it).
- Samsung and [gta3xlwifi-dev](https://github.com/gta3xlwifi-dev/android_kernel_gta3xlwifi) — the GPL kernel code the Wi-Fi (SCSC) and audio (ABOX) drivers were ported from, and where many registers were looked up.
- Panfrost and Mesa — Mali graphics without closed drivers.
- Erik Faye-Lund — the encoding of the G71's own derivative instructions (DELTA, DAVG), his Mesa commit, which our Mesa carries as he wrote it (`packaging/mesa`).

## Authors

- [chelovechishee](https://github.com/chelovechishee) — author.
- Claude (Anthropic), in Claude Code — co-author of the code, patches and
  documentation; named in the patches themselves (`Co-Authored-By`). Special
  thanks for the huge work on the translation (the documentation, changelog
  and interface strings were translated into English by Claude) and on the
  system's graphical shell: the GNOME Shell extension that fits the desktop
  to a touch screen — the top bar, quick settings, the on-screen keyboard,
  the power menu, face unlock.

## License

© chelovechishee. GPL-2.0-or-later ([LICENSE](LICENSE)); the kernel
patches GPL-2.0-only, patches to other projects (mutter, Settings,
Snapshot, Resources, libcamera, Mesa) under those projects' licences
([REUSE.toml](REUSE.toml)), one Mesa patch by Erik Faye-Lund (Arm Ltd., MIT); the licence texts are in `LICENSES/`. The
drivers ported from Samsung's GPL kernel (SCSC Wi-Fi and Bluetooth, ABOX,
COD3035X) stay GPL-2.0-only and keep Samsung's copyright and authorship
notices. [NOTICE](NOTICE) says where they come from and lists what the
build fetches from others (Linux and its libfdt, BusyBox, the keyboard's
word list) with their licences; our packages carry theirs in
`/usr/share/doc/PACKAGE/copyright`.

## Trademarks

Ubuntu is a registered trademark of Canonical Ltd.; Samsung and Galaxy are
trademarks of Samsung Electronics Co., Ltd. This project is not affiliated
with, endorsed by or sponsored by Canonical or Samsung.
