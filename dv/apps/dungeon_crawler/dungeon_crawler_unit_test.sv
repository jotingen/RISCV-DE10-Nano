`include "dv/soc/soc_header.svh"

module soc_unit_test;
  `include "dv/soc/soc_setup.svh"

  defparam de10nano.mem.ram.altsyncram_component.init_file = {`REPO_ROOT, "/build/sw/bootloader/bootloader_preloaded.32.mif"};

  `SVUNIT_TESTS_BEGIN

  `SVTEST(DUNGEON_CRAWLER)
  cycleCountMax = 1000000;
  cycleCount = 0;
  $readmemh({`REPO_ROOT, "/build/sw/apps/dungeon_crawler/dungeon_crawler.ddr3mem.v"}, ddr3.ddr3);

  while(!( cycleCount > cycleCountMax |
           rvfi_mon.endLoop) )
  begin
    cycleCount++;
    step();
  end

  `FAIL_IF(cycleCount >= cycleCountMax);


  `SVTEST_END                        


  `SVUNIT_TESTS_END

endmodule
