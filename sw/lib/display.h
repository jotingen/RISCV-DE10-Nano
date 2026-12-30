#ifndef	_DISPLAY_H_
#define _DISPLAY_H_

#include <stdint.h>
#include <stdio.h>
#include "uart.h"

// HDMI output is 640x480; the source image is centred, optionally 2x scaled.
#define DISPLAY_HDMI_WIDTH  640
#define DISPLAY_HDMI_HEIGHT 480

#define PXL(r,g,b)  (struct display_pixel_t) {.B = (b), .G = (g), .R = (r)}
#define PXL_BLACK   PXL(0x00,0x00,0x00)
#define PXL_WHITE   PXL(0x1F,0x3F,0x1F)
#define PXL_RED     PXL(0x1F,0x00,0x00)
#define PXL_LIME    PXL(0x00,0x3F,0x00)
#define PXL_BLUE    PXL(0x00,0x00,0x1F)
#define PXL_YELLOW  PXL(0x1F,0x3F,0x00)
#define PXL_CYAN    PXL(0x00,0x3F,0x1F)
#define PXL_MAGENTA PXL(0x1F,0x00,0x1F)
#define PXL_SILVER  PXL(0x18,0x30,0x18)
#define PXL_GRAY    PXL(0x10,0x20,0x10)
#define PXL_MAROON  PXL(0x10,0x00,0x00)
#define PXL_OLIVE   PXL(0x10,0x20,0x00)
#define PXL_GREEN   PXL(0x00,0x20,0x00)
#define PXL_PURPLE  PXL(0x10,0x00,0x10)
#define PXL_TEAL    PXL(0x00,0x20,0x10)
#define PXL_NAVY    PXL(0x00,0x00,0x10)

// RGB565 as the scanout reads it: a little-endian 16-bit word, red on top.
struct __attribute__((__packed__)) display_pixel_t {
    unsigned int B : 5;
    unsigned int G : 6;
    unsigned int R : 5;
};
typedef struct display_pixel_t display_pixel_t;
struct __attribute__((__packed__)) console_index_t {  
    uint8_t X;
    uint8_t Y;
};
typedef struct console_index_t console_index_t;

typedef enum {
    DISPLAY_RGB565,
    DISPLAY_XRGB8888
} display_format_t;

// Scanout format and geometry, applied at the next vertical blank. width must
// be a multiple of 8 (RGB565) or 4 (XRGB8888); stride a multiple of 16 bytes.
int      display_configure(display_format_t format, int scale2x, uint16_t width,
                           uint16_t height, uint16_t stride, uint32_t border_rgb);
// Show a DDR3 buffer (16-byte aligned) from the next vertical blank. The
// hardware cleans its cache lines first. Waits for any earlier flip to latch.
// Do not draw into the buffer until a later flip has replaced it.
int      display_flip(const void *buffer);
void     display_wait_flip(void);
void     display_wait_vblank(void);
uint32_t display_frames(void);

// Console helpers: a 2x-scaled RGB565 image (dispbuff_*) with the text console
// drawn over it by display_write().
extern void     display_on(void);
extern uint32_t display_height(void);
extern uint32_t display_width(void);

extern void     dispbuff_write_pixel(uint16_t y, uint16_t x, display_pixel_t pixel);
extern display_pixel_t dispbuff_read_pixel(uint16_t y, uint16_t x);

extern void     display_write(void);
struct console_index_t console_curser(void);
void console_curser_set(struct console_index_t index);
void console_clear();
void console_enable();
void console_disable();
void console_put_char(char c);

void console_putc(char c);
void console_puts(char *s);
void console_puthex8(uint8_t val);

void set_uart_baud(uint32_t baud);

char * uint8_to_hex(uint8_t number);
char * uint16_to_hex(uint16_t number);
char * uint32_to_hex(uint32_t number);
char * uint64_to_hex(uint64_t number);

#endif
