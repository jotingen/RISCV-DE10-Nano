// 640x480@60 HDMI scanout through the board's ADV7513.
//
// Core-clock side: registers, page flip and a line fetcher that reads each
// source row from DDR3 as one burst (mem_len + 1 16-byte beats, one request)
// into a 4-row buffer, two output lines ahead.
// Pixel side: periph_clk (50 MHz) with a /2 enable gives the 25 MHz pixel
// clock; HDMI_TX_CLK is forwarded and data changes on its falling edge.
//
// Registers (little-endian to software), offsets from 0xC200_0000:
//   0x00 CTRL    [0] scan out the image  [1] XRGB8888 (else RGB565)  [2] 2x scale
//                [3] built-in test pattern instead of the image and border
//                (no DDR3 access)  [8] write 1: rerun the ADV7513 setup
//   0x04 STATUS  [0] flip pending  [1] in vertical blank  [2] line fetch
//                underflow (write 1 to clear)  [3] ADV7513 setup done
//                [4] ADV7513 did not acknowledge
//   0x08 FRONT   buffer being scanned out
//   0x0C FLIP    write a buffer address: its cache lines are cleaned to DDR3
//                and it becomes FRONT at the next vertical blank. Writing while
//                STATUS[0] is set, or an unaligned/out-of-DDR3 address, is Err.
//   0x10 SIZE    [9:0] source width, [25:16] source height (pixels)
//   0x14 STRIDE  source bytes per row (multiple of 16)
//   0x18 FRAMES  vertical blank counter
//   0x1C BORDER  0x00RRGGBB shown outside the image
//   0x20 INT_STATUS  write 1 to clear: [0] vertical blank started  [1] page
//                flip completed (FRONT updated)  [2] line fetch underflow
//   0x24 INT_ENABLE  [2:0] irq = |(INT_STATUS & INT_ENABLE), level-sensitive
// CTRL, SIZE and STRIDE take effect at the next vertical blank. The image is
// centred; width must be a multiple of 8 (RGB565) or 4 (XRGB8888) and the
// scaled size must fit 640x480, otherwise only the border is shown.
module hdmi_display #(
  parameter bit SCANOUT_FETCH = 1'b1
) (
  input  logic clk,
  input  logic rst,
  input  wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  output wishbone_pkg::dst_req_t mem_req,
  output logic [7:0]             mem_len,
  input  wishbone_pkg::dst_rsp_t mem_rsp,
  output logic        clean_start,
  output logic [wishbone_pkg::DDR3_ADDR_W-1:4] clean_first, clean_last,
  input  logic        clean_done,
  output logic        vblank_start,
  output logic        irq,

  input  logic        pclk,
  input  logic        prst,
  output logic        tx_clk,
  output logic        tx_de,
  output logic        tx_hs,
  output logic        tx_vs,
  output logic [23:0] tx_d,
  input  logic        tx_int_n,
  output logic        scl_oe,
  output logic        sda_oe,
  input  logic        sda_in
);
  localparam logic [31:0] RAM_BASE = wishbone_pkg::DDR3_BASE;
  localparam logic [32:0] RAM_END = {1'b0, wishbone_pkg::DDR3_BASE} + {1'b0, wishbone_pkg::DDR3_BYTES};
  localparam int AW = wishbone_pkg::DDR3_ADDR_W;
  localparam logic [10:0] H_ACTIVE = 640, H_TOTAL = 800, H_SYNC = 656, H_SYNC_END = 752;
  localparam logic [10:0] V_ACTIVE = 480, V_TOTAL = 525, V_SYNC = 490, V_SYNC_END = 492;

  function automatic logic [31:0] swap_bytes(input logic [31:0] data);
    return {data[7:0], data[15:8], data[23:16], data[31:24]};
  endfunction

  // ---------------------------------------------------------------- core side
  logic [3:0] ctrl, act_ctrl;
  logic [9:0] width, height, act_width, act_height;
  logic [15:0] stride, act_stride;
  logic [31:0] front, back, frames;
  logic [23:0] border;
  logic pending, cleaning, underflow, retrigger, underflow_set;
  logic act_valid;
  logic [2:0] int_status, int_enable;
  logic [10:0] x0, y0, x_end, y_end;

  logic [31:0] wdata, rdata;
  logic access, req_err;
  logic [32:0] flip_end;
  logic [31:0] wdata_off;
  logic [32:0] flip_end_off;
  wishbone_pkg::bus_rsp_t response;

  logic frame_sync, frame_seen, line_sync, line_seen, vblank_sync, init_done_sync, nack_sync;
  logic frame_toggle, line_toggle, in_vblank, init_done, nack, retrigger_toggle;
  logic [9:0] req_line;

  assign wdata = swap_bytes(bus_req.Data);
  assign access = bus_req.Cyc && bus_req.Stb;
  assign flip_end = {1'b0, wdata} + 33'(height * stride);
  assign wdata_off = wdata - RAM_BASE;
  assign flip_end_off = flip_end - {1'b0, RAM_BASE};
  assign bus_rsp = response;

  always_comb begin
    rdata = '0;
    req_err = bus_req.Adr[1:0] != 0 || bus_req.Sel != '1;
    case (bus_req.Adr[15:2])
      'h0: rdata = {28'b0, ctrl};
      'h1: rdata = {27'b0, nack_sync, init_done_sync, underflow, vblank_sync, pending};
      'h2: rdata = front;
      'h3: begin
        rdata = back;
        if (bus_req.We && (pending || height == 0 || stride == 0 || wdata[3:0] != 0 || wdata < RAM_BASE || flip_end > RAM_END))
          req_err = 1'b1;
      end
      'h4: rdata = {6'b0, height, 6'b0, width};
      'h5: rdata = {16'b0, stride};
      'h6: rdata = frames;
      'h7: rdata = {8'b0, border};
      'h8: rdata = {29'b0, int_status};
      'h9: rdata = {29'b0, int_enable};
      default: req_err = 1'b1;
    endcase
  end

  bit_sync frame_cdc (.clk(clk), .d(frame_toggle), .q(frame_sync));
  bit_sync line_cdc (.clk(clk), .d(line_toggle), .q(line_sync));
  bit_sync vblank_cdc (.clk(clk), .d(in_vblank), .q(vblank_sync));
  bit_sync done_cdc (.clk(clk), .d(init_done), .q(init_done_sync));
  bit_sync nack_cdc (.clk(clk), .d(nack), .q(nack_sync));

  always_ff @(posedge clk) begin
    response <= '0;
    clean_start <= 1'b0;
    vblank_start <= 1'b0;
    irq <= |(int_status & int_enable);
    if (access && !rst) begin
      response.Ack <= !req_err;
      response.Err <= req_err;
      response.Data <= swap_bytes(rdata);
      response.Tga <= bus_req.Tga;
      response.Tgd <= bus_req.Tgd;
      response.Tgc <= bus_req.Tgc;
      if (bus_req.We && !req_err) case (bus_req.Adr[15:2])
        'h0: begin
          ctrl <= wdata[3:0];
          if (wdata[8]) retrigger_toggle <= !retrigger_toggle;
        end
        'h1: if (wdata[2]) underflow <= 1'b0;
        'h3: begin
          back <= wdata;
          pending <= 1'b1;
          cleaning <= 1'b1;
          clean_first <= wdata_off[AW-1:4];
          clean_last <= flip_end_off[AW-1:4] - 1'b1;
          clean_start <= 1'b1;
        end
        'h4: begin
          width <= wdata[9:0];
          height <= wdata[25:16];
        end
        'h5: stride <= wdata[15:0];
        'h7: border <= wdata[23:0];
        'h8: int_status <= int_status & ~wdata[2:0];
        'h9: int_enable <= wdata[2:0];
        default: ;
      endcase
    end
    if (clean_done) cleaning <= 1'b0;
    if (underflow_set) begin
      underflow <= 1'b1;
      int_status[2] <= 1'b1;
    end

    if (frame_sync != frame_seen) begin
      frame_seen <= frame_sync;
      vblank_start <= 1'b1;
      int_status[0] <= 1'b1;
      frames <= frames + 1'b1;
      act_ctrl <= ctrl;
      act_width <= width;
      act_height <= height;
      act_stride <= stride;
      if (pending && !cleaning) begin
        front <= back;
        pending <= 1'b0;
        int_status[1] <= 1'b1;
      end
    end

    if (rst) begin
      ctrl <= '0;
      act_ctrl <= '0;
      width <= 10'd320;
      height <= 10'd240;
      stride <= 16'd640;
      act_width <= 10'd320;
      act_height <= 10'd240;
      act_stride <= 16'd640;
      front <= RAM_BASE;
      back <= RAM_BASE;
      frames <= '0;
      border <= '0;
      pending <= 1'b0;
      cleaning <= 1'b0;
      underflow <= 1'b0;
      retrigger_toggle <= 1'b0;
      frame_seen <= 1'b0;
      int_status <= '0;
      int_enable <= '0;
      irq <= 1'b0;
    end
  end

  // Placement of the active image, quasi-static for the pixel side (changes
  // only during vertical blank).
  logic [10:0] out_w, out_h;
  always_ff @(posedge clk) begin
    out_w <= act_ctrl[2] ? {act_width, 1'b0} : {1'b0, act_width};
    out_h <= act_ctrl[2] ? {act_height, 1'b0} : {1'b0, act_height};
    act_valid <= act_ctrl[0] && !act_ctrl[3] && out_w != 0 && out_h != 0 && out_w <= H_ACTIVE && out_h <= V_ACTIVE &&
                 (act_ctrl[1] ? act_width[1:0] == 0 : act_width[2:0] == 0) &&
                 act_stride[3:0] == 0 && act_stride >= (act_ctrl[1] ? {4'b0, act_width, 2'b0}
                                                                     : {5'b0, act_width, 1'b0});
    x0 <= (H_ACTIVE - out_w) >> 1;
    y0 <= (V_ACTIVE - out_h) >> 1;
    x_end <= (H_ACTIVE + out_w) >> 1;
    y_end <= (V_ACTIVE + out_h) >> 1;
  end

  // Line fetcher: each pixel-side line start asks for the row shown two lines on.
  logic [127:0] line_mem [1024];
  logic fetching, issued, row_write;
  logic [9:0] fetch_row;
  logic [10:0] rel;
  logic [7:0] chunk, chunks;
  logic [AW-1:4] fetch_addr;
  logic [31:0] front_off;
  assign front_off = front - RAM_BASE;
  logic [9:0] want_line;
  logic want;

  assign rel = {1'b0, want_line} - y0;
  assign chunks = act_ctrl[1] ? act_width[9:2] : {1'b0, act_width[9:3]};

  always_comb begin
    mem_req = '0;
    mem_req.Adr = 32'({fetch_addr, 4'b0});
    mem_req.Sel = '1;
    mem_req.Cyc = fetching;
    mem_req.Stb = fetching && !issued;
  end
  assign mem_len = chunks - 1'b1;

  always_ff @(posedge clk) begin
    row_write <= 1'b0;
    underflow_set <= 1'b0;
    want <= 1'b0;
    if (line_sync != line_seen) begin
      line_seen <= line_sync;
      want_line <= req_line;
      want <= SCANOUT_FETCH && act_valid;
    end
    if (want && {1'b0, want_line} >= y0 && {1'b0, want_line} < y_end && !(act_ctrl[2] && rel[0])) begin
      if (fetching)
        underflow_set <= 1'b1;
      else begin
        fetch_row <= act_ctrl[2] ? rel[10:1] : rel[9:0];
        row_write <= 1'b1;
      end
    end
    if (row_write) begin
      fetching <= 1'b1;
      issued <= 1'b0;
      chunk <= '0;
      fetch_addr <= front_off[AW-1:4] + (AW-4)'((fetch_row * act_stride) >> 4);
    end
    if (fetching) begin
      if (mem_req.Stb && !mem_rsp.Stall) issued <= 1'b1;
      // The burst returns one beat per Ack; Err or Rty ends it early.
      if (mem_rsp.Ack) begin
        line_mem[{fetch_row[1:0], chunk}] <= mem_rsp.Data;
        chunk <= chunk + 1'b1;
        if (chunk + 1'b1 == chunks) fetching <= 1'b0;
      end
      if (mem_rsp.Err || mem_rsp.Rty) fetching <= 1'b0;
    end
    if (rst) begin
      fetching <= 1'b0;
      issued <= 1'b0;
      line_seen <= 1'b0;
    end
  end

  // --------------------------------------------------------------- pixel side
  logic ce;
  logic [10:0] h, v;
  logic [127:0] chunk_q;
  logic [2:0] sub_q;
  logic de_p, hs_p, vs_p, img_p, pat_p;
  logic [23:0] pat_rgb;
  logic [9:0] col, row;
  logic [7:0] rd_chunk;
  logic [31:0] word;
  logic [15:0] p565;
  logic [23:0] rgb;
  logic xrgb_q;

  assign col = 10'(act_ctrl[2] ? (h - x0) >> 1 : h - x0);
  assign row = 10'(act_ctrl[2] ? (v - y0) >> 1 : v - y0);
  assign rd_chunk = act_ctrl[1] ? col[9:2] : {1'b0, col[9:3]};

  always_ff @(posedge pclk) begin
    ce <= !ce;
    if (ce) begin
      if (h == H_TOTAL - 1) begin
        h <= '0;
        v <= v == V_TOTAL - 1 ? '0 : v + 1'b1;
      end else
        h <= h + 1'b1;
      if (h == H_TOTAL - 1) begin
        line_toggle <= !line_toggle;
        req_line <= 10'((v + 11'd3) % V_TOTAL);
        if (v == V_ACTIVE - 1) frame_toggle <= !frame_toggle;
      end
      in_vblank <= v >= V_ACTIVE;

      chunk_q <= line_mem[{row[1:0], rd_chunk}];
      sub_q <= act_ctrl[1] ? {1'b0, col[1:0]} : col[2:0];
      xrgb_q <= act_ctrl[1];
      de_p <= h < H_ACTIVE && v < V_ACTIVE;
      hs_p <= !(h >= H_SYNC && h < H_SYNC_END);
      vs_p <= !(v >= V_SYNC && v < V_SYNC_END);
      img_p <= act_valid && h >= x0 && h < x_end && v >= y0 && v < y_end;
      // Test pattern: 64-pixel colour bars (white, yellow, cyan, green, magenta,
      // red, blue, black, repeating), a black-to-white ramp in the bottom quarter
      // and a white outline on the edge pixels.
      pat_p <= act_ctrl[3];
      if (h == 0 || h == H_ACTIVE - 1 || v == 0 || v == V_ACTIVE - 1)
        pat_rgb <= 24'hFFFFFF;
      else if (v >= 11'd360)
        pat_rgb <= {3{h[9] ? 8'hFF : h[8:1]}};
      else
        pat_rgb <= {{8{h[7]}}, {8{h[8]}}, {8{h[6]}}} ^ 24'hFFFFFF;
    end
    if (prst) begin
      ce <= 1'b0;
      h <= '0;
      v <= '0;
      line_toggle <= 1'b0;
      frame_toggle <= 1'b0;
      req_line <= '0;
      de_p <= '0;
      img_p <= '0;
    end
  end

  // One enable after the address, chunk_q/sub_q hold the pixel for de_p etc.
  // Bytes within the fetched line are in bus (big-endian word) order.
  always_comb begin
    word = swap_bytes(chunk_q[{(xrgb_q ? sub_q[1:0] : sub_q[2:1]), 5'b0} +: 32]);
    p565 = sub_q[0] ? word[31:16] : word[15:0];
    rgb = xrgb_q ? word[23:0]
                 : {p565[15:11], p565[15:13], p565[10:5], p565[10:9], p565[4:0], p565[4:2]};
  end

  logic [23:0] border_q;
  always_ff @(posedge pclk) begin
    border_q <= border;
    if (ce) begin
      tx_clk <= 1'b0;
      tx_de <= de_p;
      tx_hs <= hs_p;
      tx_vs <= vs_p;
      tx_d <= !de_p ? 24'h0 : pat_p ? pat_rgb : img_p ? rgb : border_q;
    end else
      tx_clk <= 1'b1;
  end

  // ----------------------------------------------------------- ADV7513 setup
  localparam int INIT_WRITES = 31;
  localparam logic [15:0] INIT_TABLE [INIT_WRITES] = '{
    16'h9803, 16'h0100, 16'h0218, 16'h0300, 16'h1470, 16'h1520, 16'h1630, 16'h1846,
    16'h4080, 16'h4110, 16'h49A8, 16'h5510, 16'h5608, 16'h96F6, 16'h7307, 16'h761F,
    16'h9803, 16'h9902, 16'h9AE0, 16'h9C30, 16'h9D61, 16'hA2A4, 16'hA3A4, 16'hA504,
    16'hAB40, 16'hAF16, 16'hBA60, 16'hD1FF, 16'hDE10, 16'hE460, 16'hFA7D
  };
  typedef enum logic [2:0] {I_IDLE, I_START, I_BIT, I_ACK, I_STOP, I_GAP} i2c_state_t;
  i2c_state_t istate;
  logic [6:0] tick;
  logic [1:0] phase;
  logic [4:0] index;
  logic [1:0] byte_n;
  logic [2:0] bit_n;
  logic [7:0] tx_byte;
  logic int_sync, int_prev, retrig_sync, retrig_seen, sda_sync, kick;

  bit_sync int_cdc (.clk(pclk), .d(tx_int_n), .q(int_sync));
  bit_sync retrig_cdc (.clk(pclk), .d(retrigger_toggle), .q(retrig_sync));
  bit_sync sda_cdc (.clk(pclk), .d(sda_in), .q(sda_sync));

  always_comb
    case (byte_n)
      2'd0: tx_byte = 8'h72;
      2'd1: tx_byte = INIT_TABLE[index][15:8];
      default: tx_byte = INIT_TABLE[index][7:0];
    endcase

  // Each SCL period has four 2.5 us phases (100 kHz).
  always_ff @(posedge pclk) begin
    int_prev <= int_sync;
    kick <= kick || (int_prev && !int_sync) || (retrig_sync != retrig_seen);
    retrig_seen <= retrig_sync;
    if (tick != 0)
      tick <= tick - 1'b1;
    else begin
      tick <= 7'd124;
      phase <= phase + 1'b1;
      case (istate)
        I_IDLE: if (kick && phase == 2'd3) begin
          kick <= 1'b0;
          index <= '0;
          nack <= 1'b0;
          init_done <= 1'b0;
          istate <= I_START;
        end
        I_START: case (phase)
          2'd0: begin sda_oe <= 1'b0; scl_oe <= 1'b0; end
          2'd1: sda_oe <= 1'b1;
          2'd2: scl_oe <= 1'b1;
          2'd3: begin byte_n <= '0; bit_n <= 3'd7; istate <= I_BIT; end
        endcase
        I_BIT: case (phase)
          2'd0: sda_oe <= !tx_byte[bit_n];
          2'd1: scl_oe <= 1'b0;
          2'd2: scl_oe <= 1'b1;
          2'd3: if (bit_n == 0) istate <= I_ACK; else bit_n <= bit_n - 1'b1;
        endcase
        I_ACK: case (phase)
          2'd0: sda_oe <= 1'b0;
          2'd1: scl_oe <= 1'b0;
          2'd2: begin
            if (sda_sync) nack <= 1'b1;
            scl_oe <= 1'b1;
          end
          2'd3: if (byte_n == 2'd2) istate <= I_STOP;
                else begin byte_n <= byte_n + 1'b1; bit_n <= 3'd7; istate <= I_BIT; end
        endcase
        I_STOP: case (phase)
          2'd0: sda_oe <= 1'b1;
          2'd1: scl_oe <= 1'b0;
          2'd2: sda_oe <= 1'b0;
          2'd3: istate <= I_GAP;
        endcase
        I_GAP: if (phase == 2'd3) begin
          if (index == 5'(INIT_WRITES - 1)) begin
            init_done <= 1'b1;
            istate <= I_IDLE;
          end else begin
            index <= index + 1'b1;
            istate <= I_START;
          end
        end
        default: istate <= I_IDLE;
      endcase
    end
    if (prst) begin
      istate <= I_IDLE;
      tick <= '0;
      phase <= '0;
      scl_oe <= 1'b0;
      sda_oe <= 1'b0;
      kick <= 1'b1;
      nack <= 1'b0;
      init_done <= 1'b0;
      int_prev <= 1'b1;
      retrig_seen <= 1'b0;
    end
  end
endmodule
