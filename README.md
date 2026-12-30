# esp8266-linux: abandoned, Dec 30 2026

**Linux boots on the ESP-12E and stops at the allocator. The project is over.**

Linux 7.3.10 was ported to the ESP8266EX (ESP-12E): a platform layer, XIP from
the 1 MiB flash cache window, a polled UART console, a boot stub, an image
packer and a flat-binary loader. On the board it runs `start_kernel`, prints its
banner and its memory layout, builds zonelists, and starts the slab allocator.
Then it stops, and it cannot go further on this chip. The wall is RAM:

| | |
| --- | --- |
| data RAM on the chip | 80 KiB (`Total pages: 20` in the kernel's own log) |
| kernel statics | 39 KiB `.data` + 19 KiB `.bss` |
| reserved by memblock | 4 pages |
| **free once the kernel is up** | **about 13 KB** |
| what the slab allocator needs | about 52 KB: 13 kmalloc sizes, one cache and one slab page each |

It creates four of those caches and panics with `Out of memory when creating
slab kmalloc-96`. Closing the gap would mean taking the kernel's static state
from 58 KiB down to about 18 KiB. That is not trimming features, it is deleting
the kernel, and what was left would not be Linux.

So there is no shell, no filesystem and no userspace, and none of the three
editions that were planned (internet, bare bones, offline). What exists is a
Linux kernel that boots on an 80 KiB chip, which is further than this project
expected to get, and one measured wall it cannot pass.

**[STATUS.md](STATUS.md) has the whole story**: every fix, every measurement, the
serial captures they rest on, how to build and how to flash. The sections below
are the history that led here.

---

# esp8266-linux

Running Unix on an ESP8266EX (ESP-12E, Xtensa LX106, ~80 KB usable DRAM,
4 MB SPI flash). This repo holds the build recipes, configs, patches and the
numbers that decided each attempt.

## What this is

Four attempts, in order: native Linux, an ARM emulator, a survey of what fits
when the emulator's guest RAM lives in real DRAM, and CP/M running today.

## 1. Native Linux: dead, measured

Linux 7.3.10 built for the chip: ARCH=xtensa, no-MMU, XIP on, call0 kernel ABI,
a new `lx106` core variant (headers from the ESP8266 RTOS SDK), platform XTFPGA,
data and XIP data based at 0x3ffe8000. Toolchain: Espressif xtensa-esp-elf
16.2.0 driven through its esp8266 dynconfig.

    .text      1,741,807
    .xt.lit       73,496   Xtensa literal pools, flash-resident under XIP
    .rodata      485,264
    .init.text    99,060   freed after boot
    .data         84,800   includes init_thread_union, the 8 KB init stack
    .bss          48,776
    .init.data    15,528   freed after boot

Steady-state RAM, .data + .bss = 133,576 bytes = 130.4 KiB against ~80 KiB
available: 1.63x over, with no heap and no userspace, from a config already
stripped of networking, modules, ext4, NFS, SCSI and debug.

Text is a second, independent wall: 2.30 MiB of text plus literals plus rodata
against the 1 MiB flash-cache window at 0x40200000.

Verdict: dead. Nothing in the port forbids the chip's ABI - mainline has a
call0 kernel ABI, call0-only userspace, no-MMU and XIP (xip_kc705_defconfig
ships a working XIP nommu config). The RAM and the mapping window are what kill it.

### The resize experiment: how far the statics shrink, and where it stops

Nothing was removed. Every static allocation of 512 bytes or more in the linked
image was inventoried, mapped to the thing that sizes it, and resized for one
CPU, 80 KB of RAM, no hotplug, no NUMA, one serial port. Four groups, rebuilt
and measured after each.

    item                     sized by                              before -> after
    init_thread_union        KERNEL_STACK_SHIFT=13 (8 KB stack)        8,192 -> 8,192
    _printk_rb_static_infos  2^(LOG_BUF_SHIFT-PRB_AVGBITS) descs     11,264 -> 2,816
    __log_buf                1<<CONFIG_LOG_BUF_SHIFT                  4,096 -> 1,024
    printk pbufs (2x)        1024-char line buffers                   6,144 -> 6,144
    cpuhp_hp_states          CPUHP_AP_ONLINE_DYN entries              4,720 -> 4,720
    object_map (mm/slub.c)   MAX_OBJS_PER_PAGE                        4,096 -> 4,096
    zeroes (compiler-local)  PAGE_SIZE scratch                        4,096 -> 4,096
    kernfs_pr_cont_buf       PAGE_SIZE scratch                        4,096 -> 4,096
    in_lookup_hashtable      IN_LOOKUP_SHIFT=10                       4,096 -> 256
    ucounts_hashtable        UCOUNTS_HASHTABLE_BITS=10                4,096 -> 64
    accent_table (VT keymap) VT enabled                               3,072 -> 0
    __dtb_start              built-in DTB                             2,983 -> 2,983
    irq_desc                 NR_IRQS = XCHAL_NUM_INTERRUPTS+1 = 35    2,240 -> 2,240
    timer_bases              NR_CPUS                                  2,132 -> 2,132
    clk_hashtable            CLK_HASH_BITS=9                          2,048 -> 64
    folio_wait_table         PAGE_WAIT_TABLE_BITS=8                   2,048 -> 128
    bit_wait_table           WAIT_TABLE_BITS=8                        2,048 -> 128
    translations (VT)        VT enabled                               2,048 -> 0
    serial8250_ports         SERIAL_8250_NR_UARTS=4                   2,176 -> 544
    tasklist_lock            one cacheline-padded rwlock              2,048 -> 2,048
    runqueues                NR_CPUS (already 1)                      1,680 -> 1,680
    sys_call_table           syscall count                            1,892 -> 1,892

Measured, .data + .bss, after each group:

    baseline                                                         133,576
    1  config: VT off, Unix98 ptys off, SERIAL_8250_NR_UARTS 4 -> 1    116,424   -17,152
    2  hash tables: IN_LOOKUP_SHIFT 10->6, PAGE_WAIT_TABLE_BITS 8->4,
       UCOUNTS_HASHTABLE_BITS 10->4, CLK_HASH_BITS 9->4               104,648   -11,776
    3  wait table: WAIT_TABLE_BITS 8->4                               102,728    -1,920
    4  printk ring: 4 KB / 128 descs -> 1 KB / 32 descs                90,056   -12,672

90,056 bytes = 87.9 KiB, 8,136 over the ~81,920 usable: 1.10x. Nothing in the
four groups deletes a subsystem. Scheduler, VFS, printk, timer and IRQ core,
page allocator, slub and sysfs are all still present and doing their normal
work. The kernel is still a Linux kernel in composition. It is 8 KB over, and
it has not allocated a task struct, a page table or a slab yet.

Where it stops: the remaining 90 KB is the init stack (8,192), printk (9,984),
the CPU hotplug state table (4,720), slub's object map (4,096), two PAGE_SIZE
scratch buffers (8,192), irq_desc (2,240), timer bases (2,132), tasklist_lock
(2,048), the runqueues (1,680), sys_call_table (1,892), and a long tail of
small statics. Each is either a page-sized buffer the code indexes with
PAGE_SIZE, or a core structure whose size is the structure. Getting the last
8 KB means deleting one of those subsystems, and at that point the label is
wrong.

One more resize exists and is deliberately not applied: the init stack, 8 KB
to 4 KB, exactly -4,096 bytes (only the init stack is static; per-task stacks
come from the page allocator). With !SMP and !PREEMPT the deepest chain is
probably under 2 KB, but nobody has measured it on this board, so it stays at
8 KB until someone does.

The second wall does not move. Even a kernel that fit in RAM would need its
code split or paged: XIP text is 2,259,571 bytes against the 1 MiB flash-cache
window at 0x40200000. Shrinking the statics by 43,520 bytes does not move the
code by a byte, and the code wall is the one people do not expect, because it
is independent of every RAM number above.

Reproduce: `scripts/size-tuning.sh` applies all four groups to a clean 7.3.10
tree (config via scripts/config, source via the four constants and the printk
ring), and `patches/size-tuning.patch` is the source half as a diff.

### Removing what the hardware cannot use

A different cut from the one above: not shrinking a table, but dropping features
that exist for hardware this chip is not. Measured after each group, text and
RAM separately because they hit different walls.

CPU hotplug, the obvious candidate: nothing to remove. `CONFIG_HOTPLUG_CPU` does
not exist for xtensa and is not set anywhere in this config, and
`cpuhp_hp_states` is not a per-CPU array as its name suggests. It is the static
table of hotplug steps, 59 entries of 80 bytes, and the boot path itself
dispatches through it to initialize every subsystem in order. Deleting it
deletes the initialization mechanism, not a feature the hardware lacks.
Measured saving: 0 bytes.

`CONFIG_SYSFS` and `CONFIG_KERNFS` off: text -68,956, .data -1,248, .bss -8,320,
RAM -9,568. The kernel still links, and `/sys` is simply empty. Nothing in this
config registers a sysfs attribute that the boot path needs, and devtmpfs does
not sit on kernfs, so `/dev` still appears.

Input, serio, HID, USB, hardware random and hwmon off: text -148,932, .data
-2,912, .bss -120, RAM -3,032. Per item, text from the objects that were linked
before the cut:

    drivers/input            90,487   evdev, joydev, the keyboard and mouse stack
    drivers/hid              41,936   HID core and hid-generic
    drivers/hwmon             6,727
    drivers/char/hw_random    4,387
    drivers/usb                 207   the little that was left without a host driver
    drivers/tty/serio             0   built nothing without a port
    drivers/scsi                  0   built nothing without a disk

Could not remove, honestly:

- `CONFIG_SCSI_MOD` stays on even when disabled: something in the block layer
  selects it. It builds no objects, so it costs nothing.
- `CONFIG_GPIOLIB_LEGACY` stays on: selected by the GPIO path this platform uses.
- `DEVTMPFS` and `PROC_FS` are kept on purpose. A booting kernel needs `/dev`
  and it needs `/proc` for anything to look at; together they are a few KB of
  text and no measurable RAM.
- The CPU hotplug step table, as above.

Where the two walls stand:

    text        2,330,307 -> 2,041,683    1.95 MiB against the 1 MiB window
    .data+.bss    133,576 ->    77,456    4,464 spare of ~81,920

RAM fits for the first time, with 4,464 bytes spare. It cannot boot with them.
The first task needs a kernel stack (KERNEL_STACK_SIZE, 8,192 bytes) plus a
task_struct (~1.6 KB on 32-bit !SMP) out of the same memory, about 9.6 KB, so
the kernel links with 4,464 bytes spare and is roughly 5 KB short of being able
to create one task, before a slab cache, a dentry or an inode exists. That is
the honest number: it links, and then it has nothing to run with.

The flash wall barely moved. 148,932 bytes of text is 14% of the window the
code has to fit in, and the text is still 993,107 bytes over it.

`configs/lx106_defconfig.min` is this configuration as savedefconfig writes it,
31 lines.

### Cutting code, and what the flash window actually is

Code and RAM are different walls, so the cuts are measured separately.

Block layer, KALLSYMS, AIO, EVENTFD, SIGNALFD, TIMERFD, EPOLL and FUTEX off:
text -473,988, .data -1,952, .bss -1,816. All eight were genuinely enabled.
Nothing in this config opens a disk, and none of the fd families is reachable
from a boot path.

Display: already nothing. LOGO, DUMMY_CONSOLE, FB, DRM, BACKLIGHT, FONT and VT
are all unset and not selected by anything. The console layer in this build is
the 8250 driver on one port plus the printk ring, so there is no saving to
claim here.

Two corrections to the inventory above, from measuring the symbols by the gap
to the next one rather than trusting nm's size field:

- `tasklist_lock` is not 2,048 bytes. The size field included alignment padding
  up to the next symbol. The lock is about 64 bytes, and on one core there is
  nothing to reclaim.
- `irq_desc` is already minimal. NR_IRQS is 16, not 35: XCHAL_NUM_INTERRUPTS is
  15 and CONFIG_PLATFORM_NR_IRQS is already 0. 16 entries of the 140-byte
  struct is 2,240 bytes, sized to exactly this chip's interrupt lines.
- `object_map` was SLUB debug, not slub. CONFIG_SLUB_DEBUG depends on SYSFS, so
  turning SYSFS off dropped it silently: 4,096 of the 9,568 SYSFS saving was
  this array.

printk went further: 4 KB/128 descs at baseline, 1 KB/32, now 512 B/16 descs
(512 + 1,408 of descriptors = 1,920, another 1,920 saved). That is the floor
worth taking: about 16 messages at the ring's own 32-byte average, enough to
watch a boot. One more halving buys 960 bytes and leaves 8 messages.

The init stack is still 8,192 and still unapplied. What would justify 4 KB: fill
init_thread_union with 0xA5 before first use, boot, and at the end of
kernel_init print the offset of the last 0xA5 byte scanning down from the top,
then repeat with a timer storm, a serial interrupt during printk and a faulting
page to force the deepest paths. Under 2 KB peak with margin makes 4 KB
defensible; over 3 KB does not. KERNEL_STACK_SHIFT 12 is the one-line change.

What is left in drivers/, text: 272,006 total. tty 91,096 (serial 46,754, 8250
23,506), base 72,049, of 49,515, clk 41,765, char 12,851, irqchip 1,044.
clocksource, gpio and mtd build nothing. The 8250 driver is one port, no
quirks, no DMA.

`drivers/of` at 49,515 text is the one real hardware-description cost. Replacing
it is code, not config: the platform registers its devices from the tree, so
dropping OF means a static platform description that registers the same UART,
timer and interrupt controller. Ceiling on the saving is about 49 KB, 3% of the
window.

    text        1,567,695  (1.50 MiB)  + .rodata 163,024 = 1,730,719
    .data+.bss     71,576  of ~81,920, 10,344 spare

Against the window: 682,143 bytes over. Against RAM: it fits, and one task
needs about 9.6 KB, so it is within roughly 700 bytes of being able to create a
single task, with nothing left for slab, dentries or inodes.

#### The flash window is not fixed

The 1 MiB window is bank-switched, not a hard limit. `Cache_Read_Enable(odd_even,
mb_count)` maps any 1 MiB bank of the 4 MiB flash into 0x40200000 by writing
bits in 0x3FF0000C, and Espressif's own loader runs two 1 MiB images from one
chip that way. Sources: Richard Burton's decompilation
(https://richard.burtons.org/2015/06/12/esp8266-cache_read_enable/) and the
workaround write-up
(https://richard.burtons.org/2015/06/11/memory-map-limitation-workaround/).

So the 1.73 MB kernel could live in two banks with the window switched between
them. The cost model is switches per second, not bytes per second: a switch is
register writes plus a cache invalidate, not an SPI read. But the granularity
is 1 MiB, not a page. There is no 4 KB demand paging; the kernel has to be laid
out in banks, with the switch routine and the cross-bank trampolines resident in
IRAM, which is 32 KB and already tight. RAM for the mapping itself is close to
zero, because the map is the linker layout rather than a page table.

That makes the flash wall a linker-layout and calling-convention project, and
the only path that runs 1.73 MB of kernel in a 1 MiB window. It is also the
largest single piece of work in this effort, and it still lands on a kernel that
cannot afford its first task by about 700 bytes. Both are true; the window is
not a hardware wall, and nothing here says the kernel will boot when it is
solved.

### The 4 KB stack build, the bank layout, and what a flashable image still needs

#### The stack test, built and instrumented in one image

KERNEL_STACK_SHIFT 12 with the watermark probe in the same build:

    .data 43,104   (-4,096, exactly the init stack)
    .bss  24,376
    RAM   67,480   of ~81,920, 14,440 spare
    text  1,567,823

The probe paints init_thread_union with 0xA5 from the bottom of the stack up to
1 KB below the current frame in start_kernel, and in kernel_init scans up from
the bottom for the first non-0xA5 byte and prints
`stack watermark: peak N of 4096 bytes, M left`. One boot of that image answers
the question, and if the peak comes back above about 3 KB the 4 KB stack is
wrong and the print says so.

The catch, and it is the honest one: there is nothing to flash it to yet. The
image is an ELF for the XTFPGA platform. It has no ESP8266 boot header, no
cache setup and no initramfs, so the watermark cannot be collected until the
platform port below exists. The instrumentation is not wasted, it is waiting on
the port.

#### Bank layout design

Constraints, from the chip: one 1 MiB window at 0x40200000, bank-switched in
1 MiB units by Cache_Read_Enable(odd_even, mb_count) writing bits 16-18 of
0x3FF0000C. Four banks on a 4 MB part. IRAM is 32 KB at 0x40100000 and is the
only memory that executes regardless of which bank is mapped. ROM is always
present.

Residency rule: everything that runs while the window changes must be in IRAM or
ROM. That is the switch routine, the trampolines, and the interrupt entry path,
and interrupts have to be off across a switch because an ISR taken between the
bank write and the jump lands in the wrong bank.

The cost model is the thing that decides whether this works. A switch is a few
register writes plus a cache invalidate, so the switch itself is microseconds.
The cache refill is not: the window is served by the flash cache, and after an
invalidate the next code fetched comes off SPI at 40 MHz. A 16 KB refill at that
rate is about 4 ms. So a bank switch costs milliseconds of cold cache, not a
cycle count, and a design that switches on every call boundary would spend most
of its time refilling.

Which gives the only tractable shape: not paging, and not two equal banks with
trampolines everywhere, but a resident hot set in bank 0 and cold code overlaid
from banks 1-3. The hot set has to be under 1 MiB including rodata. Today .text
is 1,314,347 and .rodata 163,056, so the hot set is over the window by roughly
430 KB before any cold code is moved out; getting under it means moving whole
subsystems to overlay and proving they are cold. Cold code that is genuinely
cold is init.text (87,420, freed after boot), probe and error paths, and drivers
that are not on the boot path.

How the linker script expresses it: `-ffunction-sections`, named output sections
`.bank0`/`.bank1` with `AT()` load addresses at flash offsets, a symbol table of
overlay entry points, and IRAM-resident stubs for each entry that switch, call,
switch back. Nothing in the kernel's current linker script does this; it is new
machinery, and it has to be tested with the port that does not exist yet.

#### What stands between this build and a flashable image

Everything, and the platform port is the bigger half. XTFPGA is the only
mainline Xtensa platform with XIP, and it is an FPGA board with a UART, an
interrupt controller and a timer that this chip does not have in the same shape.
An ESP8266 platform needs:

- boot ROM handoff: the ROM loads a header at flash offset 0 (magic 0xE9, block
  count, entry point, checksummed blocks) into IRAM and jumps. A stub of a few
  hundred bytes that sets the cache window, then jumps into XIP text.
- image header and flash layout: writing the ELF into that header format, and a
  flash command at the right offset.
- cache setup: Cache_Read_Enable for the window, and the i-cache/d-cache
  enable sequence the SDK does before user code runs.
- UART: the 8250-compatible block at 0x60000000 with the chip's own clock
  divider register. Needs a platform device, a clock, and the divider set
  before printk works, so it is the first thing that must work.
- interrupt controller: the ESP8266 interrupt matrix registers, an irqchip
  driver that maps peripheral sources onto the 15 core interrupt levels.
- timer: FRC1/FRC2 for the clock event and the CPU cycle counter for the clock
  source, which is a clocksource and clockevent driver.
- static platform description to replace the device tree, or keep OF and ship a
  DTB.
- an initramfs or an init to run, and with 14,440 bytes spare there is no room
  for one in RAM.

Realistic size: 1,200 to 1,500 lines of new kernel code across five small
drivers plus a boot stub, and a linker script change. That is weeks of work for
someone who knows the chip, done over serial with no debugger, and it is larger
than the bank layout. The bank layout also cannot be tested before the port
exists, so the order is port first, then banks, then the stack number, which
means the stack number arrives last even though it is the smallest change.

## 2. uARM8266, ARM emulator running Ubuntu 9: builds, cannot boot

Builds clean with arduino-cli and esp8266 core 3.1.2 once `cpu.h` is fixed to
`CPU.h` (the tree is case-insensitive-Windows native). 324,672-byte image; RAM
44,980/80,192 bytes, IRAM 59,823/65,536.

It cannot boot: emu_alloc() is stubbed to 0, so guest RAM lives behind a callout
that performs one SD file or websocket transaction per guest memory access; the
default network-boot path has no client script anywhere in the repo; and the
transfer functions never copy their buffers.

Verdict: structurally pointless, not merely untested. The SD-backed guest RAM
is the reason the emulator approach had to be rethought with guest RAM in DRAM.

## 3. What fits, emulated, with guest RAM in the ESP's own DRAM

Budget: ~80 KB bare metal. With the SDK's WiFi and TCP/IP stacks the free heap
is under 48 KB, so 80 KB means no WiFi.

1. **LSX**, Unix V6 cut down for LSI-11, no MMU: guest floor 40 KB (16 KB system
   + 24 KB user), kernel 15,602 bytes, largest binary /lib/c1 at 22,950 bytes,
   disks are two 256 KB RX01 floppies (512 KB, fits in flash). Emulator ~12 KB,
   so 52 KB of 80. Real Unix, real shell. Not ported to ESP8266 by anyone.
2. **CP/M 2.2 on Z80**: 64 KB guest + ~14 KB emulator; already runs on this chip
   twice. Not Unix, but a real OS with a real prompt.
3. **Mini-UNIX**: 56 KB guest + ~12 KB emulator = 68 KB of 80, no margin, and
   its RK05 packs are 2.4 MB each.
4. Unix V6 full (96-248 KB plus an MMU), ELKS (128 KB minimum), UZI and OS-9
   (64 KB address space plus banking): do not fit.

Verdict: LSX is the only real Unix that fits; CP/M is the one that works today.

## 4. CP/M 2.2, built and flashable

mengstr/cpm8266 (MIT, 2017) NOSDK build at 160 MHz with a 64 KB CP/M machine,
rebuilt from source here.

    text 12,960 / data 10 / bss 70,416
    largest bss symbol: machine = 65,784 bytes (64 KB guest RAM + state),
    so the emulator's own overhead is ~4.6 KB with 13 KB of code in flash.

Image: 4 MB, firmware at 0x0, 15 disks from 0x3c0000 downward at 0x3f000 pitch.
Flash and run:

    esptool.py --chip esp8266 --port COMx --baud 921600 write_flash 0x0 cpm8266-esp12e-nosdk-64k.bin
    console 9600 8N1, press Enter twice to autobaud

Then `DIR` (lists ASM.COM, DDT.COM, ED.COM, PIP.COM, STAT.COM and the rest),
`TYPE FILES.TXT`, and `STAT DSK:` for drive geometry - that last one proves the
disk layer is real. `B:` then `DIR` switches disks.

## 5. WiFi edition: builds, telnet on 23, 42 KB of CP/M RAM

Built against ESP8266 NONOS SDK 2.0.0 (the 1.5.4 the tree was written for is not
obtainable any more; 2.0.0 is the closest era that still ships liblwip, libupgrade
and libcrypto). Toolchain: xtensa-lx106-elf-gcc 10.3 from the Arduino core.

Fixes needed to link a 2017 WIFI target against that SDK:
- espincludes.h's hand-written ets_* prototypes collide with osapi.h; guarded
  under NOSDK so the SDK's own declarations win for WIFI.
- eagle.app.v6.ld from the SDK (the Arduino package ships only eagle.flash.*.ld).
- link line: -lmain -lnet80211 -lwpa -lwpa2 -llwip -lpp -lphy -lupgrade -ldriver
  -ljson -lcrypto, plus -lc for memchr.

Measured, image at 42 KB of CP/M RAM:
    text 237,899  data 892  bss 73,096
    _heap_start 0x3fffa9a0, free heap 5,728 bytes of the 80 KB DRAM segment

The RAM arithmetic, measured by rebuilding at each size and reading _heap_start
(DRAM segment ends at 0x3fffc000):

    CP/M RAM   free heap, upstream buffers   free heap, trimmed buffers
     38 KB           9,056                         9,824
     40 KB           7,008                         7,776
     42 KB           4,960                         5,728
     44 KB           2,912                         3,680
     46 KB             864                         1,632
     48 KB        does not link

Trimming IOBUFSIZE from 512 to 128 in conio.c and wifi.c buys 768 bytes total.
Trimming flashBuf from 4,096 to 512 was costed at 3,584 bytes and then rejected:
FlushDisk() erases a 4 KB sector and writes the whole buffer back, so a 512-byte
buffer would erase 4 KB and rewrite only 512 bytes, destroying the rest of the
block. Every CP/M disk write would corrupt the neighbouring seven sectors.

So: 42 KB ships (5.7 KB free heap), 44 KB is the aggressive option at 3.7 KB,
46 KB leaves 1.6 KB and is not defensible, 48 KB does not fit at all. The cost of
WiFi itself is about 32 KB: under 48 KB free heap with the SDK's stacks loaded
against over 80 KB bare metal.

### Setup: credentials are entered on the serial console

Nothing is compiled in. On boot the firmware asks the NONOS SDK for its stored
station config (`wifi_station_get_config`, which reads the flash copy). If the
SSID is empty it prompts on UART0 at 9600 8N1 for SSID and password, saves them
with `wifi_station_set_config` (the SDK persists them to flash), connects, and
starts CP/M. Later boots reuse the stored config and never ask. If a connection
attempt does not get an IP within 20 seconds it prints a failure line and asks
again, up to three attempts, then starts CP/M anyway rather than hanging.

First boot, exactly as it appears on the terminal at 9600:

    ESP8266 CP/M - WiFi edition
    === ESP8266 CP/M - WiFi setup ===
    SSID: MyNetwork
    Password: **********
    Connected. telnet 192.168.1.42 23

Second and later boots:

    ESP8266 CP/M - WiFi edition
    Connecting to saved network...
    Connected. telnet 192.168.1.42 23

If the stored network is gone:

    ESP8266 CP/M - WiFi edition
    Connecting to saved network...
    Could not connect. Enter the credentials again.
    SSID:

The setup lines all print before CP/M starts and before the console is switched
to the telnet socket, so nothing collides with the guest's own output. Changing
networks: there is no key to press, the prompt only appears when the stored
credentials fail, so flash the image again (write_flash at 0x0 leaves the SDK
config sector alone) or erase_flash first to force a fresh prompt.

v0.2 shipped with the upstream author's own SSID and password compiled in and is
superseded by v0.3.

### Serial baud: why v0.3 printed garbage

v0.3 switched the CPU to 160 MHz with a raw register poke plus
`ets_update_cpu_frequency(160)`, then computed the UART divider as
160000000/9600. The register poke does not move the clock the way the SDK
expects, and `ets_update_cpu_frequency` only updates bookkeeping, so the chip
was still at the SDK's default 80 MHz while the divider assumed 160. The UART
therefore ran at 4800 and a terminal at 9600 saw noise.

v0.3.1 fixes it: `system_update_cpu_freq(160)` (the SDK call, which moves the
clock and keeps its bookkeeping in step), then the divider computed from
`system_get_cpu_freq()` rather than a hardcoded number. It also prints a
labelled line at 115200, 74880, 4800 and 9600 in turn, so whichever rate the
terminal is set to, one line is readable and names the rate that works:

    [cpm8266] readable at 115200
    [cpm8266] readable at 74880
    [cpm8266] readable at 4800
    [cpm8266] readable at 9600 (cpu 160 MHz)

The serial (NOSDK) build never had this problem because it autobauds: InitUart()
followed by AutoBaud(), which measures the first keystroke and sets the divider
from it, so it locks onto whatever rate the terminal uses.

## Build

`scripts/build.sh` reproduces the native-Linux build (Phase 1 above):
`configs/lx106_defconfig` plus `patches/variant-lx106/` (core.h, tie.h,
tie-asm.h) into a Linux 7.3.10 tree, cross-compiled with xtensa-esp-elf 16.2.0
and XTENSA_GNU_CONFIG pointing at its esp8266 dynconfig.

## Layout

    configs/    lx106_defconfig, .resolved, .min (the stripped config)
    patches/    arch/xtensa/variants/lx106 headers, size-tuning.patch
    scripts/    build.sh, build-wifi.sh, size-tuning.sh

## 6. The platform port, Dec 24

`arch/xtensa/platforms/esp8266/` now exists: static address map, a UART0 console
(the chip's UART is not 16550 compatible, so it is a small polled driver rather
than serial8250), restart, fixed 80 MHz ccount. `configs/esp8266_defconfig`
builds it, and `kernel/vmlinux.lds.S` asserts at link time that the image ends
below 0x3fffc000, so a build that cannot fit fails the link instead of the board.

    .text      0x40200000   flash cache window, executed in place
    vectors    0x40100410   instruction RAM
    .data      0x3ffe8000   data RAM

It does not fit yet: 107,827 bytes of data+bss against 81,920. The cut campaign
is the next piece and `STATUS.md` keeps the scoreboard.

`probe/` is a 4.1 KB image that answers the questions the port depends on, in
order: ROM handoff, UART at three rates, cache window mapping at 0x40200000,
execution from flash, writable DRAM extent, and whether the 32 KiB of instruction
RAM answers data loads and stores. Flash it at 0x0, console 115200.
