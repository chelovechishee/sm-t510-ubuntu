/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * S-Boot's charging mode, carried over to our command line (SPEC.md, 3.2).
 * Plain C over libfdt: the shim and the PC's unit test (test/) build it.
 */
#ifndef SHIM_CHARGER_H
#define SHIM_CHARGER_H

#include <stdint.h>

/* DRAM, where S-Boot's DTB must lie, and the largest DTB taken from it */
#define SBOOT_DRAM_START 0x80000000ULL
#define SBOOT_DRAM_END 0x100000000ULL
#define SBOOT_DTB_MAX (1U << 20)

/*
 * 1 when the device tree S-Boot passed in x0 says androidboot.mode=charger
 * in its /chosen/bootargs; 0 for anything else, a pointer outside DRAM, a
 * blob without the FDT magic or larger than 1 MiB included. phys is x0,
 * blob where it can be read (the same address on the tablet).
 */
int sboot_charger(uint64_t phys, const void *blob);

/*
 * Turns "t510.boot=normal" in our DTB's /chosen/bootargs into
 * "t510.boot=charge" in place (the same length). Returns 1 when it did,
 * 0 when there is no such word.
 */
int mark_charge(void *dtb);

#endif
