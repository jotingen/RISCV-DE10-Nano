import wishbone_pkg::*;

// DDR3 interface: bridges a 128-bit Wishbone line port (the L2 cache and the
// display fetcher, through ddr3_line_arb) to the HPS f2h_sdram0 Avalon-MM port
// in the DDR3 clock domain. One request is held at a time (Stall while held);
// writes are acknowledged once queued to the DDR3 domain. A read is a burst of
// bus_len_i + 1 consecutive 16-byte lines, issued as one Avalon burst and
// acknowledged one beat per Ack as the data returns. Requests and read data
// cross clock domains through dual-clock FIFOs, so DDR3 commands are issued in
// request order.
//
// The Avalon port (via terasic_hps_ddr3) uses 128-bit word addressing.
// BASE_WORD offsets the CPU's DDR3 window (wishbone_pkg::DDR3_BYTES) within the
// 1GB HPS DDR3; the default (0x2000_0000) keeps it clear of the HPS boot region
// below and the parked ARM U-Boot in the top 16 MiB.
module ddr3 #(
  parameter logic [25:0] BASE_WORD = 26'h200_0000
) (
  input  logic           clk,
  input  logic           ddr3_clk,
  input  logic           rst,

  input  logic           ddr3_avl_waitrequest,
  output logic [25:0]    ddr3_avl_addr,
  input  logic           ddr3_avl_rdata_valid,
  input  logic [127:0]   ddr3_avl_rdata,
  output logic [127:0]   ddr3_avl_wdata,
  output logic           ddr3_avl_read_req,
  output logic           ddr3_avl_write_req,
  output logic [8:0]     ddr3_avl_size,

  input  logic [$bits(wishbone_pkg::dst_req_t)-1:0] bus_flat_i,
  input  logic [7:0]     bus_len_i,
  output logic [$bits(wishbone_pkg::dst_rsp_t)-1:0] bus_flat_o,

  // Avalon protocol/FSM errors, one-cycle events in the clk domain.
  output riscv_pkg::ras_error_t ras_error
);

wishbone_pkg::dst_req_t bus_i;
wishbone_pkg::dst_rsp_t bus_o;
always_comb
begin
  bus_i      = bus_flat_i;
  bus_flat_o = bus_o;
end

wishbone_pkg::dst_req_t req;
logic [7:0]   req_len;
logic [7:0]   rsp_left;
logic         req_valid;
logic         req_queued;
logic         accept;

logic         rsp_ack;
logic [127:0] rsp_data;

logic         ddr3_fifo_out_push;
logic         ddr3_fifo_out_wrreq_q;
logic         ddr3_fifo_out_rdreq_q;
logic [127:0] ddr3_fifo_out_wdata_q;
logic [wishbone_pkg::DDR3_ADDR_W-1:0] ddr3_fifo_out_addr_q;
logic         ddr3_fifo_out_rdempty;
logic         ddr3_fifo_out_wrfull;
logic         ddr3_fifo_out_rdack;

logic         ddr3_fifo_in_rdack;
logic         ddr3_fifo_in_wrreq;
logic [127:0] ddr3_fifo_in_q;
logic         ddr3_fifo_in_empty;

assign accept             = bus_i.Cyc & bus_i.Stb & ~req_valid;
assign ddr3_fifo_out_push = req_valid & ~req_queued & ~ddr3_fifo_out_wrfull;
assign ddr3_fifo_in_rdack = req_valid & req_queued & ~req.We & ~ddr3_fifo_in_empty;

always_ff @(posedge clk)
begin
  rsp_ack <= '0;

  if(accept)
    begin
    req        <= bus_i;
    req_len    <= bus_i.We ? 8'd0 : bus_len_i;
    rsp_left   <= bus_i.We ? 8'd0 : bus_len_i;
    req_valid  <= '1;
    req_queued <= '0;
    end

  if(ddr3_fifo_out_push)
    begin
    req_queued <= '1;
    if(req.We)
      begin
      rsp_ack   <= '1;
      req_valid <= '0;
      end
    end

  if(ddr3_fifo_in_rdack)
    begin
    rsp_ack   <= '1;
    rsp_data  <= ddr3_fifo_in_q;
    rsp_left  <= rsp_left - 1'b1;
    if(rsp_left == 0)
      req_valid <= '0;
    end

  if(rst)
    begin
    req_valid  <= '0;
    req_queued <= '0;
    rsp_ack    <= '0;
    end
end

always_comb
begin
  bus_o       = '0;
  bus_o.Stall = req_valid;
  bus_o.Ack   = rsp_ack;
  bus_o.Data  = rsp_data;
  bus_o.Tga   = req.Tga;
  bus_o.Tgd   = req.Tgd;
  bus_o.Tgc   = req.Tgc;
end

// DDR3 clock domain: Avalon-MM master to the HPS f2h_sdram0 port.
// A command is held until the slave drops waitrequest, which is the cycle it
// is accepted; an accepted read returns burstcount readdatavalid beats, each
// valid only in its cycle. Read bursts stay within the HPS port's 128-beat
// limit or are split by the Qsys burst adapter; either way the beats return in
// order and the read FIFO has room for a whole 256-beat burst.
logic       ddr3_state_idle;
logic       ddr3_state_cmd;
logic       ddr3_state_rdata;
logic [2:0] ddr3_rst_sync;
logic       ddr3_rst;
logic [127:0] ddr3_fifo_in_data;
logic         ddr3_fifo_in_wrfull;
logic         ddr3_state_bad;
logic [7:0]   ddr3_fifo_out_len_q;
logic [7:0]   ddr3_rd_left;

// Exactly one state bit must be set; otherwise no case arm matches and the
// FSM would stall forever, so it is detected and recovered to idle.
assign ddr3_state_bad = ~(ddr3_state_idle ^ ddr3_state_cmd ^ ddr3_state_rdata)
                      | (ddr3_state_idle & ddr3_state_cmd)
                      | (ddr3_state_idle & ddr3_state_rdata)
                      | (ddr3_state_cmd & ddr3_state_rdata);

always_ff @(posedge ddr3_clk or posedge rst)
  begin
  if(rst) ddr3_rst_sync <= '1;
  else    ddr3_rst_sync <= {ddr3_rst_sync[1:0], 1'b0};
  end
assign ddr3_rst = ddr3_rst_sync[2];

always_ff @(posedge ddr3_clk)
  begin
  ddr3_state_idle     <= '0;
  ddr3_state_cmd      <= '0;
  ddr3_state_rdata    <= '0;

  ddr3_fifo_out_rdack <= '0;
  ddr3_fifo_in_wrreq  <= '0;

  casez(1'b1)
    ddr3_state_idle: begin
                     if(~ddr3_fifo_out_rdempty)
                       begin
                       ddr3_fifo_out_rdack <= '1;
                       ddr3_avl_read_req   <= ddr3_fifo_out_rdreq_q;
                       ddr3_avl_write_req  <= ddr3_fifo_out_wrreq_q;
                       ddr3_avl_addr       <= BASE_WORD + 26'(ddr3_fifo_out_addr_q[wishbone_pkg::DDR3_ADDR_W-1:4]);
                       ddr3_avl_wdata      <= ddr3_fifo_out_wdata_q;
                       ddr3_avl_size       <= {1'b0, ddr3_fifo_out_len_q} + 9'd1;
                       ddr3_rd_left        <= ddr3_fifo_out_len_q;
                       ddr3_state_cmd      <= '1;
                       end
                     else
                       begin
                       ddr3_state_idle <= '1;
                       end
                     end
    ddr3_state_cmd: begin
                    if(~ddr3_avl_waitrequest)
                      begin
                      ddr3_avl_read_req  <= '0;
                      ddr3_avl_write_req <= '0;
                      if(ddr3_avl_read_req)
                        ddr3_state_rdata <= '1;
                      else
                        ddr3_state_idle  <= '1;
                      end
                    else
                      begin
                      ddr3_state_cmd <= '1;
                      end
                    end
    ddr3_state_rdata: begin
                      if(ddr3_avl_rdata_valid)
                        begin
                        ddr3_fifo_in_data  <= ddr3_avl_rdata;
                        ddr3_fifo_in_wrreq <= '1;
                        ddr3_rd_left       <= ddr3_rd_left - 1'b1;
                        if(ddr3_rd_left == 0)
                          ddr3_state_idle  <= '1;
                        else
                          ddr3_state_rdata <= '1;
                        end
                      else
                        begin
                        ddr3_state_rdata <= '1;
                        end
                      end
  endcase

  if(ddr3_rst | ddr3_state_bad)
    begin
    ddr3_state_idle    <= '1;
    ddr3_state_cmd     <= '0;
    ddr3_state_rdata   <= '0;
    ddr3_avl_read_req  <= '0;
    ddr3_avl_write_req <= '0;
    ddr3_avl_size      <= 9'd1;
    ddr3_fifo_in_wrreq <= '0;
    end
  end

// Errors are flagged by toggling in the DDR3 domain and synchronized into clk,
// so no event is lost however the two clocks relate. Bits: 0 readdatavalid with
// no read outstanding, 1 response FIFO overflow, 2 illegal FSM state.
logic [2:0] ddr3_err_tgl;
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
logic [2:0] err_sync1;
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
logic [2:0] err_sync2;
logic [2:0] err_sync3;
logic [2:0] err_pulse;

always_ff @(posedge ddr3_clk)
  begin
  if(ddr3_avl_rdata_valid & ~ddr3_state_rdata)
    ddr3_err_tgl[0] <= ~ddr3_err_tgl[0];
  if(ddr3_fifo_in_wrreq & ddr3_fifo_in_wrfull)
    ddr3_err_tgl[1] <= ~ddr3_err_tgl[1];
  if(ddr3_state_bad)
    ddr3_err_tgl[2] <= ~ddr3_err_tgl[2];
  if(ddr3_rst)
    ddr3_err_tgl <= '0;
  end

always_ff @(posedge clk)
  begin
  err_sync1 <= ddr3_err_tgl;
  err_sync2 <= err_sync1;
  err_sync3 <= err_sync2;
  if(rst)
    begin
    err_sync1 <= '0;
    err_sync2 <= '0;
    err_sync3 <= '0;
    end
  end
assign err_pulse = err_sync2 ^ err_sync3;

always_ff @(posedge clk)
  begin
  riscv_pkg::ras_error_t e;
  e = '0;
  if(err_pulse[0])
    e = riscv_pkg::ras_merge(e, soc_ras_pkg::soc_event(riscv_pkg::RAS_UED,
          riscv_pkg::RAS_EC_PROTOCOL_STATE, soc_ras_pkg::UNIT_DDR3,
          soc_ras_pkg::SITE_DDR3_RDATA, 16'd0));
  if(err_pulse[1])
    e = riscv_pkg::ras_merge(e, soc_ras_pkg::soc_event(riscv_pkg::RAS_UEC,
          riscv_pkg::RAS_EC_INTERNAL, soc_ras_pkg::UNIT_DDR3,
          soc_ras_pkg::SITE_DDR3_OVERFLOW, 16'd0));
  if(err_pulse[2])
    e = riscv_pkg::ras_merge(e, soc_ras_pkg::soc_event(riscv_pkg::RAS_UEC,
          riscv_pkg::RAS_EC_INTERNAL, soc_ras_pkg::UNIT_DDR3,
          soc_ras_pkg::SITE_DDR3_STATE, 16'd0));
  ras_error <= e;
  if(rst)
    ras_error <= '0;
  end

logic [54-wishbone_pkg::DDR3_ADDR_W-1:0] ddr3_fifo_out_unused;

ddr3_fifo ddr3_fifo_out (
  .aclr    ( rst ),
  .data    ( {(54-wishbone_pkg::DDR3_ADDR_W)'(0),
              req_len,
              req.We,
              ~req.We,
              req.Adr[wishbone_pkg::DDR3_ADDR_W-1:0],
              req.Data} ),
  .rdclk   ( ddr3_clk ),
  .rdreq   ( ddr3_fifo_out_rdack ),
  .wrclk   ( clk ),
  .wrreq   ( ddr3_fifo_out_push ),
  .q       ( {ddr3_fifo_out_unused,
              ddr3_fifo_out_len_q,
              ddr3_fifo_out_wrreq_q,
              ddr3_fifo_out_rdreq_q,
              ddr3_fifo_out_addr_q,
              ddr3_fifo_out_wdata_q} ),
  .rdempty ( ddr3_fifo_out_rdempty ),
  .wrfull  ( ddr3_fifo_out_wrfull )
);

ddr3_rd_fifo ddr3_fifo_in (
  .aclr    ( rst ),
  .data    ( ddr3_fifo_in_data ),
  .rdclk   ( clk ),
  .rdreq   ( ddr3_fifo_in_rdack ),
  .wrclk   ( ddr3_clk ),
  .wrreq   ( ddr3_fifo_in_wrreq ),
  .q       ( ddr3_fifo_in_q ),
  .rdempty ( ddr3_fifo_in_empty ),
  .wrfull  ( ddr3_fifo_in_wrfull )
);

endmodule
