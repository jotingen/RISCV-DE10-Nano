#include <stdint.h>
#include <stdio.h>

#include "../../lib/led.h"

void main(void) {
  LED_set(1);
  LED_set(2);
  LED_set(3);

  while(1) {}
}
