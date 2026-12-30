#pragma once

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>

// SDHC card in native SD mode (1/4-bit bus), matching
// dv/common/models/sd_native_card_model.sv. The card image is held in memory;
// writes change the in-memory copy only, so every run starts from the file.
// Supports CMD0/2/3/6/7/8/9/13/16/17/24/55 and ACMD6/41/51.
class SdCard {
    static constexpr size_t sector_size = 512, nac = 4;
    static constexpr uint16_t rca = 0x1234;

    struct Drive {
        uint8_t cmd_en, cmd, dat_en, dat;
    };
    // Each queued entry is applied on one SD_CLK falling edge.
    static constexpr size_t queue_size = 8192;

    struct State {
        std::array<Drive, queue_size> queue;
        size_t head, count;
        Drive now, tail;
        bool last_clock, wide, app_cmd, ready, selected, dirty;
        unsigned acmd41_polls;
        // Command receiver: bits collected after the start bit (0 = idle).
        unsigned cmd_bits;
        uint64_t frame;
        // Block write receiver.
        enum Write : uint8_t { none, start, data, crc, end } write;
        uint64_t write_addr;
        unsigned write_at;
        uint8_t write_byte;
        std::array<uint16_t, 4> write_crc, write_got;
    } s{};

    std::vector<uint8_t> mem;
    uint32_t fat_start = 0;

    static uint8_t crc7(uint8_t crc, bool bit) {
        const bool fb = ((crc >> 6) & 1) ^ bit;
        return uint8_t(((crc << 1) & 0x7f) ^ (fb ? 0x09 : 0));
    }
    static uint16_t crc16(uint16_t crc, bool bit) {
        const bool fb = ((crc >> 15) & 1) ^ bit;
        return uint16_t((crc << 1) ^ (fb ? 0x1021 : 0));
    }

    void push() {
        if (s.count == queue_size) throw std::logic_error("SD card model drive queue overflow");
        s.queue[(s.head + s.count++) % queue_size] = s.tail;
    }
    void wait(size_t edges) {
        while (edges--) push();
    }

    // bits[0] is sent first.
    void send_cmd(const std::vector<bool>& bits) {
        for (bool bit : bits) {
            s.tail.cmd_en = 1;
            s.tail.cmd = bit;
            push();
        }
        s.tail.cmd_en = 0;
        push();
    }

    void respond48(unsigned index, uint32_t payload, bool no_crc) {
        const uint64_t head = (uint64_t(index & 63) << 32) | payload; // 40 bits, top two zero
        std::vector<bool> bits;
        uint8_t crc = 0;
        for (int i = 39; i >= 0; --i) {
            const bool bit = (head >> i) & 1;
            bits.push_back(bit);
            crc = crc7(crc, bit);
        }
        if (no_crc) crc = 0x7f;
        for (int i = 6; i >= 0; --i) bits.push_back((crc >> i) & 1);
        bits.push_back(true);
        wait(2);
        send_cmd(bits);
    }

    // value[0] holds register bits [127:96]; bits [7:0] are replaced by CRC7 and the end bit.
    void respond136(std::array<uint32_t, 4> value) {
        auto bit_at = [&](int i) { return bool((value[3 - i / 32] >> (i % 32)) & 1); };
        std::vector<bool> bits;
        for (int i = 7; i >= 0; --i) bits.push_back((0x3f >> i) & 1);
        uint8_t crc = 0;
        for (int i = 127; i >= 8; --i) {
            bits.push_back(bit_at(i));
            crc = crc7(crc, bit_at(i));
        }
        for (int i = 6; i >= 0; --i) bits.push_back((crc >> i) & 1);
        bits.push_back(true);
        wait(2);
        send_cmd(bits);
    }

    void send_data(const uint8_t* data, size_t length) {
        std::array<uint16_t, 4> crc{};
        wait(nac - 1);
        s.tail.dat_en = s.wide ? 0xf : 0x1;
        s.tail.dat = 0;
        push();
        const unsigned per_byte = s.wide ? 2 : 8;
        for (size_t b = 0; b < length; ++b)
            for (unsigned i = 0; i < per_byte; ++i) {
                const uint8_t symbol = s.wide ? (i == 0 ? data[b] >> 4 : data[b] & 15)
                                              : uint8_t(0xe | ((data[b] >> (7 - i)) & 1));
                s.tail.dat = symbol;
                push();
                for (unsigned l = 0; l < 4; ++l) crc[l] = crc16(crc[l], (symbol >> l) & 1);
            }
        for (int i = 15; i >= 0; --i) {
            uint8_t symbol = 0;
            for (unsigned l = 0; l < 4; ++l) symbol |= ((crc[l] >> i) & 1) << l;
            s.tail.dat = symbol;
            push();
        }
        s.tail.dat = 0xf;
        push();
        s.tail.dat_en = 0;
        push();
    }

    void send_token(bool ok) {
        wait(1);
        s.tail.dat_en = 1;
        push();
        const unsigned token = ok ? 0x05 : 0x0b;
        for (int i = 4; i >= 0; --i) {
            s.tail.dat = uint8_t((s.tail.dat & 0xe) | ((token >> i) & 1));
            push();
        }
        s.tail.dat &= 0xe;
        wait(8);
        s.tail.dat |= 1;
        push();
        s.tail.dat_en = 0;
        push();
    }

    uint32_t card_status() const {
        return (uint32_t(s.selected ? 4 : 3) << 9) | (1u << 8) | (uint32_t(s.app_cmd) << 5);
    }

    std::array<uint32_t, 4> cid() const {
        return {0x03534453u, 0x494d5344u, 0x10000012u, 0x34019a01u};
    }

    std::array<uint32_t, 4> csd() const {
        const uint32_t c_size = uint32_t(mem.size() / (512 * 1024) - 1);
        std::array<uint32_t, 4> r{};
        auto set = [&](int hi, int lo, uint32_t value) {
            for (int i = lo; i <= hi; ++i)
                if ((value >> (i - lo)) & 1) r[3 - i / 32] |= 1u << (i % 32);
        };
        set(127, 126, 1);
        set(111, 104, 0x0e);
        set(103, 96, 0x32);
        set(95, 84, 0x5b5);
        set(83, 80, 9);
        set(69, 48, c_size);
        set(46, 46, 1);
        set(45, 39, 0x7f);
        set(25, 22, 9);
        set(0, 0, 1);
        return r;
    }

    void handle(unsigned index, uint32_t arg) {
        const bool was_app = s.app_cmd;
        s.app_cmd = false;
        if (was_app) switch (index) {
        case 6:
            s.wide = (arg & 3) == 2;
            respond48(index, card_status(), false);
            return;
        case 41:
            if (arg & 0xffffff) ++s.acmd41_polls;
            s.ready = s.acmd41_polls > 1;
            respond48(0x3f, (uint32_t(s.ready) << 31) | (1u << 30) | 0xff8000, true);
            return;
        case 51: {
            respond48(index, card_status(), false);
            static constexpr uint8_t scr[8] = {0x02, 0x35, 0x80, 0, 0, 0, 0, 0};
            send_data(scr, sizeof(scr));
            return;
        }
        default:
            break;
        }
        switch (index) {
        case 0:
            s.wide = s.ready = s.selected = false;
            s.acmd41_polls = 0;
            break;
        case 2: respond136(cid()); break;
        case 3: respond48(index, (uint32_t(rca) << 16) | 0x0500, false); break;
        case 6: {
            respond48(index, card_status(), false);
            static constexpr uint8_t status[64] = {};
            send_data(status, sizeof(status));
            break;
        }
        case 7:
            s.selected = (arg >> 16) == rca;
            respond48(index, card_status(), false);
            break;
        case 8: respond48(index, arg & 0xfff, false); break;
        case 9: respond136(csd()); break;
        case 13:
        case 16: respond48(index, card_status(), false); break;
        case 17: {
            respond48(index, card_status(), false);
            std::array<uint8_t, sector_size> block{};
            const uint64_t addr = uint64_t(arg) * sector_size;
            if (addr + sector_size <= mem.size())
                std::copy(mem.begin() + addr, mem.begin() + addr + sector_size, block.begin());
            send_data(block.data(), block.size());
            break;
        }
        case 24:
            respond48(index, card_status(), false);
            s.write = State::start;
            s.write_addr = uint64_t(arg) * sector_size;
            break;
        case 55:
            s.app_cmd = true;
            respond48(index, card_status(), false);
            break;
        default:
            std::fprintf(stderr, "soc_sim: SD card: unsupported CMD%u\n", index);
        }
    }

    // Write data is sampled once the response has been sent.
    void receive(uint8_t dat) {
        const unsigned per_byte = s.wide ? 2 : 8;
        switch (s.write) {
        case State::start:
            if (dat & 1) return;
            s.write = State::data;
            s.write_at = 0;
            s.write_byte = 0;
            s.write_crc = {};
            return;
        case State::data:
            s.write_byte = s.wide ? uint8_t((s.write_byte << 4) | dat) : uint8_t((s.write_byte << 1) | (dat & 1));
            for (unsigned l = 0; l < 4; ++l) s.write_crc[l] = crc16(s.write_crc[l], (dat >> l) & 1);
            if (++s.write_at % per_byte == 0) {
                const uint64_t addr = s.write_addr + s.write_at / per_byte - 1;
                if (addr < mem.size()) mem[addr] = s.write_byte;
                s.dirty = true;
                if (s.write_at == sector_size * per_byte) {
                    s.write = State::crc;
                    s.write_at = 0;
                }
            }
            return;
        case State::crc:
            for (unsigned l = 0; l < 4; ++l)
                s.write_got[l] = uint16_t((s.write_got[l] << 1) | ((dat >> l) & 1));
            if (++s.write_at == 16) s.write = State::end;
            return;
        case State::end: {
            bool ok = dat & 1;
            for (unsigned l = 0; l < (s.wide ? 4u : 1u); ++l)
                if (s.write_got[l] != s.write_crc[l]) ok = false;
            if (!ok) std::fprintf(stderr, "soc_sim: SD card: write CRC error at byte %llu\n",
                                  static_cast<unsigned long long>(s.write_addr));
            s.write = State::none;
            send_token(ok);
            return;
        }
        default:
            return;
        }
    }

    static bool line(bool host_oe, bool host, bool en, bool drive) {
        return host_oe ? host : en ? drive : true;
    }

public:
    explicit SdCard(const std::string& path) {
        s.now = s.tail = Drive{0, 1, 0, 0xf};
        if (path.empty()) return;
        std::ifstream image(path, std::ios::binary | std::ios::ate);
        if (!image) throw std::runtime_error("Cannot open SD image: " + path);
        const auto size = image.tellg();
        if (size <= 0)
            throw std::runtime_error("SD image is empty: " + path);
        // The card's capacity is a multiple of 512 KiB; pad short raw images with zeros.
        constexpr uint64_t unit = 512 * 1024;
        mem.assign(size_t((uint64_t(size) + unit - 1) / unit * unit), 0);
        image.seekg(0);
        if (!image.read(reinterpret_cast<char*>(mem.data()), size))
            throw std::runtime_error("Cannot read SD image: " + path);
        for (unsigned p = 0; p < 4 && mem[510] == 0x55 && mem[511] == 0xaa; ++p) {
            const uint8_t* entry = &mem[446 + 16 * p];
            if (entry[4] == 0x0b || entry[4] == 0x0c) {
                fat_start = entry[8] | (entry[9] << 8) | (entry[10] << 16) | (uint32_t(entry[11]) << 24);
                break;
            }
        }
    }

    bool present() const { return !mem.empty(); }

    // True on the SD_CLK rising edge that completes a CMD17 into the FAT partition,
    // before the model takes the final bit.
    bool starting_partition_read(bool clock) const {
        if (!present() || !fat_start || !clock || s.last_clock || s.cmd_bits != 47) return false;
        const unsigned index = unsigned(s.frame >> 39) & 63; // frame bits 46..1 are held in [45:0]
        const uint32_t arg = uint32_t(s.frame >> 7);
        return index == 17 && arg >= fat_start;
    }

    template <typename Field>
    void checkpoint(Field field) {
        if (s.dirty) throw std::runtime_error("Cannot checkpoint after SD writes");
        field(s);
    }

    struct Lines {
        bool cmd;
        uint8_t dat;
    };

    Lines step(bool clock, bool host_cmd, bool host_cmd_oe, uint8_t host_dat, uint8_t host_dat_oe) {
        const bool rising = clock && !s.last_clock, falling = !clock && s.last_clock;
        s.last_clock = clock;
        auto current = [&] {
            Lines out{line(host_cmd_oe, host_cmd, s.now.cmd_en, s.now.cmd), 0};
            for (unsigned l = 0; l < 4; ++l)
                out.dat |= uint8_t(line((host_dat_oe >> l) & 1, (host_dat >> l) & 1,
                                        (s.now.dat_en >> l) & 1, (s.now.dat >> l) & 1) << l);
            return out;
        };
        if (!present()) return Lines{true, 0xf};
        if (falling && s.count) {
            s.now = s.queue[s.head];
            s.head = (s.head + 1) % queue_size;
            --s.count;
        } else if (rising && !s.count) {
            const Lines in = current();
            if (s.write != State::none)
                receive(in.dat);
            else if (s.cmd_bits) {
                s.frame = (s.frame << 1) | in.cmd;
                if (++s.cmd_bits == 48) {
                    s.cmd_bits = 0;
                    handle(unsigned(s.frame >> 40) & 63, uint32_t(s.frame >> 8));
                }
            } else if (!in.cmd && !s.now.cmd_en) {
                s.cmd_bits = 1;
                s.frame = 0;
            }
        }
        return current();
    }
};
