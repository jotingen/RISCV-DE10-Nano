#include "coremark.h"
#include "uart.h"

#define MTIME_HZ 50000000u
#define UART_BAUD 115200u

#if defined(VALIDATION_RUN)
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
#else
volatile ee_s32 seed1_volatile = 0;
volatile ee_s32 seed2_volatile = 0;
#endif
volatile ee_s32 seed3_volatile = 0x66;
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;
ee_u32 default_num_contexts = 1;

static CORE_TICKS start_ticks, stop_ticks;

static CORE_TICKS read_ticks(void)
{
    CORE_TICKS ticks;
    __asm__ volatile ("rdtime %0" : "=r"(ticks) : : "memory");
    return ticks;
}

void start_time(void) { start_ticks = read_ticks(); }
void stop_time(void) { stop_ticks = read_ticks(); }
CORE_TICKS get_time(void) { return stop_ticks - start_ticks; }
secs_ret time_in_secs(CORE_TICKS ticks) { return (secs_ret)ticks / MTIME_HZ; }

void portable_init(core_portable *p, int *argc, char *argv[])
{
    (void)argc;
    (void)argv;
    uart_set_baud(UART_BAUD);
    p->portable_id = 1;
    ee_printf("CoreMark starting (iterations: %u)\n", (unsigned)ITERATIONS);
}

void portable_fini(core_portable *p)
{
    p->portable_id = 0;
    ee_printf("CoreMark finished\n");
}
