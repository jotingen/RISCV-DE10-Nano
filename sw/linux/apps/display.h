#ifndef DE10_LINUX_DISPLAY_H
#define DE10_LINUX_DISPLAY_H

#include <signal.h>
#include <stdint.h>
#include <time.h>

enum { DISPLAY_WIDTH = 640, DISPLAY_HEIGHT = 480 };

extern volatile sig_atomic_t stop_requested;

/* Open the board's single-output KMS card and arrange cleanup on exit. */
void display_open(void);
uint16_t *display_row(unsigned int y);
void display_flip(void);
uint64_t monotonic_ns(void);
void sleep_until(uint64_t ns);

#endif
