#include "display.h"

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint8_t frame[DISPLAY_HEIGHT][DISPLAY_WIDTH / 8];

static int read_frame(FILE *file, unsigned int width, unsigned int height)
{
    size_t row_bytes = width / 8;
    size_t bytes = fread(frame, 1, row_bytes * height, file);
    if (ferror(file)) {
        if (stop_requested)
            return 0;
        perror("read video frame");
        exit(EXIT_FAILURE);
    }
    if (bytes && bytes != row_bytes * height) {
        fprintf(stderr, "video ends with a partial %zu-byte frame\n", row_bytes * height);
        exit(EXIT_FAILURE);
    }
    return bytes != 0;
}

static void draw_frame(unsigned int width, unsigned int height)
{
    uint16_t line[DISPLAY_WIDTH];
    const uint8_t *src = (const uint8_t *)frame;
    for (unsigned int y = 0; y < height; ++y) {
        uint16_t *dst = line;
        for (unsigned int x = 0; x < width / 8; ++x) {
            uint8_t packed = *src++;
            for (unsigned int bit = 0x80; bit; bit >>= 1) {
                uint16_t pixel = (packed & bit) ? UINT16_MAX : 0;
                *dst++ = pixel;
            }
        }
        memcpy(display_row(y), line, width * sizeof(*line));
    }
}

int main(int argc, char **argv)
{
    if (argc != 4 || (strcmp(argv[1], "native") && strcmp(argv[1], "2x")) ||
        (strcmp(argv[2], "15") && strcmp(argv[2], "30"))) {
        fprintf(stderr, "Usage: %s {native|2x} {15|30} VIDEO.mono\n", argv[0]);
        return EXIT_FAILURE;
    }
    int scaled = strcmp(argv[1], "2x") == 0;
    unsigned int fps = strcmp(argv[2], "30") == 0 ? 30 : 15;
    unsigned int width = scaled ? DISPLAY_WIDTH / 2 : DISPLAY_WIDTH;
    unsigned int height = scaled ? DISPLAY_HEIGHT / 2 : DISPLAY_HEIGHT;
    FILE *file = fopen(argv[3], "rb");
    if (!file) {
        perror(argv[3]);
        return EXIT_FAILURE;
    }
    if (!read_frame(file, width, height)) {
        fputs("video is empty\n", stderr);
        fclose(file);
        return EXIT_FAILURE;
    }

    printf("Bad Apple: %ux%u %s, target %u fps\n", width, height, argv[1], fps);
    fflush(stdout);
    if (scaled)
        display_open_scaled();
    else
        display_open();
    const uint64_t start = monotonic_ns();
    uint64_t index = 0, presented = 0;
    do {
        const uint64_t deadline = start + index * 1000000000 / fps;
        ++index;
        const uint64_t next = start + index * 1000000000 / fps;
        if (monotonic_ns() < next) {
            draw_frame(width, height);
            sleep_until(deadline);
            if (monotonic_ns() < next)
                presented += display_flip();
        }
    } while (!stop_requested && read_frame(file, width, height));

    sleep_until(start + index * 1000000000 / fps);
    uint64_t elapsed = monotonic_ns() - start;
    uint64_t rate = elapsed ? presented * 100000000000 / elapsed : 0;
    printf("Presented %" PRIu64 "/%" PRIu64 " frames (%" PRIu64
           " skipped), %" PRIu64 ".%02" PRIu64 " fps\n",
           presented, index, index - presented, rate / 100, rate % 100);
    fclose(file);
    return EXIT_SUCCESS;
}
