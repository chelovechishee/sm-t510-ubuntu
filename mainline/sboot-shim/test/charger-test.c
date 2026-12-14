// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * The shim's charging decision on the PC (charger.c with libfdt built for
 * the host): S-BOOT.dtb stands for the tree S-Boot passes in x0, at the
 * physical address PHYS; OURS.dtb gets "t510.boot=charge" when that tree
 * asks for the charging mode, and is written to OUT.dtb.
 *
 *   charger-test S-BOOT.dtb PHYS OURS.dtb OUT.dtb
 *
 * Prints "charge" or "normal".
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "charger.h"

static void *load(const char *path, size_t *len)
{
	FILE *f = fopen(path, "rb");
	void *buf;

	if (!f) {
		perror(path);
		exit(2);
	}
	/* malloc: aligned for anything, as S-Boot's tree is */
	buf = calloc(1, 4 << 20);
	*len = fread(buf, 1, 4 << 20, f);
	fclose(f);
	return buf;
}

int main(int argc, char **argv)
{
	size_t sl, ol;
	void *sboot, *ours;
	FILE *f;
	int charge;

	if (argc != 5) {
		fprintf(stderr, "usage: %s S-BOOT.dtb PHYS OURS.dtb OUT.dtb\n", argv[0]);
		return 2;
	}
	sboot = load(argv[1], &sl);
	ours = load(argv[3], &ol);
	charge = sboot_charger(strtoull(argv[2], NULL, 0), sboot);
	if (charge && !mark_charge(ours))
		fprintf(stderr, "no t510.boot=normal in %s\n", argv[3]);
	f = fopen(argv[4], "wb");
	if (!f || fwrite(ours, 1, ol, f) != ol || fclose(f)) {
		perror(argv[4]);
		return 2;
	}
	puts(charge ? "charge" : "normal");
	return 0;
}
