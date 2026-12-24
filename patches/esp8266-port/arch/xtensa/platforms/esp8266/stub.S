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
	/* no boot parameter list */
	movi	a2, 0

	/* jump to _start, which the linker script places at the base of the
	 * flash window */
	movi	a0, 0x402
	slli	a0, a0, 20
	jx	a0

	.size	esp8266_stub, . - esp8266_stub
