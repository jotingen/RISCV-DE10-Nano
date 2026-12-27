#include "Vtop.h"
#include "ili9486_panel.h"
#include "spi_sd_card.h"
#include "tft_window.h"
#include "verilated.h"
#include "verilated_save.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <vector>

#ifdef _WIN32
#include <conio.h>
#include <fcntl.h>
#include <io.h>
#include <windows.h>
#else
#include <poll.h>
#include <unistd.h>
#endif

namespace {
constexpr uint32_t ddr_base = 0x2000000; // HPS port addresses 16-byte lines.
constexpr uint32_t ddr_lines = 0x400000;
constexpr uint64_t core_half = 7353, periph_half = 10000, ddr_half = 5000; // ps
using Line = std::array<uint32_t, 4>;

struct Clocks {
    uint64_t core_at = core_half, periph_at = periph_half, ddr_at = ddr_half, now = 0;
    uint64_t core = 0, periph = 0;
};

int input_byte() {
#ifdef _WIN32
    if (_isatty(_fileno(stdin))) {
        if (!_kbhit()) return EOF;
        const int key = _getch();
        if (key == 0 || key == 224) {
            _getch(); // Extended key, not a UART character.
            return EOF;
        }
        return key == '\r' ? '\n' : key;
    }
    const HANDLE input = GetStdHandle(STD_INPUT_HANDLE);
    if (GetFileType(input) == FILE_TYPE_PIPE) {
        DWORD available = 0;
        if (!PeekNamedPipe(input, nullptr, 0, nullptr, &available, nullptr) || !available)
            return EOF;
    }
    char byte;
    return _read(_fileno(stdin), &byte, 1) == 1 ? static_cast<unsigned char>(byte) : EOF;
#else
    pollfd input{STDIN_FILENO, POLLIN, 0};
    unsigned char byte;
    return poll(&input, 1, 0) > 0 && (input.revents & POLLIN) &&
           read(STDIN_FILENO, &byte, 1) == 1 ? byte : EOF;
#endif
}

unsigned parity(unsigned byte) {
    byte ^= byte >> 4;
    byte ^= byte >> 2;
    return (byte ^ (byte >> 1)) & 1;
}

// Serial frame from the 16550 line control register.
struct UartFrame {
    unsigned data_bits, stop_bits;
    bool parity_enable;
    unsigned lcr;

    explicit UartFrame(unsigned lcr)
        : data_bits(5 + (lcr & 3)), stop_bits(lcr & 4 ? 2 : 1), parity_enable(lcr & 8), lcr(lcr) {}
    unsigned parity_bit(unsigned data) const {
        if (lcr & 0x20) return !(lcr & 0x10); // Stick parity
        return lcr & 0x10 ? parity(data) : !parity(data);
    }
    unsigned bits() const { return 1 + data_bits + parity_enable + stop_bits; }
};

// One bit lasts `divisor` peripheral clocks (see hw/rtl/periph/uart/uart.sv).
class UartConsole {
    uint64_t tx_sample = 0, tx_period = 0, rx_edge = 0, rx_period = 0, next_poll = 0;
    unsigned tx_bit = 0, tx_data = 0, rx_frame = 0, rx_bit = 0, rx_bits = 0, tx_lcr = 0;
    bool tx_active = false, rx_active = false;

public:
    void before_rising(Vtop& top, uint64_t cycle) {
        if (rx_active && cycle == rx_edge) {
            if (++rx_bit == rx_bits) rx_active = false;
            else {
                top.GPIO_0_03 = (rx_frame >> rx_bit) & 1;
                rx_edge += rx_period;
            }
        }
        // Wait until software has finished programming the divisor latch.
        if (rx_active || top.GPIO_0_09 || !top.sim_uart_divisor || (top.sim_uart_lcr & 0x80) ||
            cycle < next_poll)
            return;
        const int byte = input_byte();
        if (byte == EOF) {
            next_poll = cycle + 256;
            return;
        }
        const UartFrame frame(top.sim_uart_lcr);
        const unsigned data = unsigned(byte) & ((1u << frame.data_bits) - 1);
        rx_frame = data << 1;
        unsigned at = 1 + frame.data_bits;
        if (frame.parity_enable) rx_frame |= frame.parity_bit(data) << at++;
        rx_frame |= ((1u << frame.stop_bits) - 1) << at;
        rx_bits = frame.bits();
        rx_bit = 0;
        rx_period = top.sim_uart_divisor;
        rx_edge = cycle + rx_period;
        rx_active = true;
        top.GPIO_0_03 = 0;
    }

    void after_rising(const Vtop& top, uint64_t cycle) {
        if (!tx_active) {
            if (top.GPIO_0_05 || !top.sim_uart_divisor) return;
            tx_period = top.sim_uart_divisor;
            tx_sample = cycle + tx_period / 2;
            tx_lcr = top.sim_uart_lcr;
            tx_bit = tx_data = 0;
            tx_active = true;
            return;
        }
        if (cycle != tx_sample) return;
        const UartFrame frame(tx_lcr);
        const unsigned value = top.GPIO_0_05;
        const unsigned parity_at = frame.data_bits + 1;
        const unsigned stop_at = parity_at + frame.parity_enable;
        if ((tx_bit == 0 && value) ||
            (frame.parity_enable && tx_bit == parity_at && value != frame.parity_bit(tx_data)) ||
            (tx_bit == stop_at && !value))
            throw std::runtime_error("Invalid UART TX frame");
        if (tx_bit >= 1 && tx_bit <= frame.data_bits) tx_data |= value << (tx_bit - 1);
        if (tx_bit++ == stop_at) {
            if (std::putchar(tx_data) == EOF || std::fflush(stdout) == EOF)
                throw std::runtime_error("Cannot write UART output");
            tx_active = false;
        } else tx_sample += tx_period;
    }
};

void load_ddr(std::vector<Line>& ddr, const std::string& path) {
    std::ifstream input(path, std::ios::binary);
    if (!input) throw std::runtime_error("Cannot open DDR3 image: " + path);
    char byte;
    size_t i = 0;
    while (input.get(byte)) {
        if (i == ddr.size() * 16) throw std::runtime_error("DDR3 image exceeds 64 MiB");
        ddr[i / 16][(i % 16) / 4] |= uint32_t(static_cast<unsigned char>(byte)) << (8 * (3 - i % 4));
        ++i;
    }
    if (!input.eof() || input.bad() || i == 0)
        throw std::runtime_error("Cannot read DDR3 image: " + path);
}

void ddr_rising(Vtop& top, std::vector<Line>& ddr, Line& response, bool& read_pending) {
    top.ddr3_avl_rdata_valid = read_pending;
    for (unsigned i = 0; i < 4; ++i) top.ddr3_avl_rdata[i] = response[i];
    read_pending = false;
    if (!top.ddr3_avl_read_req && !top.ddr3_avl_write_req) return;
    const uint32_t addr = top.ddr3_avl_addr - ddr_base;
    if (addr >= ddr.size() || top.ddr3_avl_size != 1 ||
        (top.ddr3_avl_read_req && top.ddr3_avl_write_req))
        throw std::runtime_error("Unsupported DDR3 access from board model");
    if (top.ddr3_avl_write_req)
        for (unsigned i = 0; i < 4; ++i) ddr[addr][i] = top.ddr3_avl_wdata[i];
    else {
        response = ddr[addr];
        read_pending = true;
    }
}
} // namespace

int main(int argc, char** argv) {
    try {
        uint64_t limit = 0;
        std::string ddr_image, sd_image, save_state, restore_state;
        bool custom_boot = false, display = false;
        for (int i = 1; i < argc; ++i) {
            const std::string arg(argv[i]);
            if (arg == "--help") {
                std::puts("Usage: soc_sim [--sd-image <card.img> | --ddr <image.bin>] [+boot=<on-chip.bin>] [--cycles <N>] [--display]");
                std::puts("Launcher options: [--save-boot-state <file> | --restore-boot-state <file>]");
                return 0;
            }
            if (arg == "--display")
                display = true;
            else if ((arg == "--ddr" || arg == "--sd-image") && i + 1 < argc && argv[i + 1][0] != '\0')
                (arg == "--ddr" ? ddr_image : sd_image) = argv[++i];
            else if ((arg == "--save-boot-state" || arg == "--restore-boot-state") &&
                     i + 1 < argc && argv[i + 1][0] != '\0')
                (arg == "--save-boot-state" ? save_state : restore_state) = argv[++i];
            else if (arg == "--cycles" && i + 1 < argc) {
                const std::string count(argv[++i]);
                size_t parsed;
                limit = std::stoull(count, &parsed);
                if (count.empty() || count.find_first_not_of("0123456789") != std::string::npos ||
                    parsed != count.size() || !limit)
                    throw std::runtime_error("--cycles requires a positive integer");
            } else if (arg.compare(0, 6, "+boot=") == 0)
                custom_boot = true;
            else
                throw std::runtime_error("Unknown or incomplete argument: " + arg);
        }
        if (!sd_image.empty() && !ddr_image.empty())
            throw std::runtime_error("--sd-image and --ddr cannot be used together");
        if ((!save_state.empty() || !restore_state.empty()) &&
            (sd_image.empty() || custom_boot || (!save_state.empty() && !restore_state.empty())))
            throw std::runtime_error("Specify only one boot-state option, with an SD image and the default ROM");
        SpiSdCard sd(sd_image);
#ifdef _WIN32
        // Verilator's checkpoint file descriptors use the CRT's default mode.
        if ((!save_state.empty() || !restore_state.empty()) && _set_fmode(_O_BINARY) != 0)
            throw std::runtime_error("Cannot enable binary checkpoint I/O");
        _setmode(_fileno(stdin), _O_BINARY);
        if (!_isatty(_fileno(stdout))) _setmode(_fileno(stdout), _O_BINARY);
#endif
        VerilatedContext context;
        context.threads(1);
        context.commandArgs(argc, argv);
        Vtop top(&context);
        std::vector<Line> ddr(ddr_lines);
        if (!ddr_image.empty()) load_ddr(ddr, ddr_image);
        Line response{};
        bool read_pending = false;
        UartConsole uart;
        Clocks clocks;
        auto panel = std::make_unique<Ili9486Panel>();
        std::unique_ptr<TftWindow> window;
        if (display) window = std::make_unique<TftWindow>();
        uint32_t shown_revision = panel->image_revision();
        auto last_shown = std::chrono::steady_clock::now();

        auto checkpoint_io = [&](auto bytes) {
            auto field = [&](auto& value) {
                static_assert(std::is_trivially_copyable_v<std::remove_reference_t<decltype(value)>>);
                bytes(&value, sizeof(value));
            };
            field(clocks);
            field(response);
            field(read_pending);
            field(uart);
            field(*panel);
            sd.checkpoint(field);
            bytes(ddr.data(), ddr.size() * sizeof(Line));
        };
        auto finish_periph_edge = [&] {
            top.ARDUINO_IO_12 = sd.step(top.ARDUINO_IO_05, top.ARDUINO_IO_13, top.ARDUINO_IO_11);
            panel->step(top.ARDUINO_IO_08, top.ARDUINO_IO_10, top.ARDUINO_IO_07,
                        top.ARDUINO_IO_13, top.ARDUINO_IO_11);
            uart.after_rising(top, clocks.periph);
        };
        auto refresh_window = [&](bool force) {
            const auto now = std::chrono::steady_clock::now();
            if (panel->image_revision() == shown_revision ||
                (!force && now - last_shown < std::chrono::milliseconds(33)))
                return;
            window->show(*panel);
            shown_revision = panel->image_revision();
            last_shown = now;
        };
        auto starting_partition_read = [&] {
            return sd.starting_partition_read(top.ARDUINO_IO_05, top.ARDUINO_IO_13);
        };
        if (restore_state.empty()) {
            top.KEY = 2;
            top.SW = 0;
            top.ARDUINO_RESET_N = 1;
            top.ARDUINO_IO_12 = 1;
            top.ADC_SDO = top.HDMI_TX_INT = top.HPS_DDR3_RZQ = 0;
            top.GPIO_0_03 = top.GPIO_0_07 = 1;
            top.FPGA_CLK1_50 = top.FPGA_CLK2_50 = top.FPGA_CLK3_50 = top.DDR3_CLK = 0;
            top.ddr3_avl_waitrequest = top.ddr3_avl_rdata_valid = 0;
            top.eval();
        } else {
            VerilatedRestore file;
            file.open(restore_state);
            if (!file.isOpen()) throw std::runtime_error("Cannot open boot state: " + restore_state);
            file >> &context >> top;
            checkpoint_io([&](void* data, size_t size) { file.read(data, size); });
            file.close();
            if (!starting_partition_read())
                throw std::runtime_error("Boot state does not end at the first FAT read");
            // The saved edge has reached the RTL but not the SD/UART models.
            finish_periph_edge();
        }
        const uint64_t start_core = clocks.core;
        while (!context.gotFinish() && (!limit || clocks.core - start_core < limit)) {
            const uint64_t next = std::min({clocks.core_at, clocks.periph_at, clocks.ddr_at});
            context.timeInc(next - clocks.now);
            clocks.now = next;
            const bool periph_rise = next == clocks.periph_at && !top.FPGA_CLK2_50;
            if (periph_rise) {
                ++clocks.periph;
                // Keep the shared checkpoint independent of input queued during boot.
                if (save_state.empty()) uart.before_rising(top, clocks.periph);
            }
            if (next == clocks.ddr_at) {
                if (!top.DDR3_CLK) ddr_rising(top, ddr, response, read_pending);
                top.DDR3_CLK ^= 1;
                clocks.ddr_at += ddr_half;
            }
            if (next == clocks.core_at) {
                top.FPGA_CLK1_50 ^= 1;
                if (top.FPGA_CLK1_50) ++clocks.core;
                clocks.core_at += core_half;
            }
            if (next == clocks.periph_at) {
                top.FPGA_CLK2_50 ^= 1;
                top.FPGA_CLK3_50 = top.FPGA_CLK2_50;
                clocks.periph_at += periph_half;
            }
            if (next >= 200000) top.KEY = 3;
            top.eval();
            if (periph_rise) {
                if (!save_state.empty() && starting_partition_read()) {
                    const std::string pending = save_state + ".tmp";
                    VerilatedSave file;
                    file.open(pending);
                    if (!file.isOpen()) throw std::runtime_error("Cannot create boot state: " + pending);
                    file << &context << top;
                    checkpoint_io([&](const void* data, size_t size) { file.write(data, size); });
                    file.close();
                    if (std::rename(pending.c_str(), save_state.c_str()) != 0)
                        throw std::runtime_error("Cannot publish boot state: " + save_state);
                    save_state.clear();
                }
                finish_periph_edge();
                if (window && !(clocks.periph & 0x1fff)) {
                    if (!window->is_open()) break;
                    refresh_window(false);
                }
            }
        }
        top.final();
        if (window && window->is_open()) {
            refresh_window(true);
            std::fputs("\nSimulation stopped; close the display window to exit.\n", stderr);
            window->wait_closed();
        }
        return 0;
    } catch (const std::exception& error) {
        std::fprintf(stderr, "soc_sim: %s\n", error.what());
        return 1;
    }
}
