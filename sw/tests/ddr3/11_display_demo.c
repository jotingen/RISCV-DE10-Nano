#include "../../lib/display.h"
#include "../../lib/uart.h"

#define WIDTH 480
#define HEIGHT 320
#define BAR (WIDTH / 8)
#define BOX 32
#define STEP 8

static uint16_t *const frame = (uint16_t *)0x11000000u;
static const uint16_t bars[8] = {0xffff, 0xffe0, 0x07ff, 0x07e0, 0xf81f, 0xf800, 0x001f, 0x0000};

static uint16_t background(unsigned x, unsigned y) {
  if (y < HEIGHT * 2 / 3)
    return bars[x / BAR];
  unsigned level = x * 32 / WIDTH; // Grey ramp across the bottom third.
  return (uint16_t)(level << 11 | (level << 1 | level >> 4) << 5 | level);
}

static void paint(unsigned x0, unsigned y0, unsigned size, int box) {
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
  uint32_t *words = (uint32_t *)frame;
  for (unsigned y = 0; y < HEIGHT; ++y)
    for (unsigned x = 0; x < WIDTH; x += 2) {
      uint32_t pixel = background(x, y);
      words[(y * WIDTH + x) / 2] = pixel << 16 | pixel;
    }
  framebuffer_init();
  framebuffer_submit(frame, WIDTH * 2, FRAMEBUFFER_RGB565, 0, 0, WIDTH, HEIGHT);
  framebuffer_wait();
  puts_uart("display demo: animating\n");

  unsigned x = 0, y = 0;
  int dx = STEP, dy = STEP;
  for (;;) {
    paint(x, y, BOX, 0);
    unsigned old_x = x, old_y = y;
    if ((dx > 0 && x + BOX + STEP > WIDTH) || (dx < 0 && x < STEP)) dx = -dx;
    if ((dy > 0 && y + BOX + STEP > HEIGHT) || (dy < 0 && y < STEP)) dy = -dy;
    x += dx;
    y += dy;
    paint(x, y, BOX, 1);
    // Present only the rectangle covering the old and new box positions.
    unsigned left = old_x < x ? old_x : x, top = old_y < y ? old_y : y;
    framebuffer_submit(frame, WIDTH * 2, FRAMEBUFFER_RGB565, left, top, BOX + STEP, BOX + STEP);
    framebuffer_wait();
  }
}
