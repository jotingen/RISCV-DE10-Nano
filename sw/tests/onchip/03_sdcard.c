#include <stdint.h>
#include <stdio.h>

#include "../../include/riscv.h"
#include "../../lib/led.h"
#include "../../lib/debug.h"
#include "../../lib/sdcard.h"

// Delivers the SD host's latched completion events through the PLIC:
// gated by INT_ENABLE, claimed, cleared at the device, completed.
static int sdcard_interrupt_ok(void) {
  const uint32_t bit = 1u << PLIC_SRC_SDCARD;
  if ((SDCARD_INT_STATUS & 3u) != 3u)
    return 0;
  for (int i = 0; i < 16; i++)
    if (PLIC_PENDING & bit)
      return 0;
  PLIC_PRIORITY(PLIC_SRC_SDCARD) = 1;
  PLIC_THRESHOLD = 0;
  PLIC_ENABLE = bit;
  SDCARD_INT_ENABLE = SDCARD_INT_CMD | SDCARD_INT_DATA;
  int spins = 0;
  while (!(PLIC_PENDING & bit))
    if (++spins > 1000)
      return 0;
  if (PLIC_CLAIM != PLIC_SRC_SDCARD)
    return 0;
  SDCARD_INT_STATUS = SDCARD_INT_CMD | SDCARD_INT_DATA;
  if (SDCARD_INT_STATUS & 3u)  // also flushes the posted clear
    return 0;
  PLIC_CLAIM = PLIC_SRC_SDCARD;
  for (int i = 0; i < 16; i++)
    if (PLIC_PENDING & bit)
      return 0;
  SDCARD_INT_ENABLE = 0;
  PLIC_ENABLE = 0;
  return 1;
}

// Reads sector 0 into the DEBUG RAM. LED 0x01 if it ends in the MBR
// signature 55 AA and the completion interrupt works, 0x80 on any failure.
void main(void) {
  uint8_t led = 0x80;
  if (sdcard_init() && sdcard_read_block(0)) {
    for(uint16_t i = 0; i < 128; i++)
      DEBUG_set32(i,SDCARD_DATA[i]);
    if (SDCARD_DATA_8B[510] == 0x55 && SDCARD_DATA_8B[511] == 0xAA && sdcard_interrupt_ok())
      led = 0x01;
  }
  LED_set(led);

  while(1) {}
}