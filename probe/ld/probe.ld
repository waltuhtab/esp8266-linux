/*
 * Link map for the boot probe on an ESP-12E (ESP8266EX, Xtensa LX106).
 *
 *   iram  0x40100000  32 KiB, executes regardless of the cache window.
 *                     The ROM copies this segment here from the image.
 *   dram  0x3FFE8000  80 KiB, the only general-purpose data RAM.
 *   irom  0x40201000  flash, mapped read-only by the cache at
 *                     0x40200000 + flash offset. Never copied anywhere:
 *                     code here runs in place.
 *
 * The image the ROM sees is built from this ELF by esptool, which takes the
 * segments in address order and writes the flash-resident one at its flash
 * offset.
 */

MEMORY
{
	iram : org = 0x40100000, len = 0x8000
	dram : org = 0x3ffe8000, len = 0x14000
	irom : org = 0x40201000, len = 0x100000
}

ENTRY(main)

SECTIONS
{
	.irom.text : ALIGN(4)
	{
		_irom_start = ABSOLUTE(.);
		*(.irom.text)
		*(.irom.text.*)
		*(.irom0.text)
		_irom_end = ABSOLUTE(.);
	} > irom

	/* Code only. The ESP8266 answers instruction fetches from IRAM and
	 * faults (LoadStoreError) on data loads from it, so literal pools and
	 * rodata must not live here: an l32r into IRAM is a data load. */
	.text : ALIGN(4)
	{
		_text_start = ABSOLUTE(.);
		*(.entry.text)
		*(.text .text.*)
		_text_end = ABSOLUTE(.);
	} > iram

	.data : ALIGN(4)
	{
		_data_start = ABSOLUTE(.);
		*(.literal .literal.* .xt.lit .xt.lit.*)
		*(.rodata .rodata.*)
		*(.data .data.*)
		_data_end = ABSOLUTE(.);
	} > dram

	.bss (NOLOAD) : ALIGN(4)
	{
		_bss_start = ABSOLUTE(.);
		*(.bss .bss.*)
		*(COMMON)
		. = ALIGN(4);
		_bss_end = ABSOLUTE(.);
	} > dram

	/DISCARD/ : { *(.comment) *(.xtensa.info) *(.note*) }
}
