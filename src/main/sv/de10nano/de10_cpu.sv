module de10_cpu (
  input logic clk,
  input logic rst,
  input logic irq_external,
  input wishbone_pkg::bus_rsp_t bus_inst_rsp,
  output wishbone_pkg::bus_req_t bus_inst_req,
  input wishbone_pkg::bus_rsp_t bus_data_rsp,
  output wishbone_pkg::bus_req_t bus_data_req,
  output logic [riscv_pkg::REGISTER_PORTS-1:0] rvfi_valid,
  output riscv_pkg::rvfi_t [riscv_pkg::REGISTER_PORTS-1:0] rvfi
);
  wishbone_pkg::bus_rsp_t cpu_inst_rsp;

  // The board's instruction bus presents the most-significant byte first.
  always_comb begin
    cpu_inst_rsp = bus_inst_rsp;
    cpu_inst_rsp.Data = {bus_inst_rsp.Data[7:0], bus_inst_rsp.Data[15:8],
                         bus_inst_rsp.Data[23:16], bus_inst_rsp.Data[31:24]};
  end

  logic [63:0] mtime;
  always_ff @(posedge clk) begin
    if (rst) mtime <= '0;
    else     mtime <= mtime + 64'd1;
  end

  // Board peripherals (SD-card SPI, DDR3) can stall longer than the core's
  // default bus watchdog; mmc_wb already answers unmapped addresses.
  riscv_top #(
    .BUS_TIMEOUT(0)
  ) cpu (
    .clock(clk),
    .reset(rst),
    .bus_inst_rsp(cpu_inst_rsp),
    .bus_inst_req(bus_inst_req),
    .bus_data_rsp(bus_data_rsp),
    .bus_data_req(bus_data_req),
    .bus_inst_fault(),
    .bus_data_fault(),
    .unsupported_instruction(),
    .irq_software(1'b0),
    .irq_timer(1'b0),
    .irq_external(irq_external),
    .mtime(mtime),
    .ras_error(),
    .rvfi_valid(rvfi_valid),
    .rvfi(rvfi)
  );
endmodule
