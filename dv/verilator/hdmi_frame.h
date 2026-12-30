#pragma once

#include <array>
#include <cstdint>
#include <vector>

// The 640x480 picture hw/rtl/periph/display/hdmi_display.sv sends to the
// ADV7513, rebuilt from the simulator's DDR3 array at each vertical blank.
// The RTL scanout fetch is disabled in the simulator (SCANOUT_FETCH = 0), so
// the picture is the front buffer's contents when the new frame starts.
struct DisplayRegs {
    uint32_t front;
    unsigned ctrl, width, height, stride;
    uint32_t border;
};

class HdmiFrame {
public:
    static constexpr unsigned width = 640, height = 480;
    using Line = std::array<uint32_t, 4>;

private:
    std::vector<uint32_t> image = std::vector<uint32_t>(width * height, 0);
    uint64_t frames = 0;

    static uint8_t byte_at(const std::vector<Line>& ddr, uint32_t offset) {
        const uint32_t line = offset / 16;
        if (line >= ddr.size()) return 0;
        return uint8_t(ddr[line][(offset % 16) / 4] >> (8 * (3 - offset % 4)));
    }

public:
    void render(const DisplayRegs& r, const std::vector<Line>& ddr) {
        ++frames;
        const bool xrgb = r.ctrl & 2, scale2 = r.ctrl & 4;
        const unsigned out_w = scale2 ? 2 * r.width : r.width;
        const unsigned out_h = scale2 ? 2 * r.height : r.height;
        const unsigned bytes = xrgb ? 4 : 2;
        const bool valid = (r.ctrl & 1) && out_w && out_h && out_w <= width && out_h <= height &&
            (xrgb ? r.width % 4 == 0 : r.width % 8 == 0) && r.stride % 16 == 0 &&
            r.stride >= r.width * bytes;
        const unsigned x0 = (width - (valid ? out_w : 0)) / 2, y0 = (height - (valid ? out_h : 0)) / 2;
        const uint32_t base = r.front & 0x3fffff0;
        for (unsigned y = 0; y < height; ++y)
            for (unsigned x = 0; x < width; ++x) {
                uint32_t rgb = r.border & 0xffffff;
                if (valid && x >= x0 && x < x0 + out_w && y >= y0 && y < y0 + out_h) {
                    const unsigned col = scale2 ? (x - x0) / 2 : x - x0;
                    const unsigned row = scale2 ? (y - y0) / 2 : y - y0;
                    const uint32_t a = base + row * r.stride + col * bytes;
                    if (xrgb)
                        rgb = (uint32_t(byte_at(ddr, a + 2)) << 16) | (uint32_t(byte_at(ddr, a + 1)) << 8) |
                              byte_at(ddr, a);
                    else {
                        const unsigned p = (unsigned(byte_at(ddr, a + 1)) << 8) | byte_at(ddr, a);
                        const unsigned r5 = p >> 11, g6 = (p >> 5) & 63, b5 = p & 31;
                        rgb = (((r5 << 3) | (r5 >> 2)) << 16) | (((g6 << 2) | (g6 >> 4)) << 8) |
                              ((b5 << 3) | (b5 >> 2));
                    }
                }
                image[y * width + x] = rgb;
            }
    }

    const uint32_t* pixels() const { return image.data(); }
    uint64_t revision() const { return frames; }

    uint64_t hash() const {
        uint64_t h = 0xcbf29ce484222325ull;
        for (uint32_t pixel : image)
            for (unsigned i = 0; i < 3; ++i) {
                h ^= (pixel >> (8 * i)) & 0xff;
                h *= 0x100000001b3ull;
            }
        return h;
    }
};
