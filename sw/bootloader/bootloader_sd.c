#include <stdint.h>

#include "../lib/ddr3.h"
#include "../lib/sdcard.h"
#include "../lib/uart.h"

#define IMAGE_LBA        0x100u
#define FIRST_PARTITION  0x4000u
#define SECTOR_SIZE      512u
#define HEADER_SIZE      64u
#define DDR_BASE         0x10000000u
#define DDR_END          0x14000000u

static uint32_t be32(const uint8_t *p) {
  return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
         ((uint32_t)p[2] << 8) | p[3];
}

static void crc_init(uint32_t table[256]) {
  for (unsigned i = 0; i < 256; ++i) {
    uint32_t crc = i;
    for (unsigned bit = 0; bit < 8; ++bit)
      crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320u : 0);
    table[i] = crc;
  }
}

static uint32_t crc_byte(const uint32_t table[256], uint32_t crc, uint8_t byte) {
  return (crc >> 8) ^ table[(uint8_t)(crc ^ byte)];
}

static void report(const char *msg) {
  uart_set_baud(115200);
  while (*msg)
    uart_write(*msg++);
}

int main(void) {
  bool block_addressed;
  if (!sdcard_init_spi(&block_addressed)) {
    report("SD boot: card initialization failed\r\n");
    return 1;
  }

  uint32_t lba = IMAGE_LBA;
  if (!sdcard_read_block(lba, block_addressed)) {
    report("SD boot: image header read failed\r\n");
    return 1;
  }

  uint8_t header[HEADER_SIZE];
  uint32_t crc_table[256];
  crc_init(crc_table);
  uint32_t crc = UINT32_MAX;
  for (unsigned i = 0; i < HEADER_SIZE; ++i) {
    header[i] = SDCARD_DATA_8B[i];
    crc = crc_byte(crc_table, crc, i >= 4 && i < 8 ? 0 : header[i]);
  }
  const uint32_t size = be32(header + 12);
  const uint32_t load = be32(header + 16);
  const uint32_t entry = be32(header + 20);

  // U-Boot legacy image: OS=U-Boot, arch=RISC-V, type=firmware, comp=none.
  if (be32(header) != 0x27051956 || be32(header + 4) != ~crc ||
      header[28] != 17 || header[29] != 26 || header[30] != 5 || header[31] != 0 ||
      !size || size > (FIRST_PARTITION - IMAGE_LBA) * SECTOR_SIZE - HEADER_SIZE ||
      load < DDR_BASE || load >= DDR_END || size > DDR_END - load ||
      (entry & 1) || entry < load || entry - load >= size) {
    report("SD boot: invalid U-Boot image header\r\n");
    return 1;
  }

  volatile uint8_t *dest = (volatile uint8_t *)load;
  uint32_t remaining = size;
  crc = UINT32_MAX;
  for (unsigned i = HEADER_SIZE; remaining; --remaining) {
    if (i == SECTOR_SIZE) {
      if (!sdcard_read_block(++lba, block_addressed)) {
        report("SD boot: payload read failed\r\n");
        return 1;
      }
      i = 0;
    }
    const uint8_t byte = SDCARD_DATA_8B[i++];
    *dest++ = byte;
    crc = crc_byte(crc_table, crc, byte);
  }
  if (be32(header + 24) != ~crc) {
    report("SD boot: payload CRC mismatch\r\n");
    return 1;
  }

  DDR3_flush();
  uint32_t hartid;
  __asm__ volatile ("fence.i\n\tcsrr %0, mhartid" : "=r"(hartid) :: "memory");
  ((void (*)(uint32_t, const void *))entry)(hartid, 0);
  report("SD boot: payload returned\r\n");
  return 1;
}
