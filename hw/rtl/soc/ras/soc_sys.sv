// System block: interrupt controllers, RAS banks and Ethernet SPI on one Wishbone port.
//
//   0x0200_0000  CLINT (riscv_clint, SiFive layout; mtime advances on mtime_tick)
//   0x0C00_0000  PLIC  (plic, SiFive layout, context 0 = hart 0 M-mode, 1 = S-mode)
//   0xC600_0000  RERI error bank 0: hart (sv-riscv core events)
//   0xC600_1000  RERI error bank 1: SoC (peripheral events, soc_ras_pkg codes)
//   0xC700_0000  Ethernet PIO SPI (50 MHz peripheral clock)
//
// PLIC sources: 1 UART, 2-4 hart bank low/high/platform RAS signal, 5-7 SoC
// bank low/high/platform RAS signal, 8 SPI watermark, 9 W5500 INTn, 10 SD host,
// 11 HDMI display, 12 keys (KEY1). All sources are level-sensitive.
// The address arrives undecoded; the port's byte-reversed lanes are swapped
// back for the native slaves.
module soc_sys (
  input logic clk,
  input logic rst,
  input logic periph_clk,
  input logic periph_rst,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  input riscv_pkg::ras_error_t hart_ras_error,
  input riscv_pkg::ras_error_t uart_ras_error,
  input riscv_pkg::ras_error_t ddr3_ras_error,
  input riscv_pkg::ras_error_t sdcard_ras_error,
  input logic uart_irq,
  input logic sdcard_irq,
  input logic display_irq,
  input logic keys_irq,
  input logic eth_miso, eth_int_n,
  output logic eth_sck, eth_mosi, eth_cs_n, eth_reset_n,
  input logic mtime_tick,
  output logic [63:0] mtime,
  output logic irq_software,
  output logic irq_timer,
  output logic irq_external,
  output logic irq_supervisor_external
);
  wishbone_pkg::bus_req_t native_req, clint_req, plic_req, hart_reri_req, soc_reri_req;
  wishbone_pkg::bus_rsp_t clint_rsp, plic_rsp, hart_reri_rsp, soc_reri_rsp, native_rsp;
  wishbone_pkg::bus_req_t spi_req, spi_req_p;
  wishbone_pkg::bus_rsp_t spi_rsp, spi_rsp_p;
  riscv_pkg::ras_error_t soc_ras_error, hart_ras_error_q;
  logic hart_low, hart_high, hart_platform, soc_low, soc_high, soc_platform;
  logic spi_irq_p, spi_irq, eth_irq;

  always_comb begin
    native_req = bus_req;
    native_req.Sel = {bus_req.Sel[0], bus_req.Sel[1], bus_req.Sel[2], bus_req.Sel[3]};
    native_req.Data = {bus_req.Data[7:0], bus_req.Data[15:8],
                       bus_req.Data[23:16], bus_req.Data[31:24]};

    clint_req = native_req;
    plic_req = native_req;
    hart_reri_req = native_req;
    soc_reri_req = native_req;
    spi_req = native_req;
    clint_req.Stb = bus_req.Stb && bus_req.Adr[31:16] == 16'h0200;
    plic_req.Stb = bus_req.Stb && bus_req.Adr[31:26] == 6'b0000_11;
    hart_reri_req.Stb = bus_req.Stb && bus_req.Adr[31:12] == 20'hC6000;
    soc_reri_req.Stb = bus_req.Stb && bus_req.Adr[31:12] == 20'hC6001;
    spi_req.Stb = bus_req.Stb && bus_req.Adr[31:12] == 20'hC7000;

    // Each slave answers only its own strobe, so the responses can be ORed.
    native_rsp = clint_rsp | plic_rsp | hart_reri_rsp | soc_reri_rsp | spi_rsp;
    native_rsp.Stall = spi_req.Stb && spi_rsp.Stall;
    bus_rsp = native_rsp;
    bus_rsp.Data = {native_rsp.Data[7:0], native_rsp.Data[15:8],
                    native_rsp.Data[23:16], native_rsp.Data[31:24]};

    soc_ras_error = riscv_pkg::ras_merge(
      riscv_pkg::ras_merge(uart_ras_error, ddr3_ras_error), sdcard_ras_error);
  end

  // Do not post SPI writes: clearing IE must reach the device before the
  // handler completes the interrupt at the PLIC.
  wb_cdc #(.POST_WRITES(1'b0)) spi_cdc (
    .s_clk(clk), .s_rst(rst), .s_req(spi_req), .s_rsp(spi_rsp),
    .m_clk(periph_clk), .m_rst(periph_rst), .m_req(spi_req_p), .m_rsp(spi_rsp_p)
  );

  de10_pio_spi eth_spi (
    .clk(periph_clk), .rst(periph_rst), .bus_req(spi_req_p), .bus_rsp(spi_rsp_p),
    .sck(eth_sck), .mosi(eth_mosi), .miso(eth_miso), .cs_n(eth_cs_n),
    .eth_reset_n(eth_reset_n), .irq(spi_irq_p)
  );

  bit_sync spi_irq_sync (.clk(clk), .d(spi_irq_p), .q(spi_irq));
  bit_sync eth_irq_sync (.clk(clk), .d(eth_reset_n && !eth_int_n), .q(eth_irq));

  // The hart error comes combinationally from deep in the core (bus stall to
  // LSU error merge); register it so that path ends before the RERI bank.
  always_ff @(posedge clk) begin
    if (rst) hart_ras_error_q <= '0;
    else hart_ras_error_q <= hart_ras_error;
  end

  riscv_clint clint (
    .clock(clk),
    .reset(rst),
    .tick(mtime_tick),
    .bus_req(clint_req),
    .bus_rsp(clint_rsp),
    .mtime(mtime),
    .irq_software(irq_software),
    .irq_timer(irq_timer)
  );

  plic #(
    .NSRC(12),
    .NCTX(2)
  ) plic (
    .clock(clk),
    .reset(rst),
    .bus_req(plic_req),
    .bus_rsp(plic_rsp),
    .src({keys_irq, display_irq, sdcard_irq, eth_irq, spi_irq, soc_platform, soc_high, soc_low,
          hart_platform, hart_high, hart_low, uart_irq}),
    .irq({irq_supervisor_external, irq_external})
  );

  riscv_reri #(
    .INST_ID(16'd0)
  ) hart_reri (
    .clock(clk),
    .reset(rst),
    .bus_req(hart_reri_req),
    .bus_rsp(hart_reri_rsp),
    .ras_error(hart_ras_error_q),
    .mtime(mtime),
    .ras_signal_low(hart_low),
    .ras_signal_high(hart_high),
    .ras_signal_platform(hart_platform)
  );

  riscv_reri #(
    .INST_ID(16'd1)
  ) soc_reri (
    .clock(clk),
    .reset(rst),
    .bus_req(soc_reri_req),
    .bus_rsp(soc_reri_rsp),
    .ras_error(soc_ras_error),
    .mtime(mtime),
    .ras_signal_low(soc_low),
    .ras_signal_high(soc_high),
    .ras_signal_platform(soc_platform)
  );
endmodule
