module sd_native_rx #(
  parameter int TOKEN_TIMEOUT_BITS = 22
) (
  input  logic        clk,
  input  logic        rst,
  input  logic        enable,
  input  logic        sample,
  input  logic        start,
  input  logic        wide,
  input  logic [8:0]  length_minus_one,
  input  logic [3:0]  dat_in,
  output logic        busy,
  output logic        done,
  output logic        timeout,
  output logic        data_error,
  output logic        byte_valid,
  output logic [8:0]  byte_addr,
  output logic [7:0]  byte_data
);
  typedef enum logic [2:0] {IDLE, TOKEN, PAYLOAD, CRC, STOP} state_t;
  state_t state;
  logic [TOKEN_TIMEOUT_BITS-1:0] wait_count;
  logic [8:0] last_addr, addr;
  logic [2:0] bit_count;
  logic [3:0] crc_count;
  logic [7:0] shift, next_byte;
  logic [15:0] crc [4];
  logic [3:0] lanes;

  function automatic logic [15:0] crc_bit(input logic [15:0] previous, input logic bit_in);
    return {previous[14:0], 1'b0} ^ ((previous[15] ^ bit_in) ? 16'h1021 : 16'h0000);
  endfunction

  assign busy = state != IDLE;
  assign next_byte = (lanes == 4'b1111) ? {shift[3:0], dat_in} : {shift[6:0], dat_in[0]};

  always_ff @(posedge clk) begin
    done <= 1'b0;
    byte_valid <= 1'b0;
    if (rst || !enable) begin
      state <= IDLE;
      timeout <= 1'b0;
      data_error <= 1'b0;
    end else if (state == IDLE) begin
      if (start) begin
        last_addr <= length_minus_one;
        lanes <= wide ? 4'b1111 : 4'b0001;
        addr <= '0;
        bit_count <= wide ? 3'd1 : 3'd7;
        crc_count <= 4'd15;
        wait_count <= '0;
        timeout <= 1'b0;
        data_error <= 1'b0;
        for (int i = 0; i < 4; i++)
          crc[i] <= '0;
        state <= TOKEN;
      end
    end else if (sample) begin
      case (state)
        TOKEN: if (!dat_in[0]) begin
          if (|(dat_in & lanes))
            data_error <= 1'b1;
          state <= PAYLOAD;
        end else if (&wait_count) begin
          timeout <= 1'b1;
          done <= 1'b1;
          state <= IDLE;
        end else
          wait_count <= wait_count + 1'b1;
        PAYLOAD: begin
          shift <= next_byte;
          for (int i = 0; i < 4; i++)
            if (lanes[i])
              crc[i] <= crc_bit(crc[i], dat_in[i]);
          bit_count <= bit_count - 1'b1;
          if (bit_count == 0) begin
            byte_valid <= 1'b1;
            byte_addr <= addr;
            byte_data <= next_byte;
            addr <= addr + 1'b1;
            bit_count <= (lanes == 4'b1111) ? 3'd1 : 3'd7;
            if (addr == last_addr)
              state <= CRC;
          end
        end
        CRC: begin
          for (int i = 0; i < 4; i++)
            if (lanes[i] && dat_in[i] != crc[i][crc_count])
              data_error <= 1'b1;
          crc_count <= crc_count - 1'b1;
          if (crc_count == 0)
            state <= STOP;
        end
        STOP: begin
          if ((dat_in & lanes) != lanes)
            data_error <= 1'b1;
          done <= 1'b1;
          state <= IDLE;
        end
        default: state <= IDLE;
      endcase
    end
  end
endmodule
