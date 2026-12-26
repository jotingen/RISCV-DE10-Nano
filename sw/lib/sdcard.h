#ifndef	_SDCARD_H_
#define _SDCARD_H_

#include <stdint.h>
#include <stdio.h>
#include <stdbool.h>

static volatile uint8_t * const SDCARD_DATA_8B = (volatile uint8_t *) 0xC4000200;
static volatile uint32_t * const SDCARD_DATA = (volatile uint32_t *) 0xC4000200;

// SCK = 50 MHz / (div + 1)
#define SDCARD_SCK_DIV_INIT 124  // 400 kHz for card initialization
#define SDCARD_SCK_DIV_FAST 6    // ~7.1 MHz, the hardware reset value

extern void     sdcard_set_sck_div(uint16_t div);
extern void     sdcard_crc_check_on(void);
extern void     sdcard_crc_check_off(void);
extern void     sdcard_on(void);
extern bool     sdcard_init_spi(bool *block_addressed);
extern bool     sdcard_read_block(uint32_t lba, bool block_addressed);
extern uint64_t sdcard_cmd(uint64_t cmd, uint8_t bytes, uint8_t data);
       void     sdcard_rsp(uint8_t * arr, uint8_t bytes, uint64_t rsp);
extern void     sdcard_read(uint32_t addr);

#endif

