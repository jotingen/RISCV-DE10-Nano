// Carries a free-running tick (one per src_clk cycle) into dst_clk so a
// counter in dst_clk advances at the src_clk rate on average. A 3-bit gray
// count crosses the boundary; dst emits one tick per cycle while it owes
// ticks. dst_clk must be at least as fast as src_clk or ticks pile up.
module tick_cdc (
  input  logic src_clk,
  input  logic src_rst,
  input  logic dst_clk,
  input  logic dst_rst,
  output logic dst_tick
);
  logic [2:0] src_bin, src_gray, dst_gray, dst_bin, dst_prev;
  logic [3:0] owed, owed_next;

  always_ff @(posedge src_clk) begin
    src_bin  <= src_bin + 3'd1;
    src_gray <= (src_bin >> 1) ^ src_bin;
    if (src_rst) begin
      src_bin  <= '0;
      src_gray <= '0;
    end
  end

  bit_sync #(.WIDTH(3)) sync_gray (.clk(dst_clk), .d(src_gray), .q(dst_gray));

  always_comb begin
    dst_bin[2] = dst_gray[2];
    dst_bin[1] = dst_bin[2] ^ dst_gray[1];
    dst_bin[0] = dst_bin[1] ^ dst_gray[0];
    owed_next  = owed + 4'(3'(dst_bin - dst_prev)) - 4'(owed != 0);
  end

  assign dst_tick = owed != 0;

  always_ff @(posedge dst_clk) begin
    dst_prev <= dst_bin;
    owed     <= owed_next;
    if (dst_rst) begin
      dst_prev <= dst_bin;
      owed     <= '0;
    end
  end

`ifdef SIM
  always_ff @(posedge dst_clk)
    if (!dst_rst && owed > 4'd6)
      $error("tick_cdc: destination clock slower than source, mtime is falling behind");
`endif
endmodule
