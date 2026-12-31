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
# HDMI video leaves registers on the 25 MHz pixel enable with a forwarded
# clock whose rising edge sits mid-pixel (20 ns margin); I2C is 100 kHz.
set_false_path -to [get_ports {HDMI_TX_CLK HDMI_TX_DE HDMI_TX_HS HDMI_TX_VS HDMI_TX_D[*] HDMI_I2C_SCL HDMI_I2C_SDA}]
set_false_path -from [get_ports {HDMI_TX_INT HDMI_I2C_SDA}]

# SPI uses the 50 MHz logic clock and samples MISO on the selected SCK edge.
# Minimum half period is 40 ns; reserve at least 20 ns for the module and wires.
set_max_delay -from [get_clocks FPGA_CLK2_50] -to [get_ports {W5500_SCK W5500_MOSI W5500_CS_N}] 10.0
set_max_delay -from [get_ports W5500_MISO] -to [get_clocks FPGA_CLK2_50] 10.0
set_false_path -from [get_ports W5500_INT_N]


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

