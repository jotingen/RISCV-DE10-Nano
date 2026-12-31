// Minimal DE10-Nano launcher shell, built without a Linux libc.
#define SYS_read  63
#define SYS_write 64
#define SYS_mount 40
#define SYS_nanosleep 101
#define SYS_clone 220
#define SYS_execve 221
#define SYS_exit 93
#define SYS_wait4 260
#define SIGCHLD 17

static long sys3(long n, long a0, long a1, long a2) {
  register long r_a0 asm("a0") = a0;
  register long r_a1 asm("a1") = a1;
  register long r_a2 asm("a2") = a2;
  register long r_a7 asm("a7") = n;
  asm volatile ("ecall" : "+r"(r_a0) : "r"(r_a1), "r"(r_a2), "r"(r_a7) : "memory");
  return r_a0;
}

static long sys5(long n, long a0, long a1, long a2, long a3, long a4) {
  register long r_a0 asm("a0") = a0;
  register long r_a1 asm("a1") = a1;
  register long r_a2 asm("a2") = a2;
  register long r_a3 asm("a3") = a3;
  register long r_a4 asm("a4") = a4;
  register long r_a7 asm("a7") = n;
  asm volatile ("ecall" : "+r"(r_a0) :
                "r"(r_a1), "r"(r_a2), "r"(r_a3), "r"(r_a4), "r"(r_a7) : "memory");
  return r_a0;
}

static void puts_fd1(const char *s) {
  long n = 0;
  while(s[n]) n++;
  sys3(SYS_write, 1, (long)s, n);
}

static int equal(const char *a, const char *b) {
  while (*a && *a == *b) { a++; b++; }
  return *a == *b;
}

static void launch(const char *path, char **args) {
  long child = sys5(SYS_clone, SIGCHLD, 0, 0, 0, 0);
  if (child == 0) {
    static char *env[] = {0};
    sys3(SYS_execve, (long)path, (long)args, (long)env);
    puts_fd1("could not start application\n");
    sys3(SYS_exit, 127, 0, 0);
    for (;;) {}
  }
  if (child < 0) {
    puts_fd1("could not start application process\n");
    return;
  }
  int status;
  sys5(SYS_wait4, child, (long)&status, 0, 0, 0);
}

void _start(void) __attribute__((noreturn, section(".text.start")));
void _start(void) {
  static char buf[128];
  static char *doom[] = {
    "/mnt/apps/doom", "-iwad", "/mnt/freedoom1.wad", "-nosound", 0
  };
  static char *badapple[] = {
    "/mnt/apps/badapple", "/mnt/badapple.mono", 0
  };
  long mounted = -1;
  for (int attempt = 0; attempt < 10 && mounted < 0; attempt++) {
    mounted = sys5(SYS_mount, (long)"/dev/mmcblk0p1", (long)"/mnt",
                   (long)"vfat", 0, 0);
    if (mounted < 0) {
      struct { long sec, nsec; } delay = {1, 0};
      sys3(SYS_nanosleep, (long)&delay, 0, 0);
    }
  }
  puts_fd1("\nDE10-Nano Linux launcher\n");
  if (mounted < 0)
    puts_fd1("SD apps unavailable; check the HPS card handoff and FAT partition\n");
  puts_fd1("Commands: doom, badapple, help\n# ");
  for(;;) {
    long n = sys3(SYS_read, 0, (long)buf, sizeof(buf) - 1);
    if(n > 0) {
      long end = n;
      while (end > 0 && (buf[end - 1] == '\n' || buf[end - 1] == '\r')) end--;
      if (end < sizeof(buf)) buf[end] = 0;
      if (equal(buf, "doom")) {
        launch(doom[0], doom);
      } else if (equal(buf, "badapple")) {
        launch(badapple[0], badapple);
      } else if (equal(buf, "help")) {
        puts_fd1("doom (Freedoom IWAD on FAT), badapple (badapple.mono on FAT), help\n");
      } else {
        puts_fd1("echo: ");
        sys3(SYS_write, 1, (long)buf, end);
        puts_fd1("\n");
      }
      puts_fd1("# ");
    }
  }
}
