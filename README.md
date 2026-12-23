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

## 5. WiFi edition: blocked on the SDK era, with the numbers

cpm8266's WIFI target was written against ESP8266 NONOS SDK 1.5.4. Against a
current SDK (2.2, as shipped with the Arduino core) it does not link: the 2.2
libraries have no libdhcps, no libupgrade, no libcirom and lwip2 instead of
lwip, and libmain expects the application to provide the FreeRTOS-style heap
hooks that 1.5 exported (pvPortMalloc, pvPortZalloc, vPortFree). Those hooks can
be and were shimmed onto the ROM allocator (mem_malloc/mem_zalloc/mem_free), but
`dhcps_stop` and the SDK's own timer posting remain unresolved. The clean fix is
to build against SDK 1.5.4 libraries or esp-open-sdk, not to keep patching.

What is measured and solid:
- Emulator overhead: ~4.6 KB of state plus 13 KB of code (from the NOSDK ELF).
- Cost of WiFi: the same tree reports under 48 KB free heap with the SDK's WiFi
  and TCP/IP stacks loaded, against over 80 KB bare metal. That is ~32 KB.
- Upstream's WIFI build ships a 38 KB CP/M machine and its author notes that a
  36 KB variant leaves only 5.9 KB free inside MBASIC and cannot run Turbo Pascal.

So of ~80 KB, WiFi takes ~32 KB, the emulator takes ~5 KB and the stack takes a
few KB more, which is exactly why 36-38 KB of guest RAM is where it lands. The
reclaimable slack is in the emulator, not the guest: the 4 KB flash buffer, the
512-byte receive buffer, and the Z80 interpreter's flags tables. Cutting those
buys single-digit KB at best and costs disk throughput. A realistic ceiling with
WiFi is around 44-48 KB of CP/M RAM, and only by trimming the emulator to the
bone and accepting a slower disk path.

## Build

`scripts/build.sh` reproduces the native-Linux build (Phase 1 above):
`configs/lx106_defconfig` plus `patches/variant-lx106/` (core.h, tie.h,
tie-asm.h) into a Linux 7.3.10 tree, cross-compiled with xtensa-esp-elf 16.2.0
and XTENSA_GNU_CONFIG pointing at its esp8266 dynconfig.

## Layout

    configs/    lx106_defconfig and the resolved .config
    patches/    arch/xtensa/variants/lx106 headers
    scripts/    build.sh
