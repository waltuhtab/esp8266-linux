#!/usr/bin/env python3
"""Build a flashable ESP8266 image from the kernel's vmlinux ELF.

esptool already knows the ESP8266 image format, so this uses it for the
segments and the checksum and only fixes the one thing it cannot know: the
entry point. esptool takes the entry from the ELF header, which is _start in
the flash window, but the mask ROM cannot jump there because nothing is mapped
yet. The ROM has to enter the stub at the bottom of instruction RAM, and the
stub maps the window and jumps to _start.

Usage: mkimage.py VMLINUX OUT.bin [--entry 0x40100000]
"""

import argparse
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ESP8266_FLASH_WINDOW = 0x40200000


def elf_entry(path):
    with open(path, "rb") as f:
        ident = f.read(16)
        if ident[:4] != b"\x7fELF" or ident[4] != 1 or ident[5] != 1:
            sys.exit(f"{path}: not a 32-bit little-endian ELF")
        f.seek(24)
        return struct.unpack("<I", f.read(4))[0]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("vmlinux")
    ap.add_argument("output")
    ap.add_argument("--entry", default="0x40100000",
                    help="address the ROM jumps to (the IRAM stub)")
    ap.add_argument("--flash-mode", default="dout")
    ap.add_argument("--flash-freq", default="80m")
    ap.add_argument("--flash-size", default="4MB")
    args = ap.parse_args()

    entry = int(args.entry, 0)
    if entry < 0x40000000 or entry >= ESP8266_FLASH_WINDOW:
        sys.exit("entry must be in RAM (IRAM/ROM), not in the flash window")

    with tempfile.TemporaryDirectory() as tmp:
        stem = str(Path(tmp) / "image")
        cmd = [sys.executable, "-m", "esptool", "--chip", "esp8266",
               "elf2image", "--flash-mode", args.flash_mode,
               "--flash-freq", args.flash_freq,
               "--flash-size", args.flash_size,
               "-o", stem, args.vmlinux]
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL)

        head = Path(stem + "0x00000.bin")
        irom = Path(stem + "0x01000.bin")
        if not head.exists() or not irom.exists():
            sys.exit("esptool did not produce the expected two image parts")

        head_bytes = bytearray(head.read_bytes())
        if head_bytes[0] != 0xE9:
            sys.exit(f"unexpected image magic 0x{head_bytes[0]:02x}")
        if len(head_bytes) > 0x1000:
            sys.exit("RAM segments overrun the 0x1000 flash offset of the irom part")

        # The entry field sits at offset 4 of the 8-byte header and is not
        # covered by the segment checksum, so it can be replaced here.
        struct.pack_into("<I", head_bytes, 4, entry)

        out = bytearray(head_bytes)
        out.extend(b"\xff" * (0x1000 - len(out)))  # flash erased state
        out.extend(irom.read_bytes())

        Path(args.output).write_bytes(out)

    print(f"vmlinux entry in ELF : 0x{elf_entry(args.vmlinux):08x}")
    print(f"ROM entry (stub)      : 0x{entry:08x}")
    print(f"image                 : {args.output} ({len(out)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
