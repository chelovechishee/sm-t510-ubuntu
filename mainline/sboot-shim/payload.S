// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * What the shim carries: our DTB (layout.py checked it, /chosen made by
 * fdtput) and the kernel Image, byte for byte. Both 4 KiB aligned in the
 * payload (shim.lds); the files come from the build directory (-Wa,-I).
 */
	.section .payload.dtb, "a"
	.globl	shim_dtb
	.balign	4096
shim_dtb:
	.incbin	"ours.dtb"

	.section .payload.image, "a"
	.globl	shim_image
	.balign	4096
shim_image:
	.incbin	"Image"
