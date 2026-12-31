module sd_host_tb;
  timeunit 1ns;
  timeprecision 1ps;

  logic clk = 0;
  always #10ns clk = !clk;
  logic rst = 1, grant = 1;
  wishbone_pkg::bus_req_t bus_req = '0;
  wishbone_pkg::bus_rsp_t bus_rsp;
  riscv_pkg::ras_error_t ras_error;
  logic sd_clk, sd_clk_oe, cmd_out, cmd_oe, cmd_line;
  logic [3:0] dat_out, dat_oe, dat_line;
  logic [31:0] value;
  logic irq;
  int ras_events = 0;

  sd_host dut (.clk, .rst, .grant, .bus_req, .bus_rsp, .ras_error, .irq, .sd_clk, .sd_clk_oe,
               .cmd_out, .cmd_oe, .cmd_in(cmd_line), .dat_out, .dat_oe, .dat_in(dat_line));

  sd_native_card_model #(.MEM_SIZE(64 * 1024)) card (
    .sd_clk, .host_cmd(cmd_out), .host_cmd_oe(cmd_oe), .host_dat(dat_out),
    .host_dat_oe(dat_oe), .cmd_line, .dat_line);

  always @(posedge clk)
    if (ras_error.valid) ras_events++;

  function automatic logic [31:0] swap(input logic [31:0] v);
    return {v[7:0], v[15:8], v[23:16], v[31:24]};
  endfunction

  task automatic access(input bit we, input logic [11:0] offset, input logic [31:0] data,
                        output logic [31:0] result, output bit err);
    @(negedge clk);
    bus_req = '{Cyc: 1, Stb: 1, We: we, Adr: {20'hC4000, offset}, Sel: 4'hF,
                Data: swap(data), default: '0};
    do @(posedge clk); while (bus_rsp.Stall);
    @(negedge clk);
    bus_req.Stb = 0;
    while (!bus_rsp.Ack && !bus_rsp.Err) @(negedge clk);
    result = swap(bus_rsp.Data);
    err = bus_rsp.Err;
    bus_req = '0;
  endtask

  task automatic wr(input logic [11:0] offset, input logic [31:0] data);
    logic [31:0] unused;
    bit err;
    access(1, offset, data, unused, err);
    if (err) $fatal(1, "write to %h failed", offset);
  endtask

  task automatic rd(input logic [11:0] offset, output logic [31:0] data);
    bit err;
    access(0, offset, '0, data, err);
    if (err) $fatal(1, "read of %h failed", offset);
  endtask

  // Issue a command and wait for command and data phases to finish.
  task automatic command(input logic [5:0] index, input logic [31:0] arg, input logic [1:0] rsp,
                         input bit read_block = 0, input bit write_block = 0,
                         input logic [4:0] expect_errors = '0);
    logic [31:0] status;
    wr(12'h00C, arg);
    wr(12'h010, {18'b0, write_block, read_block, 2'b0, rsp, 2'b0, index});
    do rd(12'h000, status); while (status[1:0] != 0);
    do rd(12'h000, status); while (!status[3]);
    if (status[12:8] != expect_errors)
      $fatal(1, "CMD%0d errors %b, expected %b", index, status[12:8], expect_errors);
    if (status[12:8] != 0)
      wr(12'h000, 32'h1F00);
  endtask

  task automatic check_block(input int sector, input int length = 512);
    for (int i = 0; i < length; i += 4) begin
      rd(12'h200 + 12'(i), value);
      for (int b = 0; b < 4; b++)
        if (value[b*8 +: 8] !== card.flash_mem[sector * 512 + i + b])
          $fatal(1, "sector %0d byte %0d: %h != %h", sector, i + b, value[b*8 +: 8],
                 card.flash_mem[sector * 512 + i + b]);
    end
  endtask

  initial begin
    logic [31:0] rca;
    bit err;
    foreach (card.flash_mem[i]) card.flash_mem[i] = 8'(i * 7 + (i >> 9));
    repeat (4) @(negedge clk);
    rst = 0;
    rd(12'h004, value);
    if (value != 62) $fatal(1, "CLKDIV reset %0d", value);
    wr(12'h004, 1);

    command(0, 0, 0);
    command(8, 32'h1AA, 1);
    rd(12'h014, value);
    if (value != 32'h1AA) $fatal(1, "CMD8 echo %h", value);
    do begin
      command(55, 0, 1);
      command(41, 32'h40FF8000, 3);
      rd(12'h014, value);
    end while (!value[31]);
    command(2, 0, 2);
    rd(12'h020, value);
    if (value[31:24] != 8'h03) $fatal(1, "CID MID %h", value);
    command(3, 0, 1);
    rd(12'h014, rca);
    command(9, rca & 32'hFFFF0000, 2);
    command(7, rca & 32'hFFFF0000, 1);

    command(17, 3, 1, 1);
    check_block(3);

    // Interrupts: command and data done latch, card-ready is live, enables
    // gate the level output, and the sticky bits are write-1-to-clear.
    rd(12'h028, value);
    if (value != 32'h7) $fatal(1, "INT_STATUS after read %h", value);
    if (irq) $fatal(1, "irq while INT_ENABLE is 0");
    wr(12'h02C, 32'h2);
    rd(12'h02C, value);
    if (value != 32'h2 || !irq) $fatal(1, "INT_ENABLE %h irq %0d", value, irq);
    wr(12'h028, 32'hF);
    rd(12'h028, value);
    if (value != 32'h4) $fatal(1, "INT_STATUS after clear %h", value);
    @(negedge clk);
    if (irq) $fatal(1, "irq after clear");
    wr(12'h02C, 32'h4);
    if (!irq) $fatal(1, "card-ready irq missing");
    wr(12'h028, 32'h3);
    wr(12'h02C, 32'h0);

    wr(12'h004, 0);
    command(55, rca & 32'hFFFF0000, 1);
    command(6, 2, 1);
    wr(12'h008, 1);
    command(17, 5, 1, 1);
    check_block(5);

    wr(12'h024, 7);
    command(55, rca & 32'hFFFF0000, 1);
    command(51, 0, 1, 1);
    rd(12'h200, value);
    if (value != 32'h00803502) $fatal(1, "SCR %h", value);
    wr(12'h024, 511);

    for (int i = 0; i < 512; i += 4)
      wr(12'h200 + 12'(i), {8'(i + 3), 8'(i + 2), 8'(i + 1), 8'(i ^ 8'h5A)});
    command(24, 9, 1, 0, 1);
    for (int i = 0; i < 512; i++)
      if (card.flash_mem[9 * 512 + i] !== ((i % 4 == 0) ? 8'(i ^ 8'h5A) : 8'(i)))
        $fatal(1, "written byte %0d = %h", i, card.flash_mem[9 * 512 + i]);
    for (int i = 0; i < 512; i += 4) wr(12'h200 + 12'(i), 0);
    command(17, 9, 1, 1);
    check_block(9);

    wr(12'h008, 0);
    wr(12'h004, 2);
    command(55, rca & 32'hFFFF0000, 1);
    command(6, 0, 1);
    for (int i = 0; i < 512; i += 4) wr(12'h200 + 12'(i), 32'hA5A5_0000 | i);
    command(24, 10, 1, 0, 1);
    command(17, 10, 1, 1);
    check_block(10);

    command(5, 0, 1, 0, 0, 5'b00001);
    if (ras_events != 1) $fatal(1, "expected one RAS event, saw %0d", ras_events);
    wr(12'h028, 32'hF);
    command(5, 0, 1, 1, 0, 5'b00001);
    rd(12'h028, value);
    if (value[1:0] != 2'b11) $fatal(1, "failed read did not finish its data phase: %h", value);
    access(0, 12'h010, '0, value, err);
    if (!err) $fatal(1, "CMD register read should fail");

    // Losing the HPS grant latches an event (the card is unusable afterwards).
    wr(12'h028, 32'hF);
    wr(12'h02C, 32'h8);
    if (irq) $fatal(1, "grant-lost irq before the loss");
    grant = 0;
    repeat (3) @(negedge clk);
    if (!irq) $fatal(1, "grant-lost irq missing");
    rd(12'h028, value);
    if (value != 32'h8) $fatal(1, "INT_STATUS after grant loss %h", value);
    wr(12'h028, 32'h8);
    @(negedge clk);
    if (irq) $fatal(1, "grant-lost irq not cleared");

    $display("PASS sd_host_tb (%0d reads, %0d writes)", card.reads, card.writes);
    $finish;
  end

  initial begin
    #50ms;
    $fatal(1, "timeout");
  end
endmodule
