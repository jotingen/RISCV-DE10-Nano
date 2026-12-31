#ifndef	_RISCV_H_
#define _RISCV_H_

#define DDR3              (*((volatile unsigned int *) (0x10000000)))
#define DDR3_ENTRIES_8B   0x3FFFFFF
#define DDR3_ENTRIES_16B  (DDR3_ENTRIES_8B>>1)
#define DDR3_ENTRIES_32B  (DDR3_ENTRIES_8B>>2)
#define DDR3_ENTRIES_64B  (DDR3_ENTRIES_8B>>3)

#define DDR3CNTL_FLUSH    (*((volatile unsigned int *) (0xC5000000)))

#define LED               (*((volatile unsigned int *) (0xC0000000)))

#define DEBUG             (*((volatile unsigned int *) (0xD0000000)))
#define DEBUG_ENTRIES_8B  0x07FF
#define DEBUG_ENTRIES_16B (DEBUG_ENTRIES_8B>>1)
#define DEBUG_ENTRIES_32B (DEBUG_ENTRIES_8B>>2)
#define DEBUG_ENTRIES_64B (DEBUG_ENTRIES_8B>>3)

#define REG32(addr)       (*((volatile unsigned int *) (addr)))

// SiFive-layout CLINT; mtime counts at the 50MHz system clock.
#define CLINT_MSIP        REG32(0x02000000)
#define CLINT_MTIMECMP_LO REG32(0x02004000)
#define CLINT_MTIMECMP_HI REG32(0x02004004)
#define CLINT_MTIME_LO    REG32(0x0200BFF8)
#define CLINT_MTIME_HI    REG32(0x0200BFFC)

// SiFive-layout PLIC, context 0 = hart 0 M-mode, context 1 = hart 0 S-mode.
#define PLIC_PRIORITY(id) REG32(0x0C000000 + 4 * (id))
#define PLIC_PENDING      REG32(0x0C001000)
#define PLIC_ENABLE       REG32(0x0C002000)
#define PLIC_THRESHOLD    REG32(0x0C200000)
#define PLIC_CLAIM        REG32(0x0C200004)
#define PLIC_S_ENABLE     REG32(0x0C002080)
#define PLIC_S_THRESHOLD  REG32(0x0C201000)
#define PLIC_S_CLAIM      REG32(0x0C201004)
#define PLIC_SRC_UART           1
#define PLIC_SRC_HART_RAS_LOW   2
#define PLIC_SRC_HART_RAS_HIGH  3
#define PLIC_SRC_HART_RAS_PLAT  4
#define PLIC_SRC_SOC_RAS_LOW    5
#define PLIC_SRC_SOC_RAS_HIGH   6
#define PLIC_SRC_SOC_RAS_PLAT   7
#define PLIC_SRC_SPI            8
#define PLIC_SRC_ETH            9
#define PLIC_SRC_SDCARD         10
#define PLIC_SRC_HDMI           11
#define PLIC_SRC_KEYS           12

// RISC-V RERI error banks, one record each: bank 0 hart, bank 1 SoC peripherals.
#define RERI_HART_BASE    0xC6000000
#define RERI_SOC_BASE     0xC6001000
#define RERI_BANK_INFO(b) REG32((b) + 0x008)
#define RERI_CONTROL(b)   REG32((b) + 0x040)
#define RERI_CONTROL_HI(b) REG32((b) + 0x044)
#define RERI_STATUS(b)    REG32((b) + 0x048)
#define RERI_ADDR_INFO(b) REG32((b) + 0x050)
#define RERI_INFO_LO(b)   REG32((b) + 0x058)
#define RERI_INFO_HI(b)   REG32((b) + 0x05C)
// control_0: else (enable logging) and the signal per class: 1 low, 2 high,
// 3 platform priority interrupt.
#define RERI_CONTROL_ELSE        0x1
#define RERI_CONTROL_CES(s)      ((s) << 2)
#define RERI_CONTROL_UEDS(s)     ((s) << 4)
#define RERI_CONTROL_UECS(s)     ((s) << 6)
// control_0 upper word: srdp then sinv invalidates the record.
#define RERI_CONTROL_HI_CLEAR    0x00030000
#define RERI_STATUS_V            0x1
#define RERI_STATUS_EC(s)        ((s) >> 24)

#endif
