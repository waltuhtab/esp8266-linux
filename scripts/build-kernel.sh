#!/bin/sh
# Build Linux for the ESP8266 (ESP-12E) platform.
#
# Inputs, none of which this repo can carry:
#   KERNEL  a Linux 7.3.10 tree                      (default /tmp/linux-7.3.10)
#   TC      Espressif xtensa-esp-elf 16.2.0          (default /tmp/tc/xtensa-esp-elf)
#   SDKINC  ESP8266 RTOS SDK xtensa/config headers   (default /tmp/lx106inc)
# Host tools: bison, flex, bc, make, gcc.
#
# The SDK headers are needed because the toolchain's own xtensa/config/core-isa.h
# is a stub that does #include_next into the OS port's copy: that is where the
# lx106 core description (call0, no windowed registers, no MMU) lives.
set -e
KERNEL=${KERNEL:-/tmp/linux-7.3.10}
TC=${TC:-/tmp/tc/xtensa-esp-elf}
SDKINC=${SDKINC:-/tmp/lx106inc}
export PATH=$TC/bin:$PATH
export XTENSA_GNU_CONFIG=$TC/lib/xtensa_esp8266.so
# bison from an extracted package (see scripts/setup-build-env.sh) needs its
# data directory pointed at explicitly.
if [ -d /tmp/sysroot/usr/share/bison ] && [ ! -d /usr/share/bison ]; then
	export BISON_PKGDATADIR=/tmp/sysroot/usr/share/bison
fi
TOP=$(cd "$(dirname "$0")/.." && pwd)

mkdir -p $KERNEL/arch/xtensa/variants/lx106/include/variant
cp $TOP/patches/variant-lx106/include/variant/*.h \
   $KERNEL/arch/xtensa/variants/lx106/include/variant/
mkdir -p $KERNEL/arch/xtensa/configs
# Named one by one: a glob here depends on how the checkout is mounted, and
# a mount that does not expand it silently skips the config.
cp $TOP/configs/esp8266_defconfig $TOP/configs/lx106_defconfig \
   $KERNEL/arch/xtensa/configs/

# The patch paths carry no leading directory, so -p0.
(cd $KERNEL && patch -p0 --batch --forward < $TOP/patches/esp8266-port/kernel-tree.patch) || true

# The authoritative port files are the ones at the top of this repo, not the
# snapshots under patches/esp8266-port (see STATUS.md, "Which paths in this
# repo are authoritative"). Copying the snapshots builds a different kernel.
mkdir -p $KERNEL/arch/xtensa/platforms/esp8266/include/platform
cp $TOP/arch/xtensa/platforms/esp8266/Makefile \
   $TOP/arch/xtensa/platforms/esp8266/setup.c \
   $TOP/arch/xtensa/platforms/esp8266/uart.c \
   $TOP/arch/xtensa/platforms/esp8266/stub.S \
   $KERNEL/arch/xtensa/platforms/esp8266/
cp $TOP/arch/xtensa/platforms/esp8266/include/platform/hardware.h \
   $KERNEL/arch/xtensa/platforms/esp8266/include/platform/
cp $TOP/arch/xtensa/kernel/head.S $TOP/arch/xtensa/kernel/traps.c \
   $TOP/arch/xtensa/kernel/vmlinux.lds.S $KERNEL/arch/xtensa/kernel/
cp $TOP/init/main.c $KERNEL/init/main.c
cp $TOP/kernel/printk/printk.c $KERNEL/kernel/printk/printk.c

# The source half of the size cuts. Without it a fresh tree lands at
# __bss_stop = 0x3fffc010, sixteen bytes past the 80 KiB window, and the
# link-time ASSERT fails. The printk.c hunks are already in the port's
# printk.c, so they are skipped.
(cd $KERNEL && patch -p1 --batch --forward < $TOP/patches/size-tuning.patch) || true

# The percpu first chunk has to fit in a few kilobytes on this chip.
(cd $KERNEL && patch -p1 --batch --forward < $TOP/patches/esp8266-port/percpu-4k.patch) || true

# The slab bootstrap copies into a relocation that can fail for want of memory.
(cd $KERNEL && patch -p1 --batch --forward < $TOP/patches/esp8266-port/slub-bootstrap-nomem.patch) || true

MAKE_ARGS="ARCH=xtensa CROSS_COMPILE=xtensa-esp-elf- KCFLAGS=-I$SDKINC KAFLAGS=-I$SDKINC KCPPFLAGS=-I$SDKINC"
make -C $KERNEL $MAKE_ARGS ${1:-esp8266_defconfig}
make -C $KERNEL $MAKE_ARGS -j$(nproc) vmlinux
xtensa-esp-elf-size $KERNEL/vmlinux
xtensa-esp-elf-objdump -h $KERNEL/vmlinux | awk 'NF>5 && $2 ~ /^\./'
