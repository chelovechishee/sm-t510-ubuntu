// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * The shim's entry: the first byte of the boot image's kernel payload,
 * where S-Boot jumps with its own DTB in x0 (SPEC.md, 2). PC-relative
 * addressing only: S-Boot's load address is not known.
 *
 * Interrupts masked, a stack of our own, then shim_main() (shim.c), which
 * returns our DTB in x0 and the kernel's entry in x1. Then the hand-over of
 * Documentation/arch/arm64/booting.rst: MMU and D-cache off at the current
 * exception level (the level itself is left as it is), no stale
 * instructions, x0 = DTB, x1 = x2 = x3 = 0.
 */
#define SCTLR_M (1 << 0)
#define SCTLR_C (1 << 2)

	.section .text.entry, "ax"
	.globl	_start
	.globl	shim_start
_start:
shim_start:
	msr	daifset, #0xf		// Debug, SError, IRQ, FIQ
	mov	x19, x0			// S-Boot's DTB
	adr	x1, shim_stack_top
	and	x1, x1, #~15
	mov	sp, x1
	mov	x0, x19
	bl	shim_main
	mov	x19, x0			// our DTB
	mov	x20, x1			// the kernel's entry

	// shim_main cleaned the kernel and the DTB to the PoC; with the MMU
	// or the D-cache on (not seen so far), turn them off, identity mapping
	// assumed
	mov	x4, #(SCTLR_M | SCTLR_C)
	mrs	x2, CurrentEL
	ubfx	x2, x2, #2, #2
	cmp	x2, #1
	b.eq	1f
	cmp	x2, #2
	b.eq	2f
	cmp	x2, #3
	b.eq	3f
	b	9f
1:	mrs	x3, sctlr_el1
	tst	x3, x4
	b.eq	9f
	bic	x3, x3, x4
	msr	sctlr_el1, x3
	isb
	b	9f
2:	mrs	x3, sctlr_el2
	tst	x3, x4
	b.eq	9f
	bic	x3, x3, x4
	msr	sctlr_el2, x3
	isb
	b	9f
3:	mrs	x3, sctlr_el3
	tst	x3, x4
	b.eq	9f
	bic	x3, x3, x4
	msr	sctlr_el3, x3
	isb

9:	ic	iallu			// no stale instructions of the kernel's range
	dsb	sy
	isb
	mov	x0, x19
	mov	x1, xzr
	mov	x2, xzr
	mov	x3, xzr
	br	x20

	.section .stack, "aw"
	.balign	16
shim_stack:
	.space	8192
shim_stack_top:
