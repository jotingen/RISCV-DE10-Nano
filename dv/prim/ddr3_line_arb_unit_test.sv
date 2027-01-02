`include "hw/rtl/soc/wishbone_pkg.sv"
`include "hw/rtl/mem/ddr3_line_arb.sv"
`include "svunit_defines.svh"

module ddr3_line_arb_unit_test;
  timeunit 1ns;
  timeprecision 1ps;
  import svunit_pkg::*;
  import wishbone_pkg::*;

  string name = "ddr3_line_arb_ut";
  svunit_testcase svunit_ut;
  logic clk = 0, rst;
  always #5 clk = ~clk;

  dst_req_t cpu_req, display_req, mem_req;
  dst_rsp_t cpu_rsp, display_rsp, mem_rsp;
  logic [7:0] display_len, mem_len;
  ddr3_line_arb dut (.*);

  function void build();
    svunit_ut = new(name);
  endfunction

  task setup();
    svunit_ut.setup();
    rst = 1;
    cpu_req = '0;
    display_req = '0;
    display_len = '0;
    mem_rsp = '0;
    repeat (2) @(negedge clk);
    rst = 0;
  endtask

  task teardown();
    svunit_ut.teardown();
  endtask

  `SVUNIT_TESTS_BEGIN
  `SVTEST(CPU_WRITE_AND_DISPLAY_READ)
    cpu_req = '{Cyc:1, Stb:1, We:1, Adr:32'h100, Data:128'h1122, default:'0};
    display_req = '{Cyc:1, Stb:1, Adr:32'h200, default:'0};
    mem_rsp.Stall = 1;
    @(negedge clk);
    `FAIL_UNLESS_EQUAL(mem_req.Adr, 32'h100);
    `FAIL_UNLESS(cpu_rsp.Stall && display_rsp.Stall);
    mem_rsp.Stall = 0;
    #1;
    `FAIL_UNLESS(!cpu_rsp.Stall && display_rsp.Stall);
    @(negedge clk);
    cpu_req.Stb = 0;
    #1;
    `FAIL_UNLESS(!mem_req.Stb && display_rsp.Stall);
    mem_rsp.Ack = 1;
    #1;
    `FAIL_UNLESS(cpu_rsp.Ack && !display_rsp.Ack);
    @(negedge clk);
    mem_rsp.Ack = 0;
    cpu_req.Stb = 1;
    #1;
    `FAIL_UNLESS_EQUAL(mem_req.Adr, 32'h200);
    `FAIL_UNLESS(!mem_req.We && cpu_rsp.Stall && !display_rsp.Stall);
    @(negedge clk);
    display_req.Stb = 0;
    mem_rsp.Ack = 1;
    mem_rsp.Data = 128'h3344;
    #1;
    `FAIL_UNLESS(display_rsp.Ack && !cpu_rsp.Ack);
    `FAIL_UNLESS_EQUAL(display_rsp.Data, 128'h3344);
    @(negedge clk);
    mem_rsp = '0;
    display_req = '0;
    #1;
    `FAIL_UNLESS(!cpu_rsp.Stall && mem_req.Stb && mem_req.We);
  `SVTEST_END

  `SVTEST(DISPLAY_BURST_HOLDS_UNTIL_LAST_BEAT)
    display_req = '{Cyc:1, Stb:1, Adr:32'h400, default:'0};
    display_len = 8'd2;
    #1;
    `FAIL_UNLESS_EQUAL(mem_len, 8'd2);
    @(negedge clk);
    display_req.Stb = 0;
    cpu_req = '{Cyc:1, Stb:1, Adr:32'h500, default:'0};
    for (int beat = 0; beat < 3; beat++) begin
      mem_rsp.Ack = 1;
      #1;
      `FAIL_UNLESS(display_rsp.Ack && !cpu_rsp.Ack && cpu_rsp.Stall && !mem_req.Stb);
      @(negedge clk);
    end
    mem_rsp.Ack = 0;
    #1;
    `FAIL_UNLESS(mem_req.Stb && mem_req.Adr == 32'h500 && !cpu_rsp.Stall);
    `FAIL_UNLESS_EQUAL(mem_len, 8'd0);
  `SVTEST_END
  `SVUNIT_TESTS_END
endmodule
