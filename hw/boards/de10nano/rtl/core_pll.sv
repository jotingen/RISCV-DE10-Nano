// Core clock PLL. The output frequency is set by CORE_CLK_FREQ in top.sv;
// derive_pll_clocks in DE10Nano.sdc picks it up.
// In simulation the reference clock is passed straight through and the
// testbench chooses the core frequency.
module core_pll #(
  parameter OUT_FREQ = "55.0 MHz"
) (
  input  logic refclk,
  input  logic rst,
  output logic outclk,
  output logic locked
);
`ifdef SIM
  assign outclk = refclk;
  assign locked = !rst;
`else
  altera_pll #(
    .fractional_vco_multiplier("false"),
    .reference_clock_frequency("50.0 MHz"),
    .operation_mode("direct"),
    .number_of_clocks(1),
    .output_clock_frequency0(OUT_FREQ),
    .phase_shift0("0 ps"),
    .duty_cycle0(50),
    .pll_type("General"),
    .pll_subtype("General")
  ) altera_pll_i (
    .rst(rst),
    .outclk(outclk),
    .locked(locked),
    .fboutclk(),
    .fbclk(1'b0),
    .refclk(refclk)
  );
`endif
endmodule
