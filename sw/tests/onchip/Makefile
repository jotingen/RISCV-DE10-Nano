include $(shell git rev-parse --show-toplevel)/sw/common/firmware.mk

OUTDIR   := $(SW_OUT)/tests/onchip
LDSCRIPT := $(SWDIR)/common/ld/onchip.ld

SRC          = $(call rwildcard, ., *$(C_SUFFIX))
OBJ          = $(patsubst ./%,$(OUTDIR)/%,$(patsubst %$(C_SUFFIX),%$(OBJ_SUFFIX),$(call rwildcard, ., *$(C_SUFFIX))))
OUT          = $(patsubst ./%,$(OUTDIR)/%,$(patsubst %$(C_SUFFIX),%$(OUT_SUFFIX),$(call rwildcard, ., *$(C_SUFFIX))))
ASSEMBLY     = $(patsubst ./%,$(OUTDIR)/%,$(patsubst %$(C_SUFFIX),%$(ASSEMBLY_SUFFIX),$(call rwildcard, ., *$(C_SUFFIX))))
OUT_ASSEMBLY = $(patsubst ./%,$(OUTDIR)/%,$(patsubst %$(C_SUFFIX),%$(OUT_ASSEMBLY_SUFFIX),$(call rwildcard, ., *$(C_SUFFIX))))
BIN          = $(patsubst ./%,$(OUTDIR)/%,$(patsubst %$(C_SUFFIX),%$(BIN_SUFFIX),$(call rwildcard, ., *$(C_SUFFIX))))
VERILOG      = $(patsubst ./%,$(OUTDIR)/%,$(patsubst %$(C_SUFFIX),%$(VERILOG_SUFFIX),$(call rwildcard, ., *$(C_SUFFIX))))
LIB          = $(OUTDIR)/lib$(LIB_SUFFIX)

.PHONY: all bringup
all : | init  $(OBJ) $(ASSEMBLY) $(OUT) $(OUT_ASSEMBLY) $(BIN)

bringup:
	mkdir -p $(SW_OUT)/bringup
	$(GCC) $(CCFLAGS) -o $(SW_OUT)/bringup/bringup.out $(SWDIR)/common/crt0.s 05_bringup.c $(SWDIR)/lib/led.c $(SWDIR)/lib/uart.c $(SWDIR)/lib/sdcard.c
	$(OBJCOPY) -O binary $(SW_OUT)/bringup/bringup.out $(SW_OUT)/bringup/bringup.bin

init:
	mkdir -p $(OUTDIR)

include $(SWDIR)/common/recipes.mk