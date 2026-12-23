#!/bin/sh
# Apply the measured static-memory resizes to a clean Linux tree (7.3.10).
# Each group was applied and measured separately; see README "Size tuning".
# Run from the kernel source root. Then rebuild with the lx106 build command.
set -e

# Group 1 - config (no source edits)
./scripts/config --file "$O/.config" \
	--disable VT --disable VT_CONSOLE --disable UNIX98_PTYS \
	--set-val SERIAL_8250_NR_UARTS 1

# Group 2 - hash tables that assume a machine with caches and many users
sed -i 's/^#define IN_LOOKUP_SHIFT 10$/#define IN_LOOKUP_SHIFT 6/'      fs/dcache.c
sed -i 's/^#define PAGE_WAIT_TABLE_BITS 8$/#define PAGE_WAIT_TABLE_BITS 4/' mm/filemap.c
sed -i 's/^#define UCOUNTS_HASHTABLE_BITS 10$/#define UCOUNTS_HASHTABLE_BITS 4/' kernel/ucount.c
sed -i 's/^#define CLK_HASH_BITS 9$/#define CLK_HASH_BITS 4/'           drivers/clk/clk.c

# Group 3 - wait table
sed -i 's/^#define WAIT_TABLE_BITS 8$/#define WAIT_TABLE_BITS 4/'       kernel/sched/wait_bit.c

# Group 4 - printk ring 4 KB/128 descs -> 1 KB/32 descs.
# CONFIG_LOG_BUF_SHIFT cannot be lowered here: olddefconfig snaps it back to 12,
# so the two consumers are edited directly.
sed -i 's/^#define __LOG_BUF_LEN (1 << CONFIG_LOG_BUF_SHIFT)$/#define __LOG_BUF_LEN (1 << 10)/' kernel/printk/printk.c
sed -i 's/^_DEFINE_PRINTKRB(printk_rb_static, CONFIG_LOG_BUF_SHIFT - PRB_AVGBITS,$/_DEFINE_PRINTKRB(printk_rb_static, 10 - PRB_AVGBITS,/' kernel/printk/printk.c

# Group 5 - features for hardware this chip is not (measured separately)
./scripts/config --file "$O/.config" \
	--disable SYSFS --disable KERNFS \
	--disable INPUT --disable SERIO --disable HID_SUPPORT --disable USB_SUPPORT \
	--disable HW_RANDOM --disable HWMON --disable GPIOLIB_LEGACY

# Group 6 - code that serves a disk, symbols or userspace conveniences
./scripts/config --file "$O/.config" \
	--disable BLOCK --disable KALLSYMS --disable AIO --disable EVENTFD \
	--disable SIGNALFD --disable TIMERFD --disable EPOLL --disable FUTEX

# Group 7 - printk ring to 512 B / 16 descs (the two consumers, see group 4)
sed -i 's/^#define __LOG_BUF_LEN (1 << 10)$/#define __LOG_BUF_LEN (1 << 9)/' kernel/printk/printk.c
sed -i 's/^_DEFINE_PRINTKRB(printk_rb_static, 10 - PRB_AVGBITS,$/_DEFINE_PRINTKRB(printk_rb_static, 9 - PRB_AVGBITS,/' kernel/printk/printk.c
