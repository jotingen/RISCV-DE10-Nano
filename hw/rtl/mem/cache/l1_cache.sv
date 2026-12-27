import wishbone_pkg::*;

// Direct-mapped L1 cache with 16-byte lines held in M10K block RAM.
//
// CPU side: 32-bit pipelined Wishbone. One request is accepted at a time and
// Stall is held while it is serviced; a request presented while the cache is
// busy with a flush or reset walk is captured and serviced afterwards.
// Line side: 128-bit Wishbone line reads and writes to the next level, one
// outstanding at a time; the master holds Stb until Stall drops, then waits for
// Ack. Word w of a line occupies Data[w*32 +: 32].
//
// READ_ONLY=0 (data cache): write-back, write-allocate. A flush writes back
// every dirty line and invalidates the cache.
// READ_ONLY=1 (instruction cache): writes are answered with Err. A flush
// invalidates the cache, so refetches see data written back by the L1D.
// After reset the cache invalidates every line before serving requests.
module l1_cache #(
  parameter int LINES     = 512,
  parameter bit READ_ONLY = 1'b0,
  parameter int ADDR_W    = 26
) (
  input  logic clk,
  input  logic rst,

  input  logic flush_start,
  output logic flush_done,
  input  logic selective,
  input  logic [ADDR_W-1:4] clean_first, clean_last,

  input  logic [$bits(wishbone_pkg::bus_req_t)-1:0] bus_flat_i,
  output logic [$bits(wishbone_pkg::bus_rsp_t)-1:0] bus_flat_o,
  // READ_ONLY caches return the full line alongside a successful word Ack.
  output logic [127:0] read_line_o,

  output logic [$bits(wishbone_pkg::dst_req_t)-1:0] dst_flat_o,
  input  logic [$bits(wishbone_pkg::dst_rsp_t)-1:0] dst_flat_i
);

localparam int IDX_W = $clog2(LINES);
localparam int TAG_W = ADDR_W - IDX_W - 4;

typedef struct packed {
  logic             valid;
  logic             dirty;
  logic [TAG_W-1:0] tag;
} tag_t;

typedef enum logic [2:0] {
  S_IDLE,
  S_LOOKUP,
  S_WB,
  S_FILL,
  S_WALK_RD,
  S_WALK_CHK
} state_t;

wishbone_pkg::bus_req_t bus_i;
wishbone_pkg::bus_rsp_t bus_o;
wishbone_pkg::dst_req_t dst_o;
wishbone_pkg::dst_rsp_t dst_i;
always_comb begin
  bus_i      = bus_flat_i;
  dst_flat_o = dst_o;
  dst_i      = dst_flat_i;
end

function automatic logic [IDX_W-1:0] idx_of(logic [31:0] adr);
  return adr[IDX_W+3:4];
endfunction

function automatic logic [TAG_W-1:0] tag_of(logic [31:0] adr);
  return adr[ADDR_W-1:IDX_W+4];
endfunction

state_t                 state;
logic                   req_valid;
wishbone_pkg::bus_req_t req;
logic                   accept;
logic                   rsp_ack;
logic                   rsp_err;
logic [31:0]            rsp_data;
logic                   rsp_tga;
logic                   rsp_tgd;
logic [3:0]             rsp_tgc;

logic                   walking;
logic                   walk_wb;
logic                   walk_is_flush;
logic [IDX_W-1:0]       walk_idx;
logic [IDX_W-1:0]       walk_end;
logic                   walk_dirty;
logic                   flush_pending;

logic [ADDR_W-5:0]      victim_line;
logic [127:0]           victim_data;
logic                   line_acc;

logic [IDX_W-1:0]       raddr;
tag_t                   tag_q;
logic [127:0]           data_q;
logic                   tag_we;
logic [IDX_W-1:0]       tag_waddr;
tag_t                   tag_wdata;
logic                   data_we;
logic [IDX_W-1:0]       data_waddr;
logic [127:0]           data_wdata;
logic [15:0]            data_be;

logic                   hit;
logic [1:0]             word;
logic [127:0]           fill_line;
logic [127:0]           req_line;
logic [15:0]            req_be;

assign walk_dirty = walk_wb && tag_q.valid && tag_q.dirty &&
                    (!selective || ({tag_q.tag, walk_idx} >= clean_first &&
                                    {tag_q.tag, walk_idx} <= clean_last));

cache_ram #(.DEPTH(LINES), .WIDTH($bits(tag_t))) tag_ram (
  .clk   (clk),
  .raddr (raddr),
  .rdata (tag_q),
  .we    (tag_we),
  .waddr (tag_waddr),
  .wdata (tag_wdata),
  .be    (1'b1)
);

cache_ram #(.DEPTH(LINES), .WIDTH(128), .BYTE_EN(1'b1)) data_ram (
  .clk   (clk),
  .raddr (raddr),
  .rdata (data_q),
  .we    (data_we),
  .waddr (data_waddr),
  .wdata (data_wdata),
  .be    (data_be)
);

assign accept = bus_i.Cyc & bus_i.Stb & ~req_valid;
assign word   = req.Adr[3:2];
assign hit    = tag_q.valid & (tag_q.tag == tag_of(req.Adr));

// Byte enables and data for the request's word within a line.
always_comb begin
  req_be   = 16'(req.Sel) << (4 * word);
  req_line = {4{req.Data}};
  fill_line = dst_i.Data;
  for (int b = 0; b < 16; b++)
    if (req.We & req_be[b]) fill_line[b*8 +: 8] = req_line[b*8 +: 8];
end

always_comb begin
  if (state == S_IDLE)
    raddr = req_valid ? idx_of(req.Adr) : idx_of(bus_i.Adr);
  else if (walking)
    raddr = walk_idx;
  else
    raddr = idx_of(req.Adr);
end

// Line-side master.
always_comb begin
  dst_o      = '0;
  dst_o.Sel  = 4'hF;
  if (state == S_WB) begin
    dst_o.Cyc  = 1'b1;
    dst_o.Stb  = ~line_acc;
    dst_o.We   = 1'b1;
    dst_o.Adr  = 32'({victim_line, 4'd0});
    dst_o.Data = victim_data;
    dst_o.Tga  = walking && selective; // L2 must not allocate on a clean miss.
  end
  if (state == S_FILL) begin
    dst_o.Cyc  = 1'b1;
    dst_o.Stb  = ~line_acc;
    dst_o.Adr  = 32'({req.Adr[ADDR_W-1:4], 4'd0});
  end
end

// RAM write ports.
always_comb begin
  tag_we     = 1'b0;
  tag_waddr  = idx_of(req.Adr);
  tag_wdata  = '0;
  data_we    = 1'b0;
  data_waddr = idx_of(req.Adr);
  data_wdata = req_line;
  data_be    = req_be;

  case (state)
    S_LOOKUP:
      if (!READ_ONLY && req.We && hit) begin
        tag_we    = 1'b1;
        tag_wdata = '{valid: 1'b1, dirty: 1'b1, tag: tag_of(req.Adr)};
        data_we   = 1'b1;
      end
    S_FILL:
      if (dst_i.Ack) begin
        tag_we     = 1'b1;
        tag_wdata  = '{valid: 1'b1, dirty: req.We, tag: tag_of(req.Adr)};
        data_we    = 1'b1;
        data_wdata = fill_line;
        data_be    = '1;
      end
    S_WALK_CHK:
      if (!(selective && walk_is_flush) && !walk_dirty) begin
        tag_we    = 1'b1;
        tag_waddr = walk_idx;
      end
    S_WB:
      if (walking && dst_i.Ack) begin
        tag_we    = 1'b1;
        tag_waddr = walk_idx;
        if (selective)
          tag_wdata = '{valid:1'b1, dirty:1'b0, tag:victim_line[ADDR_W-5:IDX_W]};
      end
    default: ;
  endcase
end

always_ff @(posedge clk) begin
  rsp_ack    <= 1'b0;
  rsp_err    <= 1'b0;
  flush_done <= 1'b0;

  if (accept) begin
    req       <= bus_i;
    req_valid <= 1'b1;
  end

  if (flush_start)
    flush_pending <= 1'b1;

  case (state)
    S_IDLE:
      if (flush_pending) begin
        flush_pending <= 1'b0;
        walking       <= 1'b1;
        walk_wb       <= !READ_ONLY;
        walk_is_flush <= 1'b1;
        walk_idx      <= selective ? IDX_W'(clean_first) : '0;
        walk_end      <= !selective ? '1 :
                         clean_last - clean_first >= (ADDR_W-4)'(LINES-1) ?
                         IDX_W'(clean_first) - 1'b1 : IDX_W'(clean_last);
        state         <= S_WALK_RD;
      end else if (req_valid || accept) state <= S_LOOKUP;

    S_LOOKUP: begin
      rsp_tga <= req.Tga;
      rsp_tgd <= req.Tgd;
      rsp_tgc <= req.Tgc;
      if (READ_ONLY && req.We) begin
        rsp_err  <= 1'b1;
        rsp_data <= '0;
        req_valid  <= 1'b0;
        state      <= S_IDLE;
      end else if (hit) begin
        rsp_ack  <= 1'b1;
        rsp_data <= data_q[word*32 +: 32];
        if (READ_ONLY) read_line_o <= data_q;
        req_valid  <= 1'b0;
        state      <= S_IDLE;
      end else begin
        victim_line <= {tag_q.tag, idx_of(req.Adr)};
        victim_data <= data_q;
        state       <= (tag_q.valid && tag_q.dirty) ? S_WB : S_FILL;
      end
    end

    S_WB: begin
      if (dst_o.Stb && !dst_i.Stall)
        line_acc <= 1'b1;
      if (dst_i.Ack) begin
        line_acc <= 1'b0;
        state    <= walking ? S_WALK_RD : S_FILL;
        if (walking) begin
          walk_idx <= walk_idx + 1'b1;
          if (walk_idx == walk_end) begin
            walking    <= 1'b0;
            flush_done <= walk_is_flush;
            state      <= S_IDLE;
          end
        end
      end
    end

    S_FILL: begin
      if (dst_o.Stb && !dst_i.Stall)
        line_acc <= 1'b1;
      if (dst_i.Ack) begin
        line_acc   <= 1'b0;
        rsp_ack  <= 1'b1;
        rsp_data <= fill_line[word*32 +: 32];
        if (READ_ONLY) read_line_o <= fill_line;
        req_valid  <= 1'b0;
        state      <= S_IDLE;
      end
    end

    S_WALK_RD:
      state <= S_WALK_CHK;

    S_WALK_CHK:
      if (walk_dirty) begin
        victim_line <= {tag_q.tag, walk_idx};
        victim_data <= data_q;
        state       <= S_WB;
      end else begin
        walk_idx <= walk_idx + 1'b1;
        state    <= S_WALK_RD;
        if (walk_idx == walk_end) begin
          walking    <= 1'b0;
          flush_done <= walk_is_flush;
          state      <= S_IDLE;
        end
      end

    default:
      state <= S_IDLE;
  endcase

  if (rst) begin
    state         <= S_WALK_RD;
    walking       <= 1'b1;
    walk_wb       <= 1'b0;
    walk_is_flush <= 1'b0;
    walk_idx      <= '0;
    walk_end      <= '1;
    flush_pending <= 1'b0;
    req_valid     <= 1'b0;
    line_acc      <= 1'b0;
    rsp_ack     <= 1'b0;
    rsp_err     <= 1'b0;
    flush_done    <= 1'b0;
  end
end

always_comb begin
  bus_flat_o  = bus_o;
end

always_comb begin
  bus_o       = '0;
  bus_o.Stall = req_valid;
  bus_o.Ack   = rsp_ack;
  bus_o.Err   = rsp_err;
  bus_o.Data  = rsp_data;
  bus_o.Tga   = rsp_tga;
  bus_o.Tgd   = rsp_tgd;
  bus_o.Tgc   = rsp_tgc;
end

endmodule
