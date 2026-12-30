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
extern const char linux_banner[];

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

/* A bare hex number, no stack pointer, so a probe result stays one short token. */
static void esp8266_marker_hex(unsigned long v, int digits)
{
	void __iomem *fifo = (void __iomem *)ESP8266_UART0_PADDR + ESP8266_UART_FIFO;
	int i;

	for (i = (digits - 1) * 4; i >= 0; i -= 4) {
		unsigned int nib = (v >> i) & 0xf;

		esp8266_marker_putc(fifo, nib < 10 ? '0' + nib : 'a' + nib - 10);
	}
	esp8266_marker_putc(fifo, ' ');
}

/*
 * Probe vsnprintf from platform_init, before the banner, so the three things
 * this build's vsnprintf newly does can each be cleared or blamed on its own:
 * a byte load out of .rodata, an indirect jump through a jump table in
 * .rodata, and a read of the stack canary in .bss.
 *
 * The volatile pointers are load-bearing. With constant arguments gcc folds
 * snprintf into a memcpy and the call disappears from the image.
 *
 * P before any call, then for each call its letter and two numbers: the
 * return value and the first byte vsnprintf left in the buffer.
 *   Q  "%c" with the char from a volatile variable
 *   R  "%s" with the pointer from a volatile variable
 *   S  "%s" of linux_banner, the string the banner printk passes
 *   T  all three returned
 */
/*
 * Same shape as the printk path: a variadic entry, va_start, then vsnprintf.
 * Going through vsnprintf directly would mean building a va_list by hand;
 * going through snprintf would let gcc fold the call away.
 */
static int __init esp8266_vsnprintf_va(char *buf, size_t n, const char *fmt, ...)
{
	va_list ap;
	int ret;

	va_start(ap, fmt);
	ret = vsnprintf(buf, n, fmt, ap);
	va_end(ap);

	return ret;
}

static void __init esp8266_probe_vsnprintf(void)
{
	char buf[16];
	volatile char c = 'X';
	volatile const char *local = "L";
	volatile const char *banner = linux_banner;
	int n;

	esp8266_early_marker('\n');

	/*
	 * Before vsnprintf is called at all: two byte loads straight out of a
	 * string in .rodata, which is in the flash window. Every %-conversion
	 * path reads the format string the same way, so if this hangs or prints
	 * something other than "51 5a" ("Q", "Z"), the byte load out of flash
	 * is the problem and no amount of vsnprintf work will fix it.
	 */
	/* The flash byte load first, because it is the thing under test. Then a
	 * load from an address in no device and no RAM, which has to raise an
	 * exception. Then the vsnprintf probes. */
	{
		const char *s = "QQQQQQQQ";
		unsigned long a = (unsigned long)s & ~3UL;
		volatile unsigned char b;
		volatile unsigned long w;

		esp8266_early_marker('H');
		b = *(volatile unsigned char *)a;
		esp8266_marker_hex(b, 2);

		esp8266_early_marker('I');
		w = *(volatile unsigned long *)a;
		esp8266_marker_hex(w, 8);
	}


	esp8266_early_marker('P');

	memset(buf, 0, sizeof(buf));
	n = esp8266_vsnprintf_va(buf, sizeof(buf), "%c", (char)c);
	esp8266_early_marker('Q');
	esp8266_marker_hex((unsigned long)n, 2);
	esp8266_marker_hex((unsigned char)buf[0], 2);

	memset(buf, 0, sizeof(buf));
	n = esp8266_vsnprintf_va(buf, sizeof(buf), "%s", (const char *)local);
	esp8266_early_marker('R');
	esp8266_marker_hex((unsigned long)n, 2);
	esp8266_marker_hex((unsigned char)buf[0], 2);

	memset(buf, 0, sizeof(buf));
	n = esp8266_vsnprintf_va(buf, sizeof(buf), "%s", (const char *)banner);
	esp8266_early_marker('S');
	esp8266_marker_hex((unsigned long)n, 2);
	esp8266_marker_hex((unsigned char)buf[0], 2);
	esp8266_marker_hex((unsigned char)buf[1], 2);
	esp8266_early_marker('T');

	/* Now the same call printk makes: the same 8-byte prefix_buf and the
	 * same string. My probe used 16 bytes and passed, so if this stops, the
	 * size of the buffer is what matters. */
	memset(buf, 0, sizeof(buf));
	n = esp8266_vsnprintf_va(buf, 8, "%s", (const char *)banner);
	esp8266_early_marker('U');
	esp8266_marker_hex((unsigned long)n, 2);
	esp8266_marker_hex((unsigned char)buf[0], 2);
	esp8266_marker_hex((unsigned char)buf[1], 2);

	/*
	 * Optional second experiment, built with -DESP8266_PROBE_FAULT: prove
	 * whether a fault on this kernel reaches do_unhandled() at all. A store
	 * into instruction RAM raises StoreProhibited (29), which the probe on
	 * 2026-12-24 already proved on this chip. W then Y means the store did
	 * not fault; W then nothing means it did, and the exception path never
	 * reported it.
	 */
#ifdef ESP8266_PROBE_FAULT
	esp8266_early_marker('W');
	*(volatile unsigned long *)0x40100200 = 0x5a5a5a5a;
	esp8266_early_marker('Y');
#endif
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
	int k;

	/* Brackets. Four bursts of the same letter, one at the top of
	 * platform_init and one after each step, so a capture says exactly
	 * which step swallows output instead of only that something did. */
	for (k = 0; k < 8; k++)
		esp8266_early_marker('Z');

	memblock_add(ESP8266_DRAM_START, ESP8266_DRAM_END - ESP8266_DRAM_START);
	for (k = 0; k < 8; k++)
		esp8266_early_marker('E');

	/* The probes run before sched_clock_register, because that call does a
	 * pr_info, which is the first printk in the boot and the one that dies:
	 * nothing after it has ever reached the wire. */
	esp8266_probe_vsnprintf();
	for (k = 0; k < 8; k++)
		esp8266_early_marker('F');

	ccount_freq = ESP8266_CPU_CLOCK;
	sched_clock_register(esp8266_sched_clock_read, 32, ccount_freq);
	for (k = 0; k < 8; k++)
		esp8266_early_marker('G');

	esp8266_early_marker('A');	/* init_arch reached, memory declared */
}

void __init platform_setup(char **cmdline)
{
	esp8266_early_marker('B');	/* setup_arch reached */
	esp8266_console_init();
	esp8266_early_marker('C');	/* console registered */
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
