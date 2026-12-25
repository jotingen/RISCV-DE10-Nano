
.PHONY: all
all:    build
	make -C programs
	make -C sim/regression

.PHONY: clean
clean: 
	make -C programs clean
	make -C sim/regression clean

.PHONY: build
build: rvfimon

.PHONY: test-peripherals
test-peripherals:
	mkdir -p target/peripherals
	verilator --binary --timing --assert --timescale 1ns/1ps --Mdir target/peripherals \
	  --top-module de10_peripherals_tb src/main/sv/wishbone/wishbone_pkg.sv \
	  submodules/sv-riscv/include/riscv_csr_pkg.svh submodules/sv-riscv/include/riscv_pkg.svh src/main/sv/ras/soc_ras_pkg.sv \
	  src/main/sv/mmc/mmc_wb.sv \
	  src/main/sv/de10nano/debounce.v src/main/sv/de10nano/keys.sv src/main/sv/de10nano/led.sv \
	  src/main/sv/uart/uart.sv src/test/sv/de10_peripherals_tb.sv
	./target/peripherals/Vde10_peripherals_tb

.PHONY: rvfimon
rvfimon: 
	mkdir -p target/rvfi; \
	cd submodules/riscv-formal/monitor; \
	python generate.py -irv32imc -c 6 -a -p riscv_rvfimon  > ../../../target/rvfi/riscv_rvfimon.v

#.PHONY: all
#all: 
#	powershell "echo $$null >> programs\Makefile"
#	powershell "cd programs\; make"
#	powershell "echo $$null >> simulation\modelsim\Makefile"
#	powershell "cd simulation\modelsim\; make"
#
#.PHONY: clean
#clean: 
#	powershell "echo $$null >> programs\Makefile"
#	powershell "cd programs\; make clean"
#	powershell "echo $$null >> simulation\modelsim\Makefile"
#	powershell "cd simulation\modelsim\; make clean"
