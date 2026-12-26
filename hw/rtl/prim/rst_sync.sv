// Reset synchronizer: asserts asynchronously with arst, deasserts STAGES clk
// edges after arst drops, synchronous to clk. The output is meant to be used
// as an ordinary synchronous reset inside the domain.
module rst_sync #(
  parameter int STAGES = 3
) (
  input  logic clk,
  input  logic arst,
  output logic rst
);
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [STAGES-1:0] sync;

  always_ff @(posedge clk or posedge arst) begin
    if (arst) sync <= '1;
    else      sync <= {sync[STAGES-2:0], 1'b0};
  end

  assign rst = sync[STAGES-1];
endmodule
