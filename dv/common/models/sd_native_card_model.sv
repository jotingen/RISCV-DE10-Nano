// Behavioural SDHC card in native SD mode (1/4-bit), for simulation.
// Supports CMD0/2/3/6/7/8/9/13/16/17/24/55 and ACMD6/41/51 with single-block
// transfers. flash_mem holds the card image; sector n starts at byte n*512.
module sd_native_card_model #(
  parameter int unsigned MEM_SIZE = 8 * 1024 * 1024,
  parameter int unsigned NAC = 4
) (
  input  logic       sd_clk,
  input  logic       host_cmd,
  input  logic       host_cmd_oe,
  input  logic [3:0] host_dat,
  input  logic [3:0] host_dat_oe,
  output logic       cmd_line,
  output logic [3:0] dat_line
);
  logic [7:0] flash_mem [0:MEM_SIZE-1];

  logic cmd_drv_en = 0, cmd_drv = 1;
  logic [3:0] dat_drv_en = 0, dat_drv = '1;
  logic wide = 0, app_cmd = 0, ready = 0, selected = 0;
  int unsigned acmd41_polls = 0;
  int unsigned reads = 0, writes = 0;
  localparam logic [15:0] RCA = 16'h1234;

  assign cmd_line = host_cmd_oe ? host_cmd : cmd_drv_en ? cmd_drv : 1'b1;
  for (genvar i = 0; i < 4; i++)
    assign dat_line[i] = host_dat_oe[i] ? host_dat[i] : dat_drv_en[i] ? dat_drv[i] : 1'b1;

  function automatic logic [6:0] crc7(input logic [6:0] crc, input logic bit_in);
    return {crc[5:0], 1'b0} ^ ((crc[6] ^ bit_in) ? 7'h09 : 7'h00);
  endfunction

  function automatic logic [15:0] crc16(input logic [15:0] crc, input logic bit_in);
    return {crc[14:0], 1'b0} ^ ((crc[15] ^ bit_in) ? 16'h1021 : 16'h0000);
  endfunction

  function automatic logic [7:0] mem_byte(input longint unsigned addr);
    if (addr >= MEM_SIZE || $isunknown(flash_mem[addr]))
      return 8'h00;
    return flash_mem[addr];
  endfunction

  function automatic logic [127:0] cid();
    return {8'h03, "SD", "SIMSD", 8'h10, 32'h0000_1234, 4'h0, 12'h19A, 8'h01};
  endfunction

  // CSD version 2.0; capacity = (C_SIZE + 1) * 512 KiB.
  function automatic logic [127:0] csd();
    logic [127:0] r;
    logic [21:0] c_size;
    c_size = 22'((MEM_SIZE / (512 * 1024)) - 1);
    r = '0;
    r[127:126] = 2'b01;
    r[111:104] = 8'h0E;
    r[103:96]  = 8'h32;
    r[95:84]   = 12'h5B5;
    r[83:80]   = 4'h9;
    r[69:48]   = c_size;
    r[46]      = 1'b1;
    r[45:39]   = 7'h7F;
    r[25:22]   = 4'h9;
    r[0]       = 1'b1;
    return r;
  endfunction

  function automatic logic [31:0] card_status();
    return {19'b0, selected ? 4'd4 : 4'd3, 1'b1, 2'b0, app_cmd, 5'b0};
  endfunction

  task automatic send_cmd_bits(input logic [135:0] bits, input int count);
    for (int i = count - 1; i >= 0; i--) begin
      @(negedge sd_clk);
      cmd_drv_en = 1;
      cmd_drv = bits[i];
    end
    @(negedge sd_clk);
    cmd_drv_en = 0;
  endtask

  task automatic respond48(input logic [5:0] index, input logic [31:0] payload, input bit no_crc);
    logic [39:0] head;
    logic [6:0] crc;
    head = {2'b00, index, payload};
    crc = '0;
    for (int i = 39; i >= 0; i--)
      crc = crc7(crc, head[i]);
    repeat (2) @(negedge sd_clk);
    send_cmd_bits({88'b0, head, no_crc ? 7'h7F : crc, 1'b1}, 48);
  endtask

  task automatic respond136(input logic [127:0] reg_value);
    logic [6:0] crc;
    logic [127:0] r;
    r = reg_value;
    crc = '0;
    for (int i = 127; i >= 8; i--)
      crc = crc7(crc, r[i]);
    r[7:1] = crc;
    r[0] = 1'b1;
    repeat (2) @(negedge sd_clk);
    send_cmd_bits({8'h3F, r}, 136);
  endtask

  task automatic send_data(input logic [7:0] data [], input int length);
    logic [15:0] crc [4];
    logic [3:0] symbol;
    int per_byte;
    per_byte = wide ? 2 : 8;
    for (int l = 0; l < 4; l++) crc[l] = '0;
    repeat (NAC) @(negedge sd_clk);
    dat_drv_en = wide ? 4'hF : 4'h1;
    dat_drv = '0;
    for (int b = 0; b < length; b++)
      for (int s = 0; s < per_byte; s++) begin
        @(negedge sd_clk);
        symbol = wide ? (s == 0 ? data[b][7:4] : data[b][3:0]) : {3'b111, data[b][7 - s]};
        dat_drv = symbol;
        for (int l = 0; l < 4; l++) crc[l] = crc16(crc[l], symbol[l]);
      end
    for (int i = 15; i >= 0; i--) begin
      @(negedge sd_clk);
      for (int l = 0; l < 4; l++) dat_drv[l] = crc[l][i];
    end
    @(negedge sd_clk);
    dat_drv = '1;
    @(negedge sd_clk);
    dat_drv_en = '0;
  endtask

  task automatic receive_block(input longint unsigned addr);
    logic [15:0] crc [4];
    logic [15:0] got [4];
    logic [3:0] symbol;
    logic [7:0] byte_value;
    logic ok;
    int per_byte;
    per_byte = wide ? 2 : 8;
    for (int l = 0; l < 4; l++) crc[l] = '0;
    do @(posedge sd_clk); while (dat_line[0] !== 1'b0);
    for (int b = 0; b < 512; b++) begin
      byte_value = '0;
      for (int s = 0; s < per_byte; s++) begin
        @(posedge sd_clk);
        symbol = dat_line;
        byte_value = wide ? {byte_value[3:0], symbol} : {byte_value[6:0], symbol[0]};
        for (int l = 0; l < 4; l++) crc[l] = crc16(crc[l], symbol[l]);
      end
      if (addr + b < MEM_SIZE)
        flash_mem[addr + b] = byte_value;
    end
    for (int i = 15; i >= 0; i--) begin
      @(posedge sd_clk);
      for (int l = 0; l < 4; l++) got[l][i] = dat_line[l];
    end
    @(posedge sd_clk);
    ok = dat_line[0] === 1'b1;
    for (int l = 0; l < (wide ? 4 : 1); l++)
      if (got[l] !== crc[l]) ok = 0;
    if (!ok) $display("%m: write CRC error at byte %0d", addr);
    repeat (2) @(negedge sd_clk);
    dat_drv_en = 4'h1;
    send_token(ok);
    writes++;
  endtask

  task automatic send_token(input bit ok);
    logic [4:0] token;
    token = ok ? 5'b00101 : 5'b01011;
    for (int i = 4; i >= 0; i--) begin
      @(negedge sd_clk);
      dat_drv[0] = token[i];
    end
    repeat (8) begin
      @(negedge sd_clk);
      dat_drv[0] = 1'b0;
    end
    @(negedge sd_clk);
    dat_drv[0] = 1'b1;
    @(negedge sd_clk);
    dat_drv_en = '0;
  endtask

  task automatic handle(input logic [5:0] index, input logic [31:0] arg);
    logic [7:0] block [];
    bit was_app;
    was_app = app_cmd;
    app_cmd = 0;
    if (was_app) case (index)
      6'd6: begin
        wide = arg[1:0] == 2'b10;
        respond48(index, card_status(), 0);
        return;
      end
      6'd41: begin
        if (arg[23:0] != 0) acmd41_polls++;
        ready = acmd41_polls > 1;
        respond48(6'h3F, {ready, 1'b1, 6'b0, 24'hFF8000}, 1);
        return;
      end
      6'd51: begin
        respond48(index, card_status(), 0);
        block = new[8];
        block = '{8'h02, 8'h35, 8'h80, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00};
        send_data(block, 8);
        return;
      end
      default: ;
    endcase
    case (index)
      6'd0: begin
        wide = 0;
        ready = 0;
        selected = 0;
        acmd41_polls = 0;
      end
      6'd2: respond136(cid());
      6'd3: respond48(index, {RCA, 16'h0500}, 0);
      6'd6: begin
        respond48(index, card_status(), 0);
        block = new[64];
        foreach (block[i]) block[i] = '0;
        send_data(block, 64);
      end
      6'd7: begin
        selected = arg[31:16] == RCA;
        respond48(index, card_status(), 0);
      end
      6'd8: respond48(index, {20'b0, arg[11:0]}, 0);
      6'd9: respond136(csd());
      6'd13, 6'd16: respond48(index, card_status(), 0);
      6'd17: begin
        respond48(index, card_status(), 0);
        block = new[512];
        foreach (block[i]) block[i] = mem_byte(longint'(arg) * 512 + i);
        send_data(block, 512);
        reads++;
      end
      6'd24: begin
        respond48(index, card_status(), 0);
        receive_block(longint'(arg) * 512);
      end
      6'd55: begin
        app_cmd = 1;
        respond48(index, card_status(), 0);
      end
      default: $display("%m: unsupported CMD%0d", index);
    endcase
  endtask

  initial begin
    logic [47:0] frame;
    forever begin
      @(posedge sd_clk);
      if (cmd_line === 1'b0 && !cmd_drv_en) begin
        frame = '0;
        for (int i = 46; i >= 0; i--) begin
          @(posedge sd_clk);
          frame[i] = cmd_line;
        end
        handle(frame[45:40], frame[39:8]);
      end
    end
  end
endmodule
