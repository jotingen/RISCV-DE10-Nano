// Cache-hierarchy corruption test at the board's cache sizes (L1I/L1D 8KB,
// L2 256KB 4-way). The data region is four times the L2, so lines are evicted
// from both levels; DDR3 must match the reference after the final flush.
`include "ddr3_unit_test_header.svh"

module ddr3_unit_test;

  `include "ddr3_unit_test_setup.svh"

  `SVUNIT_TESTS_BEGIN

  `SVTEST(BOARD_SIZE)
  sync_mem('h000000, 'h140000);
  test_random(40000, 80000, 'h000000, 'h040000, 'h040000, 'h140000);
  flush();
  check_backing('h000000, 'h140000);
  `SVTEST_END

  `SVUNIT_TESTS_END

endmodule
