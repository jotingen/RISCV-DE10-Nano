module framebuffer (
  input logic clk, rst,
  input logic spi_clk, spi_rst,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  output wishbone_pkg::dst_req_t mem_req,
  input wishbone_pkg::dst_rsp_t mem_rsp,
  output logic clean_start,
  output logic [25:4] clean_first, clean_last,
  input logic clean_done,
  output logic spi_req,
  input logic spi_ack,
  output logic spi_done, sck, cs, dc, mosi
);
  localparam logic [31:0] RAM_BASE = 32'h1000_0000;
  localparam logic [32:0] RAM_END = 33'h1400_0000;
  typedef enum logic [3:0] {IDLE, PREPARE, CLEAN, HEADER, FETCH, DATA, RAW, DRAIN, ABORT} state_t;
  state_t state;
  typedef struct packed {
    logic last;
    logic skip_spi;
    logic cmd;
    logic [15:0] data;
  } word_t;

  logic [31:0] base, xy, wh, wdata;
  logic [15:0] stride;
  logic [24:0] final_row_offset;
  logic xrgb, error, raw_active;
  logic [7:0] half;
  logic [15:0] x_start, y_start;
  logic [8:0] x_end, y_end;
  logic [8:0] x, y;
  logic [8:0] x_last, y_last;
  logic [25:0] row_addr, pixel_addr, x_offset, last_byte;
  logic [32:0] frame_end;
  logic rect_valid, last_pixel, line_valid, read_pending;
  logic [21:0] line_tag;
  logic [127:0] line;
  logic [31:0] pixel_word;
  logic [15:0] pixel;
  logic [3:0] header;
  word_t raw_word, tx_word, rx_word;
  logic push, full, pop, empty, done_toggle, done_sync, done_seen;
  logic req_err, write_access;
  wishbone_pkg::bus_rsp_t response;

  function automatic logic [31:0] swap_bytes(input logic [31:0] data);
    return {data[7:0], data[15:8], data[23:16], data[31:24]};
  endfunction

  assign wdata = swap_bytes(bus_req.Data);
  assign write_access = bus_req.Cyc && bus_req.Stb && bus_req.We && !bus_rsp.Stall;
  always_comb begin
    bus_rsp = response;
    // Any write waits out a raw transfer; no address decode keeps Stall off the bus path.
    bus_rsp.Stall = raw_active && bus_req.We;
  end
  assign last_pixel = x == x_last && y == y_last;
  assign x_offset = xrgb ? {15'b0, x, 2'b0} : {16'b0, x, 1'b0};
  assign pixel_addr = row_addr + x_offset;
  assign x_start = xy[15:0];
  assign y_start = xy[31:16];
  assign x_end = x_start[8:0] + wh[8:0] - 9'd1;
  assign y_end = y_start[8:0] + wh[24:16] - 9'd1;
  assign last_byte = base[25:0] + 26'(y_last * stride) + (26'(x_last) << (xrgb ? 2 : 1));
  assign frame_end = {1'b0, base} + {8'b0, final_row_offset} + (xrgb ? 33'd1920 : 33'd960);
  assign rect_valid = base >= RAM_BASE && base[3:0] == 0 && frame_end <= RAM_END &&
                      stride >= (xrgb ? 16'd1920 : 16'd960) && stride[1:0] == 0 &&
                      x_start < 480 && y_start < 320 &&
                      wh[15:0] != 0 && wh[15:0] <= 16'd480 - x_start &&
                      wh[31:16] != 0 && wh[31:16] <= 16'd320 - y_start;

  always_comb begin
    pixel_word = swap_bytes(line[pixel_addr[3:2] * 32 +: 32]);
    if (xrgb)
      pixel = {pixel_word[23:19], pixel_word[15:10], pixel_word[7:3]};
    else
      pixel = pixel_addr[1] ? pixel_word[31:16] : pixel_word[15:0];

    tx_word = '0;
    push = 1'b0;
    case (state)
      HEADER: begin
        push = !full;
        case (header)
          0: tx_word = '{cmd:1, data:16'h002a, default:'0};
          1: tx_word.data = {8'b0, 7'b0, x_start[8]};
          2: tx_word.data = {8'b0, x_start[7:0]};
          3: tx_word.data = {8'b0, 7'b0, x_last[8]};
          4: tx_word.data = {8'b0, x_last[7:0]};
          5: tx_word = '{cmd:1, data:16'h002b, default:'0};
          6: tx_word.data = {8'b0, 7'b0, y_start[8]};
          7: tx_word.data = {8'b0, y_start[7:0]};
          8: tx_word.data = {8'b0, 7'b0, y_last[8]};
          9: tx_word.data = {8'b0, y_last[7:0]};
          default: tx_word = '{cmd:1, data:16'h002c, default:'0};
        endcase
      end
      DATA: begin
        push = !full && line_valid && line_tag == pixel_addr[25:4];
        tx_word = '{last:last_pixel, data:pixel, default:'0};
      end
      RAW: begin
        push = !full;
        tx_word = raw_word;
      end
      ABORT: begin
        push = !full;
        tx_word = '{last:1, skip_spi:1, default:'0};
      end
      default: ;
    endcase
  end

  always_comb begin
    mem_req = '0;
    mem_req.Adr = {6'b0, pixel_addr[25:4], 4'b0};
    mem_req.Sel = '1;
    mem_req.Cyc = state == FETCH;
    mem_req.Stb = mem_req.Cyc && !read_pending;
  end

  logic [31:0] rdata;
  always_comb begin
    rdata = '0;
    req_err = bus_req.Adr[1:0] != 0 || bus_req.Sel != '1;
    case (bus_req.Adr[31:2])
      'h0: begin
        rdata = {30'b0, error, state != IDLE};
      end
      'h1, 'h2: if (!bus_req.We) req_err = 1'b1;
      'h3: rdata = {24'b0, half};
      'h4: rdata = base;
      'h5: rdata = {16'b0, stride};
      'h6: rdata = {31'b0, xrgb};
      'h7: rdata = xy;
      'h8: rdata = wh;
      'h9: if (!bus_req.We || state != IDLE || !rect_valid) req_err = 1'b1;
      default: req_err = 1'b1;
    endcase
    if (bus_req.We && state != IDLE) req_err = 1'b1;
  end

  always_ff @(posedge clk) begin
    response <= '0;
    clean_start <= 1'b0;
    if (bus_req.Cyc && bus_req.Stb && !bus_rsp.Stall && !rst) begin
      response.Ack <= !req_err;
      response.Err <= req_err;
      response.Data <= swap_bytes(rdata);
      response.Tga <= bus_req.Tga;
      response.Tgd <= bus_req.Tgd;
      response.Tgc <= bus_req.Tgc;
    end

    // Follows stride a cycle later, keeping the multiply off the bus write path.
    final_row_offset <= 25'(stride * 319);

    case (state)
      IDLE: if (write_access && !req_err) begin
        case (bus_req.Adr[31:2])
          'h0: if (wdata[1]) error <= 1'b0;
          'h1, 'h2: begin
            raw_word <= '{last:1, cmd:bus_req.Adr[2], data:wdata[15:0], default:'0};
            raw_active <= 1'b1;
            state <= RAW;
          end
          'h3: begin
            half <= wdata[7:0] == 0 ? 8'd1 : wdata[7:0];
            raw_word <= '{last:1, skip_spi:1, cmd:1, data:{8'b0, wdata[7:0]}, default:'0};
            raw_active <= 1'b1;
            state <= RAW;
          end
          'h4: base <= wdata;
          'h5: stride <= wdata[15:0];
          'h6: xrgb <= wdata[0];
          'h7: xy <= wdata;
          'h8: wh <= wdata;
          'h9: begin
            x <= x_start[8:0];
            y <= y_start[8:0];
            x_last <= x_end;
            y_last <= y_end;
            row_addr <= base[25:0] + 26'(y_start[8:0] * stride);
            header <= '0;
            line_valid <= 1'b0;
            error <= 1'b0;
            state <= PREPARE;
          end
          default: ;
        endcase
      end
      PREPARE: begin
        clean_first <= pixel_addr[25:4];
        clean_last <= last_byte[25:4];
        clean_start <= 1'b1;
        state <= CLEAN;
      end
      CLEAN: if (clean_done) state <= HEADER;
      HEADER: if (push) begin
        header <= header + 1'b1;
        if (header == 10) state <= FETCH;
      end
      FETCH: begin
        if (mem_req.Stb && !mem_rsp.Stall) read_pending <= 1'b1;
        if (mem_rsp.Ack || mem_rsp.Err || mem_rsp.Rty) begin
          read_pending <= 1'b0;
          if (mem_rsp.Ack) begin
            line <= mem_rsp.Data;
            line_tag <= pixel_addr[25:4];
            line_valid <= 1'b1;
            state <= DATA;
          end else begin
            error <= 1'b1;
            state <= ABORT;
          end
        end
      end
      DATA: begin
        if (!line_valid || line_tag != pixel_addr[25:4]) state <= FETCH;
        else if (push) begin
          if (last_pixel) state <= DRAIN;
          else if (x == x_last) begin
            x <= x_start[8:0];
            y <= y + 1'b1;
            row_addr <= row_addr + {10'b0, stride};
          end else x <= x + 1'b1;
        end
      end
      RAW, ABORT: if (push) state <= DRAIN;
      DRAIN: if (done_sync != done_seen) begin
        done_seen <= done_sync;
        raw_active <= 1'b0;
        state <= IDLE;
      end
      default: state <= IDLE;
    endcase

    if (rst) begin
      state <= IDLE;
      base <= RAM_BASE;
      stride <= 16'd960;
      final_row_offset <= 25'(960 * 319);
      xrgb <= 1'b0;
      xy <= '0;
      wh <= {16'd320, 16'd480};
      half <= 8'd2;
      read_pending <= 1'b0;
      done_seen <= 1'b0;
      clean_start <= 1'b0;
      error <= 1'b0;
      raw_active <= 1'b0;
    end
  end

  async_fifo #(.WIDTH($bits(word_t)), .ADDR(4)) words (
    .wclk(clk), .wrst(rst), .wpush(push), .wdata(tx_word), .wfull(full),
    .rclk(spi_clk), .rrst(spi_rst), .rpop(pop), .rdata(rx_word), .rempty(empty)
  );
  bit_sync finish_sync (.clk(clk), .d(done_toggle), .q(done_sync));

  logic [7:0] spi_half;
  logic bit_tick, granted, align, tail;
  logic [15:0] shift;
  logic [4:0] bits_left;
  assign spi_req = !empty && !rx_word.skip_spi && !granted && cs;
  assign pop = !empty && cs && (rx_word.skip_spi || align);
  assign mosi = shift[15];
  ILI9486_clk bit_clock (
    .clk(spi_clk), .rst(spi_rst || align || tail),
    .half(spi_half), .SCK_clk(bit_tick), .SCK(sck)
  );

  logic word_last;
  always_ff @(posedge spi_clk) begin
    spi_done <= 1'b0;
    if (spi_ack) granted <= 1'b1;
    if (granted && cs && bit_tick) align <= 1'b1;
    // Keep SCK low around both CS edges. The shield divides SCK by 16
    // with a counter reset by LCD_CS.
    if (pop) begin
      if (rx_word.skip_spi) begin
        if (rx_word.cmd)
          spi_half <= rx_word.data[7:0];
        done_toggle <= ~done_toggle;
      end else begin
        granted <= 1'b0;
        align <= 1'b0;
        cs <= 1'b0;
        dc <= !rx_word.cmd;
        shift <= rx_word.data;
        bits_left <= 5'd16;
        word_last <= rx_word.last;
      end
    end else if (tail) begin
      tail <= 1'b0;
      cs <= 1'b1;
      spi_done <= 1'b1;
      if (word_last) done_toggle <= ~done_toggle;
    end else if (!cs && bit_tick) begin
      shift <= {shift[14:0], 1'b0};
      bits_left <= bits_left - 1'b1;
      if (bits_left == 1) tail <= 1'b1;
    end
    if (spi_rst) begin
      spi_half <= 8'd2;
      granted <= 1'b0;
      align <= 1'b0;
      tail <= 1'b0;
      cs <= 1'b1;
      dc <= 1'b0;
      shift <= '0;
      done_toggle <= 1'b0;
      spi_done <= 1'b0;
    end
  end

endmodule
