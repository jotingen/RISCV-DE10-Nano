// Registers (word offsets): 0 data, 1 baud divider, 2 RX count, 3 line status.
// Line status is sticky and write-1-to-clear: bit 0 RX overrun (byte dropped),
// bit 1 parity error, bit 2 framing error. Each line error also raises a RAS
// event for the SoC error bank. Unmapped offsets are terminated with Err.
module uart (
  input logic clk,
  input logic rst,
  output logic GND,
  output logic TXD,
  input logic RXD,
  input logic CTS,
  output logic RTS,
  output logic IRQ,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  output riscv_pkg::ras_error_t ras_error
);
  localparam int FIFO_DEPTH = 16;
  localparam logic [4:0] FIFO_FULL = 5'(FIFO_DEPTH);
  typedef enum logic [2:0] {IDLE, START, DATA, PARITY, STOP} uart_state_t;

  logic [31:0] baud, tx_timer, rx_timer;
  logic [7:0] tx_fifo [FIFO_DEPTH], rx_fifo [FIFO_DEPTH];
  logic [3:0] tx_rd, tx_wr, rx_rd, rx_wr;
  logic [4:0] tx_count, rx_count;
  logic [7:0] tx_byte, rx_byte;
  logic [2:0] tx_bit, rx_bit;
  logic rx_meta, rx_sync;
  logic tx_push, tx_pop, rx_push, rx_pop;
  logic bus_access, stalled;
  logic ack, err, tga, tgd;
  logic rx_parity_bad, rx_done, rx_overrun, rx_framing;
  logic [2:0] status;
  logic [3:0] tgc;
  logic [31:0] read_data, bus_word, reg_data;
  uart_state_t tx_state, rx_state;

  // The board bus puts the lowest-addressed byte in lane 3.
  assign bus_word = {bus_req.Data[7:0], bus_req.Data[15:8],
                     bus_req.Data[23:16], bus_req.Data[31:24]};
  assign bus_rsp = '{Stall: stalled, Ack: ack, Err: err, Rty: 1'b0,
                     Data: read_data, Tga: tga, Tgd: tgd, Tgc: tgc};
  assign stalled = bus_req.Cyc && bus_req.Stb && bus_req.We &&
                   bus_req.Adr[31:2] == 0 && bus_req.Sel[3] && tx_count == FIFO_FULL;
  assign bus_access = bus_req.Cyc && bus_req.Stb && !stalled;
  assign tx_push = bus_access && bus_req.We && bus_req.Adr[31:2] == 0 && bus_req.Sel[3];
  assign tx_pop = tx_state == IDLE && CTS && baud != 0 && tx_count != 0;
  assign rx_pop = bus_access && !bus_req.We && bus_req.Adr[31:2] == 0 &&
                  bus_req.Sel[3] && rx_count != 0;
  assign rx_done = rx_state == STOP && rx_timer == 0;
  assign rx_overrun = rx_done && rx_count == FIFO_FULL && !rx_pop;
  assign rx_framing = rx_done && !rx_sync;
  assign rx_push = rx_done && !rx_overrun;

  assign GND = 1'b0;
  assign RTS = rx_count == FIFO_FULL;
  assign IRQ = rx_count != 0;

  always_comb begin
    case (bus_req.Adr[31:2])
      0: reg_data = rx_count != 0 ? {24'b0, rx_fifo[rx_rd]} : '0;
      1: reg_data = baud;
      2: reg_data = {27'b0, rx_count};
      3: reg_data = {29'b0, status};
      default: reg_data = '0;
    endcase
    case (tx_state)
      START: TXD = 1'b0;
      DATA: TXD = tx_byte[tx_bit];
      PARITY: TXD = ^tx_byte;
      default: TXD = 1'b1;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      baud <= '0;
      ack <= 1'b0;
      err <= 1'b0;
      read_data <= '0;
      {tga, tgd, tgc} <= '0;
    end else begin
      ack <= bus_access && bus_req.Adr[31:2] <= 3;
      err <= bus_access && bus_req.Adr[31:2] > 3;
      if (bus_access) begin
        {tga, tgd, tgc} <= {bus_req.Tga, bus_req.Tgd, bus_req.Tgc};
        for (int n = 0; n < 4; n++) begin
          read_data[8*(3-n) +: 8] <= !bus_req.We && bus_req.Sel[3-n] ? reg_data[8*n +: 8] : '0;
          if (bus_req.We && bus_req.Adr[31:2] == 1 && bus_req.Sel[3-n])
            baud[8*n +: 8] <= bus_word[8*n +: 8];
        end
      end
    end
  end

  always_ff @(posedge clk) begin
    riscv_pkg::ras_error_t e;
    e = '0;
    if (rx_overrun)
      e = soc_ras_pkg::soc_event(riscv_pkg::RAS_UED, soc_ras_pkg::EC_OTHER,
        soc_ras_pkg::UNIT_UART, soc_ras_pkg::SITE_UART_OVERRUN, {8'b0, rx_byte});
    if (rx_done && rx_parity_bad)
      e = riscv_pkg::ras_merge(e, soc_ras_pkg::soc_event(riscv_pkg::RAS_UED,
        riscv_pkg::RAS_EC_PROTOCOL_IO, soc_ras_pkg::UNIT_UART,
        soc_ras_pkg::SITE_UART_PARITY, {8'b0, rx_byte}));
    if (rx_framing)
      e = riscv_pkg::ras_merge(e, soc_ras_pkg::soc_event(riscv_pkg::RAS_UED,
        riscv_pkg::RAS_EC_PROTOCOL_IO, soc_ras_pkg::UNIT_UART,
        soc_ras_pkg::SITE_UART_FRAMING, {8'b0, rx_byte}));
    ras_error <= e;
    if (bus_access && bus_req.We && bus_req.Adr[31:2] == 3 && bus_req.Sel[3])
      status <= status & ~bus_word[2:0];
    if (rx_overrun) status[0] <= 1'b1;
    if (rx_done && rx_parity_bad) status[1] <= 1'b1;
    if (rx_framing) status[2] <= 1'b1;
    if (rst) begin
      status <= '0;
      ras_error <= '0;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      {tx_rd, tx_wr, rx_rd, rx_wr, tx_count, rx_count} <= '0;
    end else begin
      if (tx_push) begin
        tx_fifo[tx_wr] <= bus_word[7:0];
        tx_wr <= tx_wr + 1'b1;
      end
      if (tx_pop) tx_rd <= tx_rd + 1'b1;
      case ({tx_push, tx_pop})
        2'b10: tx_count <= tx_count + 1'b1;
        2'b01: tx_count <= tx_count - 1'b1;
        default: ;
      endcase
      if (rx_push) begin
        rx_fifo[rx_wr] <= rx_byte;
        rx_wr <= rx_wr + 1'b1;
      end
      if (rx_pop) rx_rd <= rx_rd + 1'b1;
      case ({rx_push, rx_pop})
        2'b10: rx_count <= rx_count + 1'b1;
        2'b01: rx_count <= rx_count - 1'b1;
        default: ;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      tx_state <= IDLE;
      tx_timer <= '0;
      tx_bit <= '0;
      tx_byte <= '0;
    end else if (tx_state == IDLE) begin
      if (tx_pop) begin
        tx_byte <= tx_fifo[tx_rd];
        tx_bit <= '0;
        tx_timer <= baud;
        tx_state <= START;
      end
    end else if (tx_timer != 0) begin
      tx_timer <= tx_timer - 1'b1;
    end else begin
      tx_timer <= baud;
      case (tx_state)
        START: tx_state <= DATA;
        DATA: begin
          tx_bit <= tx_bit + 1'b1;
          if (tx_bit == 7) tx_state <= PARITY;
        end
        PARITY: tx_state <= STOP;
        STOP: tx_state <= IDLE;
        default: tx_state <= IDLE;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      {rx_meta, rx_sync} <= '1;
      rx_state <= IDLE;
      rx_timer <= '0;
      rx_bit <= '0;
      rx_byte <= '0;
      rx_parity_bad <= 1'b0;
    end else begin
      {rx_meta, rx_sync} <= {RXD, rx_meta};
      if (rx_state == IDLE) begin
        if (!rx_sync && baud != 0) begin
          rx_timer <= baud >> 1;
          rx_bit <= '0;
          rx_state <= START;
        end
      end else if (rx_timer != 0) begin
        rx_timer <= rx_timer - 1'b1;
      end else begin
        rx_timer <= baud;
        case (rx_state)
          START: rx_state <= rx_sync ? IDLE : DATA;
          DATA: begin
            rx_byte[rx_bit] <= rx_sync;
            rx_bit <= rx_bit + 1'b1;
            if (rx_bit == 7) rx_state <= PARITY;
          end
          PARITY: begin
            rx_parity_bad <= rx_sync != ^rx_byte;  // Even parity, as transmitted
            rx_state <= STOP;
          end
          STOP: rx_state <= IDLE;
          default: rx_state <= IDLE;
        endcase
      end
    end
  end
endmodule
