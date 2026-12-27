#include <stdint.h>
#include <stdio.h>

#include "../../lib/utils.h"
#include "../../lib/led.h"
#include "../../lib/uart.h"
#include "../../lib/csr.h"
#include "../../include/riscv.h"

void interrupt_handler(void) __attribute__ ((interrupt));
void uart_rx_to_tx(void);


// The UART RX interrupt is routed through the PLIC: claim, service, complete.
void interrupt_handler(void) {
  uint32_t id = PLIC_CLAIM;
  if(id == PLIC_SRC_UART) {
    uart_rx_to_tx();
  }
  PLIC_CLAIM = id;
}

void uart_rx_to_tx(void) {
  _putchar(uart_getchar());
}

void main(void) {

  int count = 0;

  //Set MTVec
  uint32_t mtvec = 0;
  mtvec |= ((uint32_t)interrupt_handler & CSR_MTVEC_Base);
  mtvec |= (0x00 & CSR_MTVEC_Mode) ;
  set_mtvec(mtvec);

  //Interrupt on received data, routed through the PLIC to this hart
  UART_IER = UART_IER_ERBFI;
  PLIC_PRIORITY(PLIC_SRC_UART) = 1;
  PLIC_ENABLE = 1 << PLIC_SRC_UART;
  PLIC_THRESHOLD = 0;

  //Set MIE
  uint32_t mstatus_en = 0;
  mstatus_en |= CSR_MSTATUS_MIE;
  set_mstatus(mstatus_en);

  //Set MEIE
  uint32_t mie_en = 0;
  mie_en |= CSR_MIE_MEIE;
  set_mie(mie_en);

  LED_set(0);

  while(1) {
    LED_set(LED_get() + 1);
  }
}

