
.PHONY: all
all:    build
	make -C programs
	make -C sim/regression

.PHONY: clean
clean: 
	make -C programs clean
	make -C sim/regression clean

.PHONY: build
build: rvfimon fpga

.PHONY: fpga
fpga:
	sbt "runMain fpga.fpga_top" "runMain led.led_top" "runMain keys.keys_top" "runMain uart.uart_top"


.PHONY: rvfimon
rvfimon: 
	mkdir -p target/rvfi; \
	cd submodules/riscv-formal/monitor; \
	./generate.py -irv32imc -c 6 -a -p riscv_rvfimon  > ../../../target/rvfi/riscv_rvfimon.v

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
