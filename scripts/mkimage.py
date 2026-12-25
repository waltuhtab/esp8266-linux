#!/usr/bin/env python3
"""Build a flashable ESP8266 image from the kernel's vmlinux ELF.

The image format (ESP8266 "v1") is:

    0x00  magic 0xE9
    0x01  number of RAM segments in this part
    0x02  flash mode   (3 = DOUT)
    0x03  flash size / frequency (0x4F = 4 MiB, 80 MHz)
    0x04  entry address, little endian
    ...   per segment: load address (4), length (4), bytes
    ...   checksum: XOR of every segment byte, starting from 0xEF
    0x1000  the flash-resident part, mapped at 0x40200000

The mask ROM loads the RAM segments and jumps to the entry address. This script
writes the entry as the boot stub in IRAM, not the kernel's own entry point:
nothing is mapped yet when the ROM jumps, and the kernel lives in the flash
window, so the stub maps it first.

Segments are taken from the ELF's program headers by load address:
  in 0x3ffe8000..0x40000000   data RAM    -> RAM segment
  in 0x40100000..0x40108000   instruction RAM -> RAM segment
  at or above 0x40200000      flash       -> written from file offset 0x1000
The kernel's .data has its load address in flash (XIP), so it arrives as part
of the flash blob and the kernel copies it to RAM itself during early boot.

Usage: mkimage.py VMLINUX OUT.bin [--entry 0x40100000]
"""

import argparse
import struct
import sys

FLASH_BASE = 0x40200000
IRAM_BASE = 0x40100000
IRAM_END = 0x40108000
DRAM_BASE = 0x3FFE8000
DRAM_END = 0x40000000
IROM_FILE_OFFSET = 0x1000

MAGIC = 0xE9
FLASH_MODE_DOUT = 3
FLASH_SIZE_4MB_80MHZ = 0x4F


def read_elf(path):
    with open(path, "rb") as f:
        data = f.read()

    if data[:4] != b"\x7fELF" or data[4] != 1 or data[5] != 1:
        sys.exit(f"{path}: not a 32-bit little-endian ELF")
    e_entry = struct.unpack_from("<I", data, 24)[0]
    e_phoff = struct.unpack_from("<I", data, 28)[0]
    e_phentsize = struct.unpack_from("<H", data, 42)[0]
    e_phnum = struct.unpack_from("<H", data, 44)[0]

    segments = []
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        p_type, p_offset, p_vaddr, p_paddr, p_filesz = struct.unpack_from(
            "<IIIII", data, off)
        if p_type != 1 or p_filesz == 0:   # PT_LOAD with contents only
            continue
        segments.append((p_paddr, p_vaddr, p_filesz, data[p_offset:p_offset + p_filesz]))
    return e_entry, segments


def build_image(vmlinux, entry):
    elf_entry, segments = read_elf(vmlinux)

    ram = []
    flash = {}
    for paddr, vaddr, size, blob in segments:
        # A segment belongs in RAM when it is loaded in place there. The
        # kernel's .data has its load address in flash (XIP) and is copied to
        # DRAM by the boot stub, so it stays in the flash part.
        if paddr == vaddr and (DRAM_BASE <= vaddr < DRAM_END
                               or IRAM_BASE <= vaddr < IRAM_END):
            ram.append((paddr, blob))
        elif paddr >= FLASH_BASE:
            for i, byte in enumerate(blob):
                flash[paddr + i] = byte
        else:
            sys.exit(f"segment at 0x{paddr:08x} is in no known window")

    if not ram:
        sys.exit("no RAM segment: the boot stub is missing from the ELF")
    ram.sort()

    head = bytearray()
    head += bytes([MAGIC, len(ram), FLASH_MODE_DOUT, FLASH_SIZE_4MB_80MHZ])
    head += struct.pack("<I", entry)
    checksum = 0xEF
    for addr, blob in ram:
        # The ROM and esptool both expect whole words, and the checksum covers
        # the padding too.
        pad = (-len(blob)) % 16
        blob = blob + b"\x00" * pad
        head += struct.pack("<II", addr, len(blob))
        head += blob
        for byte in blob:
            checksum ^= byte
    # The checksum byte is the last byte of a 16-byte block, not the first
    # byte of the next one: esptool's own writer does this (align_file_position
    # seeks 15 - pos % 16), and every image the ROM has accepted was written
    # that way. esptool's image-info reads it back at the same place.
    head += b"\x00" * (15 - (len(head) % 16))
    head.append(checksum)

    if len(head) > IROM_FILE_OFFSET:
        sys.exit("RAM segments overrun the 0x1000 flash offset of the mapped part")

    image = bytearray(head)
    image += b"\xff" * (IROM_FILE_OFFSET - len(image))

    if not flash:
        sys.exit("no flash-resident segment: the kernel has no text")
    first = min(flash)
    last = max(flash)
    # A flash byte at address A lives at flash offset A - FLASH_BASE, and the
    # file is written to flash offset 0, so it has to be at that same file
    # offset. Flash offset 0 is the mask ROM's image header, so nothing of the
    # kernel's may be placed below FLASH_BASE + IROM_FILE_OFFSET.
    if first < FLASH_BASE + IROM_FILE_OFFSET:
        sys.exit(f"flash segment starts at 0x{first:08x}: the first "
                 f"0x{IROM_FILE_OFFSET:x} bytes of flash are the ROM image "
                 f"header, so the mapped part starts at "
                 f"0x{FLASH_BASE + IROM_FILE_OFFSET:08x}")
    offset = first - FLASH_BASE
    if len(image) < offset:
        image += b"\xff" * (offset - len(image))
    image += bytes(flash.get(a, 0xFF) for a in range(first, last + 1))

    print(f"ELF entry point     : 0x{elf_entry:08x} (the stub jumps here itself)")
    print(f"ROM entry point     : 0x{entry:08x}")
    print(f"RAM segments        : " + ", ".join(f"0x{a:08x}+0x{len(b):x}" for a, b in ram))
    print(f"flash part          : 0x{first:08x}..0x{last:08x} "
          f"({last + 1 - first} bytes, window 1 MiB)")
    if last + 1 - FLASH_BASE > 0x100000:
        print("WARNING: flash part exceeds the 1 MiB cache window", file=sys.stderr)
    print(f"image               : {len(image)} bytes")
    return image


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("vmlinux")
    ap.add_argument("output")
    ap.add_argument("--entry", default="0x40100000",
                    help="address the ROM jumps to (the IRAM stub)")
    args = ap.parse_args()

    entry = int(args.entry, 0)
    if not (IRAM_BASE <= entry < IRAM_END):
        sys.exit("entry must be inside instruction RAM")

    image = build_image(args.vmlinux, entry)
    with open(args.output, "wb") as f:
        f.write(image)
    return 0


if __name__ == "__main__":
    sys.exit(main())
