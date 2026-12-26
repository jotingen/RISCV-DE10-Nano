#include "../../lib/display.h"
#include "../../include/riscv.h"

#define RGB_STRIDE 976
#define XRGB_STRIDE 1920

int main(void) {
  uint16_t *rgb = (uint16_t *)0x11000000u;
  uint32_t *xrgb = (uint32_t *)0x11100000u;
  volatile uint32_t *other = (volatile uint32_t *)0x11200000u;
  const uint16_t colors[] = {0xf800, 0x07e0, 0x001f, 0xffff, 0x1234, 0x5678, 0xabcd, 0x4321};

  for (unsigned i = 0; i < 8; ++i)
    rgb[(3 + i / 4) * (RGB_STRIDE / 2) + 7 + i % 4] = colors[i];
  xrgb[6 * (XRGB_STRIDE / 4) + 2] = 0x00a850c8;
  // Dirty an unrelated tag in a cache set that the first rectangle cleans.
  *(volatile uint32_t *)0x11300b70u = 0x87654321u;

  REG32(0xc200000c) = 1;
  framebuffer_wait();
  REG32(0xc2000004) = 0x36;
  REG32(0xc2000008) = 0x28;
  REG32(0xc2000004) = 0x29;
  if (framebuffer_wait() ||
      framebuffer_submit(rgb, RGB_STRIDE, FRAMEBUFFER_RGB565, 7, 3, 4, 2))
    goto fail;
  for (unsigned i = 0; i < 192; ++i)
    other[4 * i] = i ^ 0x12345678;
  if (framebuffer_wait() ||
      framebuffer_submit(xrgb, XRGB_STRIDE, FRAMEBUFFER_XRGB8888, 2, 6, 1, 1) ||
      framebuffer_wait())
    goto fail;
  for (unsigned i = 0; i < 192; ++i)
    if (other[4 * i] != (i ^ 0x12345678))
      goto fail;
  if (*(volatile uint32_t *)0x11300b70u != 0x87654321u)
    goto fail;
  LED = 0x55;
  return 0;

fail:
  LED = 0xee;
  return 1;
}
