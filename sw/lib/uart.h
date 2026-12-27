#ifndef	_UART_H_
#define _UART_H_

#include <stdint.h>

// 16550-compatible UART with 32-bit register spacing (reg-shift 2).
#define UART_BASE       0xC3040000u
#define UART_REG(n)     (*((volatile uint32_t *) (UART_BASE + 4u * (n))))
#define UART_RBR        UART_REG(0)   // Receive buffer (read, LCR.DLAB = 0)
#define UART_THR        UART_REG(0)   // Transmit holding (write, LCR.DLAB = 0)
#define UART_DLL        UART_REG(0)   // Divisor latch low (LCR.DLAB = 1)
#define UART_IER        UART_REG(1)   // Interrupt enable (LCR.DLAB = 0)
#define UART_DLM        UART_REG(1)   // Divisor latch high (LCR.DLAB = 1)
#define UART_IIR        UART_REG(2)   // Interrupt identification (read)
#define UART_FCR        UART_REG(2)   // FIFO control (write)
#define UART_LCR        UART_REG(3)
#define UART_MCR        UART_REG(4)
#define UART_LSR        UART_REG(5)
#define UART_MSR        UART_REG(6)
#define UART_SCR        UART_REG(7)

#define UART_IER_ERBFI  0x01u         // Received data available
#define UART_IER_ETBEI  0x02u         // Transmit holding register empty
#define UART_IER_ELSI   0x04u         // Receiver line status
#define UART_LCR_8N1    0x03u
#define UART_LCR_DLAB   0x80u
#define UART_FCR_INIT   0x01u         // Enable FIFOs, RX trigger 1; keep queued data
#define UART_LSR_DR     0x01u
#define UART_LSR_ERRORS 0x9Eu         // Overrun, parity, framing, break, FIFO error
#define UART_LSR_THRE   0x20u
#define UART_LSR_TEMT   0x40u

// One bit lasts `divisor` 50 MHz cycles, so device trees describe the
// reference clock as 16 x 50 MHz and divisor = 50 MHz / baud.
#define UART_CLOCK_HZ   50000000u
#define UART_SIM_BAUD   8333333u      // 6 cycles per bit, for simulation

void uart_set_baud(uint32_t baud);    // 8N1, FIFOs enabled, interrupts unchanged
void uart_write(uint8_t c);           // Stalls while the transmit FIFO is full
int uart_rx_ready(void);
uint8_t uart_getchar(void);

#endif
