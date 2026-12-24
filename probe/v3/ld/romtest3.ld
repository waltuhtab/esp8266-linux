/*
 * rev 2 layout. Code in IRAM, no data at all beyond the stack the ROM gives us,
 * and one function in the flash window so XIP can be proved or disproved.
 */
MEMORY
{
	iram : org = 0x40100000, len = 0x8000
	irom : org = 0x40201000, len = 0x100000
}

ENTRY(main)

SECTIONS
{
	.irom.text : ALIGN(4)
	{
		KEEP(*(.irom.text))
	} > irom

	.text : ALIGN(4)
	{
		*(.text .text.*)
	} > iram

	/DISCARD/ : { *(.comment) *(.xtensa.info) *(.note*) *(.literal .literal.*) *(.rodata*) *(.data*) *(.bss*) }
}
