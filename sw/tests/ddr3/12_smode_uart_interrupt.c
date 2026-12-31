#include <stdint.h>
#include <stdio.h>

#include "../../lib/utils.h"
#include "../../lib/led.h"
#include "../../lib/uart.h"
#include "../../lib/csr.h"
#include "../../include/riscv.h"

// The UART receive interrupt is routed through PLIC context 1 to the supervisor
// external interrupt (SEIP), delegated with mideleg, and echoed by an S-mode
// handler. Any trap reaching M mode is a failure: LED 0xEE and no echo.

#define SCAUSE_SEI 0x80000009u

void m_trap_handler(void) __attribute__ ((interrupt("machine")));
void s_trap_handler(void) __attribute__ ((interrupt("supervisor")));
void s_main(void) __attribute__ ((noreturn));

void m_trap_handler(void) {
  LED_set(0xEE);
  while(1);
}

void s_trap_handler(void) {
  uint32_t scause;
  asm volatile ("csrr %0, scause" : "=r"(scause));
  if(scause != SCAUSE_SEI) {
    LED_set(0xEE);
    while(1);
  }
  uint32_t id = PLIC_S_CLAIM;
  if(id == PLIC_SRC_UART) {
    while(uart_rx_ready()) {
      _putchar(uart_getchar());
    }
  }
  PLIC_S_CLAIM = id;
}

void s_main(void) {
  asm volatile ("csrw stvec, %0" :: "r"((uint32_t)s_trap_handler & CSR_MTVEC_Base));
  asm volatile ("csrs sie, %0" :: "r"(CSR_MIE_SEIE));
  asm volatile ("csrs sstatus, %0" :: "r"(CSR_MSTATUS_SIE));

  while(1) {
    LED_set(LED_get() + 1);
  }
}

void main(void) {
  set_mtvec((uint32_t)m_trap_handler & CSR_MTVEC_Base);
  uart_set_baud(115200);

  // Route the UART to the S-mode context only.
  UART_IER = UART_IER_ERBFI;
  PLIC_PRIORITY(PLIC_SRC_UART) = 1;
  PLIC_ENABLE = 0;
  PLIC_S_ENABLE = 1 << PLIC_SRC_UART;
  PLIC_S_THRESHOLD = 0;

  // Delegate supervisor external interrupts and drop to S mode with satp = 0.
  asm volatile ("csrw mideleg, %0" :: "r"(CSR_MIP_SEIP));
  asm volatile ("csrw satp, zero");
  asm volatile ("csrc mstatus, %0" :: "r"(CSR_MSTATUS_MPP));
  asm volatile ("csrs mstatus, %0" :: "r"(0x00000800u));  // MPP = S
  asm volatile ("csrw mepc, %0" :: "r"((uint32_t)s_main));
  LED_set(0);
  asm volatile ("mret");
  while(1);
}
