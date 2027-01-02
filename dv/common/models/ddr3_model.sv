// Behavioural model of the HPS f2h_sdram0 Avalon-MM port as seen through
// terasic_hps_ddr3: 128-bit word addressing, a command is accepted only in a
// cycle where waitrequest is low, at most one read burst is outstanding (the
// address span extender uses MAX_PENDING_READS=1), and an accepted read
// returns burstcount readdatavalid beats from consecutive words, in order,
// with random gaps. Writes are single beats. Random waitrequest stalls emulate
// bridge back-pressure.
module ddr3_model #(
  parameter int          LATENCY   = 4,
  parameter logic [25:0] BASE_WORD = 26'h200_0000,
  // Modelled 16-byte words; the board window is larger, but 64 MiB covers
  // every soc test image.
  parameter int          WORDS     = 2**22
) (
  input  logic         clk,

  output logic         ddr3_avl_waitrequest = 1'b1,
  input  logic [25:0]  ddr3_avl_addr,
  output logic         ddr3_avl_rdata_valid,
  output logic [127:0] ddr3_avl_rdata,
  input  logic [127:0] ddr3_avl_wdata,
  input  logic         ddr3_avl_read_req,
  input  logic         ddr3_avl_write_req,
  input  logic [8:0]   ddr3_avl_size
);

localparam int IW = $clog2(WORDS);

logic [127:0] ddr3 [WORDS-1:0];

logic         rd_pending = '0;
int unsigned  rd_cnt;
logic [IW-1:0] rd_addr;
logic [8:0]   rd_left;
logic [25:0]  word;
logic         accept;

assign word   = ddr3_avl_addr - BASE_WORD;
assign accept = (ddr3_avl_read_req | ddr3_avl_write_req) & ~ddr3_avl_waitrequest;

always_ff @(posedge clk)
  begin
  ddr3_avl_rdata_valid <= '0;
  ddr3_avl_rdata       <= 'x;

  if(accept)
    begin
    assert(ddr3_avl_size != 0 && (ddr3_avl_read_req || ddr3_avl_size == 9'd1)) else
      $error("ddr3_model: burstcount %0d unsupported", ddr3_avl_size);
    assert(!(ddr3_avl_read_req & ddr3_avl_write_req)) else $error("ddr3_model: read and write asserted together");
    assert(ddr3_avl_addr >= BASE_WORD && word + ddr3_avl_size <= WORDS) else
      $error("ddr3_model: address 0x%07x (+%0d) outside window", ddr3_avl_addr, ddr3_avl_size);
    end

  if(accept & ddr3_avl_write_req)
    ddr3[word[IW-1:0]] <= ddr3_avl_wdata;

  if(accept & ddr3_avl_read_req)
    begin
    rd_pending <= '1;
    rd_cnt     <= LATENCY;
    rd_addr    <= word[IW-1:0];
    rd_left    <= ddr3_avl_size;
    end
  else if(rd_pending)
    begin
    if(rd_cnt != 0)
      rd_cnt <= rd_cnt - 1;
    else if($urandom_range(3,0) != 0)
      begin
      ddr3_avl_rdata_valid <= '1;
      ddr3_avl_rdata       <= ddr3[rd_addr];
      rd_addr              <= rd_addr + 1'b1;
      rd_left              <= rd_left - 1'b1;
      if(rd_left == 1)
        rd_pending <= '0;
      end
    end

  ddr3_avl_waitrequest <= (accept & ddr3_avl_read_req) | rd_pending | ($urandom_range(3,0) == 0);
  end

endmodule
