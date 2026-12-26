import wishbone_pkg::*;

// Unified, set-associative, write-back L2 cache with 16-byte lines held in
// M10K block RAM, shared by the L1 instruction and data caches.
//
// Two 128-bit line ports (0: instruction, 1: data) are arbitrated round-robin
// and serviced one request at a time; Stall is held on a port until its
// request is accepted. Line writes always replace a whole line (Sel ignored),
// so a write miss allocates without reading memory. Replacement uses one MRU
// bit per way (bit-PLRU). Misses and evictions go to the memory line port.
// A flush writes back every dirty line and leaves it valid and clean. After
// reset every line is invalidated before requests are serviced.
module l2_cache #(
  parameter int SETS   = 1024,
  parameter int WAYS   = 4,
  parameter int ADDR_W = 26
) (
  input  logic clk,
  input  logic rst,

  input  logic flush_start,
  output logic flush_done,
  input  logic selective,
  input  logic [ADDR_W-1:4] clean_first, clean_last,

  input  logic [1:0][$bits(wishbone_pkg::dst_req_t)-1:0] port_flat_i,
  output logic [1:0][$bits(wishbone_pkg::dst_rsp_t)-1:0] port_flat_o,

  output logic [$bits(wishbone_pkg::dst_req_t)-1:0] mem_flat_o,
  input  logic [$bits(wishbone_pkg::dst_rsp_t)-1:0] mem_flat_i
);

localparam int SET_W = $clog2(SETS);
localparam int WAY_W = WAYS > 1 ? $clog2(WAYS) : 1;
localparam int TAG_W = ADDR_W - SET_W - 4;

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

wishbone_pkg::dst_req_t port_i [2];
wishbone_pkg::dst_rsp_t port_o [2];
wishbone_pkg::dst_req_t mem_o;
wishbone_pkg::dst_rsp_t mem_i;
always_comb begin
  for (int p = 0; p < 2; p++) begin
    port_i[p]      = port_flat_i[p];
    port_flat_o[p] = port_o[p];
  end
  mem_flat_o = mem_o;
  mem_i      = mem_flat_i;
end

function automatic logic [SET_W-1:0] set_of(logic [31:0] adr);
  return adr[SET_W+3:4];
endfunction

function automatic logic [TAG_W-1:0] tag_of(logic [31:0] adr);
  return adr[ADDR_W-1:SET_W+4];
endfunction

function automatic logic [WAYS-1:0] mru_update(logic [WAYS-1:0] mru, logic [WAY_W-1:0] way);
  logic [WAYS-1:0] next;
  next = mru | (WAYS'(1) << way);
  return (&next) ? (WAYS'(1) << way) : next;
endfunction

state_t                 state;
logic                   req_valid;
logic                   req_port;
wishbone_pkg::dst_req_t req;
logic                   rr_last;
logic [1:0]             accept;

logic                   walking;
logic                   walk_is_flush;
logic [SET_W-1:0]       walk_set;
logic [SET_W-1:0]       walk_end;
logic                   walk_dirty;
logic [WAY_W-1:0]       walk_way;
logic                   flush_pending;

logic [WAY_W-1:0]       victim_way;
logic [ADDR_W-5:0]      victim_line;
logic [127:0]           victim_data;
logic                   line_acc;

logic                   rsp_ack;
logic [127:0]           rsp_data;
logic                   rsp_tga;
logic                   rsp_tgd;
logic [3:0]             rsp_tgc;

logic [SET_W-1:0]       raddr;
tag_t   [WAYS-1:0]      tag_q;
logic   [WAYS-1:0][127:0] data_q;
logic   [WAYS-1:0]      mru_q;
logic   [WAYS-1:0]      tag_we;
logic   [SET_W-1:0]     waddr;
tag_t                   tag_wdata;
logic   [WAYS-1:0]      data_we;
logic   [127:0]         data_wdata;
logic                   mru_we;
logic   [WAYS-1:0]      mru_wdata;

logic   [WAYS-1:0]      hit_vec;
logic                   hit;
logic   [WAY_W-1:0]     hit_way;
logic   [WAY_W-1:0]     lookup_victim;
logic                   lookup_victim_dirty;

genvar gw;
generate
for (gw = 0; gw < WAYS; gw = gw + 1) begin : g_way
  cache_ram #(.DEPTH(SETS), .WIDTH($bits(tag_t))) tag_ram (
    .clk   (clk),
    .raddr (raddr),
    .rdata (tag_q[gw]),
    .we    (tag_we[gw]),
    .waddr (waddr),
    .wdata (tag_wdata),
    .be    (1'b1)
  );

  cache_ram #(.DEPTH(SETS), .WIDTH(128)) data_ram (
    .clk   (clk),
    .raddr (raddr),
    .rdata (data_q[gw]),
    .we    (data_we[gw]),
    .waddr (waddr),
    .wdata (data_wdata),
    .be    (1'b1)
  );
end
endgenerate

cache_ram #(.DEPTH(SETS), .WIDTH(WAYS)) mru_ram (
  .clk   (clk),
  .raddr (raddr),
  .rdata (mru_q),
  .we    (mru_we),
  .waddr (waddr),
  .wdata (mru_wdata),
  .be    (1'b1)
);

// Round-robin arbitration: a port is granted only while no request is held.
always_comb begin
  logic [1:0] stb;
  for (int p = 0; p < 2; p++)
    stb[p] = port_i[p].Cyc & port_i[p].Stb;
  accept = '0;
  if (!req_valid) begin
    if (stb[0] && (!stb[1] || rr_last))
      accept[0] = 1'b1;
    else if (stb[1])
      accept[1] = 1'b1;
  end
end

always_comb begin
  for (int p = 0; p < 2; p++) begin
    port_o[p]       = '0;
    port_o[p].Stall = ~accept[p];
    port_o[p].Ack   = rsp_ack & (req_port == 1'(p));
    port_o[p].Data  = rsp_data;
    port_o[p].Tga   = rsp_tga;
    port_o[p].Tgd   = rsp_tgd;
    port_o[p].Tgc   = rsp_tgc;
  end
end

always_comb begin
  if (state == S_IDLE)
    raddr = req_valid ? set_of(req.Adr) : set_of(accept[1] ? port_i[1].Adr : port_i[0].Adr);
  else if (walking)
    raddr = walk_set;
  else
    raddr = set_of(req.Adr);
end

always_comb begin
  hit_vec = '0;
  hit_way = '0;
  for (int w = 0; w < WAYS; w++)
    hit_vec[w] = tag_q[w].valid & (tag_q[w].tag == tag_of(req.Adr));
  for (int w = WAYS-1; w >= 0; w--)
    if (hit_vec[w]) hit_way = WAY_W'(w);
  hit = |hit_vec;

  // Victim: the first invalid way, otherwise the first way not recently used.
  lookup_victim = '0;
  for (int w = WAYS-1; w >= 0; w--)
    if (!mru_q[w]) lookup_victim = WAY_W'(w);
  for (int w = WAYS-1; w >= 0; w--)
    if (!tag_q[w].valid) lookup_victim = WAY_W'(w);
  lookup_victim_dirty = tag_q[lookup_victim].valid & tag_q[lookup_victim].dirty;
end

assign walk_dirty = walk_is_flush && tag_q[walk_way].valid && tag_q[walk_way].dirty &&
                    (!selective || ({tag_q[walk_way].tag, walk_set} >= clean_first &&
                                    {tag_q[walk_way].tag, walk_set} <= clean_last));

// Memory-side master.
always_comb begin
  mem_o     = '0;
  mem_o.Sel = 4'hF;
  if (state == S_WB) begin
    mem_o.Cyc  = 1'b1;
    mem_o.Stb  = ~line_acc;
    mem_o.We   = 1'b1;
    mem_o.Adr  = 32'({victim_line, 4'd0});
    mem_o.Data = victim_data;
  end
  if (state == S_FILL) begin
    mem_o.Cyc = 1'b1;
    mem_o.Stb = ~line_acc;
    mem_o.Adr = 32'({req.Adr[ADDR_W-1:4], 4'd0});
  end
end

// RAM write ports.
always_comb begin
  tag_we     = '0;
  data_we    = '0;
  mru_we     = 1'b0;
  waddr      = set_of(req.Adr);
  tag_wdata  = '{valid: 1'b1, dirty: 1'b1, tag: tag_of(req.Adr)};
  data_wdata = req.Data;
  mru_wdata  = mru_update(mru_q, hit ? hit_way : lookup_victim);

  case (state)
    S_LOOKUP:
      if (hit) begin
        mru_we = !req.Tga;
        if (req.We) begin
          tag_we[hit_way]  = 1'b1;
          data_we[hit_way] = 1'b1;
        end
      end else if (req.We && !req.Tga && !lookup_victim_dirty) begin
        mru_we                 = 1'b1;
        tag_we[lookup_victim]  = 1'b1;
        data_we[lookup_victim] = 1'b1;
      end
    S_WB:
      if (mem_i.Ack) begin
        if (walking) begin
          waddr             = walk_set;
          tag_wdata         = '{valid: 1'b1, dirty: 1'b0, tag: victim_line[ADDR_W-5:SET_W]};
          tag_we[walk_way]  = 1'b1;
        end else if (req.We && !req.Tga) begin
          mru_we              = 1'b1;
          mru_wdata           = mru_update(mru_q, victim_way);
          tag_we[victim_way]  = 1'b1;
          data_we[victim_way] = 1'b1;
        end
      end
    S_FILL:
      if (mem_i.Ack) begin
        mru_we              = 1'b1;
        mru_wdata           = mru_update(mru_q, victim_way);
        tag_wdata.dirty     = 1'b0;
        tag_we[victim_way]  = 1'b1;
        data_we[victim_way] = 1'b1;
        data_wdata          = mem_i.Data;
      end
    S_WALK_CHK:
      if (!walk_is_flush) begin
        waddr     = walk_set;
        tag_wdata = '0;
        tag_we    = '1;
        mru_we    = 1'b1;
        mru_wdata = '0;
      end
    default: ;
  endcase
end

always_ff @(posedge clk) begin
  logic walk_last_set;
  walk_last_set = walk_set == walk_end;

  rsp_ack    <= 1'b0;
  flush_done <= 1'b0;

  if (|accept) begin
    req       <= accept[1] ? port_i[1] : port_i[0];
    req_port  <= accept[1];
    rr_last   <= accept[1];
    req_valid <= 1'b1;
  end

  if (flush_start)
    flush_pending <= 1'b1;

  case (state)
    S_IDLE:
      if (flush_pending) begin
        flush_pending <= 1'b0;
        walking       <= 1'b1;
        walk_is_flush <= 1'b1;
        walk_set      <= selective ? SET_W'(clean_first) : '0;
        walk_end      <= !selective ? '1 :
                         clean_last - clean_first >= (ADDR_W-4)'(SETS-1) ?
                         SET_W'(clean_first) - 1'b1 : SET_W'(clean_last);
        walk_way      <= '0;
        state         <= S_WALK_RD;
      end else if (req_valid || |accept) state <= S_LOOKUP;

    S_LOOKUP: begin
      rsp_tga <= req.Tga;
      rsp_tgd <= req.Tgd;
      rsp_tgc <= req.Tgc;
      if (hit || (req.We && !req.Tga && !lookup_victim_dirty)) begin
        rsp_ack   <= 1'b1;
        rsp_data  <= data_q[hit_way];
        req_valid <= 1'b0;
        state     <= S_IDLE;
      end else if (req.We && req.Tga) begin
        // A selective L1D writeback missing L2 goes straight to memory.
        victim_line <= req.Adr[ADDR_W-1:4];
        victim_data <= req.Data;
        state       <= S_WB;
      end else begin
        victim_way  <= lookup_victim;
        victim_line <= {tag_q[lookup_victim].tag, set_of(req.Adr)};
        victim_data <= data_q[lookup_victim];
        state       <= lookup_victim_dirty ? S_WB : S_FILL;
      end
    end

    S_WB: begin
      if (mem_o.Stb && !mem_i.Stall)
        line_acc <= 1'b1;
      if (mem_i.Ack) begin
        line_acc <= 1'b0;
        if (walking) begin
          state <= S_WALK_RD;
          walk_way <= walk_way + 1'b1;
          if (walk_way == WAY_W'(WAYS-1)) begin
            walk_way <= '0;
            walk_set <= walk_set + 1'b1;
            if (walk_last_set) begin
              walking    <= 1'b0;
              flush_done <= 1'b1;
              state      <= S_IDLE;
            end
          end
        end else if (req.We) begin
          rsp_ack   <= 1'b1;
          req_valid <= 1'b0;
          state     <= S_IDLE;
        end else begin
          state <= S_FILL;
        end
      end
    end

    S_FILL: begin
      if (mem_o.Stb && !mem_i.Stall)
        line_acc <= 1'b1;
      if (mem_i.Ack) begin
        line_acc  <= 1'b0;
        rsp_ack   <= 1'b1;
        rsp_data  <= mem_i.Data;
        req_valid <= 1'b0;
        state     <= S_IDLE;
      end
    end

    S_WALK_RD:
      state <= S_WALK_CHK;

    S_WALK_CHK:
      if (walk_dirty) begin
        victim_line <= {tag_q[walk_way].tag, walk_set};
        victim_data <= data_q[walk_way];
        state       <= S_WB;
      end else begin
        state <= S_WALK_RD;
        if (walk_is_flush && walk_way != WAY_W'(WAYS-1)) begin
          walk_way <= walk_way + 1'b1;
        end else begin
          walk_way <= '0;
          walk_set <= walk_set + 1'b1;
          if (walk_last_set) begin
            walking    <= 1'b0;
            flush_done <= walk_is_flush;
            state      <= S_IDLE;
          end
        end
      end

    default:
      state <= S_IDLE;
  endcase

  if (rst) begin
    state         <= S_WALK_RD;
    walking       <= 1'b1;
    walk_is_flush <= 1'b0;
    walk_set      <= '0;
    walk_end      <= '1;
    walk_way      <= '0;
    flush_pending <= 1'b0;
    req_valid     <= 1'b0;
    rr_last       <= 1'b1;
    line_acc      <= 1'b0;
    rsp_ack       <= 1'b0;
    flush_done    <= 1'b0;
  end
end

endmodule
