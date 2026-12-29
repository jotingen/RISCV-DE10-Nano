import wishbone_pkg::*;

// Unified L2 in front of a 128-bit line memory port, fed by the core's L1
// line ports (the L1I and L1D live inside sv-riscv's riscv_top):
//
//   core L1I line port --\
//                         +-> unified L2 -> mem (DDR3 interface)
//   core L1D line port --/
//
// The L2 holds L2_SETS * L2_WAYS 16-byte lines. Maintenance runs the core's
// L1 operation first, then the L2:
// - flush_start: the core writes back and invalidates its L1D, then
//   invalidates its L1I; the L2 then writes its dirty lines back to memory.
//   flush_done pulses when both finish.
// - clean_start: the core writes back its dirty L1D lines in the inclusive
//   line range and keeps them valid; the L2 then does the same. The requester
//   holds both bounds stable until clean_done.
module cache_hier #(
  parameter int L2_SETS   = 4096,
  parameter int L2_WAYS   = 4,
  parameter int ADDR_W    = 26
) (
  input  logic clk,
  input  logic rst,

  input  logic flush_start,
  output logic flush_done,
  input  logic clean_start,
  input  logic [ADDR_W-1:4] clean_first, clean_last,
  output logic clean_done,

  // Core L1 maintenance (riscv_top cache_flush_* / cache_clean_*)
  output logic l1_flush_start,
  input  logic l1_flush_done,
  output logic l1_clean_start,
  input  logic l1_clean_done,

  // Core L1 line ports
  input  logic [$bits(wishbone_pkg::dst_req_t)-1:0] line_inst_flat_i,
  output logic [$bits(wishbone_pkg::dst_rsp_t)-1:0] line_inst_flat_o,
  input  logic [$bits(wishbone_pkg::dst_req_t)-1:0] line_data_flat_i,
  output logic [$bits(wishbone_pkg::dst_rsp_t)-1:0] line_data_flat_o,

  output logic [$bits(wishbone_pkg::dst_req_t)-1:0] mem_flat_o,
  input  logic [$bits(wishbone_pkg::dst_rsp_t)-1:0] mem_flat_i
);

logic [1:0][$bits(wishbone_pkg::dst_req_t)-1:0] l1_l2_req;
logic [1:0][$bits(wishbone_pkg::dst_rsp_t)-1:0] l2_l1_rsp;

assign l1_l2_req[0]     = line_inst_flat_i;
assign l1_l2_req[1]     = line_data_flat_i;
assign line_inst_flat_o = l2_l1_rsp[0];
assign line_data_flat_o = l2_l1_rsp[1];

logic l2_flush_start, l2_flush_done;

typedef enum logic [1:0] {F_IDLE, F_L1, F_L2} flush_state_t;
flush_state_t flush_state;
logic selective, flush_pending, clean_pending;

always_ff @(posedge clk) begin
  l1_flush_start <= 1'b0;
  l1_clean_start <= 1'b0;
  l2_flush_start <= 1'b0;
  flush_done     <= 1'b0;
  clean_done     <= 1'b0;
  if (flush_start) flush_pending <= 1'b1;
  if (clean_start) clean_pending <= 1'b1;
  case (flush_state)
    F_IDLE:
      if (flush_pending || clean_pending) begin
        selective <= !flush_pending;
        if (flush_pending) begin
          flush_pending  <= 1'b0;
          l1_flush_start <= 1'b1;
        end else begin
          clean_pending  <= 1'b0;
          l1_clean_start <= 1'b1;
        end
        flush_state <= F_L1;
      end
    F_L1:
      if (selective ? l1_clean_done : l1_flush_done) begin
        l2_flush_start <= 1'b1;
        flush_state    <= F_L2;
      end
    F_L2:
      if (l2_flush_done) begin
        flush_done  <= !selective;
        clean_done  <= selective;
        flush_state <= F_IDLE;
      end
    default: flush_state <= F_IDLE;
  endcase
  if (rst) begin
    flush_state    <= F_IDLE;
    l1_flush_start <= 1'b0;
    l1_clean_start <= 1'b0;
    l2_flush_start <= 1'b0;
    flush_done     <= 1'b0;
    clean_done     <= 1'b0;
    selective      <= 1'b0;
    flush_pending  <= 1'b0;
    clean_pending  <= 1'b0;
  end
end

l2_cache #(.SETS(L2_SETS), .WAYS(L2_WAYS), .ADDR_W(ADDR_W)) l2 (
  .clk         (clk),
  .rst         (rst),
  .flush_start (l2_flush_start),
  .flush_done  (l2_flush_done),
  .selective   (selective),
  .clean_first (clean_first),
  .clean_last  (clean_last),
  .port_flat_i (l1_l2_req),
  .port_flat_o (l2_l1_rsp),
  .mem_flat_o  (mem_flat_o),
  .mem_flat_i  (mem_flat_i)
);

endmodule
