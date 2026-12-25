module keys #(
  parameter int DEBOUNCE_CYCLES = 1000000
) (
  input logic clk,
  input logic rst,
  input logic [1:0] KEY,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp
);
  logic [1:0] key_meta, key_sync, buttons;
  always_ff @(posedge clk) begin
    if (rst)
      {key_meta, key_sync} <= '0;
    else
      {key_meta, key_sync} <= {~KEY, key_meta};
  end

  genvar n;
  generate
  for (n = 0; n < 2; n = n + 1) begin : gen_debounce
    debounce #(
      .NDELAY(DEBOUNCE_CYCLES),
      .NBITS($clog2(DEBOUNCE_CYCLES + 1))
    ) filter (
      .clk(clk),
      .reset_n(!rst),
      .idebounce(key_sync[n]),
      .odebounce(buttons[n])
    );
  end
  endgenerate

  always_ff @(posedge clk) begin
    bus_rsp <= '0;
    if (!rst && bus_req.Cyc && bus_req.Stb) begin
      bus_rsp.Ack <= 1'b1;
      {bus_rsp.Tga, bus_rsp.Tgd, bus_rsp.Tgc} <= {bus_req.Tga, bus_req.Tgd, bus_req.Tgc};
      if (!bus_req.We && bus_req.Sel[3]) begin
        case (bus_req.Adr[31:2])
          0: bus_rsp.Data[24] <= buttons[0];
          1: bus_rsp.Data[24] <= buttons[1];
          default: ;
        endcase
      end
    end
  end
endmodule
