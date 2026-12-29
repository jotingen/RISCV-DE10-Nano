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
.PHONY: uart-echo-uboot-sd
uart-echo-uboot-sd: sw
	sed 's/\r$$//' sw/uboot/echo.cmd > build/sw/echo.cmd
	$(MKIMAGE) -A riscv -O u-boot -T script -C none -n "DE10 UART echo" -d build/sw/echo.cmd build/sw/boot.scr
	$(PYTHON) util/make_uboot_sd.py build/sw/uart-echo-uboot.img build/sw/boot.scr build/sw/tests/ddr3/10_uart_echo.bin

.PHONY: doom doom-sd doom-sim-image
doom:
	$(MAKE) -C sw/ports/doom

doom-sd: doom
	$(if $(strip $(WAD)),,$(error Set WAD to a local Doom-compatible IWAD))
	mkdir -p build/sw/doom/doom
	cp "$(WAD)" build/sw/doom/doom/game.wad
	sed 's/\r$$//' sw/ports/doom/boot.cmd > build/sw/doom/boot.cmd
	$(MKIMAGE) -A riscv -O u-boot -T script -C none -n "DE10 Doom" -d build/sw/doom/boot.cmd build/sw/doom/boot.scr
	$(PYTHON) util/make_uboot_sd.py build/sw/doom/doom-sd.img build/sw/doom/boot.scr build/sw/doom/doom.bin build/sw/doom/doom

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
	  hw/rtl/periph/uart/uart.sv dv/periph/de10_peripherals_tb.sv
	./build/peripherals/Vde10_peripherals_tb

.PHONY: rvfimon
rvfimon:
	mkdir -p build/rvfi
	cd third_party/riscv-formal/monitor && \
	  $(PYTHON) generate.py -irv32imc -c 6 -a -p riscv_rvfimon > ../../../build/rvfi/riscv_rvfimon.v

# Full Quartus compile of the selected board project.
.PHONY: fpga
fpga: fpga-rom
	cd $(QUARTUS_DIR) && quartus_sh --flow compile DE10Nano -c DE10Nano

.PHONY: clean
clean:
	rm -rf build/sw build/dv build/rvfi build/peripherals
