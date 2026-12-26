// Two-flop synchronizer for a level signal from another clock domain.
module bit_sync #(
  parameter int WIDTH = 1
) (
  input  logic             clk,
  input  logic [WIDTH-1:0] d,
  output logic [WIDTH-1:0] q
);
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [WIDTH-1:0] meta;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [WIDTH-1:0] sync;

  always_ff @(posedge clk) begin
    meta <= d;
    sync <= meta;
  end

  assign q = sync;
endmodule
