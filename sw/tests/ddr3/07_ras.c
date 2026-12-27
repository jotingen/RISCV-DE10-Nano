// Checks error reporting: a bus decode error becomes a precise access fault
// logged in the hart RERI bank and delivered through the PLIC, and control
// registers that used to hang now terminate. LED steps 1-8 mark each check
// passing; 0xEE marks a failure.
#include <stdint.h>

#include "../../lib/led.h"
#include "../../lib/csr.h"
#include "../../lib/uart.h"
#include "../../include/riscv.h"

#define UNMAPPED_ADDR    0x30000000
#define CAUSE_LOAD_FAULT 5
#define CAUSE_MEXT_INT   0x8000000B

void trap_handler(void) __attribute__ ((interrupt));

volatile uint32_t trap_cause;
volatile uint32_t trap_tval;
volatile uint32_t claimed_id;

static uint32_t read_csr_mcause(void) {
  uint32_t v;
  asm volatile ("csrr %0, mcause" : "=r"(v));
  return v;
}

#define CSR_WRITE(csr, v) asm volatile ("csrw " #csr ", %0" : : "r"(v))
#define CSR_SET(csr, v)   asm volatile ("csrs " #csr ", %0" : : "r"(v))
#define CSR_CLEAR(csr, v) asm volatile ("csrc " #csr ", %0" : : "r"(v))

static uint32_t read_csr_mtval(void) {
  uint32_t v;
  asm volatile ("csrr %0, mtval" : "=r"(v));
  return v;
}

void trap_handler(void) {
  uint32_t cause = read_csr_mcause();
  trap_cause = cause;
  if(cause == CAUSE_MEXT_INT) {
    uint32_t id = PLIC_CLAIM;
    claimed_id = id;
    // The RAS signal stays asserted while the record is valid, so invalidate it
    // before completing or the source pends again.
    RERI_CONTROL_HI(RERI_HART_BASE) = RERI_CONTROL_HI_CLEAR;
    PLIC_CLAIM = id;
  } else {
    // Skip the faulting instruction (2 bytes if compressed).
    uint32_t epc;
    trap_tval = read_csr_mtval();
    asm volatile ("csrr %0, mepc" : "=r"(epc));
    epc += ((*(volatile uint16_t *)epc) & 0x3) == 0x3 ? 4 : 2;
    asm volatile ("csrw mepc, %0" : : "r"(epc));
  }
}

static void check(int ok, uint8_t step) {
  if(!ok) {
    LED_set(0xEE);
    while(1) {}
  }
  LED_set(step);
}

void main(void) {
  volatile uint32_t sink;

  CSR_WRITE(mtvec, (uint32_t)trap_handler & CSR_MTVEC_Base);

  // Signal every error class on the low-priority RAS interrupt.
  RERI_CONTROL(RERI_HART_BASE) = RERI_CONTROL_ELSE | RERI_CONTROL_CES(1)
                               | RERI_CONTROL_UEDS(1) | RERI_CONTROL_UECS(1);
  PLIC_PRIORITY(PLIC_SRC_HART_RAS_LOW) = 1;
  PLIC_ENABLE = 1 << PLIC_SRC_HART_RAS_LOW;
  PLIC_THRESHOLD = 0;

  // 1: an unmapped load takes a precise access fault.
  trap_cause = 0;
  sink = *(volatile uint32_t *)UNMAPPED_ADDR;
  check(trap_cause == CAUSE_LOAD_FAULT && trap_tval == UNMAPPED_ADDR, 1);

  // 2: the hart bank logged it (protocol I/O error at the faulting address).
  check((RERI_STATUS(RERI_HART_BASE) & RERI_STATUS_V)
        && RERI_STATUS_EC(RERI_STATUS(RERI_HART_BASE)) == 22
        && RERI_ADDR_INFO(RERI_HART_BASE) == UNMAPPED_ADDR, 2);

  // 3: the RAS signal is pending at the PLIC.
  check(PLIC_PENDING & (1 << PLIC_SRC_HART_RAS_LOW), 3);

  // 4: enabling external interrupts delivers and claims it.
  claimed_id = 0;
  CSR_SET(mie, CSR_MIE_MEIE);
  CSR_SET(mstatus, CSR_MSTATUS_MIE);
  for(int i = 0; i < 100 && claimed_id == 0; i++) {}
  check(claimed_id == PLIC_SRC_HART_RAS_LOW, 4);

  // 5: the handler cleared the record and the source no longer pends.
  CSR_CLEAR(mstatus, CSR_MSTATUS_MIE);
  check(!(RERI_STATUS(RERI_HART_BASE) & RERI_STATUS_V)
        && !(PLIC_PENDING & (1 << PLIC_SRC_HART_RAS_LOW)), 5);

  // 6: the SoC bank is instance 1 and has nothing logged.
  check((RERI_BANK_INFO(RERI_SOC_BASE) & 0xFFFF) == 1
        && !(RERI_STATUS(RERI_SOC_BASE) & RERI_STATUS_V), 6);

  // 7: DDR3 control reads terminate, and unmapped offsets fault instead of hanging.
  sink = DDR3CNTL_FLUSH;
  trap_cause = 0;
  sink = *(volatile uint32_t *)(0xC5000004);
  check(trap_cause == CAUSE_LOAD_FAULT, 7);

  // 8: no UART line errors and the mtime counter advances.
  RERI_CONTROL_HI(RERI_HART_BASE) = RERI_CONTROL_HI_CLEAR;
  uint32_t t0 = CLINT_MTIME_LO;
  check((UART_LSR & UART_LSR_ERRORS) == 0 && CLINT_MTIME_LO != t0, 8);

  (void)sink;
  while(1) {}
}
