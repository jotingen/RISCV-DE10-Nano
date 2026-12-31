#include "../../lib/display.h"
#include "../../include/riscv.h"

#define HDMI_STATUS REG32(0xc2000004)
#define HDMI_FRONT  REG32(0xc2000008)
#define HDMI_INT_STATUS REG32(0xc2000020)
#define HDMI_INT_ENABLE REG32(0xc2000024)

// Vertical blank through the PLIC: gated by INT_ENABLE, claimed, cleared at
// the device, completed.
static int vblank_interrupt_ok(void) {
  const uint32_t bit = 1u << PLIC_SRC_HDMI;
  HDMI_INT_STATUS = 7;
  PLIC_PRIORITY(PLIC_SRC_HDMI) = 1;
  PLIC_THRESHOLD = 0;
  PLIC_ENABLE = bit;
  HDMI_INT_ENABLE = 1;
  while (!(PLIC_PENDING & bit)) {}
  if (PLIC_CLAIM != PLIC_SRC_HDMI || !(HDMI_INT_STATUS & 1))
    return 0;
  HDMI_INT_STATUS = 1;
  PLIC_CLAIM = PLIC_SRC_HDMI;
  HDMI_INT_ENABLE = 0;
  if (PLIC_PENDING & bit)
    return 0;
  PLIC_ENABLE = 0;
  return 1;
}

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
  if (HDMI_FRONT != (uint32_t)rgb || !(HDMI_INT_STATUS & 2))
    goto fail;
  if (!vblank_interrupt_ok())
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
