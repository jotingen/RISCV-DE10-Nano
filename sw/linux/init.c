// Minimal /init for the DE10-Nano Linux bring-up: a raw-syscall echo terminal.
// Built with the bare-metal riscv-none-elf toolchain, so it needs no Linux libc.
#define SYS_read  63
#define SYS_write 64

static long sys3(long n, long a0, long a1, long a2) {
  register long r_a0 asm("a0") = a0;
  register long r_a1 asm("a1") = a1;
  register long r_a2 asm("a2") = a2;
  register long r_a7 asm("a7") = n;
  asm volatile ("ecall" : "+r"(r_a0) : "r"(r_a1), "r"(r_a2), "r"(r_a7) : "memory");
  return r_a0;
}

static void puts_fd1(const char *s) {
  long n = 0;
  while(s[n]) n++;
  sys3(SYS_write, 1, (long)s, n);
}

void _start(void) __attribute__((noreturn, section(".text.start")));
void _start(void) {
  static char buf[128];
  puts_fd1("\nDE10-Nano RISC-V Linux echo terminal\n# ");
  for(;;) {
    long n = sys3(SYS_read, 0, (long)buf, sizeof(buf));
    if(n > 0) {
      puts_fd1("echo: ");
      sys3(SYS_write, 1, (long)buf, n);
      puts_fd1("# ");
    }
  }
}
