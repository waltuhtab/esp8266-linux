// SPDX-License-Identifier: GPL-2.0
/*
 * Platform setup for the ESP8266EX (ESP-12E).
 *
 * No device tree, no PCI, no probe bus, no clock framework: the board is a chip
 * with a UART, an interrupt matrix and 4 MB of flash. The kernel gets a static
 * description, and the console is registered from platform_setup so it catches
 * the rest of the boot.
 */

#include <linux/init.h>
#include <linux/memblock.h>
#include <linux/io.h>
#include <linux/sched_clock.h>
#include <linux/string.h>

#include <asm/timex.h>
#include <linux/kernel.h>
#include <linux/reboot.h>

#include <asm/platform.h>
#include <platform/hardware.h>

extern void esp8266_console_init(void);

/*
 * TEMPORARY diagnostics.
 *
 * A byte straight to the UART0 FIFO, so a stop in early startup is visible on
 * the wire even though the console does not exist yet. The stub has already
 * set the divisor to the console's 115200, so these are readable.
 */
/*
 * The scheduler clock, which the kernel asks for a timestamp inside the very
 * first printk. Nothing registers one before time_init(), and the scheduler
 * clock's read function is a NULL pointer until something does, so that first
 * printk jumps to address zero. This chip's counter is the CPU's own cycle
 * counter, running at a fixed 80 MHz, so the platform registers it here, in
 * init_arch, which is the earliest C code that runs.
 */
static u64 notrace esp8266_sched_clock_read(void)
{
	return get_ccount();
}

static void esp8266_marker_putc(void __iomem *fifo, char c)
{
	unsigned int count;
	int i;

	/* Wait for room. Without this the markers overwrite each other in the
	 * 128-byte TX FIFO: the first image that printed eight hex digits per
	 * marker lost the middle of its output that way.
	 *
	 * And wait for the FIFO to be empty, not merely for room. The console
	 * init rewrites CONF0 and CLKDIV later in the boot, and every byte still
	 * sitting in the FIFO at that moment never reaches the wire. That is why
	 * the markers between head.S's 'U' and printk's 'p' - A, the digits 1-9,
	 * and the vsnprintf probes - have never appeared in any capture. A bound
	 * keeps a UART that stops counting from hanging the boot. */
	for (i = 0; i < 200000; i++) {
		count = (readl((void __iomem *)ESP8266_UART0_PADDR
			       + ESP8266_UART_STATUS)
			 >> ESP8266_UART_TXFIFO_S) & ESP8266_UART_TXFIFO_CNT;
		if (count == 0)
			break;
	}

	writel(c, fifo);
}

void esp8266_early_marker(char c)
{
	void __iomem *fifo = (void __iomem *)ESP8266_UART0_PADDR + ESP8266_UART_FIFO;
	unsigned long sp = (unsigned long)__builtin_frame_address(0);
	int i;

	esp8266_marker_putc(fifo, c);
	/* The stack pointer in eight hex digits, so a stack problem shows up
	 * as a number instead of a theory. The kernel stack sits at
	 * 0x3ffe8000 and grows down from the top of its 4 KiB. */
	for (i = 28; i >= 0; i -= 4) {
		unsigned int nib = (sp >> i) & 0xf;

		esp8266_marker_putc(fifo, nib < 10 ? '0' + nib : 'a' + nib - 10);
	}
	esp8266_marker_putc(fifo, ' ');
}

extern void esp8266_uart_start_rx(void);
extern int esp8266_console_chardev_init(void);

void __init platform_init(bp_tag_t *bp)
{
	/* Nothing hands this kernel a memory description: there is no device
	 * tree and the boot stub passes no parameter list. Without this the
	 * kernel panics in bootmem_init() with "No memory found!". setup_arch()
	 * reserves the kernel image and its data out of this range afterwards,
	 * so what is left for the allocator is the gap between the end of the
	 * kernel's bss and the ROM's 16 KiB. */
	extern unsigned long ccount_freq;
	/* Brackets. Four bursts of the same letter, one at the top of
	 * platform_init and one after each step, so a capture says exactly
	 * which step swallows output instead of only that something did. */
	memblock_add(ESP8266_DRAM_START, ESP8266_DRAM_END - ESP8266_DRAM_START);
	/* The probes run before sched_clock_register, because that call does a
	 * pr_info, which is the first printk in the boot and the one that dies:
	 * nothing after it has ever reached the wire. */
	ccount_freq = ESP8266_CPU_CLOCK;
	sched_clock_register(esp8266_sched_clock_read, 32, ccount_freq);

}

void __init platform_setup(char **cmdline)
{
	esp8266_console_init();
}

void platform_idle(void)
{
}

/* No MMU and no clock framework: the CPU runs at a fixed 80 MHz out of reset
 * and this kernel does not change it. */
void platform_calibrate_ccount(void)
{
	extern unsigned long ccount_freq;

	ccount_freq = 80000000;
}

static int esp8266_restart(struct sys_off_data *data)
{
	/* Jump to the mask ROM's reset vector; there is no other reset path
	 * that does not go through the vendor SDK. */
	((void (*)(void))ESP8266_ROM_RESET_VECTOR)();
	return NOTIFY_DONE;
}

static int __init esp8266_init(void)
{
	register_sys_off_handler(SYS_OFF_MODE_RESTART, SYS_OFF_PRIO_PLATFORM,
				 esp8266_restart, NULL);
	/* init_IRQ() has built the Xtensa interrupt controller by the time
	 * initcalls run, so this is the earliest safe place to ask for the
	 * UART's line. */
	esp8266_uart_start_rx();
	esp8266_console_chardev_init();
	return 0;
}

arch_initcall(esp8266_init);
