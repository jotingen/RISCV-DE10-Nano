module ILI9486_clk (
input  logic       clk,
input  logic       rst,
input  logic [7:0] half,    // SCK half period in clk cycles (>= 1)

output logic SCK_clk,       // last cycle of a bit window: the next bit is put out
output logic SCK
);

logic [8:0] cnt;
logic [8:0] last;
logic [7:0] h;

assign h       = half == 8'd0 ? 8'd1 : half;
assign last    = {h, 1'b0} - 9'd1;
assign SCK_clk = cnt >= last;
assign SCK     = cnt >= {1'b0, h};

always_ff @(posedge clk)
  begin
  if(rst || SCK_clk)
    cnt <= '0;
  else
    cnt <= cnt + 9'd1;
  end

endmodule
