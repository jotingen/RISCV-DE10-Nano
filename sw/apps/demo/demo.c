#include <stdint.h>
#include <stdio.h>

#include "../../lib/csr.h"
#include "../../lib/display.h"
#include "../../lib/rand.h"

#define LED             (*((volatile unsigned int *) (0xC0000000)))

#define BUTTON_0        (*((volatile unsigned int *) (0xC1000000)))
#define BUTTON_1        (*((volatile unsigned int *) (0xC1000004)))

//200Hz
#define KEY_TIME        250000
//60Hz
#define DISPLAY_TIME    833333


void fibbonacci(uint32_t* a, uint32_t* b) {
  uint32_t c;
  c = *b;
  *b = *a;
  *a = *b + c;
}

// LEDs step through the Fibonacci sequence and show the board's push
// buttons; the HDMI image shows a moving pattern (KEY0) or noise.
void main(void) {
  static const display_pixel_t pattern[4] = {
    PXL(0x1F,0x3F,0x1F), PXL(0x1F,0x20,0x10), PXL(0x10,0x3F,0x10), PXL(0x10,0x20,0x1F)
  };
  uint32_t pass = 0;
  uint32_t but0 = 0, but1 = 0;
  uint64_t timestamp, keystamp;
  uint32_t led;
  uint32_t a = 1, b = 1;

  display_on();

  timestamp = get_time();
  keystamp  = timestamp;

  while(1) {
    timestamp = get_time();

    if ((timestamp-keystamp) >= KEY_TIME) {
      if(BUTTON_0 == 1) but0 = 1;
      if(BUTTON_1 == 1) but1 = 1;
      keystamp = timestamp;
    }

    if(timestamp >= DISPLAY_TIME) {
      fibbonacci(&a, &b);

      led = a;
      if(but0 || but1)
        led = (but0 ? 0x01 : 0) | (but1 ? 0x02 : 0);
      LED = led;

      for(int row = display_height()-1; row >= 0; row--) {
        for(int col = display_width()-1; col >= 0; col--) {
          if(but0) {
            dispbuff_write_pixel(row, col, pattern[(pass + row*col)%4]);
          } else {
            uint32_t r = rand();
            dispbuff_write_pixel(row, col, PXL(0x10 | (r & 0xF), 0x20 | ((r >> 4) & 0x1F), 0x10 | ((r >> 9) & 0xF)));
          }
        }
      }
      if(but0)
        pass++;
      display_write();

      but0 = 0;
      but1 = 0;

      reset_time();
      timestamp = 0;
      keystamp  = 0;
    }
  }
}
