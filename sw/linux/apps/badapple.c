#include "display.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { WIDTH = DISPLAY_WIDTH / 2, HEIGHT = DISPLAY_HEIGHT / 2, FPS = 15 };
static uint8_t frame[HEIGHT][WIDTH / 8];

static int read_frame(FILE *file)
{
    size_t bytes = fread(frame, 1, sizeof(frame), file);
    if (ferror(file)) {
        if (stop_requested)
            return 0;
        perror("read video frame");
        exit(EXIT_FAILURE);
    }
    if (bytes && bytes != sizeof(frame)) {
        fputs("video ends with a partial 9600-byte frame\n", stderr);
        exit(EXIT_FAILURE);
    }
    return bytes != 0;
}

static void draw_frame(void)
{
    uint16_t line[DISPLAY_WIDTH];
    for (unsigned int y = 0; y < HEIGHT; ++y) {
        uint16_t *dst = line;
        for (unsigned int x = 0; x < WIDTH / 8; ++x) {
            uint8_t packed = frame[y][x];
            for (unsigned int bit = 0x80; bit; bit >>= 1) {
                uint16_t pixel = (packed & bit) ? UINT16_MAX : 0;
                *dst++ = pixel;
                *dst++ = pixel;
            }
        }
        memcpy(display_row(y * 2), line, sizeof(line));
        memcpy(display_row(y * 2 + 1), line, sizeof(line));
    }
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "Usage: %s VIDEO.mono (320x240 monob, 15 fps)\n", argv[0]);
        return EXIT_FAILURE;
    }
    FILE *file = fopen(argv[1], "rb");
    if (!file) {
        perror(argv[1]);
        return EXIT_FAILURE;
    }
    if (!read_frame(file)) {
        fputs("video is empty\n", stderr);
        fclose(file);
        return EXIT_FAILURE;
    }

    display_open();
    const uint64_t start = monotonic_ns();
    uint64_t index = 0;
    do {
        const uint64_t deadline = start + index * 1000000000 / FPS;
        ++index;
        if (monotonic_ns() < start + index * 1000000000 / FPS) {
            draw_frame();
            sleep_until(deadline);
            display_flip();
        }
    } while (!stop_requested && read_frame(file));

    sleep_until(start + index * 1000000000 / FPS);
    fclose(file);
    return EXIT_SUCCESS;
}
