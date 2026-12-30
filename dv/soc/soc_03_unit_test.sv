`include "dv/soc/soc_header.svh"

module soc_unit_test;
  `include "dv/soc/soc_setup.svh"

  defparam de10nano.mem.ram.altsyncram_component.init_file = {`REPO_ROOT, "/build/sw/tests/onchip/03_sdcard.32.mif"};

  `SVUNIT_TESTS_BEGIN

  `SVTEST(SOC_03_SDCARD)
  for (int i = 0; i < 510; i++)
    sd.flash_mem[i] = 8'(i * 7 + 3);
  sd.flash_mem[510] = 8'h55;
  sd.flash_mem[511] = 8'hAA;

  cycleCountMax = 3000000;
  cycleCount = 0;
  while (cycleCount < cycleCountMax && LED != 8'h01 && LED != 8'h80) begin
    cycleCount++;
    step();
  end

  `FAIL_UNLESS_EQUAL(LED, 8'h01);
  `FAIL_UNLESS_EQUAL(sd.reads, 1);
  `FAIL_UNLESS_EQUAL(de10nano.sdcard.wide, 1'b1);
  `FAIL_UNLESS_EQUAL(de10nano.sdcard.clkdiv, 16'd0);
  `SVTEST_END

  `SVUNIT_TESTS_END

endmodule
