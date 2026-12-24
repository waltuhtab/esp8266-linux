#!/bin/sh
# Build the boot probe into a single image for an ESP-12E (4 MB flash).
#
#   TC=/path/to/xtensa-esp-elf sh scripts/build-probe.sh
#
# Needs the Espressif Xtensa GCC (xtensa-esp-elf-*) and esptool on PATH or as
# `python3 -m esptool`. Produces probe/probe-esp12e.bin, flashed at 0x0.
set -e
cd "$(dirname "$0")/.."

TC=${TC:-/tmp/tc/xtensa-esp-elf}
CROSS=$TC/bin/xtensa-esp-elf-
export XTENSA_GNU_CONFIG=${XTENSA_GNU_CONFIG:-$TC/lib/xtensa_esp8266.so}
ESPTOOL=${ESPTOOL:-python3 -m esptool}

mkdir -p probe/out
$CROSS"gcc" -Os -mlongcalls -mtext-section-literals \
	-nostdlib -ffreestanding -fno-builtin -Wl,--gc-sections \
	-Wl,-T,probe/ld/probe.ld -o probe/out/probe.elf probe/probe.c

$CROSS"size" probe/out/probe.elf

cd probe/out
$ESPTOOL --chip esp8266 elf2image \
	--flash-mode dout --flash-freq 80m --flash-size 4MB \
	-o probe.bin probe.elf >/dev/null

# ESP8266 version-1 images come out as two files: the RAM segments at flash
# 0x0 and the flash-resident (irom) segment at flash 0x1000. Join them into
# the single image that gets written at 0x0.
head_size=$(wc -c < probe.bin0x00000.bin)
if [ "$head_size" -gt 4096 ]; then
	echo "RAM segments ($head_size bytes) overrun the 0x1000 irom offset" >&2
	exit 1
fi
dd if=probe.bin0x00000.bin of=probe-esp12e.bin bs=4096 conv=sync status=none
cat probe.bin0x01000.bin >> probe-esp12e.bin
rm -f probe.bin0x00000.bin probe.bin0x01000.bin

$ESPTOOL --chip esp8266 image-info probe-esp12e.bin
sha256sum probe-esp12e.bin
