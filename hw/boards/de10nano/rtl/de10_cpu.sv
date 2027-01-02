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
  // L1 line ports to the SoC L2 (big-endian words, like the data bus)
  output wishbone_pkg::dst_req_t line_inst_req,
  input wishbone_pkg::dst_rsp_t line_inst_rsp,
  output wishbone_pkg::dst_req_t line_data_req,
  input wishbone_pkg::dst_rsp_t line_data_rsp,
  input logic cache_flush_start,
  output logic cache_flush_done,
  input logic cache_clean_start,
  input logic [31:4] cache_clean_first,
  input logic [31:4] cache_clean_last,
  output logic cache_clean_done,
  output riscv_pkg::l1_events_t l1_events,
  output logic [riscv_pkg::REGISTER_PORTS-1:0] rvfi_valid,
  output riscv_pkg::rvfi_t [riscv_pkg::REGISTER_PORTS-1:0] rvfi
);
  wishbone_pkg::bus_rsp_t cpu_inst_rsp;
  logic [127:0] cpu_inst_line;
  wishbone_pkg::dst_req_t cpu_line_inst_req, cpu_line_data_req;
  wishbone_pkg::dst_rsp_t cpu_line_inst_rsp, cpu_line_data_rsp;

  // The board's instruction bus presents the most-significant byte first.
  function automatic logic [31:0] little_endian_word(input logic [31:0] word);
    return {word[7:0], word[15:8], word[23:16], word[31:24]};
  endfunction

  function automatic logic [127:0] swap_line(input logic [127:0] line);
    for (int w = 0; w < 4; w++)
      swap_line[w*32+:32] = little_endian_word(line[w*32+:32]);
  endfunction

  always_comb begin
    cpu_inst_rsp = bus_inst_rsp;
    cpu_inst_rsp.Data = little_endian_word(bus_inst_rsp.Data);
    cpu_inst_line = swap_line(bus_inst_line_data);
    // The L2 and DDR3 hold words in the SoC bus byte order.
    line_inst_req = cpu_line_inst_req;
    line_inst_req.Data = swap_line(cpu_line_inst_req.Data);
    line_data_req = cpu_line_data_req;
    line_data_req.Data = swap_line(cpu_line_data_req.Data);
    cpu_line_inst_rsp = line_inst_rsp;
    cpu_line_inst_rsp.Data = swap_line(line_inst_rsp.Data);
    cpu_line_data_rsp = line_data_rsp;
    cpu_line_data_rsp.Data = swap_line(line_data_rsp.Data);
  end

  // Board peripherals (SD-card SPI, DDR3) can stall longer than the core's
  // default bus watchdog; mmc_wb answers unmapped addresses with Err, and every
  // slave terminates each access, so no bus watchdog is needed.
  // The core's L1I and L1D (8 KB each) cache the DDR3 window
  // (mmc_wb maps 0x1000_0000-0x2EFF_FFFF), which has no read or write side
  // effects, and refill from the SoC L2 over the line ports. With an L1D and
  // RAM_BYTES=0 the core issues cacheable loads early (pipelined) through the
  // L1D. Everything else (boot ROM, MMIO) uses the uncached ports.
  // The post-commit store buffer covers exactly the cacheable DDR3 window
  // (mmc_wb maps 0x1000_0000-0x2EFF_FFFF), which has no write side effects.
  // MMIO lies outside it, and MMIO accesses wait for the buffer to drain, so
  // buffered framebuffer stores reach L1D before the framebuffer clean starts.
  // Define DE10_STORE_BUFFER_BYTES=0 to disable it, or DE10_STORE_BUFFER_DEPTH
  // to resize it (simulator A/B builds).
`ifndef DE10_STORE_BUFFER_BYTES
  `define DE10_STORE_BUFFER_BYTES wishbone_pkg::DDR3_BYTES
`endif
`ifndef DE10_STORE_BUFFER_DEPTH
  `define DE10_STORE_BUFFER_DEPTH 4
`endif
  riscv_top #(
    .FETCH_LINES(1),
    .BUS_TIMEOUT(0),
    // Not exposed to Linux; W5500 uses PIO and Zicbom lacks outer-L2 support.
    .ZICBOZ(0),
    .ZICBOM(0),
    .CACHE_BASE(wishbone_pkg::DDR3_BASE),
    .CACHE_BYTES(wishbone_pkg::DDR3_BYTES),
    .L1I_LINES(512),
    .L1D_LINES(512),
    .STORE_BUFFER_BASE(wishbone_pkg::DDR3_BASE),
    .STORE_BUFFER_BYTES(`DE10_STORE_BUFFER_BYTES),
    .STORE_BUFFER_DEPTH(`DE10_STORE_BUFFER_DEPTH)
  ) cpu (
    .clock(clk),
    .reset(rst),
    .bus_inst_rsp(cpu_inst_rsp),
    .bus_inst_line_valid(bus_inst_line_valid),
    .bus_inst_line_data(cpu_inst_line),
    .bus_inst_req(bus_inst_req),
    .bus_data_rsp(bus_data_rsp),
    .bus_data_req(bus_data_req),
    .line_inst_req(cpu_line_inst_req),
    .line_inst_rsp(cpu_line_inst_rsp),
    .line_data_req(cpu_line_data_req),
    .line_data_rsp(cpu_line_data_rsp),
    .cache_flush_start(cache_flush_start),
    .cache_flush_done(cache_flush_done),
    .cache_clean_start(cache_clean_start),
    .cache_clean_first(cache_clean_first),
    .cache_clean_last(cache_clean_last),
    .cache_clean_done(cache_clean_done),
    .l1_events(l1_events),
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
