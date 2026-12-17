# Updates and versions

How a fix, a new feature or a kernel security update gets from this
repository onto the tablets that already run the system.

The apt repository and the scripts `scripts/make-debs.sh` and
`scripts/publish.sh` named below came with 0.7.1; a tablet installed with
0.7.0 connects to the repository once (README.md, "Updates"). New installs
bring themselves up to date: `a13-first-update` (t510-updates) takes the
newest packages the first time the tablet is online, so the last image stays
good for every version after it that apt can bring. After that, updates
install by themselves on the charger (see "How updates arrive").

## Version numbers: x.y.z

| Part | What changes | How an installed tablet gets it |
|---|---|---|
| **x** — very large update | a new Ubuntu release as the base (26.04 → 28.04), a new partition layout, anything that does not upgrade in place | a new image, installed with `./install.sh` (erases the tablet's data); the release notes say so first |
| **y** — large feature update | a new piece of hardware working (Bluetooth, microphone, cameras), a new kernel line (7.3 → the next one), a larger change of the desktop | by itself on the charger, or `sudo apt full-upgrade`; a new image only when apt cannot bring it (see below) |
| **z** — security and bug fixes | a kernel stable release with security fixes, a bug fix in our services, scripts, desktop or programs | by itself on the charger, or `sudo apt full-upgrade` |

- Raising one part sets the parts after it to 0: 0.7.3 → 0.8.0 → 1.0.0.
- Every published update gets its own version: two fixes published on
  different days are two z versions, two fixes published together are one.
- The version is the top `## x.y.z — title` heading of
  [CHANGELOG.md](../CHANGELOG.md), and only that heading. The scripts read
  it from there, so there is nothing else to change by hand. `install.sh`
  (`RELEASE=`) names the newest version that has an image: it moves only
  with a new image.
- A new image comes with every x, and with a y only when apt cannot bring
  the change: files of `image/` (they are in no package), a new partition
  layout, or when the first update of a new install has grown too long.
  Everything else reaches new installs through `a13-first-update`, and
  making an image (a clean system from the tablet, a reinstall to test it)
  is not worth it for that.
- The kernel build counter (`uname -v`, `#N`) goes on counting every compile
  as before. It is not part of the project version.

## Packages

| Package | Contents | Version |
|---|---|---|
| `t510-support` | `overlay/` (services, udev rules, PipeWire, memory and swap, apt pins; up to 0.13.0 also the settings of Xorg, Xfce, LightDM and Onboard and their helpers) | the project version, `0.7.1` |
| `t510-desktop` | GNOME in place of Xfce (1.0.0): depends on GDM, GNOME Shell, our mutter, Settings, Snapshot, Resources and Mesa, the camera stack (our libcamera, its GStreamer and PipeWire plugins; up to 1.0.1 these were `t510-support`'s), and on the three modules below; `desktop/overlay/` but their files (GSettings defaults, the session's memory and CPU drop-ins, `/etc/xdg/monitors.xml`, the PIN's rules, the icon theme A13, `t510-desktop gnome`; Ptyxis as the terminal). Its install script sets `GSK_RENDERER=gl` in `/etc/environment` (GTK on the GPU) while our Mesa is installed, and `cairo` again with Ubuntu's or when the package goes. `t510-support`'s `t510-desktop-install.service` installs it once on tablets coming from Xfce, without recommends, with `t510-words-ru` and `t510-face` | the project version |
| `t510-shell` | the extension `a13-phone@a13`, the tablet's copy of the phone port's (`desktop/sync-extension.sh PHONE_TREE`, the source commit in `desktop/extension/SOURCE`), its schemas, translation and the tablet's defaults (`91-t510-a13-phone.gschema.override`), the root helper of its stats panel, `a13-gpu-top` (its D-Bus, systemd and polkit files, copied by the same script into `desktop/extension/system/`), and `a13-wallpaper-import` | the project version (a package of its own from 1.0.0; in the test builds 0.14.x, part of `t510-desktop`) |
| `t510-battery` | Settings › Battery: `a13-battery-report`, its sampler (`/usr/lib/a13-battery`) and its user timer | the project version (a package of its own from 1.0.0; in the test builds 0.14.x, part of `t510-desktop`) |
| `t510-wallpaper` | the lock screen's loops, `/usr/share/a13-wallpaper` (made by `desktop/a13-wallpaper-loops`, 49 MB installed) | its own number, `packaging/t510-wallpaper/version`: raise it when the loops change, so that other updates do not download them again |
| `t510-updates` | the automatic updates (see "How updates arrive"): the phone port's files (`updates/sync-updates.sh PHONE_TREE` copies them into `updates/phone/`, the source commit in `updates/SOURCE`) and the tablet's settings of them (`updates/overlay/`) | the project version |
| `t510-face` | face unlock: `a13-faced`, its engine and PAM step (`face/`); no model | the project version |
| `t510-words-ru` | the on-screen keyboard's word suggestions: the phone port's engine `a13-words` (the tablet's copy in `words/phone/`, `words/sync-words.sh PHONE_TREE`, the source commit in `words/SOURCE`), built for the tablet's Cortex-A73/A53, its user unit and D-Bus activation file, and its word list (200 000 Russian and 30 000 English words, 25 MB, CC BY-SA 4.0; made by `words/phone/data/build-data.sh`, not in git: `out/words/words.a13w`, checked against `packaging/t510-words-ru/words.sha256`). `t510-shell` recommends it | its own number, `packaging/t510-words-ru/version`: raise it when the engine or the list changes |
| `t510-kernel` | the boot image (`boot-mainline.img`: kernel, DTB, initramfs); its install script writes it to BOOT (`mmcblk0p15`), after a kernel that came up has gone to RECOVERY as the spare (see [When a kernel does not boot](#when-a-kernel-does-not-boot)) | kernel version + build, `7.3.0+66`; `7.3.0+66.1` for the same build in a boot image made again (`packaging/t510-kernel/build`) |
| `t510-archive-keyring` | the key the repository is signed with and its apt source | changes only with the key |
| `libcamera0.7`, `libcamera-ipa` | Ubuntu's libcamera with `camera/libcamera-0.7.0-t510.patch` (the CSIS in the simple pipeline, the sensors, software ISP fixes), `camera/libcamera-0.7.0-t510-still.patch` (full-size stills, tap to focus) and `camera/libcamera-0.7.0-t510-unwind.patch` (a start that fails for want of memory fails cleanly), built by `camera/build-libcamera.sh`; `t510-desktop` depends on this version or newer (raise its `>=` with each `+t510.N`), so Ubuntu's never takes its place | Ubuntu's version + `+t510.N`, `0.7.0-1ubuntu2+t510.8` |
| `libmutter-18-0`, `gir1.2-mutter-18` | Ubuntu's mutter with `packaging/mutter/*.patch` (a crash on a touch whose surface went away, menus that fit nowhere), built by `packaging/mutter/build-libmutter.sh` into `out/mutter/` | Ubuntu's version + `+t510.N`, `50.1-0ubuntu2.6+t510.2` |
| `mesa-libgallium`, `libegl-mesa0`, `libgbm1`, `libglx-mesa0`, `libgl1-mesa-dri`, `libgbm-dev` | Ubuntu's Mesa with `packaging/mesa/mesa-kusma-560899f1-g71-delta-davg.patch` (Erik Faye-Lund's Mesa commit: the G71's DELTA and DAVG instructions), `packaging/mesa/mesa-26.2-g71-delta-derivatives.patch` (ours: shader derivatives on the Mali-G71 from them, for GTK's text and rounded corners) and `packaging/mesa/mesa-26.2-g71-no-wide-afbc-rt.patch` (ours: 16x16 AFBC, not 32x8, for render targets on Mali v6, against black squares at a window's right and bottom edge), built by `packaging/mesa/build-mesa.sh` into `out/mesa/debs/`; only `libgallium` is rebuilt, the other five are Ubuntu's files with the new version (they depend on each other by exact version). The image installs `libgbm-dev` only over Ubuntu's | Ubuntu's version + `+t510.N`, `26.2.4-1ubuntu1~26.04.1+t510.4` |

The desktop's modules came out of `t510-desktop` in 0.15.0, a test build
before 1.0.0 (no published version had `t510-desktop`), under the same
paths: each `Replaces` and `Breaks` `t510-desktop (<< 0.15.0~)`
(`MODULES` in `make-debs.sh`) and the new `t510-desktop` depends on them, so
`apt full-upgrade` (or the automatic updates) from 0.14.x moves their files
over without a conflict and removes nothing. Conffiles (`/etc`) stayed in
`t510-desktop`; a file that moves between packages later needs the same
pair of fields, and a conffile that moves `dpkg-maintscript-helper`
(`rm_conffile`/`mv_conffile`).

The files of `image/` are in no package: they change on the tablet itself
(the hardware name) or act on the first start only (the account's
session and automatic login, the language packs), so a change to them
reaches new installs only. A fix that installed tablets need goes into `overlay/`.

The repository holds only these. Ubuntu's packages come from Ubuntu's
archive as on any Ubuntu system. Our own packages own no file of Ubuntu's, and
Ubuntu's kernel packages (`linux-image-*`, `linux-generic`, `flash-kernel`)
are pinned off: they cannot reach the BOOT partition.

A package of Ubuntu's that we have to replace is Ubuntu's version with a
suffix, pinned above Ubuntu's (`overlay/etc/apt/preferences.d/`: `Pin:
origin` of our repository, priority 1001). So far those are libcamera
(`0.7.0-1ubuntu2+t510.8`, `preferences.d/t510-libcamera`), mutter, Settings, Snapshot, Resources
and Mesa (`preferences.d/t510-gnome`). Each Ubuntu update of one of them
then needs our rebuild on top (the build script's comments say what it
needs), or the tablets keep the old one: the pin holds ours also against a
newer version of Ubuntu's, security updates included.
`make-debs.sh` copies them into `out/debs/` (`camera/build-libcamera.sh`
leaves libcamera's there itself), and `publish.sh` publishes them with ours.
Avoid more of these while there is another way. Mesa is the one Ubuntu
updates most often (see [Mesa](#mesa)).

## A fix, step by step

1. **Reproduce** the bug on your own tablet (or from the reporter's logs:
   `./install.sh --logs`).
2. **Fix** it in this repository: `overlay/`, `tools/`, `initramfs/`, or the
   kernel tree (see [Kernel updates](#kernel-updates)).
3. **Build the packages:** `scripts/make-debs.sh` → `out/debs/`.
4. **Install them on your tablet the way users will get them**, not by
   copying files by hand:
   `scp out/debs/*.deb tablet:` and `sudo apt install ./t510-*.deb`.
   Restart the tablet when the kernel changed. Check the fix and the
   [checklist](#checklist).
5. **CHANGELOG.md:** a new `## x.y.z — title` section on top. List the
   change in the users' words, plus the kernel builds (`Builds:` with #N)
   when the kernel changed.
6. **Commit and push**: one commit per published version, its subject saying
   what changed.
7. **Publish:** `scripts/publish.sh` signs the packages you tested and puts
   them into the apt repository. The tablets install them by themselves the
   next time they are on the charger, or with `sudo apt full-upgrade` at
   once. New installs take them the first time they are online
   (`a13-first-update`).
8. For **every version**, x, y and z, a GitHub release (tag `vx.y.z`)
   whose notes are the version's CHANGELOG section, so everything that came
   out shows on the project page; README.md changes with it wherever the
   version changes what it says.
   With a new image (see "Version numbers"): README.md, "Building", then
   `scripts/make-release.sh`, and its files go to the release; the image
   carries the same packages, installed. `./install.sh --dry-run` goes
   through the PC's part of an install with them (with
   `T510_RELEASE_URL=file://.../out/release` and the builds moved aside, the
   release's own files) without a tablet. Without one, the release is the
   tag and the notes only, and says which image a new install starts from.

Only the files you tested get published. That is why packages are built
on this PC and never by a CI service after the push.

## Kernel updates

Our kernel is not Ubuntu's: its security fixes come from the stable releases
of the 7.3 line on [kernel.org](https://www.kernel.org/), never with Ubuntu's
updates. Watch the stable announcements (kernel.org, the `linux-stable`
mailing list) and take each new 7.3.N, at least the ones that fix CVEs.

1. Keep the current tree aside: `mv src/linux-7.3 src/linux-7.3-prev`.
2. `VER=7.3.N` in `mainline/build-kernel.sh`, then run it: it downloads that
   release, makes a new tree and applies `mainline/patches/` on top. If a
   patch does not apply, fix it in the new tree (compare with the old one)
   and run `mainline/export-patches.sh`.
3. `mainline/make-boot.sh initramfs` (and `INSTALL=1` for the installer
   image, for an image release). Without the argument it packs the bring-up
   initramfs, which stops after printing its report; `make-debs.sh` refuses
   that image.
4. Try it on your tablet first without a package: copy the boot image over
   and `dd` it to `/dev/mmcblk0p15`, restart. Keep the previous image on the
   PC.
5. If it works through the [checklist](#checklist), go on from step 3 of
   [A fix, step by step](#a-fix-step-by-step) (z version). Installed as a
   package, the kernel you ran before goes to RECOVERY first: try the way
   back once, Volume Up + Power must start it (below).

The 7.3 line gets stable releases only for a while. When it reaches its end
(kernel.org marks it EOL), the patches move to the next kernel line,
preferably a long-term one: that is a y update with a full check, not a
routine one.

### When a kernel does not boot

`t510-kernel` writes BOOT with `t510-boot-image`, which keeps two images in
`/var/lib/t510`:

- `boot-good.img`: the last kernel that booted and reached multi-user.
  `t510-boot-confirm.timer` keeps it two minutes into a boot, once
  `boot-ok.service` has removed the initramfs's `/.boot-attempt` and the
  kernel has brought up the battery (a power supply of type `Battery`) and
  `s2mu005-charger`; an install also keeps the running kernel first when
  that boot came up.
- `boot-previous.img`: what BOOT held before the last write.

and a spare kernel in RECOVERY (1.0.0 on, below). `sudo t510-boot-image
status` shows the running kernel, BOOT, RECOVERY and the kept images.
A kernel that starts but misbehaves (no Wi-Fi, no screen) goes back with

```bash
sudo t510-boot-image rollback        # boot-good.img; "rollback previous" for the other
```

and a restart; RECOVERY keeps its spare.

#### The spare kernel in RECOVERY

The phone port's way back, on the tablet:

- **What it is.** A boot image of ours that came up on this tablet
  (confirmed, as `boot-good.img` above), in the RECOVERY partition
  (`mmcblk0p16`, 45 MiB, found by its partition label). S-Boot starts
  RECOVERY instead of BOOT when the tablet is switched on with Volume Up +
  Power. The image is the one BOOT had, byte for byte: S-Boot loads RECOVERY
  the same way (Android header v1, the same base and patch level as
  Samsung's recovery; vbmeta has verification off and names no recovery),
  and the S-Boot shim (`mainline/sboot-shim`) ignores S-Boot's device tree
  and command line from either, so the kernel gets our command line and starts Ubuntu from
  `userdata` as from BOOT.
- **When it is written.** Before an install writes a new kernel to BOOT,
  RECOVERY gets the kernel BOOT holds, when that one came up here: the
  spare is the kernel the tablet ran before the update, never an untested
  one. BOOT is written only while RECOVERY holds a kernel that came up. A
  tablet without one (the first kernel update after 1.0.0, or within two minutes
  of a start, before the running kernel is confirmed) leaves BOOT alone,
  records the new kernel (`boot-deferred`, `status` says "waiting") and
  `t510-boot-confirm` writes the spare and then BOOT two minutes into the
  next boot that comes up. `sudo t510-boot-image spare` writes the spare at
  once. RECOVERY is written whole (the image, then zeros), read back past
  the page cache and compared by SHA-256, written a second time when it
  differs, and else what it held is put back. When even that does not read
  back, the command says that RECOVERY is half written, `recovery-writing`
  stays (`status` names it), BOOT is not written, and the next install or
  `spare` writes RECOVERY again.
- **Samsung's recovery.** Until the first spare, RECOVERY held Samsung's
  stock recovery (T510XXU5CWA1, its kernel 4.4.177, signed). Nothing of
  ours used it. The first spare keeps it whole in
  `/var/lib/t510/recovery-stock.img` (it is also the `recovery.img` of the
  stock firmware, and going back to Android flashes the whole firmware
  anyway). `sudo t510-boot-image spare stock` puts it back; then there is
  no spare until the next kernel update writes one again.
  `T510_KERNEL_SPARE=no` in `/etc/default/t510-kernel` (a file of your
  own) leaves RECOVERY alone for good and writes BOOT without a way back,
  as before 1.0.0.
- **How to start it.** Switch the tablet off (the power menu; when it
  hangs, hold Volume Down + Power for 7 to 10 seconds until the screen goes
  dark). Then hold Volume Up + Power until the Samsung logo shows, and let
  go. The unlocked bootloader's warning comes as on every start. If the
  tablet starts BOOT's kernel instead, try again with the USB cable in
  (some Samsung bootloaders of Android 11 want it).
- **Back to normal.** Two minutes into a start of the spare,
  `t510-boot-confirm` sees that the running kernel is RECOVERY's. When BOOT
  holds a kernel that never came up here, it writes the spare to BOOT
  (that kernel is kept as `boot-previous.img` and listed in `boot-failed`:
  installs leave it out of BOOT, `t510-boot-image install --force` writes
  it anyway), so plain restarts start the spare from BOOT and the tablet is
  back where it was before the update; the next published kernel comes as
  usual. When BOOT holds a kernel that came up here (the spare started by
  hand), BOOT is left alone and the next plain restart starts it. Starting
  the spare while a new kernel waits untried in BOOT counts as that kernel
  not coming up.
- **S-Boot's recovery loop.** In the bring-up, a kernel in RECOVERY
  started with `reboot recovery` came back after every reset, until
  Samsung's recovery ran and was left with "Reboot system now"
  ([mainline/README.md](../mainline/README.md), "Pitfalls"). Nothing of
  ours restarts with the argument `recovery`; never do. The keys are
  S-Boot's other way into RECOVERY, and the owner's test checks that a
  plain restart after it starts BOOT again: `status` shows S-Boot's own
  log of its last starts (in `param`: N BOOT, R RECOVERY, as we read it)
  and the command in `misc`. If every restart keeps starting the spare:
  `sudo t510-boot-image spare stock`, restart, and leave Samsung's recovery
  with "Reboot system now"; the spare is written again with the next kernel
  update.
- **The rescue mode.** A kernel that got as far as the initramfs and failed
  later leaves `/.boot-attempt`; the next start, the spare's too, goes to
  the rescue mode once (below), which stays there. A forced reset (Volume
  Down + Power) followed at once by Volume Up + Power starts the spare
  again, now into Ubuntu. (The phone's initramfs counts failed starts per
  kernel build, so the spare skips that; on the tablet it is a change of
  the boot image, for the next kernel build.)
- **Identity.** A kernel is told by its banner (`uname -v` and the build
  date). The same build packed twice (another initramfs) in BOOT and
  RECOVERY cannot be told apart: mark-ok then confirms nothing and writes
  nothing. A new kernel is a new build.

A kernel whose boot does not reach multi-user ends in the initramfs rescue
mode on the next start (once; the start after that tries the kernel again):
from its shell (telnet 172.16.42.1 over USB, Ubuntu's root file system is
mounted at `/newroot`)

```bash
dd if=/newroot/var/lib/t510/boot-good.img of=/dev/mmcblk0p15 bs=1M conv=fsync && reboot -f
```

Only when neither BOOT's kernel nor the spare starts, the PC:

```bash
heimdall flash --BOOT boot-mainline.img
```

in Download mode, with the boot image of the last version that worked
(every release page has one, or `boot-good.img` copied off the tablet).

#### If the tablet loops on the Samsung logo

On 15 Dec 2026 the owner's tablet showed the Samsung logo again and again:
our kernel reset the tablet at once on every start, and forced resets did
not end it. The cause is unknown. What ended it, in this order:

1. **Stop force-resetting.** It did not help.
2. **Have Samsung's recovery on the PC.** The tablet keeps it in
   `/var/lib/t510/recovery-stock.img` since its first spare (above); copy it
   off beforehand, while the tablet still works (the file is root's only):

   ```bash
   sudo install -m 644 /var/lib/t510/recovery-stock.img ~/   # on the tablet
   scp tablet:recovery-stock.img .                           # on the PC
   ```

   It is also the `recovery.img` of the stock firmware T510XXU5CWA1
   (`recovery.img.lz4` in its AP file, `lz4 -d` unpacks it).
3. **Download mode**, the USB cable plugged into the PC: hold Volume Down +
   Power until the screen goes dark, then at once hold Volume Up + Volume
   Down; on the warning screen press Volume Up (as `install.sh` says).
4. **Flash Samsung's recovery to RECOVERY:**

   ```bash
   heimdall flash --RECOVERY recovery-stock.img
   ```

   (on a working tablet `sudo t510-boot-image spare stock` does the same).
5. **Start it.** It may come up by itself after the flash; if not, switch
   the tablet off (Volume Down + Power until the screen goes dark) and hold
   Volume Up + Power until the Samsung logo shows.
6. **Choose "Power off" in its menu** (volume keys move, Power selects).
   This real power-off is what cleared the state in which our kernel reset
   at once.
7. **Start the system:** power on, or start Samsung's recovery again
   (Volume Up + Power) and choose "Reboot system now".
8. **The spare back:** RECOVERY now holds Samsung's recovery, so there is
   no spare. Two minutes into a start that came up, write it again:

   ```bash
   sudo t510-boot-image spare
   ```

## Checklist

On your own tablet, after the change and after a restart:

- it boots to the login screen; `uname -v` shows the new build when the
  kernel changed;
- touch, the on-screen keyboard, rotation (the speakers' left and right with it);
- Wi-Fi, sound from the speakers, brightness, the charging indicator;
- the GPU desktop (Panfrost; `glxinfo -B` does not say llvmpipe);
- the power key (short press, held: the power menu);
- after a kernel update: `sudo t510-boot-image status` names the new kernel
  in BOOT, "came up here", and the one before it in RECOVERY as the spare;
- `systemctl --failed` is empty; `journalctl -b -p err` holds nothing new;
- after the package update: `apt upgrade` asked no questions about
  configuration files that you did not change yourself.

## How updates arrive

As on the phone port, with its files (`t510-updates`):

- `unattended-upgrades` (`apt-daily-upgrade.timer`) installs, only on the
  charger (`ConditionACPower`, and `on_ac_power` of powermgmt-base between
  its steps) and never over a metered connection, Ubuntu's security updates
  and everything of our repository (Origin `sm-t510-ubuntu`, suite
  `resolute`: `/etc/apt/apt.conf.d/52t510-unattended-upgrades`), the kernel
  too; never a restart: a new kernel starts with the next one. dpkg keeps a
  conffile the person changed (`--force-confold`; ours lands beside it as
  `.dpkg-dist`).
- Before each run `a13-update-snapshot` keeps the package versions and
  `/etc` in `/var/backups/a13-updates` (the last 10); `sudo a13-updates`
  shows what changed and puts the old versions back
  (`apt-daily-upgrade.service.d/10-a13.conf`, which also keeps the tablet
  awake while they install).
- `a13-first-update.service`: the first time a new install is online (at
  boot, and from NetworkManager's dispatcher), once, on the battery too
  from 50 %; it is done when it succeeded or unattended-upgrades has run.
  `a13-first-update status` says what it waits for.
- Nothing pops up: update-notifier does not start with GNOME
  (`/etc/xdg/xdg-gnome/autostart/update-notifier.desktop`, `Hidden`), its
  keys say no notices and no Software Updater every 7 days
  (`92-t510-updates.gschema.override`), and Software Updater is hidden in
  the app grid. Ubuntu's other updates (not security) stay by hand:
  `sudo apt update && sudo apt full-upgrade`.
- The kernel too, as on the phone: `t510-boot-image` writes BOOT only
  while RECOVERY holds the spare, a kernel that came up on that tablet
  (Volume Up + Power starts it; [When a kernel does not
  boot](#when-a-kernel-does-not-boot)); without one the new kernel waits
  for the next boot that comes up. A kernel published here still reaches
  every tablet on its next charge, so it goes through the checklist on the
  maintainer's tablet first, as everything else.

## Ubuntu's own updates

Ubuntu's updates come to the tablets as on any Ubuntu, security ones by
themselves (unattended-upgrades, above). Updates of the X server, PipeWire,
GDM or GNOME (gnome-shell, GTK) can break something of ours. Install them on your own tablet
the day they come and go through the checklist. A breakage found that way is
a z fix of ours. Ubuntu's updates of the packages we build ourselves (mutter,
Settings, Snapshot, Resources, libcamera, Mesa) reach no tablet until we
rebuild ours on top of them (above, "Packages").

### Mesa

Our Mesa (`packaging/mesa/`) replaces six of Ubuntu's packages, pinned
(`preferences.d/t510-gnome`), and `t510-desktop` depends on it and has GTK
draw with it (`GSK_RENDERER=gl`): Ubuntu's computes the G71's shader
derivatives wrong, and GTK4's text, rounded corners and shadows come out
invisible or blurred with it. So no tablet takes Ubuntu's Mesa: every
Ubuntu update of Mesa, a security one too, waits until we rebuild ours on
top of it. Look for one whenever Ubuntu's updates come
(`apt-cache policy mesa-libgallium` on the tablet lists Ubuntu's newer
version at priority 500 above ours, the candidate at 1001), and then:

1. In `packaging/mesa/build-mesa.sh`: `UBUNTU_VER` the new version;
   `SRC_SUMS` the sums of its source (the SHA-256 of the `.dsc` file in
   `pool/main/m/mesa/` of archive.ubuntu.com and the two sums the `.dsc`
   lists in `Checksums-Sha256`); `DEB_SUMS` the SHA-256 of Ubuntu's six
   arm64 packages of that version (`main/binary-arm64/Packages` of
   `resolute-updates` or `resolute-security` on ports.ubuntu.com, whose
   `InRelease` is signed); `LLVM_VER` and `LLVM_SUMS` if Ubuntu's
   `mesa-libgallium` now depends on another `libllvmNN`; `T510REV` stays
   1 (it counts our rebuilds of one Ubuntu version).
2. `packaging/mesa/build-mesa.sh`: it stops if a patch no longer
   applies. Erik Faye-Lund's `mesa-kusma-560899f1-g71-delta-davg.patch`
   (the encoding of DELTA/DAVG in `ISA.xml`, their scheduling and helper
   metadata) stays as he wrote it: once Mesa has his commit, drop the file;
   if it no longer applies, take his commit's newer version. Port ours,
   `mesa-26.2-g71-delta-derivatives.patch` (quirk `BIFROST_NO_CLPER` in
   `bi_quirks.h`, `bi_emit_derivative_delta` in `bifrost_compile.c`), to
   the new source, and `mesa-26.2-g71-no-wide-afbc-rt.patch` (the choice
   of modifier in `panfrost_resource_create_with_modifiers`,
   `pan_resource.c`). The six packages land in `out/mesa/debs/` with
   `SHA256SUMS`.
3. First without installing: `packaging/mesa/test-mesa-g71.sh --prepare`
   on the PC puts the test into `out/mesa/tablet-test/`; copied to the
   tablet, `bash test-mesa-g71.sh` there runs `gles-deriv-exact` (all
   cases) with the new library through `LD_LIBRARY_PATH` and checks the
   kernel log for GPU faults. Then install them on your own tablet
   (`sudo apt install ./mesa-libgallium_*.deb ./libegl-mesa0_*.deb ./libgbm1_*.deb
   ./libglx-mesa0_*.deb ./libgl1-mesa-dri_*.deb`, and `./libgbm-dev_*.deb`
   where Ubuntu's is installed; on a tablet that holds Mesa, add
   `--allow-change-held-packages`, then `sudo apt-mark hold` the six
   again: apt drops the hold, and the pin of 1001 on our apt would take
   Mesa back down to the version published there), log out and in, and
   check: the text,
   rounded corners and shadows of GTK4 apps (Settings, Files; GTK draws
   with `gl`), `glxinfo -B` names Panfrost; `tools/gpu/gsk-render-all.sh`
   (a node scene of `tools/gpu/gsk-testnodes.py`) draws with `gl` what it
   draws with `cairo`; `tools/gpu/gles-deriv-exact.c` agrees.
4. `scripts/make-debs.sh` takes the newest build of `out/mesa/debs/`
   (`MESA_DEBS=DIR` for another directory) and makes `t510-desktop` depend
   on that version; then a z version in CHANGELOG.md and `publish.sh`, as
   in [A fix, step by step](#a-fix-step-by-step).

Never unpin Mesa or publish Ubuntu's in its place: `t510-desktop` would
set `GSK_RENDERER` back to `cairo` with Ubuntu's (GTK on the CPU), but
only when it is configured again.

## Bug reports

GitHub issues. Ask for:

- `uname -v` and `dpkg -l 't510-*'`;
- what happens and since when (after which update);
- the logs: `./install.sh --logs` on the PC (it changes nothing on the
  tablet) or `journalctl -b` from the tablet.

## The signing key

The repository is signed with a key of its own: the public part goes into
`t510-archive-keyring`, the private part stays on the maintainer's PC.

- Keep a copy of the private key off the PC (a USB stick in a drawer).
  Without it no tablet accepts an update anymore until its owner installs a
  new key by hand.
- If the key expires, extend it before it does, then publish a new
  `t510-archive-keyring`.
- A key that leaked is replaced at once: a new `t510-archive-keyring`
  carrying both keys, signed with the old one, then only the new key.
