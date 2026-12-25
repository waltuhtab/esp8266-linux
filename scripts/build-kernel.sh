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
TOP=$(cd "$(dirname "$0")/.." && pwd)

mkdir -p $KERNEL/arch/xtensa/variants/lx106/include/variant
cp $TOP/patches/variant-lx106/include/variant/*.h \
   $KERNEL/arch/xtensa/variants/lx106/include/variant/
mkdir -p $KERNEL/arch/xtensa/configs
cp $TOP/configs/*.defconfig $KERNEL/arch/xtensa/configs/

(cd $KERNEL && patch -p1 -N -r - --forward < $TOP/patches/esp8266-port/kernel-tree.patch) || true
cp -r $TOP/patches/esp8266-port/arch/xtensa/platforms/esp8266 \
      $KERNEL/arch/xtensa/platforms/

MAKE_ARGS="ARCH=xtensa CROSS_COMPILE=xtensa-esp-elf- KCFLAGS=-I$SDKINC KAFLAGS=-I$SDKINC KCPPFLAGS=-I$SDKINC"
make -C $KERNEL $MAKE_ARGS ${1:-esp8266_defconfig}
make -C $KERNEL $MAKE_ARGS -j$(nproc) vmlinux
xtensa-esp-elf-size $KERNEL/vmlinux
xtensa-esp-elf-objdump -h $KERNEL/vmlinux | awk 'NF>5 && $2 ~ /^\./'
