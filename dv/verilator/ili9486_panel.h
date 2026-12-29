#pragma once

#include <array>
#include <cstdint>

// Waveshare 3.5" TFT Touch Shield: while LCD_CS is low, a counter latches every
// 16 SCK rising edges from shift registers onto the ILI9486's 16-bit bus. DC
// selects command or data. Only the commands that affect the visible image are
// modelled; pixels are RGB565 (the firmware selects COLMOD 0x55).
class Ili9486Panel {
public:
    // Glass as mounted on the shield, landscape.
    static constexpr unsigned width = 480, height = 320;

private:
    // Native GRAM is 320 columns by 480 rows; it is stored here as seen on the
    // glass, physical column c and row r at (x = r, y = c).
    static constexpr unsigned gram_cols = height, gram_rows = width;
    std::array<uint16_t, width * height> gram{};
    uint16_t shift = 0;
    unsigned bits = 0, params = 0;
    bool last_clock = false;
    uint8_t command = 0, madctl = 0;
    uint16_t col_start = 0, col_end = 0, page_start = 0, page_end = 0, col = 0, page = 0;
    bool in_reset = true, sleeping = true, on = false, inverted = false, writing = false;
    uint32_t revision = 0;

    void reset() {
        madctl = 0;
        col_start = page_start = 0;
        col_end = gram_cols - 1;
        page_end = gram_rows - 1;
        sleeping = true;
        on = inverted = writing = false;
        ++revision;
    }

    void write_pixel(uint16_t pixel) {
        const bool exchange = madctl & 0x20;
        unsigned c = exchange ? page : col, r = exchange ? col : page;
        if (c < gram_cols && r < gram_rows) {
            if (madctl & 0x40) c = gram_cols - 1 - c;
            if (madctl & 0x80) r = gram_rows - 1 - r;
            gram[c * width + r] = pixel;
            ++revision;
        }
        if (col != col_end) ++col;
        else {
            col = col_start;
            page = page == page_end ? page_start : page + 1;
        }
    }

    void set_range(uint16_t& start, uint16_t& end, uint8_t value) {
        switch (params) {
        case 0: start = uint16_t((start & 0xff) | value << 8); break;
        case 1: start = uint16_t((start & 0xff00) | value); break;
        case 2: end = uint16_t((end & 0xff) | value << 8); break;
        case 3: end = uint16_t((end & 0xff00) | value); break;
        default: break;
        }
    }

    void word(bool data, uint16_t value) {
        if (!data) {
            command = uint8_t(value);
            params = 0;
            writing = false;
            switch (command) {
            case 0x01: reset(); break;
            case 0x10: sleeping = true; break;
            case 0x11: sleeping = false; break;
            case 0x20: inverted = false; break;
            case 0x21: inverted = true; break;
            case 0x28: on = false; break;
            case 0x29: on = true; break;
            case 0x2c: col = col_start; page = page_start; writing = true; break;
            case 0x3c: writing = true; break;
            default: return;
            }
            ++revision;
            return;
        }
        if (writing) return write_pixel(value);
        switch (command) {
        case 0x2a: set_range(col_start, col_end, uint8_t(value)); break;
        case 0x2b: set_range(page_start, page_end, uint8_t(value)); break;
        case 0x36: if (params == 0) { madctl = uint8_t(value); ++revision; } break;
        default: break;
        }
        ++params;
    }

public:
    Ili9486Panel() { reset(); }

    // Called after each rising edge of the shield's SPI clock domain.
    void step(bool reset_n, bool cs_n, bool dc, bool clock, bool mosi) {
        const bool rising = clock && !last_clock;
        last_clock = clock;
        if (!reset_n) {
            if (!in_reset) reset();
            in_reset = true;
            bits = 0;
            return;
        }
        in_reset = false;
        if (cs_n) {
            bits = 0;
            return;
        }
        if (!rising) return;
        shift = uint16_t(shift << 1 | mosi);
        if (++bits == 16) {
            bits = 0;
            word(dc, shift);
        }
    }

    // Changes whenever the visible image may have changed.
    uint32_t image_revision() const { return revision; }

    // Fill out with width * height 0x00RRGGBB pixels, row-major.
    void render(uint32_t* out) const {
        if (in_reset || sleeping || !on) {
            // Blank TN glass with the backlight on reads as white.
            for (unsigned i = 0; i < width * height; ++i) out[i] = 0xffffff;
            return;
        }
        const bool bgr = madctl & 0x08;
        for (unsigned i = 0; i < width * height; ++i) {
            const uint16_t pixel = inverted ? uint16_t(~gram[i]) : gram[i];
            unsigned r = pixel >> 11, g = (pixel >> 5) & 0x3f, b = pixel & 0x1f;
            // The glass is BGR; MADCTL.BGR swaps the controller's output to match.
            if (!bgr) { const unsigned t = r; r = b; b = t; }
            out[i] = (r << 3 | r >> 2) << 16 | (g << 2 | g >> 4) << 8 | (b << 3 | b >> 2);
        }
    }

    // 64-bit FNV-1a hash of the visible image, for comparing runs.
    uint64_t image_hash() const {
        static std::array<uint32_t, width * height> pixels;
        render(pixels.data());
        uint64_t hash = 0xcbf29ce484222325ull;
        for (const uint32_t pixel : pixels)
            for (unsigned shift = 0; shift < 24; shift += 8)
                hash = (hash ^ ((pixel >> shift) & 0xff)) * 0x100000001b3ull;
        return hash;
    }
};
