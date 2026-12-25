module led (
  input logic clk,
  input logic rst,
  output logic [7:0] LED,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp
);
  always_ff @(posedge clk) begin
    bus_rsp <= '0;
    if (rst) begin
      LED <= 8'haa;
    end else if (bus_req.Cyc && bus_req.Stb) begin
      bus_rsp.Ack <= 1'b1;
      {bus_rsp.Tga, bus_rsp.Tgd, bus_rsp.Tgc} <= {bus_req.Tga, bus_req.Tgd, bus_req.Tgc};
      if (bus_req.Adr[31:2] == 0 && bus_req.Sel[3]) begin
        if (bus_req.We)
          LED <= bus_req.Data[31:24];
        else
          bus_rsp.Data[31:24] <= LED;
      end
    end
  end
endmodule
