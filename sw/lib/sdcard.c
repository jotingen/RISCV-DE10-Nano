#include "sdcard.h"

static bool block_addressed;

uint32_t sdcard_cmd(uint8_t index, uint32_t arg, uint32_t flags) {
  SDCARD_ARG = arg;
  SDCARD_CMD = flags | index;
  uint32_t status;
  do
    status = SDCARD_STATUS;
  while (status & SDCARD_ST_BUSY);
  SDCARD_STATUS = SDCARD_ST_ERRORS;
  return status & SDCARD_ST_ERRORS;
}

static bool wait_dat0(void) {
  for (uint32_t i = 0; i < 5000000; ++i)
    if (SDCARD_STATUS & SDCARD_ST_DAT0)
      return true;
  return false;
}

bool sdcard_init(void) {
  while (!(SDCARD_STATUS & SDCARD_ST_GRANT)) {}

  SDCARD_CTRL = 0;
  SDCARD_CLKDIV = SDCARD_CLKDIV_INIT;
  SDCARD_RDLEN = 511;
  // At least 74 clocks (~185 us at 400 kHz) before the first command.
  for (volatile uint32_t i = 0; i < 2000; ++i)
    (void)SDCARD_STATUS;

  sdcard_cmd(0, 0, SDCARD_RSP_NONE);
  const bool v2 = !sdcard_cmd(8, 0x1AA, SDCARD_RSP_R48) &&
                  (SDCARD_RSP(0) & 0xFFF) == 0x1AA;

  uint32_t ocr = 0;
  for (uint32_t tries = 0; !(ocr & (1u << 31)); ++tries) {
    if (tries == 10000 || sdcard_cmd(55, 0, SDCARD_RSP_R48) ||
        sdcard_cmd(41, v2 ? 0x40FF8000 : 0x00FF8000, SDCARD_RSP_NOCRC))
      return false;
    ocr = SDCARD_RSP(0);
  }
  block_addressed = v2 && (ocr & (1u << 30));

  if (sdcard_cmd(2, 0, SDCARD_RSP_R136) || sdcard_cmd(3, 0, SDCARD_RSP_R48))
    return false;
  const uint32_t rca = SDCARD_RSP(0) & 0xFFFF0000u;
  if (sdcard_cmd(7, rca, SDCARD_RSP_R48) || !wait_dat0())
    return false;
  if (sdcard_cmd(55, rca, SDCARD_RSP_R48) || sdcard_cmd(6, 2, SDCARD_RSP_R48))
    return false;
  SDCARD_CTRL = 1;
  SDCARD_CLKDIV = SDCARD_CLKDIV_FAST;
  if (!block_addressed && sdcard_cmd(16, 512, SDCARD_RSP_R48))
    return false;
  return true;
}

bool sdcard_read_block(uint32_t lba) {
  return !sdcard_cmd(17, block_addressed ? lba : lba * 512,
                     SDCARD_RSP_R48 | SDCARD_READ);
}

bool sdcard_write_block(uint32_t lba) {
  return !sdcard_cmd(24, block_addressed ? lba : lba * 512,
                     SDCARD_RSP_R48 | SDCARD_WRITE) && wait_dat0();
}
