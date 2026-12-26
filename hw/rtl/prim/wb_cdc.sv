import wishbone_pkg::*;

// Pipelined Wishbone bridge between two unrelated clock domains.
//
// Slave side (s_*, s_clk): writes are posted and acknowledged the cycle after
// they are accepted; reads are forwarded and acknowledged when the far side
// answers, with one read outstanding at a time. The bridge stalls while a read
// is outstanding, so terminations stay in request order. Tags are echoed from
// the slave-side request. A posted write that the far slave terminates with
// Err or Rty is dropped: only reads report errors back.
//
// Master side (m_*, m_clk): requests are replayed one at a time; Cyc is held
// from the strobe until the termination.
module wb_cdc #(
  parameter int ADDR = 2
) (
  input  logic                   s_clk,
  input  logic                   s_rst,
  input  wishbone_pkg::bus_req_t s_req,
  output wishbone_pkg::bus_rsp_t s_rsp,

  input  logic                   m_clk,
  input  logic                   m_rst,
  output wishbone_pkg::bus_req_t m_req,
  input  wishbone_pkg::bus_rsp_t m_rsp
);
  typedef struct packed {
    logic        We;
    logic [3:0]  Sel;
    logic [31:0] Adr;
    logic [31:0] Data;
  } xreq_t;

  typedef struct packed {
    logic        Ack;
    logic        Err;
    logic        Rty;
    logic [31:0] Data;
  } xrsp_t;

  xreq_t req_in, req_out;
  xrsp_t rsp_in, rsp_out;
  logic  req_full, req_empty, req_pop;
  logic  rsp_empty, rsp_pop, rsp_push;
  logic  accept, read_pending;
  logic  ack, err, rty, tga, tgd;
  logic [3:0]  tgc;
  logic [31:0] rdata;

  // Slave (near) side
  assign s_rsp = '{Stall: req_full || read_pending, Ack: ack, Err: err, Rty: rty,
                   Data: rdata, Tga: tga, Tgd: tgd, Tgc: tgc};
  assign accept  = s_req.Cyc && s_req.Stb && !req_full && !read_pending;
  assign req_in  = '{We: s_req.We, Sel: s_req.Sel, Adr: s_req.Adr, Data: s_req.Data};
  assign rsp_pop = read_pending && !rsp_empty;

  always_ff @(posedge s_clk) begin
    ack   <= 1'b0;
    err   <= 1'b0;
    rty   <= 1'b0;
    rdata <= '0;
    if (accept) begin
      {tga, tgd, tgc} <= {s_req.Tga, s_req.Tgd, s_req.Tgc};
      if (s_req.We) ack <= 1'b1;
      else          read_pending <= 1'b1;
    end
    if (rsp_pop) begin
      ack   <= rsp_out.Ack;
      err   <= rsp_out.Err;
      rty   <= rsp_out.Rty;
      rdata <= rsp_out.Data;
      read_pending <= 1'b0;
    end
    if (s_rst) begin
      {ack, err, rty, read_pending} <= '0;
      {tga, tgd, tgc} <= '0;
    end
  end

  async_fifo #(.WIDTH($bits(xreq_t)), .ADDR(ADDR)) req_fifo (
    .wclk(s_clk), .wrst(s_rst), .wpush(accept), .wdata(req_in), .wfull(req_full),
    .rclk(m_clk), .rrst(m_rst), .rpop(req_pop), .rdata(req_out), .rempty(req_empty)
  );

  async_fifo #(.WIDTH($bits(xrsp_t)), .ADDR(ADDR)) rsp_fifo (
    .wclk(m_clk), .wrst(m_rst), .wpush(rsp_push), .wdata(rsp_in), .wfull(),
    .rclk(s_clk), .rrst(s_rst), .rpop(rsp_pop), .rdata(rsp_out), .rempty(rsp_empty)
  );

  // Master (far) side
  logic m_busy, m_term, m_cyc, m_stb;
  xreq_t m_cur;

  assign m_req = '{Cyc: m_cyc, Stb: m_stb, We: m_cur.We, Adr: m_cur.Adr, Sel: m_cur.Sel,
                   Data: m_cur.Data, Tga: 1'b0, Tgd: 1'b0, Tgc: '0};
  assign req_pop  = !m_busy && !req_empty;
  assign m_term   = m_cyc && !m_stb && (m_rsp.Ack || m_rsp.Err || m_rsp.Rty);
  // Only one read is ever in flight, so the response FIFO cannot overflow.
  assign rsp_push = m_term && !m_cur.We;
  assign rsp_in   = '{Ack: m_rsp.Ack, Err: m_rsp.Err, Rty: m_rsp.Rty, Data: m_rsp.Data};

  always_ff @(posedge m_clk) begin
    if (req_pop) begin
      m_busy <= 1'b1;
      m_cyc  <= 1'b1;
      m_stb  <= 1'b1;
      m_cur  <= req_out;
    end
    if (m_stb && !m_rsp.Stall) m_stb <= 1'b0;
    if (m_term) begin
      m_busy <= 1'b0;
      m_cyc  <= 1'b0;
    end
    if (m_rst) begin
      m_busy <= 1'b0;
      m_cyc  <= 1'b0;
      m_stb  <= 1'b0;
      m_cur  <= '0;
    end
  end
endmodule
