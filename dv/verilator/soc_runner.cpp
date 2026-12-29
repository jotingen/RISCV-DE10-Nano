#include "Vtop.h"
#include "ili9486_panel.h"
#include "spi_sd_card.h"
#include "tft_window.h"
#include "verilated.h"
#include "verilated_save.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <memory>
#include <stdexcept>
#include <string>
#include <thread>
#include <type_traits>
#include <unordered_map>
#include <utility>
#include <vector>

#if __has_include("soc_build_info.h")
#include "soc_build_info.h"
#endif
#ifndef SOC_COMMIT
#define SOC_COMMIT "unknown"
#endif
#ifndef SV_RISCV_COMMIT
#define SV_RISCV_COMMIT "unknown"
#endif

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
constexpr auto profile_interval = std::chrono::seconds(5);
using Line = std::array<uint32_t, 4>;

struct Clocks {
    uint64_t core_at = core_half, periph_at = periph_half, ddr_at = ddr_half, now = 0;
    uint64_t core = 0, periph = 0;
};

// Counter order matches soc_profile.svh.
constexpr const char* counter_names[] = {
    "D_ALU", "D_BRANCH", "D_SYSTEM", "D_LSU", "D_MD",
    "S_FRONTEND", "S_HW_IRQ", "S_ROB_FULL", "S_CONTROL", "S_SPEC_BLOCK", "S_FREE_LIST", "S_IQ_FULL",
    "S_ORDERED_SLOT", "S_SYSTEM_DRAIN", "S_OTHER",
    "O_LANE", "O_SPEC", "O_UNIT_BUSY", "O_MEM_QUEUE", "O_OPERANDS",
    "U_LSU_BUSY", "U_MD_BUSY", "U_ALU_ISSUE",
    "F_FLUSH", "F_REFILL", "F_STEADY", "F_FETCH_REQ", "F_FETCH_ACK", "F_BRANCH", "F_BRANCH_MISS"
};
constexpr size_t counter_count = std::size(counter_names);
constexpr const char* extra_names[] = {
    "L1D_RD_HIT", "L1D_RD_MISS", "L1D_WR_HIT", "L1D_WR_MISS", "L1D_VICTIM_WB", "L1D_FILLS",
    "L1D_FILL_CYCLES", "L1D_VICTIM_CYCLES", "L1D_CLEAN_WB", "L1D_CLEAN_CYCLES", "L1D_CLEAN_STALL",
    "L1I_HIT", "L1I_MISS", "L1I_FILLS", "L1I_FILL_CYCLES",
    "ARB_CPU_REQ", "ARB_CPU_BUSY", "ARB_DISPLAY_BUSY", "ARB_CPU_BLOCK_DISPLAY", "ARB_CPU_BLOCK_DDR",
    "H_RETIRE", "H_FRONTEND", "H_MISPREDICT", "H_FLUSH", "H_MEM_BUS", "H_MEM_WALK", "H_MEM_LSU",
    "H_MEM_ISSUE", "H_DIV", "H_MUL", "H_ALU", "H_CTL", "H_OTHER",
    "MQ_BLOCK_SERIAL_BUS", "MQ_BLOCK_SERIAL_START", "MQ_FULL_WAIT_ROB",
    "B_COND", "B_JAL", "B_INDIRECT", "B_RETURN", "B_MISS_COND", "B_MISS_JAL", "B_MISS_INDIRECT",
    "B_MISS_RETURN", "B_MISPRED_FLUSH", "B_REFILL_CYCLES",
    "BUS_DATA_ABORT", "BUS_FETCH_ABORT", "MARKERS",
    "H_MEM_ISSUE_PRE", "H_MEM_ISSUE_START", "H_MEM_ISSUE_SB_ORDER", "H_MEM_ISSUE_DRAIN",
    "H_MEM_ISSUE_SB_FULL", "H_MEM_ISSUE_COMPLETE", "H_MEM_ISSUE_OTHER",
    "SB_ACCEPT", "SB_DRAINS", "SB_DRAIN_CYCLES", "SB_FULL_CYCLES", "MEM_FORWARD",
    "SB_OCC_0", "SB_OCC_1", "SB_OCC_2", "SB_OCC_3", "SB_OCC_4_PLUS",
    "MQ_OCC_0", "MQ_OCC_1", "MQ_OCC_2", "MQ_OCC_3", "MQ_OCC_4_PLUS",
    "L2_I_HIT", "L2_I_MISS", "L2_D_RD_HIT", "L2_D_RD_MISS", "L2_D_WR_HIT", "L2_D_WR_MISS",
    "L2_VICTIM_WB", "L2_FILL_CYCLES", "L2_WB_CYCLES",
    "L1D_STALL", "L1I_STALL", "DBUS_OUT_0", "DBUS_OUT_1", "DBUS_OUT_2", "DBUS_OUT_3_PLUS",
    "H_MEM_ISSUE_EARLY"
};
constexpr size_t extra_count = std::size(extra_names);
constexpr size_t ready_at = 2 + counter_count, backlog_at = ready_at + 4, extra_at = backlog_at + 1;
// Latency blocks: {count, cycles, 9 buckets}; data blocks are indexed by class * 4 + region.
constexpr size_t lat_block = 11, mem_at = extra_at + extra_count, fetch_at = mem_at + 16 * lat_block;
constexpr size_t l1d_line_at = fetch_at + lat_block, ddr_line_at = l1d_line_at + lat_block;
constexpr size_t life_load_at = ddr_line_at + lat_block, life_store_at = life_load_at + lat_block;
constexpr const char* mem_classes[] = {"load", "store", "amo", "ptw"};
constexpr const char* mem_regions[] = {"ddr", "rom", "framebuffer", "mmio"};
constexpr const char* lat_buckets = "[\"1\", \"2\", \"3-4\", \"5-8\", \"9-16\", \"17-32\", "
                                    "\"33-64\", \"65-128\", \"129+\"]";
using ProfileStats = std::array<uint64_t, life_store_at + lat_block>;
static_assert(std::remove_reference_t<decltype(std::declval<Vtop>().sim_profile)>{}.size() ==
              ProfileStats{}.size());

size_t extra_index(const std::string& name) {
    for (size_t i = 0; i < extra_count; ++i)
        if (name == extra_names[i]) return extra_at + i;
    throw std::logic_error("Unknown profile counter: " + name);
}

double ratio(uint64_t num, uint64_t den) { return den ? static_cast<double>(num) / den : 0.0; }

template <typename Stats>
void write_latency(std::ostream& out, const Stats& stats, size_t at) {
    out << "{\"count\": " << stats[at] << ", \"cycles\": " << stats[at + 1]
        << ", \"avg\": " << ratio(stats[at + 1], stats[at]) << ", \"hist\": [";
    for (size_t i = 0; i < 9; ++i) out << (i ? ", " : "") << stats[at + 2 + i];
    out << "]}";
}

template <typename Stats>
void write_stats(std::ostream& out, const Stats& stats, const std::string& indent) {
    const auto cycles = stats[0], instret = stats[1];
    auto at = [&](const char* name) { return stats[extra_index(name)]; };
    out << indent << "\"cycles\": " << cycles << ",\n" << indent << "\"instret\": " << instret
        << ",\n" << indent << "\"ipc\": " << ratio(instret, cycles)
        << ",\n" << indent << "\"counters\": {\n";
    for (size_t i = 0; i < counter_count; ++i)
        out << indent << "  \"" << counter_names[i] << "\": " << stats[2 + i] << ",\n";
    out << indent << "  \"iq_backlog\": " << stats[backlog_at];
    for (size_t i = 0; i < extra_count; ++i)
        out << ",\n" << indent << "  \"" << extra_names[i] << "\": " << stats[extra_at + i];
    out << "\n" << indent << "},\n" << indent << "\"hist\": {\n" << indent << "  \"ready_hist\": [";
    for (size_t i = 0; i < 4; ++i)
        out << (i ? ", " : "") << stats[ready_at + i];
    out << "]\n" << indent << "},\n" << indent << "\"mem\": {";
    // Class/region pairs with no requests are omitted.
    const char* separator = "\n";
    for (size_t c = 0; c < 4; ++c) {
        bool any = false;
        for (size_t r = 0; r < 4; ++r) any |= stats[mem_at + (c * 4 + r) * lat_block] != 0;
        if (!any) continue;
        out << separator << indent << "  \"" << mem_classes[c] << "\": {";
        const char* inner = "\n";
        for (size_t r = 0; r < 4; ++r) {
            const size_t block = mem_at + (c * 4 + r) * lat_block;
            if (!stats[block]) continue;
            out << inner << indent << "    \"" << mem_regions[r] << "\": ";
            write_latency(out, stats, block);
            inner = ",\n";
        }
        out << "\n" << indent << "  }";
        separator = ",\n";
    }
    out << (*separator == ',' ? "\n" + indent : std::string()) << "},\n" << indent << "\"fetch\": ";
    write_latency(out, stats, fetch_at);
    out << ",\n" << indent << "\"l1d_line\": ";
    write_latency(out, stats, l1d_line_at);
    out << ",\n" << indent << "\"ddr_line\": ";
    write_latency(out, stats, ddr_line_at);
    out << ",\n" << indent << "\"lsu_life\": {\"load\": ";
    write_latency(out, stats, life_load_at);
    out << ", \"store\": ";
    write_latency(out, stats, life_store_at);
    out << "}";
    const auto l1d_hits = at("L1D_RD_HIT") + at("L1D_WR_HIT");
    const auto l1d_misses = at("L1D_RD_MISS") + at("L1D_WR_MISS");
    const auto l1i_hits = at("L1I_HIT"), l1i_misses = at("L1I_MISS");
    const auto l2_hits = at("L2_I_HIT") + at("L2_D_RD_HIT") + at("L2_D_WR_HIT");
    const auto l2_misses = at("L2_I_MISS") + at("L2_D_RD_MISS") + at("L2_D_WR_MISS");
    const auto mispredicts = at("B_MISPRED_FLUSH");
    uint64_t sb_occupancy = 0, sb_samples = 0, mq_occupancy = 0, mq_samples = 0;
    for (uint64_t i = 0; i < 5; ++i) {
        sb_occupancy += i * stats[extra_index("SB_OCC_0") + i];
        sb_samples += stats[extra_index("SB_OCC_0") + i];
        mq_occupancy += i * stats[extra_index("MQ_OCC_0") + i];
        mq_samples += stats[extra_index("MQ_OCC_0") + i];
    }
    uint64_t dbus_outstanding = 0, dbus_samples = 0;
    for (uint64_t i = 0; i < 4; ++i) {
        dbus_outstanding += i * stats[extra_index("DBUS_OUT_0") + i];
        dbus_samples += stats[extra_index("DBUS_OUT_0") + i];
    }
    out << ",\n" << indent << "\"derived\": {\n"
        << indent << "  \"l1d_hit_rate\": " << ratio(l1d_hits, l1d_hits + l1d_misses) << ",\n"
        << indent << "  \"l1d_avg_fill_cycles\": " << ratio(at("L1D_FILL_CYCLES"), at("L1D_FILLS")) << ",\n"
        << indent << "  \"l1d_stall_cycles\": " << at("L1D_STALL") << ",\n"
        << indent << "  \"l1i_hit_rate\": " << ratio(l1i_hits, l1i_hits + l1i_misses) << ",\n"
        << indent << "  \"l1i_avg_fill_cycles\": " << ratio(at("L1I_FILL_CYCLES"), at("L1I_FILLS")) << ",\n"
        << indent << "  \"l1i_stall_cycles\": " << at("L1I_STALL") << ",\n"
        << indent << "  \"dbus_avg_outstanding\": " << ratio(dbus_outstanding, dbus_samples) << ",\n"
        << indent << "  \"l2_hit_rate\": " << ratio(l2_hits, l2_hits + l2_misses) << ",\n"
        << indent << "  \"sb_avg_occupancy\": " << ratio(sb_occupancy, sb_samples) << ",\n"
        << indent << "  \"mq_avg_occupancy\": " << ratio(mq_occupancy, mq_samples) << ",\n"
        << indent << "  \"mispredicts\": " << mispredicts << ",\n"
        << indent << "  \"avg_refill_cycles_per_mispredict\": " << ratio(at("B_REFILL_CYCLES"), mispredicts)
        << "\n" << indent << "}";
}

void write_uart_text(std::ostream& out, const std::string& text) {
    constexpr char hex[] = "0123456789abcdef";
    out << '"';
    for (unsigned char ch : text) {
        if (ch == '"' || ch == '\\') out << '\\' << ch;
        else if (ch < 0x20 || ch >= 0x7f) out << "\\u00" << hex[ch >> 4] << hex[ch & 15];
        else out << ch;
    }
    out << '"';
}

// Codes match sw/ports/doom/profile_marker.h.
const char* marker_name(unsigned code) {
    static constexpr const char* names[] = {
        nullptr, "display_start", "render_end", "copy_start", "copy_end", "fb_submitted",
        "fb_wait_done", "r_init_data_enter", "r_init_data_exit", "r_init_textures_enter",
        "r_init_textures_exit", "r_init_flats_enter", "r_init_flats_exit",
        "r_init_sprite_lumps_enter", "r_init_sprite_lumps_exit"
    };
    return code < std::size(names) ? names[code] : nullptr;
}
constexpr unsigned fb_wait_done_marker = 6;

class ProfileSections {
    enum class Trigger { newline, frame, marker };
    struct Section {
        Trigger trigger;
        uint64_t start_cycle, end_cycle, frame;
        unsigned marker;
        std::string text;
        ProfileStats stats;
        uint32_t gametic = no_gametic;
        uint64_t panel_hash = 0;
    };
    static constexpr uint32_t no_gametic = 0xffffffff;
    ProfileStats previous{};
    std::vector<Section> sections;
    std::string line;
    uint64_t frames = 0;

    Section& close(const Vtop& top, Trigger trigger, uint64_t frame, unsigned marker, std::string text) {
        const auto& totals = top.sim_profile;
        Section section{trigger, previous[0], totals[0], frame, marker, std::move(text), {}};
        for (size_t i = 0; i < previous.size(); ++i) {
            section.stats[i] = totals[i] - previous[i];
            previous[i] = totals[i];
        }
        sections.push_back(std::move(section));
        return sections.back();
    }

public:
    const std::string& pending_text() const { return line; }

    void uart_byte(const Vtop& top, int byte) {
        if (byte == EOF) return;
        if (byte == '\n') {
            if (!line.empty() && line.back() == '\r') line.pop_back();
            close(top, Trigger::newline, 0, 0, std::move(line));
            line.clear();
        } else line += static_cast<char>(byte);
    }

    // The firmware reports the frame's gametic just before submitting it.
    void frame_start(const Vtop& top) {
        close(top, Trigger::frame, ++frames, 0, {}).gametic = top.sim_gametic;
    }

    // The section ends at the marker; text holds the UART line still being printed.
    // Unrecognized codes do not close a section. fb_wait_done also records a hash
    // of the panel image, which the completed transfer has just updated.
    void marker(const Vtop& top, unsigned code, const Ili9486Panel& panel) {
        if (!marker_name(code)) return;
        Section& section = close(top, Trigger::marker, 0, code, line);
        if (code == fb_wait_done_marker) section.panel_hash = panel.image_hash();
    }

    void write(std::ostream& out) const {
        out << '[';
        const char* separator = "\n";
        for (const auto& section : sections) {
            static constexpr const char* triggers[] = {"newline", "frame", "marker"};
            out << separator << "    {\n      \"trigger\": \""
                << triggers[static_cast<int>(section.trigger)]
                << "\",\n      \"start_cycle\": " << section.start_cycle
                << ",\n      \"end_cycle\": " << section.end_cycle << ",\n";
            if (section.trigger == Trigger::frame) {
                out << "      \"frame\": " << section.frame;
                if (section.gametic != no_gametic) out << ",\n      \"gametic\": " << section.gametic;
            } else if (section.trigger == Trigger::marker) {
                out << "      \"marker\": \"" << marker_name(section.marker) << '"';
                if (section.marker == fb_wait_done_marker) {
                    char hash[17];
                    std::snprintf(hash, sizeof(hash), "%016llx",
                                  static_cast<unsigned long long>(section.panel_hash));
                    out << ",\n      \"panel_hash\": \"" << hash << '"';
                }
                if (!section.text.empty()) {
                    out << ",\n      \"uart_pending\": ";
                    write_uart_text(out, section.text);
                }
            } else {
                out << "      \"text\": ";
                write_uart_text(out, section.text);
            }
            out << ",\n";
            write_stats(out, section.stats, "      ");
            out << "\n    }";
            separator = ",\n";
        }
        if (!sections.empty()) out << "\n  ";
        out << ']';
    }
};

struct RunStatus {
    std::string stop_reason = "running", error;
};

// Every pc_sample_interval profiled core cycles, record the PC of the next
// instruction to retire (the ROB head while it stalls). util/profile_pcs.py maps
// the samples to functions.
constexpr uint64_t pc_sample_interval = 256;
constexpr size_t pc_sample_top = 512;
class PcSamples {
    std::unordered_map<uint32_t, uint64_t> counts;
    uint64_t total = 0;

public:
    void sample(uint32_t pc) {
        ++counts[pc];
        ++total;
    }

    void write(std::ostream& out) const {
        std::vector<std::pair<uint32_t, uint64_t>> top(counts.begin(), counts.end());
        const size_t keep = std::min(top.size(), pc_sample_top);
        std::partial_sort(top.begin(), top.begin() + keep, top.end(),
                          [](const auto& a, const auto& b) { return a.second > b.second; });
        out << "  \"pc_samples\": {\"interval\": " << pc_sample_interval << ", \"total\": " << total
            << ", \"distinct\": " << counts.size() << ", \"top\": [";
        for (size_t i = 0; i < keep; ++i) {
            char pc[16];
            std::snprintf(pc, sizeof(pc), "0x%08x", static_cast<unsigned>(top[i].first));
            out << (i ? ", " : "") << (i % 8 ? "" : "\n    ") << "[\"" << pc << "\", " << top[i].second << ']';
        }
        out << (keep ? "\n  " : "") << "]},\n";
    }
};

void write_meta(std::ostream& out, const Vtop& top) {
    static constexpr const char* params[] = {
        "RAM_BYTES", "FETCH_LINES", "ALU_UNITS", "PREDICT_BRANCHES", "BUS_TIMEOUT",
        "ROB_DEPTH", "IQ_DEPTH", "MEM_DEPTH", "STORE_BUFFER_BASE", "STORE_BUFFER_BYTES",
        "STORE_BUFFER_DEPTH", "CACHE_BASE", "CACHE_BYTES", "L1I_LINES", "L1D_LINES"
    };
    static_assert(std::size(params) ==
                  std::remove_reference_t<decltype(std::declval<Vtop>().sim_params)>{}.size());
    out << "  \"meta\": {\n    \"soc_commit\": \"" SOC_COMMIT "\",\n"
        << "    \"sv_riscv_commit\": \"" SV_RISCV_COMMIT "\",\n"
        << "    \"clock_period_ps\": {\"core\": " << 2 * core_half << ", \"periph\": "
        << 2 * periph_half << ", \"ddr\": " << 2 * ddr_half << "},\n    \"core\": {";
    for (size_t i = 0; i < std::size(params); ++i)
        out << (i ? ", " : "") << '"' << params[i] << "\": " << top.sim_params[i];
    out << "}\n  },\n";
}

void write_profile(const std::string& path, const Vtop& top, const ProfileSections& sections,
                   const PcSamples& pcs, const RunStatus& status) {
    // Publish only complete snapshots so an interrupted run leaves valid JSON.
    const std::string pending = path + ".tmp";
    std::ofstream out(pending);
    if (!out) throw std::runtime_error("Cannot open profile snapshot: " + pending);
    char pc[64];
    std::snprintf(pc, sizeof(pc), "\"0x%08x\", \"next_pc\": \"0x%08x\"",
                  static_cast<unsigned>(top.sim_last_pc), static_cast<unsigned>(top.sim_next_pc));
    out << "{\n";
    write_meta(out, top);
    out << "  \"stop_reason\": \"" << status.stop_reason << "\",\n";
    if (!status.error.empty()) {
        out << "  \"error\": ";
        write_uart_text(out, status.error);
        out << ",\n";
    }
    out << "  \"final_pc\": " << pc << ",\n  \"uart_pending\": ";
    write_uart_text(out, sections.pending_text());
    out << ",\n";
    write_stats(out, top.sim_profile, "  ");
    out << ",\n";
    pcs.write(out);
    out << "  \"sections\": ";
    sections.write(out);
    out << "\n}\n";
    out.close();
    if (!out) {
        std::remove(pending.c_str());
        throw std::runtime_error("Cannot write profile snapshot: " + pending);
    }
#ifdef _WIN32
    // A reader that has the old snapshot open (without FILE_SHARE_DELETE)
    // blocks the replace briefly; retry for up to about five seconds.
    bool published = false;
    for (int attempt = 0; attempt < 100 && !published; ++attempt) {
        published = MoveFileExA(pending.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING) != 0;
        if (!published) std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }
#else
    const bool published = std::rename(pending.c_str(), path.c_str()) == 0;
#endif
    if (!published) {
        std::remove(pending.c_str());
        throw std::runtime_error("Cannot publish profile snapshot: " + path);
    }
}

std::atomic<bool> stop_requested{false};
extern "C" void request_stop(int) { stop_requested = true; }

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

    int after_rising(const Vtop& top, uint64_t cycle) {
        if (!tx_active) {
            if (top.GPIO_0_05 || !top.sim_uart_divisor) return EOF;
            tx_period = top.sim_uart_divisor;
            tx_sample = cycle + tx_period / 2;
            tx_lcr = top.sim_uart_lcr;
            tx_bit = tx_data = 0;
            tx_active = true;
            return EOF;
        }
        if (cycle != tx_sample) return EOF;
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
            return tx_data;
        } else tx_sample += tx_period;
        return EOF;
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
        std::string ddr_image, sd_image, save_state, restore_state, profile_path;
        bool custom_boot = false, display = false;
        for (int i = 1; i < argc; ++i) {
            const std::string arg(argv[i]);
            if (arg == "--help") {
                std::puts("Usage: soc_sim [--sd-image <card.img> | --ddr <image.bin>] [+boot=<on-chip.bin>] [--cycles <N>] [--display] [--profile <json>]");
                std::puts("Launcher options: [--save-boot-state <file> | --restore-boot-state <file>]");
                return 0;
            }
            if (arg == "--display")
                display = true;
            else if ((arg == "--ddr" || arg == "--sd-image") && i + 1 < argc && argv[i + 1][0] != '\0')
                (arg == "--ddr" ? ddr_image : sd_image) = argv[++i];
            else if (arg == "--profile" && i + 1 < argc && argv[i + 1][0] != '\0')
                profile_path = argv[++i];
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
        ProfileSections sections;
        PcSamples pcs;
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
            const int byte = uart.after_rising(top, clocks.periph);
            if (top.sim_profile_enable) sections.uart_byte(top, byte);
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
            top.sim_profile_enable = !profile_path.empty() && save_state.empty();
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
        top.sim_profile_enable = !profile_path.empty() && save_state.empty();
        auto next_profile = std::chrono::steady_clock::now();
        const uint64_t start_core = clocks.core;
        RunStatus status;
        std::signal(SIGINT, request_stop);
        std::signal(SIGTERM, request_stop);
        try {
        while (true) {
            if (context.gotFinish()) {
                status.stop_reason = "normal_exit";
                break;
            }
            if (limit && clocks.core - start_core >= limit) {
                status.stop_reason = "timeout";
                break;
            }
            if (stop_requested) {
                status.stop_reason = "user_stop";
                break;
            }
            const uint64_t next = std::min({clocks.core_at, clocks.periph_at, clocks.ddr_at});
            context.timeInc(next - clocks.now);
            clocks.now = next;
            const bool core_rise = next == clocks.core_at && !top.FPGA_CLK1_50;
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
            if (core_rise && top.sim_profile_enable) {
                if (top.sim_frame_start) sections.frame_start(top);
                if (top.sim_marker) sections.marker(top, top.sim_marker, *panel);
                if (clocks.core % pc_sample_interval == 0) pcs.sample(top.sim_next_pc);
            }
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
                    top.sim_profile_enable = !profile_path.empty();
                }
                finish_periph_edge();
                if (top.sim_profile_enable && !(clocks.periph & 0x1fff)) {
                    const auto now = std::chrono::steady_clock::now();
                    if (now >= next_profile) {
                        // A missed periodic snapshot is not fatal; the next one replaces it.
                        try {
                            write_profile(profile_path, top, sections, pcs, status);
                        } catch (const std::exception& error) {
                            std::fprintf(stderr, "soc_sim: warning: %s\n", error.what());
                        }
                        next_profile = now + profile_interval;
                    }
                }
                if (window && !(clocks.periph & 0x1fff)) {
                    if (!window->is_open()) {
                        status.stop_reason = "user_stop";
                        break;
                    }
                    refresh_window(false);
                }
            }
        }
        } catch (const std::exception& error) {
            // Keep the counters from a run that died for diagnosis.
            if (!profile_path.empty() && top.sim_profile_enable) {
                status.stop_reason = "error";
                status.error = error.what();
                try {
                    write_profile(profile_path, top, sections, pcs, status);
                    std::fprintf(stderr, "Core profile saved to %s\n", profile_path.c_str());
                } catch (const std::exception&) {}
            }
            throw;
        }
        top.final();
        if (!profile_path.empty()) {
            write_profile(profile_path, top, sections, pcs, status);
            std::fprintf(stderr, "Core profile saved to %s\n", profile_path.c_str());
        }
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
