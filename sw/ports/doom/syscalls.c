#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "uart.h"

extern unsigned char __wad_base[];
extern unsigned char __heap_start[], __heap_end[];
enum { WAD_FD = 3 };
static size_t wad_size, wad_offset;
static int wad_open;

static uint32_t read_le32(const unsigned char *p)
{
    return (uint32_t)p[3] << 24 | (uint32_t)p[2] << 16 | (uint32_t)p[1] << 8 | p[0];
}

int doom_mount_iwad(const char *hex_size)
{
    char *end;
    errno = 0;
    unsigned long size = strtoul(hex_size, &end, 16);
    if (errno || *end || size < 12 || size > 32u * 1024 * 1024 ||
        memcmp(__wad_base, "IWAD", 4))
        return -1;
    uint32_t count = read_le32(__wad_base + 4), offset = read_le32(__wad_base + 8);
    if (!count || offset < 12 || offset > size || count > (size - offset) / 16)
        return -1;
    wad_size = size;
    return 0;
}

static int fail(int error)
{
    errno = error;
    return -1;
}

int _open(const char *path, int flags, int mode)
{
    (void)mode;
    if ((flags & O_ACCMODE) != O_RDONLY)
        return fail(EROFS);
    if (strcmp(path, "doom/game.wad") || !wad_size)
        return fail(ENOENT);
    if (wad_open)
        return fail(EBUSY);
    wad_open = 1;
    wad_offset = 0;
    return WAD_FD;
}

int _close(int fd)
{
    if (fd != WAD_FD || !wad_open)
        return fail(EBADF);
    wad_open = 0;
    return 0;
}

int _read(int fd, void *buf, size_t size)
{
    if (fd != WAD_FD || !wad_open)
        return fail(EBADF);
    if (wad_offset >= wad_size)
        return 0;
    if (size > wad_size - wad_offset)
        size = wad_size - wad_offset;
    memcpy(buf, __wad_base + wad_offset, size);
    wad_offset += size;
    return size;
}

off_t _lseek(int fd, off_t offset, int whence)
{
    if (fd >= 0 && fd <= 2)
        return fail(ESPIPE);
    if (fd != WAD_FD || !wad_open)
        return fail(EBADF);
    int64_t next = offset;
    switch (whence) {
    case SEEK_SET: break;
    case SEEK_CUR: next += wad_offset; break;
    case SEEK_END: next += wad_size; break;
    default: return fail(EINVAL);
    }
    if (next < 0 || next > INT32_MAX)
        return fail(EINVAL);
    return wad_offset = next;
}

int _fstat(int fd, struct stat *st)
{
    memset(st, 0, sizeof(*st));
    if (fd >= 0 && fd <= 2) {
        st->st_mode = S_IFCHR;
        return 0;
    }
    if (fd != WAD_FD || !wad_open)
        return fail(EBADF);
    st->st_mode = S_IFREG;
    st->st_size = wad_size;
    return 0;
}

int _isatty(int fd)
{
    if (fd >= 0 && fd <= 2)
        return 1;
    errno = fd == WAD_FD && wad_open ? ENOTTY : EBADF;
    return 0;
}

int _write(int fd, const void *buf, size_t size)
{
    if (fd != STDOUT_FILENO && fd != STDERR_FILENO)
        return fail(EBADF);
    const unsigned char *bytes = buf;
    for (size_t i = 0; i < size; ++i) {
        if (bytes[i] == '\n')
            uart_write('\r');
        uart_write(bytes[i]);
    }
    return size;
}

void *_sbrk(ptrdiff_t increment)
{
    static uintptr_t brk = (uintptr_t)__heap_start;
    int64_t next = (int64_t)brk + increment;
    if (next < (uintptr_t)__heap_start || next > (uintptr_t)__heap_end) {
        errno = ENOMEM;
        return (void *)-1;
    }
    void *old = (void *)brk;
    brk = next;
    return old;
}

int mkdir(const char *path, mode_t mode)
{
    (void)path;
    (void)mode;
    return fail(EROFS);
}

int _unlink(const char *path)
{
    (void)path;
    return fail(EROFS);
}

int _getpid(void)
{
    return 1;
}

int _kill(int pid, int sig)
{
    (void)pid;
    (void)sig;
    return fail(ENOSYS);
}

void _exit(int status)
{
    (void)status;
    for (;;) {}
}
