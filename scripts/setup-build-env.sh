#!/bin/sh
# Recreate the build environment from nothing, on a host with only sh, tar,
# xz, make, gcc, perl and curl. Then run scripts/build-kernel.sh.
#
# Everything lands in /tmp because that is where build-kernel.sh looks, and
# because /tmp is local disk: an extracted toolchain and a kernel tree on a
# network filesystem take minutes instead of seconds.
#
# Measured on 2026-12-30 from a bare host: this script plus the build takes
# about four minutes and reproduces __bss_stop = 0x3fff8950.
set -e

DL=${DL:-/tmp}
TCV=esp-16.2.0_20261109
TCDIR=/tmp/tc
KVER=7.3.10
KDIR=/tmp/linux-$KVER
SDKINC=/tmp/lx106inc

# 1. the toolchain, the exact version the port was built with
if [ ! -x $TCDIR/xtensa-esp-elf/bin/xtensa-esp-elf-gcc ]; then
	mkdir -p $TCDIR
	curl -sSL -o $DL/xtensa-esp-elf.tar.xz \
	  https://github.com/espressif/crosstool-NG/releases/download/$TCV/xtensa-esp-elf-16.2.0_20261109-x86_64-linux-gnu.tar.xz
	tar -xJf $DL/xtensa-esp-elf.tar.xz -C $TCDIR
fi

# 2. the kernel source
if [ ! -d $KDIR ]; then
	curl -sSL -o $DL/linux-$KVER.tar.xz \
	  https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-$KVER.tar.xz
	tar -xf $DL/linux-$KVER.tar.xz -C /tmp
fi

# 3. the ESP8266 RTOS SDK headers, for the lx106 core description
if [ ! -d $SDKINC/xtensa/config ]; then
	git clone -q --depth 1 https://github.com/espressif/ESP8266_RTOS_SDK.git $DL/rtos-sdk
	ln -sfn $DL/rtos-sdk/components/esp8266/include $SDKINC
fi

# 4. bison, flex and bc: kconfig needs the first two, timeconst the third, and
#    a bare host has none of them. Extracted from the packages, no root.
if ! command -v bison >/dev/null || ! command -v flex >/dev/null || ! command -v bc >/dev/null; then
	mkdir -p $DL/debs
	cd $DL/debs
	B=http://archive.ubuntu.com/ubuntu/pool/main
	for u in \
	  $B/f/flex/flex_2.6.4-8build2_amd64.deb \
	  $B/b/bison/bison_3.8.2+dfsg-1build1_amd64.deb \
	  $B/b/bc/bc_1.07.1-3build1_amd64.deb ; do
		f=$(basename $u)
		[ -f $f ] || curl -sSLO $u
		dpkg-deb -x $f /tmp/sysroot
	done
fi

cat <<NOTE

Environment ready. build-kernel.sh needs these exported:
  PATH=/tmp/sysroot/usr/bin:/tmp/tc/xtensa-esp-elf/bin:\$PATH
  XTENSA_GNU_CONFIG=/tmp/tc/xtensa-esp-elf/lib/xtensa_esp8266.so
  BISON_PKGDATADIR=/tmp/sysroot/usr/share/bison
NOTE
