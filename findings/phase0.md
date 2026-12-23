# Phase 0 - measured: can Linux run natively on an ESP8266EX (LX106)?

Answer: no. Measured, not estimated.

## What was actually built
Linux 7.3.10, ARCH=xtensa, no-MMU, XIP, call0 kernel ABI, new `lx106` core
variant, platform XTFPGA, DEFAULT_MEM_START=0x3ffe8000 (ESP8266 DRAM base),
XIP_DATA_ADDR=0x3ffe8000.

Toolchain: Espressif `xtensa-esp-elf` 16.2.0 (crosstool-NG esp-16.2.0_20261109)
driven through its per-core dynconfig: XTENSA_GNU_CONFIG=<toolchain>/lib/xtensa_esp8266.so
(equivalently -mdynconfig=xtensa_esp8266.so). bison 3.8.2, flex 2.6.4 and
bc 1.07.1 were built from source because the build host had none.

Core headers: ESP8266 RTOS SDK `components/esp8266/include/xtensa/config/*`
(core-isa.h, tie.h, tie-asm.h) exposed as `arch/xtensa/variants/lx106/include/variant/`.

Result: vmlinux links. `make xipImage` is the only step not completed.

## Numbers (xtensa-esp-elf-size / objdump -h on the linked vmlinux)

    .text        1,741,807
    .xt.lit         73,496   (Xtensa literal pools, flash-resident with XIP)
    .rodata        485,264
    .init.text      99,060   (freed after boot)
    .data           84,800   (includes init_thread_union, the 8 KB init stack)
    .bss            48,776
    .init.data      15,528   (freed after boot)

    size: text 2,330,307  data 102,636  bss 48,776

Steady-state RAM (what must be resident forever):
    .data + .bss = 133,576 bytes = 130.4 KiB

Boot-time RAM peak (init data not yet freed):
    .data + .bss + .init.data = 149,104 bytes = 145.6 KiB

Available on an ESP8266EX: 96 KiB DRAM total, ~80 KiB usable by an
application after the ROM/SDK reserve. IRAM is instruction-only and cannot
hold .data/.bss.

## Gap
130 KiB steady state vs 80 KiB available = 1.63x over, before the kernel
allocates a single byte of heap, before any userspace exists, and with a
config already stripped of networking, modules, ext4, NFS, SCSI and debug.

Text is a second, independent wall: 2.30 MiB of text+literals+rodata against
the ESP8266's 1 MiB flash-cache window at 0x40200000. The image does not fit
the mapping window even before RAM is considered.

## Top .bss consumers (bytes)
 4096 zeroes, 4096 object_map, 4096 kernfs_pr_cont_buf, 4096 in_lookup_hashtable,
 4096 __log_buf, 3072 panic_nbcon_pbufs, 3072 printk_shared_pbufs,
 2176 serial8250_ports, 2048 clk_hashtable, 1260 vc_cons, 1024 super_dev_hash,
 1024 major_names, 1020 chrdevs, 904 def_root_domain, 648 timekeeper_data

## What the port itself would still need
- a real ESP8266 platform layer (boot ROM image format, its own interrupt
  matrix and timer, flash-cache ownership) instead of XTFPGA
- userspace: nommu needs BINFMT_FLAT plus an initramfs; even a tiny shell and
  busybox do not fit in what is left of 80 KiB after 130 KiB of kernel

## Verdict
Dead, by 1.6x on RAM and 2.3x on the flash mapping window. Tuning cannot close
it: the single largest .data item is the 8 KiB init stack, and the rest is
core-kernel bookkeeping the allocator itself needs. Go to Phase 1 (uARM8266)
or Phase 3 (Fuzix), as planned.

## Caveats
- Platform is XTFPGA, the only mainline platform with XIP support. A real port
  would move some driver data (serial8250, vt/kbd) out and add its own.
- Build uses a bare-metal toolchain (xtensa-esp-elf) with the esp8266
  dynconfig, not a Linux-targeted xtensa toolchain; kernel code is freestanding
  so this is sound, but it is not how a production port would build.
- .data figure includes the 8 KiB init stack; .init.* sections are counted
  separately because they are freed at boot.
