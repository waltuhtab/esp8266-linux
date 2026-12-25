/*
 * ESP8266 boot stub.
 *
 * The mask ROM loads the image's RAM segments and jumps to the entry address
 * in the header, which points here, at the bottom of instruction RAM. Nothing
 * is mapped yet: the flash cache window at 0x40200000 reads zero until the
 * mapping registers are programmed, and the kernel lives in that window.
 *
 * So this stub does three things and nothing else:
 *   1. points the stack at the top of the 80 KiB DRAM window
 *   2. maps bank 0 of the flash at 0x40200000, using the register sequence
 *      proven on the board on 24 Dec 2026 (the ROM's own Cache_Read_Enable
 *      hangs on this chip, so it is written out here instead)
 *   3. jumps to _start, which the linker puts at 0x40200000
 *
 * It must stay literal-free: instruction RAM refuses data loads and stores
 * (LoadStoreError and StoreProhibited on the board), so no literal pool, no
 * string and no table may be referenced from here. Every constant below is
 * built with movi/slli/addmi/or for that reason, and it is also why the jump
 * targets are computed rather than loaded.
 */

#define UART_NONE	/* nothing prints from here; the kernel's console does */

	.section .iram.stub, "ax"
	.align 4
	.global esp8266_stub
	.type	esp8266_stub, @function
esp8266_stub:
	/* a1 = 0x3fffbff0: top of the usable DRAM window, 16 bytes below the
	 * 0x3fffc000 boundary the ROM keeps for itself. */
	movi	a1, 0x3ff
	slli	a1, a1, 4		/* 0x3ff0 */
	addi	a1, a1, 0xf		/* 0x3fff */
	slli	a1, a1, 16		/* 0x3fff0000 */
	movi	a2, 0x7ff
	slli	a2, a2, 4		/* 0x7ff0 */
	addmi	a2, a2, 0x4000		/* 0xbff0 */
	or	a1, a1, a2		/* 0x3fffbff0 */

	/* a11 = 0x3ff0000c cache control, a12 = 0x3ff00024 icache enable,
	 * a13 = 0x60000208 SPI control */
	movi	a11, 0x3ff
	slli	a11, a11, 4
	slli	a11, a11, 16
	mov	a12, a11
	addi	a12, a12, 0x24
	addi	a11, a11, 0x0c
	movi	a13, 0x600
	slli	a13, a13, 20
	addmi	a13, a13, 0x200
	addi	a13, a13, 0x8

	/* wait while the SPI-idle bit is set */
	movi	a15, 0x100
	slli	a15, a15, 12
1:	l32i	a4, a11, 0
	movi	a5, 0x100
	and	a4, a4, a5
	beqz	a4, 2f
	addi	a15, a15, -1
	bnez	a15, 1b
	j	3f
2:
	/* unmap flash: clear bit 17 of SPI control */
	l32i	a4, a13, 0
	movi	a5, 0x2
	slli	a5, a5, 16
	neg	a5, a5
	addi	a5, a5, -1
	and	a4, a4, a5
	s32i	a4, a13, 0

	/* start the cache flush */
	l32i	a4, a11, 0
	movi	a5, 0x7e
	and	a4, a4, a5
	s32i	a4, a11, 0
	l32i	a4, a11, 0
	movi	a5, 1
	or	a4, a4, a5
	s32i	a4, a11, 0

	/* wait for cache empty */
	movi	a15, 0x100
	slli	a15, a15, 12
4:	l32i	a4, a11, 0
	movi	a5, 0x2
	and	a4, a4, a5
	bnez	a4, 5f
	addi	a15, a15, -1
	bnez	a15, 4b
	j	3f
5:
	/* map flash at 0x40200000: bit 17 of SPI control */
	l32i	a4, a11, 0
	movi	a5, 0x7e
	and	a4, a4, a5
	s32i	a4, a11, 0
	l32i	a4, a13, 0
	movi	a5, 0x2
	slli	a5, a5, 16
	or	a4, a4, a5
	s32i	a4, a13, 0

	/* bank 0, even: clear bits 24 and 25 */
	l32i	a4, a11, 0
	movi	a5, 0x3
	slli	a5, a5, 24
	neg	a5, a5
	addi	a5, a5, -1
	and	a4, a4, a5
	s32i	a4, a11, 0

	/* clear bank bits and the third argument, then set bit 26 */
	l32i	a4, a11, 0
	movi	a5, 0x407
	slli	a5, a5, 16
	neg	a5, a5
	addi	a5, a5, -1
	and	a4, a4, a5
	movi	a5, 0x4
	slli	a5, a5, 24
	or	a4, a4, a5
	s32i	a4, a11, 0

	/* hand the two 16 KiB IRAM blocks to the cache */
	l32i	a4, a12, 0
	movi	a5, 0x18
	or	a4, a4, a5
	s32i	a4, a12, 0

	/* final SPI-idle wait */
	movi	a15, 0x100
	slli	a15, a15, 12
6:	l32i	a4, a11, 0
	movi	a5, 0x100
	and	a4, a4, a5
	bnez	a4, 7f
	l32i	a4, a11, 0
	movi	a5, 0x100
	or	a4, a4, a5
	s32i	a4, a11, 0
	addi	a15, a15, -1
	bnez	a15, 6b
3:
7:
	/* Marker: the ROM leaves UART0 at 74880 baud. Set the divisor this
	 * kernel's console uses (80 MHz / 115200 = 694) and send 'S' so a
	 * serial capture at 115200 shows the stub got this far. */
	movi	a4, 0x600
	slli	a4, a4, 20		/* 0x60000000, UART0 */
	movi	a5, 0x2b6		/* 694 */
	s32i	a5, a4, 0x14		/* CLKDIV */
	movi	a5, 0x53		/* 'S' */
	s32i	a5, a4, 0

	/* No copy here any more.
	 *
	 * The kernel unpacks its own data: head.S walks the boot relocation
	 * table the linker puts in the image (two entries in this build, .data
	 * and .init.data, at 0x402f2410). This stub used to copy them itself
	 * and that copy faulted on the board with StoreProhibited, so it is
	 * gone.
	 *
	 * What remains is the diagnostic: print the three words the descriptor
	 * at 0x40201000 holds, so a descriptor that reads wrong shows up on the
	 * serial line instead of having to be guessed at from a crash dump.
	 */
	movi	a3, 0x600
	slli	a3, a3, 20		/* 0x60000000, UART0 */
	movi	a14, 0x402
	slli	a14, a14, 20
	movi	a7, 0x10
	slli	a7, a7, 8		/* 0x1000 */
	or	a14, a14, a7		/* 0x40201000, the descriptor */

	movi	a8, 0x44		/* 'D' */
	s32i	a8, a3, 0
	l32i	a8, a14, 0
	call0	1f
	l32i	a8, a14, 4
	call0	1f
	l32i	a8, a14, 8
	call0	1f
	movi	a8, 0x0a		/* newline */
	s32i	a8, a3, 0

	/* no boot parameter list */
	movi	a2, 0

	/* jump to _start. The kernel's .text starts at 0x40201020: the first
	 * 16 bytes of the mapped part hold the descriptor, then .text begins.
	 * The exception vectors are the next page inside .text, which is where
	 * VECBASE points. */
	movi	a0, 0x402
	slli	a0, a0, 20
	movi	a4, 0x102
	slli	a4, a4, 4		/* 0x1020 */
	or	a0, a0, a4

	/* Marker 'J': the jump is next. */
	movi	a4, 0x4a		/* 'J' */
	s32i	a4, a3, 0
	jx	a0

	/* Print the word in a8 as eight hex digits. Clobbers a8-a11 and a0. */
1:	movi	a9, 8
2:	extui	a10, a8, 28, 4
	movi	a11, 10
	blt	a10, a11, 3f
	addi	a10, a10, 0x27		/* 'a' - '0' - 10 */
3:	addi	a10, a10, 0x30
	s32i	a10, a3, 0
	slli	a8, a8, 4
	addi	a9, a9, -1
	bnez	a9, 2b
	ret

	.size	esp8266_stub, . - esp8266_stub
