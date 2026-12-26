// Cache-hierarchy stress test with code and data larger than the caches.
// - 1024 generated functions (roughly 280KB of code, more than the 8KB L1I
//   and the 256KB L2) are called twice in order, so every fetch of the
//   second pass misses both levels. Each result is checked against a small
//   reference function that stays cached.
// - A 512KB buffer (twice the L2) is written, read back after the lines have
//   been evicted to DDR3, patched with byte stores, flushed and checked again.
// LED steps 1-4 mark each phase passing; 0xEE marks a failure.
#include <stdint.h>

#include "../../lib/led.h"
#include "../../lib/ddr3.h"

#define FAIL() do { LED_set(0xEE); while(1) {} } while(0)

// One mixing round; n is the function number and r the round number.
#define ROUND(n, r) \
  x = x * (2u * (n) + 2u * (r) + 1u) + (n) + (r); \
  x ^= x >> (((n) + (r)) % 13u + 3u);

static uint32_t ref(uint32_t n, uint32_t x) {
  for (uint32_t r = 0; r < 8; r++) {
    ROUND(n, r)
  }
  return x;
}

#define FN(n) static uint32_t f_##n(uint32_t x) { \
  ROUND(n, 0) ROUND(n, 1) ROUND(n, 2) ROUND(n, 3) \
  ROUND(n, 4) ROUND(n, 5) ROUND(n, 6) ROUND(n, 7) \
  return x; }
#define PTR(n) f_##n,

#define X16(M, p) M(p##0) M(p##1) M(p##2) M(p##3) M(p##4) M(p##5) M(p##6) M(p##7) \
                  M(p##8) M(p##9) M(p##A) M(p##B) M(p##C) M(p##D) M(p##E) M(p##F)
#define X256(M, p) X16(M, p##0) X16(M, p##1) X16(M, p##2) X16(M, p##3) \
                   X16(M, p##4) X16(M, p##5) X16(M, p##6) X16(M, p##7) \
                   X16(M, p##8) X16(M, p##9) X16(M, p##A) X16(M, p##B) \
                   X16(M, p##C) X16(M, p##D) X16(M, p##E) X16(M, p##F)
#define X1024(M) X256(M, 0x0) X256(M, 0x1) X256(M, 0x2) X256(M, 0x3)

#define NUM_FN 1024
X1024(FN)
static uint32_t (* const fn[NUM_FN])(uint32_t) = { X1024(PTR) };

#define BUF_ADDR   0x11000000
#define BUF_BYTES  (512u * 1024u)
#define STRIDE     32u                   // words; one access per 128 bytes
#define BUF_WORDS  (BUF_BYTES / 4u)

static uint32_t pattern(uint32_t k) {
  return (k * 0x9E3779B1u) ^ 0xA5A5A5A5u;
}

void main(void) {
  LED_set(0);

  for (uint32_t pass = 0; pass < 2; pass++) {
    for (uint32_t n = 0; n < NUM_FN; n++) {
      uint32_t x = n * 0x01000193u + pass;
      if (fn[n](x) != ref(n, x))
        FAIL();
    }
  }
  LED_set(1);

  volatile uint32_t *buf = (volatile uint32_t *)BUF_ADDR;
  for (uint32_t k = 0; k < BUF_WORDS; k += STRIDE)
    buf[k] = pattern(k);
  LED_set(2);

  for (uint32_t k = 0; k < BUF_WORDS; k += STRIDE)
    if (buf[k] != pattern(k))
      FAIL();
  LED_set(3);

  // Byte 1 of each word is replaced; the other bytes must survive the
  // write-back of the merged line.
  for (uint32_t k = 0; k < BUF_WORDS; k += STRIDE)
    ((volatile uint8_t *)&buf[k])[1] = (uint8_t)(k ^ 0x5A);
  DDR3_flush();
  for (uint32_t k = 0; k < BUF_WORDS; k += STRIDE) {
    uint32_t exp = (pattern(k) & 0xFFFF00FFu) | ((uint32_t)(uint8_t)(k ^ 0x5A) << 8);
    if (buf[k] != exp)
      FAIL();
  }
  LED_set(4);

  while(1) {}
}
