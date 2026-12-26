`include "dv/soc/soc_header.svh"

module soc_unit_test;
  `include "dv/soc/soc_setup.svh"

  defparam de10nano.mem.ram.altsyncram_component.init_file = {`REPO_ROOT, "/build/sw/bootloader/bootloader_preloaded.32.mif"};

  `SVUNIT_TESTS_BEGIN

  // 08_cache_stress runs about 325KB of code and sweeps a 512KB buffer, both
  // larger than the L2, and checks every result.
  `SVTEST(SOC_08_CACHE_STRESS)
  cycleCountMax = 30000000;
  cycleCount = 0;
  $readmemh({`REPO_ROOT, "/build/sw/tests/ddr3/08_cache_stress.ddr3mem.v"}, ddr3.ddr3);

  while(!( cycleCount > cycleCountMax |
           rvfi_mon.endLoop) )
  begin
    cycleCount++;
    step();
  end

  `FAIL_IF(cycleCount >= cycleCountMax);
  $display("End Loop Detected after %0d cycles", cycleCount);

  // LED steps 1..4 mark each phase passing, 0xEE marks a failure.
  for (int i = 0; i < 4; i++) begin
    `FAIL_UNLESS(led_mon.q_LED[i] === 8'(4 - i))
  end

  `SVTEST_END

  `SVUNIT_TESTS_END

endmodule
