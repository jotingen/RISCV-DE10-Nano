#RISC-V Command Prefix (riscv32-unknown-elf- or the xPack riscv-none-elf- toolchain)
RV_PREFIX ?= $(if $(shell command -v riscv32-unknown-elf-gcc 2>/dev/null),riscv32-unknown-elf-,riscv-none-elf-)
#Commands
GCC       = $(RV_PREFIX)gcc 
AR        = $(RV_PREFIX)ar
OBJCOPY   = $(RV_PREFIX)objcopy
OBJDUMP   = $(RV_PREFIX)objdump

CCFLAGS   = -std=gnu17 -Wall -Wextra -O0 -mno-fdiv -ffreestanding -nostartfiles  -T$(LDSCRIPT)  -mcmodel=medany -mabi=ilp32 -march=rv32imc_zicsr 

ROOTDIR  := $(shell git rev-parse --show-toplevel)
SWDIR    := $(ROOTDIR)/sw
SW_OUT   := $(ROOTDIR)/build/sw
OUTDIR   := $(SW_OUT)
# Linker script; directories override this (see sw/common/ld)
LDSCRIPT ?= $(SWDIR)/common/ld/ddr3.ld

rwildcard  = $(foreach d,$(wildcard $1/*),$(call rwildcard,$d,$2) $(filter $(subst *,%,$2),$d))            
FILTER_OUT = $(foreach v,$(2),$(if $(findstring $(1),$(v)),,$(v)))
FILTER_IN  = $(foreach v,$(2),$(if $(findstring $(1),$(v)),$(v),))

C_SUFFIX            =.c
OBJ_SUFFIX          =.o
ASSEMBLY_SUFFIX     =.s
LIB_SUFFIX          =.a
OUT_SUFFIX          =.out
OUT_ASSEMBLY_SUFFIX =.out.s
BIN_SUFFIX          =.bin
VERILOG_SUFFIX      =.v
VERILOG0_SUFFIX     =_0.v
VERILOG1_SUFFIX     =_1.v
VERILOG2_SUFFIX     =_2.v
VERILOG3_SUFFIX     =_3.v
HEX_SUFFIX          =.hex
