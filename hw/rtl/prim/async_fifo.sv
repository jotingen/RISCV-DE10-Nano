// Small dual-clock FIFO built from registers with gray-coded pointers
// (2**ADDR entries, ADDR >= 2). Each side has its own synchronous reset; both
// sides must be reset together (the SoC reset sequencer guarantees this).
// rdata shows the head entry whenever rempty is low.
module async_fifo #(
  parameter int WIDTH = 8,
  parameter int ADDR  = 2
) (
  input  logic             wclk,
  input  logic             wrst,
  input  logic             wpush,
  input  logic [WIDTH-1:0] wdata,
  output logic             wfull,

  input  logic             rclk,
  input  logic             rrst,
  input  logic             rpop,
  output logic [WIDTH-1:0] rdata,
  output logic             rempty
);
  (* ramstyle = "logic" *) logic [WIDTH-1:0] mem [2**ADDR];

  logic [ADDR:0] wbin, wgray, wbin_next, wgray_next;
  logic [ADDR:0] rbin, rgray, rbin_next, rgray_next;
  logic [ADDR:0] wq_rgray, rq_wgray;

  // Write side
  assign wbin_next  = wbin + (ADDR+1)'(wpush && !wfull);
  assign wgray_next = (wbin_next >> 1) ^ wbin_next;

  always_ff @(posedge wclk) begin
    if (wpush && !wfull) mem[wbin[ADDR-1:0]] <= wdata;
    wbin  <= wbin_next;
    wgray <= wgray_next;
    wfull <= wgray_next == {~wq_rgray[ADDR:ADDR-1], wq_rgray[ADDR-2:0]};
    if (wrst) begin
      wbin  <= '0;
      wgray <= '0;
      wfull <= 1'b0;
    end
  end

  bit_sync #(.WIDTH(ADDR+1)) sync_rgray (.clk(wclk), .d(rgray), .q(wq_rgray));

  // Read side
  assign rbin_next  = rbin + (ADDR+1)'(rpop && !rempty);
  assign rgray_next = (rbin_next >> 1) ^ rbin_next;
  assign rdata      = mem[rbin[ADDR-1:0]];

  always_ff @(posedge rclk) begin
    rbin   <= rbin_next;
    rgray  <= rgray_next;
    rempty <= rgray_next == rq_wgray;
    if (rrst) begin
      rbin   <= '0;
      rgray  <= '0;
      rempty <= 1'b1;
    end
  end

  bit_sync #(.WIDTH(ADDR+1)) sync_wgray (.clk(rclk), .d(wgray), .q(rq_wgray));
endmodule
