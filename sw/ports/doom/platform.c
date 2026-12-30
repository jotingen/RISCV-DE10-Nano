#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "d_loop.h"
#include "d_main.h"
#include "deh_main.h"
#include "display.h"
#include "doomgeneric.h"
#include "doomkeys.h"
#include "doomstat.h"
#include "profile_marker.h"
#include "uart.h"
#include "w_wad.h"
#include "../../include/riscv.h"

enum { TICKS_PER_MS = 50000 };
// I_FinishUpdate converts each frame into DG_ScreenBuffer in full, so Doom
// draws straight into these in turn and the HDMI scanout flips between them.
static _Alignas(16) uint32_t screens[2][DOOMGENERIC_RESY][DOOMGENERIC_RESX];
static unsigned back;
static uint64_t start_ticks;
static unsigned title_frames_left;

static uint64_t read_ticks(void)
{
    uint32_t hi, lo;
    do {
        hi = CLINT_MTIME_HI;
        lo = CLINT_MTIME_LO;
    } while (hi != CLINT_MTIME_HI);
    return (uint64_t)hi << 32 | lo;
}

void DG_Init(void)
{
    start_ticks = read_ticks();
    free(DG_ScreenBuffer);
    DG_ScreenBuffer = &screens[back][0][0];
    // 320x200 doubled to 640x400, centred in 640x480.
    if (display_configure(DISPLAY_XRGB8888, 1, DOOMGENERIC_RESX, DOOMGENERIC_RESY,
                          sizeof(screens[0][0]), 0)) {
        fputs("Doom: display setup failed\n", stderr);
        exit(1);
    }
}

// Profiling markers for engine functions that are called within their own
// translation unit (see -finstrument-functions in the Makefile).
void D_Display(void);
void R_InitData(void);
void R_InitTextures(void);
void R_InitFlats(void);
void R_InitSpriteLumps(void);

__attribute__((no_instrument_function)) void __cyg_profile_func_enter(void *fn, void *site)
{
    (void)site;
    if (fn == (void *)D_Display) profile_mark(MARK_DISPLAY_START);
    else if (fn == (void *)R_InitData) profile_mark(MARK_R_INIT_DATA_ENTER);
    else if (fn == (void *)R_InitTextures) profile_mark(MARK_R_INIT_TEXTURES_ENTER);
    else if (fn == (void *)R_InitFlats) profile_mark(MARK_R_INIT_FLATS_ENTER);
    else if (fn == (void *)R_InitSpriteLumps) profile_mark(MARK_R_INIT_SPRITE_LUMPS_ENTER);
}

__attribute__((no_instrument_function)) void __cyg_profile_func_exit(void *fn, void *site)
{
    (void)site;
    if (fn == (void *)R_InitData) profile_mark(MARK_R_INIT_DATA_EXIT);
    else if (fn == (void *)R_InitTextures) profile_mark(MARK_R_INIT_TEXTURES_EXIT);
    else if (fn == (void *)R_InitFlats) profile_mark(MARK_R_INIT_FLATS_EXIT);
    else if (fn == (void *)R_InitSpriteLumps) profile_mark(MARK_R_INIT_SPRITE_LUMPS_EXIT);
}

// D_Display calls I_FinishUpdate once the frame is drawn (linked with --wrap).
// I_FinishUpdate converts the frame into the back buffer, which is on screen
// until the previous flip latches at vertical blank, then calls DG_DrawFrame.
void __real_I_FinishUpdate(void);
void __wrap_I_FinishUpdate(void)
{
    profile_mark(MARK_RENDER_END);
    display_wait_flip();
    profile_mark(MARK_FB_WAIT_DONE);
    profile_mark(MARK_COPY_START);
    __real_I_FinishUpdate();
}

void DG_DrawFrame(void)
{
    static int first = 1;
    profile_mark(MARK_COPY_END);

    profile_gametic(gametic);
    if (display_flip(DG_ScreenBuffer)) {
        fputs("Doom: display flip failed\n", stderr);
        exit(1);
    }
    profile_mark(MARK_FB_SUBMITTED);
    back ^= 1;
    DG_ScreenBuffer = &screens[back][0][0];
    if (first) {
        puts("Doom: first HDMI frame submitted");
        first = 0;
    }
    if (title_frames_left) {
        if (gamestate != GS_DEMOSCREEN || menuactive)
            title_frames_left = 0;
        else if (--title_frames_left == 0 && W_CheckNumForName(DEH_String("demo1")) >= 0) {
            puts("Doom: advancing to DEMO1 after two title frames");
            D_AdvanceDemo();
        }
    }
}

uint32_t DG_GetTicksMs(void)
{
    return (read_ticks() - start_ticks) / TICKS_PER_MS;
}

void DG_SleepMs(uint32_t ms)
{
    uint32_t start = DG_GetTicksMs();
    while ((uint32_t)(DG_GetTicksMs() - start) < ms) {}
}

static unsigned char uart_key(void)
{
    switch (uart_getchar()) {
    case 'w': return KEY_UPARROW;
    case 's': return KEY_DOWNARROW;
    case 'a': return KEY_LEFTARROW;
    case 'd': return KEY_RIGHTARROW;
    case 'f': return KEY_FIRE;
    case 'e': case ' ': return KEY_USE;
    case 'q': case 27: return KEY_ESCAPE;
    case '\r': case '\n': return KEY_ENTER;
    case 'y': return 'y';
    case 'n': return 'n';
    default: return 0;
    }
}

int DG_GetKey(int *pressed, unsigned char *key)
{
    // Serial terminals send characters, not key releases. Hold briefly
    // and extend the hold while the terminal repeats the same character.
    static unsigned char held, pending;
    static uint32_t since;
    uint32_t now = DG_GetTicksMs();
    if (!pending && uart_rx_ready())
        pending = uart_key();
    if (held && pending == held) {
        since = now;
        pending = 0;
    }
    if (held && (pending || (uint32_t)(now - since) >= 160)) {
        *pressed = 0;
        *key = held;
        held = 0;
        return 1;
    }
    if (!held && pending) {
        *pressed = 1;
        *key = held = pending;
        pending = 0;
        since = now;
        return 1;
    }
    return 0;
}

void DG_SetWindowTitle(const char *title)
{
    printf("Doom: %s\n", title);
}

int doom_mount_iwad(const char *hex_size);

static void trap_hex(uint32_t value)
{
    for (int shift = 28; shift >= 0; shift -= 4)
        uart_write("0123456789abcdef"[(value >> shift) & 15]);
}

__attribute__((aligned(4), noreturn)) void doom_trap(void)
{
    uint32_t cause, pc, address;
    __asm__ volatile ("csrr %0, mcause" : "=r"(cause));
    __asm__ volatile ("csrr %0, mepc" : "=r"(pc));
    __asm__ volatile ("csrr %0, mtval" : "=r"(address));
    for (const char *p = "\r\nDoom trap (mcause mepc mtval): "; *p; ++p)
        uart_write(*p);
    trap_hex(cause);
    uart_write(' ');
    trap_hex(pc);
    uart_write(' ');
    trap_hex(address);
    uart_write('\r');
    uart_write('\n');
    for (;;) {}
}

int main(int argc, char **argv)
{
    static char *doom_args[] = {
        "doom", "-iwad", "doom/game.wad", "-nosound", "-nomusic", NULL
    };
    int quick_demo = 0, ok = argc >= 2;
    for (int i = 2; ok && i < argc; ++i) {
        if (strcmp(argv[i], "--quick-demo") == 0)
            quick_demo = 1;
        else if (strcmp(argv[i], "--singletics") == 0)
            singletics = true;  // One tic per frame, independent of simulation speed.
        else
            ok = 0;
    }
    if (!ok || doom_mount_iwad(argv[1])) {
        fputs("Doom: expected a compatible IWAD (up to 32 MiB) loaded by boot.scr\n", stderr);
        return 1;
    }
    title_frames_left = quick_demo ? 2 : 0;
    doomgeneric_Create(sizeof(doom_args) / sizeof(doom_args[0]) - 1, doom_args);
    for (;;)
        doomgeneric_Tick();
}
