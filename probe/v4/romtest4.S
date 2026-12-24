/*
 * esp8266-linux ROM handoff probe, revision 4.
 *
 * Rev 3 printed "AR00" then "M" and hung inside the ROM's Cache_Read_Enable.
 * The window read as zero, so nothing was mapped, and the ROM routine is a dead
 * end on this chip. So rev 4 does the mapping itself, following the decompiled
 * sequence (Richard Burton, "C version of Cache_Read_Enable for ESP8266",
 * 2015-08-07), with a character after every step and every wait bounded so a
 * stuck register shows up as a marker instead of a hang.
 *
 * Registers:
 *   0x3ff0000c  cache/flash control   bits 16-18 bank, 24-25 odd/even,
 *                                     26 the SDK's third argument, bit 0 flush
 *                                     start, bit 1 cache empty, bit 8 SPI idle
 *   0x3ff00024  icache enable         bits 3 and 4 take the two 16 KiB blocks
 *                                     of IRAM at 0x40108000 / 0x4010c000
 *   0x60000208  SPI control           bit 17 maps flash at 0x40200000
 *
 * Output, 74880 8N1:
 *
 *   A            alive
 *   R<hex>       word at 0x40200000 before anything is mapped
 *   1            SPI idle wait before unmapping (T appended if it timed out)
 *   2            flash unmapped (SPI control bit 17 cleared)
 *   3            cache flush started
 *   4            cache-empty wait finished
 *   5            flash mapped (SPI control bit 17 set)
 *   6            odd/even bank bits set for bank 0
 *   7            bank bits and the third argument set
 *   8            icache blocks assigned
 *   9            final SPI idle wait finished
 *   <hex>        word at 0x40200000 after mapping: E9 means success
 *   X, x         XIP: x is printed by code that lives in flash
 *   D1, I1       DRAM at 0x3fff0000 and IRAM at 0x40102000 writable
 *   >            echo
 *
 * A 'T' anywhere means that wait hit its iteration limit and the sequence
 * carried on regardless.
 */

/* UART0 base into a2 */
#define UART_BASE_IN_A2		\
	movi	a2, 0x600	; \
	slli	a2, a2, 20

#define PUTC_INLINE(reg)	\
7:	l32i	a4, a2, 0x1c	; \
	extui	a4, a4, 16, 8	; \
	movi	a5, 100		; \
	bltu	a4, a5, 8f	; \
	j	7b		; \
8:	s32i	reg, a2, 0x0

#define PUTC(ch)		\
	movi	a3, ch		; \
	PUTC_INLINE(a3)

#define CRLF			\
	PUTC(13)		; \
	PUTC(10)

/* print a9's top byte as two hex digits */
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

/* a11 = 0x3ff0000c, a12 = 0x3ff00024, a13 = 0x60000208 */
#define SETUP_REGS					\
	movi	a11, 0x3ff				; \
	slli	a11, a11, 4				; \
	slli	a11, a11, 16				; \
	mov	a12, a11				; \
	addi	a12, a12, 0x24				; \
	addi	a11, a11, 0x0c				; \
	movi	a13, 0x600				; \
	slli	a13, a13, 20				; \
	addmi	a13, a13, 0x200			; \
	addi	a13, a13, 0x8

/* a14 = timeout flag, a15 = counter */
#define START_WAIT		\
	movi	a14, 0		; \
	movi	a15, 0x100	; \
	slli	a15, a15, 12

#define WAIT_TIMED_OUT	\
	movi	a14, 1

	.text
	.align 4
	.global main
main:
	UART_BASE_IN_A2
	SETUP_REGS
	PUTC('A')

	/* what does the window hold right now */
	PUTC('R')
	movi	a8, 0x402
	slli	a8, a8, 20
	l32i	a9, a8, 0
	HEXTOP(a9)
	CRLF

	/* 1: wait while the SPI-idle bit is set (0x100), bounded */
	PUTC('1')
	START_WAIT
1:	l32i	a4, a11, 0
	movi	a5, 0x100
	and	a4, a4, a5
	beqz	a4, 2f
	addi	a15, a15, -1
	bnez	a15, 1b
	WAIT_TIMED_OUT
2:	beqz	a14, 3f
	PUTC('T')
3:

	/* 2: unmap flash: clear bit 17 of 0x60000208 */
	PUTC('2')
	l32i	a4, a13, 0
	movi	a5, 0x2
	slli	a5, a5, 16
	neg	a5, a5
	addi	a5, a5, -1		/* ~0x00020000 */
	and	a4, a4, a5
	s32i	a4, a13, 0

	/* 3: start the cache flush: r20c &= 0x7e, then |= 1 */
	PUTC('3')
	l32i	a4, a11, 0
	movi	a5, 0x7e
	and	a4, a4, a5
	s32i	a4, a11, 0
	l32i	a4, a11, 0
	movi	a5, 1
	or	a4, a4, a5
	s32i	a4, a11, 0

	/* 4: wait for cache empty (bit 1), bounded */
	PUTC('4')
	START_WAIT
4:	l32i	a4, a11, 0
	movi	a5, 0x2
	and	a4, a4, a5
	bnez	a4, 5f
	addi	a15, a15, -1
	bnez	a15, 4b
	WAIT_TIMED_OUT
5:	beqz	a14, 6f
	PUTC('T')
6:

	/* 5: map flash: r20c &= 0x7e, set bit 17 of 0x60000208 */
	PUTC('5')
	l32i	a4, a11, 0
	movi	a5, 0x7e
	and	a4, a4, a5
	s32i	a4, a11, 0
	l32i	a4, a13, 0
	movi	a5, 0x2
	slli	a5, a5, 16
	or	a4, a4, a5
	s32i	a4, a13, 0

	/* 6: bank 0, even: clear bits 24 and 25 */
	PUTC('6')
	l32i	a4, a11, 0
	movi	a5, 0x3
	slli	a5, a5, 24
	neg	a5, a5
	addi	a5, a5, -1		/* ~0x03000000 */
	and	a4, a4, a5
	s32i	a4, a11, 0

	/* 7: clear bits 16,17,18,26 then set the third argument (bit 26) and
	 * the bank (mb_count 0 means no bank bits) */
	PUTC('7')
	l32i	a4, a11, 0
	movi	a5, 0x407
	slli	a5, a5, 16
	neg	a5, a5
	addi	a5, a5, -1		/* ~0x04070000 */
	and	a4, a4, a5
	movi	a5, 0x4
	slli	a5, a5, 24		/* bit 26 */
	or	a4, a4, a5
	s32i	a4, a11, 0

	/* 8: assign the icache blocks: r224 |= 0x18 */
	PUTC('8')
	l32i	a4, a12, 0
	movi	a5, 0x18
	or	a4, a4, a5
	s32i	a4, a12, 0

	/* 9: final wait for SPI busy (bit 0x100 set), bounded */
	PUTC('9')
	START_WAIT
9:	l32i	a4, a11, 0
	movi	a5, 0x100
	and	a4, a4, a5
	bnez	a4, 10f
	l32i	a4, a11, 0
	movi	a5, 0x100
	or	a4, a4, a5
	s32i	a4, a11, 0
	addi	a15, a15, -1
	bnez	a15, 9b
	WAIT_TIMED_OUT
10:	beqz	a14, 11f
	PUTC('T')
11:
	/* read the window again */
	l32i	a9, a8, 0
	HEXTOP(a9)
	CRLF

	/* XIP */
	PUTC('X')
	movi	a10, 0x402
	slli	a10, a10, 20
	addmi	a10, a10, 0x1000
	callx0	a10

	/* DRAM */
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
	bne	a13, a12, 12f
	movi	a3, '1'
12:	PUTC_INLINE(a3)
	CRLF

	/* IRAM, last on purpose */
	movi	a11, 0x401
	slli	a11, a11, 12
	addmi	a11, a11, 0x2000
	s32i	a12, a11, 0
	l32i	a13, a11, 0
	PUTC('I')
	movi	a3, '0'
	bne	a13, a12, 13f
	movi	a3, '1'
13:	PUTC_INLINE(a3)
	CRLF

	/* echo */
	PUTC('>')
14:	l32i	a4, a2, 0x1c
	extui	a4, a4, 0, 8
	beqz	a4, 14b
	l32i	a5, a2, 0x0
	s32i	a5, a2, 0x0
	j	14b

	.section .irom.text, "ax"
	.align 4
	.global xip_marker
xip_marker:
	UART_BASE_IN_A2
	PUTC('x')
	ret
