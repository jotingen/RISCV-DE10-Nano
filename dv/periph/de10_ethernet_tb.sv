module de10_ethernet_tb;
  timeunit 1ns;
  timeprecision 1ps;
  import wishbone_pkg::*;

  localparam logic [31:0] SPI = 32'hc700_0000, PLIC = 32'h0c00_0000;
  localparam logic [31:0] CLAIM = PLIC + 'h201004, ENABLE = PLIC + 'h2080;
  localparam logic [31:0] DIV = SPI, MODE = SPI + 4, CSDEF = SPI + 'h14,
    CSMODE = SPI + 'h18, FMT = SPI + 'h40, TX = SPI + 'h48, RX = SPI + 'h4c,
    TXMARK = SPI + 'h50, RXMARK = SPI + 'h54, IE = SPI + 'h70, IP = SPI + 'h74;

  logic clk = 0, pclk = 0, rst = 1, prst = 1;
  always #7.7ns clk = !clk;
  always #10ns pclk = !pclk;
  bus_req_t req = '0, sys_req;
  bus_rsp_t rsp, sys_rsp;
  logic sck, mosi, miso, cs_n, eth_reset_n, int_n = 1, supervisor_irq;
  logic [7:0] host_bytes [11];
  logic [7:0] chip_tx;
  int num_bytes = 0, bit_index = 0, messages = 0;
  time last_edge;

  mmc_wb data_bus (
    .clk, .rst, .riscv_mmc_flat_i(req), .mmc_riscv_flat_o(rsp),
    .mmc_mem_flat_o(), .mem_mmc_flat_i('0), .mmc_ddr3_flat_o(), .ddr3_mmc_flat_i('0),
    .mmc_ddr3cntl_flat_o(), .ddr3cntl_mmc_flat_i('0), .mmc_led_flat_o(), .led_mmc_flat_i('0),
    .mmc_keys_flat_o(), .keys_mmc_flat_i('0), .mmc_uart_flat_o(), .uart_mmc_flat_i('0),
    .mmc_sdcard_flat_o(), .sdcard_mmc_flat_i('0), .mmc_debug_flat_o(), .debug_mmc_flat_i('0),
    .mmc_display_o(), .display_mmc_i('0), .mmc_sys_flat_o(sys_req), .sys_mmc_flat_i(sys_rsp)
  );

  soc_sys sys (
    .clk, .rst, .periph_clk(pclk), .periph_rst(prst), .bus_req(sys_req), .bus_rsp(sys_rsp),
    .hart_ras_error('0), .uart_ras_error('0), .ddr3_ras_error('0), .sdcard_ras_error('0),
    .uart_irq(1'b0), .sdcard_irq(1'b0), .display_irq(1'b0), .keys_irq(1'b0), .mtime_tick(1'b0), .mtime(), .irq_software(), .irq_timer(), .irq_external(),
    .irq_supervisor_external(supervisor_irq), .eth_int_n(int_n), .eth_reset_n,
    .eth_sck(sck), .eth_mosi(mosi), .eth_miso(miso), .eth_cs_n(cs_n)
  );

  function automatic logic [31:0] swap(input logic [31:0] x);
    return {x[7:0], x[15:8], x[23:16], x[31:24]};
  endfunction

  task automatic access_bus(input bit write, input logic [31:0] address, data,
                            output logic [31:0] result, input bit expect_err = 0);
    @(negedge clk);
    req = '{Cyc: 1, Stb: 1, We: write, Adr: address, Sel: '1, Data: swap(data), default: '0};
    do @(posedge clk); while (rsp.Stall);
    @(negedge clk);
    req.Stb = 0;
    while (!rsp.Ack && !rsp.Err) @(negedge clk);
    if (rsp.Err !== expect_err || rsp.Ack === expect_err)
      $fatal(1, "unexpected Wishbone response for %h", address);
    result = swap(rsp.Data);
    req = '0;
  endtask

  task automatic wr(input logic [31:0] address, data);
    logic [31:0] unused;
    access_bus(1, address, data, unused);
  endtask

  task automatic check_reg(input logic [31:0] address, expected);
    logic [31:0] result;
    access_bus(0, address, 0, result);
    if (result !== expected)
      $fatal(1, "register %h: got %h expected %h", address, result, expected);
  endtask

  task automatic wait_pending(input logic [31:0] mask);
    logic [31:0] result;
    do access_bus(0, IP, 0, result); while ((result & mask) == 0);
  endtask

  // Mode 0 and 3 both sample on rising SCK. Return a version byte after
  // the W5500 three-byte header, then a different byte per subsequent clocked byte.
  always @(negedge cs_n) begin
    num_bytes = 0;
    bit_index = 0;
    miso = 0;
    last_edge = $time;
  end

  always @(sck) if (cs_n === 0) begin
    if ($time - last_edge < 60ns) $fatal(1, "SPI clock faster than configured divisor");
    last_edge = $time;
    if (sck) begin
      if (num_bytes >= 11) $fatal(1, "too many SPI bytes");
      host_bytes[num_bytes][7 - bit_index] = mosi;
      bit_index++;
      if (bit_index == 8) begin
        bit_index = 0;
        num_bytes++;
      end
    end else begin
      chip_tx = num_bytes < 3 ? 0 : 8'(num_bytes + 1);
      miso = chip_tx[7 - bit_index];
    end
  end

  always @(posedge cs_n) if (eth_reset_n) begin
    if (bit_index != 0 || num_bytes != (messages == 0 ? 4 : 11))
      $fatal(1, "CS glitched or released before transfer completion");
    messages++;
  end

  initial begin
    logic [31:0] unused;
    repeat (8) @(negedge clk);
    rst = 0;
    @(negedge pclk);
    prst = 0;
    repeat (49_999) @(negedge pclk);
    if (eth_reset_n !== 0 || cs_n !== 1 || sck !== 0) $fatal(1, "unsafe reset pins");
    @(negedge pclk);
    if (eth_reset_n !== 1) $fatal(1, "module reset did not release");

    access_bus(0, SPI + 'h1000, 0, unused, 1);
    wr(CSDEF, '1);
    check_reg(CSDEF, 1);
    check_reg(RX, 32'h8000_0000);
    wr(DIV, 2);
    wr(TXMARK, 1);
    wr(PLIC + 8 * 4, 1);
    wr(PLIC + 9 * 4, 1);
    wr(ENABLE, 'h300);

    for (int mode = 0; mode <= 3; mode += 3) begin
      wr(MODE, 32'(mode));
      wr(CSMODE, 2);
      wr(FMT, 'h80008); // transmit-only W5500 version-register read header
      wr(TX, 0);
      wr(TX, 'h39);
      wr(TX, 0);
      wr(IE, 1);
      wait (supervisor_irq);
      check_reg(CLAIM, 8);
      wr(IE, 0);
      wr(CLAIM, 8);
      if (num_bytes != 3 || cs_n) $fatal(1, "TX watermark early or CS not held");
      check_reg(RX, 32'h8000_0000);

      wr(FMT, 'h80000); // receive using dummy bytes, without releasing CS
      wr(RXMARK, mode == 0 ? 0 : 7);
      for (int i = 0; i < (mode == 0 ? 1 : 8); i++) wr(TX, 0);
      if (mode == 0) begin
        wait_pending(2);
      end else begin
        wr(IE, 2);
        wait (supervisor_irq);
        check_reg(CLAIM, 8);
        if (num_bytes != 11) $fatal(1, "RX watermark before eight queued replies");
        wr(IE, 0);
        wr(CLAIM, 8);
      end
      for (int i = 0; i < (mode == 0 ? 1 : 8); i++) check_reg(RX, 32'(4 + i));
      check_reg(RX, 32'h8000_0000);
      wr(CSMODE, 0);
      if (host_bytes[0] !== 0 || host_bytes[1] !== 'h39 || host_bytes[2] !== 0)
        $fatal(1, "incorrect W5500 address/control bits");
      for (int i = 3; i < num_bytes; i++)
        if (host_bytes[i] !== 0) $fatal(1, "incorrect receive dummy byte");
      check_reg(CLAIM, 0);
    end
    if (messages != 2) $fatal(1, "SPI transactions did not close");

    int_n = 0;
    wait (supervisor_irq);
    check_reg(CLAIM, 9);
    wr(CLAIM, 9);
    wait (supervisor_irq);
    check_reg(CLAIM, 9);
    int_n = 1;
    repeat (5) @(negedge clk);
    wr(CLAIM, 9);
    check_reg(CLAIM, 0);
    $display("PASS: DE10-Nano W5500 SPI and PLIC integration");
    $finish;
  end

  initial begin
    #2ms;
    $fatal(1, "timeout");
  end
endmodule
