savedcmd_arch/xtensa/platforms/esp8266/stub.o := xtensa-esp-elf-gcc -Wp,-MMD,arch/xtensa/platforms/esp8266/.stub.o.d -nostdinc -I./arch/xtensa/include -I./arch/xtensa/include/generated -I./include -I./include -I./arch/xtensa/include/uapi -I./arch/xtensa/include/generated/uapi -I./include/uapi -I./include/generated/uapi -include ./include/linux/compiler-version.h -include ./include/linux/kconfig.h -D__KERNEL__ -I./arch/xtensa/variants/lx106/include -I./arch/xtensa/platforms/esp8266/include -I/tmp/lx106inc -D__ASSEMBLY__ -fno-PIE -mlongcalls -mtext-section-literals -I/tmp/lx106inc    -DKBUILD_MODFILE='"arch/xtensa/platforms/esp8266/stub"' -DKBUILD_MODNAME='"stub"' -D__KBUILD_MODNAME=stub -c -o arch/xtensa/platforms/esp8266/stub.o arch/xtensa/platforms/esp8266/stub.S 

source_arch/xtensa/platforms/esp8266/stub.o := arch/xtensa/platforms/esp8266/stub.S

deps_arch/xtensa/platforms/esp8266/stub.o := \
  include/linux/compiler-version.h \
    $(wildcard include/config/CC_VERSION_TEXT) \
  include/linux/kconfig.h \
    $(wildcard include/config/CPU_BIG_ENDIAN) \
    $(wildcard include/config/BOOGER) \
    $(wildcard include/config/FOO) \

arch/xtensa/platforms/esp8266/stub.o: $(deps_arch/xtensa/platforms/esp8266/stub.o)

$(deps_arch/xtensa/platforms/esp8266/stub.o):
