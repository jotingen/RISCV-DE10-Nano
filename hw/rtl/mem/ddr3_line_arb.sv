module ddr3_line_arb (
  input logic clk, rst,
  input wishbone_pkg::dst_req_t cpu_req, display_req,
  output wishbone_pkg::dst_rsp_t cpu_rsp, display_rsp,
  output wishbone_pkg::dst_req_t mem_req,
  input wishbone_pkg::dst_rsp_t mem_rsp
);
  logic pending, owner_display, select_display;

  // Once accepted, a request owns the response until termination. Alternate
  // when both sources contend, so a sustained CPU stream cannot starve DMA.
  assign select_display = display_req.Cyc && display_req.Stb &&
                          (!(cpu_req.Cyc && cpu_req.Stb) || !owner_display);

  always_comb begin
    mem_req = pending ? (owner_display ? display_req : cpu_req) :
                        (select_display ? display_req : cpu_req);
    if (pending) mem_req.Stb = 1'b0;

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
    end
    if (pending && (mem_rsp.Ack || mem_rsp.Err || mem_rsp.Rty)) pending <= 1'b0;
    if (rst) begin
      pending <= 1'b0;
      owner_display <= 1'b1;
    end
  end
endmodule
