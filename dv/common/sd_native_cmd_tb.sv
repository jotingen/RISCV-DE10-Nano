module sd_native_cmd_tb;
  timeunit 1ns;
  timeprecision 1ps;

  logic clk = 0;
  always #10ns clk = !clk;
  logic rst = 1, enable = 0, start = 0;
  logic [5:0] cmd_index;
  logic [31:0] argument;
  logic open_drain, expect_response, long_response, check_response_crc;
  logic busy, done, timeout, response_error, sd_clk, sample, cmd_out, cmd_oe;
  logic [135:0] response;
  logic card_oe = 0, card_out = 1;
  wire cmd_in = cmd_oe ? cmd_out : (card_oe ? card_out : 1'b1);

  logic in_strobe, shift;
  assign in_strobe = sample;
  sd_native_cmd dut (.half_period_minus_one(16'd0), .*);

  task automatic issue(input logic [47:0] frame, input bit drain,
                       input bit reply, input bit wide, input bit crc_check);
    @(negedge clk);
    {cmd_index, argument} = frame[45:8];
    {open_drain, expect_response, long_response, check_response_crc} =
      {drain, reply, wide, crc_check};
    start = 1;
    @(negedge clk);
    start = 0;
    for (int i = 47; i >= 0; i--) begin
      @(negedge clk iff !sd_clk);
      if (cmd_in !== frame[i] || cmd_oe !== !(drain && frame[i]))
        $fatal(1, "wrong command bit or output enable at bit %0d", i);
    end
    @(negedge clk iff !sd_clk);
    if (cmd_oe)
      $fatal(1, "host did not release CMD");
  endtask

  task automatic reply_with(input logic [135:0] frame, input int width,
                            input bit bad);
    for (int i = width - 1; i >= 0; i--) begin
      card_oe = 1;
      card_out = frame[i];
      @(negedge clk iff sd_clk);
      if (cmd_oe)
        $fatal(1, "CMD contention");
      if (i != 0)
        @(negedge clk iff !sd_clk);
    end
    card_oe = 0;
    if (!done || busy || timeout || response !== frame || response_error !== bad)
      $fatal(1, "incorrect response result: %h", response);
  endtask

  initial begin
    repeat (2) @(negedge clk);
    if (cmd_oe || sd_clk)
      $fatal(1, "pins not idle before handoff");
    rst = 0;
    enable = 1;
    issue(48'h400000000095, 1, 0, 0, 0);
    if (!done || busy || timeout)
      $fatal(1, "CMD0 did not complete");

    issue(48'h48000001aa87, 0, 1, 0, 1);
    reply_with(136'h08000001aa13, 48, 0);
    issue(48'h48000001aa87, 0, 1, 0, 1);
    reply_with(136'h08000001aa11, 48, 1);
    issue(48'h48000001aa87, 0, 1, 1, 1);
    reply_with(136'h3f0123456789abcdef0123456789abcd4d, 136, 0);
    issue(48'h48000001aa87, 0, 1, 0, 1);
    repeat (64) @(negedge clk iff sd_clk);
    if (!done || busy || !timeout || response_error)
      $fatal(1, "missing card did not time out");
    $display("PASS sd_native_cmd_tb");
    $finish;
  end

  initial begin
    #100us;
    $fatal(1, "test timed out");
  end
endmodule
