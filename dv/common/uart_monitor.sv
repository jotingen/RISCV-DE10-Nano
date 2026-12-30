// Collects the console byte stream (the JTAG UART on the board). q_UART[0]
// holds the most recent byte.
class uart_monitor;

  logic verbose = 1;

  logic  [7:0]    q_UART[$];

  function void reset();
  endfunction

  // Call once per peripheral clock, just after the edge.
  function void monitor(
    input logic       tx_valid,
    input logic [7:0] tx_data
    );
    if (tx_valid === 1'b1) begin
      q_UART.push_front(tx_data);
      $write("%c", tx_data);
    end
  endfunction

endclass
