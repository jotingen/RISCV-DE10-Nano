#include <stdint.h>
#include <stdio.h>

#include "../../lib/led.h"
#include "../../lib/debug.h"
#include "../../lib/sdcard.h"

// Reads sector 0 into the DEBUG RAM. LED 0x01 if it ends in the MBR
// signature 55 AA, 0x80 on any failure.
void main(void) {
  uint8_t led = 0x80;
  if (sdcard_init() && sdcard_read_block(0)) {
    for(uint16_t i = 0; i < 128; i++)
      DEBUG_set32(i,SDCARD_DATA[i]);
    if (SDCARD_DATA_8B[510] == 0x55 && SDCARD_DATA_8B[511] == 0xAA)
      led = 0x01;
  }
  LED_set(led);

  while(1) {}
}
