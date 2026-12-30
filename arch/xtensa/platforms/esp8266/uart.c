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
#include <linux/fs.h>
#include <linux/interrupt.h>
#include <linux/sched.h>
#include <linux/uaccess.h>
#include <linux/wait.h>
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

/*
 * Receive side.
 *
 * The interrupt handler drains the FIFO into this ring and the reader takes
 * bytes out of the ring, so nothing in interrupt context has to know about the
 * reader and a burst larger than the FIFO survives. 64 bytes is what the RAM
 * budget allows; the FIFO is 128 deep, so a longer burst is dropped rather
 * than corrupting the ring.
 */
#define ESP8266_RX_RING_SIZE	64

static DECLARE_WAIT_QUEUE_HEAD(esp8266_rx_wait);
static unsigned char esp8266_rx_ring[ESP8266_RX_RING_SIZE];
static unsigned int esp8266_rx_head;
static unsigned int esp8266_rx_tail;

static inline void esp8266_rx_push(unsigned char c)
{
	unsigned int next = (esp8266_rx_head + 1) % ESP8266_RX_RING_SIZE;

	if (next != esp8266_rx_tail) {
		esp8266_rx_ring[esp8266_rx_head] = c;
		esp8266_rx_head = next;
	}
}

static irqreturn_t esp8266_uart_irq(int irq, void *dev_id)
{
	unsigned int pending = esp8266_uart_read(ESP8266_UART_INT_ST);
	unsigned int count, i;

	if (!(pending & ESP8266_UART_RX_INTS))
		return IRQ_NONE;

	count = (esp8266_uart_read(ESP8266_UART_STATUS)
		 >> ESP8266_UART_RXFIFO_S) & ESP8266_UART_RXFIFO_CNT;

	for (i = 0; i < count; i++) {
		unsigned char c = esp8266_uart_read(ESP8266_UART_FIFO) & 0xff;

		esp8266_rx_push(c);
		/* Echo until the tty takes this over: on the board, typing a
		 * character and seeing it come back is the proof that the
		 * interrupt reached the CPU. */
		esp8266_uart_putc(c);
	}

	esp8266_uart_write(pending & ESP8266_UART_RX_INTS, ESP8266_UART_INT_CLR);

	if (count)
		wake_up_interruptible(&esp8266_rx_wait);

	return IRQ_HANDLED;
}

void __init esp8266_uart_start_rx(void)
{
	if (!esp8266_uart_base)
		return;

	/* Interrupt on the first byte in the FIFO, and on the receive timeout
	 * so a partial burst still wakes the CPU. */
	esp8266_uart_write((esp8266_uart_read(ESP8266_UART_CONF1)
			    & ~ESP8266_UART_RXFIFO_FULL_THRHD) | 1,
			   ESP8266_UART_CONF1);
	esp8266_uart_write(ESP8266_UART_RX_INTS, ESP8266_UART_INT_CLR);
	esp8266_uart_write(ESP8266_UART_RX_INTS, ESP8266_UART_INT_ENA);

	if (request_irq(ESP8266_UART_INUM, esp8266_uart_irq, IRQF_SHARED,
			"esp8266-uart", esp8266_rx_ring))
		pr_err("esp8266: no interrupt %d for the UART\n",
		       ESP8266_UART_INUM);
}

int esp8266_uart_getc(void)
{
	unsigned int count;

	if (esp8266_rx_head != esp8266_rx_tail) {
		unsigned char c = esp8266_rx_ring[esp8266_rx_tail];

		esp8266_rx_tail = (esp8266_rx_tail + 1) % ESP8266_RX_RING_SIZE;
		return c;
	}

	/* Nothing buffered: read the FIFO directly, in case the interrupt is
	 * not up yet or the console polls before the first interrupt. */
	count = (esp8266_uart_read(ESP8266_UART_STATUS)
		 >> ESP8266_UART_RXFIFO_S) & ESP8266_UART_RXFIFO_CNT;
	if (!count)
		return -1;
	return esp8266_uart_read(ESP8266_UART_FIFO) & 0xff;
}

void __init esp8266_uart_init(void)
{
	void __iomem *iomux;
	unsigned int mux, div;
	int i;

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

	/* Let anything already queued reach the wire before the registers are
	 * touched. Rewriting CONF0 with bytes in the TX FIFO drops them, which
	 * is what swallowed every marker printed before this point. */
	for (i = 0; i < 200000; i++) {
		if (((esp8266_uart_read(ESP8266_UART_STATUS)
		      >> ESP8266_UART_TXFIFO_S) & ESP8266_UART_TXFIFO_CNT) == 0)
			break;
	}

	/* 8N1: CONF0 bits 2-3 are the data length (3 = 8 bits), bits 4-5 the
	 * stop bit count (1). Reset value already is 8N1; set it so the driver
	 * does not depend on what the ROM left behind. */
	esp8266_uart_write((esp8266_uart_read(ESP8266_UART_CONF0)
			    & ~((3u << 2) | (3u << 4))) | (3u << 2) | (1u << 4),
			   ESP8266_UART_CONF0);

	div = DIV_ROUND_CLOSEST(ESP8266_UART_CLK, ESP8266_CONSOLE_BAUD);
	esp8266_uart_write(div & 0xfffff, ESP8266_UART_CLKDIV);
}

/*
 * /dev/console without a tty.
 *
 * The tty core costs about 166 KiB of text, which does not fit in the 1 MiB
 * flash window this kernel maps, so this is a plain character device instead.
 * A shell still works: the kernel opens /dev/console before it starts init and
 * hands that file in as fd 0, 1 and 2, so the shell reads and writes it
 * directly. What is missing compared with a tty: line discipline, termios,
 * job control, and ^C producing a signal.
 */
#define ESP8266_CONSOLE_MAJOR	240
#define ESP8266_CONSOLE_NAME	"esp8266-console"

static ssize_t esp8266_condev_read(struct file *file, char __user *buf,
				   size_t count, loff_t *ppos)
{
	size_t done = 0;

	if (!count)
		return 0;

	if (wait_event_interruptible(esp8266_rx_wait,
				     esp8266_rx_head != esp8266_rx_tail))
		return -ERESTARTSYS;

	while (done < count && esp8266_rx_head != esp8266_rx_tail) {
		char c = esp8266_rx_ring[esp8266_rx_tail];

		esp8266_rx_tail = (esp8266_rx_tail + 1) % ESP8266_RX_RING_SIZE;
		if (put_user(c, buf + done))
			return done ? done : -EFAULT;
		done++;
	}

	return done;
}

static ssize_t esp8266_condev_write(struct file *file, const char __user *buf,
				    size_t count, loff_t *ppos)
{
	size_t i;

	for (i = 0; i < count; i++) {
		char c;

		if (get_user(c, buf + i))
			return i ? i : -EFAULT;
		esp8266_uart_putc(c);
	}

	return count;
}

static const struct file_operations esp8266_console_fops = {
	.read	= esp8266_condev_read,
	.write	= esp8266_condev_write,
	.llseek	= noop_llseek,
};

int __init esp8266_console_chardev_init(void)
{
	int ret = register_chrdev(ESP8266_CONSOLE_MAJOR, ESP8266_CONSOLE_NAME,
				  &esp8266_console_fops);

	if (ret)
		pr_err("esp8266: no console character device\n");
	return ret;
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
