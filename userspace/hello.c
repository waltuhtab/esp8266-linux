// SPDX-License-Identifier: GPL-2.0
/*
 * Smallest possible program that proves exec on the ESP8266 port.
 *
 * No libc: the toolchain here is bare-metal xtensa-esp-elf, so the syscall
 * stubs are written out. The Xtensa Linux ABI takes the syscall number in a2,
 * the arguments in a6, a3, a4, a5, a8 and a9, returns in a2, and enters the
 * kernel with the `syscall` instruction.
 */

#define SYS_exit	1
#define SYS_write	4

static long sys_write(int fd, const void *buf, unsigned long count)
{
	register long a2 asm("a2") = SYS_write;
	register int a3 asm("a3") = fd;
	register unsigned long a4 asm("a4") = count;
	register const void *a6 asm("a6") = buf;

	asm volatile("syscall"
		     : "+r"(a2)
		     : "r"(a3), "r"(a4), "r"(a6)
		     : "memory");
	return a2;
}

static void sys_exit(int code)
{
	register long a2 asm("a2") = SYS_exit;
	register int a6 asm("a6") = code;

	asm volatile("syscall" : "+r"(a2) : "r"(a6) : "memory");
	for (;;)
		;
}

static const char message[] = "hello from userspace\n";

void _start(void)
{
	sys_write(1, message, sizeof(message) - 1);
	sys_exit(0);
}
