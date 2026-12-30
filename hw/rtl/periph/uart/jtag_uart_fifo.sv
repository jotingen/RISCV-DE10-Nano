// Byte FIFOs between the SoC console and Quartus' JTAG UART transport
// (alt_jtag_atlantic). The r_*/t_* signals follow that primitive's naming,
// as used by altera_avalon_jtag_uart: r_* carries bytes to the host and t_*
// carries bytes from the host.
//
// Console bytes are dropped when the to-host FIFO is full, for example when
// no terminal is attached, so the JTAG link can never stall the SoC.
module jtag_uart_fifo #(
  parameter int LOG2_DEPTH = 6
) (
  input  logic       clk,
  input  logic       rst,

  input  logic       tx_valid,
  input  logic [7:0] tx_data,
  output logic       rx_valid,
  output logic [7:0] rx_data,
  input  logic       rx_ready,

  input  logic       r_ena,
  output logic       r_val,
  output logic [7:0] r_dat,
  input  logic       t_ena,
  input  logic [7:0] t_dat,
  output logic       t_dav
);
  localparam int DEPTH = 1 << LOG2_DEPTH;

  logic [7:0] to_host [DEPTH], from_host [DEPTH];
  logic [LOG2_DEPTH:0] th_wr, th_rd, fh_wr, fh_rd;
  logic th_full, th_empty, fh_full, fh_empty, th_pop, fh_push;

  assign th_full = (th_wr - th_rd) == (LOG2_DEPTH+1)'(DEPTH);
  assign th_empty = th_wr == th_rd;
  assign fh_full = (fh_wr - fh_rd) == (LOG2_DEPTH+1)'(DEPTH);
  assign fh_empty = fh_wr == fh_rd;
  assign th_pop = r_ena && !th_empty;
  assign fh_push = t_ena && !fh_full;

  assign rx_valid = !fh_empty;
  assign rx_data = from_host[fh_rd[LOG2_DEPTH-1:0]];

  always_ff @(posedge clk) begin
    if (rst) begin
      {th_wr, th_rd, fh_wr, fh_rd} <= '0;
      r_val <= 1'b0;
      t_dav <= 1'b1;
    end else begin
      if (tx_valid && !th_full) begin
        to_host[th_wr[LOG2_DEPTH-1:0]] <= tx_data;
        th_wr <= th_wr + 1'b1;
      end
      r_val <= th_pop;
      if (th_pop) begin
        r_dat <= to_host[th_rd[LOG2_DEPTH-1:0]];
        th_rd <= th_rd + 1'b1;
      end

      if (fh_push) begin
        from_host[fh_wr[LOG2_DEPTH-1:0]] <= t_dat;
        fh_wr <= fh_wr + 1'b1;
      end
      if (rx_valid && rx_ready)
        fh_rd <= fh_rd + 1'b1;
      t_dav <= !fh_full;
    end
  end
endmodule
