`include "dv/soc/soc_header.svh"

module soc_unit_test;
  `include "dv/soc/soc_setup.svh"

  defparam de10nano.mem.ram.altsyncram_component.init_file =
    {`REPO_ROOT, "/build/sw/tests/onchip/09_framebuffer.32.mif"};

  // Pixels of the HDMI output: the 16x2 image is centred at (312, 239).
  int line = -1, col = 0;
  logic de_q;
  logic [23:0] image [2][16];
  logic [23:0] border;
  always @(posedge HDMI_TX_CLK) begin
    if (HDMI_TX_VS === 1'b0)
      line = -1;
    if (HDMI_TX_DE === 1'b1) begin
      if (!de_q) begin
        line++;
        col = 0;
      end
      if (line >= 239 && line < 241 && col >= 312 && col < 328)
        image[line - 239][col - 312] = HDMI_TX_D;
      if (line == 0 && col == 0)
        border = HDMI_TX_D;
      col++;
    end
    de_q = HDMI_TX_DE === 1'b1;
  end

  always @(posedge ddr3_clk)
    if (de10nano.ddr3_avl_write_req && !de10nano.ddr3_avl_waitrequest &&
        de10nano.ddr3_avl_addr == 26'h21300b7)
      $fatal(1, "Flip clean wrote back unrelated dirty data");

  `SVUNIT_TESTS_BEGIN
  `SVTEST(SOC_09_HDMI_FLIP)
    cycleCount = 0;
    while (cycleCount < 6000000 && LED != 8'h55 && LED != 8'hee) begin
      cycleCount++;
      step();
    end
    `FAIL_UNLESS_EQUAL(LED, 8'h55);
    `FAIL_UNLESS_EQUAL(border, 24'h102030);
    for (int y = 0; y < 2; y++)
      for (int x = 0; x < 16; x++) begin
        logic [15:0] p;
        logic [23:0] expected;
        p = 16'h1234 + 16'(y * 16 + x) * 16'h0841;
        expected = {p[15:11], p[15:13], p[10:5], p[10:9], p[4:0], p[4:2]};
        if (image[y][x] !== expected)
          $display("pixel %0d,%0d: observed %06h expected %06h", x, y, image[y][x], expected);
        `FAIL_UNLESS_EQUAL(image[y][x], expected);
      end
  `SVTEST_END
  `SVUNIT_TESTS_END
endmodule
