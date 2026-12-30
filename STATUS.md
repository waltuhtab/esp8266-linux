# esp8266-linux

Running Linux on an ESP8266EX (ESP-12E, Xtensa LX106, 80 KiB of data RAM, 32 KiB
of instruction RAM, 4 MB of SPI flash behind a 1 MiB cache window).

**Read this section first; the dated log below it is the working record.**

## Where it stands, Dec 30 2026

The kernel builds, flashes and boots on the board. It runs `start_kernel` as far
as the slab allocator and then panics:

    Linux version 7.3.10 ... #23
    printk: legacy console [ttyS0] enabled
    virtual kernel memory layout:
        lowmem  : 0x3ffe8000 - 0x3fffc000  (    0 MB)
        .text   : 0x40201020 - 0x402d14a7  (  833 kB)
        .rodata : 0x402d2000 - 0x402e6000  (   80 kB)
        .data   : 0x3ffe8000 - 0x3fff1c00  (   39 kB)
        .init   : 0x3fff1c00 - 0x3fff3cc0  (    8 kB)
        .bss    : 0x3fff3cc0 - 0x3fff8950  (   19 kB)
    Zone ranges:
      Normal   [mem 0x000000003ffe8000-0x000000003fffbfff]
    Initmem setup node 0 [mem 0x000000003ffe8000-0x000000003fffbfff]
    On node 0, zone Normal: 4 pages in unavailable ranges
    Kernel command line: console=ttyS0,115200n8
    printk: log buffer data + meta data: 1024 + 3200 = 4224 bytes
    Dentry cache hash table entries: 128 (order: 0, 512 bytes, linear)
    Inode-cache hash table entries: 128 (order: 0, 512 bytes, linear)
    Built 1 zonelists, mobility grouping off.  Total pages: 20
    mem auto-init: stack:all(zero), heap alloc:off, heap free:off
    slub: no memory to relocate the boot cache, keeping the static one
    Kernel panic - not syncing: Out of memory when creating slab kmalloc-96

That log is a capture from the board, not a paste, and the image that produced
it is `kernel-image-esp12e.bin` at the top of this repo.

## The wall it is against, with numbers

`Total pages: 20` is the whole machine: 80 KiB. The kernel's own statics take
39 KiB of `.data` plus 19 KiB of `.bss`, `.init` holds 8 KiB more, and 4 pages
(16 KiB) are reserved. What is left is `0x3fffc000 - 0x3fff8950` = 13,744
bytes, about three pages.

The slab allocator needs one `struct kmem_cache` and one first slab page for
every kmalloc size, and there are thirteen of them, 8 bytes to 8 KiB. It creates
four and dies on the fifth. So it wants roughly 13 pages, 52 KiB, where there
are three.

Closing that gap means taking `.data` plus `.bss` from 58 KiB down to about
18 KiB. That is not trimming; it is deleting the kernel's static state, which is
the line the Dec 25 log already drew: "at that point the label is wrong".

## What was actually fixed on Dec 30 (all four are in the tree)

1. `CONFIG_XTENSA_LOAD_STORE=y`. An 8-bit load out of the flash window raises
   LoadStoreError on this chip. Without this option there is no handler for it
   and `early_trap_init()` never runs either, so the exception vector jumped
   through an uninitialised `excsave1` and **every fault was silent**. This one
   option is why three days of diagnosis could not tell a fault from a hang, and
   why the kernel stopped inside `vsnprintf` on Dec 25.
2. `CONFIG_ARCH_FORCE_MAX_ORDER=4` and `CONFIG_PAGE_BLOCK_MAX_ORDER=4`. At 10,
   the node's start is rounded down to a 512-page boundary and the page array
   was sized for 508 pages, 32 KiB, instead of 20.
3. `patches/esp8266-port/percpu-4k.patch`. The percpu first chunk wants
   `max(PCPU_MIN_UNIT_SIZE, PERCPU_DYNAMIC_RESERVE)` rounded up, 32 KiB, and then
   refuses anything under `PERCPU_DYNAMIC_EARLY_SIZE`, 20 KiB. All three are 4
   KiB here.
4. `patches/esp8266-port/slub-bootstrap-nomem.patch`. `bootstrap()` in
   mm/slub.c copies into the result of `kmem_cache_zalloc(..., GFP_NOWAIT)`
   without checking it, which faults at address 0 when memory runs out. It now
   keeps the static boot cache instead.

## Two things about the board that every log in this repo got wrong

- **The console is 74880 baud, not 115200.** `ESP8266_UART_CLK` in
  `include/platform/hardware.h` is 80 MHz but this board's UART clock is 52 MHz,
  and 80e6/115200 = 694 is the divisor the ROM uses for 74880 at 52 MHz. A
  capture at 115200 shows byte soup. Setting `ESP8266_UART_CLK` to 52000000
  would make the source honest; it has not been changed.
- **A single RTS pulse does not reset this board.** esptool's combined DTR/RTS
  sequence does. `app_reset_capture.py` in the hands repo has the sequence that
  works.

## Building and flashing

    sh scripts/setup-build-env.sh      # toolchain, kernel source, host tools
    KERNEL=/tmp/linux-7.3.10 sh scripts/build-kernel.sh

The build needs bison, flex and bc; `setup-build-env.sh` fetches them as Ubuntu
packages and extracts them without root. It reproduces the recorded layout
exactly: `__bss_stop` 0x3fff8950, flash part 1,039,564, image 1,043,660.

Flashing, on the board's own PC:

    python -m esptool --chip esp8266 --port COM10 --baud 460800 write-flash 0x0 kernel-image-esp12e.bin

Reading it back needs 74880 baud, and the flash can be verified against the file
with `read-flash 0x0 0x100000` and a byte compare.

## What is proven, and what is not

Proven from captures: the ROM hands over, the cache maps, the stub runs, the
kernel reaches `start_kernel`, prints the banner and the memory layout, builds
zonelists, and panics in the slab bootstrap. Faults report PC, RA and cause.
vsnprintf and the 8-byte printk prefix buffer are correct.

Not proven: anything past the slab bootstrap. Nobody has seen a shell, a
filesystem, a tty or userspace on this chip. The three editions the owner asked
for (internet, bare bones, no internet) do not exist and cannot exist until the
kernel gets past the allocator.

## The honest summary

Linux gets further on this chip than the Dec 25 notes thought possible, and it
now stops at a wall that is measured rather than estimated: the allocator's own
bookkeeping needs more RAM than the chip has. Getting past it is not a bug fix.
It would mean a kernel whose static state is a third of what it is now, which is
a different project from porting Linux.

---

# Where this stands, Dec 24 2026

## Built and checkable today

- Linux 7.3.10 builds for the chip: ARCH=xtensa, no-MMU, XIP, call0, `lx106`
  variant, `CONFIG_XTENSA_PLATFORM_ESP8266` (new), toolchain
  xtensa-esp-elf 16.2.0 with the esp8266 dynconfig.
- The new platform layer is `arch/xtensa/platforms/esp8266/`: static address
  map, UART0 console (the ESP8266 UART is not 16550 compatible, so it is a
  small polled driver, not serial8250), restart handler, fixed 80 MHz ccount.
- Link layout of a `CONFIG_XTENSA_PLATFORM_ESP8266` kernel:

      .text        0x40200000   flash cache window, executed in place
      vectors      0x40100410   instruction RAM
      .data        0x3ffe8000   data RAM
      .bss         ...          data RAM
      ASSERT at link time: the image must end below 0x3fffc000 (80 KiB window)

- A boot probe image (`probe/`, 4.1 KB) that answers, in one flash, whether the
  ROM hands over, whether UART0 transmits at 74880/115200/9600, whether the
  cache maps the image window at 0x40200000, whether code executes from flash,
  how much DRAM is writable, and whether IRAM answers data loads and stores.

## Measured, not estimated

    baseline config      .data 84,800  .bss 48,776   = 133,576 B  (130.4 KiB)
    text + rodata        2,330,371 + 485,328         = 2.75 MB
    platform config      data+bss 107,827 B          = over by 26 KB
    first cut pass       data+bss  96,336 B          = over by 14,416 B
                         (procfs, tmpfs, devtmpfs, romfs, initramfs, flat
                          loader and multiuser off; text 1,507,481 -> 1,292,025)
    fully cut            data+bss  71,576 B          = 10,344 B spare
    one task             8 KiB stack + ~1.6 KiB task_struct

Usable data RAM is 81,920 B. A kernel with a shell and a flash filesystem needs
roughly 5-15 KiB more than the chip has, even after every cut that does not
delete a subsystem. The open question that could move that is whether the 32 KiB
of instruction RAM can hold data; the probe tests it.

## Probe rev 1 failed on hardware, and what it proved

Rev 1 crashed: cause 3 (LoadStoreError), epc1 0x40001f1c in the mask ROM,
excvaddr 0x40100370, repeating. That address is inside rev 1's own .rodata,
which its linker script placed in IRAM: a ROM routine reading a byte of a
format string out of instruction RAM, refused by the core.

So data loads from IRAM are refused. The 32 KiB of IRAM is not data memory, the
80 KiB of DRAM is the whole budget, and the ceiling question is answered in the
negative. It also constrains the port: l32r can only reach literals inside the
same 256 KiB window as the code, so IRAM-resident code cannot take literals from
DRAM either. The ROM stub and the exception vectors have to be literal-free.

Rev 2 (`probe/v2`) is exactly that: pure assembly, every constant from
movi/slli/addmi, no strings, no tables, no calls, zero l32r in the
disassembly, progress as single characters (A handoff, C cache, E9 header byte,
X/x XIP, D1 DRAM, I1 IRAM last, > echo).

## What the board has now answered (Dec 24, evening)

Four probes went to hardware and the chip has settled the questions that mattered:

- ROM handoff works. The ROM loads our IRAM segment and jumps to it; UART0
  transmits at the 74880 the ROM leaves it on.
- The ROM's `Cache_Read_Enable` at 0x40004678 is a dead end on this chip: it
  hangs with no exception. The decompiled sequence, written out directly,
  works: SPI idle, unmap (SPI control 0x60000208 bit 17), cache flush,
  wait empty, map, bank bits 16-18, odd/even bits 24-25, bit 26, icache blocks
  (0x3ff00024 bits 3-4), final idle. That sequence is now proven on the board
  and belongs in the kernel's boot stub.
- Execution from flash through the cache works. XIP is real on this chip.
- IRAM is instruction memory only. A store there raises StoreProhibited (29);
  a load raises LoadStoreError (3). The 32 KiB is not data memory, so the
  80 KiB of DRAM is the whole budget.
- DRAM at 0x3fff0000 is writable, and reads from the unmapped flash window
  return 0 rather than faulting.

Consequences for the port, all of them now constraints rather than guesses:

- IRAM-resident code must be literal-free: no literal pools, no strings, no
  tables. l32r cannot reach DRAM from IRAM either (different 256 KiB window),
  so the exception vectors have to be trampolines that build a DRAM address
  with movi/slli, load a handler pointer from a DRAM table and jump through it.
- The kernel currently builds everything with -mtext-section-literals, so its
  vectors would carry literals into IRAM and fault on the first exception.
  That has to be fixed before the first boot attempt.
- Image layout: flash segment at flash offset 0x1000 for text and rodata,
  data segment at 0x3ffe8000, IRAM stub segment at 0x40100000, in that order.

## Next, in order

1. Flash the probe; the last lines say which stage failed if one does.
2. Cut the config to fit under the link-time ASSERT, and record each cut.
3. ROM boot stub (cache enable, stack, jump to `_start`) and an image packer
   from vmlinux to the ESP8266 image format.
4. UART RX interrupts through the interrupt matrix, then a tty and a shell.
5. Editions: net / bare bones / offline. The WiFi stack costs about 32 KiB of
   the 80 on this chip, measured in the CP/M work, so the net edition is
   unlikely to fit beside a kernel.

## 2026-12-25 06:45 EET: flash budget closed, first kernel image built

- `.data` copy moved out of the ROM path and into the boot stub: a 3-word
  descriptor (src, dest, len) sits at flash-window start 0x40200000, the stub
  copies it to DRAM, then jumps to `_start` at 0x40200010. The ROM needs
  exactly one RAM segment in the header, so kernel data is not a ROM segment.
- RAM: data+bss ends at 0x3fff8938, 14,024 bytes spare of 81,920.
- Flash: image part is 1,031,196 bytes, fits one 1 MiB window with about
  17 KiB margin. The 11.5 KiB overflow is closed.
- Image: scripts/mkimage.py writes the ESP8266 v1 image from the ELF program
  headers (esptool's elf2image refuses this ELF: "Found 7 segments that could
  be irom0").
- Checksum placement, settled: the checksum byte is the LAST byte of a
  16-byte block, not the first byte of the next one. esptool's writer seeks
  `15 - pos % 16` before writing it (align_file_position), which is why every
  image it produced passed. mkimage.py now pads the head the same way and
  esptool 5.7.0 `image-info` reports "Checksum: 0x5b (valid)".
  Image sha256 bb023582f907bfc73a2fe7f8a365586ca63615a8d179d8b2554c8d9f89d07868.

Flash command used for every image so far (Windows, esptool installed with
`pip install esptool`):

    python -m esptool --chip esp8266 --port COM<N> --baud 460800 write-flash 0x0 kernel-image-esp12e.bin

## 2026-12-25 12:51 EET: vectors in flash, first kernel image handed over

- The exception vectors were placed at 0x40100400, inside instruction RAM,
  which refuses data loads: any fault would have looped instead of printing.
  They now merge into .text (CONFIG_XTENSA_VECTORS_IN_TEXT) at 0x40202000,
  where the cache window allows both fetch and literal loads, and the kernel
  points VECBASE there at startup. The vector code was checked: it uses the
  exception-save registers, no literal loads.
- .text moved to 0x40201000 (CONFIG_KERNEL_LOAD_ADDRESS): the first 4 KiB page
  of the window holds the .data descriptor, and the vectors start on a page
  boundary inside .text. The stub jumps to 0x40201000.
- IRAM now holds only the 320-byte stub.
- Two serial markers in the stub, so a hang is never silent: 'S' after the
  cache mapping, 'J' after the .data copy, both at 115200 baud.
- Numbers: flash part 1,039,148 of 1,048,576 bytes (9,428 spare); data+bss
  ends 0x3fff8908 (14,072 spare of 81,920); esptool reports the image checksum
  valid. Image sha256 b797e0a338488627ec28354dc9ab65bff3add78d0cbd92eaaab5d17a4b83a7ed.
- First boot target: the kernel banner and boot lines at 115200, ending in the
  expected "VFS: Unable to mount root fs" panic. No shell, no filesystem, no
  interrupts yet.

## 2026-12-25 18:43 EET: UART receive interrupts; the tty does not fit

- Receive side of the console is interrupt driven now. The chip wires UART0
  and UART1 together onto CPU interrupt 5 (Espressif calls it ETS_UART_INUM;
  GPIO is 4, SPI 2, software 7, timer0 9, watchdog 8). The driver enables
  RX FIFO full at a threshold of one byte, the receive timeout and the
  overflow bit in UART_INT_ENA, and the handler drains the FIFO into a
  64-byte ring. Until the tty takes over it echoes each byte back, which is
  the on-board proof that an interrupt reached the CPU.
- The line is a level interrupt (XCHAL_INT5_TYPE is EXTERN_LEVEL), so the
  handler clears INT_CLR to drop it. request_irq(5) works because the Xtensa
  legacy PIC domain maps hwirq to virq one to one.
- Cost: 72 bytes of bss. Image still 1,039,148 bytes of the 1 MiB window.
- Measured, and this decides the shell stage: CONFIG_TTY=y adds about
  166 KiB of text, taking the image to 1,205,804 bytes, 157 KiB over the
  window. With CONFIG_VT and CONFIG_UNIX98_PTYS left on it also overruns the
  80 KiB RAM window (the link ASSERT catches it). So a Linux tty is not
  reachable by turning a config option on. Either the kernel gives up
  another ~170 KiB of text, or the shell talks to a plain character device
  instead of a tty, or rarely used text moves to the second 1 MiB flash bank.

## 2026-12-25 18:46 EET: /dev/console without a tty, and FLAT exec

- Main confirmed option 1: keep the shell, skip the tty. Two conditions from
  him: say plainly in every hand-off that the shell is tty-less, and keep the
  second-flash-bank idea alive for the fuller offline edition. Option 2 (cut
  another 170 KiB for a tty) is off the table for now.
- The console is a plain character device now: major 240, name
  "esp8266-console", read blocks on the receive ring, write goes straight to
  the UART. The kernel opens /dev/console before starting init and hands that
  file in as fd 0, 1 and 2, so a shell reads and writes it directly. Missing
  compared with a tty: line discipline, termios, job control, ^C as a signal.
- CONFIG_BINFMT_FLAT=y, cost 3,316 bytes of text. That is the loader for
  userspace on a no-MMU Xtensa.
- Numbers with both: flash part 1,043,276 of 1,048,576 bytes (5,300 spare),
  data+bss still ends 0x3fff8950 (14,000 spare).
- The next wall is userspace, not the kernel: this toolchain is bare-metal
  xtensa-esp-elf with no FDPIC support (-mfdpic is rejected) and there is no
  elf2flt, so nothing here can produce a FLAT binary yet. Options are to write
  an elf2flt equivalent (linked ELF to bFLT with a relocation table) or to
  build a Linux-targeted xtensa toolchain. The first is small and I am on it.

## 2026-12-25 18:48 EET: what a bFLT image has to look like (read out of this tree)

Facts taken from fs/binfmt_flat.c, include/linux/flat.h and
arch/xtensa/include/asm/flat.h, so the next run does not have to dig again:

- The header is 64 bytes, big-endian fields, magic "bFLT", rev 4.
- `data_start` counts the header: the loader sets text_len = data_start and
  puts the code at textpos + 64. So data_start = 64 + text size.
- The loader places the data segment at ALIGN(textpos + data_start, 0x20)
  (FLAT_DATA_ALIGN is 0x20, DATA_START_OFFSET_WORDS is 0 without shared
  libraries). If data_start is a multiple of 0x20 then the runtime address of
  any byte is exactly textpos + its file offset, which is what a simple
  converter wants.
- The relocation table follows the data in the file. The loader reads
  data_len + 4 * reloc_count bytes starting at file offset data_start.
- On Xtensa `flat_get_relocate_addr` is the identity and
  `flat_get_addr_from_rp` always reads a 32-bit word, so a relocation entry is
  simply the image-relative address of a 32-bit word to add the load base to.
  No 0x80000000 tagging, unlike other architectures.
- FLAT_FLAG_RAM (0x1) is required on this no-MMU chip: the image is loaded to
  RAM, not executed from flash.
- stack_size comes from the header; the loader allocates the image and the
  stack in one vm_mmap, so the whole thing has to fit in the free RAM.
- Syscall ABI for the shell: number in a2, arguments in a6, a3, a4, a5, a8,
  a9, return in a2, `syscall` instruction.

Next: scripts/elf2bflt.py (linked ELF plus its R_XTENSA_32 relocations to a
bFLT file), a linker script that puts .text at 0 and .data at the next 0x20
boundary, then userspace/hello.c to prove exec, then the shell itself.

## 2026-12-25 18:51 EET: userspace builds. scripts/elf2bflt.py works

- scripts/elf2bflt.py turns a linked Xtensa ELF into a bFLT image using the
  layout recorded above. userspace/flat.ld links .text at 0x40 (the loader
  puts the code right after the 64-byte header) and aligns .data to 0x20.
  userspace/build.sh is the one command that does both.
- userspace/hello.c is the proof program: it writes one line with
  sys_write (a2 = 4, arguments in a6/a3/a4, `syscall`) and exits. It builds
  to a 132-byte bFLT image: entry 0x44, text 0x40..0x80, one relocation, the
  literal at 0x40 holding the address of the message.
- Two toolchain quirks, both now written down in build.sh: this compiler
  defaults to BIG-endian, so -mdynconfig=xtensa_esp8266.so is required for
  userspace as well as the kernel; and objdump asserts
  (elf32-xtensa.c:990) on an ELF that still carries relocations, so the
  disassembly to read is a copy linked without --emit-relocs.
- Only R_XTENSA_32 and R_XTENSA_32_ABS become run-time relocations.
  R_XTENSA_SLOT0_OP and friends are instruction fixups the linker has
  already applied.

Next: an initramfs (newc cpio) holding /init and a /dev/console node for
major 240, plus the RAM arithmetic: the initramfs is unpacked into RAM and
then exec copies the image again, so at 14,000 bytes spare this only works
for a program of a few hundred bytes. If it does not fit, the filesystem in
flash has to come first and the program has to be exec'd from there.

## 2026-12-25 19:07 EET: first flash result, and the bug it found

Board output: ROM loaded the stub (Load 0x40100000 len 320, chksum/csum
0x24, both matching), the stub printed 'S', then Fatal exception 29 with
epc1 = excvaddr = 0x40100113.

- 0x40100113 is the copy loop's store, `s32i a7, a4, 0`. The store faulted
  because the destination was not the linker's.
- Cause: the packer wrote the kernel's flash part at file offset 0x1000 and
  put the .data descriptor there, but flash offset 0 is the mask ROM's own
  image header, and the cache window maps flash offset 0 to 0x40200000. So
  the stub read the ROM header (e9 01 03 4f ...) as destination, source and
  length, and copied to 0x4f0301e9.
- The same offset error also put every kernel byte 0x1000 away from the
  address it was linked for, so the kernel could not have run even with a
  working copy.
- Fix: the descriptor moves to 0x40201000, the first bytes of flash the
  kernel owns, .text moves to 0x40201020, the stub reads and jumps there,
  and mkimage.py now writes each flash byte at its true flash offset
  (address - 0x40200000) and refuses to place anything below 0x40201000.
- Second fix in the same place: the descriptor length used to run to the end
  of bss, so the copy read past the end of the image for its last 10 KiB. It
  now stops at _xip_init_data_end, the end of the initialized data.
- Numbers: descriptor dest 0x3ffe8000, src 0x402f300c, len 0xbb40, source
  range ends inside the image; _start at 0x40201020; flash part 1,039,180 of
  1,048,576; esptool checksum valid; image sha256
  7a2444b868e3883f0a3a382687f8c9ce3e7e490a34c146f2011914e5fc635e85.

## 2026-12-25 19:08 EET: the kernel is told how much memory it has

- Found while reading what happens after 'J': this port gets its memory from a
  device tree or a boot parameter list, and the board has neither (the stub
  passes no list), so memblock stayed empty and bootmem_init() would have
  called panic("No memory found!") one line into the boot.
- platform_init() now declares the chip's data RAM: 0x3ffe8000 to 0x3fffc000,
  i.e. 96 KiB minus the 16 KiB the mask ROM keeps. setup_arch() reserves the
  kernel image and its data out of that, leaving 14,000 bytes for the
  allocator.
- Checked against arch/xtensa/include/asm/page.h: on a no-MMU build
  PAGE_OFFSET and PHYS_OFFSET are both 0x3ffe8000, so __pa() is the identity
  and the bank has to be declared in those addresses.
- Image with both fixes: sha256
  29d24956baa0ece4cb0a9c918d51902a10ac060fdf9dfc0ab936a7d4eaf395b9,
  flash part 1,039,180 of 1,048,576, checksum valid.

## 2026-12-25 19:12 EET: the stub's .data copy is gone, and it prints the descriptor

- Second flash of the fixed image faulted the same way, at 0x4010011b, which
  is the copy loop's store in the rebuilt stub. So the fault was the copy
  itself, not only the descriptor offset.
- Reading head.S explains it: this kernel unpacks its own data from a boot
  relocation table the linker puts in the image. In this build the table at
  0x402f2410 has two entries, .data (0x3ffe8000..0x3fff1da0 from
  0x402f300c) and .init.data (0x3fff1da0..0x3fff3b40 from 0x402fcdac), which
  is exactly what the stub was copying. The copy was redundant and it is now
  removed, so nothing between 'S' and the jump stores to a computed address.
- The stub now prints the three descriptor words as hex before jumping, so
  the chip's own view of 0x40201000 is visible on the wire: expected
  "D3ffe8000402f300c0000bb40".
- The print is a macro, not a subroutine: `call0 label` assembles to an l32r
  of the label address, and instruction RAM cannot load a literal, so the
  call would have faulted or jumped nowhere. The stub has no l32r at all.
- Image: stub segment 0x40100000 length 0x190, flash part 1,039,180 bytes,
  checksum valid, sha256
  1e55f2d9fbdf8c36ebcf16c2742c910bfa3e56f43d39db67c85c48184ca734e9. The ROM
  boot line says "len 400" for this one, which identifies it on the board.

## 2026-12-25 19:18 EET: the first read through a freshly mapped window returns zero

Board evidence, third flash (image 1e55f2d9, the one with no copy in the stub):
  S
  D00000000402f300c0000bb40
  J
  then nothing, no exception, no reset.

- The descriptor's first word read 0x00000000 while the source and length
  read correctly out of the same twelve bytes, so the line was fetched: it is
  the first access through the freshly mapped window that returns zero, not a
  whole-line failure.
- That also explains the silent stop after J. The kernel's first action after
  the jump is a data read through the same window: `l32r a0, _startup` at
  0x40201034, then `jx a0`. A zero there sends the CPU to address 0, which
  faults on fetch, and with the vectors in flash and no console registered yet
  the board goes quiet with no dump. The kernel never reached head.S.
- Fix: the stub reads one word through the window, throws it away, waits, and
  only then reads the descriptor; it does the same against the first word of
  _start before jumping.
- Diagnostics added to the kernel's own startup, guarded by the ESP8266
  platform config: 'K' at the top of _startup right after VECBASE is set, and
  'U' after the data sections are unpacked, immediately before init_arch.
- Image: stub segment 0x40100000 length 0x1b0 (ROM line says "len 432"),
  checksum 0x3f, sha256
  7a999f7d225005cf699f9d2c38ec724b31e6602d02090f694e06fb45b70193d6.

## 2026-12-25 19:40 EET: the boot reaches printk and stops inside the store

Board sequence so far, one flash at a time: S (flash mapped), the descriptor
line reading correctly, J (jump), K U (kernel startup and data unpack), A
(first C code, memory declared), 1-8 (start_kernel up to the banner print),
then p q r inside printk and nothing after.

So everything up to the banner works, and the stop is inside vprintk_store.

Ruled out by reading the tree, not by guessing:
- the scheduler clock: its read pointer is initialised to a jiffies reader at
  compile time, so the first printk cannot jump through NULL. The platform
  now registers its cycle counter as the scheduler clock in platform_init
  anyway, because that is what this board should do.
- per-cpu placement: printk_context lands at 0x3ffee3f0, in the data segment.
  The .data..percpu section is empty on a single-core build, which is normal.
- atomics: this core has no S32C1I, so cmpxchg uses the interrupt-disable
  fallback.
- printk_delay and the console lock are ruled out by the letters p q r.

Diagnostic markers now in the tree, all temporary and all behind the ESP8266
platform config:
- stub: S, then the three descriptor words as hex, then J
- head.S: K at the top of _startup, U after the data unpack
- setup.c: A in platform_init, B and C around the console registration
- init/main.c: digits 1-9 through the front of start_kernel
- printk.c: p q r in vprintk_emit, u v w x in vprintk_store
- traps.c: E in do_unhandled, so a fault can be told apart from a hang

Next: the letter after r names the failing step; then fix that step, strip
every marker, and hand over a clean image. Superseded by the section below,
which records where the boot actually stops.


## 2026-12-25 20:22 EET: the boot stops inside vsnprintf, and that is where work stopped

The project was paused by the owner at 20:23 EET on Dec 25, mid-diagnosis. This
section is the state a cold start needs. Nothing below is a guess except where
it says so.

### The last observed line, verbatim from the board

Image sha256 `da0f615d77ee0be2efb384a31ad4e423d8273081bed3a8970f4abc3ce4ef3bbd`
(the newest one, `/downloads/kernel-image-esp12e.bin`, also committed as
`kernel-image-esp12e.bin` in this repo):

    S
    D3ffe8000402f300c0000bb40
    J K U
    JKUp3ffe8e70 q3ffe8e70 r3ffe8e70 i3ffe8dd0 j3ffe8dd0 u3ffe8dd0 a3ffe8dd0 b3ffe8dd0
    (then nothing: no exception dump, no ROM "Fatal exception" line, no reset)

Every marker prints its letter plus the stack pointer in eight hex digits. Read
the line as: J (jump to the kernel), K (top of `_startup`, VECBASE set), U (data
unpacked, about to enter `init_arch`), A (`platform_init` returned, memory
declared), 1-8 (`start_kernel` up to the banner), p q r (`vprintk_emit`), i j
(`printk_enter_irqsave`), u (recursion guard passed), a (`local_clock`), b
(`printk_caller_id`), and then nothing.

So the stop is between b and c, which brackets exactly one call:

    reserve_size = vsnprintf(&prefix_buf[0], sizeof(prefix_buf), fmt, args2) + 1;

with `prefix_buf[8]`, `fmt` = `"%s"` and the argument `linux_banner` (the
`pr_notice("%s", linux_banner)` in `start_kernel`).

The stack pointers are healthy across the whole line: 0x3ffe8e70 at p, 0x3ffe8dd0
at i and every marker after it, in a 4 KiB stack that starts at 0x3ffe9000. 560
bytes used. The stack is not the problem.

### Ruled out, with the evidence that ruled it out

- The stub, the cache mapping, the first-read-returns-zero hazard, the data
  unpack, the memory bank declaration: all proven by S, the descriptor line, J,
  K and U printing in order.
- `local_clock()` / `sched_clock`: marker a prints. The platform registers its
  ccount reader in `platform_init`, and the compiled-in fallback is a jiffies
  reader, so the first printk cannot jump through a NULL read pointer either way.
- `printk_caller_id()` and the `current`/`thread_info` walk it does: marker b
  prints. That walk computes `sp & ~0xfff`, reads `thread_info->flags`, then
  `thread_info->task` and a word at `task+0x2b0`. It only works if the init
  thread_info was copied to the base of the init stack, and it was:
  `init_thread_info` lives in `.data..init_thread_info`, the linker puts it at
  0x3ffe8000 as the bottom of the 4 KiB init stack, and `.data` is unpacked from
  flash by head.S.
- per-cpu placement, atomics (no S32C1I on this core, so cmpxchg takes the
  irq-disable fallback), `printk_delay`, the console lock, and the recursion
  guard: all passed before u.

### Not ruled out: whether a fault is reported at all

Since `CONFIG_XTENSA_VECTORS_IN_TEXT` the vectors live in flash at 0x40202000
instead of the ROM's, so an exception now goes to this kernel's own handler,
which is supposed to print 'E' from `do_unhandled()` in `arch/xtensa/kernel/traps.c`.
'E' has never been seen on the wire in any of these builds, and neither has the
ROM's own "Fatal exception N" line that appeared in the very first flash before
the vectors moved. So a silent stop today can be either a hang or a fault that
this kernel's exception path fails to report. Distinguishing those two is the
first thing to do on resume, because it changes how every stop in this log
should be read.

### What vsnprintf is on this build (read out of this tree, not recalled)

This is the 7.x rewrite, not the old `vsnprintf`:

- `lib/vsprintf.c`: `vsnprintf()` keeps `struct fmt fmt` and `struct printf_spec
  spec` on the stack and loops `while (*fmt.str) { fmt = format_decode(fmt, &spec);
  switch (fmt.state) { ... } }`, with `end = buf + size` bounding every store.
  With `size` = 8 that is 7 usable bytes.
- The `switch` on `fmt.state` compiles to an indirect jump through a table in
  `.rodata`: `l32r a11, 0x402d936c`, `addx4 a6, a9, a11`, `l32i.n a6, a6, 0`,
  `jx a6`. The table holds valid .text addresses (0x402caaa0, 0x402ca9f5,
  0x402cab72, 0x402cab9b, 0x402cac1b, 0x402cac4c, 0x402cac7b, 0x402cacdd,
  0x402cad0e, 0x402cad5c), checked by hand.
- `vsnprintf` at 0x402caacc starts with `addi a1, a1, -128`, then reads
  `__stack_chk_guard` (0x3fff4044, in .bss, inside the declared bank) and stores
  the canary at `a1+92`.
- `format_decode` at 0x402c7c14 scans the format string with `l8ui` byte loads
  and uses `spec_flag_array` at 0x402d93b4.
- `linux_banner` is at 0x402d991c in `.rodata`, inside the flash window; the
  image ends at 0x402feb4b, so every .rodata address in use is mapped.
- `__memcpy` is at 0x402ce080, `string_nocheck` at 0x402c8048, `number` at
  0x402c8e80.

So the three things vsnprintf newly does that the kernel did not do before it:
read `.rodata` bytes with `l8ui`, jump indirectly through a table in flash, and
read the stack canary from `.bss`. It also fetches its first argument with
`va_arg` out of the caller's stack argument area.

### Next three things to try, in order

1. **Probe vsnprintf from `platform_init`, before the banner.** Three probes,
   each with markers around it, into a 16-byte buffer: (i) `"%c"` with the char
   taken from a `volatile` variable, (ii) `"%s"` with the pointer taken from a
   `volatile const char *`, (iii) `"%s"` with `linux_banner` taken through the
   same volatile pointer. The volatile is load-bearing: gcc folds `snprintf` of
   constant arguments into a memcpy and the call disappears. Expected sequence
   P Q R S T V, then A. Stops after P: vsnprintf is broken for any format.
   Stops after R: the `%s` path or `string()` is broken. Stops after T: reading
   `linux_banner` out of flash is what fails. This is one flash and it splits
   the space cleanly.
2. **Find out whether the exception path reports.** In a separate image, after
   the probes, print marker W and then `__builtin_trap()`. If nothing follows W,
   the vectors installed in flash are not reaching `do_unhandled()`, and every
   silent stop in this log (including the one at c) has to be re-read as an
   unreported fault rather than a hang. Do this in its own image so it cannot
   mask a probe result.
3. **Separate the printk context from vsnprintf itself.** If probe (iii) passes
   but the banner still dies, the difference is one of: the 8-byte `prefix_buf`,
   the `va_list` handed across the `printk_emit`/`vprintk_store` boundary, or the
   `printk_parse_prefix` call after it. Split it by printing a format with no
   arguments at all (`pr_notice("banner skipped\n")`) so `va_arg` is never
   reached, and by calling `vsnprintf(buf, 16, "%s", linux_banner)` directly from
   `setup.c` with a 16-byte buffer. Whichever survives names the culprit.

### Marker inventory (do not delete; this is the diagnostic record)

All behind `CONFIG_XTENSA_PLATFORM_ESP8266`:

- `arch/xtensa/platforms/esp8266/stub.S`: S after the cache is mapped, the three
  descriptor words as hex, J before the jump. Literal-free by construction.
- `arch/xtensa/kernel/head.S`: K at the top of `_startup` after VECBASE, U after
  the data unpack.
- `arch/xtensa/platforms/esp8266/setup.c`: `esp8266_early_marker()` (letter,
  then SP in eight hex digits, then a space; it now polls the UART TX FIFO count
  and waits for room before writing), A at the end of `platform_init`, B and C
  around the console registration.
- `init/main.c`: digits 1-9 through the front of `start_kernel`.
- `kernel/printk/printk.c`: p q r in `vprintk_emit`, i j in the
  `printk_enter_irqsave` macro, u in `vprintk_store` after the recursion guard,
  a after `local_clock`, b after `printk_caller_id`, c after `vsnprintf`, d
  after `printk_parse_prefix`, v w x after that.
- `arch/xtensa/kernel/traps.c`: E in `do_unhandled`.

Open oddity worth one line: A and the digits 1-8 have never appeared in a
board paste, even in the image whose marker waits for FIFO room, while p proves
they ran (p is only reachable after 9). Most likely the terminal wrapping a very
long line and the screenshot showing only the tail. The next image should print
a newline before each uppercase marker so a long line cannot hide anything.

### How to rebuild

    PATH=/tmp/local/bin:/tmp/tc/xtensa-esp-elf/bin:/usr/local/bin:/usr/bin:/bin \
    XTENSA_GNU_CONFIG=/tmp/tc/xtensa-esp-elf/lib/xtensa_esp8266.so \
    make ARCH=xtensa CROSS_COMPILE=xtensa-esp-elf- \
         KCFLAGS=-I/tmp/lx106inc KAFLAGS=-I/tmp/lx106inc KCPPFLAGS=-I/tmp/lx106inc \
         -j8 vmlinux
    python3 scripts/mkimage.py vmlinux kernel-image-esp12e.bin
    python3 -m esptool --chip esp8266 image-info kernel-image-esp12e.bin

Never `make esp8266_defconfig`: it re-enables INITRD and MULTIUSER and pushes the
image past 1.5 MB. Edit `.config`, `make olddefconfig`, then copy the result to
`configs/esp8266_defconfig`.

### Which paths in this repo are authoritative

Only these are the port as it stands. The other copies of `setup.c`, `uart.c`,
`stub.S` and the platform `Makefile` under `esp8266-port/` and `patches/` are
older snapshots kept for history; do not edit or build from them.

    arch/xtensa/platforms/esp8266/{setup.c,uart.c,stub.S,Makefile,include/platform/hardware.h}
    arch/xtensa/kernel/{head.S,traps.c,vmlinux.lds.S}
    init/main.c                      (markers 1-9 only)
    kernel/printk/printk.c           (markers p q r, i j, u a b c d, v w x only)
    configs/esp8266_defconfig
    scripts/{mkimage.py,elf2bflt.py}
    userspace/{hello.c,flat.ld,build.sh}
    kernel-image-esp12e.bin          (the image whose output is quoted above)

## 2026-12-30 02:05 EET: the build reproduces here, and two probe images are ready

The board could not be reached tonight, so nothing in this section is a board
result. Every number below was measured in this environment, and the crash is
**not** fixed: it is where the 2026-12-25 section left it.

### Why there is no board output

The serial line produced zero bytes in every test, including a 45-second
passive listen at 74880, with DTR and RTS never touched, while the owner pressed
the module's reset button by hand. esptool could not sync with the ROM
bootloader either - "Failed to connect to ESP8266: No serial data received" -
with its own reset sequence and again with `--before no-reset`. All four
DTR/RTS polarity combinations as reset edges gave zero bytes, as did passive
listens at 74880, 115200 and 9600.

A reset prints the mask ROM's own boot line at 74880 whatever is in flash, so
the chip is not being reset, its TX is not reaching the adapter's RX, or it is
not powered. That is a hand-on-hardware question, not a software one.

### The build reproduces the recorded image's layout

Clean linux-7.3.10 tarball, xtensa-esp-elf 16.2.0 (`esp-16.2.0_20261109`) with
the esp8266 dynconfig, `configs/esp8266_defconfig`:

    __bss_stop          0x3fff8950    recorded 0x3fff8950 (14,000 spare)
    flash part          1,039,180     recorded 1,039,180 of 1,048,576
    image               1,043,276     recorded 1,043,276
    __stack_chk_guard   0x3fff4044    recorded 0x3fff4044
    text/data/bss       984,159 / 49,148 / 19,984

The bytes are not identical to the committed image: 46,326 of them differ,
starting at offset 0x2128, which is what the embedded build version string and
the displacements after it do. Layout and every size match.

### Two bugs in the rebuild recipe, both now fixed in scripts/build-kernel.sh

1. It copied the platform sources from `patches/esp8266-port/`, which the
   section above calls stale snapshots, instead of the authoritative files at
   the top of this repo. A fresh clone built a different kernel.
2. It did not apply `patches/size-tuning.patch`. Without the five source cuts
   (`IN_LOOKUP_SHIFT`, `UCOUNTS_HASHTABLE_BITS`, `CLK_HASH_BITS`,
   `WAIT_TABLE_BITS`, `PAGE_WAIT_TABLE_BITS`) the image lands at
   `__bss_stop = 0x3fffc010`, sixteen bytes past the 80 KiB window, and the
   link-time ASSERT fails. With them it lands on 0x3fff8950, as recorded.

The patch paths carry no leading directory, so the kernel-tree patch needs
`-p0`, not `-p1`. On a bare host the build also needs bison, flex and bc.

### The two images

Both are 1,043,276 bytes, flash part 1,039,180, and fit the same window as the
committed image. Neither has been on hardware.

    probe-vsnprintf.bin   sha256 ad255812a2ccbc8ab73c3bdd94066388a3bc7e2d79e0d010ba1a71854ea5729b
    probe-fault.bin       sha256 9bd3b116c8eab3a32a7ae204590b896222008ae386308013324b7f4bd841226d

**probe-vsnprintf.bin** runs inside `platform_init` after `memblock_add`, so the
memory state is the one the banner printk sees. It prints one letter per step
and, after each call, two hex bytes: the return value and the first byte
vsnprintf left in the 16-byte buffer.

    M    two byte loads straight out of a .rodata string in flash, no
         vsnprintf involved; the two hex numbers should read "51 5a" (Q, Z)
    N    the byte loads returned
    P    before any vsnprintf call
    Q    "%c", the char taken from a volatile variable
    R    "%s", the pointer taken from a volatile variable
    S    "%s" of linux_banner, the exact string the banner printk passes
    T    all three returned
    A    the existing marker at the end of platform_init, then 1-9 and the rest

The volatile pointers are load-bearing: with constant arguments gcc folds the
call into a memcpy and it disappears from the image. The calls go through a
variadic helper (`va_start` then `vsnprintf`), the same shape as printk, so a
pass here means the variadic entry is not the problem.

Reading it:

    stops after M, or prints   a byte load out of the flash window does not
    something other than      work in this kernel, and every %-conversion path
    51 5a                     reads its format string that way. This is the one
                              that matters most: it is the only probe that does
                              not go through vsnprintf, so it separates "flash
                              data reads are broken" from "vsnprintf is broken"
    stops after P            vsnprintf is broken before any conversion
    stops after Q            %c works; the %s path or string() is what fails
    stops after R            reading linux_banner out of flash is what fails
    stops after S            the calls returned; the failure is after them
    reaches T then A, 1-9    vsnprintf works standalone, so the banner's death
                             is in printk's own state: the 8-byte prefix_buf,
                             the va_list across vprintk_emit/vprintk_store, or
                             printk_parse_prefix

**probe-fault.bin** answers the question the 2026-12-25 section could not: does a
fault on this kernel reach `do_unhandled()` at all. After the probes it prints
W, stores to instruction RAM (StoreProhibited, 29 - proven on this chip on
2026-12-24), then prints Y.

    W then Y       the store did not fault
    W then nothing the store faulted and the exception path never reported it,
                   which re-reads every silent stop in this log, including the
                   one at c, as an unreported fault rather than a hang

### What still needs the board

Everything in the reading table above. The probe images are built, checked for
layout, and committed; nothing in the printk path was changed, because without
board output a change would be a guess dressed as a fix.

## 2026-12-30 02:22 EET: the board says the stop is a flash data read, not vsnprintf

Board evidence, five flashes, every claim below from a capture rather than from
reading code. Output is at **74880**, not 115200: the driver computes the
divisor from `ESP8266_UART_CLK` = 80 MHz but this board's UART clock is 52 MHz,
and 80e6/115200 = 694 is the same divisor the ROM uses for 74880 at 52 MHz. A
capture at 115200 shows byte soup.

Reset: a single RTS pulse does **not** reset this board. esptool's combined
DTR/RTS sequence does. `reset_variants.py` in the hands repo records which of
four sequences moved it.

### The first printk is not the banner

platform_init bracketed with marker bursts (Z at the top, E after memblock_add,
F after sched_clock_register):

    JKUZ3ffe8fc0 ... Z3ffe8fc0 E3ffe8fc0 ... E3ffe8fc0
    p3ffe8e50 q3ffe8e50 r3ffe8e50 i3ffe8db0 j3ffe8db0 u3ffe8db0 a3ffe8db0 b3ffe8db0

Z prints, E prints, F never does. `sched_clock_register()` does a `pr_info`, so
the first printk in this boot is that one, inside platform_init. Everything the
log has recorded since Dec 25 as "the banner" is this printk. Marker A and the
digits 1-9 have never appeared because the kernel never gets past this call, not
because a terminal wrapped them.

### The stop is the first 8-bit load out of the flash window

Probes moved in front of sched_clock_register, so they run before any printk:

    ... E3ffe8fc0 <newline> M3ffe8fc0 <nothing>

The newline marker prints, M prints, and then the very next instruction, an
`l8ui` from the "QZ" literal in .rodata at 0x402da8a9, stops the machine. With
an explicitly 4-byte aligned address it stops the same way (marker H prints,
nothing after). A 32-bit load from the same window works, which is why `l32r`,
the boot descriptor read and the code fetch have always been fine.

So on this chip the flash window answers 32-bit reads and does not answer 8-bit
ones. Every `%s`, every `strcmp`, every char constant read out of `.rodata`
lands on that. vsnprintf was only the first code to try it.

### Faults are not reported, so the stop is invisible

A load from address 0x100, which is in no device and no RAM, prints W and then
nothing: no 'E' from do_unhandled, no dump, no reset. A store into instruction
RAM at 0x40100200 does **not** fault (W then Y), so that older probe result
does not hold on this board.

The vector table itself is where it should be - `_vecbase` at 0x40202000 with a
real `_KernelExceptionVector` at +0x30 - and head.S writes VECBASE from
VECBASE_VADDR. So the next question is why control does not reach do_unhandled,
and it has to be answered before any further stop can be read: right now a hang
and a fault look identical on the wire.

### What this means for the port

`.rodata` is 77,424 bytes in the flash window against about 14,000 bytes spare
in DRAM. If 8-bit flash reads cannot be made to work, `.rodata` has to leave the
flash window, and it does not fit. That is the same shape of wall as the RAM
ceiling, and it is now a measured one rather than an estimate. If the read does
raise an exception that the handler can catch, emulating an 8-bit load out of
the aligned word is a small handler and the layout survives. Which of those two
it is depends on getting the exception path to report, which is the next step.

Nothing above is a fix. The printk path is untouched and the crash is not solved.

## 2026-12-30 02:27 EET: it boots. The printk crash was a missing config option.

**The fix is one line: `CONFIG_XTENSA_LOAD_STORE=y`.**

An 8-bit load out of the flash window raises LoadStoreError on this chip. The
kernel has a handler for that, `fast_load_store`, but it is compiled in only
when `CONFIG_XTENSA_LOAD_STORE` is set, and it was off. The same option is what
makes `early_trap_init()` run at all (`arch/xtensa/kernel/setup.c`: it is called
for KASAN or XTENSA_LOAD_STORE), and that is what installs the exception table
pointer into `excsave1`. With the option off, the exception vector jumped
through an uninitialised table pointer, which is why every fault in this log was
silent and why 'E' from do_unhandled never appeared.

With it on, the emulation handles the byte loads, and everything that was
blocked on them runs.

### Board output, this image, 74880 baud, unabridged

    ets Jan  8 2013,rst cause:2, boot mode:(3,6)
    load 0x40100000, len 432, room 16
    tail 0
    chksum 0x3f
    csum 0x3f
    SD3ffe8000402f300c0000be80
    ... markers ...
    sched_clock: 32 bits at 80MHz, resolution 12ns, wraps every 26843545593ns
    Linux version 7.3.10 (sandbox@modal) (xtensa-esp-elf-gcc (crosstool-NG
      esp-16.2.0_20261109) 16.2.0, GNU ld 2.47.20260726) #17 Wed Dec 30 02:25:34 EET 2026
    config ID: c28cdafa:1082b6f6
    printk: legacy console [ttyS0] enabled
    virtual kernel memory layout:
        lowmem  : 0x3ffe8000 - 0x3fffc000  (    0 MB)
        .text   : 0x40201020 - 0x402d167f  (  833 kB)
        .rodata : 0x402d2000 - 0x402e6000  (   80 kB)
        .data   : 0x3ffe8000 - 0x3fff1dc0  (   39 kB)
        .init   : 0x3fff1dc0 - 0x3fff3e80  (    8 kB)
        .bss    : 0x3fff3e80 - 0x3fff8950  (   18 kB)
    Zone ranges:
      Normal   [mem 0x000000003ffe8000-0x000000003fffbfff]
    Movable zone start for each node
    Early memory node ranges
      node   0: [mem 0x000000003ffe8000-0x000000003fffbfff]
    Initmem setup node 0 [mem 0x000000003ffe8000-0x000000003fffbfff]
    Kernel panic - not syncing: Failed to allocate 32768 bytes for node 0 memory map
    ---[ end Kernel panic - not syncing: Failed to allocate 32768 bytes for node 0 memory map ]---

The banner, the memory layout, the zone ranges and a real panic all print. The
kernel runs its own console, its own printk, its own memory setup.

### What the probes proved on the way

    H 00   I 51515100    an 8-bit and a 32-bit load out of the same flash address
    P Q 01 58            "%c" of a volatile char: 1 byte, 'X'
    R   01 4c            "%s" of a volatile string: 1 byte, 'L'
    S   be 4c 69         "%s" of linux_banner: 190 bytes, buffer holds "Li"
    T
    U   be 4c 69         the same call printk makes, 8-byte buffer: identical

So vsnprintf was never broken, and neither was the 8-byte prefix buffer.

### Where it stops now

`Failed to allocate 32768 bytes for node 0 memory map`: the page array for the
24 KiB of usable RAM does not fit in what is left of it. This is an ordinary
Linux resource problem, not a port bug, and it is the next thing to attack. It
is also the RAM wall again, from a new direction.

### Two smaller things this run established

- The console is at **74880**, not 115200. `ESP8266_UART_CLK` is 80 MHz in
  hardware.h, but this board's UART clock is 52 MHz, and 80e6/115200 = 694 is
  the same divisor the ROM uses for 74880 at 52 MHz. Any capture at 115200
  shows byte soup. `ESP8266_UART_CLK` should be 52000000.
- A single RTS pulse does not reset this board; esptool's combined DTR/RTS
  sequence does.

### Not done

The diagnostic markers are still in the tree, so the boot log is noisy. They
should come out now that the fault is found.

### The next wall, with the number that names it

    Failed to allocate 32768 bytes for node 0 memory map

32768 is 512 pages at 64 bytes of struct page, so the allocator thinks node 0
spans 512 pages, 2 MiB. The board's usable RAM is 0x3ffe8000-0x3fffbfff, 24 KiB,
which is 6 pages, and `Zone ranges` in the same log says so. Something upstream
of `free_area_init()` is sizing the node for far more memory than the chip has,
or placing it at PFN 0. `arch/xtensa/mm/init.c` sets `min_low_pfn` from
`memblock_start_of_DRAM()` clamped up to `PFN_UP(PHYS_OFFSET)` and `max_pfn`
from `memblock_end_of_DRAM()`; those two are where to look first, and the
`PFN_PHYS`/`PHYS_PFN` identity for this port is the thing to check, since
`PAGE_OFFSET` and `PHYS_OFFSET` are both 0x3ffe8000 on a no-MMU build.

If the span turns out to be right and 64 bytes per page is simply too much for
24 KiB of RAM, the answer is a smaller struct page (SLUB_TINY is already on) or
a static mem_map, not more memory.

## 2026-12-30 02:31 EET: past the memory map, stopped by percpu

`CONFIG_ARCH_FORCE_MAX_ORDER=10` rounds the node's start down to a
MAX_ORDER_NR_PAGES boundary. RAM begins at PFN 262,120, which rounds down 488
pages, so the mem_map was sized for 508 pages instead of 20: 32 KB against about
14 KB free. With `CONFIG_ARCH_FORCE_MAX_ORDER=4` (and PAGE_BLOCK_MAX_ORDER 4)
the map is a few hundred bytes and the boot continues:

    Initmem setup node 0 [mem 0x000000003ffe8000-0x000000003fffbfff]
    On node 0, zone Normal: 4 pages in unavailable ranges
    Kernel panic - not syncing: Failed to allocate memory for percpu areas.

So the next wall is the percpu first chunk. The kernel wants the dynamic percpu
reserve, tens of kilobytes, out of the ~12 KB that is left after the image, the
mem_map and the reserved ranges.

This is the RAM wall arriving from a fourth direction, and each of the last
three is smaller than the one before it. Nothing here is a port bug: the kernel
is behaving correctly and running out of memory, which is what the numbers said
it would do.

## 2026-12-30 02:34 EET: past percpu, and silent again

The percpu first chunk wanted 32 KB: `setup_per_cpu_areas()` on UP rounds
`max(PCPU_MIN_UNIT_SIZE, PERCPU_DYNAMIC_RESERVE)` up to a power of two, and both
were 32 KB and 20 KB. With `PCPU_MIN_UNIT_SIZE` 4 KB and `PERCPU_DYNAMIC_RESERVE`
4 KB (`include/linux/percpu.h`), the chunk fits and the boot continues:

    On node 0, zone Normal: 4 pages in unavailable ranges
    percpu: failed to initialize, ai->dyn_size < PERCPU_DYNAMIC_EARLY_SIZE
    percpu: cpu_possible_mask=1
    pcpu-alloc: s0 r0 d4096 u4096 alloc=1*4096
    pcpu-alloc: [0] 0

and then silence: no panic, no fault dump, no reset. The next work in
start_kernel is sched_init/mm_init, and this stop is a hang or a fault whose
handler cannot report, which now has to be told apart the same way the earlier
ones were: a marker before and after each step.

That warning line is expected with a 4 KB unit and is not the failure: the
allocator printed the chunk it created immediately after it.

## 2026-12-30 02:38 EET: past percpu, into the allocator, and now the faults report

`PERCPU_DYNAMIC_EARLY_SIZE` was the second half of the percpu wall: the setup
check refuses a chunk smaller than 20 KB even though the allocator itself built
the 4 KB one. With both constants at 4 KB (`patches/esp8266-port/percpu-4k.patch`)
the boot runs on:

    On node 0, zone Normal: 4 pages in unavailable ranges
    Kernel command line: console=ttyS0,115200n8
    printk: log buffer data + meta data: 1024 + 3200 = 4224 bytes
    Dentry cache hash table entries: 128 (order: 0, 512 bytes, linear)
    Inode-cache hash table entries: 128 (order: 0, 512 bytes, linear)
    Built 1 zonelists, mobility grouping off.  Total pages: 20
    mem auto-init: stack:all(zero), heap alloc:off, heap free:off
    Unable to handle kernel paging request at virtual address 00000000
     pc = 402ce055, ra = 402f07d4
    Oops: sig: 11

That is the slab allocator's own bootstrap: `0x402ce055` is the first store in
`__memcpy`, and the return address `0x402f07d4` is in `bootstrap` (mm/slub.c),
so a copy is being made to a NULL destination during cache creation.

The important part is that the Oops is reported at all: PC, RA and cause reach
the console. Every silent stop in this log is now impossible.

Next: `bootstrap` in mm/slub.c is copying into a cache it did not get. The
likely reason is that the boot cache allocation failed for want of memory and
the failure was not checked, which is the RAM wall again but now with a PC.

### Lead for the next run

`0x402f07d4` resolves to `bootstrap` in mm/slub.c, and the 7.x allocator here
uses "barns" and "sheaves": `bootstrap_cache_sheaves()` walks
`slab_barn_nodes` and `for_each_possible_cpu()`, allocating a `node_barn` per
node and a `slub_percpu_sheaves` per CPU, and it does `panic("Out of memory
when creating kmem_cache %s")` on failure, which has not been reached. So the
copy to NULL happens before that check, inside `barn_init()` or
`__alloc_empty_sheaf()`, both of which take a pointer this code assumes is
non-NULL. Read those two first.
