// SPDX-License-Identifier: GPL-2.0-or-later
#include "display.h"
#include "doomgeneric.h"
#include "doomkeys.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>

static struct termios saved_termios;
static int uart_input;
static uint64_t start;
static uint32_t release_at;
static unsigned char held, pending;

static void restore_terminal(void)
{
    if (tcsetattr(STDIN_FILENO, TCSANOW, &saved_termios) < 0)
        perror("restore UART terminal");
}

void DG_Init(void)
{
    uart_input = isatty(STDIN_FILENO);
    if (uart_input) {
        if (tcgetattr(STDIN_FILENO, &saved_termios) < 0) {
            perror("read UART terminal settings");
            exit(EXIT_FAILURE);
        }
        if (atexit(restore_terminal) != 0) {
            fputs("cannot register UART cleanup\n", stderr);
            exit(EXIT_FAILURE);
        }
    }
    display_open();
    if (uart_input) {
        struct termios input = saved_termios;
        input.c_lflag &= ~(ICANON | ECHO);
        input.c_cc[VMIN] = 0;
        input.c_cc[VTIME] = 0;
        if (tcsetattr(STDIN_FILENO, TCSANOW, &input) < 0) {
            perror("configure UART terminal");
            exit(EXIT_FAILURE);
        }
    }
    start = monotonic_ns();
}

void DG_DrawFrame(void)
{
    uint16_t line[DISPLAY_WIDTH];
    for (unsigned int y = 0; y < DOOMGENERIC_RESY; ++y) {
        unsigned int row = y * 2 + (DISPLAY_HEIGHT - DOOMGENERIC_RESY * 2) / 2;
        const pixel_t *src = DG_ScreenBuffer + y * DOOMGENERIC_RESX;
        for (unsigned int x = 0; x < DOOMGENERIC_RESX; ++x) {
            pixel_t rgb = src[x];
            uint16_t pixel = ((rgb >> 8) & 0xf800) | ((rgb >> 5) & 0x07e0) | ((rgb >> 3) & 0x001f);
            line[x * 2] = pixel;
            line[x * 2 + 1] = pixel;
        }
        memcpy(display_row(row), line, sizeof(line));
        memcpy(display_row(row + 1), line, sizeof(line));
    }
    display_flip();
}

void DG_SleepMs(uint32_t ms)
{
    sleep_until(monotonic_ns() + (uint64_t)ms * 1000000);
}

uint32_t DG_GetTicksMs(void)
{
    return (monotonic_ns() - start) / 1000000;
}

static unsigned char uart_key(void)
{
    unsigned char c;
    ssize_t bytes = read(STDIN_FILENO, &c, 1);
    if (bytes < 0 && errno != EINTR && errno != EAGAIN) {
        perror("read UART key");
        exit(EXIT_FAILURE);
    }
    if (bytes != 1)
        return 0;
    switch (c) {
    case 'w': return KEY_UPARROW;
    case 's': return KEY_DOWNARROW;
    case 'a': return KEY_LEFTARROW;
    case 'd': return KEY_RIGHTARROW;
    case 'f': return KEY_FIRE;
    case 'e': case ' ': return KEY_USE;
    case 'q': case 27: return KEY_ESCAPE;
    case '\r': case '\n': return KEY_ENTER;
    default: return 0;
    }
}

int DG_GetKey(int *pressed, unsigned char *key)
{
    if (stop_requested)
        exit(EXIT_SUCCESS);
    if (!uart_input)
        return 0;

    uint32_t now = DG_GetTicksMs();
    if (!pending)
        pending = uart_key();
    if (held) {
        if (pending == held) {
            release_at = now + 150;
            pending = 0;
        }
        if (pending || (int32_t)(now - release_at) >= 0) {
            *key = held;
            *pressed = 0;
            held = 0;
            return 1;
        }
    } else if (pending) {
        *key = held = pending;
        *pressed = 1;
        pending = 0;
        release_at = now + 150;
        return 1;
    }
    return 0;
}

void DG_SetWindowTitle(const char *title)
{
    printf("Doom: %s\n", title);
}

int main(int argc, char **argv)
{
    doomgeneric_Create(argc, argv);
    while (!stop_requested)
        doomgeneric_Tick();
    return EXIT_SUCCESS;
}
