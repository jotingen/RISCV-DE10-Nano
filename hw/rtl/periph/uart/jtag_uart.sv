// Console over the board's USB-Blaster: talks to juart-terminal/nios2-terminal
// through Quartus' JTAG UART transport. Outside Quartus synthesis the
// transport is absent and the link behaves as an unattached terminal.
module jtag_uart (
  input  logic       clk,
  input  logic       rst,
  input  logic       tx_valid,
  input  logic [7:0] tx_data,
  output logic       rx_valid,
  output logic [7:0] rx_data,
  input  logic       rx_ready
);
  logic r_ena, r_val, t_ena, t_dav;
  logic [7:0] r_dat, t_dat;

  jtag_uart_fifo fifo (.*);

`ifdef ALTERA_RESERVED_QIS
  alt_jtag_atlantic #(
    .INSTANCE_ID(0),
    .LOG2_RXFIFO_DEPTH(6),
    .LOG2_TXFIFO_DEPTH(6),
    .SLD_AUTO_INSTANCE_INDEX("YES")
  ) atlantic (
    .clk(clk), .rst_n(!rst),
    .r_dat(r_dat), .r_val(r_val), .r_ena(r_ena),
    .t_dat(t_dat), .t_dav(t_dav), .t_ena(t_ena), .t_pause()
  );
`else
  assign {r_ena, t_ena, t_dat} = '0;
  logic unused;
  assign unused = &{1'b0, r_val, r_dat, t_dav};
`endif
endmodule
