// SPDX-License-Identifier: GPL-2.0
/*
 * Console on ESP8266 UART0.
 *
 * The UART looks like a 16550 and is not one: the divisor is a single register
 * at 0x14 rather than a latch pair, and the FIFO levels live in STATUS. So
 * this is a small console driver rather than a serial8250 port.
 *
 * It is polled. Interrupt driven RX, which a shell needs, wants the interrupt
 * matrix programmed and comes with the tty driver.
 */

#include <linux/console.h>
#include <linux/init.h>
#include <linux/io.h>
#include <linux/kernel.h>

#include <platform/hardware.h>

static void __iomem *esp8266_uart_base;

static inline unsigned int esp8266_uart_read(unsigned int off)
{
	return readl(esp8266_uart_base + off);
}

static inline void esp8266_uart_write(unsigned int val, unsigned int off)
{
	writel(val, esp8266_uart_base + off);
}

static void esp8266_uart_putc(char c)
{
	unsigned int count;

	do {
		count = (esp8266_uart_read(ESP8266_UART_STATUS)
			 >> ESP8266_UART_TXFIFO_S) & ESP8266_UART_TXFIFO_CNT;
	} while (count > 120);

	esp8266_uart_write(c, ESP8266_UART_FIFO);
}

int esp8266_uart_getc(void)
{
	unsigned int count = (esp8266_uart_read(ESP8266_UART_STATUS)
			      >> ESP8266_UART_RXFIFO_S) & ESP8266_UART_RXFIFO_CNT;

	if (!count)
		return -1;
	return esp8266_uart_read(ESP8266_UART_FIFO) & 0xff;
}

void __init esp8266_uart_init(void)
{
	void __iomem *iomux;
	unsigned int mux, div;

	esp8266_uart_base = ioremap(ESP8266_UART0_PADDR, ESP8266_UART0_SIZE);
	iomux = ioremap(ESP8266_IOMUX_PADDR, 0x100);
	if (!esp8266_uart_base || !iomux)
		return;

	/* Route the pins to the UART. The ROM usually leaves this in place, but
	 * not in every boot mode, and a silent console is hard to tell from a
	 * dead kernel. */
	mux = readl(iomux + ESP8266_IOMUX_U0TXD);
	writel(mux & ~ESP8266_IOMUX_FUNC_MASK, iomux + ESP8266_IOMUX_U0TXD);
	mux = readl(iomux + ESP8266_IOMUX_U0RXD);
	writel(mux & ~ESP8266_IOMUX_FUNC_MASK, iomux + ESP8266_IOMUX_U0RXD);

	/* 8N1: CONF0 bits 2-3 are the data length (3 = 8 bits), bits 4-5 the
	 * stop bit count (1). Reset value already is 8N1; set it so the driver
	 * does not depend on what the ROM left behind. */
	esp8266_uart_write((esp8266_uart_read(ESP8266_UART_CONF0)
			    & ~((3u << 2) | (3u << 4))) | (3u << 2) | (1u << 4),
			   ESP8266_UART_CONF0);

	div = DIV_ROUND_CLOSEST(ESP8266_UART_CLK, ESP8266_CONSOLE_BAUD);
	esp8266_uart_write(div & 0xfffff, ESP8266_UART_CLKDIV);
}

static void esp8266_console_write(struct console *co, const char *s,
				  unsigned int count)
{
	while (count--)
		esp8266_uart_putc(*s++);
}

static struct console esp8266_console = {
	.name		= "ttyS",
	.write		= esp8266_console_write,
	.flags		= CON_PRINTBUFFER,
	.index		= 0,
};

void __init esp8266_console_init(void)
{
	esp8266_uart_init();
	register_console(&esp8266_console);
}
