# Top-level entry point. Each target wraps the tool flow for one part of the tree:
#   sw/   firmware        dv/   simulation        hw/   RTL and board projects
PYTHON ?= python
BOARD  ?= de10nano
QUARTUS_DIR := hw/boards/$(BOARD)/quartus

.PHONY: all
all: sw test

# The Quartus boot RAM uses a generated MIF. Select the diagnostic explicitly;
# normal builds always restore the SD-boot SPL.
BOOT_ROM ?= spl

.PHONY: sw fpga-rom
sw:
	$(MAKE) -C sw
	$(MAKE) fpga-rom

fpga-rom:
	mkdir -p build/sw
ifeq ($(BOOT_ROM),spl)
	cp sw/uboot/de10nano-spl.32.mif build/sw/boot-rom.32.mif
else ifeq ($(BOOT_ROM),bringup)
	$(MAKE) -C sw/tests/onchip bringup
	$(PYTHON) util/bin_to_mif.py build/sw/bringup/bringup.bin build/sw/boot-rom.32.mif --offset 0x200 --words 16384
else
	$(error BOOT_ROM must be spl or bringup)
endif

.PHONY: uart-echo-sd
uart-echo-sd: sw
	$(PYTHON) util/make_sd_boot_image.py build/sw/tests/ddr3/10_uart_echo.bin build/sw/tests/ddr3/10_uart_echo.img

MKIMAGE ?= mkimage
# Card images also carry the ARM boot script (u-boot.scr) and, when they
# exist, build/fpga.rbf and the HPS preloader + ARM U-Boot from HPS (a raw
# 0xA2 partition dump or a card image such as Terasic's), so the card boots
# the whole board on its own.
HPS ?=
SD_EXTRA = build/hps/u-boot.scr $(wildcard build/fpga.rbf)
SD_HPS = $(if $(strip $(HPS)),--hps "$(HPS)")

.PHONY: hps-script
hps-script:
	mkdir -p build/hps
	sed 's/\r$$//' sw/hps/handoff.cmd > build/hps/u-boot.cmd
	$(MKIMAGE) -A arm -O u-boot -T script -C none -n "RISC-V SoC handoff" -d build/hps/u-boot.cmd build/hps/u-boot.scr

.PHONY: uart-echo-uboot-sd
uart-echo-uboot-sd: sw hps-script
	sed 's/\r$$//' sw/uboot/echo.cmd > build/sw/echo.cmd
	$(MKIMAGE) -A riscv -O u-boot -T script -C none -n "DE10 UART echo" -d build/sw/echo.cmd build/sw/boot.scr
	$(PYTHON) util/make_uboot_sd.py $(SD_HPS) build/sw/uart-echo-uboot.img build/sw/boot.scr build/sw/tests/ddr3/10_uart_echo.bin $(SD_EXTRA)

.PHONY: doom doom-sd doom-sim-image
doom:
	$(MAKE) -C sw/ports/doom

doom-sd: doom hps-script
	$(if $(strip $(WAD)),,$(error Set WAD to a local Doom-compatible IWAD))
	mkdir -p build/sw/doom/doom
	cp "$(WAD)" build/sw/doom/doom/game.wad
	sed 's/\r$$//' sw/ports/doom/boot.cmd > build/sw/doom/boot.cmd
	$(MKIMAGE) -A riscv -O u-boot -T script -C none -n "DE10 Doom" -d build/sw/doom/boot.cmd build/sw/doom/boot.scr
	$(PYTHON) util/make_uboot_sd.py $(SD_HPS) build/sw/doom/doom-sd.img build/sw/doom/boot.scr build/sw/doom/doom.bin build/sw/doom/doom $(SD_EXTRA)

doom-sim-image: doom
	$(if $(strip $(WAD)),,$(error Set WAD to a local Doom-compatible IWAD))
	$(MAKE) -C sw/ports/doom sim-boot
	$(PYTHON) util/make_doom_sim_image.py build/sw/doom/doom.bin "$(WAD)" build/sw/doom/doom-ddr.bin

# Questa/ModelSim SVUnit regression; pass TESTS=dv/soc (etc.) to narrow it.
TESTS ?= dv
.PHONY: test
test:
	$(PYTHON) util/run_svunit.py $(RUN_SVUNIT_ARGS) $(TESTS)

.PHONY: test-peripherals
test-peripherals:
	mkdir -p build/peripherals
	verilator --binary --timing --assert --timescale 1ns/1ps --Mdir build/peripherals \
	  --top-module de10_peripherals_tb hw/rtl/soc/wishbone_pkg.sv \
	  third_party/sv-riscv/rtl/riscv_csr_pkg.svh third_party/sv-riscv/rtl/riscv_pkg.svh hw/rtl/soc/ras/soc_ras_pkg.sv \
	  hw/rtl/soc/mmc_wb.sv \
	  hw/rtl/periph/gpio/debounce.v hw/rtl/periph/gpio/keys.sv hw/rtl/periph/gpio/led.sv \
	  hw/rtl/periph/uart/uart.sv hw/rtl/periph/uart/jtag_uart_fifo.sv dv/periph/de10_peripherals_tb.sv
	./build/peripherals/Vde10_peripherals_tb

.PHONY: rvfimon
rvfimon:
	mkdir -p build/rvfi
	cd third_party/riscv-formal/monitor && \
	  $(PYTHON) generate.py -irv32imc -c 6 -a -p riscv_rvfimon > ../../../build/rvfi/riscv_rvfimon.v

# Full Quartus compile of the selected board project. Set QUARTUS_BIN to the
# Quartus bin64 directory (with a trailing slash) if its tools are not on PATH.
QUARTUS_BIN ?=
.PHONY: fpga fpga-swap-rom fpga-rbf
fpga: fpga-rom
	cd $(QUARTUS_DIR) && $(QUARTUS_BIN)quartus_sh --flow compile DE10Nano -c DE10Nano

# Replace only the boot RAM contents of the last compile (a few minutes instead
# of a full compile), e.g. make fpga-swap-rom BOOT_ROM=bringup.
fpga-swap-rom: fpga-rom
	cd $(QUARTUS_DIR) && $(QUARTUS_BIN)quartus_cdb DE10Nano -c DE10Nano --update_mif
	cd $(QUARTUS_DIR) && $(QUARTUS_BIN)quartus_asm DE10Nano -c DE10Nano

# Compressed FPP raw binary for the DE10-Nano's default MSEL 01010 setting.
# Defaults to the last compile written as build/fpga.rbf; override SOF and RBF,
# e.g. make fpga-rbf SOF=build/bringup.sof RBF=build/bringup.rbf.
SOF ?= $(QUARTUS_DIR)/output/quartus/DE10Nano.sof
RBF ?= build/fpga.rbf
fpga-rbf:
	mkdir -p $(dir $(RBF))
	$(QUARTUS_BIN)quartus_cpf -c -m FPP -o bitstream_compression=on "$(SOF)" "$(RBF)"

.PHONY: clean
clean:
	rm -rf build/sw build/dv build/rvfi build/peripherals
