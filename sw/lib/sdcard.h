#ifndef	_SDCARD_H_
#define _SDCARD_H_

// Driver for the native-mode SD host (hw/rtl/periph/sdcard/sd_host.sv) on the
// onboard microSD socket, which the HPS lends to the FPGA after it boots.

#include <stdint.h>
#include <stdbool.h>

#define SDCARD_REG(off)   (*((volatile uint32_t *) (0xC4000000u + (off))))
#define SDCARD_STATUS     SDCARD_REG(0x00)
#define SDCARD_CLKDIV     SDCARD_REG(0x04)
#define SDCARD_CTRL       SDCARD_REG(0x08)
#define SDCARD_ARG        SDCARD_REG(0x0C)
#define SDCARD_CMD        SDCARD_REG(0x10)
#define SDCARD_RSP(n)     SDCARD_REG(0x14 + 4 * (n))
#define SDCARD_RDLEN      SDCARD_REG(0x24)
#define SDCARD_INT_STATUS SDCARD_REG(0x28)  // write 1 to clear [0], [1], [3]
#define SDCARD_INT_ENABLE SDCARD_REG(0x2C)
#define SDCARD_INT_CMD    (1u << 0)
#define SDCARD_INT_DATA   (1u << 1)
#define SDCARD_INT_READY  (1u << 2)         // live: granted and DAT0 high
#define SDCARD_INT_GRANT  (1u << 3)

#define SDCARD_ST_BUSY    0x3u
#define SDCARD_ST_GRANT   (1u << 2)
#define SDCARD_ST_DAT0    (1u << 3)
#define SDCARD_ST_ERRORS  (0x1Fu << 8)

#define SDCARD_RSP_NONE   (0u << 8)
#define SDCARD_RSP_R48    (1u << 8)
#define SDCARD_RSP_R136   (2u << 8)
#define SDCARD_RSP_NOCRC  (3u << 8)
#define SDCARD_READ       (1u << 12)
#define SDCARD_WRITE      (1u << 13)

// SD_CLK = 50 MHz / (2 * (div + 1)).
#define SDCARD_CLKDIV_INIT 62   // ~400 kHz, the reset value
#define SDCARD_CLKDIV_FAST 0    // 25 MHz

// 512-byte block buffer; byte n is at offset n (little-endian words).
static volatile uint8_t * const SDCARD_DATA_8B = (volatile uint8_t *) 0xC4000200;
static volatile uint32_t * const SDCARD_DATA = (volatile uint32_t *) 0xC4000200;

// Issue one command. Returns the STATUS error bits (0 on success); the
// response is left in SDCARD_RSP. flags = SDCARD_RSP_* | SDCARD_READ/WRITE.
extern uint32_t sdcard_cmd(uint8_t index, uint32_t arg, uint32_t flags);

// Wait for the HPS to grant the card, then bring it to 4-bit 25 MHz transfer
// state. Returns false if the card does not respond.
extern bool     sdcard_init(void);

// Single 512-byte block transfers through SDCARD_DATA by block number.
extern bool     sdcard_read_block(uint32_t lba);
extern bool     sdcard_write_block(uint32_t lba);

#endif
