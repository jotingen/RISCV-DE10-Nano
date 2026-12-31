// Native-mode (1/4-bit) SD host on the HPS-loaned microSD pins.
//
// Software sees little-endian registers (the peripheral bus is byte-swapped
// in top.sv, so this block swaps back):
//   0x00 STATUS  [0] command busy  [1] data busy  [2] card granted by the HPS
//                [3] DAT0 level (low while the card is busy)
//                sticky, write 1 to clear: [8] response timeout
//                [9] response CRC/framing error  [10] read data timeout
//                [11] read data CRC error  [12] write CRC status error/timeout
//   0x04 CLKDIV  SD clock = clk / (2 * (CLKDIV[15:0] + 1)); reset 62 (~400 kHz)
//   0x08 CTRL    [0] 4-bit data bus
//   0x0C ARG     command argument
//   0x10 CMD     write starts a command: [5:0] index, [9:8] response
//                (0 none, 1 48-bit, 2 136-bit, 3 48-bit without CRC check),
//                [12] read one 512-byte block, [13] write one 512-byte block
//   0x24 RDLEN   [8:0] read block length minus one (reset 511; 7 for SCR, 63 for CMD6)
//   0x28 INT_STATUS  sticky, write 1 to clear: [0] command phase finished
//                (response received or failed) [1] data phase finished,
//                including a data phase abandoned because its command failed
//                [3] HPS grant withdrawn.  Live, read-only: [2] card ready
//                (granted and DAT0 high, i.e. not signalling busy)
//   0x2C INT_ENABLE  [3:0] irq = |(INT_STATUS & INT_ENABLE), level-sensitive
//   0x14-0x20 RSP0-3  48-bit: RSP0 = card status/payload, RSP1[5:0] = index.
//                136-bit: RSP0-3 = CID/CSD bits [31:0]..[127:0].
//   0x200-0x3FF  block buffer (read data lands here; write data is sent from here)
// Commands written while busy, reads of CMD and unmapped offsets end with Err.
// Event bits set in the same cycle as the STATUS error bits they report.
module sd_host (
  input  logic clk,
  input  logic rst,
  input  logic grant,

  input  wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  output riscv_pkg::ras_error_t  ras_error,
  output logic                   irq,

  output logic       sd_clk,
  output logic       sd_clk_oe,
  output logic       cmd_out,
  output logic       cmd_oe,
  input  logic       cmd_in,
  output logic [3:0] dat_out,
  output logic [3:0] dat_oe,
  input  logic [3:0] dat_in
);
  localparam logic [15:0] INIT_DIV = 16'd62;

  function automatic logic [31:0] swap_bytes(input logic [31:0] data);
    return {data[7:0], data[15:8], data[23:16], data[31:24]};
  endfunction

  logic enable;
  logic [15:0] clkdiv;
  logic wide;
  logic [8:0] rdlen;
  logic [31:0] arg;
  logic [5:0] index;
  logic [4:0] errors;
  logic cmd_start, cmd_busy, cmd_done, cmd_timeout, cmd_rsp_error;
  logic [1:0] rsp_type;
  logic read_cmd, tx_pending;
  logic [135:0] response;
  logic sample, shift, sample_q, in_sample;
  logic rx_start, rx_kill, rx_busy, rx_done, rx_timeout, rx_error, rx_valid;
  logic [8:0] rx_addr;
  logic [7:0] rx_data;
  logic tx_start, tx_busy, tx_done, tx_crc_error, tx_timeout;
  logic [8:0] tx_addr;
  logic [7:0] tx_byte;
  logic [3:0] dat_sync, dat_meta;
  logic cmd_sync, cmd_meta;
  logic [3:0] int_events, int_enable, int_status;
  logic grant_q;

  assign enable = grant && !rst;
  assign sd_clk_oe = enable;

  // The synchronizers capture the pins on the SD rising edge (sample); two
  // cycles later that value reaches *_sync, so the engines read it on in_sample.
  always_ff @(posedge clk) begin
    {in_sample, sample_q} <= {sample_q, sample && !rst};
    {cmd_sync, cmd_meta} <= {cmd_meta, cmd_in};
    {dat_sync, dat_meta} <= {dat_meta, dat_in};
  end

  sd_native_cmd command (
    .clk(clk), .rst(rst), .enable(enable), .half_period_minus_one(clkdiv),
    .start(cmd_start), .cmd_index(index), .argument(arg), .open_drain(1'b0),
    .expect_response(rsp_type != 2'd0), .long_response(rsp_type == 2'd2),
    .check_response_crc(rsp_type != 2'd3), .in_strobe(in_sample),
    .busy(cmd_busy), .done(cmd_done), .timeout(cmd_timeout), .response_error(cmd_rsp_error),
    .response(response), .sd_clk(sd_clk), .sample(sample), .shift(shift),
    .cmd_out(cmd_out), .cmd_oe(cmd_oe), .cmd_in(cmd_sync)
  );

  sd_native_rx data_rx (
    .clk(clk), .rst(rst || rx_kill), .enable(enable), .sample(in_sample), .start(rx_start),
    .wide(wide), .length_minus_one(rdlen), .dat_in(dat_sync), .busy(rx_busy),
    .done(rx_done), .timeout(rx_timeout), .data_error(rx_error),
    .byte_valid(rx_valid), .byte_addr(rx_addr), .byte_data(rx_data)
  );

  sd_native_tx data_tx (
    .clk(clk), .rst(rst), .enable(enable), .sample(in_sample), .shift(shift),
    .start(tx_start), .wide(wide), .rd_addr(tx_addr), .rd_data(tx_byte),
    .busy(tx_busy), .done(tx_done), .crc_error(tx_crc_error), .timeout(tx_timeout),
    .dat_out(dat_out), .dat_oe(dat_oe), .dat_in(dat_sync)
  );

  // Block buffer: one 8-bit RAM per byte lane, byte n in lane n[1:0].
  logic [7:0] lane_mem [4][128];
  logic [31:0] rd_word;
  logic [6:0] rd_index;
  logic [1:0] tx_lane;
  logic [3:0] wr_lanes;
  logic [6:0] wr_index;
  logic [31:0] wr_word;

  wishbone_pkg::bus_req_t req_q;
  logic pending, accept;
  logic [31:0] wdata;
  logic [3:0] wsel;
  logic is_buffer, data_busy, can_issue, issue_ok;

  assign accept = bus_req.Cyc && bus_req.Stb && !pending;
  assign wdata = swap_bytes(bus_req.Data);
  assign wsel = {bus_req.Sel[0], bus_req.Sel[1], bus_req.Sel[2], bus_req.Sel[3]};
  assign is_buffer = bus_req.Adr[11:9] == 3'b001;
  assign data_busy = rx_busy || rx_start || tx_busy || tx_start || tx_pending;
  assign can_issue = !cmd_busy && !data_busy && !cmd_start;
  assign rd_index = tx_busy ? tx_addr[8:2] : bus_req.Adr[8:2];
  assign int_status = {int_events[3], grant && dat_sync[0], int_events[1:0]};

  always_comb begin
    wr_lanes = '0;
    wr_index = bus_req.Adr[8:2];
    wr_word = wdata;
    if (rx_valid) begin
      wr_lanes[rx_addr[1:0]] = 1'b1;
      wr_index = rx_addr[8:2];
      wr_word = {4{rx_data}};
    end else if (accept && bus_req.We && is_buffer)
      wr_lanes = wsel;
  end

  always_ff @(posedge clk) begin
    for (int i = 0; i < 4; i++) begin
      if (wr_lanes[i])
        lane_mem[i][wr_index] <= wr_word[i*8 +: 8];
      rd_word[i*8 +: 8] <= lane_mem[i][rd_index];
    end
    tx_lane <= tx_addr[1:0];
  end
  assign tx_byte = rd_word[tx_lane*8 +: 8];

  logic reg_err;
  logic [31:0] rdata;
  always_comb begin
    reg_err = 1'b0;
    rdata = '0;
    if (req_q.Adr[11:9] == 3'b001)
      rdata = rd_word;
    else if (req_q.Adr[11:6] != 0)
      reg_err = 1'b1;
    else case (req_q.Adr[5:2])
      4'h0: rdata = {19'b0, errors, 4'b0, dat_sync[0], grant, data_busy, cmd_busy || cmd_start};
      4'h1: rdata = {16'b0, clkdiv};
      4'h2: rdata = {31'b0, wide};
      4'h3: rdata = arg;
      4'h4: reg_err = !req_q.We || !issue_ok;
      4'h5: rdata = rsp_type == 2'd2 ? response[31:0] : response[39:8];
      4'h6: rdata = rsp_type == 2'd2 ? response[63:32] : {26'b0, response[45:40]};
      4'h7: rdata = rsp_type == 2'd2 ? response[95:64] : '0;
      4'h8: rdata = rsp_type == 2'd2 ? response[127:96] : '0;
      4'h9: rdata = {23'b0, rdlen};
      4'hA: rdata = {28'b0, int_status};
      4'hB: rdata = {28'b0, int_enable};
      default: reg_err = 1'b1;
    endcase
  end

  // Accepted requests answer one cycle later, once the buffer read is back.
  wishbone_pkg::bus_rsp_t response_q;
  always_ff @(posedge clk) begin
    cmd_start <= 1'b0;
    rx_start <= 1'b0;
    rx_kill <= 1'b0;
    tx_start <= 1'b0;
    ras_error <= '0;
    response_q <= '0;
    pending <= accept;
    grant_q <= grant;
    irq <= |(int_status & int_enable);

    if (accept) begin
      req_q <= bus_req;
      issue_ok <= can_issue;
      if (bus_req.We && !is_buffer && bus_req.Adr[11:6] == 0) case (bus_req.Adr[5:2])
        4'h0: errors <= errors & ~(wsel[1] ? wdata[12:8] : 5'b0);
        4'h1: begin
          if (wsel[0]) clkdiv[7:0] <= wdata[7:0];
          if (wsel[1]) clkdiv[15:8] <= wdata[15:8];
        end
        4'h2: if (wsel[0]) wide <= wdata[0];
        4'h9: begin
          if (wsel[0]) rdlen[7:0] <= wdata[7:0];
          if (wsel[1]) rdlen[8] <= wdata[8];
        end
        4'h3: for (int i = 0; i < 4; i++) if (wsel[i]) arg[i*8 +: 8] <= wdata[i*8 +: 8];
        4'hA: if (wsel[0]) int_events <= int_events & ~wdata[3:0];
        4'hB: if (wsel[0]) int_enable <= wdata[3:0];
        4'h4: if (can_issue) begin
          index <= wdata[5:0];
          rsp_type <= wdata[9:8];
          read_cmd <= wdata[12];
          tx_pending <= wdata[13] && !wdata[12];
          rx_start <= wdata[12];
          cmd_start <= 1'b1;
        end
        default: ;
      endcase
    end

    if (pending) begin
      response_q.Ack <= !reg_err;
      response_q.Err <= reg_err;
      response_q.Data <= swap_bytes(rdata);
      response_q.Tga <= req_q.Tga;
      response_q.Tgd <= req_q.Tgd;
      response_q.Tgc <= req_q.Tgc;
    end

    if (cmd_done) begin
      if (cmd_timeout) begin
        errors[0] <= 1'b1;
        ras_error <= soc_ras_pkg::soc_event(riscv_pkg::RAS_UED, riscv_pkg::RAS_EC_PROTOCOL_TIMEOUT,
                       soc_ras_pkg::UNIT_SDCARD, soc_ras_pkg::SITE_SD_RSP_TIMEOUT, {10'b0, index});
      end
      if (cmd_rsp_error) errors[1] <= 1'b1;
      if (cmd_timeout || cmd_rsp_error) begin
        rx_kill <= read_cmd;
        tx_pending <= 1'b0;
      end else if (tx_pending) begin
        tx_pending <= 1'b0;
        tx_start <= 1'b1;
      end
    end
    if (cmd_done) read_cmd <= 1'b0;
    if (rx_done) begin
      if (rx_timeout) begin
        errors[2] <= 1'b1;
        ras_error <= soc_ras_pkg::soc_event(riscv_pkg::RAS_UED, riscv_pkg::RAS_EC_PROTOCOL_TIMEOUT,
                       soc_ras_pkg::UNIT_SDCARD, soc_ras_pkg::SITE_SD_DATA_TIMEOUT, {10'b0, index});
      end
      if (rx_error) errors[3] <= 1'b1;
    end
    if (tx_done && (tx_crc_error || tx_timeout)) errors[4] <= 1'b1;

    // Event sets come after the register write so a new event is never lost.
    if (cmd_done) int_events[0] <= 1'b1;
    if (rx_done || tx_done || (cmd_done && (cmd_timeout || cmd_rsp_error) && (read_cmd || tx_pending)))
      int_events[1] <= 1'b1;
    if (grant_q && !grant) int_events[3] <= 1'b1;

    if (rst || !enable) begin
      read_cmd <= 1'b0;
      tx_pending <= 1'b0;
    end
    if (rst) begin
      clkdiv <= INIT_DIV;
      wide <= 1'b0;
      rdlen <= 9'd511;
      arg <= '0;
      index <= '0;
      rsp_type <= '0;
      errors <= '0;
      pending <= 1'b0;
      response_q <= '0;
      int_events <= '0;
      int_enable <= '0;
      grant_q <= 1'b0;
      irq <= 1'b0;
    end
  end

  always_comb begin
    bus_rsp = response_q;
    bus_rsp.Stall = pending;
  end
endmodule
