#include <stdint.h>

#include "uart.h"

void uart_set_baud(uint32_t baud)
{
  uint32_t divisor = (UART_CLOCK_HZ + baud / 2) / baud;

  UART_LCR = UART_LCR_DLAB | UART_LCR_8N1;
  UART_DLL = divisor & 0xFF;
  UART_DLM = (divisor >> 8) & 0xFF;
  UART_LCR = UART_LCR_8N1;
  UART_FCR = UART_FCR_INIT;
  UART_MCR = 0x03;  // DTR, RTS
}

void uart_write(uint8_t c)
{
  UART_THR = c;
}

int uart_rx_ready(void)
{
  return UART_LSR & UART_LSR_DR;
}

uint8_t uart_getchar(void)
{
  return UART_RBR;
}
