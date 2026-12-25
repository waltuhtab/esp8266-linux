/* SPDX-License-Identifier: GPL-2.0 */
/*
 * ESP8266EX (ESP-12E) address map and the handful of registers the platform
 * layer touches. Values are from the ESP8266 technical reference and the
 * vendor headers, not from a generic Xtensa board.
 */

#ifndef _XTENSA_ESP8266_HARDWARE_H
#define _XTENSA_ESP8266_HARDWARE_H

/* Data RAM. The chip has 96 KiB; the boot ROM keeps the top 16 KiB, leaving
 * this window for the kernel. */
#define ESP8266_DRAM_PADDR	0x3ffe8000
#define ESP8266_DRAM_SIZE	0x00014000	/* 80 KiB */

/* Instruction RAM. Runs whatever the flash cache window contains. */
#define ESP8266_IRAM_PADDR	0x40100000
#define ESP8266_IRAM_SIZE	0x00008000	/* 32 KiB */

/* Flash through the cache window: 1 MiB, bank switched in 1 MiB units by
 * Cache_Read_Enable(odd_even, mb_count). */
#define ESP8266_FLASH_PADDR	0x40200000
#define ESP8266_FLASH_WINDOW	0x00100000

/* Peripherals. */
#define ESP8266_DPORT_PADDR	0x3ff00000
#define ESP8266_IOMUX_PADDR	0x60000800
#define ESP8266_UART0_PADDR	0x60000000
#define ESP8266_UART0_SIZE	0x00000100

/* UART0 registers. Not 16550 compatible: the divisor is a single register at
 * 0x14 and the FIFO levels are in STATUS, so serial8250 cannot drive it. */
#define ESP8266_UART_FIFO	0x00
#define ESP8266_UART_INT_RAW	0x04
#define ESP8266_UART_INT_ENA	0x0c
#define ESP8266_UART_INT_CLR	0x10
#define ESP8266_UART_CLKDIV	0x14
#define ESP8266_UART_STATUS	0x1c
#define ESP8266_UART_CONF0	0x20

#define ESP8266_UART_TXFIFO_CNT	0x000000ff
#define ESP8266_UART_TXFIFO_S	16
#define ESP8266_UART_RXFIFO_CNT	0x000000ff
#define ESP8266_UART_RXFIFO_S	0

/* IOMUX: GPIO1 is UART0 TXD, GPIO3 is UART0 RXD, function 0 is the UART. */
#define ESP8266_IOMUX_U0TXD	0x18
#define ESP8266_IOMUX_U0RXD	0x14
#define ESP8266_IOMUX_FUNC_MASK	(0x13u << 4)

#define ESP8266_UART_CLK	80000000
#define ESP8266_CONSOLE_BAUD	115200

/* Mask ROM entry points, fixed by the ROM. */
#define ESP8266_ROM_RESET_VECTOR	0x40000080
#define ESP8266_ROM_CACHE_READ_ENABLE	0x40004678

#endif /* _XTENSA_ESP8266_HARDWARE_H */
