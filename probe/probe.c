/*
 * esp8266-linux boot probe.
 *
 * The smallest thing that can be flashed to an ESP-12E that answers the
 * questions the kernel port depends on, in the order they can fail:
 *
 *   1. does the boot ROM hand over to our entry point at all
 *   2. what clock and baud rate did it leave us on, and can we transmit
 *   3. does the flash cache map the image window at 0x40200000
 *   4. does code placed in flash execute through the cache (XIP)
 *   5. how much DRAM can we actually read and write
 *   6. does the receiver work (echo)
 *
 * Each stage prints a line before it runs and a line after, so the last line
 * on the console names the stage that died.
 *
 * No SDK, no libc. ROM functions used: uart_div_modify, ets_printf,
 * ets_delay_us, uart_rx_one_char, Cache_Read_Enable, ets_get_cpu_frequency.
 */

#define ROM_UART_DIV_MODIFY	((void (*)(int, int))0x400039d8)
#define ROM_ETS_PRINTF		((int (*)(const char *, ...))0x400024cc)
#define ROM_ETS_DELAY_US	((void (*)(unsigned int))0x40002ecc)
#define ROM_UART_RX_ONE_CHAR	((int (*)(unsigned char *))0x40003b8c)
#define ROM_CACHE_READ_ENABLE	((void (*)(int, int, int))0x40004678)
#define ROM_ETS_GET_CPU_FREQ	((int (*)(void))0x40002f0c)

#define UART0_BASE		0x60000000u
#define UART0_FIFO		(*(volatile unsigned int *)(UART0_BASE + 0x00))
#define UART0_CLKDIV		(*(volatile unsigned int *)(UART0_BASE + 0x14))
#define UART0_STATUS		(*(volatile unsigned int *)(UART0_BASE + 0x1c))

#define FLASH_WINDOW		0x40200000u

/* Must live in flash: this is the only thing that proves XIP works. */
__attribute__((section(".irom.text")))
int xip_probe(int arg)
{
	ROM_ETS_PRINTF("  xip: code is running from flash, arg %d\r\n", arg);
	return 0xc0def00d;
}

static void put_hex(unsigned int v)
{
	ROM_ETS_PRINTF("0x%08x", v);
}

extern char _bss_start[], _bss_end[];

static void zero_bss(void)
{
	volatile unsigned int *p;

	for (p = (volatile unsigned int *)_bss_start;
	     p < (volatile unsigned int *)_bss_end; p++)
		*p = 0;
}

static int cpu_mhz(void)
{
	int mhz = ROM_ETS_GET_CPU_FREQ();

	if (mhz < 20 || mhz > 400)
		mhz = 80;
	return mhz;
}

/* Unsigned divide without libgcc: the bare-metal link has no C library and
 * this toolchain's default libgcc is built big-endian. */
static unsigned int udiv(unsigned int n, unsigned int d)
{
	unsigned int q = 0, r = 0;
	int i;

	for (i = 31; i >= 0; i--) {
		r = (r << 1) | ((n >> i) & 1);
		if (r >= d) {
			r -= d;
			q |= 1u << i;
		}
	}
	return q;
}

static void uart_set_baud(int mhz, int baud)
{
	ROM_UART_DIV_MODIFY(0, udiv((unsigned int)mhz * 1000000u, (unsigned int)baud));
}

/* Say hello at every rate a terminal on this board plausibly sits on, naming
 * the rate, so whichever one is readable tells us both that the handoff
 * worked and what the console is set to. */
static void say_hello_at(int mhz, int baud)
{
	uart_set_baud(mhz, baud);
	ROM_ETS_DELAY_US(2000);
	ROM_ETS_PRINTF("\r\n[%d baud, cpu %d MHz] esp8266-linux probe: ROM handed over\r\n",
		       baud, mhz);
}

static void dram_probe(void)
{
	static const unsigned int addrs[] = { 0x3ffe0000, 0x3fff0000,
					      0x3fff8000, 0x3fffc000 };
	unsigned int top = 0;
	unsigned int i;

	for (i = 0; i < sizeof(addrs) / sizeof(addrs[0]); i++) {
		volatile unsigned int *p = (volatile unsigned int *)addrs[i];
		unsigned int save = *p;

		*p = 0x5a5a1234;
		if (*p == 0x5a5a1234)
			top = addrs[i];
		*p = save;
	}
	ROM_ETS_PRINTF("  dram: highest word that read back what was written: ");
	put_hex(top);
	ROM_ETS_PRINTF("\r\n");
}

void main(void)
{
	unsigned int hdr, *magic;
	int mhz, xip_ret;
	unsigned char c;

	zero_bss();

	mhz = cpu_mhz();

	/* Stage 1: whatever the ROM left us, at whatever rate it left it. */
	ROM_ETS_PRINTF("\r\n[rom state: cpu %d MHz, uart clkdiv %d] esp8266-linux probe: ROM handed over\r\n",
		       mhz, (int)UART0_CLKDIV);

	/* Stage 2: the three rates a console on this board is likely set to. */
	say_hello_at(mhz, 74880);
	say_hello_at(mhz, 115200);
	say_hello_at(mhz, 9600);
	uart_set_baud(mhz, 115200);
	ROM_ETS_DELAY_US(2000);
	ROM_ETS_PRINTF("  uart: staying at 115200 from here\r\n");

	/* Stage 3: cache. Before this call the flash window is not mapped;
	 * after it, flash offset N appears at 0x40200000 + N. */
	ROM_ETS_PRINTF("  cache: enabling read cache...\r\n");
	ROM_CACHE_READ_ENABLE(0, 0, 1);
	ROM_ETS_DELAY_US(1000);

	hdr = *(volatile unsigned int *)FLASH_WINDOW;
	ROM_ETS_PRINTF("  cache: [0x40200000] = ");
	put_hex(hdr);
	if ((hdr & 0xff) == 0xe9)
		ROM_ETS_PRINTF("  our image header (magic E9): window mapped\r\n");
	else
		ROM_ETS_PRINTF("  not our header: window not mapped as expected\r\n");

	/* Stage 4: execute from flash. The linker places xip_probe in the irom
	 * segment, so this call is a jump into the cache window. */
	ROM_ETS_PRINTF("  xip: calling into the flash window...\r\n");
	xip_ret = xip_probe(42);
	ROM_ETS_PRINTF("  xip: returned ");
	put_hex((unsigned int)xip_ret);
	ROM_ETS_PRINTF("%s\r\n", xip_ret == (int)0xc0def00d ?
		       "  as expected" : "  WRONG value");

	/* Stage 5: DRAM extent. */
	dram_probe();

	/* Stage 6: can IRAM be used as data memory?
	 *
	 * The kernel's ceiling on this chip is set by how much writable RAM it
	 * has. DRAM is 80 KiB. If the 32 KiB of instruction RAM also answers
	 * data loads and stores, the ceiling moves by 40%. Nothing in the SDK
	 * places data there, and a trap here reboots the chip, which is itself
	 * the answer: if the console goes back to the banner, IRAM is
	 * instruction-only. */
	ROM_ETS_PRINTF("  iram: testing 0x40102000-0x40107000 as data (a reboot here means no)\r\n");
	{
		static const unsigned int iaddrs[] = { 0x40102000, 0x40104000,
						       0x40106000, 0x40107000 };
		unsigned int i;

		for (i = 0; i < sizeof(iaddrs) / sizeof(iaddrs[0]); i++) {
			volatile unsigned int *p = (volatile unsigned int *)iaddrs[i];
			unsigned int save = *p;

			*p = 0xa5a5c3c3;
			ROM_ETS_PRINTF("  iram: ");
			put_hex(iaddrs[i]);
			ROM_ETS_PRINTF(" wrote, read back ");
			put_hex(*p);
			ROM_ETS_PRINTF("%s\r\n", *p == 0xa5a5c3c3 ? "  writable" : "  not writable");
			*p = save;
		}
	}

	/* Stage 7: receive path. */
	ROM_ETS_PRINTF("  uart: type anything, it echoes\r\n> ");
	for (;;) {
		c = 0;
		ROM_UART_RX_ONE_CHAR(&c);
		if (c) {
			UART0_FIFO = c;
			if (c == '\r')
				UART0_FIFO = '\n';
		}
	}
}
