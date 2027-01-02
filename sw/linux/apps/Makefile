DOOM := ../../../third_party/doomgeneric/doomgeneric
OUT ?= ../../../build/linux/apps
DRM_INCLUDE ?= /usr/include/libdrm
FFMPEG ?= ffmpeg
BADAPPLE_URL := https://shawn-hwang.github.io/Bad-Apple-3D/site/media/film.webm

CPPFLAGS += -I$(DRM_INCLUDE) -D_DEFAULT_SOURCE
CFLAGS += -O2 -std=gnu11 -ffunction-sections -fdata-sections
LDFLAGS += -Wl,--gc-sections

include ../../ports/doom/engine.mk

DOOM_FLAGS := -I$(DOOM) -DNORMALUNIX -DLINUX -DDOOMGENERIC_RESX=320 -DDOOMGENERIC_RESY=200
DOOM_OBJS := $(addprefix $(OUT)/engine/,$(addsuffix .o,$(ENGINE)))
OBJECTS := $(DOOM_OBJS) $(addprefix $(OUT)/,doom.o badapple.o display.o)
BADAPPLE_VIDEOS := $(addprefix $(OUT)/badapple-,$(addsuffix .mono,native15 native30 2x15 2x30))

.DEFAULT_GOAL := all
.PHONY: all doom badapple
all: doom badapple
doom: $(OUT)/doom
badapple: $(OUT)/badapple $(BADAPPLE_VIDEOS)

$(OUT)/doom: $(DOOM_OBJS) $(OUT)/doom.o $(OUT)/display.o
	$(CC) $(LDFLAGS) -o $@ $^ -lm

$(OUT)/badapple: $(OUT)/badapple.o $(OUT)/display.o
	$(CC) $(LDFLAGS) -o $@ $^

$(OUT)/badapple.webm:
	mkdir -p "$(dir $@)"
	curl --fail --location --silent --show-error --output "$@.tmp" "$(BADAPPLE_URL)" && mv -f "$@.tmp" "$@"

$(OUT)/badapple-native%.mono: WIDTH = 640
$(OUT)/badapple-native%.mono: HEIGHT = 480
$(OUT)/badapple-2x%.mono: WIDTH = 320
$(OUT)/badapple-2x%.mono: HEIGHT = 240
$(BADAPPLE_VIDEOS): $(OUT)/badapple-%.mono: $(OUT)/badapple.webm Makefile
	$(FFMPEG) -nostdin -y -xerror -i "$<" -map 0:v:0 -an \
	  -vf "fps=$(if $(filter %30,$*),30,15),scale=$(WIDTH):$(HEIGHT):force_original_aspect_ratio=decrease,pad=$(WIDTH):$(HEIGHT):(ow-iw)/2:(oh-ih)/2,setsar=1,format=gray,lut=y='if(gte(val,128),255,0)'" \
	  -pix_fmt monob -threads:v 1 -f rawvideo "$@.tmp" && mv -f "$@.tmp" "$@"

$(OUT)/engine/%.o: $(DOOM)/%.c Makefile ../../ports/doom/engine.mk
	mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(DOOM_FLAGS) -MMD -MP -c $< -o $@

$(OUT)/%.o: %.c Makefile
	mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(DOOM_FLAGS) -Wall -Wextra -MMD -MP -c $< -o $@

-include $(OBJECTS:.o=.d)
