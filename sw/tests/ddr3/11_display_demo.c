#include "../../lib/display.h"
#include "../../lib/uart.h"

// 320x240 RGB565 shown 2x on the 640x480 HDMI output: colour bars with a
// bouncing box, double buffered with one page flip per frame.
#define WIDTH 320
#define HEIGHT 240
#define BAR (WIDTH / 8)
#define BOX 24
#define STEP 4

static uint16_t *const frames[2] = {(uint16_t *)0x11000000u, (uint16_t *)0x11040000u};
static const uint16_t bars[8] = {0xffff, 0xffe0, 0x07ff, 0x07e0, 0xf81f, 0xf800, 0x001f, 0x0000};

static uint16_t background(unsigned x, unsigned y) {
  if (y < HEIGHT * 2 / 3)
    return bars[x / BAR];
  unsigned level = x * 32 / WIDTH; // Grey ramp across the bottom third.
  return (uint16_t)(level << 11 | (level << 1 | level >> 4) << 5 | level);
}

static void paint(uint16_t *frame, unsigned x0, unsigned y0, unsigned size, int box) {
  for (unsigned y = y0; y < y0 + size; ++y)
    for (unsigned x = x0; x < x0 + size; ++x)
      frame[y * WIDTH + x] = box ? 0xfd20 : background(x, y);
}

static void puts_uart(const char *s) {
  while (*s)
    uart_write((uint8_t)*s++);
}

int main(void) {
  uart_set_baud(115200);
  puts_uart("display demo: drawing\n");
  for (unsigned f = 0; f < 2; ++f) {
    uint32_t *words = (uint32_t *)frames[f];
    for (unsigned y = 0; y < HEIGHT; ++y)
      for (unsigned x = 0; x < WIDTH; x += 2) {
        uint32_t pixel = background(x, y);
        words[(y * WIDTH + x) / 2] = pixel << 16 | pixel;
      }
  }
  if (display_configure(DISPLAY_RGB565, 1, WIDTH, HEIGHT, WIDTH * 2, 0) ||
      display_flip(frames[0])) {
    puts_uart("display demo: configure failed\n");
    return 1;
  }
  puts_uart("display demo: animating\n");

  // Each buffer remembers where its box was drawn so it can be erased.
  unsigned x = 0, y = 0, drawn_x[2] = {0, 0}, drawn_y[2] = {0, 0};
  int dx = STEP, dy = STEP;
  for (unsigned back = 1;; back ^= 1) {
    if ((dx > 0 && x + BOX + STEP > WIDTH) || (dx < 0 && x < STEP)) dx = -dx;
    if ((dy > 0 && y + BOX + STEP > HEIGHT) || (dy < 0 && y < STEP)) dy = -dy;
    x += dx;
    y += dy;
    // The back buffer is free once the flip that replaced it has latched.
    display_wait_flip();
    paint(frames[back], drawn_x[back], drawn_y[back], BOX, 0);
    paint(frames[back], x, y, BOX, 1);
    drawn_x[back] = x;
    drawn_y[back] = y;
    display_flip(frames[back]);
  }
}
