module de10_cpu (
  input logic clk,
  input logic rst,
  input logic irq_software,
  input logic irq_timer,
  input logic irq_external,
  input logic irq_supervisor_external,
  input logic [63:0] mtime,
  output riscv_pkg::ras_error_t ras_error,
  input wishbone_pkg::bus_rsp_t bus_inst_rsp,
  input logic bus_inst_line_valid,
  input logic [127:0] bus_inst_line_data,
  output wishbone_pkg::bus_req_t bus_inst_req,
  input wishbone_pkg::bus_rsp_t bus_data_rsp,
  output wishbone_pkg::bus_req_t bus_data_req,
  output logic [riscv_pkg::REGISTER_PORTS-1:0] rvfi_valid,
  output riscv_pkg::rvfi_t [riscv_pkg::REGISTER_PORTS-1:0] rvfi
);
  wishbone_pkg::bus_rsp_t cpu_inst_rsp;
  logic [127:0] cpu_inst_line;

  // The board's instruction bus presents the most-significant byte first.
  function automatic logic [31:0] little_endian_word(input logic [31:0] word);
    return {word[7:0], word[15:8], word[23:16], word[31:24]};
  endfunction

  always_comb begin
    cpu_inst_rsp = bus_inst_rsp;
    cpu_inst_rsp.Data = little_endian_word(bus_inst_rsp.Data);
    for (int w = 0; w < 4; w++)
      cpu_inst_line[w*32+:32] = little_endian_word(bus_inst_line_data[w*32+:32]);
  end

  // Board peripherals (SD-card SPI, DDR3) can stall longer than the core's
  // default bus watchdog; mmc_wb answers unmapped addresses with Err, and every
  // slave terminates each access, so no bus watchdog is needed.
  // L1I returns its 16-byte line with each DDR3 instruction Ack; the boot ROM
  // returns single words. The core's pipelined RAM read window (RAM_BYTES) stays
  // disabled because L1D does not accept pipelined reads.
  riscv_top #(
    .FETCH_LINES(1),
    .BUS_TIMEOUT(0)
  ) cpu (
    .clock(clk),
    .reset(rst),
    .bus_inst_rsp(cpu_inst_rsp),
    .bus_inst_line_valid(bus_inst_line_valid),
    .bus_inst_line_data(cpu_inst_line),
    .bus_inst_req(bus_inst_req),
    .bus_data_rsp(bus_data_rsp),
    .bus_data_req(bus_data_req),
    .bus_inst_fault(),
    .bus_data_fault(),
    .unsupported_instruction(),
    .irq_software(irq_software),
    .irq_timer(irq_timer),
    .irq_external(irq_external),
    .irq_supervisor_external(irq_supervisor_external),
    .mtime(mtime),
    .ras_error(ras_error),
    .rvfi_valid(rvfi_valid),
    .rvfi(rvfi)
  );
endmodule
