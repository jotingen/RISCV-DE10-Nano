import wishbone_pkg::*;

// Cache hierarchy in front of a 128-bit line memory port:
//
//   bus_inst -> L1I (read-only) --\
//                                  +-> unified L2 -> mem (DDR3 interface)
//   bus_data -> L1D (write-back) -/
//
// L1 sizes are in 16-byte lines; the L2 holds L2_SETS * L2_WAYS lines.
// flush_start writes back the L1D into the L2, then invalidates the L1I (so
// instruction fetches see code written through the data bus), then writes the
// L2's dirty lines back to memory; flush_done pulses when all three finish.
module cache_hier #(
  parameter int L1I_LINES = 512,
  parameter int L1D_LINES = 512,
  parameter int L2_SETS   = 4096,
  parameter int L2_WAYS   = 4,
  parameter int ADDR_W    = 26
) (
  input  logic clk,
  input  logic rst,

  input  logic flush_start,
  output logic flush_done,

  input  logic [$bits(wishbone_pkg::bus_req_t)-1:0] bus_inst_flat_i,
  output logic [$bits(wishbone_pkg::bus_rsp_t)-1:0] bus_inst_flat_o,

  input  logic [$bits(wishbone_pkg::bus_req_t)-1:0] bus_data_flat_i,
  output logic [$bits(wishbone_pkg::bus_rsp_t)-1:0] bus_data_flat_o,

  output logic [$bits(wishbone_pkg::dst_req_t)-1:0] mem_flat_o,
  input  logic [$bits(wishbone_pkg::dst_rsp_t)-1:0] mem_flat_i
);

logic [1:0][$bits(wishbone_pkg::dst_req_t)-1:0] l1_l2_req;
logic [1:0][$bits(wishbone_pkg::dst_rsp_t)-1:0] l2_l1_rsp;

logic l1i_flush_start, l1i_flush_done;
logic l1d_flush_start, l1d_flush_done;
logic l2_flush_start,  l2_flush_done;

typedef enum logic [1:0] {F_IDLE, F_L1D, F_L1I, F_L2} flush_state_t;
flush_state_t flush_state;

always_ff @(posedge clk) begin
  l1d_flush_start <= 1'b0;
  l1i_flush_start <= 1'b0;
  l2_flush_start  <= 1'b0;
  flush_done      <= 1'b0;
  case (flush_state)
    F_IDLE:
      if (flush_start) begin
        l1d_flush_start <= 1'b1;
        flush_state     <= F_L1D;
      end
    F_L1D:
      if (l1d_flush_done) begin
        l1i_flush_start <= 1'b1;
        flush_state     <= F_L1I;
      end
    F_L1I:
      if (l1i_flush_done) begin
        l2_flush_start <= 1'b1;
        flush_state    <= F_L2;
      end
    F_L2:
      if (l2_flush_done) begin
        flush_done  <= 1'b1;
        flush_state <= F_IDLE;
      end
  endcase
  if (rst) begin
    flush_state <= F_IDLE;
    flush_done  <= 1'b0;
  end
end

l1_cache #(.LINES(L1I_LINES), .READ_ONLY(1'b1), .ADDR_W(ADDR_W)) l1i (
  .clk         (clk),
  .rst         (rst),
  .flush_start (l1i_flush_start),
  .flush_done  (l1i_flush_done),
  .bus_flat_i  (bus_inst_flat_i),
  .bus_flat_o  (bus_inst_flat_o),
  .dst_flat_o  (l1_l2_req[0]),
  .dst_flat_i  (l2_l1_rsp[0])
);

l1_cache #(.LINES(L1D_LINES), .READ_ONLY(1'b0), .ADDR_W(ADDR_W)) l1d (
  .clk         (clk),
  .rst         (rst),
  .flush_start (l1d_flush_start),
  .flush_done  (l1d_flush_done),
  .bus_flat_i  (bus_data_flat_i),
  .bus_flat_o  (bus_data_flat_o),
  .dst_flat_o  (l1_l2_req[1]),
  .dst_flat_i  (l2_l1_rsp[1])
);

l2_cache #(.SETS(L2_SETS), .WAYS(L2_WAYS), .ADDR_W(ADDR_W)) l2 (
  .clk         (clk),
  .rst         (rst),
  .flush_start (l2_flush_start),
  .flush_done  (l2_flush_done),
  .port_flat_i (l1_l2_req),
  .port_flat_o (l2_l1_rsp),
  .mem_flat_o  (mem_flat_o),
  .mem_flat_i  (mem_flat_i)
);

endmodule
