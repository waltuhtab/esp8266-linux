# What Unix-like system fits an ESP8266 with guest RAM in real DRAM?

Budget: 96 KB DRAM, ~80 KB usable bare-metal (no SDK/WiFi). Emulator budget
15-20 KB, so ~60 KB of guest machine. Measured, not assumed, where a source exists.

## The one measurement that reframes everything
cpm8266's author measured the ESP8266 memory wall directly:
- with the Espressif NONOS SDK, free heap after WiFi + TCP/IP is **under 48 KB**
- with cnlohr's nosdk8266 (no SDK, no WiFi), free heap is **over 80 KB**
So: 80 KB is only real if we give up WiFi. Any emulator with WiFi on this chip
has ~48 KB total, guest RAM included.

## Ranked

### 1. LSX - Unix V6 derivative for LSI-11. The answer.
- Guest floor: **40 KB** (20K words: 8K words = 16 KB system + 12K words = 24 KB user).
  SIMH runs it with `set cpu 48k`.
- Kernel: `/lsx` = 10,740 text + 516 data + 4,346 bss = **15,602 bytes**.
- Largest binary on the root disk: `/lib/c1` (the C compiler) = 22,950 bytes.
- Userland: sh, ed, ls, cat, cc, the V6 toolkit. Real Unix, `chdir` not `cd`.
- No MMU required (that is the whole point of LSX).
- Storage: two RX01 floppies of 256,256 bytes = **512 KB total**, fits in the
  4 MB SPI flash with room to spare. No SD card needed.
- Emulator: MMU-less PDP-11 interpreter, ~1-2k lines of C, est. 8-15 KB on
  Xtensa. No ESP8266 port exists (ESP32 has three: spritetm/esppdp,
  folkertvanheusden/kek, Isysxp/ESP32-PDP11-FFS).
- Arithmetic: 40 KB guest + ~12 KB emulator = **~52 KB of 80 KB**, ~28 KB spare
  for console buffers, stack, flash cache helpers.
- Speed estimate: 160 MHz, ~20-40 host instructions per guest instruction
  = 2-6 M guest instr/s, i.e. a PDP-11/03-class machine. Feels like 1976.

### 2. CP/M 2.2 on Z80/8080 - the one that already works.
- Guest: 16-20 KB minimum; the proven ESP8266 build runs **64 KB CP/M RAM**
  with 15 x 250 KB floppy drives and a serial console.
- Emulator: mengstr/cpm8266 (2017, MIT) - Z80 core + BDOS/BIOS in ~10-16 KB,
  running on nosdk8266 with >80 KB heap. cstroie/eCPM (2020) is the SD-card,
  WiFi variant.
- Measured caveat from cpm8266: the WiFi + 36 KB CP/M variant leaves 5.9 KB
  free inside MBASIC and cannot run Turbo Pascal. Full 64 KB needs no WiFi.
- Not Unix. But a real OS, a real command prompt, and WordStar/MBASIC/Turbo
  Pascal class software.
- Arithmetic: 64 KB guest + ~14 KB emulator = 78 KB of 80. Tight; the 48 KB
  CP/M build leaves comfortable room.

### 3. Mini-UNIX - real Unix, no margin.
- Guest floor: **56 KB** (28K words). Resident 12-16K words (24-32 KB) system
  + 16K words (32 KB) user.
- Has swapping and multi-user; no pipes.
- Storage: RK05 = **2.4 MB per pack**, prefers two. One fits in 4 MB flash,
  two do not.
- Arithmetic: 56 KB guest + ~12 KB emulator = **68 KB of 80 KB**, ~12 KB spare.
  Fits on paper, nothing left for buffers, and the disk size is awkward.

### 4. Unix V6 (full) - does not fit.
- Requires 48K-124K **words** of managed memory = **96-248 KB**, plus an MMU
  (11/40 or better). 96 KB of guest RAM alone is over the whole 80 KB budget
  before any emulator exists.

### 5. ELKS on 8086 - does not fit.
- Stock images 512 KB; documented minimum around 128 KB. Also 8086 segment
  emulation is more code than a PDP-11 interpreter.

### 6. UZI (Z80) / OS-9 Level 1 (6809) - no margin.
- Both live in a 64 KB address space and expect banked RAM beyond it.
  64 KB guest + emulator is already over 80 KB.

## Conclusion
Two things can realistically boot to a prompt: **LSX** (real Unix, ~52 KB of 80,
disks in flash, no MMU, no SD, no WiFi) and **CP/M 2.2** (proven on this chip
twice, not Unix). Mini-UNIX only if we accept zero headroom. Full V6 and ELKS
are out on arithmetic alone.

## Sources
- LSX: https://www.tuhs.org/Archive/Distributions/USDL/LSX/ (40 KB floor, /lsx and /lib/c1 sizes)
- Mini-UNIX: https://unixhistory.tavi.co.uk/mini-unix.html (28 KW, 12-16 KW resident)
- Unix V6: https://ftrcrblog.g2.xrea.com/UNIX/manuals/V6unixsummary.pdf (48K-124K words)
- CP/M on ESP8266: https://github.com/mengstr/cpm8266 (48 KB with WiFi, 80 KB bare-metal, 64 KB CP/M)
- eCPM: https://github.com/cstroie/eCPM
- ELKS: https://github.com/ghaerr/elks and the 128K-512K summary
- PDP-11 emulators (ESP32 only): https://github.com/spritetm/esppdp , https://github.com/folkertvanheusden/kek
