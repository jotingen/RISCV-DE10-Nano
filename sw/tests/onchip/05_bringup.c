// Hardware bring-up diagnostic, run from the on-chip boot RAM
// (make fpga BOOT_ROM=bringup). It needs no DDR3, SD card or HPS software to
// start, then tests each board subsystem on request from the serial console
// (FT232R UART, mirrored on the JTAG UART), so a failure points at one block.
// Console output waits until the HPS grants the console (SW[0] up overrides).
// See README "Board bring-up".
//
// LEDs: 0x01 on entry; then 0x80 = self-checks passed, 0x40|bits = failures
// (1 on-chip RAM, 2 CLINT timer, 4 UART registers). While a menu test that
// can hang runs, the LEDs show its code (0x20 DDR3, 0x10 SD, 0x08 HDMI DMA);
// press KEY0 (reset) if it stays there.
#include <stdbool.h>
#include <stdint.h>

#include "../../include/riscv.h"
#include "../../lib/led.h"
#include "../../lib/sdcard.h"
#include "../../lib/uart.h"

#define KEY1            REG32(0xC1000004)

#define HDMI_CTRL       REG32(0xC2000000)
#define HDMI_STATUS     REG32(0xC2000004)
#define HDMI_FRONT      REG32(0xC2000008)
#define HDMI_FLIP       REG32(0xC200000C)
#define HDMI_SIZE       REG32(0xC2000010)
#define HDMI_STRIDE     REG32(0xC2000014)
#define HDMI_FRAMES     REG32(0xC2000018)
#define HDMI_BORDER     REG32(0xC200001C)
#define HDMI_ENABLE     0x1u
#define HDMI_2X         0x4u
#define HDMI_PATTERN    0x8u
#define HDMI_REINIT     0x100u

#define MTIME_HZ        50000000u

static void puts_uart(const char *text)
{
    while (*text)
        uart_write(*text++);
}

static void put_hex(uint32_t value, int digits)
{
    while (digits--)
        uart_write("0123456789ABCDEF"[(value >> (4 * digits)) & 0xF]);
}

static void put_dec(uint32_t value)
{
    char buf[11];
    int n = 0;
    do {
        buf[n++] = '0' + value % 10;
        value /= 10;
    } while (value);
    while (n)
        uart_write(buf[--n]);
}

static void pass_fail(bool ok, const char *what)
{
    puts_uart(ok ? "PASS " : "FAIL ");
    puts_uart(what);
    puts_uart("\r\n");
}

static uint32_t now(void)
{
    return CLINT_MTIME_LO;
}

static void wait_us(uint32_t us)
{
    uint32_t start = now();
    while (now() - start < us * (MTIME_HZ / 1000000u)) {}
}

// Elapsed mtime ticks as milliseconds.
static uint32_t ticks_ms(uint32_t ticks)
{
    return ticks / (MTIME_HZ / 1000u);
}

static bool ram_ok(void)
{
    volatile uint32_t words[8];

    for (unsigned int pass = 0; pass < 2; ++pass) {
        uint32_t pattern = pass ? 0xAA55AA55u : 0x55AA55AAu;
        for (unsigned int i = 0; i < 8; ++i)
            words[i] = pattern ^ i;
        for (unsigned int i = 0; i < 8; ++i)
            if (words[i] != (pattern ^ i))
                return false;
    }
    return true;
}

static bool timer_ok(void)
{
    uint32_t start = now();
    for (unsigned int i = 0; i < 1024; ++i)
        if (now() != start)
            return true;
    return false;
}

static bool uart_ok(void)
{
    UART_SCR = 0x5Au;
    if (UART_SCR != 0x5Au)
        return false;
    UART_SCR = 0xA5u;
    return UART_SCR == 0xA5u;
}

// --------------------------------------------------------------------- HDMI
static void hdmi_status(void)
{
    uint32_t st = HDMI_STATUS;
    puts_uart("HDMI: CTRL=");
    put_hex(HDMI_CTRL, 3);
    puts_uart(" STATUS=");
    put_hex(st, 2);
    puts_uart(" FRAMES=");
    put_dec(HDMI_FRAMES);
    puts_uart("\r\n");
    pass_fail(st & 0x08, "ADV7513 setup finished");
    pass_fail(!(st & 0x10), "ADV7513 acknowledged every I2C write");
}

static bool hdmi_frames_advance(void)
{
    uint32_t start = HDMI_FRAMES;
    wait_us(50000);
    uint32_t frames = HDMI_FRAMES - start;
    puts_uart("HDMI: ");
    put_dec(frames);
    puts_uart(" frames in 50 ms (expect 3)\r\n");
    return frames >= 2 && frames <= 4;
}

static void hdmi_menu(void)
{
    puts_uart("HDMI: rerunning ADV7513 setup, showing the test pattern\r\n");
    HDMI_CTRL = HDMI_PATTERN | HDMI_REINIT;
    wait_us(20000);
    hdmi_status();
    pass_fail(hdmi_frames_advance(), "pixel clock and frame timing");
    puts_uart("Expect: 64-pixel colour bars (white, yellow, cyan, green, magenta,\r\n"
              "red, blue, black, then white and yellow again), a black-to-white\r\n"
              "ramp in the bottom quarter and a 1-pixel white outline at the\r\n"
              "screen edges (checks every edge of the 640x480 timing).\r\n");
}

// --------------------------------------------------------------------- DDR3
#define DDR3_TEST_WORDS (1u << 18) // 1 MiB, 4x the L2

static uint32_t ddr3_pattern(uint32_t i, uint32_t seed)
{
    uint32_t x = i * 0x9E3779B1u ^ seed;
    return x ^ (x >> 15);
}

static bool ddr3_test(void)
{
    volatile uint32_t *ddr = (volatile uint32_t *)0x10000000u;

    LED_set(0x20);
    puts_uart("DDR3: first access (hangs here if the FPGA-to-SDRAM port is not "
              "enabled; press KEY0)\r\n");
    ddr[0] = 0x12345678u;
    DDR3CNTL_FLUSH = 1;
    bool first = ddr[0] == 0x12345678u;
    pass_fail(first, "DDR3 single word");
    if (!first)
        return false;

    uint32_t errors = 0, first_bad = 0;
    for (uint32_t seed = 0; seed < 2; ++seed) {
        uint32_t s = seed ? 0xFFFFFFFFu : 0x0u;
        uint32_t t0 = now();
        for (uint32_t i = 0; i < DDR3_TEST_WORDS; ++i)
            ddr[i] = ddr3_pattern(i, s);
        DDR3CNTL_FLUSH = 1;
        uint32_t t1 = now();
        for (uint32_t i = 0; i < DDR3_TEST_WORDS; ++i)
            if (ddr[i] != ddr3_pattern(i, s)) {
                if (!errors)
                    first_bad = 0x10000000u + 4 * i;
                ++errors;
            }
        uint32_t t2 = now();
        puts_uart("DDR3: 1 MiB write ");
        put_dec(ticks_ms(t1 - t0));
        puts_uart(" ms, read/check ");
        put_dec(ticks_ms(t2 - t1));
        puts_uart(" ms\r\n");
    }
    if (errors) {
        puts_uart("DDR3: ");
        put_dec(errors);
        puts_uart(" bad words, first at 0x");
        put_hex(first_bad, 8);
        puts_uart("\r\n");
    }
    pass_fail(!errors, "DDR3 1 MiB pattern (two passes, through the caches)");
    return !errors;
}

// HDMI from a DDR3 buffer: 320x240 RGB565 bars, 2x scaled, with a page flip.
static void hdmi_dma_test(void)
{
    if (!ddr3_test())
        return;
    LED_set(0x08);
    volatile uint16_t *fb = (volatile uint16_t *)0x10000000u;
    static const uint16_t bars[8] = {0xFFFF, 0xFFE0, 0x07FF, 0x07E0,
                                     0xF81F, 0xF800, 0x001F, 0x0000};
    for (uint32_t y = 0; y < 240; ++y)
        for (uint32_t x = 0; x < 320; ++x)
            fb[y * 320 + x] = (x == 0 || y == 0 || x == 319 || y == 239)
                                  ? 0xFFFF
                                  : y >= 180 ? (uint16_t)(((x * 31 / 319) << 11) |
                                                          ((x * 63 / 319) << 5) |
                                                          (x * 31 / 319))
                                             : bars[x / 40];
    HDMI_SIZE = (240u << 16) | 320u;
    HDMI_STRIDE = 640;
    HDMI_BORDER = 0x203040;
    HDMI_CTRL = HDMI_ENABLE | HDMI_2X;
    HDMI_STATUS = 0x4; // clear underflow
    HDMI_FLIP = 0x10000000u;
    uint32_t start = now();
    while ((HDMI_STATUS & 1) && now() - start < MTIME_HZ / 10) {}
    pass_fail(!(HDMI_STATUS & 1) && HDMI_FRONT == 0x10000000u, "page flip latched");
    wait_us(1000000);
    pass_fail(!(HDMI_STATUS & 0x4), "no scanout underflow for 1 s");
    puts_uart("Expect: eight colour bars across the whole 640x480 screen, a\r\n"
              "black-to-white ramp in the bottom quarter and a white outline.\r\n"
              "Type h to go back to the built-in pattern.\r\n");
}

// ------------------------------------------------------------------- SD card
static uint32_t le32(const volatile uint8_t *p)
{
    return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static void sd_test(void)
{
    uint32_t st = SDCARD_STATUS;
    puts_uart("SD: STATUS=");
    put_hex(st, 4);
    puts_uart("\r\n");
    if (!(st & SDCARD_ST_GRANT)) {
        puts_uart("SD: not granted; the HPS has not run its handoff script "
                  "(sw/hps/handoff.cmd)\r\n");
        return;
    }
    LED_set(0x10);
    uint32_t t0 = now();
    bool init = sdcard_init();
    uint32_t t1 = now();
    pass_fail(init, "SD card initialization (4-bit, 25 MHz)");
    if (!init) {
        puts_uart("SD: STATUS=");
        put_hex(SDCARD_STATUS, 4);
        puts_uart(" CMD response timeouts usually mean the pins are not routed\r\n");
        return;
    }
    puts_uart("SD: init took ");
    put_dec(ticks_ms(t1 - t0));
    puts_uart(" ms\r\n");

    bool mbr = sdcard_read_block(0) && SDCARD_DATA_8B[510] == 0x55 &&
               SDCARD_DATA_8B[511] == 0xAA;
    pass_fail(mbr, "SD sector 0 read with MBR signature");
    if (!mbr)
        return;
    for (int i = 0; i < 4; ++i) {
        const volatile uint8_t *e = SDCARD_DATA_8B + 446 + 16 * i;
        if (!e[4])
            continue;
        puts_uart("  partition ");
        put_dec(i + 1);
        puts_uart(" type 0x");
        put_hex(e[4], 2);
        puts_uart(" start ");
        put_dec(le32(e + 8));
        puts_uart(" sectors ");
        put_dec(le32(e + 12));
        puts_uart("\r\n");
    }

    const uint32_t blocks = 2048; // 1 MiB from the raw U-Boot area
    uint32_t sum = 0;
    bool ok = true;
    t0 = now();
    for (uint32_t b = 0; b < blocks && ok; ++b) {
        ok = sdcard_read_block(0x100 + b);
        sum += SDCARD_DATA[b & 127];
    }
    t1 = now();
    pass_fail(ok, "SD 1 MiB sequential read");
    if (ok) {
        uint32_t ms = ticks_ms(t1 - t0);
        puts_uart("SD: 1 MiB in ");
        put_dec(ms);
        puts_uart(" ms (");
        put_dec(ms ? 1024000u / ms : 0);
        puts_uart(" KiB/s, single-block reads) checksum 0x");
        put_hex(sum, 8);
        puts_uart("\r\n");
    }
}

// ---------------------------------------------------------------- KEY1 / LEDs
static void keys_test(void)
{
    puts_uart("LEDs count up; KEY1 lights all LEDs while held. Type any key to stop.\r\n");
    uint8_t n = 0;
    while (!uart_rx_ready()) {
        LED_set((KEY1 & 1) ? 0xFF : n++);
        wait_us(100000);
    }
    (void)uart_getchar();
}

static void menu(void)
{
    puts_uart("\r\nh  HDMI: rerun ADV7513 setup and show the built-in pattern\r\n"
              "k  LEDs and KEY1\r\n"
              "s  SD card: grant, init, MBR, read speed (needs the HPS handoff)\r\n"
              "d  DDR3 1 MiB test (needs HPS DDR3 init and the FPGA-to-SDRAM port)\r\n"
              "f  HDMI from a DDR3 buffer with a page flip (runs d first)\r\n"
              "other keys echo; ? shows this menu\r\n");
}

void main(void)
{
    LED_set(0x01);
    uart_set_baud(115200);

    bool ram = ram_ok();
    bool timer = timer_ok();
    bool uart = uart_ok();
    uint8_t failures = (ram ? 0 : 1) | (timer ? 0 : 2) | (uart ? 0 : 4);
    uint8_t leds = failures ? 0x40 | failures : 0x80;
    LED_set(leds);

    // The test pattern needs no DDR3, so HDMI can be checked straight away.
    HDMI_CTRL = HDMI_PATTERN;

    puts_uart("\r\nDE10-Nano RISC-V bring-up\r\n");
    pass_fail(ram, "on-chip RAM");
    pass_fail(timer, "CLINT timer");
    pass_fail(uart, "UART registers");
    wait_us(10000);
    hdmi_status();
    puts_uart("SD grant from HPS: ");
    puts_uart((SDCARD_STATUS & SDCARD_ST_GRANT) ? "yes\r\n" : "no\r\n");
    menu();

    while (1) {
        puts_uart("> ");
        uint8_t c;
        while (!uart_rx_ready()) {}
        c = uart_getchar();
        uart_write(c);
        puts_uart("\r\n");
        switch (c) {
        case 'h': hdmi_menu(); break;
        case 'k': keys_test(); break;
        case 's': sd_test(); break;
        case 'd': ddr3_test(); break;
        case 'f': hdmi_dma_test(); break;
        case '?': menu(); break;
        default: break;
        }
        LED_set(leds);
    }
}
