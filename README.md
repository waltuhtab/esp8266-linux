# esp8266-linux

Trying to get Unix onto an ESP8266EX (ESP-12E, Xtensa LX106, 80 KB usable DRAM,
4 MB SPI flash). Private scratch repo for the work, the measurements, and the
configs that produced them.

## Phase 0 - native Linux: dead, measured

Linux 7.3.10 built for the chip: ARCH=xtensa, no-MMU, XIP, call0 kernel ABI, a
new `lx106` core variant, platform XTFPGA, data based at 0x3ffe8000.

    .text      1,741,807
    .xt.lit       73,496
    .rodata      485,264
    .data         84,800   (includes the 8 KB init stack)
    .bss          48,776
    .init.data    15,528   (freed after boot)

Steady-state RAM = .data + .bss = 133,576 bytes = 130.4 KiB against ~80 KiB
available: 1.63x over, with no heap and no userspace. Text is a second wall:
2.30 MiB of text plus literals plus rodata against a 1 MiB flash-cache window.

Reproduce with `configs/lx106_defconfig`, `patches/variant-lx106/` (the three
variant headers) and `scripts/build.sh`. Full write-up: `findings/phase0.md`.

## Phase 1 - uARM8266 (ARM emulator, Ubuntu 9): builds, cannot boot

Builds clean with arduino-cli + esp8266 core 3.1.2 once `cpu.h` -> `CPU.h` is
fixed (case-sensitivity). 324,672-byte image; 44,980/80,192 bytes of RAM,
59,823/65,536 of IRAM.

It cannot boot: emu_alloc() is stubbed to 0 so guest RAM lives behind a callout
that does one SD file or websocket transaction per guest memory access, the
default network-boot path has no client script in the repo, and the transfer
functions do not copy their buffers. Full write-up: `findings/phase1.md`.

## Phase 2 - what actually fits, emulated, guest RAM in real DRAM

Budget: ~80 KB bare-metal (no SDK, no WiFi; with WiFi the free heap is under
48 KB). Ranked, with arithmetic: `findings/phase2-candidates.md`.

1. **LSX** (Unix V6 for LSI-11, no MMU): 40 KB guest + ~12 KB emulator = 52 KB
   of 80. Kernel 15,602 bytes, disks 512 KB of floppies in flash. Real Unix.
2. **CP/M 2.2 on Z80**: 64 KB guest + ~14 KB emulator; already runs on this
   chip twice (mengstr/cpm8266, cstroie/eCPM). Not Unix.
3. **Mini-UNIX**: 56 KB guest + ~12 KB emulator = 68 KB of 80, no margin, and
   its RK05 packs are 2.4 MB each.
4. Unix V6 full (96-248 KB + MMU), ELKS (128 KB+), UZI/OS-9: do not fit.

## Layout

    configs/    lx106_defconfig and the resolved .config
    patches/    arch/xtensa/variants/lx106 (core.h, tie.h, tie-asm.h)
    scripts/    build.sh - the exact Phase 0 build
    findings/   phase0.md, phase1.md, phase2-candidates.md

## License note

Phase 1 refers to Dmitry Grinberg's emulator, whose license is non-commercial
and requires publishing changes with the license file. Nothing of his is
vendored here.
