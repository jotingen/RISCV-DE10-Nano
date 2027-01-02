module ddr3_line_arb (
  input logic clk, rst,
  input wishbone_pkg::dst_req_t cpu_req, display_req,
  input logic [7:0] display_len,
  output wishbone_pkg::dst_rsp_t cpu_rsp, display_rsp,
  output wishbone_pkg::dst_req_t mem_req,
  output logic [7:0] mem_len,
  input wishbone_pkg::dst_rsp_t mem_rsp
);
  logic pending, owner_display, select_display;
  logic [7:0] beats_left;

  // Once accepted, a request owns the response until termination: the last
  // Ack of its burst (display reads are display_len + 1 beats, CPU requests
  // are single beats), or Err/Rty. Alternate when both sources contend, so a
  // sustained CPU stream cannot starve DMA.
  assign select_display = display_req.Cyc && display_req.Stb &&
                          (!(cpu_req.Cyc && cpu_req.Stb) || !owner_display);

  always_comb begin
    mem_req = pending ? (owner_display ? display_req : cpu_req) :
                        (select_display ? display_req : cpu_req);
    if (pending) mem_req.Stb = 1'b0;
    mem_len = select_display && !display_req.We ? display_len : 8'd0;

    cpu_rsp = '0;
    display_rsp = '0;
    if (pending) begin
      if (owner_display) display_rsp = mem_rsp;
      else cpu_rsp = mem_rsp;
    end
    cpu_rsp.Stall = pending || select_display || mem_rsp.Stall;
    display_rsp.Stall = pending || !select_display || mem_rsp.Stall;
  end

  always_ff @(posedge clk) begin
    if (!pending && mem_req.Cyc && mem_req.Stb && !mem_rsp.Stall) begin
      pending <= 1'b1;
      owner_display <= select_display;
      beats_left <= mem_len;
    end
    if (pending && mem_rsp.Ack) begin
      beats_left <= beats_left - 1'b1;
      if (beats_left == 0) pending <= 1'b0;
    end
    if (pending && (mem_rsp.Err || mem_rsp.Rty)) pending <= 1'b0;
    if (rst) begin
      pending <= 1'b0;
      owner_display <= 1'b1;
    end
  end
endmodule
