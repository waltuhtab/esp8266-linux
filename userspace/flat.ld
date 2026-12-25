/*
 * Layout a bFLT image needs.
 *
 * The flat loader puts the 64-byte header at the base of the allocation and
 * the code right after it, so the first instruction is linked at 0x40. The
 * data segment has to start on a 0x20 boundary, which is also the alignment
 * the loader uses when it places the data, so a runtime address is exactly
 * the load base plus the file offset.
 */
ENTRY(_start)
SECTIONS
{
	. = 0x40;
	.text : {
		*(.text.start)
		*(.text*)
		*(.rodata*)
	}
	. = ALIGN(0x20);
	.data : {
		*(.data*)
		*(.sdata*)
	}
	.bss : {
		*(.bss*)
		*(COMMON)
	}
}
