# Top-level entry point. Each target wraps the tool flow for one part of the tree:
#   sw/   firmware        dv/   simulation        hw/   RTL and board projects
PYTHON ?= python
BOARD  ?= de10nano
QUARTUS_DIR := hw/boards/$(BOARD)/quartus

.PHONY: all
all: sw test

.PHONY: sw
sw:
	$(MAKE) -C sw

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
fpga:
	cd $(QUARTUS_DIR) && quartus_sh --flow compile DE10Nano -c DE10Nano

.PHONY: clean
clean:
	rm -rf build/sw build/dv build/rvfi build/peripherals
