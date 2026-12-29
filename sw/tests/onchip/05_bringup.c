#include <stdint.h>

#include "../../include/riscv.h"
#include "../../lib/led.h"
#include "../../lib/uart.h"

static void puts_uart(const char *text)
{
    while (*text)
        uart_write(*text++);
}

static int ram_ok(void)
{
    volatile uint32_t words[8];

    for (unsigned int pass = 0; pass < 2; ++pass) {
        uint32_t pattern = pass ? 0xAA55AA55u : 0x55AA55AAu;
        for (unsigned int i = 0; i < 8; ++i)
            words[i] = pattern ^ i;
        for (unsigned int i = 0; i < 8; ++i)
            if (words[i] != (pattern ^ i))
                return 0;
    }
    return 1;
}

static int timer_ok(void)
{
    uint32_t start = CLINT_MTIME_LO;
    for (unsigned int i = 0; i < 1024; ++i)
        if (CLINT_MTIME_LO != start)
            return 1;
    return 0;
}

static int uart_ok(void)
{
    UART_SCR = 0x5Au;
    if (UART_SCR != 0x5Au)
        return 0;
    UART_SCR = 0xA5u;
    return UART_SCR == 0xA5u;
}

void main(void)
{
    LED_set(0x01);
    uart_set_baud(115200);

    int ram = ram_ok();
    int timer = timer_ok();
    int uart = uart_ok();
    uint8_t failures = (ram ? 0 : 1) | (timer ? 0 : 2) | (uart ? 0 : 4);
    LED_set(failures ? 0x40 | failures : 0x80);

    puts_uart("\r\nDE10-Nano RISC-V bring-up\r\n");
    puts_uart(ram ? "PASS on-chip RAM\r\n" : "FAIL on-chip RAM\r\n");
    puts_uart(timer ? "PASS CLINT timer\r\n" : "FAIL CLINT timer\r\n");
    puts_uart(uart ? "PASS UART registers\r\n" : "FAIL UART registers\r\n");
    puts_uart("DDR3 and SD not tested. Type to test UART echo.\r\n> ");

    while (1)
        if (uart_rx_ready())
            uart_write(uart_getchar());
}
