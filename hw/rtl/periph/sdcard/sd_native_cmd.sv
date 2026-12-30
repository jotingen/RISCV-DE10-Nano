module sd_native_cmd (
  input  logic         clk,
  input  logic         rst,
  input  logic         enable,
  input  logic [15:0]  half_period_minus_one,
  input  logic         start,
  input  logic [5:0]   cmd_index,
  input  logic [31:0]  argument,
  input  logic         open_drain,
  input  logic         expect_response,
  input  logic         long_response,
  input  logic         check_response_crc,
  // Strobe for reading cmd_in; lets callers align it with input synchronizers.
  input  logic         in_strobe,
  output logic         busy,
  output logic         done,
  output logic         timeout,
  output logic         response_error,
  output logic [135:0] response,
  output logic         sd_clk,
  output logic         sample,
  output logic         shift,
  output logic         cmd_out,
  output logic         cmd_oe,
  input  logic         cmd_in
);
  typedef enum logic [2:0] {IDLE, LAUNCH, SEND, TURN, WAIT_RSP, RECEIVE} state_t;
  state_t state;
  logic [15:0] divider;
  logic [47:0] tx;
  logic [7:0] bits_left;
  logic [5:0] wait_count;
  logic drain, want_rsp, long_rsp, check_crc;
  logic [6:0] rx_crc;
  logic [39:0] header;
  logic rising, falling;

  function automatic logic [6:0] crc_bit(input logic [6:0] crc, input logic bit_in);
    return {crc[5:0], 1'b0} ^ ((crc[6] ^ bit_in) ? 7'h09 : 7'h00);
  endfunction

  function automatic logic [6:0] crc_header(input logic [39:0] frame);
    logic [6:0] crc;
    crc = '0;
    for (int i = 39; i >= 0; i--)
      crc = crc_bit(crc, frame[i]);
    return crc;
  endfunction

  assign header = {2'b01, cmd_index, argument};
  assign busy = state != IDLE;
  assign rising = enable && divider == 0 && !sd_clk;
  assign sample = rising;
  assign falling = enable && divider == 0 && sd_clk;
  assign shift = falling;
  assign cmd_out = tx[47];
  assign cmd_oe = enable && (state == SEND || state == TURN) && !(drain && cmd_out);

  always_ff @(posedge clk) begin
    done <= 1'b0;
    if (rst || !enable) begin
      sd_clk <= 1'b0;
      divider <= half_period_minus_one;
      state <= IDLE;
      timeout <= 1'b0;
      response_error <= 1'b0;
      response <= '0;
    end else begin
      if (divider == 0) begin
        divider <= half_period_minus_one;
        sd_clk <= !sd_clk;
      end else
        divider <= divider - 1'b1;

      case (state)
        IDLE: if (start) begin
          tx <= {header, crc_header(header), 1'b1};
          bits_left <= 8'd48;
          drain <= open_drain;
          want_rsp <= expect_response;
          long_rsp <= long_response;
          check_crc <= check_response_crc;
          timeout <= 1'b0;
          response_error <= 1'b0;
          response <= '0;
          state <= LAUNCH;
        end
        LAUNCH: if (falling)
          state <= SEND;
        SEND: if (rising) begin
          bits_left <= bits_left - 1'b1;
          if (bits_left == 1)
            state <= TURN;
        end else if (falling)
          tx <= {tx[46:0], 1'b1};
        TURN: if (falling) begin
          if (want_rsp) begin
            wait_count <= '0;
            state <= WAIT_RSP;
          end else begin
            state <= IDLE;
            done <= 1'b1;
          end
        end
        WAIT_RSP: if (in_strobe) begin
          if (!cmd_in) begin
            bits_left <= long_rsp ? 8'd135 : 8'd47;
            rx_crc <= '0;
            state <= RECEIVE;
          end else if (&wait_count) begin
            timeout <= 1'b1;
            done <= 1'b1;
            state <= IDLE;
          end else
            wait_count <= wait_count + 1'b1;
        end
        RECEIVE: if (in_strobe) begin
          response <= {response[134:0], cmd_in};
          bits_left <= bits_left - 1'b1;
          if ((long_rsp && bits_left <= 128 && bits_left > 8) ||
              (!long_rsp && bits_left > 8))
            rx_crc <= crc_bit(rx_crc, cmd_in);
          if (bits_left == (long_rsp ? 8'd135 : 8'd47) && cmd_in)
            response_error <= 1'b1;
          if (bits_left == 1) begin
            if (!cmd_in || (check_crc && response[6:0] != rx_crc))
              response_error <= 1'b1;
            done <= 1'b1;
            state <= IDLE;
          end
        end
        default: state <= IDLE;
      endcase
    end
  end
endmodule
