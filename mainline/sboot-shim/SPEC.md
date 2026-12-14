# S-Boot shim: specification

Clean-room step 1 of 2. This file describes what a small first-stage program
must do so that Samsung's S-Boot on the SM-T510 (Exynos 7904) starts a
mainline arm64 Linux `Image` with a device tree of our choosing. It describes
behaviour and interfaces only. Whoever implements it works from this file,
the Linux documentation and the hardware facts below, not from any earlier
implementation.

## 1. The boot chain

```
S-Boot -> boot.img "kernel" = shim (code + our DTB + Image) -> Linux Image
          boot.img "ramdisk" = initramfs.cpio.gz (S-Boot places it itself)
```

The shim is the `--kernel` payload of an Android boot image. S-Boot loads it,
jumps to it, and the shim moves the real kernel into place and enters it.
S-Boot's own device tree and command line are not given to Linux.

## 2. What S-Boot does (the shim's entry contract)

| Fact | Source |
|---|---|
| Boot image: Android header **v1**, page size 2048, base `0x10000000`, kernel offset `0x8000`, ramdisk offset `0x01000000`, tags offset `0x100`, os_version 11.0.0, patch level 2023-01. S-Boot accepts this for BOOT and RECOVERY. | `mainline/make-boot.sh`; `docs/maintenance.md` |
| The header's load addresses are not where things end up: the payload runs from DRAM, and its load address has not been measured. The shim must be **position-independent** (PC-relative addressing only, no absolute address of its own data). | observed: the existing payload uses PC-relative addressing only and boots from BOOT and RECOVERY |
| Entry is the **first byte** of the payload. | observed |
| `x0` holds the physical address of **S-Boot's own DTB**, whose `/chosen/bootargs` holds the header command line plus S-Boot's `androidboot.*` parameters. Other registers carry nothing the shim needs. | our measurement: the charging-mode feature (section 3.2) works on the tablet by reading it |
| A usable stack pointer is set (a C payload that uses the stack runs). The shim should still set up its own small stack inside its own image rather than depend on it. | observed |
| MMU and D-cache are effectively off: the existing payload writes MMIO and the kernel copy by physical address with no cache maintenance, and Linux comes up. Exception level is **not recorded** in our docs; the shim must work at EL1 or EL2 and must not change EL. FP/SIMD trap state is unknown: use general-purpose registers only. With the MMU off all data accesses are Device memory: **no unaligned accesses**. | observed; Arm architecture |
| The ramdisk from the boot image is always placed at physical **`0x89000000`**, length = the header's ramdisk size, regardless of the header's ramdisk address. | original's default; confirmed by every boot of ours |
| S-Boot leaves the display running: framebuffer at **`0xEC000000`**, 1200x1920, XRGB8888, stride 4800 bytes. | `mainline/README.md` "Display" (DECON0 register read) |
| S-Boot puts the ECT table at **`0x90000000`** (`PARA002s`, 0x19000 bytes); the ACPM firmware reads it later. Overwriting it crashed ACPM (`hard_fault`). | `mainline/README.md` |
| Secondary CPUs are not touched; Linux brings them up through PSCI (`enable-method = "psci"` in our DT). | our DT |

## 3. What the shim must do

In this order (the order of 3.1-3.3 does not matter; the copy and jump come last):

### 3.1 Optional framebuffer mark (bring-up aid)
When enabled at build time with an address (we use `0xEC000000`), fill the
first 160 rows of that framebuffer (1200 px x 160 rows, 4 bytes per pixel,
32-bit stores) with opaque green `0xFF00FF00`. It proves the shim got
control. Off by default; `make-boot.sh` turns it on with its own `FB_MARK=1`.

### 3.2 Charging mode carried over
S-Boot starts the kernel in its **charging mode** when a charger powered the
tablet on, or after a reset that S-Boot did not see as a reboot (3.3). The
only sign is the string `androidboot.mode=charger` in S-Boot's DTB command
line.

- Validate `x0` before reading it: inside DRAM (`0x80000000`-`0xFFFFFFFF`),
  FDT magic `0xD00DFEED` (big-endian) at offset 0, `totalsize` (big-endian,
  offset 4) at most 1 MiB and inside DRAM. If not valid, assume normal boot.
- If S-Boot's DTB contains `androidboot.mode=charger` (searching the bytes of
  the blob is enough; reading `/chosen/bootargs` properly is better), change
  the token `t510.boot=normal` in **our** DTB's `/chosen/bootargs` to
  `t510.boot=charge`, in place. Both are 16 bytes, so no DTB structure
  changes. If our command line has no such token, change nothing.
- Interface: `initramfs/init` shows the charging screen (`t510-charger`) when
  `/proc/cmdline` contains `t510.boot=charge`; `make-boot.sh` always puts
  `t510.boot=normal` at the end of the command line.

### 3.3 Reboot reason reset
On every boot write two 32-bit registers of the PMU (base `0x11C80000`):

| Register | Address | Value | Meaning to S-Boot |
|---|---|---|---|
| INFORM2 | `0x11C80808` | `0x12345678` | "power reset" = the next reset is a reboot, so a reboot with a charger in starts the system, not the charging mode |
| INFORM3 | `0x11C8080C` | `0x12345670` | reboot reason "unknown/normal" = the next reset starts BOOT, not RECOVERY or Download |

Why: Linux shutdown on a charger asks for `reboot charge`, and our PMU driver
(kernel patch 0053) then clears INFORM2 so S-Boot enters charging mode; the
DT's `syscon-reboot-mode` (patch 0002) writes INFORM3 for `recovery`
(`0x12345674`) / `download` (`0x12345671`). The shim restores the defaults so
one such request affects one reset only. (Clearing INFORM3 did not cure
S-Boot's own recovery loop, see `mainline/README.md` "Pitfalls"; it is still
written.) Sources: values and names from Samsung's GPL kernel `sec_reboot`
code, as used in our patches 0002 and 0053.

### 3.4 Place the kernel
- Read the arm64 Image header (`Documentation/arch/arm64/booting.rst`): magic
  `ARM\x64` at offset 0x38, `text_offset` (u64 LE at 0x08), `image_size`
  (u64 LE at 0x10), flags (u64 LE at 0x18). Prefer doing these checks at
  build time and failing the build on a bad header or big-endian flag.
- Copy the Image to **2 MiB-aligned base `0xA0000000` + `text_offset`**
  (`text_offset` is 0 for 7.3). Copy exactly the Image's file length (the
  original copied a fixed 32 MiB, reading past its end; not wanted). The
  kernel zeroes its own BSS; `[base, base + image_size)` must be free RAM.
  `0xA0000000` is chosen because it is inside the first memory bank and clear
  of every reserved region (ECT `0x90000000`, ramoops `0x91500000`, TIMA
  `0xB8000000`), of the ramdisk and, as far as observed, of the payload.
  `0x90000000` must never be used (ECT).
- The destination address is a build option (default `0xA0000000`).

### 3.5 Our DTB
- Built from the kernel's `exynos7904-gta3xlwifi.dtb` with `/chosen` gaining
  (or overriding): `bootargs` = the command line; `linux,initrd-start` =
  `0x89000000`; `linux,initrd-end` = `0x89000000 + ramdisk size`
  (exclusive end, as Linux reads it). One 32-bit cell each is what the
  current images carry and Linux accepts it. Every other node, including
  `/chosen/framebuffer@ec000000` and `/reserved-memory`, stays as in the
  input.
- At run time the DTB must be 8-byte aligned, at most 2 MiB, inside the DT's
  memory banks (`0x80000000`+`0x3DD00000`, `0xC0000000`+`0x40000000`), and
  outside the kernel's `image_size` window, the ramdisk and reserved regions.
  Leaving it inside the payload is fine if it sits at an aligned offset
  (4 KiB recommended); copying it next to the kernel is also fine.

### 3.6 Hand over to Linux (booting.rst)
- Clean the kernel range (and the DTB if moved) to the Point of Coherency and
  invalidate the instruction cache, with barriers, before the jump. With
  caches off this is cheap and harmless; the original did none, so this
  exceeds it. No TLB maintenance is needed with the MMU off.
- Mask all of DAIF.
- Should the shim find the MMU or D-cache on at its current EL, it should
  clean the ranges and turn them off (identity mapping assumed) before the
  jump; otherwise it may assume they are off.
- Registers: `x0` = physical address of our DTB, `x1` = `x2` = `x3` = 0.
  Branch to `base + text_offset`. Never return.

## 4. Build interface

Inputs: kernel `Image` path; DTB path; command line string; ramdisk end
address (or ramdisk size); kernel destination (default `0xA0000000`);
optional framebuffer-mark address. Charging mode and reboot-reason reset are
always on for this tablet (they may be options, default on). Tools on the
PC: `aarch64-linux-gnu-` binutils/gcc, `dtc`/`fdtget`, `mkbootimg`; no root.

Output: one raw binary (no ELF header), code at offset 0, that `make-boot.sh`
passes to `mkbootimg --kernel` unchanged with the arguments listed in
section 2. Today `make-boot.sh` builds the old payload per image (because
the ramdisk end differs between `boot-mainline.img` and `boot-install.img`),
copies it to `mainline/out/` and runs `mkbootimg`; step 2 replaces the clone
and patch steps with a build of `mainline/sboot-shim/`, nothing else.

Limits: the whole boot.img must fit BOOT (32 MiB; RECOVERY is 45 MiB), and
`make-boot.sh` already checks this. The build should fail if the Image is
larger than the space it reserves, or if the destination window overlaps a
reserved region or the ramdisk.

## 5. Test criteria

On the PC (no QEMU, no tablet):
1. `unpack_bootimg` of the new image: header v1, page 2048, the addresses,
   os_version/patch level and cmdline as in section 2; ramdisk byte-identical
   to `out/initramfs.cpio.gz`; total size <= 32 MiB.
2. In the kernel payload: the first word is an instruction; our DTB is found
   (FDT magic at an 8-byte aligned offset) and the Image is present
   byte-identical to the input (compare the slice with `cmp`).
3. Dump the embedded DTB with `fdtget`/`dtc -O dts`: `/chosen/bootargs`
   equals the command line exactly and contains `t510.boot=normal` once;
   `linux,initrd-start` = `0x89000000`; `linux,initrd-end` - `0x89000000` =
   the header's ramdisk size; the dts minus `/chosen` is identical to the
   input DTB's.
4. Position independence: the linked object has no absolute relocations
   against shim symbols; disassembly shows no FP/SIMD register use and no
   literal holding an address inside the shim.
5. The charging decision as a host-built unit test, if the implementation
   allows it: fabricated S-Boot DTBs (made with `dtc`) with and without
   `androidboot.mode=charger`, a bad magic, an out-of-DRAM pointer; check our
   DTB comes out with `charge` only in the first case.

On the tablet, [U] tests (owner, after his "ready"):
1. **Normal boot** from BOOT (Download mode, `heimdall flash --BOOT`): the
   system comes up; `/proc/cmdline` is exactly the built command line with
   `t510.boot=normal`; `/sys/firmware/devicetree/base/chosen/linux,initrd-end`
   matches; cpufreq/ACPM work (ECT intact); with `FB_MARK=1` a green bar
   shows at the top first.
2. **Charging mode**: tablet off, plug a charger: the charging screen
   (`t510.boot=charge`); shutting down with a charger in also leads there.
3. **Reboot reason**: `reboot` with a charger in starts the system again
   (INFORM2 set), and a plain reboot starts BOOT, not RECOVERY.
4. **Rescue**: the same image in RECOVERY (the spare) starts with Volume Up +
   Power and boots Ubuntu; the next plain restart starts BOOT again
   (`t510-boot-image status`: S-Boot's log shows N after R).

## 6. Not needed from the original

- Waiting for the power key before booting (GPIO poll of the GPA1 data
  register `0x11CB0064`, bit 7, active low).
- Its default kernel destination `0x90000000` (collides with the ECT) and its
  placeholder initrd end `0x890FFFFF`.
- The fixed 32 MiB copy (copy the real length instead).
- Build-system workarounds (preprocessing a linker script with the kernel
  path in it, change-tracking stamp files).
