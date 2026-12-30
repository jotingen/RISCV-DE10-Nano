`include "dv/soc/soc_header.svh"

module soc_unit_test;
  `include "dv/soc/soc_setup.svh"

  defparam de10nano.mem.ram.altsyncram_component.init_file = {`REPO_ROOT, "/build/sw/bootloader/bootloader_preloaded.32.mif"};

  `SVUNIT_TESTS_BEGIN

  `SVTEST(UART_DEMO)
  cycleCountMax = 50000;
  cycleCount = 0;
  $readmemh({`REPO_ROOT, "/build/sw/apps/demo_uart/demo_uart.ddr3mem.v"}, ddr3.ddr3);

  // The demo echoes its banner to the console and steps the LEDs through A..F.
  while(!( cycleCount > cycleCountMax |
           ( led_mon.q_LED[0] === 'h46 & led_mon.q_LED[1] === 'h45 & led_mon.q_LED[2] === 'h44 & led_mon.q_LED[3] === 'h43 & led_mon.q_LED[4] === 'h42 & led_mon.q_LED[5] === 'h41)) )
  begin
    cycleCount++;
    step();
  end

  `FAIL_IF(cycleCount >= cycleCountMax);
  $display("LED Pattern Detected");
  `SVTEST_END

  `SVUNIT_TESTS_END

endmodule
