// Minimal DE10-Nano launcher shell, built without a Linux libc.
//
// PID 1 runs the launcher on a pseudo-terminal and relays it: UART input goes
// to the pty, and pty output goes to both the UART and the HDMI console
// (/dev/tty1). Without a pty the launcher runs directly on the UART console.
#define SYS_dup3 24
#define SYS_ioctl 29
#define SYS_mkdirat 34
#define SYS_openat 56
#define SYS_close 57
#define SYS_read  63
#define SYS_write 64
#define SYS_mount 40
#define SYS_clock_nanosleep_time64 407
#define SYS_ppoll_time64 414
#define SYS_clone 220
#define SYS_execve 221
#define SYS_exit 93
#define SYS_waitid 95
#define SIGCHLD 17
#define CLOCK_MONOTONIC 1
#define P_PID 1
#define WEXITED 4
#define EINTR 4
#define AT_FDCWD (-100)
#define O_WRONLY 01
#define O_RDWR 02
#define O_NOCTTY 0400
#define O_CLOEXEC 02000000
#define TCGETS 0x5401
#define TCSETS 0x5402
#define TIOCSPTLCK 0x40045431
#define TIOCGPTPEER 0x5441
#define POLLIN 0x1

struct termios {
  unsigned int c_iflag, c_oflag, c_cflag, c_lflag;
  unsigned char c_line, c_cc[19];
};

struct pollfd {
  int fd;
  short events, revents;
};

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

static void launch(const char *path, char *const *args) {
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
  long ret;
  do {
    ret = sys5(SYS_waitid, P_PID, child, 0, WEXITED, 0);
  } while (ret == -EINTR);
  if (ret < 0)
    puts_fd1("could not wait for application process\n");
}

static void write_all(int fd, const char *s, long n) {
  while (n > 0) {
    long w = sys3(SYS_write, fd, (long)s, n);
    if (w == -EINTR) continue;
    if (w <= 0) return;
    s += w;
    n -= w;
  }
}

static void shell(long mounted) __attribute__((noreturn));
static void shell(long mounted) {
  static char buf[128];
  static char *doom[] = {
    "/mnt/apps/doom", "-iwad", "/mnt/freedoom1.wad", "-nosound", 0
  };
  static const struct {
    const char *command;
    char *args[5];
  } badapple[] = {
    { "badapple native15", { "/mnt/apps/badapple", "native", "15", "/mnt/badapple-native15.mono", 0 } },
    { "badapple native30", { "/mnt/apps/badapple", "native", "30", "/mnt/badapple-native30.mono", 0 } },
    { "badapple 2x15", { "/mnt/apps/badapple", "2x", "15", "/mnt/badapple-2x15.mono", 0 } },
    { "badapple 2x30", { "/mnt/apps/badapple", "2x", "30", "/mnt/badapple-2x30.mono", 0 } },
  };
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
      if (end == 0) {
      } else if (equal(buf, "doom")) {
        launch(doom[0], doom);
      } else if (equal(buf, "help")) {
        puts_fd1("doom (Freedoom IWAD on FAT), badapple [native15|native30|2x15|2x30], help\n");
      } else {
        const char *command = equal(buf, "badapple") ? "badapple 2x15" : buf;
        unsigned int i;
        for (i = 0; i < sizeof(badapple) / sizeof(badapple[0]); ++i)
          if (equal(command, badapple[i].command)) {
            launch(badapple[i].args[0], badapple[i].args);
            break;
          }
        if (i == sizeof(badapple) / sizeof(badapple[0])) {
          puts_fd1("echo: ");
          sys3(SYS_write, 1, (long)buf, end);
          puts_fd1("\n");
        }
      }
      puts_fd1("# ");
    }
  }
}

// Returns the pty master with the launcher running on its slave, or -1.
static long start_launcher_pty(long mounted) {
  static const char pts[] = "/dev/pts";
  int unlock = 0;
  sys3(SYS_mkdirat, AT_FDCWD, (long)pts, 0755);
  if (sys5(SYS_mount, (long)"devpts", (long)pts, (long)"devpts", 0, 0) < 0)
    return -1;
  long master = sys5(SYS_openat, AT_FDCWD, (long)"/dev/ptmx",
                     O_RDWR | O_NOCTTY | O_CLOEXEC, 0, 0);
  if (master < 0)
    return -1;
  long slave = -1;
  if (sys3(SYS_ioctl, master, TIOCSPTLCK, (long)&unlock) == 0)
    slave = sys3(SYS_ioctl, master, TIOCGPTPEER, O_RDWR | O_NOCTTY);
  long child = slave < 0 ? -1 : sys5(SYS_clone, SIGCHLD, 0, 0, 0, 0);
  if (child == 0) {
    for (int fd = 0; fd < 3; fd++)
      sys3(SYS_dup3, slave, fd, 0);
    sys3(SYS_close, slave, 0, 0);
    sys3(SYS_close, master, 0, 0);
    shell(mounted);
  }
  if (slave >= 0)
    sys3(SYS_close, slave, 0, 0);
  if (child < 0) {
    sys3(SYS_close, master, 0, 0);
    return -1;
  }
  return master;
}

static void relay(long master) __attribute__((noreturn));
static void relay(long master) {
  static char buf[256];
  struct termios t;
  long hdmi = sys5(SYS_openat, AT_FDCWD, (long)"/dev/tty1",
                   O_WRONLY | O_NOCTTY | O_CLOEXEC, 0, 0);
  // The pty does the line editing, echo and newline translation.
  if (sys3(SYS_ioctl, 0, TCGETS, (long)&t) == 0) {
    t.c_iflag &= ~(0x40u | 0x80u | 0x100u | 0x400u);  // INLCR IGNCR ICRNL IXON
    t.c_oflag &= ~0x1u;                                // OPOST
    t.c_lflag &= ~(0x1u | 0x2u | 0x8u | 0x8000u);      // ISIG ICANON ECHO IEXTEN
    t.c_cc[6] = 1;                                     // VMIN
    t.c_cc[5] = 0;                                     // VTIME
    sys3(SYS_ioctl, 0, TCSETS, (long)&t);
  }
  for (;;) {
    struct pollfd fds[2];
    fds[0].fd = 0;
    fds[0].events = POLLIN;
    fds[0].revents = 0;
    fds[1].fd = master;
    fds[1].events = POLLIN;
    fds[1].revents = 0;
    if (sys5(SYS_ppoll_time64, (long)fds, 2, 0, 0, 0) <= 0)
      continue;
    if (fds[0].revents) {
      long n = sys3(SYS_read, 0, (long)buf, sizeof(buf));
      if (n > 0)
        write_all(master, buf, n);
    }
    if (fds[1].revents) {
      long n = sys3(SYS_read, master, (long)buf, sizeof(buf));
      if (n > 0) {
        write_all(1, buf, n);
        if (hdmi >= 0)
          write_all(hdmi, buf, n);
      } else if (n != -EINTR) {
        // The launcher is gone; back off instead of spinning on the error.
        struct { long long sec, nsec; } delay = {1, 0};
        sys5(SYS_clock_nanosleep_time64, CLOCK_MONOTONIC, 0, (long)&delay, 0, 0);
      }
    }
  }
}

void _start(void) __attribute__((noreturn, section(".text.start")));
void _start(void) {
  long dev_mounted = sys5(SYS_mount, (long)"devtmpfs", (long)"/dev",
                          (long)"devtmpfs", 0, 0);
  if (dev_mounted < 0)
    puts_fd1("could not mount devtmpfs on /dev\n");

  long mounted = -1;
  for (int attempt = 0; dev_mounted == 0 && attempt < 10 && mounted < 0; attempt++) {
    mounted = sys5(SYS_mount, (long)"/dev/mmcblk0p1", (long)"/mnt",
                   (long)"vfat", 0, 0);
    if (mounted < 0 && attempt < 9) {
      struct { long long sec, nsec; } delay = {1, 0};
      if (sys5(SYS_clock_nanosleep_time64, CLOCK_MONOTONIC, 0, (long)&delay, 0, 0) < 0) {
        puts_fd1("could not wait for SD card\n");
        break;
      }
    }
  }
  long master = dev_mounted == 0 ? start_launcher_pty(mounted) : -1;
  if (master < 0) {
    if (dev_mounted == 0)
      puts_fd1("no pty for the HDMI console mirror; UART only\n");
    shell(mounted);
  }
  relay(master);
}
