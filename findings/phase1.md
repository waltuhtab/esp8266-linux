# Phase 1 - uARM8266 (raspiduino/uARM8266) on an ESP-12E

Goal: does it build, and what does the first flash actually do?

## Build: yes, with one fix
Toolchain: arduino-cli 1.6.1 + esp8266 core 3.1.2 (its own xtensa-lx106-elf
gcc 10.3), library ArduinoWebsockets 0.5.4.

Board flags, same as the project's own CI:
  esp8266:esp8266:nodemcuv2:xtal=160,vt=flash,exception=disabled,eesz=4M2M,ip=lm2f,dbg=Disabled,lvl=None____,wipe=none,baud=230400

The only build fix needed: pxa255_IC.h does #include "cpu.h" while the file is
CPU.h. Windows tolerates it, Linux does not. A symlink cpu.h -> CPU.h fixes it.

Result: uARM8266.ino.bin, 324,672 bytes, valid ESP8266 image (magic 0xE9).
  RAM (globals/static): 44,980 / 80,192 bytes (56%)  -> ~35 KiB heap left
  IRAM:                 59,823 / 65,536 bytes (91%)
  Flash:               289,212 / 1,048,576 bytes (27%)

## Why it will not boot Linux even after a clean flash
1. emu_alloc() is stubbed to return 0 ("No allocations in esp8266 mode
   please!"), so the emulated ARM RAM is not in ESP RAM at all. It lives
   behind a callout that does one SD card file read/write per ARM memory
   access, or one websocket round trip per access in network mode.
2. The default config is BOOT_NET, and there is no client script anywhere in
   the repo (no .py files at all), although README and config.h both tell you
   to run `boot_network.py`. startServer() blocks forever waiting for a
   client that does not exist.
3. In the SD path the transfer functions do not transfer: sdSecRead assigns
   `b = msg.c_str()` / reads into a local pointer and never copies into buf;
   ramRead opens the file with FILE_WRITE and never reads; the network
   ramWrite sends "sec_write" instead of "ram_write".
4. The boot menu (both modes compiled in) is missing braces, so init_sd() and
   break run regardless of the choice.

## What the first flash will show (default BOOT_NET build)
  uARM on esp8266
  Copyright (C) Dmitry Grinberg (dmtirygr@gmail.com)
  Ported to esp8266 by Giang Vinh Loc (giangvinhloc610@gmail.com)aka @raspiduino
  Enter SSID (default is mywifi , press enter to accept):
  Enter password (default password not shown, press enter to accept):
  Connecting to WiFi.....
  Connected to WiFi successfully. IP: 192.168.x.x
  Starting websocket server on port 1234
  Is server live? 1
  Please connect to this webSocket server now!

...and it hangs there. It never reaches "Starting emulator...". No Linux, no
kernel output, no crash - a deliberate wait for a client that does not exist.
That is still worth flashing once: it proves the port runs at 160 MHz and
gives us a real heap number from the board.

## What the user needs
- Flashing: if the board is a NodeMCU dev board, plain USB. Otherwise
  GPIO0 to GND at reset, USB-serial on TX/RX, then:
    esptool.py --chip esp8266 --port COMx write_flash 0x0 uARM8266.ino.bin
- Serial monitor at 115200, 8N1, no flow control.
- WiFi credentials are typed at the prompt at boot; no recompile needed.
- For a real boot later: either an SD module wired MOSI GPIO13, MISO GPIO12,
  CLK GPIO14, CS GPIO4 plus `jaunty.rel.v2` and a blank `uARMram.bin` on the
  card, or a client that implements the websocket protocol in the sketch.

## Files
- /downloads/uARM8266-esp12e-160mhz.bin (built here, ready to flash)
- /tmp/uARM8266 (clone), /tmp/uarm-out (build output incl. .elf and .map)
