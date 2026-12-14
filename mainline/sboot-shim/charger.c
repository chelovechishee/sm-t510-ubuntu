// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * S-Boot's charging mode, carried over to our command line (SPEC.md, 3.2).
 *
 * S-Boot starts its kernel in the charging mode when a charger powered the
 * tablet on; the only sign is androidboot.mode=charger on the command line
 * of the device tree it passes in x0. That tree is checked before anything
 * of it is read; /chosen/bootargs is read with libfdt, and only when libfdt
 * cannot read it (no /chosen/bootargs, or a blob that is not 8-byte
 * aligned) are the blob's bytes searched instead.
 */
#include <stddef.h>
#include <stdint.h>

#include "libfdt.h"
#include "charger.h"

static const char charger_word[] = "androidboot.mode=charger";
static const char normal_word[] = "t510.boot=normal";
static const char charge_value[] = "charge";

static uint32_t be32(const unsigned char *p)
{
	/* byte loads: S-Boot's pointer may not be aligned */
	return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 |
	       (uint32_t)p[2] << 8 | p[3];
}

/* what may stand next to a word: a space, a NUL, any byte that is no text */
static int separator(char c)
{
	return (unsigned char)c <= ' ' || (unsigned char)c >= 0x7f;
}

/*
 * The offset of word in s[0..len) as a whole word of a command line: at
 * the start or after a separator, followed by a separator or the end.
 * -1 when it is not there.
 */
static long find_word(const char *s, size_t len, const char *word)
{
	size_t n = 0, i, j;

	while (word[n])
		n++;
	for (i = 0; i + n <= len; i++) {
		if (i > 0 && !separator(s[i - 1]))
			continue;
		for (j = 0; j < n && s[i + j] == word[j]; j++)
			;
		if (j == n && (i + n == len || separator(s[i + n])))
			return (long)i;
	}
	return -1;
}

int sboot_charger(uint64_t phys, const void *blob)
{
	const unsigned char *p = blob;
	const char *args;
	uint32_t size;
	int node, len;

	if (phys < SBOOT_DRAM_START || phys >= SBOOT_DRAM_END - 8)
		return 0;
	if (be32(p) != FDT_MAGIC)
		return 0;
	size = be32(p + 4);
	if (size < 8 || size > SBOOT_DTB_MAX || phys + size > SBOOT_DRAM_END)
		return 0;

	/* libfdt wants an 8-byte aligned tree; booting.rst asks the same */
	if (!(phys & 7) && fdt_check_header(blob) == 0) {
		node = fdt_path_offset(blob, "/chosen");
		args = node >= 0 ? fdt_getprop(blob, node, "bootargs", &len) : NULL;
		if (args && len > 0)
			return find_word(args, (size_t)len, charger_word) >= 0;
	}
	/* "searching the bytes of the blob is enough" (SPEC.md) */
	return find_word(blob, size, charger_word) >= 0;
}

int mark_charge(void *dtb)
{
	char *args;
	long at;
	int node, len, i;

	node = fdt_path_offset(dtb, "/chosen");
	if (node < 0)
		return 0;
	args = fdt_getprop_w(dtb, node, "bootargs", &len);
	if (!args || len <= 0)
		return 0;
	at = find_word(args, (size_t)len, normal_word);
	if (at < 0)
		return 0;
	/* "t510.boot=" stays; "normal" becomes "charge": 6 bytes for 6 */
	for (i = 0; charge_value[i]; i++)
		args[at + 10 + i] = charge_value[i];
	return 1;
}
