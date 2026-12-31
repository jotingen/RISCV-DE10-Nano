DOOM := ../../../third_party/doomgeneric/doomgeneric
OUT ?= ../../../build/linux/apps
DRM_INCLUDE ?= /usr/include/libdrm

CPPFLAGS += -I$(DRM_INCLUDE) -D_DEFAULT_SOURCE
CFLAGS += -O2 -std=gnu11 -ffunction-sections -fdata-sections
LDFLAGS += -Wl,--gc-sections

include ../../ports/doom/engine.mk

DOOM_FLAGS := -I$(DOOM) -DNORMALUNIX -DLINUX -DDOOMGENERIC_RESX=320 -DDOOMGENERIC_RESY=200
DOOM_OBJS := $(addprefix $(OUT)/engine/,$(addsuffix .o,$(ENGINE)))
OBJECTS := $(DOOM_OBJS) $(addprefix $(OUT)/,doom.o badapple.o display.o)

.DEFAULT_GOAL := all
.PHONY: all
all: $(OUT)/doom $(OUT)/badapple

$(OUT)/doom: $(DOOM_OBJS) $(OUT)/doom.o $(OUT)/display.o
	$(CC) $(LDFLAGS) -o $@ $^ -lm

$(OUT)/badapple: $(OUT)/badapple.o $(OUT)/display.o
	$(CC) $(LDFLAGS) -o $@ $^

$(OUT)/engine/%.o: $(DOOM)/%.c Makefile ../../ports/doom/engine.mk
	mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(DOOM_FLAGS) -MMD -MP -c $< -o $@

$(OUT)/%.o: %.c Makefile
	mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(DOOM_FLAGS) -Wall -Wextra -MMD -MP -c $< -o $@

-include $(OBJECTS:.o=.d)
