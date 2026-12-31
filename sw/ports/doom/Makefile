include ../../common/firmware.mk

DOOM := $(ROOTDIR)/third_party/doomgeneric/doomgeneric
OUT := $(SW_OUT)/doom
PORT := $(CURDIR)
LIB := $(SWDIR)/lib
ifeq ($(wildcard $(DOOM)/doomgeneric.h),)
$(error Run git submodule update --init third_party/doomgeneric from the repository root)
endif

include engine.mk
OBJECTS := $(addprefix $(OUT)/engine/,$(addsuffix .o,$(ENGINE))) \
	$(addprefix $(OUT)/,start.o platform.o syscalls.o display.o uart.o)
ARCH := -march=rv32imac_zicsr_zifencei -mabi=ilp32 -mcmodel=medany
FLAGS := $(ARCH) -std=gnu11 -O2 -ffunction-sections -fdata-sections \
	-I$(DOOM) -I$(LIB) -DDOOMGENERIC_RESX=320 -DDOOMGENERIC_RESY=200 -D_DEFAULT_SOURCE

# Profiling markers (profile_marker.h): instrument the calls to D_Display and the
# R_Init* steps, which are made within their own files, and wrap I_FinishUpdate.
# Hot functions in those files stay uninstrumented.
$(OUT)/engine/d_main.o: EXTRA := -finstrument-functions \
	-finstrument-functions-exclude-function-list=D_ProcessEvents,doomgeneric_Tick,D_PageTicker,D_PageDrawer,D_GrabMouseCallback
$(OUT)/engine/r_data.o: EXTRA := -finstrument-functions \
	-finstrument-functions-exclude-function-list=R_DrawColumnInCache,R_GenerateComposite,R_GenerateLookup,R_GetColumn,GenerateTextureHashTable,R_InitColormaps,R_FlatNumForName,R_CheckTextureNumForName,R_TextureNumForName,R_PrecacheLevel

.DEFAULT_GOAL := all
.PHONY: all sim-boot
all: $(OUT)/doom.bin
sim-boot: $(OUT)/sim-boot.bin

$(OUT)/sim-boot.bin: sim_boot.S Makefile
	mkdir -p $(dir $@)
	$(GCC) $(ARCH) -nostdlib -Wl,--build-id=none,-Ttext=0x200 -o $(OUT)/sim-boot.elf $<
	$(OBJCOPY) -O binary $(OUT)/sim-boot.elf $@

$(OUT)/doom.bin: $(OUT)/doom.elf
	$(OBJCOPY) -O binary $< $@

$(OUT)/doom.elf: $(OBJECTS) doom.ld
	$(GCC) $(ARCH) -nostartfiles -Wl,--gc-sections -Wl,--wrap=I_FinishUpdate -T doom.ld -o $@ $(OBJECTS) -lm

$(OUT)/engine/%.o: $(DOOM)/%.c Makefile engine.mk
	mkdir -p $(dir $@)
	$(GCC) $(FLAGS) $(EXTRA) -MMD -MP -c $< -o $@

$(OUT)/%.o: $(PORT)/%.c Makefile
	mkdir -p $(dir $@)
	$(GCC) $(FLAGS) -Wall -Wextra -MMD -MP -c $< -o $@

$(OUT)/%.o: $(LIB)/%.c Makefile
	mkdir -p $(dir $@)
	$(GCC) $(FLAGS) -DNO_UART -MMD -MP -c $< -o $@

$(OUT)/start.o: start.S Makefile
	mkdir -p $(dir $@)
	$(GCC) $(ARCH) -c $< -o $@

-include $(OBJECTS:.o=.d)
