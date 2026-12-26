`include "dv/soc/soc_header.svh"

module soc_unit_test;
  `include "dv/soc/soc_setup.svh"

  defparam de10nano.mem.ram.altsyncram_component.init_file =
    {`REPO_ROOT, "/build/sw/tests/onchip/09_framebuffer.32.mif"};

  logic [15:0] spi_word;
  int bit_count, falling_count;
  int contentions;
  logic [16:0] seen[$];

  always @(posedge SCLK) if (LCD_CS === 1'b0) begin
    spi_word = {spi_word[14:0], MOSI};
    bit_count++;
  end
  always @(negedge SCLK) if (LCD_CS === 1'b0) falling_count++;
  always @(posedge LCD_CS) begin
    if (bit_count != 0) begin
      if (bit_count != 16 || falling_count != 16)
        $fatal(1, "LCD word had %0d rising and %0d falling SCK edges", bit_count, falling_count);
      seen.push_back({LCD_DC, spi_word});
    end
    bit_count = 0;
    falling_count = 0;
  end
  always @(posedge clk)
    if (de10nano.cache_ddr3_req.Cyc && seen.size() > 3 && seen.size() < 22)
      contentions++;
  always @(posedge ddr3_clk)
    if (de10nano.ddr3_avl_write_req && !de10nano.ddr3_avl_waitrequest &&
        de10nano.ddr3_avl_addr == 26'h21300b7)
      $fatal(1, "Framebuffer clean wrote back unrelated dirty data");

  `SVUNIT_TESTS_BEGIN
  `SVTEST(SOC_09_FRAMEBUFFER)
    logic [16:0] expected [34] = '{
      17'h00036, 17'h10028, 17'h00029,
      17'h0002a, 17'h10000, 17'h10007, 17'h10000, 17'h1000a,
      17'h0002b, 17'h10000, 17'h10003, 17'h10000, 17'h10004, 17'h0002c,
      17'h1f800, 17'h107e0, 17'h1001f, 17'h1ffff, 17'h11234, 17'h15678, 17'h1abcd, 17'h14321,
      17'h0002a, 17'h10000, 17'h10002, 17'h10000, 17'h10002,
      17'h0002b, 17'h10000, 17'h10006, 17'h10000, 17'h10006, 17'h0002c, 17'h1aa99
    };
    cycleCount = 0;
    while (cycleCount < 100000 && LED != 8'h55 && LED != 8'hee) begin
      cycleCount++;
      step();
    end
    `FAIL_UNLESS_EQUAL(LED, 8'h55);
    `FAIL_UNLESS_EQUAL(seen.size(), $size(expected));
    foreach (expected[i]) begin
      if (seen[i] !== expected[i])
        $display("LCD word %0d: observed %05h expected %05h", i, seen[i], expected[i]);
      `FAIL_UNLESS_EQUAL(seen[i], expected[i]);
    end
    `FAIL_UNLESS(contentions > 0);
  `SVTEST_END
  `SVUNIT_TESTS_END
endmodule
