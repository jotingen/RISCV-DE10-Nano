#include "../../lib/uart.h"

int main(void) {
  uart_set_baud(115200);
  uart_write('>');
  uart_write(' ');
  for (;;) {
    if (uart_rxcount())
      uart_write(uart_getchar());
  }
}
