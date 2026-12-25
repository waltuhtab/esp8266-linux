#!/usr/bin/env python3
"""Turn a linked Xtensa ELF into a bFLT image the kernel's flat loader runs.

This is the small piece of elf2flt that this port actually needs. The layout
it produces is the one fs/binfmt_flat.c expects (read out of the source, not
guessed):

  file:  [64-byte header][text][data][relocation table]
  header fields are big-endian, rev 4
  data_start counts the header, so it is 0x40 + the text size
  the data segment starts on a 0x20 boundary, which is also where the loader
  places it, so a runtime address is the load base plus the file offset
  a relocation entry is the image-relative address of a 32-bit word that has
  to have the load base added to it (on Xtensa there is no tag bit: the
  kernel's flat_get_relocate_addr is the identity)

The program has to be linked with userspace/flat.ld, which puts .text at 0x40
and aligns .data to 0x20, and linked with --emit-relocs so the R_XTENSA_32
records are still there.
"""

import struct
import sys

SHT_PROGBITS = 1
SHT_NOBITS = 8
SHT_RELA = 4
SHT_REL = 9
SHF_ALLOC = 2
SHF_WRITE = 1
SHF_EXECINSTR = 4

EM_XTENSA = 94
# The linker leaves R_XTENSA_32 and R_XTENSA_32_ABS as 32-bit words that need
# the load base added at run time. R_XTENSA_SLOT0_OP and friends are
# instruction-embedded fixups the linker has already applied, so they must not
# be turned into run-time relocations.
R_XTENSA_32 = 1
R_XTENSA_32_ABS = 64
PATCHABLE = (R_XTENSA_32, R_XTENSA_32_ABS)

FLAT_VERSION = 4
FLAT_FLAG_RAM = 0x1
HEADER_SIZE = 64
DATA_ALIGN = 0x20


class Elf:
    def __init__(self, path):
        self.data = open(path, "rb").read()
        d = self.data
        if d[:4] != b"\x7fELF":
            sys.exit(f"{path}: not an ELF file")
        if d[4] != 1:
            sys.exit(f"{path}: not a 32-bit ELF")
        # The kernel is little-endian, so a big-endian program would not run.
        # The bare-metal toolchain defaults to big-endian, so this is checked
        # rather than assumed.
        if d[5] != 1:
            sys.exit(f"{path}: big-endian ELF; build with -mlittle-endian")
        (self.e_type, self.e_machine, _ver, self.e_entry, self.e_phoff,
         self.e_shoff, _flags, _ehsize, self.e_phentsize, self.e_phnum,
         self.e_shentsize, self.e_shnum, self.e_shstrndx) = struct.unpack_from(
            "<HHIIIIIHHHHHH", d, 16)
        if self.e_machine != EM_XTENSA:
            sys.exit(f"{path}: not an Xtensa ELF (e_machine {self.e_machine})")
        self.sections = []
        for i in range(self.e_shnum):
            off = self.e_shoff + i * self.e_shentsize
            (name, typ, flags, addr, offset, size, link, info, align,
             entsize) = struct.unpack_from("<IIIIIIIIII", d, off)
            self.sections.append({
                "name": name, "type": typ, "flags": flags, "addr": addr,
                "offset": offset, "size": size, "link": link, "info": info,
                "align": align, "entsize": entsize,
            })
        self.segments = []
        for i in range(self.e_phnum):
            off = self.e_phoff + i * self.e_phentsize
            (p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_flags,
             p_align) = struct.unpack_from("<IIIIIIII", d, off)
            self.segments.append({
                "type": p_type, "offset": p_offset, "vaddr": p_vaddr,
                "paddr": p_paddr, "filesz": p_filesz, "memsz": p_memsz,
                "flags": p_flags,
            })

    def loadable(self):
        """Sections that end up in the image, by address."""
        return [s for s in self.sections
                if (s["flags"] & SHF_ALLOC) and s["type"] in (SHT_PROGBITS,
                                                              SHT_NOBITS)
                and s["size"]]


def relocations(elf):
    """Image-relative addresses of 32-bit words needing the load base added."""
    addrs = []
    for s in elf.sections:
        if s["type"] not in (SHT_RELA, SHT_REL):
            continue
        target = elf.sections[s["info"]] if s["info"] < len(elf.sections) else None
        if target is None or not (target["flags"] & SHF_ALLOC):
            continue
        entsize = s["entsize"] or (12 if s["type"] == SHT_RELA else 8)
        count = s["size"] // entsize
        for i in range(count):
            off = s["offset"] + i * entsize
            if s["type"] == SHT_RELA:
                r_offset, r_info, r_addend = struct.unpack_from("<IIi",
                                                                elf.data, off)
            else:
                r_offset, r_info = struct.unpack_from("<II", elf.data, off)
                r_addend = 0
            r_type = r_info & 0xff
            if r_type in PATCHABLE:
                addrs.append(r_offset)
    return sorted(set(addrs))


def build(elf, stack_size):
    secs = elf.loadable()
    if not secs:
        sys.exit("no loadable sections")

    # A writable section marks the start of the data segment even when it is
    # empty (a program with only read-only data has a zero-length .data).
    writable = [s for s in elf.sections
                if (s["flags"] & SHF_ALLOC) and (s["flags"] & SHF_WRITE)]
    if writable:
        data_start = min(s["addr"] for s in writable)
    else:
        end = max(s["addr"] + s["size"] for s in secs)
        data_start = (end + DATA_ALIGN - 1) & ~(DATA_ALIGN - 1)

    if data_start % DATA_ALIGN:
        sys.exit(f"data segment starts at 0x{data_start:x}, which is not a "
                 f"0x{DATA_ALIGN:x} boundary: userspace/flat.ld aligns it")

    image = bytearray(max(data_start, HEADER_SIZE))
    bss_end = data_start
    for s in secs:
        if s["addr"] + s["size"] > len(image):
            image.extend(b"\x00" * (s["addr"] + s["size"] - len(image)))
        if s["type"] == SHT_NOBITS:
            bss_end = max(bss_end, s["addr"] + s["size"])
        else:
            chunk = elf.data[s["offset"]:s["offset"] + s["size"]]
            image[s["addr"]:s["addr"] + s["size"]] = chunk
            bss_end = max(bss_end, s["addr"] + s["size"])

    data_end = len(image)
    relocs = relocations(elf)

    header = struct.pack(
        ">4sIIIIIIIIIi20x",
        b"bFLT", FLAT_VERSION, elf.e_entry, data_start, data_end, bss_end,
        stack_size, data_end, len(relocs), FLAT_FLAG_RAM, 0)
    assert len(header) == HEADER_SIZE, len(header)

    out = bytearray(header)
    out += bytes(image[HEADER_SIZE:])          # text starts right after the header
    out += b"".join(struct.pack(">I", a) for a in relocs)

    return {
        "bytes": bytes(out),
        "entry": elf.e_entry,
        "data_start": data_start,
        "data_end": data_end,
        "bss_end": bss_end,
        "relocs": relocs,
    }


def main():
    if len(sys.argv) < 3:
        sys.exit("usage: elf2bflt.py ELF OUT.bin [stack_size]")
    elf = Elf(sys.argv[1])
    stack = int(sys.argv[3]) if len(sys.argv) > 3 else 2048
    info = build(elf, stack)
    open(sys.argv[2], "wb").write(info["bytes"])
    print(f"bFLT {sys.argv[2]}: {len(info['bytes'])} bytes, "
          f"entry 0x{info['entry']:x}, text 0x40..0x{info['data_start']:x}, "
          f"data 0x{info['data_start']:x}..0x{info['data_end']:x}, "
          f"bss to 0x{info['bss_end']:x}, "
          f"{len(info['relocs'])} relocations, stack {stack}")


if __name__ == "__main__":
    main()
