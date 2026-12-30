module sd_native_rx_tb;
  timeunit 1ns;
  timeprecision 1ps;

  logic clk = 0;
  always #10ns clk = !clk;
  logic rst = 1, enable = 1, sample = 0, start = 0;
  logic wide;
  logic [8:0] length_minus_one;
  logic [3:0] dat_in = '1;
  logic busy, done, timeout, data_error, byte_valid;
  logic [8:0] byte_addr;
  logic [7:0] byte_data;
  int count;

  sd_native_rx #(.TOKEN_TIMEOUT_BITS(4)) dut (.*);

  task automatic arm(input bit use_four_lanes, input logic [8:0] last);
    wide = use_four_lanes;
    length_minus_one = last;
    count = 0;
    start = 1;
    @(negedge clk);
    start = 0;
    if (!busy)
      $fatal(1, "receiver did not arm");
  endtask

  task automatic put(input logic [3:0] value);
    sample = 1;
    dat_in = value;
    @(negedge clk);
    sample = 0;
    if (byte_valid) begin
      if (byte_addr !== 9'(count) || byte_data !== (wide ? 8'(count) : 8'ha5))
        $fatal(1, "incorrect data/address for byte %0d: %h", count, byte_data);
      count++;
    end
  endtask

  task automatic block4(input bit corrupt);
    localparam logic [3:0][15:0] CRCS = {16'h7357, 16'h10b5, 16'ha97d, 16'h6aa3};
    logic [3:0] value;
    arm(1, 511);
    put('1);
    put('0);
    for (int i = 0; i < 512; i++) begin
      put(4'(i >> 4));
      put(4'(i));
    end
    for (int i = 15; i >= 0; i--) begin
      for (int lane = 0; lane < 4; lane++)
        value[lane] = CRCS[lane][i];
      put(value ^ ((corrupt && i == 0) ? 4'b0100 : 4'b0000));
    end
    put('1);
    if (count != 512 || !done || busy || timeout || data_error !== corrupt)
      $fatal(1, "incorrect 4-bit result");
  endtask

  initial begin
    repeat (2) @(negedge clk);
    rst = 0;
    arm(0, 0);
    put(4'b1110);
    for (int i = 7; i >= 0; i--)
      put(4'b1110 | 4'((8'ha5 >> i) & 1));
    for (int i = 15; i >= 0; i--)
      put(4'b1110 | 4'((16'he54f >> i) & 1));
    put('1);
    if (count != 1 || !done || busy || timeout || data_error)
      $fatal(1, "incorrect 1-bit result");
    block4(0);
    block4(1);
    arm(1, 511);
    repeat (16) put('1);
    if (!done || busy || !timeout || data_error || count != 0)
      $fatal(1, "missing data token did not time out");
    $display("PASS sd_native_rx_tb");
    $finish;
  end
endmodule
