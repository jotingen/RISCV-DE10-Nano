module de10_peripherals_tb;
  timeunit 1ns;
  timeprecision 1ps;
  import wishbone_pkg::*;

  localparam int BAUD = 16;
  localparam logic [7:0] TEST_BYTE = 8'ha7;
  logic clk = 0, rst = 1;
  always #5 clk = !clk;

  typedef enum {LED_PORT, KEYS_PORT, UART_PORT} target_t;
  bus_req_t req, led_req, keys_req, uart_req;
  bus_rsp_t rsp, led_rsp, keys_rsp, uart_rsp;
  logic [7:0] leds;
  logic [1:0] key_n = '1;
  logic txd, cts = 0, rts, irq, keys_irq;
  riscv_pkg::ras_error_t uart_ras_error;
  logic aux_tx_valid, aux_rx_valid, aux_rx_ready;
  logic [7:0] aux_tx_data, aux_rx_data;
  logic r_ena = 0, r_val, t_ena = 0, t_dav;
  logic [7:0] r_dat, t_dat = '0;

  mmc_wb bus_mux (
    .clk(clk), .rst(rst),
    .riscv_mmc_flat_i(req), .mmc_riscv_flat_o(rsp),
    .mmc_led_flat_o(led_req), .led_mmc_flat_i(led_rsp),
    .mmc_keys_flat_o(keys_req), .keys_mmc_flat_i(keys_rsp),
    .mmc_uart_flat_o(uart_req), .uart_mmc_flat_i(uart_rsp),
    .mmc_mem_flat_o(), .mem_mmc_flat_i('0),
    .mmc_ddr3_flat_o(), .ddr3_mmc_flat_i('0),
    .mmc_ddr3cntl_flat_o(), .ddr3cntl_mmc_flat_i('0),
    .mmc_sdcard_flat_o(), .sdcard_mmc_flat_i('0),
    .mmc_display_o(), .display_mmc_i('0),
    .mmc_debug_flat_o(), .debug_mmc_flat_i('0),
    .mmc_sys_flat_o(), .sys_mmc_flat_i('0)
  );

  led led_dut (
    .clk(clk), .rst(rst), .LED(leds),
    .bus_req(led_req), .bus_rsp(led_rsp)
  );
  keys #(.DEBOUNCE_CYCLES(4)) keys_dut (
    .clk(clk), .rst(rst), .KEY(key_n),
    .bus_req(keys_req), .bus_rsp(keys_rsp), .irq(keys_irq)
  );
  uart uart_dut (
    .clk(clk), .rst(rst), .TXD(txd), .RXD(txd), .CTS(cts), .RTS(rts),
    .GND(), .IRQ(irq),
    .aux_tx_valid(aux_tx_valid), .aux_tx_data(aux_tx_data),
    .aux_rx_valid(aux_rx_valid), .aux_rx_data(aux_rx_data), .aux_rx_ready(aux_rx_ready),
    .bus_req(uart_req), .bus_rsp(uart_rsp), .ras_error(uart_ras_error)
  );
  // The JTAG UART FIFOs, with the testbench acting as the JTAG host.
  jtag_uart_fifo #(.LOG2_DEPTH(2)) jtag_fifo (
    .clk(clk), .rst(rst),
    .tx_valid(aux_tx_valid), .tx_data(aux_tx_data),
    .rx_valid(aux_rx_valid), .rx_data(aux_rx_data), .rx_ready(aux_rx_ready),
    .r_ena(r_ena), .r_val(r_val), .r_dat(r_dat),
    .t_ena(t_ena), .t_dat(t_dat), .t_dav(t_dav)
  );

  // A decode error must terminate with Err alone, never Ack together with Err.
  task automatic expect_err(logic [31:0] addr);
    @(negedge clk);
    req = '{Cyc: 1, Stb: 1, We: 0, Adr: addr, Sel: 4'b1111, default: '0};
    @(negedge clk);
    while (!(rsp.Ack || rsp.Err || rsp.Rty)) @(negedge clk);
    assert (rsp.Err && !rsp.Ack && !rsp.Rty)
      else $fatal(1, "Expected an Err-only response at %h", addr);
    req = '0;
  endtask

  task automatic transfer(target_t device, logic write_en, logic [31:0] addr,
                          logic [3:0] lanes, logic [31:0] data,
                          logic [31:0] expected_data = '0);
    logic [31:0] base;
    @(negedge clk);
    case (device)
      LED_PORT: base = 32'hc000_0000;
      KEYS_PORT: base = 32'hc100_0000;
      UART_PORT: base = 32'hc304_0000;
    endcase
    req = '{Cyc: 1, Stb: 1, We: write_en, Adr: base + addr, Sel: lanes, Data: data,
            Tga: 1, Tgd: 0, Tgc: 4'ha};
    @(negedge clk);
    assert (rsp.Ack && !rsp.Err && !rsp.Rty && {rsp.Tga, rsp.Tgd, rsp.Tgc} == 6'b10_1010)
      else $fatal(1, "Invalid Wishbone response at %0d:%h", device, addr);
    if (!write_en)
      assert (rsp.Data == expected_data)
        else $fatal(1, "Read at %0d:%h returned %h, expected %h", device, addr, rsp.Data, expected_data);
    req = '0;
  endtask

  initial begin
    req = '0;
    repeat (3) @(negedge clk);
    rst = 0;
    assert (leds == 8'haa) else $fatal(1, "Wrong reset LED value");
    transfer(LED_PORT, 1, 0, 4'b0001, 32'h0000_0012);
    transfer(LED_PORT, 0, 0, 4'b1000, '0, 32'haa00_0000);
    transfer(LED_PORT, 1, 0, 4'b1000, 32'h3500_0000);
    transfer(LED_PORT, 0, 0, 4'b1000, '0, 32'h3500_0000);

    key_n = 2'b01;
    transfer(KEYS_PORT, 0, 4, 4'b1000, '0, '0);
    repeat (8) @(negedge clk);
    transfer(KEYS_PORT, 0, 0, 4'b1000, '0, '0);
    transfer(KEYS_PORT, 0, 4, 4'b1000, '0, 32'h0100_0000);

    // Altera PIO window: KEY1's press was captured; IRQ_MASK gates the
    // interrupt and EDGECAPTURE is write-1-to-clear. Release is captured too.
    transfer(KEYS_PORT, 0, 'h10, 4'b1111, '0, 32'h0200_0000);
    transfer(KEYS_PORT, 0, 'h14, 4'b1111, '0, '0);
    transfer(KEYS_PORT, 0, 'h1C, 4'b1111, '0, 32'h0200_0000);
    assert (!keys_irq) else $fatal(1, "Keys interrupt raised while masked");
    transfer(KEYS_PORT, 1, 'h18, 4'b1111, 32'h0200_0000);
    transfer(KEYS_PORT, 0, 'h18, 4'b1111, '0, 32'h0200_0000);
    assert (keys_irq) else $fatal(1, "Keys interrupt missing for KEY1 press");
    transfer(KEYS_PORT, 1, 'h1C, 4'b1111, 32'h0200_0000);
    repeat (2) @(negedge clk);
    assert (!keys_irq) else $fatal(1, "Keys interrupt not cleared by EDGECAPTURE write");
    transfer(KEYS_PORT, 0, 'h1C, 4'b1111, '0, '0);
    key_n = 2'b11;
    repeat (16) @(negedge clk);
    assert (keys_irq) else $fatal(1, "Keys interrupt missing for KEY1 release");
    transfer(KEYS_PORT, 0, 'h10, 4'b1111, '0, '0);
    transfer(KEYS_PORT, 1, 'h1C, 4'b1111, 32'h0300_0000);
    transfer(KEYS_PORT, 1, 'h18, 4'b1111, '0);
    repeat (2) @(negedge clk);
    assert (!keys_irq) else $fatal(1, "Keys interrupt stuck");

    // 16550 setup: divisor 16 (one bit per 16 clocks), 8 data bits, even parity.
    transfer(UART_PORT, 1, 'h0C, 4'b1000, 32'h8000_0000);
    transfer(UART_PORT, 1, 'h00, 4'b1000, 32'h1000_0000);
    transfer(UART_PORT, 1, 'h04, 4'b1000, 32'h0000_0000);
    transfer(UART_PORT, 0, 'h00, 4'b1111, '0, 32'h1000_0000);
    transfer(UART_PORT, 1, 'h0C, 4'b1111, 32'h1B00_0000);
    transfer(UART_PORT, 0, 'h0C, 4'b1000, '0, 32'h1B00_0000);
    transfer(UART_PORT, 1, 'h08, 4'b1000, 32'h0700_0000);
    transfer(UART_PORT, 1, 'h04, 4'b1000, 32'h0100_0000);
    transfer(UART_PORT, 0, 'h08, 4'b1000, '0, 32'hC100_0000);
    transfer(UART_PORT, 1, 'h1C, 4'b1000, 32'h5A00_0000);
    transfer(UART_PORT, 0, 'h1C, 4'b1000, '0, 32'h5A00_0000);
    transfer(UART_PORT, 1, 'h00, 4'b1000, 32'ha700_0000);
    repeat (BAUD) @(negedge clk);
    assert (txd && !irq) else $fatal(1, "UART ignored CTS");
    transfer(UART_PORT, 0, 'h14, 4'b1000, '0, 32'h0000_0000);
    cts = 1;
    @(negedge txd);
    repeat (BAUD / 2) @(negedge clk);
    assert (!txd) else $fatal(1, "Missing UART start bit");
    for (int bit_idx = 0; bit_idx < 8; bit_idx++) begin
      repeat (BAUD) @(negedge clk);
      assert (txd == TEST_BYTE[bit_idx])
        else $fatal(1, "Wrong UART data bit %0d", bit_idx);
    end
    repeat (BAUD) @(negedge clk);
    assert (txd) else $fatal(1, "Wrong UART parity bit");
    repeat (BAUD + 4) @(negedge clk);
    assert (txd && irq && !rts) else $fatal(1, "UART loopback stop bit or RX interrupt missing");
    // The receiver samples mid stop bit, so the transmitter is still busy (TEMT=0).
    transfer(UART_PORT, 0, 'h14, 4'b1000, '0, 32'h2100_0000);
    transfer(UART_PORT, 0, 'h08, 4'b1000, '0, 32'hC400_0000);
    transfer(UART_PORT, 0, 'h00, 4'b1000, '0, 32'ha700_0000);
    assert (!irq) else $fatal(1, "UART RX interrupt stuck after reading the FIFO");
    transfer(UART_PORT, 0, 'h14, 4'b1000, '0, 32'h6000_0000);
    expect_err(32'hc304_0020);
    expect_err(32'h3000_0000);

    cts = 0;
    repeat (16) transfer(UART_PORT, 1, 0, 4'b1000, 32'ha700_0000);
    @(negedge clk);
    req = '{Cyc: 1, Stb: 1, We: 1, Adr: 32'hc304_0000, Sel: 4'b1000,
            Data: 32'hff00_0000, default: '0};
    #1;
    assert (rsp.Stall && !rsp.Ack) else $fatal(1, "Full UART TX FIFO accepted another byte");
    @(negedge clk);
    req = '0;
    transfer(UART_PORT, 0, 'h14, 4'b1000, '0, '0);

    // A transmit FIFO reset empties THR; enabling ETBEI then raises THRE,
    // which reading IIR clears.
    transfer(UART_PORT, 1, 'h08, 4'b1000, 32'h0700_0000);
    transfer(UART_PORT, 0, 'h14, 4'b1000, '0, 32'h6000_0000);
    transfer(UART_PORT, 1, 'h04, 4'b1000, 32'h0200_0000);
    assert (irq) else $fatal(1, "UART THRE interrupt missing");
    transfer(UART_PORT, 0, 'h08, 4'b1000, '0, 32'hC200_0000);
    transfer(UART_PORT, 0, 'h08, 4'b1000, '0, 32'hC100_0000);
    assert (!irq) else $fatal(1, "UART THRE interrupt not cleared by IIR read");

    // Internal loopback ignores CTS, keeps TXD idle and receives the byte.
    transfer(UART_PORT, 1, 'h04, 4'b1000, 32'h0000_0000);
    transfer(UART_PORT, 1, 'h10, 4'b1000, 32'h1000_0000);
    transfer(UART_PORT, 1, 'h00, 4'b1000, 32'h3C00_0000);
    repeat (12 * BAUD) begin
      @(negedge clk);
      assert (txd) else $fatal(1, "UART TXD active in loopback");
    end
    transfer(UART_PORT, 0, 'h14, 4'b1000, '0, 32'h6100_0000);
    transfer(UART_PORT, 0, 'h00, 4'b1000, '0, 32'h3C00_0000);

    // JTAG console: only the serially transmitted A7 was mirrored to the host
    // (the CTS-blocked bytes were reset and loopback is not mirrored), and a
    // host byte arrives through RBR without error flags.
    @(negedge clk);
    r_ena = 1;
    @(negedge clk);
    r_ena = 0;
    assert (r_val && r_dat == TEST_BYTE) else $fatal(1, "JTAG UART missed the TX byte");
    r_ena = 1;
    @(negedge clk);
    r_ena = 0;
    assert (!r_val) else $fatal(1, "JTAG UART mirrored an unexpected byte");
    transfer(UART_PORT, 1, 'h10, 4'b1000, 32'h0000_0000);
    assert (t_dav) else $fatal(1, "JTAG UART host FIFO not ready");
    @(negedge clk);
    {t_ena, t_dat} = {1'b1, 8'h5C};
    @(negedge clk);
    t_ena = 0;
    repeat (2) @(negedge clk);
    transfer(UART_PORT, 0, 'h14, 4'b1000, '0, 32'h6100_0000);
    transfer(UART_PORT, 0, 'h00, 4'b1000, '0, 32'h5C00_0000);
    transfer(UART_PORT, 0, 'h14, 4'b1000, '0, 32'h6000_0000);
    $finish;
  end

  initial begin
    #50000;
    $fatal(1, "Peripheral test timed out");
  end
endmodule
