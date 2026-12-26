// Cache-hierarchy corruption tests with tiny caches (L1I/L1D 16 lines, L2 16
// sets x 2 ways), so nearly every access hits, misses, evicts, or writes back
// somewhere between L1, L2, and DDR3. Every read is checked against a
// reference memory, and after each flush DDR3 itself must match it.
`define TB_L1I_LINES 16
`define TB_L1D_LINES 16
`define TB_L2_SETS   16
`define TB_L2_WAYS   2

`include "ddr3_unit_test_header.svh"

module ddr3_unit_test;

  `include "ddr3_unit_test_setup.svh"

  `SVUNIT_TESTS_BEGIN

  // Data reads and byte/halfword/word writes over 16KB: L1D write-backs into
  // L2, L2 evictions to DDR3, and refills of both.
  `SVTEST(DATA_EVICT)
  sync_mem('h0000, 'h4000);
  test_random(0, 20000, 0, 0, 'h0000, 'h4000);
  flush();
  check_backing('h0000, 'h4000);
  `SVTEST_END

  // Instruction and data traffic in separate regions that alias in the L2, so
  // the two L1s evict each other's lines from the shared L2.
  `SVTEST(INST_DATA_SHARED)
  sync_mem('h0000, 'h6000);
  test_random(10000, 10000, 'h0000, 'h2000, 'h4000, 'h6000);
  flush();
  check_backing('h0000, 'h2000);
  check_backing('h4000, 'h6000);
  `SVTEST_END

  // Code loaded through the data bus is visible to instruction fetches after
  // a flush, even though the old contents fill the L1I and are in the L2.
  `SVTEST(SELF_MODIFY)
  sync_mem('h0000, 'h0100);
  for(int a = 0; a < 'h100; a += 4)
    bus_inst_driver.read(a);
  drain();
  for(int a = 0; a < 'h100; a += 4)
    bus_data_driver.write(a, ~mem_tst.mem[a/16][(a%16)*8 +: 32]);
  drain();
  flush();
  for(int a = 0; a < 'h100; a += 4)
    bus_inst_driver.read(a);
  drain();
  check_backing('h0000, 'h0100);
  `SVTEST_END

  // Flushes interleaved with traffic: dirty and clean lines alike must survive
  // repeated write-back walks.
  `SVTEST(REPEATED_FLUSH)
  sync_mem('h0000, 'h2000);
  for(int i = 0; i < 5; i++)
  begin
    test_random(500, 2000, 'h1000, 'h2000, 'h0000, 'h1000);
    flush();
    check_backing('h0000, 'h2000);
  end
  `SVTEST_END

  `SVUNIT_TESTS_END

endmodule
