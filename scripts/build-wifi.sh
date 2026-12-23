#!/bin/sh
# WiFi (telnet) build of cpm8266 against NONOS SDK 2.0.0.
# Requires: an esp8266 toolchain (xtensa-lx106-elf-gcc), the cpm8266 tree,
# z80asm + cpmtools for the disks, and esptool for elf2image.
set -e
SRC=${SRC:-/tmp/cpm8266/code}
SDK=${SDK:-/tmp/ESP8266_NONOS_SDK-2.0.0}
BINS=${BINS:-$(dirname "$(command -v xtensa-lx106-elf-gcc)")}
CPMKB=${CPMKB:-42}
export PATH="$BINS:$PATH"

cd "$SRC"
make clean
make bins BUILD=WIFI CPMMEMORY=$((CPMKB*1024)) \
  OBJS="main.o machine.o uart.o conio.o flash.o monitor.o utils.o gpio16.o z80/z80emu.o wifi.o" \
  LDFLAGS="-T$SDK/ld/eagle.app.v6.ld -L$SDK/ld -L$SDK/lib" \
  LDLIBS="-nostdlib -Wl,--start-group -lmain -lnet80211 -lwpa -lwpa2 -llwip -lpp -lphy -lupgrade -ldriver -ljson -lcrypto -Wl,--end-group -lgcc -lc"
make disks CPMCP=$(command -v cpmcp) CPMRM=$(command -v cpmrm)

# merge firmware + disks A..N into one 4 MB image
python3 - "$SRC" <<'PY'
import sys
src=sys.argv[1]
IMG=bytearray(b'\xff'*0x400000)
fw0=open(f'{src}/image.elf-0x00000.bin','rb').read()
fw1=open(f'{src}/image.elf-0x10000.bin','rb').read()
IMG[0:len(fw0)]=fw0
IMG[0x10000:0x10000+len(fw1)]=fw1
for i,L in enumerate("ABCDEFGHIJKLMN"):
    addr=0x3bc000-i*0x3f000
    d=open(f'{src}/disks/DISK_{L}.DSK','rb').read()
    IMG[addr:addr+len(d)]=d
open(f'{src}/cpm8266-wifi.bin','wb').write(IMG)
print("wrote", f'{src}/cpm8266-wifi.bin')
PY
echo "flash: esptool.py --chip esp8266 --port COMx --baud 921600 write_flash 0x0 $SRC/cpm8266-wifi.bin"
