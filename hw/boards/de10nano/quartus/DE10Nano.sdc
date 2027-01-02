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

# W5500 SPI (mode 0) is a divided clock: de10_pio_spi.sv changes SCK, MOSI and
# CS_N on 50 MHz edges with at least one 40 ns SCK half-period between a
# MOSI/CS_N change and the SCK edge that uses it (Linux runs 60 ns half-periods).
# W5500 datasheet v1.1.0: TDS/TDH >= 3 ns, TCSS/TCSH >= 5 ns, TCS >= 30 ns,
# TOV <= 5 ns.
# - SCK out + TOV + MISO in = 15 + 5 + 10 = 30 ns of the 40 ns half-period,
#   leaving 10 ns for the module and wires (30 ns at the Linux SPI rate).
# - MOSI and CS_N only need bounded skew against SCK: 20 ns leaves at least
#   20 ns of setup (40 - 20) and 25 ns of hold (40 - 15) at the FPGA pins.
set_max_delay -from [get_clocks FPGA_CLK2_50] -to [get_ports W5500_SCK] 15.0
set_max_delay -from [get_clocks FPGA_CLK2_50] -to [get_ports {W5500_MOSI W5500_CS_N}] 20.0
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

