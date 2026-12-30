#include "../../lib/display.h"
#include "../../include/riscv.h"

#define HDMI_STATUS REG32(0xc2000004)
#define HDMI_FRONT  REG32(0xc2000008)

// Shows a 16x2 RGB565 image centred on the HDMI output. The testbench checks
// the scanned-out pixels; LED 0x55 once a full frame of it has been sent.
int main(void) {
  uint16_t *rgb = (uint16_t *)0x11000000u;

  for (unsigned i = 0; i < 32; ++i)
    rgb[(i / 16) * 16 + i % 16] = (uint16_t)(0x1234u + i * 0x0841u);
  // Dirty an unrelated tag in a cache set that the flip cleans.
  *(volatile uint32_t *)0x11300b70u = 0x87654321u;

  if (display_configure(DISPLAY_RGB565, 0, 16, 2, 32, 0x102030) ||
      display_flip(rgb))
    goto fail;
  display_wait_flip();
  if (HDMI_FRONT != (uint32_t)rgb)
    goto fail;
  uint32_t frame = display_frames();
  while (display_frames() == frame) {}
  if (HDMI_STATUS & 4)
    goto fail;
  if (*(volatile uint32_t *)0x11300b70u != 0x87654321u)
    goto fail;
  LED = 0x55;
  return 0;

fail:
  LED = 0xee;
  return 1;
}
