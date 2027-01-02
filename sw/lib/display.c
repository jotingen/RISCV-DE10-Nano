#include <stdio.h>

#include "csr.h"
#include "display.h"
#include "uart.h"
#include "../include/riscv.h"

#include "font8x8_basic.h"

#define HDMI_CTRL       REG32(0xC2000000)
#define HDMI_STATUS     REG32(0xC2000004)
#define HDMI_FRONT      REG32(0xC2000008)
#define HDMI_FLIP       REG32(0xC200000C)
#define HDMI_SIZE       REG32(0xC2000010)
#define HDMI_STRIDE     REG32(0xC2000014)
#define HDMI_FRAMES     REG32(0xC2000018)
#define HDMI_BORDER     REG32(0xC200001C)

#define HDMI_CTRL_ENABLE  1u
#define HDMI_CTRL_XRGB    2u
#define HDMI_CTRL_2X      4u

#define DDR3_BASE       0x10000000u
#define DDR3_END        0x2F000000u

#ifndef SIMULATION
  #define DISPLAY_HEIGHT    240
  #define DISPLAY_WIDTH     320
#else
  #define DISPLAY_HEIGHT    16
  #define DISPLAY_WIDTH     24
#endif

#define CONSOLE_ROWS    DISPLAY_HEIGHT/8
#define CONSOLE_COLS    DISPLAY_WIDTH/8

static volatile display_pixel_t * const display_buffer = (volatile display_pixel_t *) 0x10001000;
static volatile uint32_t * const console_buffer = (volatile uint32_t *) 0x10080000;
// display_write() composes into these in turn, so the one being shown is never redrawn.
static volatile display_pixel_t * const compose_buffer[2] = {
  (volatile display_pixel_t *) 0x10100000, (volatile display_pixel_t *) 0x10140000 };
static unsigned compose_next;

static uint16_t cfg_height;
static uint16_t cfg_stride;

uint8_t console_buffer_disabled = 0;
console_index_t curser_index = { 0, 0};

int display_configure(display_format_t format, int scale2x, uint16_t width,
                      uint16_t height, uint16_t stride, uint32_t border) {
  const unsigned bpp = format == DISPLAY_XRGB8888 ? 4 : 2;
  const unsigned scale = scale2x ? 2 : 1;
  if (!width || !height || width % (16 / bpp) || stride % 16 || stride < width * bpp ||
      width * scale > DISPLAY_HDMI_WIDTH || height * scale > DISPLAY_HDMI_HEIGHT)
    return -1;
  HDMI_SIZE = (uint32_t)height << 16 | width;
  HDMI_STRIDE = stride;
  HDMI_BORDER = border;
  HDMI_CTRL = HDMI_CTRL_ENABLE | (format == DISPLAY_XRGB8888 ? HDMI_CTRL_XRGB : 0) |
              (scale2x ? HDMI_CTRL_2X : 0);
  cfg_height = height;
  cfg_stride = stride;
  return 0;
}

int display_flip(const void *buffer) {
  const uintptr_t base = (uintptr_t)buffer;
  if ((base & 15) || base < DDR3_BASE || base >= DDR3_END ||
      (uint32_t)cfg_height * cfg_stride > DDR3_END - base)
    return -1;
  display_wait_flip();
  __asm__ volatile ("fence iorw, iorw" ::: "memory");
  HDMI_FLIP = base;
  return 0;
}

void display_wait_flip(void) {
  while (HDMI_STATUS & 1u) {}
}

uint32_t display_frames(void) {
  return HDMI_FRAMES;
}

void display_wait_vblank(void) {
  const uint32_t frame = HDMI_FRAMES;
  while (HDMI_FRAMES == frame) {}
}

void display_on(void) {
  display_configure(DISPLAY_RGB565, 1, DISPLAY_WIDTH, DISPLAY_HEIGHT,
                    DISPLAY_WIDTH * sizeof(display_pixel_t), 0);
  for (unsigned i = 0; i < DISPLAY_WIDTH * DISPLAY_HEIGHT; ++i)
    display_buffer[i] = PXL_BLACK;
  display_write();
}

       uint32_t display_height(void) {
  return DISPLAY_HEIGHT;
}

       uint32_t display_width(void) {
  return DISPLAY_WIDTH;
}

       void     dispbuff_write_pixel(uint16_t y, uint16_t x, display_pixel_t pixel) {
  display_buffer[y*DISPLAY_WIDTH+x] = pixel;
  return;
}

  display_pixel_t dispbuff_read_pixel(uint16_t y, uint16_t x) {
  return display_buffer[y*DISPLAY_WIDTH+x];
}

       void display_write(void) {
  volatile display_pixel_t *out = compose_buffer[compose_next];
  compose_next ^= 1;
  // Wait until the previous flip has latched so `out` is no longer on screen.
  display_wait_flip();
  for(int y = 0; y < DISPLAY_HEIGHT; y++) {
    for(int x = 0; x < DISPLAY_WIDTH; x++) {
      uint8_t ch = console_buffer[(y/8)*CONSOLE_COLS+x/8];
      int lit = font8x8_basic[ch & 0x7F][y%8] & (1 << (x%8));
      out[y*DISPLAY_WIDTH+x] = lit ? PXL_WHITE : dispbuff_read_pixel(y,x);
    }
  }
  display_flip((const void *)out);
  return;
}
struct console_index_t console_curser(void) {
  return curser_index;
}

void console_curser_set(struct console_index_t index) {
  if(index.X > CONSOLE_COLS) {
    index.X = CONSOLE_COLS-1;
  }
  if(index.Y > CONSOLE_ROWS) {
    index.Y = CONSOLE_ROWS-1;
  }
  curser_index = index;
  return;
}

void console_clear() {
  curser_index.X = 0;
  curser_index.Y = 0;
  for(int y = 0; y < CONSOLE_ROWS; y++) {
    for(int x = 0; x < CONSOLE_COLS; x++) {
      console_buffer[y*CONSOLE_COLS+x] = 0;
    }
  }
  return;
}
  
void console_enable() {
  console_buffer_disabled = 0;
  return;
}
  
void console_disable() {
  console_buffer_disabled = 1;
  return;
}
  
void console_put_char(char c) {
  //if(c == '\n') {
  //  UART = '\r';
  //}
  uart_write(c);

  //TODO Need to use pointer to scroll instead of change contents
  if(!console_buffer_disabled) {
    if(c == '\n') {
      //If curser is at bottom, shift everything up by one row
      if(curser_index.Y == CONSOLE_ROWS-1) {
        for(int y = 0; y < CONSOLE_ROWS-1; y++) {
          for(int x = 0; x < CONSOLE_COLS; x++) {
            console_buffer[y*CONSOLE_COLS+x] = console_buffer[(y+1)*CONSOLE_COLS+x];
          }
        }
        //Clear last line
        for(int x = 0; x < CONSOLE_COLS; x++) {
          console_buffer[(CONSOLE_ROWS-1)*CONSOLE_COLS+x] = ' ';
        }
        curser_index.Y = curser_index.Y - 1;
      }
        
        curser_index.X = 0;
        curser_index.Y = curser_index.Y + 1;
    } else {
      //If curser is at bottom right, shift everything up by one row
      if(curser_index.X == CONSOLE_COLS-1 && curser_index.Y == CONSOLE_ROWS-1) {
        for(int y = 0; y < CONSOLE_ROWS-1; y++) {
          for(int x = 0; x < CONSOLE_COLS; x++) {
            console_buffer[y*CONSOLE_COLS+x] = console_buffer[(y+1)*CONSOLE_COLS+x];
          }
        }
        //Clear last line
        for(int x = 0; x < CONSOLE_COLS; x++) {
          console_buffer[(CONSOLE_ROWS-1)*CONSOLE_COLS+x] = ' ';
        }
        curser_index.Y = curser_index.Y - 1;
      }
        
      //Put character at console
      console_buffer[curser_index.Y*CONSOLE_COLS+curser_index.X] = c;
    
      //Advance curser
      if(curser_index.X == CONSOLE_COLS-1) {
        curser_index.X = 0;
        curser_index.Y = curser_index.Y + 1;
      } else {
        curser_index.X = curser_index.X + 1;
      }
    }
  }
    
  return;
}

void console_putc(char c) {
  console_put_char(c);
  return;
}

void console_puts(char *s) {
  while (*s > 0) console_putc(*s++);
  return;
}

void console_puthex8(uint8_t val)
{
	// extract upper and lower nibbles from input value
	uint8_t upperNibble = (val & 0xF0) >> 4;
	uint8_t lowerNibble = val & 0x0F;

	// convert nibble to its ASCII hex equivalent
	upperNibble += upperNibble > 9 ? 'A' - 10 : '0';
	lowerNibble += lowerNibble > 9 ? 'A' - 10 : '0';

	// print the characters
	console_putc(upperNibble);
	console_putc(lowerNibble);
}

void set_uart_baud(uint32_t baud)
{
  uart_set_baud(baud);
}
  
#define TO_HEX(i) (i <= 9 ? '0' + i : 'A' - 10 + i)

char * uint8_to_hex(uint8_t number) {
  static char s[3];
  s[0] = TO_HEX(((number & 0xF0) >> 4));
  s[1] = TO_HEX((number & 0x0F));
  s[2] = '\0';
  return s;
}

char * uint16_to_hex(uint16_t number) {
  static char s[5];
  s[0] = TO_HEX(((number & 0xF000) >> 12));
  s[1] = TO_HEX(((number & 0x0F00) >> 8));
  s[2] = TO_HEX(((number & 0x00F0) >> 4));
  s[3] = TO_HEX((number & 0x000F));
  s[4] = '\0';
  return s;
}
  
char * uint32_to_hex(uint32_t number) {
  static char s[9];
  s[0] = TO_HEX(((number & 0xF0000000) >> 28));
  s[1] = TO_HEX(((number & 0x0F000000) >> 24));
  s[2] = TO_HEX(((number & 0x00F00000) >> 20));
  s[3] = TO_HEX(((number & 0x000F0000) >> 16));
  s[4] = TO_HEX(((number & 0x0000F000) >> 12));
  s[5] = TO_HEX(((number & 0x00000F00) >> 8));
  s[6] = TO_HEX(((number & 0x000000F0) >> 4));
  s[7] = TO_HEX((number & 0x0000000F));
  s[8] = '\0';
  return s;
}
  
char * uint64_to_hex(uint64_t number) {
  static char s[17];
  uint32_t number_hi = number >> 32;
  uint32_t number_lo = number & 0xFFFFFFFF;
  
  s[0] = TO_HEX(((number_hi & 0xF0000000) >> 28));
  s[1] = TO_HEX(((number_hi & 0x0F000000) >> 24));
  s[2] = TO_HEX(((number_hi & 0x00F00000) >> 20));
  s[3] = TO_HEX(((number_hi & 0x000F0000) >> 16));
  s[4] = TO_HEX(((number_hi & 0x0000F000) >> 12));
  s[5] = TO_HEX(((number_hi & 0x00000F00) >> 8));
  s[6] = TO_HEX(((number_hi & 0x000000F0) >> 4));
  s[7] = TO_HEX((number_hi & 0x0000000F));

  s[8] = TO_HEX(((number_lo & 0xF0000000) >> 28));
  s[9] = TO_HEX(((number_lo & 0x0F000000) >> 24));
  s[10] = TO_HEX(((number_lo & 0x00F00000) >> 20));
  s[11] = TO_HEX(((number_lo & 0x000F0000) >> 16));
  s[12] = TO_HEX(((number_lo & 0x0000F000) >> 12));
  s[13] = TO_HEX(((number_lo & 0x00000F00) >> 8));
  s[14] = TO_HEX(((number_lo & 0x000000F0) >> 4));
  s[15] = TO_HEX((number_lo & 0x0000000F));
  
  s[16] = '\0';
  return s;
}
