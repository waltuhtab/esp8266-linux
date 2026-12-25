#!/bin/sh
# Build a userspace program into a bFLT image the kernel can exec.
#
#   sh userspace/build.sh userspace/hello.c userspace/hello.bin [stack]
#
# Two toolchain quirks that cost time if you meet them cold:
#   - this compiler defaults to BIG-endian; -mdynconfig=xtensa_esp8266.so is
#     what makes it little-endian, which is what the kernel and the chip are
#   - objdump asserts (elf32-xtensa.c:990) on an ELF that still carries its
#     relocations, so read the disassembly from a copy linked without
#     --emit-relocs rather than the file that gets converted
set -e
TC=${TC:-/tmp/tc/xtensa-esp-elf}
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$1
OUT=$2
STACK=${3:-2048}

PATH=$TC/bin:$PATH
export XTENSA_GNU_CONFIG=$TC/lib/xtensa_esp8266.so

ELF=$(dirname "$OUT")/$(basename "$SRC" .c).elf

xtensa-esp-elf-gcc -nostdlib -nostartfiles -ffreestanding -Os \
	-mdynconfig=xtensa_esp8266.so -mtext-section-literals \
	-Wl,-T,"$HERE/flat.ld" -Wl,--emit-relocs -o "$ELF" "$SRC"

python3 "$HERE/../scripts/elf2bflt.py" "$ELF" "$OUT" "$STACK"
