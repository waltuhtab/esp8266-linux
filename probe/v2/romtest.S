/*
 * esp8266-linux ROM handoff probe, revision 2.
 *
 * Revision 1 died with cause 3 (LoadStoreError), epc1 0x40001f1c in the mask
 * ROM, excvaddr 0x40100370: an address inside its own .rodata, which the
 * linker had placed in IRAM. So a ROM routine faulted reading a byte of a
 * format string that lived in instruction RAM.
 *
 * This revision uses no strings, no format strings, no tables and no literal
 * pools. Every constant is built with movi/slli/addmi, every helper is a macro
 * rather than a call, and progress is single characters. Nothing here can fault
 * reading its own data, so whatever it prints is about the chip.
 *
 * Console: 74880 8N1, the rate the ROM leaves UART0 on.
 *
 *   A     executing at all: ROM handoff and UART transmit
 *   C     Cache_Read_Enable returned
 *   E9    top byte of the word at 0x40200000 (our image header starts E9)
 *   X     about to call code that lives in flash
 *   x     printed BY that code: only appears if execution from flash works
 *   D1    DRAM at 0x3fff0000 read back what was written (D0 = did not)
 *   I1    IRAM at 0x40102000 read back what was written (I0 = did not;
 *         a reboot or a ROM dump instead means IRAM cannot hold data)
 *   >     ready; echoes what is typed
 */

/* UART0 base into a2: 0x60000000 = 0x600 << 20 */
#define UART_BASE_IN_A2		\
	movi	a2, 0x600	; \
	slli	a2, a2, 20

/* Wait for FIFO room, then store the byte already in reg. Clobbers a4, a5. */
#define PUTC_INLINE(reg)	\
7:	l32i	a4, a2, 0x1c	; \
	extui	a4, a4, 16, 8	; \
	movi	a5, 100		; \
	bltu	a4, a5, 8f	; \
	j	7b		; \
8:	s32i	reg, a2, 0x0

/* Emit an immediate byte. */
#define PUTC(ch)		\
	movi	a3, ch		; \
	PUTC_INLINE(a3)

#define CRLF			\
	PUTC(13)		; \
	PUTC(10)

/* Print the top byte of a9 as two hex digits. Clobbers a3. */
#define HEXTOP(a9)					\
	srli	a3, a9, 28				; \
	bltui	a3, 10, 3f				; \
	addi	a3, a3, 0x37				; \
	j	4f					; \
3:	addi	a3, a3, 0x30				; \
4:	PUTC_INLINE(a3)					; \
	srli	a3, a9, 24				; \
	extui	a3, a3, 0, 4				; \
	bltui	a3, 10, 5f				; \
	addi	a3, a3, 0x37				; \
	j	6f					; \
5:	addi	a3, a3, 0x30				; \
6:	PUTC_INLINE(a3)

	.text
	.align 4
	.global main
main:
	UART_BASE_IN_A2
	PUTC('A')

	/* Cache_Read_Enable(0, 0, 1) at 0x40004678 */
	movi	a4, 0
	movi	a5, 0
	movi	a6, 1
	movi	a7, 0x400
	slli	a7, a7, 8		/* 0x40000 */
	addmi	a7, a7, 0x4600		/* 0x40004600 */
	addi	a7, a7, 0x78		/* 0x40004678 */
	callx0	a7
	PUTC('C')

	/* first word of the flash window */
	movi	a8, 0x402
	slli	a8, a8, 20
	l32i	a9, a8, 0
	HEXTOP(a9)
	CRLF

	/* call into flash */
	PUTC('X')
	movi	a10, 0x402
	slli	a10, a10, 20
	addmi	a10, a10, 0x1000
	callx0	a10

	/* DRAM at 0x3fff0000 */
	movi	a11, 0x3ff
	slli	a11, a11, 4
	addi	a11, a11, 0xf
	slli	a11, a11, 16
	movi	a12, 0x5a5
	slli	a12, a12, 12
	s32i	a12, a11, 0
	l32i	a13, a11, 0
	PUTC('D')
	movi	a3, '0'
	bne	a13, a12, 9f
	movi	a3, '1'
9:	PUTC_INLINE(a3)
	CRLF

	/* IRAM at 0x40102000, last on purpose */
	movi	a11, 0x401
	slli	a11, a11, 12
	addmi	a11, a11, 0x2000
	s32i	a12, a11, 0
	l32i	a13, a11, 0
	PUTC('I')
	movi	a3, '0'
	bne	a13, a12, 10f
	movi	a3, '1'
10:	PUTC_INLINE(a3)
	CRLF

	/* echo */
	PUTC('>')
11:	l32i	a4, a2, 0x1c
	extui	a4, a4, 0, 8
	beqz	a4, 11b
	l32i	a5, a2, 0x0
	s32i	a5, a2, 0x0
	j	11b

/* Runs from flash through the cache window. */
	.section .irom.text, "ax"
	.align 4
	.global xip_marker
xip_marker:
	UART_BASE_IN_A2
	PUTC('x')
	ret
