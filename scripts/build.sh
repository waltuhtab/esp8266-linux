#!/bin/sh
# Phase 0 build recipe. Tested on a 1 vCPU sandbox, Linux 7.3.10.
set -e
KERNEL=${KERNEL:-/tmp/linux-7.3.10}
BUILD=${BUILD:-/tmp/build}
TC=${TC:-/tmp/xtensa-esp-elf}
SDKINC=${SDKINC:-/tmp/lx106inc}

export PATH=/tmp/local/bin:$TC/bin:$PATH
export LD_LIBRARY_PATH=$TC/lib
export XTENSA_GNU_CONFIG=$TC/lib/xtensa_esp8266.so

# variant headers (from ESP8266 RTOS SDK components/esp8266/include/xtensa/config)
mkdir -p $KERNEL/arch/xtensa/variants/lx106/include/variant
cp -r patches/variant-lx106/include/variant/* $KERNEL/arch/xtensa/variants/lx106/include/variant/
cp configs/lx106_defconfig $KERNEL/arch/xtensa/configs/

make -C $KERNEL ARCH=xtensa CROSS_COMPILE=xtensa-esp-elf- O=$BUILD \
     KCFLAGS="-I$SDKINC" KAFLAGS="-I$SDKINC" KCPPFLAGS="-I$SDKINC" lx106_defconfig
make -C $KERNEL ARCH=xtensa CROSS_COMPILE=xtensa-esp-elf- O=$BUILD \
     KCFLAGS="-I$SDKINC" KAFLAGS="-I$SDKINC" KCPPFLAGS="-I$SDKINC" -j2 vmlinux

xtensa-esp-elf-size $BUILD/vmlinux
xtensa-esp-elf-objdump -h $BUILD/vmlinux | awk 'NF>5 && $2 ~ /^\./'
