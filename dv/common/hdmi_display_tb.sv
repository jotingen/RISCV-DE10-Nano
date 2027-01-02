module hdmi_display_tb;
  timeunit 1ns;
  timeprecision 1ps;

  logic clk = 0, pclk = 0;
  always #6.667ns clk = !clk;
  always #10ns pclk = !pclk;
  logic rst = 1, prst = 1;
  wishbone_pkg::bus_req_t bus_req = '0;
  wishbone_pkg::bus_rsp_t bus_rsp;
  wishbone_pkg::dst_req_t mem_req;
  logic [7:0] mem_len;
  wishbone_pkg::dst_rsp_t mem_rsp = '0;
  logic clean_start, clean_done = 0, vblank_start, irq;
  logic [wishbone_pkg::DDR3_ADDR_W-1:4] clean_first, clean_last;
  logic tx_clk, tx_de, tx_hs, tx_vs, scl_oe, sda_oe;
  logic [23:0] tx_d;
  int cleans = 0;

  hdmi_display dut (.clk, .rst, .bus_req, .bus_rsp, .mem_req, .mem_len, .mem_rsp, .clean_start,
                    .clean_first, .clean_last, .clean_done, .vblank_start, .irq, .pclk, .prst,
                    .tx_clk, .tx_de, .tx_hs, .tx_vs, .tx_d, .tx_int_n(1'b1), .scl_oe, .sda_oe,
                    .sda_in(1'b0));

  function automatic logic [7:0] mem_byte(input logic [31:0] addr);
    return 8'(addr * 13 ^ (addr >> 8) ^ (addr >> 17));
  endfunction

  function automatic logic [31:0] swap(input logic [31:0] v);
    return {v[7:0], v[15:8], v[23:16], v[31:24]};
  endfunction

  // DDR3 burst responder: mem_len + 1 consecutive lines per request, a few
  // cycles of latency and random gaps between beats, data in bus (big-endian
  // word) order. The fetcher must not request again until the burst is done.
  logic bursting = 0;
  always @(posedge clk) begin
    logic [31:0] addr;
    int beats;
    mem_rsp <= '0;
    mem_rsp.Stall <= bursting;
    if (mem_req.Cyc && mem_req.Stb && !bursting) begin
      bursting <= 1;
      mem_rsp.Stall <= 1;
      addr = {mem_req.Adr[31:4], 4'b0};
      beats = int'(mem_len) + 1;
      repeat (2) @(posedge clk);
      for (int i = 0; i < beats; i++) begin
        while ($urandom_range(3, 0) == 0) begin
          mem_rsp.Ack <= 0;
          @(posedge clk);
        end
        if (mem_req.Stb) $fatal(1, "new display request during a burst");
        mem_rsp.Ack <= 1;
        for (int w = 0; w < 4; w++)
          for (int b = 0; b < 4; b++)
            mem_rsp.Data[w * 32 + 24 - b * 8 +: 8] <= mem_byte(addr + 16 * i + 4 * w + b);
        @(posedge clk);
      end
      mem_rsp.Ack <= 0;
      mem_rsp.Stall <= 0;
      bursting <= 0;
    end
  end

  always @(posedge clk)
    if (clean_start) begin
      cleans++;
      repeat (20) @(posedge clk);
      clean_done <= 1;
      @(posedge clk);
      clean_done <= 0;
    end

  task automatic access(input bit we, input logic [15:0] offset, input logic [31:0] data,
                        output logic [31:0] result, output bit err);
    @(negedge clk);
    bus_req = '{Cyc: 1, Stb: 1, We: we, Adr: {16'h0, offset}, Sel: 4'hF, Data: swap(data),
                default: '0};
    @(negedge clk);
    bus_req = '0;
    while (!bus_rsp.Ack && !bus_rsp.Err) @(negedge clk);
    result = swap(bus_rsp.Data);
    err = bus_rsp.Err;
  endtask

  task automatic wr(input logic [15:0] offset, input logic [31:0] data, input bit expect_err = 0);
    logic [31:0] unused;
    bit err;
    access(1, offset, data, unused, err);
    if (err != expect_err) $fatal(1, "write %h to %h: err=%0d", data, offset, err);
  endtask

  task automatic rd(input logic [15:0] offset, output logic [31:0] data);
    bit err;
    access(0, offset, '0, data, err);
    if (err) $fatal(1, "read of %h failed", offset);
  endtask

  function automatic logic [23:0] expect_pixel(input logic [31:0] base, input int stride,
                                               input bit xrgb, input int x, input int y);
    logic [31:0] a;
    logic [15:0] p;
    a = base - wishbone_pkg::DDR3_BASE + y * stride + x * (xrgb ? 4 : 2);
    if (xrgb) return {mem_byte(a + 2), mem_byte(a + 1), mem_byte(a)};
    p = {mem_byte(a + 1), mem_byte(a)};
    return {p[15:11], p[15:13], p[10:5], p[10:9], p[4:0], p[4:2]};
  endfunction

  // Capture one full frame (from the end of vsync) and compare every pixel.
  task automatic check_frame(input logic [31:0] base, input int w, input int h, input int stride,
                             input bit xrgb, input int scale, input logic [23:0] border);
    int x, y, x0, y0, errors, lines, hs_period, count;
    logic [23:0] want;
    bit prev_hs;
    x0 = (640 - w * scale) / 2;
    y0 = (480 - h * scale) / 2;
    @(negedge tx_vs);
    @(posedge tx_vs);
    x = 0; y = -1; errors = 0; lines = 0; prev_hs = 1; count = 0; hs_period = 0;
    while (y < 480) begin
      @(posedge tx_clk);
      count++;
      if (prev_hs && !tx_hs) begin
        if (hs_period != 0 && count - hs_period != 800) $fatal(1, "line length %0d", count - hs_period);
        hs_period = count;
      end
      prev_hs = tx_hs;
      if (!tx_de) begin
        if (x != 0) begin
          if (x != 640) $fatal(1, "line %0d had %0d pixels", y, x);
          x = 0;
          lines++;
          if (lines == 480) break;
        end
        continue;
      end
      if (x == 0) y++;
      if (x >= x0 && x < x0 + w * scale && y >= y0 && y < y0 + h * scale)
        want = expect_pixel(base, stride, xrgb, (x - x0) / scale, (y - y0) / scale);
      else
        want = border;
      if (tx_d !== want && errors++ < 5)
        $display("pixel (%0d,%0d) = %h, want %h", x, y, tx_d, want);
      x++;
    end
    if (errors != 0 || lines != 480) $fatal(1, "%0d pixel errors, %0d lines", errors, lines);
  endtask

  initial begin
    logic [31:0] value;
    repeat (4) @(negedge pclk);
    prst = 0;
    repeat (8) @(negedge clk);
    rst = 0;

    wr(16'h0010, {16'd200, 16'd320});
    wr(16'h0014, 640);
    wr(16'h001C, 24'h123456);
    rd(16'h0020, value);
    if (value != 0 || irq) $fatal(1, "INT_STATUS at reset %h", value);
    wr(16'h0024, 32'h2);
    wr(16'h000C, 32'h1000_0004, 1);
    wr(16'h000C, 32'h1000_0000);
    wr(16'h000C, 32'h1000_0000, 1);
    wr(16'h0000, 32'h5);
    wait (irq);
    rd(16'h0004, value);
    if (value[0]) $fatal(1, "flip-done irq while the flip is pending");
    rd(16'h0020, value);
    if (value[1:0] != 2'b11) $fatal(1, "INT_STATUS after flip %h", value);
    wr(16'h0020, 32'h2);
    @(negedge clk);
    if (irq) $fatal(1, "flip-done irq not cleared");
    wr(16'h0024, 32'h1);
    @(negedge clk);
    if (!irq) $fatal(1, "vblank irq missing");
    wr(16'h0020, 32'h1);
    wr(16'h0024, 32'h0);
    rd(16'h0020, value);
    if (value[0]) $fatal(1, "vblank status not cleared");
    rd(16'h0008, value);
    if (value != 32'h1000_0000 || cleans != 1) $fatal(1, "flip: front %h, %0d cleans", value, cleans);
    if (dut.clean_first != 0 || dut.clean_last != (200 * 640) / 16 - 1)
      $fatal(1, "clean range %h..%h", dut.clean_first, dut.clean_last);
    check_frame(32'h1000_0000, 320, 200, 640, 0, 2, 24'h123456);

    wr(16'h0010, {16'd120, 16'd160});
    wr(16'h0014, 1024);
    wr(16'h0000, 32'h3);
    wr(16'h000C, 32'h1004_0010);
    do rd(16'h0004, value); while (value[0]);
    check_frame(32'h1004_0010, 160, 120, 1024, 1, 1, 24'h123456);

    // Top of the 496 MiB window: offsets need all DDR3_ADDR_W bits.
    wr(16'h000C, 32'h2EFF_0000, 1);
    wr(16'h000C, 32'h2EFE_0000);
    do rd(16'h0004, value); while (value[0]);
    if (dut.clean_first != 'h1EFE000 || dut.clean_last != 'h1EFE000 + (120 * 1024) / 16 - 1)
      $fatal(1, "high clean range %h..%h", dut.clean_first, dut.clean_last);
    check_frame(32'h2EFE_0000, 160, 120, 1024, 1, 1, 24'h123456);

    rd(16'h0004, value);
    if (value[2]) $fatal(1, "line fetch underflow");
    while (!value[3]) begin
      repeat (1000) @(negedge clk);
      rd(16'h0004, value);
    end
    if (value[4]) $fatal(1, "ADV7513 setup reported a NACK");
    rd(16'h0018, value);
    $display("PASS hdmi_display_tb (%0d frames)", value);
    $finish;
  end

  initial begin
    #200ms;
    $fatal(1, "timeout");
  end
endmodule
