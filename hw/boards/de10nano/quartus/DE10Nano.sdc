#**************************************************************
# This .sdc file is created by Terasic Tool.
# Users are recommended to modify this file to match users logic.
#**************************************************************

#**************************************************************
# Create Clock
#**************************************************************
#Stressing
create_clock -period "50.0 MHz" [get_ports FPGA_CLK1_50]
create_clock -period "50.0 MHz" [get_ports FPGA_CLK2_50]
create_clock -period "50.0 MHz" [get_ports FPGA_CLK3_50]
#Original
#create_clock -period "50.0 MHz" [get_ports FPGA_CLK1_50]
#create_clock -period "50.0 MHz" [get_ports FPGA_CLK2_50]
#create_clock -period "50.0 MHz" [get_ports FPGA_CLK3_50]

# for enhancing USB BlasterII to be reliable, 25MHz
create_clock -name {altera_reserved_tck} -period 40 {altera_reserved_tck}
set_input_delay -clock altera_reserved_tck -clock_fall 3 [get_ports altera_reserved_tdi]
set_input_delay -clock altera_reserved_tck -clock_fall 3 [get_ports altera_reserved_tms]
set_output_delay -clock altera_reserved_tck 3 [get_ports altera_reserved_tdo]

#**************************************************************
# Create Generated Clock
#**************************************************************
derive_pll_clocks



#**************************************************************
# Set Clock Latency
#**************************************************************



#**************************************************************
# Set Clock Uncertainty
#**************************************************************
derive_clock_uncertainty



#**************************************************************
# Set Input Delay
#**************************************************************



#**************************************************************
# Set Output Delay
#**************************************************************



#**************************************************************
# Set Clock Groups
#**************************************************************
# Core (core_pll), peripheral (FPGA_CLK2_50) and DDR3/HPS bridge (FPGA_CLK1_50
# and the Qsys PLL) domains only meet through synchronizers, async FIFOs
# (wb_cdc, ddr3 dcfifo) and reset synchronizers.
set_clock_groups -asynchronous \
  -group [get_clocks {*core_pll*}] \
  -group [get_clocks {FPGA_CLK2_50}] \
  -group [get_clocks {FPGA_CLK1_50 u0|pll|*}]



#**************************************************************
# Set False Path
#**************************************************************



#**************************************************************
# Set Multicycle Path
#**************************************************************



#**************************************************************
# Set Maximum Delay
#**************************************************************



#**************************************************************
# Set Minimum Delay
#**************************************************************



#**************************************************************
# Set Input Transition
#**************************************************************



#**************************************************************
# Set Load
#**************************************************************




# DDR3 error toggles are synchronized into clk (ddr3.sv err_sync1..3)
set_false_path -to [get_registers {*ddr3|err_sync1[*]}]

