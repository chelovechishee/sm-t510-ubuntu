// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * The S-Boot shim of the SM-T510 (SPEC.md): what start.S calls once it has
 * a stack. It marks the screen (when built so), carries S-Boot's charging
 * mode over to our command line, resets the reboot reason, copies the
 * kernel Image to its place and cleans what Linux will read to the Point of
 * Coherency. start.S then turns the MMU and D-cache off if they were on and
 * enters the kernel.
 *
 * Built freestanding and position-independent (-mcmodel=tiny: every
 * address of our own comes from ADR, relative to where S-Boot put us), with
 * general-purpose registers only, and with the MMU off: no unaligned
 * accesses.
 */
#include <stddef.h>
#include <stdint.h>

#include "config.h"
#include "charger.h"

/* start.S and the linker script */
extern const unsigned char shim_start[];
extern unsigned char shim_dtb[];
extern const unsigned char shim_image[];

/* PMU (base 0x11C80000): the reboot reason S-Boot reads (SPEC.md, 3.3) */
#define PMU_INFORM2 0x11C80808UL
#define PMU_INFORM3 0x11C8080CUL
#define SEC_POWER_RESET 0x12345678U	/* the next reset is a reboot */
#define SEC_RESET_REASON_UNKNOWN 0x12345670U	/* the next reset starts BOOT */

/* the framebuffer S-Boot leaves on: 1200x1920 XRGB8888, 4800 bytes a row */
#define FB_WIDTH 1200
#define FB_STRIDE 4800
#define FB_ROWS 160
#define FB_GREEN 0xFF00FF00U
#define FB_RED 0xFFFF0000U

#define IMAGE_MAGIC 0x644D5241U		/* "ARM\x64" at 0x38 */

struct handoff {
	uint64_t dtb;			/* x0 for the kernel */
	uint64_t entry;
};

struct handoff shim_main(uint64_t sboot_dtb);

static void write32(uintptr_t addr, uint32_t value)
{
	*(volatile uint32_t *)addr = value;
}

static void fb_bar(uint32_t colour)
{
#ifdef SHIM_FB
	uintptr_t row;
	int x, y;

	for (y = 0; y < FB_ROWS; y++) {
		row = SHIM_FB + (uintptr_t)y * FB_STRIDE;
		for (x = 0; x < FB_WIDTH; x++)
			write32(row + 4 * (uintptr_t)x, colour);
	}
#else
	(void)colour;
#endif
}

/* nothing safe is left to do: a red bar when there is a framebuffer, and wait */
static void __attribute__((noreturn)) fatal(void)
{
	fb_bar(FB_RED);
	for (;;)
		__asm__ volatile("wfe");
}

/*
 * Copies n bytes, in 8-byte words when both ends allow it: with the MMU
 * off every access is Device memory, which faults on unaligned ones.
 */
static void copy(uintptr_t dst, uintptr_t src, size_t n)
{
	volatile unsigned char *db;
	const volatile unsigned char *sb;
	uint64_t *dw;
	const uint64_t *sw;
	size_t i;

	if (!((dst | src) & 7)) {
		dw = (uint64_t *)dst;
		sw = (const uint64_t *)src;
		for (i = 0; i < n / 8; i++)
			dw[i] = sw[i];
		dst += n & ~(size_t)7;
		src += n & ~(size_t)7;
		n &= 7;
	}
	db = (volatile unsigned char *)dst;
	sb = (const volatile unsigned char *)src;
	for (i = 0; i < n; i++)
		db[i] = sb[i];
}

/* clean and invalidate [start, end) to the Point of Coherency, by VA */
static void dcache_clean(uintptr_t start, uintptr_t end)
{
	uint64_t ctr;
	uintptr_t line, a;

	__asm__ volatile("mrs %0, ctr_el0" : "=r"(ctr));
	line = (uintptr_t)4 << ((ctr >> 16) & 0xf);	/* DminLine: log2 of words */
	for (a = start & ~(line - 1); a < end; a += line)
		__asm__ volatile("dc civac, %0" : : "r"(a) : "memory");
	__asm__ volatile("dsb sy" : : : "memory");
}

static int overlap(uintptr_t a, uintptr_t a_end, uintptr_t b, uintptr_t b_end)
{
	return a < b_end && b < a_end;
}

static uint32_t le32(uintptr_t addr)
{
	const volatile unsigned char *p = (const volatile unsigned char *)addr;

	return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

struct handoff shim_main(uint64_t sboot_dtb)
{
	const uintptr_t kernel = SHIM_DEST + SHIM_TEXT_OFFSET;
	const uintptr_t kernel_end = kernel + SHIM_IMAGE_SIZE;
	const uintptr_t me = (uintptr_t)shim_start;
	const uintptr_t me_end = (uintptr_t)shim_image + SHIM_IMAGE_LEN;
	uintptr_t dtb = (uintptr_t)shim_dtb;
	struct handoff h;

	/* 3.1: we have control */
	if (SHIM_FB_MARK)
		fb_bar(FB_GREEN);

	/* 3.2: S-Boot's charging mode; its DTB is read before anything moves */
	if (sboot_charger(sboot_dtb, (const void *)(uintptr_t)sboot_dtb))
		mark_charge(shim_dtb);

	/* 3.3: one reboot request affects one reset only */
	write32(PMU_INFORM2, SEC_POWER_RESET);
	write32(PMU_INFORM3, SEC_RESET_REASON_UNKNOWN);

	/*
	 * 3.4: the kernel's window must not cover this payload (where S-Boot
	 * put it was never measured; so far it never did)
	 */
	if (overlap(me, me_end, kernel, kernel_end))
		fatal();
	if (le32((uintptr_t)shim_image + 0x38) != IMAGE_MAGIC)
		fatal();

	/* 3.5: our DTB stays where it is when it is 8-byte aligned */
	if (dtb & 7) {
		if (overlap(me, me_end, SHIM_DTB_ALT, SHIM_DTB_ALT + SHIM_DTB_LEN))
			fatal();
		copy(SHIM_DTB_ALT, dtb, SHIM_DTB_LEN);
		dtb = SHIM_DTB_ALT;
	}

	copy(kernel, (uintptr_t)shim_image, SHIM_IMAGE_LEN);

	/* 3.6: what the kernel reads first is in memory, not only in a cache */
	dcache_clean(kernel, kernel + SHIM_IMAGE_LEN);
	dcache_clean(dtb, dtb + SHIM_DTB_LEN);

	h.dtb = dtb;
	h.entry = kernel;
	return h;
}
