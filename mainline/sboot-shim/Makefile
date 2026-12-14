# SPDX-License-Identifier: GPL-2.0-or-later
# The S-Boot shim (SPEC.md): one raw binary for mkbootimg --kernel, made
# for one boot image (the ramdisk's size goes into its DTB).
#
#   make O=DIR KERNEL_SRC=TREE CMDLINE='...' RAMDISK_SIZE=N \
#        [DEST=0xA0000000] [FB=0xEC000000 [FB_MARK=1]]   -> DIR/shim.bin
#   make O=DIR KERNEL_SRC=TREE test                      the PC's unit test
#
# KERNEL_SRC: the kernel tree: its Image and DTB (or IMAGE=, DTB=) and its
# libfdt (scripts/dtc/libfdt, BSD-2-Clause OR GPL-2.0-or-later), compiled in.
# FB: the framebuffer S-Boot leaves on: a red bar there when the shim
# cannot go on; FB_MARK=1: a green bar as soon as it has control.
# Every build checks the result (verify.py): the Image and the DTB in the
# payload, /chosen, no absolute relocations, no FP/SIMD registers.

KERNEL_SRC ?= $(error KERNEL_SRC: the kernel tree)
IMAGE ?= $(KERNEL_SRC)/arch/arm64/boot/Image
DTB ?= $(KERNEL_SRC)/arch/arm64/boot/dts/exynos/exynos7904-gta3xlwifi.dtb
CMDLINE ?= $(error CMDLINE: the kernel command line)
RAMDISK_SIZE ?= $(error RAMDISK_SIZE: the ramdisk's size in bytes)
# S-Boot puts the ramdisk here whatever the header says (SPEC.md, 2)
RAMDISK_START ?= 0x89000000
DEST ?= 0xA0000000
FB ?=
FB_MARK ?= 0
O ?= out

CROSS_COMPILE ?= aarch64-linux-gnu-
CC := $(CROSS_COMPILE)gcc
LD := $(CROSS_COMPILE)ld
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump
READELF := $(CROSS_COMPILE)readelf
HOSTCC ?= cc
PYTHON ?= python3 -B

S := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
LIBFDT := $(KERNEL_SRC)/scripts/dtc/libfdt

# freestanding, position-independent (ADR only), general-purpose registers
# only, no unaligned accesses, no calls the compiler makes up on its own
CFLAGS := -Os -std=gnu11 -Wall -ffreestanding -nostdinc \
	-isystem $(shell $(CC) -print-file-name=include) \
	-I$(S)/include -I$(LIBFDT) -I$(O) -I$(S) \
	-mcmodel=tiny -fno-pic -fno-pie -mgeneral-regs-only -mstrict-align \
	-mbranch-protection=none -fno-stack-protector -fno-stack-clash-protection \
	-fno-builtin -fno-tree-loop-distribute-patterns -fno-jump-tables \
	-fno-common -fno-asynchronous-unwind-tables -fno-unwind-tables \
	-ffunction-sections -fdata-sections -U_FORTIFY_SOURCE
ASFLAGS := -ffreestanding -nostdinc -fno-pic -mbranch-protection=none -Wa,-I$(O)
LDFLAGS := -nostdlib -static --no-dynamic-linker --gc-sections --emit-relocs \
	--build-id=none -z noexecstack -z norelro --no-warn-rwx-segments

OBJS := $(O)/start.o $(O)/shim.o $(O)/charger.o $(O)/lib.o \
	$(O)/fdt.o $(O)/fdt_ro.o $(O)/payload.o

all: $(O)/shim.bin

$(O)/stamp-dir:
	mkdir -p $(O)
	touch $@

# our DTB: the kernel's, /chosen given the command line and the ramdisk
$(O)/ours.dtb: $(DTB) $(O)/stamp-dir FORCE
	cp $(DTB) $@.tmp
	fdtput -t s $@.tmp /chosen bootargs '$(CMDLINE)'
	fdtput -t x $@.tmp /chosen linux,initrd-start $(RAMDISK_START)
	fdtput -t x $@.tmp /chosen linux,initrd-end \
		$(shell printf '0x%x' $$(($(RAMDISK_START) + $(RAMDISK_SIZE))))
	mv $@.tmp $@

$(O)/Image: $(IMAGE) $(O)/stamp-dir
	ln -sf $(abspath $(IMAGE)) $@

$(O)/config.h: $(O)/ours.dtb $(O)/Image $(S)/layout.py $(S)/fdtread.py FORCE
	$(PYTHON) $(S)/layout.py --image $(O)/Image --dtb $(O)/ours.dtb \
		--ramdisk-start $(RAMDISK_START) --ramdisk-size $(RAMDISK_SIZE) \
		--dest $(DEST) $(if $(FB),--fb $(FB)) --fb-mark $(FB_MARK) -o $@

$(O)/%.o: $(S)/%.c $(O)/config.h
	$(CC) $(CFLAGS) -c -o $@ $<

$(O)/%.o: $(LIBFDT)/%.c $(O)/config.h
	$(CC) $(CFLAGS) -c -o $@ $<

$(O)/%.o: $(S)/%.S $(O)/config.h $(O)/ours.dtb $(O)/Image
	$(CC) $(ASFLAGS) -c -o $@ $<

$(O)/shim.elf: $(OBJS) $(S)/shim.lds
	$(LD) $(LDFLAGS) -T $(S)/shim.lds -o $@ $(OBJS)

$(O)/shim.bin: $(O)/shim.elf $(S)/verify.py
	$(OBJCOPY) -O binary $< $@.tmp
	$(PYTHON) $(S)/verify.py --bin $@.tmp --elf $< --image $(O)/Image \
		--dtb-in $(DTB) --dtb-ours $(O)/ours.dtb --cmdline '$(CMDLINE)' \
		--ramdisk-start $(RAMDISK_START) --ramdisk-size $(RAMDISK_SIZE) \
		--objdump $(OBJDUMP) --readelf $(READELF)
	mv $@.tmp $@

# the charging decision on the PC, with libfdt built for it and DTBs made by dtc
$(O)/test/charger-test: $(S)/test/charger-test.c $(S)/charger.c $(S)/charger.h \
		$(LIBFDT)/fdt.c $(LIBFDT)/fdt_ro.c
	mkdir -p $(O)/test
	$(HOSTCC) -O2 -Wall -I$(S) -I$(LIBFDT) -o $@ $(S)/test/charger-test.c \
		$(S)/charger.c $(LIBFDT)/fdt.c $(LIBFDT)/fdt_ro.c

test: $(O)/test/charger-test
	$(S)/test/charger-test.sh $(O)/test/charger-test $(O)/test

clean:
	rm -rf $(O)

FORCE:
.PHONY: all test clean FORCE
