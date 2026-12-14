/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * One raw binary, code at offset 0: the code and its constants, a stack,
 * then our DTB and the kernel Image at 4 KiB aligned offsets. Linked at 0;
 * the code uses PC-relative addresses only, so where S-Boot loads it does
 * not matter. No writable data of its own (the checks below).
 */
OUTPUT_ARCH(aarch64)
ENTRY(_start)

SECTIONS
{
	. = 0;
	.text : {
		KEEP(*(.text.entry))
		*(.text .text.*)
	}
	.rodata : ALIGN(8) {
		*(.rodata .rodata.*)
	}
	.data : ALIGN(8) {
		*(.data .data.*)
		*(.bss .bss.* COMMON)
	}
	.got : {
		*(.got .got.plt)
	}
	.stack : ALIGN(16) {
		KEEP(*(.stack))
	}
	.dtb : ALIGN(4096) {
		KEEP(*(.payload.dtb))
	}
	.image : ALIGN(4096) {
		KEEP(*(.payload.image))
	}
	/DISCARD/ : {
		*(.comment)
		*(.note .note.*)
		*(.eh_frame .eh_frame_hdr)
		*(.interp .dynamic .dynsym .dynstr .hash .gnu.hash)
	}
}

ASSERT(SIZEOF(.data) == 0, "sboot-shim: writable data; the shim keeps its state on the stack")
ASSERT(SIZEOF(.got) == 0, "sboot-shim: a GOT; build with -fno-pic -mcmodel=tiny")
ASSERT(shim_image - _start < 0x100000, "sboot-shim: the Image starts more than 1 MiB in (out of ADR range)")
