// Native-mode SD single-block write: start bit, 512 data bytes, CRC16 per lane
// and end bit on DAT, then the card's CRC status token and busy on DAT0.
// Outputs change on `shift` (SD clock falling edge); inputs are read on
// `sample` (rising edge). Payload bytes come from a synchronous buffer read:
// rd_data holds the byte at rd_addr one cycle after rd_addr changes.
module sd_native_tx #(
  parameter int STATUS_TIMEOUT_BITS = 6,
  parameter int BUSY_TIMEOUT_BITS = 24
) (
  input  logic       clk,
  input  logic       rst,
  input  logic       enable,
  input  logic       sample,
  input  logic       shift,
  input  logic       start,
  input  logic       wide,
  output logic [8:0] rd_addr,
  input  logic [7:0] rd_data,
  output logic       busy,
  output logic       done,
  output logic       crc_error,
  output logic       timeout,
  output logic [3:0] dat_out,
  output logic [3:0] dat_oe,
  input  logic [3:0] dat_in
);
  typedef enum logic [2:0] {IDLE, PRE, DATA, CRC, STOP, STATUS, TOKEN, BUSY} state_t;
  state_t state;
  logic [3:0] lanes;
  logic [1:0] pre_count;
  logic [2:0] sym;
  logic [7:0] shreg;
  logic [3:0] symbol;
  logic [3:0] crc_count;
  logic [2:0] token;
  logic [1:0] token_bits;
  logic end_sent;
  logic [15:0] crc [4];
  logic [STATUS_TIMEOUT_BITS-1:0] status_wait;
  logic [BUSY_TIMEOUT_BITS-1:0] busy_wait;

  function automatic logic [15:0] crc_bit(input logic [15:0] previous, input logic bit_in);
    return {previous[14:0], 1'b0} ^ ((previous[15] ^ bit_in) ? 16'h1021 : 16'h0000);
  endfunction

  assign busy = state != IDLE;
  assign symbol = wide ? shreg[7:4] : {3'b111, shreg[7]};

  always_ff @(posedge clk) begin
    done <= 1'b0;
    if (rst || !enable) begin
      state <= IDLE;
      dat_oe <= '0;
      dat_out <= '1;
      crc_error <= 1'b0;
      timeout <= 1'b0;
      rd_addr <= '0;
    end else case (state)
      IDLE: if (start) begin
        lanes <= wide ? 4'b1111 : 4'b0001;
        rd_addr <= '0;
        pre_count <= 2'd2;
        crc_error <= 1'b0;
        timeout <= 1'b0;
        for (int i = 0; i < 4; i++)
          crc[i] <= '0;
        state <= PRE;
      end
      // At least two idle (high) clocks after the command response (Nwr).
      PRE: if (shift) begin
        dat_oe <= lanes;
        if (pre_count == 0) begin
          dat_out <= '0;
          shreg <= rd_data;
          rd_addr <= 9'd1;
          sym <= '0;
          state <= DATA;
        end else begin
          dat_out <= '1;
          pre_count <= pre_count - 1'b1;
        end
      end
      DATA: if (shift) begin
        dat_out <= symbol;
        for (int i = 0; i < 4; i++)
          if (lanes[i])
            crc[i] <= crc_bit(crc[i], symbol[i]);
        if (sym == (wide ? 3'd1 : 3'd7)) begin
          sym <= '0;
          if (rd_addr == 9'd0) begin
            crc_count <= 4'd15;
            state <= CRC;
          end else begin
            shreg <= rd_data;
            rd_addr <= rd_addr + 1'b1;
          end
        end else begin
          sym <= sym + 1'b1;
          shreg <= wide ? {shreg[3:0], 4'b0} : {shreg[6:0], 1'b0};
        end
      end
      CRC: if (shift) begin
        for (int i = 0; i < 4; i++) begin
          dat_out[i] <= lanes[i] ? crc[i][15] : 1'b1;
          crc[i] <= {crc[i][14:0], 1'b0};
        end
        crc_count <= crc_count - 1'b1;
        if (crc_count == 0) begin
          end_sent <= 1'b0;
          state <= STOP;
        end
      end
      // Drive the end bit for one clock, then release DAT to the card.
      STOP: if (shift) begin
        if (end_sent) begin
          dat_oe <= '0;
          status_wait <= '0;
          state <= STATUS;
        end else
          dat_out <= '1;
        end_sent <= !end_sent;
      end
      STATUS: if (sample) begin
        if (!dat_in[0]) begin
          token_bits <= 2'd2;
          state <= TOKEN;
        end else if (&status_wait) begin
          timeout <= 1'b1;
          done <= 1'b1;
          state <= IDLE;
        end else
          status_wait <= status_wait + 1'b1;
      end
      TOKEN: if (sample) begin
        token <= {token[1:0], dat_in[0]};
        if (token_bits == 0) begin
          if ({token[1:0], dat_in[0]} != 3'b010)
            crc_error <= 1'b1;
          busy_wait <= '0;
          state <= BUSY;
        end else
          token_bits <= token_bits - 1'b1;
      end
      // The end bit of the token is high; the card then holds DAT0 low while busy.
      BUSY: if (sample) begin
        if (dat_in[0] && busy_wait > 1) begin
          done <= 1'b1;
          state <= IDLE;
        end else if (&busy_wait) begin
          timeout <= 1'b1;
          done <= 1'b1;
          state <= IDLE;
        end else
          busy_wait <= busy_wait + 1'b1;
      end
      default: state <= IDLE;
    endcase
  end
endmodule
