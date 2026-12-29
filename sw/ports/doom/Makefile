include ../../common/firmware.mk

DOOM := $(ROOTDIR)/third_party/doomgeneric/doomgeneric
OUT := $(SW_OUT)/doom
PORT := $(CURDIR)
LIB := $(SWDIR)/lib
ifeq ($(wildcard $(DOOM)/doomgeneric.h),)
$(error Run git submodule update --init third_party/doomgeneric from the repository root)
endif

# Match the pinned upstream Makefile's engine objects, omitting its X11 backend.
ENGINE := dummy am_map doomdef doomstat dstrings d_event d_items d_iwad d_loop d_main \
	d_mode d_net f_finale f_wipe g_game hu_lib hu_stuff info i_cdmus i_endoom \
	i_joystick i_scale i_sound i_system i_timer memio m_argv m_bbox m_cheat m_config \
	m_controls m_fixed m_menu m_misc m_random p_ceilng p_doors p_enemy p_floor p_inter \
	p_lights p_map p_maputl p_mobj p_plats p_pspr p_saveg p_setup p_sight p_spec \
	p_switch p_telept p_tick p_user r_bsp r_data r_draw r_main r_plane r_segs r_sky \
	r_things sha1 sounds statdump st_lib st_stuff s_sound tables v_video wi_stuff \
	w_checksum w_file w_main w_wad z_zone w_file_stdc i_input i_video doomgeneric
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

$(OUT)/engine/%.o: $(DOOM)/%.c Makefile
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
