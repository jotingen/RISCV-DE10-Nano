// 16550A-compatible UART with 16-byte FIFOs.
//
// The registers use the ns16550a layout with 32-bit spacing (device tree
// reg-shift = 2, reg-io-width = 4); only the low byte of each word is used:
//   0x00 RBR (read) / THR (write) / DLL (LCR.DLAB=1)
//   0x04 IER                      / DLM (LCR.DLAB=1)
//   0x08 IIR (read) / FCR (write)
//   0x0C LCR   0x10 MCR   0x14 LSR   0x18 MSR   0x1C SCR
// Offsets beyond 0x1C are terminated with Err. A THR write stalls the bus
// while the transmit FIFO is full instead of dropping the byte.
//
// The baud generator counts periph_clk cycles: one bit lasts `divisor`
// cycles rather than 16 x divisor, and a divisor of 0 stops the transmitter
// and receiver. Software therefore describes the reference clock as
// 16 x 50 MHz = 800 MHz, so the standard divisor = clock / (16 x baud) holds.
//
// RTS is driven high while the receive FIFO is full and the transmitter waits
// for CTS high (hardware flow control, independent of MCR). MSR reports CTS,
// with DSR and DCD held asserted. MCR.LOOP connects the transmitter to the
// receiver and MCR outputs to the MSR inputs, holding TXD idle.
// Receive overrun, parity and framing errors also raise RAS events.
//
// The aux byte stream (the JTAG UART console) shares the FIFOs: each character
// the serial transmitter starts is also offered on aux_tx, and aux_rx bytes
// enter the receive FIFO between serial characters, without error flags.
// Loopback mode disconnects both directions of the aux stream; aux input is
// held off until the divisor is programmed and DLAB is clear.
module uart (
  input logic clk,
  input logic rst,
  output logic GND,
  output logic TXD,
  input logic RXD,
  input logic CTS,
  output logic RTS,
  output logic IRQ,
  output logic aux_tx_valid,
  output logic [7:0] aux_tx_data,
  input logic aux_rx_valid,
  input logic [7:0] aux_rx_data,
  output logic aux_rx_ready,
  input wishbone_pkg::bus_req_t bus_req,
  output wishbone_pkg::bus_rsp_t bus_rsp,
  output riscv_pkg::ras_error_t ras_error
);
  localparam int FIFO_DEPTH = 16;
  localparam logic [4:0] FIFO_FULL = 5'(FIFO_DEPTH);
  typedef enum logic [2:0] {IDLE, START, DATA, PARITY, STOP, BREAK} uart_state_t;
  localparam logic [2:0] REG_DATA = 0, REG_IER = 1, REG_IIR = 2, REG_LCR = 3,
                         REG_MCR = 4, REG_LSR = 5, REG_MSR = 6, REG_SCR = 7;
  localparam logic [3:0] IIR_NONE = 4'h1, IIR_RLS = 4'h6, IIR_RDA = 4'h4,
                         IIR_CTI = 4'hC, IIR_THRE = 4'h2, IIR_MSR = 4'h0;

  // Registers
  logic [7:0] dll, dlm, lcr, scr;
  logic [3:0] ier;
  logic [4:0] mcr;
  logic [1:0] rx_trigger;
  logic fifo_en, overrun, thre_int;
  logic [3:0] msr_delta;
  logic [15:0] divisor;
  logic dlab, loopback;

  // FIFOs: receive entries carry {break, framing, parity} flags with the data.
  logic [7:0] tx_fifo [FIFO_DEPTH], rx_fifo [FIFO_DEPTH];
  logic [2:0] rx_flags [FIFO_DEPTH];
  logic [3:0] tx_rd, tx_wr, rx_rd, rx_wr;
  logic [4:0] tx_count, rx_count, rx_level;
  logic rx_fifo_error;

  // Serial engines
  uart_state_t tx_state, rx_state;
  logic [15:0] tx_timer, rx_timer;
  logic [7:0] tx_byte, rx_byte;
  logic [2:0] tx_bit, rx_bit;
  logic tx_line, tx_out, rx_in, rx_meta, rx_sync, rx_parity, rx_parity_bad;
  logic cts_meta, cts_sync, cts_ok;
  logic [3:0] modem_in, modem_prev;
  logic [2:0] data_last;
  logic [5:0] rx_idle, frame_bits;
  logic [15:0] tick_count;
  logic bit_tick;

  // Bus
  logic [2:0] reg_sel;
  logic bus_access, stalled, reg_valid, lane0, rd, wr;
  logic ack, err, tga, tgd;
  logic [3:0] tgc;
  logic [31:0] read_data;
  logic [7:0] wdata, reg_data, iir;
  logic thr_write, rbr_read, iir_read, lsr_read, msr_read, ier_write, fcr_write;
  logic tx_push, tx_pop, rx_push, rx_pop, tx_reset, rx_reset, rx_serial_push, rx_aux_push;
  logic [7:0] tx_char;
  logic rx_done, rx_overrun, rx_framing, rx_break, rx_timeout;

  // The board bus puts the lowest-addressed byte, the register, in lane 3.
  assign wdata = bus_req.Data[31:24];
  assign lane0 = bus_req.Sel[3];
  assign reg_sel = bus_req.Adr[4:2];
  assign reg_valid = bus_req.Adr[31:5] == 0;
  assign bus_rsp = '{Stall: stalled, Ack: ack, Err: err, Rty: 1'b0,
                     Data: read_data, Tga: tga, Tgd: tgd, Tgc: tgc};

  assign divisor = {dlm, dll};
  assign dlab = lcr[7];
  assign loopback = mcr[4];
  assign stalled = bus_req.Cyc && bus_req.Stb && bus_req.We && reg_valid && lane0 &&
                   reg_sel == REG_DATA && !dlab && tx_count == FIFO_FULL;
  assign bus_access = bus_req.Cyc && bus_req.Stb && !stalled;
  assign rd = bus_access && reg_valid && !bus_req.We && lane0;
  assign wr = bus_access && reg_valid && bus_req.We && lane0;
  assign thr_write = wr && reg_sel == REG_DATA && !dlab;
  assign ier_write = wr && reg_sel == REG_IER && !dlab;
  assign fcr_write = wr && reg_sel == REG_IIR;
  assign rbr_read = rd && reg_sel == REG_DATA && !dlab;
  assign iir_read = rd && reg_sel == REG_IIR;
  assign lsr_read = rd && reg_sel == REG_LSR;
  assign msr_read = rd && reg_sel == REG_MSR;

  assign tx_reset = fcr_write && wdata[2];
  assign rx_reset = fcr_write && wdata[1];
  assign tx_push = thr_write;
  assign cts_ok = loopback || cts_sync;
  assign tx_pop = tx_state == IDLE && cts_ok && divisor != 0 && tx_count != 0;
  assign rx_pop = rbr_read && rx_count != 0;
  assign rx_done = rx_state == STOP && rx_timer == 0;
  assign rx_overrun = rx_done && rx_count == FIFO_FULL && !rx_pop;
  assign rx_framing = rx_done && !rx_sync;
  assign rx_parity_bad = lcr[3] && rx_parity != parity(rx_byte);
  assign rx_break = rx_framing && rx_byte == 0 && !(lcr[3] && rx_parity);
  assign rx_serial_push = rx_done && !rx_overrun;
  // Like a serial sender, aux input waits until the line is configured (divisor set,
  // DLAB clear), so bytes are not lost to the FIFO reset during setup.
  assign aux_rx_ready = !loopback && !rx_done && !rx_reset && rx_count != FIFO_FULL &&
                        divisor != 0 && !lcr[7];
  assign rx_aux_push = aux_rx_valid && aux_rx_ready;
  assign rx_push = rx_serial_push || rx_aux_push;

  assign tx_char = tx_fifo[tx_rd] & (8'hFF >> (2'd3 - lcr[1:0]));
  assign aux_tx_valid = tx_pop && !loopback;
  assign aux_tx_data = tx_char;

  // Frame format from LCR: 5-8 data bits, optional parity, 1 or 2 stop bits.
  assign data_last = {1'b1, lcr[1:0]};
  assign frame_bits = 6'd7 + 6'(lcr[1:0]) + 6'(lcr[3]) + 6'(lcr[2]);

  // Parity bit for a character; bits above the word length must be zero.
  // Stick parity sends the inverse of the even-parity select bit.
  function automatic logic parity(logic [7:0] data);
    return lcr[5] ? !lcr[4] : lcr[4] ? ^data : !(^data);
  endfunction

  assign modem_in = loopback ? {mcr[3], mcr[2], mcr[0], mcr[1]}  // DCD, RI, DSR, CTS
                             : {1'b1, 1'b0, 1'b1, cts_sync};
  assign tx_out = tx_line && !lcr[6];
  assign rx_in = loopback ? tx_out : RXD;
  assign TXD = loopback || tx_out;
  assign GND = 1'b0;
  assign RTS = rx_count == FIFO_FULL;
  assign IRQ = !iir[0];

  always_comb begin
    rx_level = !fifo_en ? 5'd1 : rx_trigger == 0 ? 5'd1 : rx_trigger == 1 ? 5'd4 :
               rx_trigger == 2 ? 5'd8 : 5'd14;
    rx_fifo_error = 1'b0;
    for (int i = 0; i < FIFO_DEPTH; i++)
      if (5'(i) < rx_count && rx_flags[4'(rx_rd + 4'(i))] != 0) rx_fifo_error = 1'b1;
    rx_timeout = fifo_en && rx_count != 0 && rx_idle >= 6'(frame_bits * 4);

    if (ier[2] && (overrun || (rx_count != 0 && rx_flags[rx_rd] != 0))) iir[3:0] = IIR_RLS;
    else if (ier[0] && rx_count >= rx_level) iir[3:0] = IIR_RDA;
    else if (ier[0] && rx_timeout) iir[3:0] = IIR_CTI;
    else if (ier[1] && thre_int) iir[3:0] = IIR_THRE;
    else if (ier[3] && msr_delta != 0) iir[3:0] = IIR_MSR;
    else iir[3:0] = IIR_NONE;
    iir[7:4] = {fifo_en, fifo_en, 2'b00};

    case (reg_sel)
      REG_DATA: reg_data = dlab ? dll : rx_count != 0 ? rx_fifo[rx_rd] : '0;
      REG_IER: reg_data = dlab ? dlm : {4'b0, ier};
      REG_IIR: reg_data = iir;
      REG_LCR: reg_data = lcr;
      REG_MCR: reg_data = {3'b0, mcr};
      REG_LSR: reg_data = {rx_fifo_error, tx_count == 0 && tx_state == IDLE, tx_count == 0,
                           rx_count != 0 ? rx_flags[rx_rd] : 3'b0, overrun, rx_count != 0};
      REG_MSR: reg_data = {modem_in, msr_delta};
      default: reg_data = scr;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      ack <= 1'b0;
      err <= 1'b0;
      read_data <= '0;
      {tga, tgd, tgc} <= '0;
      {dll, dlm, lcr, scr, ier, mcr, rx_trigger, fifo_en} <= '0;
    end else begin
      ack <= bus_access && reg_valid;
      err <= bus_access && !reg_valid;
      if (bus_access) begin
        {tga, tgd, tgc} <= {bus_req.Tga, bus_req.Tgd, bus_req.Tgc};
        read_data <= {!bus_req.We && lane0 ? reg_data : 8'h00, 24'h0};
      end
      if (wr) begin
        case (reg_sel)
          REG_DATA: if (dlab) dll <= wdata;
          REG_IER: if (dlab) dlm <= wdata; else ier <= wdata[3:0];
          REG_IIR: {rx_trigger, fifo_en} <= {wdata[7:6], wdata[0]};
          REG_LCR: lcr <= wdata;
          REG_MCR: mcr <= wdata[4:0];
          REG_SCR: scr <= wdata;
          default: ;
        endcase
      end
    end
  end

  // Status and interrupt sources.
  always_ff @(posedge clk) begin
    if (rst) begin
      overrun <= 1'b0;
      thre_int <= 1'b0;
      msr_delta <= '0;
      modem_prev <= 4'b1010;
      {cts_meta, cts_sync} <= '0;
      rx_idle <= '0;
    end else begin
      {cts_meta, cts_sync} <= {CTS, cts_meta};
      if (lsr_read) overrun <= 1'b0;
      if (rx_overrun) overrun <= 1'b1;

      // THRE interrupts when the FIFO drains, or immediately when enabled
      // with an empty FIFO; reading it from IIR or writing THR clears it.
      if (thr_write || (iir_read && iir[3:0] == IIR_THRE)) thre_int <= 1'b0;
      if ((tx_pop && tx_count == 1 && !tx_push) || tx_reset ||
          (ier_write && wdata[1] && tx_count == 0))
        thre_int <= 1'b1;

      modem_prev <= modem_in;
      if (msr_read) msr_delta <= '0;
      else msr_delta <= msr_delta | {modem_in[3] ^ modem_prev[3], modem_prev[2] && !modem_in[2],
                                     modem_in[1:0] ^ modem_prev[1:0]};

      // Character timeout: four frames without a received or read byte.
      if (rx_count == 0 || rx_push || rx_pop || rx_reset) rx_idle <= '0;
      else if (rx_state == IDLE && rx_idle != '1 && bit_tick) rx_idle <= rx_idle + 1'b1;
    end
  end

  // Bit-period tick for the character timeout.
  assign bit_tick = divisor != 0 && tick_count == 0;
  always_ff @(posedge clk) begin
    if (rst || tick_count == 0) tick_count <= divisor - 1'b1;
    else tick_count <= tick_count - 1'b1;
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
    if (rx_framing && !rx_break)
      e = riscv_pkg::ras_merge(e, soc_ras_pkg::soc_event(riscv_pkg::RAS_UED,
        riscv_pkg::RAS_EC_PROTOCOL_IO, soc_ras_pkg::UNIT_UART,
        soc_ras_pkg::SITE_UART_FRAMING, {8'b0, rx_byte}));
    ras_error <= rst ? '0 : e;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      {tx_rd, tx_wr, rx_rd, rx_wr, tx_count, rx_count} <= '0;
    end else begin
      if (tx_push) begin
        tx_fifo[tx_wr] <= wdata;
        tx_wr <= tx_wr + 1'b1;
      end
      if (tx_pop) tx_rd <= tx_rd + 1'b1;
      case ({tx_push, tx_pop})
        2'b10: tx_count <= tx_count + 1'b1;
        2'b01: tx_count <= tx_count - 1'b1;
        default: ;
      endcase
      if (tx_reset) {tx_rd, tx_wr, tx_count} <= '0;

      if (rx_push) begin
        rx_fifo[rx_wr] <= rx_serial_push ? rx_byte : aux_rx_data;
        rx_flags[rx_wr] <= rx_serial_push ? {rx_break, rx_framing, rx_parity_bad} : 3'b0;
        rx_wr <= rx_wr + 1'b1;
      end
      if (rx_pop) rx_rd <= rx_rd + 1'b1;
      case ({rx_push, rx_pop})
        2'b10: rx_count <= rx_count + 1'b1;
        2'b01: rx_count <= rx_count - 1'b1;
        default: ;
      endcase
      if (rx_reset) {rx_rd, rx_wr, rx_count} <= '0;
    end
  end

  always_comb begin
    case (tx_state)
      START: tx_line = 1'b0;
      DATA: tx_line = tx_byte[tx_bit];
      PARITY: tx_line = parity(tx_byte);
      default: tx_line = 1'b1;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      tx_state <= IDLE;
      tx_timer <= '0;
      tx_bit <= '0;
      tx_byte <= '0;
    end else if (tx_state == IDLE) begin
      if (tx_pop) begin
        tx_byte <= tx_char;
        tx_bit <= '0;
        tx_timer <= divisor - 1'b1;
        tx_state <= START;
      end
    end else if (tx_timer != 0) begin
      tx_timer <= tx_timer - 1'b1;
    end else begin
      tx_timer <= divisor - 1'b1;
      case (tx_state)
        START: tx_state <= DATA;
        DATA: begin
          tx_bit <= tx_bit + 1'b1;
          if (tx_bit == data_last) begin
            tx_bit <= '0;
            tx_state <= lcr[3] ? PARITY : STOP;
          end
        end
        PARITY: tx_state <= STOP;
        STOP: begin
          tx_bit <= tx_bit + 1'b1;
          if (tx_bit == 3'(lcr[2])) tx_state <= IDLE;
        end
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
      rx_parity <= 1'b0;
    end else begin
      {rx_meta, rx_sync} <= {rx_in, rx_meta};
      case (rx_state)
        IDLE: begin
          if (!rx_sync && divisor != 0) begin
            rx_timer <= (divisor - 1'b1) >> 1;
            rx_bit <= '0;
            rx_byte <= '0;
            rx_parity <= 1'b0;
            rx_state <= START;
          end
        end
        // After a framing error or break, wait for the line to return to idle.
        BREAK: if (rx_sync) rx_state <= IDLE;
        default: begin
          if (rx_timer != 0) begin
            rx_timer <= rx_timer - 1'b1;
          end else begin
            rx_timer <= divisor - 1'b1;
            case (rx_state)
              START: rx_state <= rx_sync ? IDLE : DATA;
              DATA: begin
                rx_byte[rx_bit] <= rx_sync;
                rx_bit <= rx_bit + 1'b1;
                if (rx_bit == data_last) rx_state <= lcr[3] ? PARITY : STOP;
              end
              PARITY: begin
                rx_parity <= rx_sync;
                rx_state <= STOP;
              end
              STOP: rx_state <= rx_sync ? IDLE : BREAK;
              default: rx_state <= IDLE;
            endcase
          end
        end
      endcase
    end
  end
endmodule
