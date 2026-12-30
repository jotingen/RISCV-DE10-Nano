// Feeds queued bytes into the console receive stream (valid/ready).
class uart_driver;

  logic verbose = 1;

  logic  [7:0]    q_UART[$];

  logic valid;
  logic ready_at_edge;

  function void reset();
    q_UART.delete();
    valid = 1'b0;
    ready_at_edge = 1'b0;
  endfunction

  // Call once per peripheral clock, just after the edge. rx_ready is the value
  // the next edge will sample.
  function void drive(
    input  logic       rx_ready,
    output logic       rx_valid,
    output logic [7:0] rx_data
    );
    if (valid && ready_at_edge) begin
      if (verbose) $display("> %c", q_UART[0]);
      void'(q_UART.pop_front());
    end
    valid = q_UART.size() > 0;
    rx_valid = valid;
    rx_data = valid ? q_UART[0] : 8'h00;
    ready_at_edge = rx_ready;
  endfunction

  function void putchar(
    logic [7:0] c
    );
    q_UART.push_back(c);
  endfunction

endclass
