`include "../../soc_header.svh"

module soc_unit_test;
  `include "../../soc_setup.svh"

  defparam de10nano.mem.ram.altsyncram_component.init_file = "../../../../target/programs/bootloader/bootloader_preloaded.32.mif";

  //===================================
  // All tests are defined between the
  // SVUNIT_TESTS_BEGIN/END macros
  //
  // Each individual test must be
  // defined between `SVTEST(_NAME_)
  // `SVTEST_END
  //
  // i.e.
  //   `SVTEST(mytest)
  //     <test code>
  //   `SVTEST_END
  //===================================

  `SVUNIT_TESTS_BEGIN

  `SVTEST(SOC_07_RAS)
  cycleCountMax = 1000000;
  cycleCount = 0;
  $readmemh("../../../../target/programs/apps/regressions/07_ras.ddr3mem.v", ddr3.ddr3);

  while(!( cycleCount > cycleCountMax |
           rvfi_mon.endLoop) )
  begin
    cycleCount++;
    step();
  end

  `FAIL_IF(cycleCount >= cycleCountMax);
  $display("End Loop Detected");

  // 07_ras sets LED 1..8 as each error-reporting check passes, 0xEE on failure.
  for (int i = 0; i < 8; i++) begin
    `FAIL_UNLESS(led_mon.q_LED[i] === 8'(8 - i))
  end
  $display("RAS checks passed");


  `SVTEST_END                        


  `SVUNIT_TESTS_END

endmodule
