// Carries one-cycle RAS error events from one clock domain to another with a
// toggle handshake. Events arriving while a transfer is in flight are merged
// (riscv_pkg::ras_merge sets the lost bit) and sent once the handshake ends.
module ras_event_cdc (
  input  logic                  src_clk,
  input  logic                  src_rst,
  input  riscv_pkg::ras_error_t src_event,

  input  logic                  dst_clk,
  input  logic                  dst_rst,
  output riscv_pkg::ras_error_t dst_event
);
  riscv_pkg::ras_error_t hold, pend, pend_next;
  logic req_tgl, ack_tgl, req_sync, ack_sync;

  assign pend_next = riscv_pkg::ras_merge(pend, src_event);

  always_ff @(posedge src_clk) begin
    pend <= pend_next;
    if (req_tgl == ack_sync && pend_next.valid) begin
      hold    <= pend_next;
      req_tgl <= ~req_tgl;
      pend    <= '0;
    end
    if (src_rst) begin
      hold    <= '0;
      pend    <= '0;
      req_tgl <= 1'b0;
    end
  end

  bit_sync sync_ack (.clk(src_clk), .d(ack_tgl), .q(ack_sync));
  bit_sync sync_req (.clk(dst_clk), .d(req_tgl), .q(req_sync));

  always_ff @(posedge dst_clk) begin
    ack_tgl   <= req_sync;
    dst_event <= req_sync != ack_tgl ? hold : '0;
    if (dst_rst) begin
      ack_tgl   <= 1'b0;
      dst_event <= '0;
    end
  end
endmodule
