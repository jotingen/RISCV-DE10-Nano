// SiFive SPI0 register subset for Linux spi-sifive: one native chip select,
// single-lane 8-bit transfers, eight entries per FIFO, and no XIP or DMA.
// Wishbone uses native (little-endian) byte lanes.
module de10_pio_spi #(
  parameter int RESET_CYCLES = 50_000  // 1 ms on the board's 50 MHz clock
) (
  input logic clk, rst,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  output logic sck, mosi, cs_n, eth_reset_n,
  input logic miso,
  output logic irq
);
  localparam logic [11:0] SCKDIV = 'h00, SCKMODE = 'h04, CSID = 'h10,
                          CSDEF = 'h14, CSMODE = 'h18, DELAY0 = 'h28,
                          DELAY1 = 'h2c, FMT = 'h40, TXDATA = 'h48,
                          RXDATA = 'h4c, TXMARK = 'h50, RXMARK = 'h54,
                          IE = 'h70, IP = 'h74;
  localparam logic [1:0] CS_AUTO = 0, CS_HOLD = 2;
  localparam int RESET_BITS = RESET_CYCLES > 1 ? $clog2(RESET_CYCLES + 1) : 1;

  logic [RESET_BITS-1:0] reset_left;
  logic [11:0] divider, tick_left;
  logic [1:0] mode, cs_mode, irq_en, pending;
  logic cs_idle, auto_selected, dir_tx, lsb_first;
  logic [7:0] cs_sck, sck_cs, inter_cs, inter_xfr;
  logic [2:0] tx_mark, rx_mark;
  logic [7:0] tx_fifo [8], rx_fifo [8];
  logic [2:0] tx_head, tx_tail, rx_head, rx_tail;
  logic [3:0] tx_count, rx_count;
  logic tx_push, tx_pop, rx_push, rx_pop, finish, selected, rx_space;
  logic access, write;
  logic [11:0] offset;
  logic [31:0] read_data;
  logic [11:0] write_lo;
  logic [7:0] write_hi;
  logic [7:0] tx_shift, rx_shift;
  logic [2:0] bit_count;
  logic [8:0] delay_left;
  typedef enum logic [2:0] {IDLE, SETUP, SHIFT, FINISH, GAP} state_t;
  state_t state;

  // Keep the shortest half period at 40 ns for GPIO and jumper-wire timing.
  function automatic logic [11:0] safe_divider(input logic [11:0] value);
    return value == 0 ? 12'd1 : value;
  endfunction

  function automatic logic [8:0] delay_halves(input logic [7:0] value);
    return value == 0 ? 9'd0 : {value, 1'b0} - 9'd1;
  endfunction

  assign selected = cs_mode == CS_HOLD || (cs_mode == CS_AUTO && auto_selected);
  assign cs_n = !eth_reset_n || (cs_idle ^ selected);
  // Count a shifting TX byte until its final edge and hold time have elapsed.
  // The Linux driver waits on TXMARK=1 before changing format or releasing CS.
  assign pending[0] = (tx_count + 4'(auto_selected)) < {1'b0, tx_mark};
  assign pending[1] = rx_count > {1'b0, rx_mark};
  assign access = bus_req.Cyc && bus_req.Stb;
  assign write = access && bus_req.We;
  assign offset = {bus_req.Adr[11:2], 2'b00};
  assign finish = state == FINISH && tick_left == 0 && delay_left == 0;
  assign rx_space = dir_tx || (rx_count + 4'(finish)) < 4'd8;
  assign tx_pop = eth_reset_n && tx_count != 0 && rx_space && (state == IDLE || finish);
  assign tx_push = write && offset == TXDATA && bus_req.Sel[0] && tx_count != 8;
  assign rx_push = finish && !dir_tx;
  assign rx_pop = access && !bus_req.We && offset == RXDATA && rx_count != 0;

  always_comb begin
    read_data = '0;
    case (offset)
      SCKDIV:  read_data[11:0] = divider;
      SCKMODE: read_data[1:0] = mode;
      CSID:    read_data = '0;
      CSDEF:   read_data[0] = cs_idle;  // Probing writable bits finds exactly one CS.
      CSMODE:  read_data[1:0] = cs_mode;
      DELAY0:  read_data = {8'b0, sck_cs, 8'b0, cs_sck};
      DELAY1:  read_data = {8'b0, inter_xfr, 8'b0, inter_cs};
      FMT:     read_data = {12'b0, 4'd8, 12'b0, dir_tx, lsb_first, 2'b0};
      TXDATA:  read_data[31] = tx_count == 8;
      RXDATA:  read_data = rx_count == 0 ? 32'h8000_0000 : {24'b0, rx_fifo[rx_head]};
      TXMARK:  read_data[2:0] = tx_mark;
      RXMARK:  read_data[2:0] = rx_mark;
      IE:      read_data[1:0] = irq_en;
      IP:      read_data[1:0] = pending;
      default: read_data = '0;
    endcase
    write_lo = {bus_req.Sel[1] ? bus_req.Data[11:8] : read_data[11:8],
                bus_req.Sel[0] ? bus_req.Data[7:0] : read_data[7:0]};
    write_hi = bus_req.Sel[2] ? bus_req.Data[23:16] : read_data[23:16];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      reset_left <= RESET_BITS'(RESET_CYCLES);
      eth_reset_n <= 1'b0;
      irq <= 1'b0;
      divider <= 12'd2;
      mode <= '0;
      cs_idle <= 1'b1;
      cs_mode <= CS_AUTO;
      {cs_sck, sck_cs, inter_cs, inter_xfr} <= {8'd1, 8'd1, 8'd1, 8'd0};
      {auto_selected, dir_tx, lsb_first, irq_en, tx_mark, rx_mark} <= '0;
      {tx_head, tx_tail, rx_head, rx_tail, tx_count, rx_count} <= '0;
      {sck, mosi, tick_left, delay_left, bit_count, tx_shift, rx_shift} <= '0;
      bus_rsp <= '0;
      state <= IDLE;
    end else begin
      if (reset_left != 0) reset_left <= reset_left - 1'b1;
      if (reset_left <= 1) eth_reset_n <= 1'b1;
      irq <= |(irq_en & pending);
      bus_rsp <= '0;
      if (access) begin
        bus_rsp.Ack <= 1'b1;
        bus_rsp.Data <= read_data;
        {bus_rsp.Tga, bus_rsp.Tgd, bus_rsp.Tgc} <= {bus_req.Tga, bus_req.Tgd, bus_req.Tgc};
      end

      if (write) begin
        case (offset)
          SCKDIV:  divider <= safe_divider(write_lo);
          SCKMODE: mode <= write_lo[1:0];
          CSDEF:   cs_idle <= write_lo[0];
          CSMODE:  cs_mode <= write_lo[1:0];
          DELAY0:  {sck_cs, cs_sck} <= {write_hi, write_lo[7:0]};
          DELAY1:  {inter_xfr, inter_cs} <= {write_hi, write_lo[7:0]};
          FMT:     {dir_tx, lsb_first} <= write_lo[3:2];
          TXMARK:  tx_mark <= write_lo[2:0];
          RXMARK:  rx_mark <= write_lo[2:0];
          IE:      irq_en <= write_lo[1:0];
          default: ;
        endcase
      end

      if (tx_push) begin
        tx_fifo[tx_tail] <= bus_req.Data[7:0];
        tx_tail <= tx_tail + 1'b1;
      end
      if (tx_pop) tx_head <= tx_head + 1'b1;
      if (tx_push != tx_pop) tx_count <= tx_push ? tx_count + 1'b1 : tx_count - 1'b1;
      if (rx_push) begin
        rx_fifo[rx_tail] <= rx_shift;
        rx_tail <= rx_tail + 1'b1;
      end
      if (rx_pop) rx_head <= rx_head + 1'b1;
      if (rx_push != rx_pop) rx_count <= rx_push ? rx_count + 1'b1 : rx_count - 1'b1;

      if (tx_pop) begin
        state <= SETUP;
        auto_selected <= 1'b1;
        sck <= mode[1];
        tx_shift <= tx_fifo[tx_head];
        rx_shift <= '0;
        bit_count <= '0;
        if (!mode[0]) mosi <= tx_fifo[tx_head][lsb_first ? 0 : 7];
        delay_left <= delay_halves(finish ? inter_xfr : cs_sck);
        tick_left <= divider;
      end else if (state == IDLE) begin
        sck <= mode[1];
      end else if (tick_left != 0) begin
        tick_left <= tick_left - 1'b1;
      end else begin
        tick_left <= divider;
        if (delay_left != 0) begin
          delay_left <= delay_left - 1'b1;
        end else if (state == SETUP || state == SHIFT) begin
          state <= SHIFT;
          sck <= ~sck;
          if (sck == (mode[1] ^ mode[0]))
            rx_shift <= lsb_first ? {miso, rx_shift[7:1]} : {rx_shift[6:0], miso};
          if (sck == mode[1]) begin
            if (mode[0]) mosi <= lsb_first ? tx_shift[0] : tx_shift[7];
          end else begin
            bit_count <= bit_count + 1'b1;
            tx_shift <= lsb_first ? {1'b0, tx_shift[7:1]} : {tx_shift[6:0], 1'b0};
            if (bit_count == 7) begin
              state <= FINISH;
              delay_left <= delay_halves(sck_cs);
            end else if (!mode[0]) begin
              mosi <= lsb_first ? tx_shift[1] : tx_shift[6];
            end
          end
        end else if (finish && cs_mode == CS_AUTO) begin
          auto_selected <= 1'b0;
          state <= GAP;
          delay_left <= delay_halves(inter_cs);
        end else begin
          auto_selected <= 1'b0;
          state <= IDLE;
        end
      end
    end
  end
endmodule
