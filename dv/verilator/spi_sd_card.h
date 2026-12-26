#pragma once

#include <array>
#include <cstdint>
#include <fstream>
#include <stdexcept>
#include <string>

// Read-only SD v2 card in SPI mode.
class SpiSdCard {
    static constexpr size_t sector_size = 512;
    std::ifstream image;
    uint64_t image_size = 0;
    bool idle = true, app_command = false, high_capacity = false, last_clock = false;
    std::array<uint8_t, 6> command{};
    unsigned command_bits = 0;
    std::array<uint8_t, 1 + 1 + 1 + 1 + sector_size + 2> reply{};
    size_t reply_size = 0, reply_bit = 0;
    bool miso = true;

    uint64_t read_address() const {
        const uint32_t argument = (uint32_t(command[1]) << 24) |
            (uint32_t(command[2]) << 16) | (uint32_t(command[3]) << 8) | command[4];
        return high_capacity ? uint64_t(argument) * sector_size : argument;
    }

    void data_token() {
        reply[reply_size++] = 0xff;
        reply[reply_size++] = 0xfe;
    }

    void data_crc(size_t size) {
        uint16_t crc = 0;
        for (size_t end = reply_size + size; reply_size < end; ++reply_size) {
            crc ^= uint16_t(reply[reply_size]) << 8;
            for (unsigned bit = 0; bit < 8; ++bit)
                crc = uint16_t((crc << 1) ^ ((crc & 0x8000) ? 0x1021 : 0));
        }
        reply[reply_size++] = uint8_t(crc >> 8);
        reply[reply_size++] = uint8_t(crc);
    }

    void respond() {
        const unsigned op = command[0] & 63;
        const uint32_t argument = (uint32_t(command[1]) << 24) |
            (uint32_t(command[2]) << 16) | (uint32_t(command[3]) << 8) | command[4];
        const bool application = app_command;
        app_command = false;
        reply_bit = 0;
        reply_size = 0;
        reply[reply_size++] = 0xff; // One byte of response latency.
        uint8_t& r1 = reply[reply_size++];
        r1 = idle ? 1 : 0;
        switch (op) {
        case 0:
            if (command[5] != 0x95) { r1 |= 0x08; break; }
            idle = true;
            high_capacity = false;
            r1 = 1;
            break;
        case 8:
            if (argument != 0x1aa || command[5] != 0x87) { r1 |= 0x08; break; }
            reply[reply_size++] = 0;
            reply[reply_size++] = 0;
            reply[reply_size++] = 1;
            reply[reply_size++] = 0xaa;
            break;
        case 9: {
            if (idle || !high_capacity) { r1 |= 0x04; break; }
            // SDHC CSD encodes capacity in units of 1024 sectors.
            const auto c_size = (image_size - 1) / (1024 * sector_size);
            data_token();
            auto* csd = reply.data() + reply_size;
            for (size_t i = 0; i < 16; ++i) csd[i] = 0;
            csd[0] = 0x40;
            csd[3] = 0x32; // TRAN_SPEED: 25 MHz.
            csd[5] = 9;
            csd[7] = (c_size >> 16) & 0x3f;
            csd[8] = c_size >> 8;
            csd[9] = c_size;
            csd[15] = 1;
            data_crc(16);
            break;
        }
        case 10: {
            if (idle) { r1 |= 0x04; break; }
            data_token();
            auto* cid = reply.data() + reply_size;
            const uint8_t id[16] = {0x00, 'D', 'E', 'V', 'E', 'R', 'I', 'L', 0x10, 0, 0, 0, 1, 0x01, 0x9a, 1};
            for (size_t i = 0; i < 16; ++i) cid[i] = id[i];
            data_crc(16);
            break;
        }
        case 13:
            reply[reply_size++] = 0; // R2 second byte: no card status errors.
            break;
        case 59:
            break; // CRC checking on/off; the model always sends valid CRCs.
        case 55:
            app_command = true;
            break;
        case 41:
            if (!application) { r1 |= 0x04; break; }
            high_capacity = (argument & 0x40000000u) != 0;
            idle = false;
            r1 = 0;
            break;
        case 58:
            reply[reply_size++] = idle ? 0 : high_capacity ? 0xc0 : 0x80;
            reply[reply_size++] = 0xff;
            reply[reply_size++] = 0x80;
            reply[reply_size++] = 0;
            break;
        case 16:
            if (argument != sector_size) r1 |= 0x40;
            break;
        case 17: {
            if (idle) break;
            const uint64_t address = read_address();
            if (address % sector_size || address + sector_size > image_size)
                throw std::runtime_error("SD sector read outside image or unaligned at byte " +
                                         std::to_string(address));
            data_token();
            image.seekg(static_cast<std::streamoff>(address));
            if (!image.read(reinterpret_cast<char*>(reply.data() + reply_size), sector_size))
                throw std::runtime_error("Cannot read SD image at byte " + std::to_string(address));
            data_crc(sector_size);
            break;
        }
        default:
            r1 |= 0x04;
        }
    }

public:
    explicit SpiSdCard(const std::string& path) {
        if (path.empty()) return;
        image.open(path, std::ios::binary | std::ios::ate);
        if (!image) throw std::runtime_error("Cannot open SD image: " + path);
        const auto size = image.tellg();
        if (size <= 0 || uint64_t(size) % sector_size)
            throw std::runtime_error("SD image must contain whole 512-byte sectors: " + path);
        image_size = uint64_t(size);
    }

    bool starting_partition_read(bool deselected, bool clock) const {
        // The generated card's first FAT32 partition starts at sector 0x4000.
        // On the final command bit the opcode and address are already complete.
        return !idle && !deselected && clock && !last_clock &&
            command_bits == command.size() * 8 - 1 && command[0] == 0x51 &&
            read_address() >= 0x4000 * sector_size;
    }

    template <typename Field>
    void checkpoint(Field field) {
        field(idle);
        field(app_command);
        field(high_capacity);
        field(last_clock);
        field(command);
        field(command_bits);
        field(reply);
        field(reply_size);
        field(reply_bit);
        field(miso);
    }

    bool step(bool deselected, bool clock, bool mosi) {
        const bool rising = clock && !last_clock;
        const bool falling = !clock && last_clock;
        last_clock = clock;
        if (!image_size || deselected) {
            command_bits = 0;
            reply_size = reply_bit = 0;
            miso = true;
        } else if (falling) {
            miso = reply_bit >= reply_size * 8 ||
                ((reply[reply_bit / 8] >> (7 - reply_bit % 8)) & 1);
            if (reply_bit < reply_size * 8) ++reply_bit;
        } else if (rising && command_bits < command.size() * 8) {
            if (command_bits == 0 && mosi) return miso;
            auto& byte = command[command_bits / 8];
            byte = uint8_t((byte << 1) | mosi);
            if (++command_bits == command.size() * 8 && (command[0] & 0xc0) == 0x40)
                respond();
        }
        return miso;
    }
};
