// KEY0/KEY1 (active low on the board), debounced, at 0xC100_0000.
//   0x00 KEY0, 0x04 KEY1: [0] pressed (legacy words)
//   0x10-0x1C: Altera PIO-compatible input port (Linux "altr,pio-1.0", two
//   inputs, edge capture on both edges):
//   0x10 DATA [1:0] pressed  0x14 DIRECTION reads 0
//   0x18 IRQ_MASK [1:0]  0x1C EDGECAPTURE [1:0] change seen, write 1 to clear
// irq = |(EDGECAPTURE & IRQ_MASK), level-sensitive. KEY0 also resets the
// design on the board, so only KEY1 events are normally visible.
module keys #(
  parameter int DEBOUNCE_CYCLES = 1000000
) (
  input logic clk,
  input logic rst,
  input logic [1:0] KEY,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  output logic irq
);
  logic [1:0] key_meta, key_sync, buttons, buttons_q, irq_mask, edge_cap;
  logic edge_clear;
  assign edge_clear = !rst && bus_req.Cyc && bus_req.Stb && bus_req.We && bus_req.Sel[3] &&
                      bus_req.Adr[31:2] == 7;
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

  // Byte 0 of a word is Data[31:24] on this bus, so register bit k is Data[24 + k].
  always_ff @(posedge clk) begin
    bus_rsp <= '0;
    buttons_q <= buttons;
    irq <= |(edge_cap & irq_mask);
    if (!rst && bus_req.Cyc && bus_req.Stb) begin
      bus_rsp.Ack <= 1'b1;
      {bus_rsp.Tga, bus_rsp.Tgd, bus_rsp.Tgc} <= {bus_req.Tga, bus_req.Tgd, bus_req.Tgc};
      if (!bus_req.We && bus_req.Sel[3]) begin
        case (bus_req.Adr[31:2])
          0: bus_rsp.Data[24] <= buttons[0];
          1: bus_rsp.Data[24] <= buttons[1];
          4: bus_rsp.Data[25:24] <= buttons;
          6: bus_rsp.Data[25:24] <= irq_mask;
          7: bus_rsp.Data[25:24] <= edge_cap;
          default: ;
        endcase
      end
      if (bus_req.We && bus_req.Sel[3] && bus_req.Adr[31:2] == 6)
        irq_mask <= bus_req.Data[25:24];
    end
    // A change in the same cycle as the write-1-to-clear stays captured.
    edge_cap <= (edge_cap & ~(edge_clear ? bus_req.Data[25:24] : 2'b00)) | (buttons ^ buttons_q);
    if (rst) begin
      buttons_q <= '0;
      irq_mask <= '0;
      edge_cap <= '0;
      irq <= 1'b0;
    end
  end
endmodule