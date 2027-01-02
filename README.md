# RISC-V SoC on the DE10-Nano FPGA

This project implements a 32-bit RISC-V system-on-chip on the DE10-Nano FPGA. An RV32IMAC core with Sv32 virtual memory and M/S/U privilege modes uses Wishbone to access on-chip memory, cached DDR3, and peripherals: a 16550-compatible UART console, 640x480 HDMI output, the onboard microSD card in native 4-bit mode, and GPIO. The HPS loads the FPGA image from microSD, then hands the card and USB-UART console to the SoC. Linux support includes native SD, HDMI DRM/KMS, and an external W5500 Ethernet module on GPIO; the onboard RJ45 is not wired to the RISC-V. Linux has not yet been boot-tested on the physical board.

Next goals: test Linux on the board, establish network access, and build a persistent root filesystem. See the [Linux roadmap](docs/linux-roadmap.md).

**Start here:** [Run Doom on the board](#run-doom-on-the-board) with an existing Terasic card. For hardware diagnostics or a card that doesn't boot, see [Board bring-up](#board-bring-up).

![Life](docs/life.gif)

## Contents

1. [Performance and design history](#performance-and-design-history)
2. [SoC architecture](#soc-architecture)
3. [Programming the SoC](#programming-the-soc) and [board bring-up](#board-bring-up)
4. [Large programs](#large-programs)
5. [Small custom programs](#small-custom-programs)

## Performance and design history

| Design | CoreMark performance / validation (guest iter/s) | CoreMark/MHz | Board core clock | Quartus core Fmax | Estimated CoreMark at Fmax |
| --- | --- | ---: | ---: | ---: | ---: |
| Sv32 baseline: RV32IMAC, 8 KiB each L1I/L1D, 256 KiB unified L2, DDR3 | 42.237 (1 iteration), 42.321 (3); validation 42.252 (1) | 0.622 | 68 MHz | 74.93 MHz | 46.63 |
| Out-of-order ALU issue and native line fetch: ROB renaming, TAGE prediction, 16-byte L1I fetch, same caches | 60.021 (1 iteration), 60.173 (3); validation 59.792 (1) | 0.885 | 55 MHz | 59.16 MHz | 52.35 |
| Timing pass: registered fetch/predictor controls and shorter issue/writeback paths | 59.789 (1 iteration), 59.931 (3); validation 59.599 (1) | 0.881 | 75 MHz | 75.79 MHz | 66.80 |

CoreMark/MHz divides the three-iteration performance rate by the simulator's
68 MHz core clock. Estimated CoreMark at Fmax scales that rate per MHz
(before rounding) by the Quartus core Fmax, not the configured board clock.
It assumes the same throughput per core cycle. All runs matched reference
CRCs but were shorter than the 10-second minimum, so the results are
preliminary, not reportable scores or measurements from the board.

### Quartus results

| Design | Core clock | Worst-corner core Fmax | Worst setup slack | Worst hold slack | ALMs | Registers | M10K blocks | DSP blocks |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Sv32 baseline | 68 MHz | 74.93 MHz | 1.359 ns (core clock) | 0.070 ns (JTAG) | 12,077 / 41,910 (29%) | 19,051 | 383 / 553 (69%) | 6 / 112 (5%) |
| Out-of-order ALU issue and native line fetch | 55 MHz | 59.16 MHz | 1.278 ns (core clock) | 0.076 ns (HPS DDR3 write clock) | 22,407 / 41,910 (53%) | 30,101 | 396 / 553 (72%) | 6 / 112 (5%) |
| Timing pass | 75 MHz | 75.79 MHz | 0.139 ns | 0.076 ns | 23,300 / 41,910 (56%) | 32,810 | 384 / 553 (69%) | 6 / 112 (5%) |
| In-core pipelined L1 caches, HDMI and native SD | 65 MHz | 67.56 MHz | 0.583 ns (core clock) | 0.134 ns (core clock) | 22,844 / 41,910 (55%) | 29,273 | 405 / 553 (73%) | 5 / 112 (4%) |
| SD-only boot with the serial console on LoanIO | 65 MHz | 67.71 MHz | 0.587 ns (core clock) | 0.076 ns (HPS DDR3 write clock) | 22,925 / 41,910 (55%) | 29,491 | 405 / 553 (73%) | 5 / 112 (4%) |

Fmax is the core clock's worst-corner (slow 1100 mV, 100 C) value; slacks are
the worst over all corners and constrained clocks. The timing report's extra
HPS SDRAM `HPS_DDR3_DQ` path listings show negative slack in every build; they
come from the hard memory interface's own report scripts and are not part of
the constrained-clock summary above.

### Design history

1. **Sv32 baseline.** RV32IMAC with Sv32 virtual memory and M/S/U modes,
   8 KiB L1I and L1D caches in the SoC's `cache_hier`, and a 256 KiB unified L2
   in front of the HPS DDR3 port.
2. **Out-of-order ALU issue and native line fetch.** The core gained
   reorder-buffer renaming, out-of-order ALU issue, TAGE branch prediction and
   16-byte instruction-line fetch from L1I. CoreMark/MHz rose by about 42%,
   but Fmax fell to 59 MHz.
3. **Timing pass.** Registered fetch and predictor controls and shorter
   issue/writeback paths brought the core clock to 75 MHz at the same
   CoreMark/MHz.
4. **In-core pipelined L1 caches (current).** L1I and L1D moved into the
   sv-riscv core. They are pipelined, so hits return one per cycle and
   cacheable DDR3 loads can issue before they reach the reorder-buffer head.
   A post-commit store buffer covers the DDR3 window, and `FENCE.I` is handled
   inside the core. The SoC keeps the L2, DDR3 path and cache maintenance
   sequencing. Its worst-corner Fmax is about 68 MHz (the store-buffer
   forwarding path into the on-chip RAM is the limit), so the board runs it at
   65 MHz, with 0.583 ns of setup slack. CoreMark has not been re-measured for
   it.

The simulator's [profiler](#profiling) records per-cycle stall causes, cache
and bus statistics for each design, and is used to choose the next change.

## SoC architecture

The board top, `hw/boards/de10nano/rtl/top.sv`, instantiates the CPU wrapper,
two address decoders, the memories and the peripherals. The CPU has separate
instruction and data Wishbone ports for uncached accesses, plus two 128-bit
line ports from its L1 caches to the SoC's L2:

```text
 sv-riscv core (de10_cpu.sv)
   L1I 8 KiB, L1D 8 KiB, store buffer
     |  line ports (128-bit)              | uncached Wishbone (inst, data)
     v                                    v
 cache_hier: L2 256 KiB           mmc_wb decoders (inst: execute-only)
     |                              |-- boot RAM 64 KiB (mem.sv)
 ddr3_line_arb <-- HDMI scanout     |-- CLINT, PLIC, RERI (soc_sys.sv)
     |                              |-- LED, keys, DEBUG RAM, DDR3CNTL
 ddr3.sv (100 MHz Avalon)           |-- HDMI display (hdmi_display.sv)
     |                              '-- wb_cdc --> UART, SD card (50 MHz)
 HPS SDRAM controller (DDR3)
```

Each block below names its source. Register-level details are in
[Programming the SoC](#programming-the-soc).

### CPU

The DE10-Nano uses the [sv-riscv](https://github.com/jotingen/sv-riscv) RV32IMAC core over separate instruction and data Wishbone ports. The core renames onto a reorder buffer with out-of-order ALU issue and TAGE branch prediction, and the board enables its native 16-byte instruction-line fetch from L1I. Initialize dependencies with `git submodule update --init --recursive`.

The wrapper `hw/boards/de10nano/rtl/de10_cpu.sv` sets the core parameters:
the cacheable window (`CACHE_BASE`/`CACHE_BYTES` = DDR3), 512-line L1I and
L1D, the store-buffer window and depth, and line fetch. See the
[sv-riscv README](third_party/sv-riscv/README.md) for the pipeline, caches,
MMU, privilege modes and verification of the core itself.

### Boot RAM, bus and address decode

The 64 KiB boot RAM (`hw/rtl/mem/mem.sv`, Altera `ram_mem`) is at address 0
and is initialized at build time from `build/sw/boot-rom.32.mif`.

The CPU starts at `0x200`. The firmware linker scripts place code there, and the build emits word-addressed `.32.mif` images that initialize FPGA RAM in simulation.

Two `mmc_wb` decoders (`hw/rtl/soc/mmc_wb.sv`) route the core's uncached
instruction and data ports to the devices in the [memory map](#memory-map).
The instruction decoder is built with `EXEC_ONLY`, so fetches from device
space fault. `hw/rtl/soc/wishbone_pkg.sv` defines the request and response
structs. `hw/rtl/mem/debug.sv` is a small dual-port RAM that the early
on-chip tests use as a scratchpad for results.

### Caches and DDR3

DDR3 is reached through the HPS SDRAM controller's FPGA-to-SDRAM Avalon-MM port, behind a cache hierarchy and clock-crossing FIFOs. Requests follow the Avalon `waitrequest` handshake: each read or write is issued once and held until accepted, and reads complete on `readdatavalid`. Writing 1 to `DDR3CNTL` (`0xC500_0000`) writes back the caches and invalidates the L1s; the write is acknowledged once DDR3 is up to date, so code written through the data bus can then be fetched.

The caches use M10K block RAM and 16-byte lines. The L1s are part of the sv-riscv core (`riscv_cache`, enabled with `CACHE_BASE`, `CACHE_BYTES`, `L1I_LINES` and `L1D_LINES` in `de10_cpu.sv`) and cover DDR3 at `0x10000000`-`0x2EFFFFFF`. The L2 is in `hw/rtl/mem/cache/`:

| Cache | Size | Organization |
| -- | -- | -- |
| L1I | 8 KB | in-core, direct-mapped, read-only, pipelined |
| L1D | 8 KB | in-core, direct-mapped, write-back, write-allocate, byte writes, pipelined |
| L2 | 256 KB | unified, 4-way, pseudo-LRU, write-back |

The core's L1 line ports go to `cache_hier`, which holds the L2, sequences flushes and cleans (core L1s first, then the L2), and connects the L2 to `ddr3.sv`, which only converts line reads and writes into Avalon requests in the 100 MHz memory clock domain. The L2 is 16 times the combined L1 size, in the usual 8–16x range. See [Performance](#performance-and-design-history) for per-design CoreMark, resource and timing results.

Load latency in core cycles, from the cycle the CPU presents the request to the cycle its Ack is visible. The L1 rows are from the Doom profile's latency histograms; the rest are read from the state machines:

| Case | Cycles | At 65 MHz (prior fit) |
| -- | -- | -- |
| L1 hit | 3 | 46 ns |
| L1 miss, L2 hit | 5–8 | 77–123 ns |
| L1 miss with a dirty L1D victim, L2 hit | 9–16 | 138–246 ns |
| L2 miss (estimate: DDR3 clock crossing both ways plus the HPS controller's read latency) | 22–32 | 338–492 ns |
| L2 miss with a dirty L2 victim | add 4–6 | add 62–92 ns |
| UART or SD card register read through `wb_cdc` | 8–11 | 123–169 ns |
| UART or SD card register write (posted) | 2 | 31 ns |

The L1s are pipelined: they accept a new request every cycle while requests hit, return responses in order, and keep accepting requests behind a miss. The `dv/ddr3` random-traffic tests, which use a small simulated DDR3 latency, average 3.0 to 5.9 cycles per access because their random addresses miss far more often than real code. In simulation each DDR3 miss takes about 300 core cycles, because the DDR3 model is slow; this only affects simulation time.

### Clocks and reset

| Clock | Source | Frequency | Logic |
| -- | -- | -- | -- |
| `clk` | `core_pll` from `FPGA_CLK1_50` | 59 MHz (`CORE_CLK_FREQ`) | CPU, caches, on-chip RAM, bus, CLINT, PLIC, LEDs, keys |
| `periph_clk` | `FPGA_CLK2_50` | 50 MHz | UART, SD host, HDMI pixel clock (25 MHz enable), `mtime` timebase |
| `DDR3_CLK` | Qsys PLL from `FPGA_CLK1_50` | 100 MHz | DDR3 Avalon port |

The UART and SD card buses cross into `periph_clk` through `wb_cdc` bridges (`hw/rtl/prim/`), so peripheral baud rates and SD clocks do not change with the core clock. Writes through a bridge are posted: they are acknowledged the cycle after they are accepted, and an Err from the peripheral is dropped. Reads wait for the peripheral, about 8 to 11 core cycles, with one read in flight. Peripheral error events, the UART interrupt and the `mtime` tick cross through synchronizers. `mtime` keeps counting at exactly 50 MHz, which requires the core clock to be at least 50 MHz. The three clock groups are declared asynchronous in `DE10Nano.sdc`.

`KEY[0]` or loss of PLL lock asserts reset in both domains at once. Reset is released once the PLL has been locked for 1024 cycles of `periph_clk`: the peripheral domain comes out of reset 3 cycles later and the core domain after a further 6 core cycles, so the bridges are ready before the CPU fetches its first instruction.

Simulation drives the core at 66.7 MHz and the peripheral clock at 50 MHz with an unrelated phase. Define `CORE_CLK_HPERIOD` (half-period in 0.5 ns units; default 15) to run the SoC tests at another core speed.

### UART

The UART is a 16550A-compatible register model (`hw/rtl/periph/uart/uart.sv`), so it works with the standard `ns16550a` drivers in U-Boot and Linux and with `earlycon=uart8250,mmio32,0xc3040000`. Registers are 8 bits wide on a 4-byte stride (`reg-shift = <2>`, `reg-io-width = <4>`): RBR/THR/DLL `0x00`, IER/DLM `0x04`, IIR/FCR `0x08`, LCR `0x0C`, MCR `0x10`, LSR `0x14`, MSR `0x18`, SCR `0x1C`. Offsets from `0x20` return a bus error.

- 16-byte transmit and receive FIFOs with FCR resets and receive trigger levels 1, 4, 8 and 14, receive timeout, and per-character parity, framing and break flags.
- 5 to 8 data bits, none/even/odd/stick parity, 1 or 2 stop bits, and break transmission.
- IIR interrupt priorities (line status, received data, timeout, THR empty, modem status); the interrupt is PLIC source 1.
- MCR loopback, MSR with CTS (DSR and DCD read as asserted). Transmit waits for CTS; RTS is deasserted while the receive FIFO is full. A write to a full THR stalls the bus until there is room.

One bit lasts `divisor` 50 MHz cycles rather than the 16550's `16 * divisor`, so describe the reference clock as 800 MHz (`clock-frequency = <800000000>`): 115200 baud uses divisor 434. A divisor of 0 stops the receiver and transmitter.

The 16550 drives the board's USB-UART: the FT232R behind the mini-USB port next to Ethernet (`UART` on the silkscreen; a COM port at 115200 8N1 by default), the same port the ARM console uses. Its RX/TX pads belong to HPS UART0, so the FPGA borrows them through LoanIO 49/50 once the ARM boot script grants the console (HPS GPIO output bit 1, `STATUS`/`hps_gp_in` bit 1). Until then RXD idles high and CTS is held low, so transmission waits for the grant and a THR write to a full FIFO stalls the bus. Switch **SW0** up to release CTS without the grant, for a board configured over JTAG. Every transmitted character is also mirrored to a JTAG UART (`hw/rtl/periph/uart/jtag_uart.sv`, Quartus's `alt_jtag_atlantic`) for a host with a USB-Blaster II driver: open `juart-terminal` from `C:\altera\25.1std\quartus\bin64`; bytes typed there enter the receive FIFO, and output is dropped while its 64-byte buffer is full. Loopback mode disconnects both paths. In simulation the console is always granted.

### SD card

The SoC drives the board's microSD slot in native SD mode, 1- or 4-bit at up to 25 MHz (`hw/rtl/periph/sdcard/sd_host.sv` with `sd_native_cmd.sv`, `sd_native_rx.sv` and `sd_native_tx.sv`). The host sends commands with CRC7, receives 48- and 136-bit responses, and reads or writes one 512-byte block at a time through a buffer, checking data CRC16 and the card's write CRC status. Software runs card initialization itself: U-Boot's MMC driver (`sw/uboot/mmc.c`, `jotingen,de10-sd`) and the bare-metal `sw/lib/sdcard.c`.

The slot is wired to the HPS (ARM) pins, so the FPGA borrows it through the HPS LoanIO mux. After the ARM U-Boot has loaded the FPGA image, its boot script (`sw/hps/handoff.cmd`) switches the SD pins to LoanIO and sets HPS GPIO output bit 0 (`STATUS[2]`, grant); the SoC then reinitializes the card from CMD0. The ARM side does not touch the card after the handoff. In simulation the grant is always set. See [Card layout](#sd-card-layout).

### Display

`hw/rtl/periph/display/hdmi_display.sv` drives the board's ADV7513 HDMI transmitter at 640x480, 60 Hz (25 MHz pixel clock), and configures it over I2C after reset. It scans out a DDR3 buffer in RGB565 or XRGB8888, optionally scaled 2x, centred on a border colour. A line fetcher reads each source row as one Avalon read burst (up to 160 beats of 16 bytes) through `ddr3_line_arb` (shared with the L2) into a 4-row buffer two output lines ahead. The arbiter holds the DDR3 port for the whole burst, and the DDR3 bridge buffers the returning beats in a 256-entry read FIFO, so a row takes about one DDR3 latency plus one core cycle per beat instead of a full round trip per beat. Software page-flips: a write to `FLIP` cleans that buffer's lines from the caches and makes it the front buffer at the next vertical blank, so there is no tearing and no copy. See [Device Register Mapping](#device-register-mapping).

### GPIO

`hw/rtl/periph/gpio/led.sv` drives the eight board LEDs, and `keys.sv`
debounces the board push buttons for software to read. `KEY0` also resets the
SoC (see [Clocks and reset](#clocks-and-reset)). The keys block also has an
Altera PIO-compatible window, so Linux uses the upstream `gpio-altera` and
`gpio-keys` drivers: a press or release of KEY1 raises PLIC source 12 and
reports `BTN_0` on an evdev device. See
[Device Register Mapping](#device-register-mapping).

### Error handling and interrupts

The design reports hardware errors using the conventions a RISC-V Linux system expects: precise exceptions for bad accesses, standard interrupt controllers, and [RERI](https://github.com/riscv-non-isa/riscv-ras-eri) error records for diagnostics. The CPU side, including its RERI bank, trap causes, and record format, is documented in the [sv-riscv README](third_party/sv-riscv/README.md#hardware-error-reporting-reri). This section covers the SoC around it.

#### Error classes

Errors are handled one of two ways, depending on whether an instruction is waiting on them:

1. **Bad accesses** (an address no device decodes, an unmapped register offset, or an unsupported operation) are terminated with Wishbone `Err`. The core retires the instruction as a precise load, store, or instruction access fault (`mcause` 5, 7 or 1, `mtval` = address) and logs a record in the hart RERI bank. This is what Linux expects: the kernel's fault handler (or a `fixup` entry for `get_user`-style probes) handles it, and a user access produces `SIGSEGV`/`SIGBUS`.
2. **Device errors** that no instruction consumes (UART overrun, a DDR3 protocol violation, an SD card that never responds) are latched in the device's status register where one exists (the UART's LSR, or the SD card's write-1-to-clear status), and also sent as an event to the SoC RERI bank. The bank raises an interrupt through the PLIC, so a driver or error handler can read the record, without the access that discovered it failing.

The address decoder in `hw/rtl/soc/mmc_wb.sv` gives `Err` for unmapped addresses (previously it gave `Ack` and `Err` together). The instruction port decoder is built with `EXEC_ONLY`, so fetching from device space also faults.

#### Detected device errors

| Unit | Site | Condition | RERI class, `ec` | Also |
| --- | --- | --- | --- | --- |
| 1 UART | 1 | Receive FIFO full, byte dropped (overrun) | UED, 0 (other) | LSR bit 1 |
| 1 UART | 2 | Parity error | UED, 22 (I/O protocol) | LSR bit 2 |
| 1 UART | 3 | Framing error (stop bit low, not a break) | UED, 22 | LSR bit 3 |
| 2 DDR3 | 1 | `readdatavalid` with no read outstanding | UED, 23 (protocol state) | |
| 2 DDR3 | 2 | Read-response FIFO full, beat dropped | UEC, 17 (internal) | |
| 2 DDR3 | 3 | Illegal controller state (recovered to idle) | UEC, 17 | |
| 3 SD card | 1 | No R1 response start bit (card absent) | UED, 24 (timeout) | Status bit 0; response reads as `0xFF..`, chip select released |
| 3 SD card | 2 | No data start token | UED, 24 | Status bit 1; chip select released |

Records use the core's layout: `info_0[39:32]` is the unit, `[47:40]` the site and `[63:48]` a detail field (the received byte for UART errors, the command index for SD timeouts). Unit numbers in the SoC bank are separate from the core's. DDR3 errors are detected in the 100 MHz memory clock domain and brought into the CPU clock domain through a synchronizer.

#### Interrupts

`hw/rtl/soc/ras/soc_sys.sv` contains the platform interrupt and error blocks on the data bus:

- **CLINT** (`0x0200_0000`, sv-riscv `riscv_clint`): `msip` at `+0x0`, `mtimecmp` at `+0x4000`, `mtime` at `+0xBFF8`. `mtime` counts at 50 MHz and also drives the core's `time` CSR.
- **PLIC** (`0x0C00_0000`, `plic.sv`): SiFive layout (priority at `+4*id`, pending at `+0x1000`, enable at `+0x2000`, threshold at `+0x200000`, claim/complete at `+0x200004`), two contexts, 12 sources, priorities 0 to 7. Sources: 1 UART; 2, 3 and 4 the hart RERI bank's low, high and platform signals; 5, 6 and 7 the SoC RERI bank's low, high and platform signals; 8 the SPI controller; 9 the W5500 INT#; 10 the SD host; 11 HDMI; 12 the keys. All sources are level-sensitive: each device holds its line while an enabled event is latched in its own status register, so a handler clears the device's status and then completes the claim. Context 0 drives the M-mode external interrupt (MEIP); context 1 (enable at `+0x2080`, threshold at `+0x201000`, claim/complete at `+0x201004`) drives the S-mode external interrupt (SEIP), which M-mode delegates with `mideleg`. A claim from either context takes the source.
- **RERI banks** (`0xC600_0000` hart, `0xC600_1000` SoC; sv-riscv `riscv_reri`). Each bank asserts the signal chosen in its `control_0` (all off at reset) while its record is valid. Clear a record by writing `0x00030000` to `control_0 + 4` (`sinv`/`srdp`) and then complete the PLIC claim.

The UART interrupt goes through the PLIC, so firmware must enable it in the UART's IER and enable PLIC source 1 (see `sw/tests/ddr3/06_uart_interrupt.c`; `12_smode_uart_interrupt.c` handles it in S-mode through context 1). The SD host, HDMI and keys follow the usual Linux pattern of a sticky write-1-to-clear `INT_STATUS` register and an `INT_ENABLE` mask (see [Device Register Mapping](#device-register-mapping)); `sw/tests/onchip/03_sdcard.c` and `09_framebuffer.c` take their interrupts through the PLIC. SD host writes are posted through the clock-domain bridge, so a handler reads `INT_STATUS` back after clearing it and before completing the claim. `sw/tests/ddr3/07_ras.c` exercises the whole path: it triggers an access fault, reads the hart record, takes the PLIC interrupt, clears the record, and checks the SoC bank and status registers. `sw/include/riscv.h` defines the register addresses.

### Repository layout

```
hw/                 hardware
  rtl/              board-independent RTL
    soc/            bus decoder, Wishbone package, RAS (PLIC, SoC RERI)
    periph/         UART, SD card, HDMI display, GPIO
    mem/            on-chip memories, L1/L2 cache hierarchy
    prim/altera/    vendor IP wrappers (a prim/xilinx/ etc. can sit beside it)
  boards/de10nano/  board top, DDR3 bridge, file lists, Quartus project
  lint/             Verilator waivers
dv/                 verification (SVUnit)
  common/           shared monitors, drivers, models, test data
  soc/ ddr3/ apps/  SoC, DDR3 and application regressions
  periph/           Verilator peripheral bench
sw/                 software
  common/           crt0, linker scripts, make fragments
  include/ lib/     headers and the runtime library
  bootloader/ apps/ benchmarks/
  uboot/ linux/     U-Boot board files; OpenSBI/Linux device tree, config, /init
  tests/onchip/     firmware for the on-chip SoC tests
  tests/ddr3/       firmware for the DDR3 tests
third_party/        submodules and vendored code (sv-riscv, riscv-formal, svunit, ...)
util/               build and test scripts
docs/               documentation and images
build/              generated output (ignored)
```

New boards go in `hw/boards/<board>/` with their own file list and tool project (`make fpga BOARD=<board>`), other languages in `sw/` beside the C code (for example `sw/rust/`), and bootable images such as Linux or Doom in `sw/images/<name>/`. The root `Makefile` is the entry point: `make sw`, `make test`, `make fpga`, `make clean`.

Keep board projects, IP generation inputs, and the generated IP used by builds in Git. Local build products, caches, and Quartus run reports stay out of Git.

### Building

Run `make` targets from the repository root. `make sw` builds the firmware,
`make fpga` builds the FPGA image, `make test` runs the simulation
regressions and `make clean` removes `build/`.

#### Building firmware

Install the [xPack RISC-V GCC](https://xpack-dev-tools.github.io/riscv-none-elf-gcc-xpack/) (`riscv-none-elf-`) or a `riscv32-unknown-elf-` toolchain, GNU `make`, and [SRecord](https://srecord.sourceforge.net/) `srec_cat`, and put them on `PATH`. Run `make sw` from the repository root (on Windows, with Git's `usr\bin` on `PATH` so the image pipelines use Git's shell). Output goes to `build/sw`. Each firmware directory picks its linker script from `sw/common/ld` through `LDSCRIPT`.

#### FPGA image (Quartus)

Run `make fpga-rom` before building `hw/boards/de10nano/quartus/DE10Nano.qpf` in the Quartus GUI so the on-chip boot RAM has its firmware image. `make fpga` and the VS Code analysis and full synthesis tasks prepare the ROM automatically. `make fpga-swap-rom BOOT_ROM=spl|bringup` replaces only the boot RAM contents of the last compile, and `make fpga-rbf` writes `build/fpga.rbf` for the HPS to load (`SOF=` and `RBF=` select another image, such as `build/bringup.sof`). Set `QUARTUS_BIN` (for example `C:/altera/25.1std/quartus/bin64/`) if the Quartus tools are not on `PATH`. The board top is `hw/boards/de10nano/rtl/top.sv`; no Scala generation step is needed. The Verilator board build uses `hw/boards/de10nano/de10nano.f` with `SIM` defined and the Quartus simulation libraries.

Build with Quartus Prime Lite 25.1 Standard: run `make fpga` (or `quartus_sh --flow compile DE10Nano -c DE10Nano` from `hw/boards/de10nano/quartus/`), or use the VS Code **Synthesize** tasks with Quartus on `PATH`. The core clock is set by `CORE_CLK_FREQ` in `top.sv` (see [Clocks and reset](#clocks-and-reset)); the core's multiplier (2 cycles) and divider (17 cycles) are multicycle units, described in the [sv-riscv README](third_party/sv-riscv/README.md#multiplier-and-divider).

For the board, `python util\build_board.py` sets up `PATH`, compiles with the SPL ROM, and checks timing before writing `build\fpga.rbf` and the ARM `build\hps\u-boot.scr`. If only the RISC-V core clock misses setup timing, the script prints the estimated frequency limit and recompiles at a whole-MHz target at least 5% below it. Each retry is a full Quartus compile. The script restores the source clock setting afterward; the RBF uses the fitted clock. It stops if the safe target is below 50 MHz or other timing checks fail. The script records a hash of the compile inputs (the Quartus project, every file the QSF names, the Platform Designer IP and the SPL boot ROM) in `output/quartus/build_board.json`. When they match the last compile it ran, including a lowered-clock retry, it reuses that fit instead of recompiling. It restores the SPL ROM first if the SOF's boot ROM was swapped since. `--force-compile` recompiles anyway; `--skip-compile` reuses the last fit without checking its inputs or retrying; `--ignore-timing` explicitly bypasses timing violations without retrying.

`--bringup` also writes `build\bringup.rbf`, `--linux` stages `build\linux\out\sd` without rebuilding Linux, and `--card D:` also installs the payload on the card. The VS Code **Board** tasks run these variants.

If the checkout is in OneDrive and Quartus reports `Cannot write to directory ... incremental_db`, OneDrive has marked the new folders read-only. Clear the attribute from PowerShell in `hw/boards/de10nano/quartus/` and rebuild: `Get-ChildItem db,incremental_db -Recurse -Directory -Force | ForEach-Object { attrib -R -P $_.FullName }; attrib -R -P db; attrib -R -P incremental_db`.

The VS Code **Compile Altera Files** task uses Python 3.9+. It finds the Intel models via `QUARTUS_SIM_LIB`, `QUARTUS_ROOTDIR`, or a Quartus or Questa installation on `PATH`. If discovery fails, set `QUARTUS_SIM_LIB` to the directory containing `altera_mf.v` and `220model.v`.

On Windows, install Verilator from the repository root with `python -m pip install --target build\verilator-tool verilator==5.54.0`. The VS Code **Compile: RTL (Verilator C++ model)** task runs that local executable and generates the board's C++ model in `build\verilator`, without Docker or WSL.

#### Simulation regressions

`python util/run_svunit.py [tests or directories]` builds and runs the SVUnit tests. It generates `build/rvfi/riscv_rvfimon.v` from `third_party/riscv-formal` when missing; the default target is `dv` (SoC, DDR3 and application tests); includes are resolved from the repository root and the root is passed as `REPO_ROOT` for run-time data files; use `-w` to log waveforms and `-v` for full output. The VS Code **Regression** tasks and `make test` call the same script. Perl is not required.

The default simulator is Verilator (`--timing`, no license), using the local install in `build/verilator-tool`, xPack MinGW-w64 GCC (C++20 coroutines; Questa's GCC 7 is too old; set `CXX` to override), and the Intel models split into `build/altera_mf` and `build/220model` (prepared on first use). Tests run in parallel (`-j`, default a quarter of the CPUs) and write to `build/dv-verilator/...`; the full `dv` regression takes about 15 minutes from scratch and about 3 minutes once the models are built. `-w` builds a traced model and dumps `waves.vcd` next to the test's `run.log` (open it in GTKWave or Surfer).

`--sim questa` uses Questa or ModelSim instead, found through `QUESTA_HOME`, `PATH`, or a standard Intel/Altera install, writing to `build/dv/...`; `-w` logs a `.wlf`. The Questa FSE license allows one simulator at a time, so compiles run in parallel and simulations run one at a time; the long tests (soc_08 cache stress, soc_09 HDMI flip) take hours there.

`.vscode/tasks.json` covers the usual flows: **Generate** (Altera models, RVFI monitor, Platform Designer IP), **Build: Firmware**, **Lint**/**Compile** (Verilator), **Regression** (all, per area, or the open test file with or without waves), **Synthesize** (full Quartus flow or single steps), **FPGA: Program over JTAG**, and **Clean**. Tool locations default to the standard Quartus 25.1, xPack and Git install paths in the file's global `PATH`; Git's `usr\bin` must come before the xPack build tools so the firmware image pipelines run.

Run `make test-peripherals` with Verilator to exercise the LED, keys, UART and JTAG UART buffers without the Quartus simulation libraries.

Use the tests in `third_party/sv-riscv` for standalone CPU verification. The SoC simulation monitor exposes six RVFI slots; only the core's retirement channel carries events, and CSR trace fields are not available.

#### Profiling

The SoC simulator includes a core profiler. Doom is the main workload profiled
so far, so the example uses it; any program run through
`util\run_soc_sim.py` accepts `--profile`.

Rebuild the SoC simulator with `python util\build_soc_sim.py` to use the core
profiler. To run Doom with the HDMI window and save profiling data:

```powershell
python util\run_soc_sim.py build\sw\doom\doom-ddr.bin --preloaded --boot-rom build\sw\doom\sim-boot.bin --profile build\sw\doom\profile.json
```

The simulator updates the JSON path passed to `--profile` shortly after
profiling starts, then about every five seconds of wall time and again on
exit. Each snapshot replaces the previous one and contains cumulative
counters. Ctrl+C, closing the window, a cycle limit or a simulator error
writes a final snapshot; a forced kill leaves the last complete one in place.
The report covers the whole run after reset, or starts at the checkpoint when
using the launcher's cached SD boot. It includes cycles, retired instructions,
IPC, the core testbench's dispatch,
stall, fetch and branch counters, and a ready-ALU-operations histogram.

The report also contains:

- `meta`: SoC and sv-riscv commits (`-dirty` when uncommitted changes were
  built), clock periods and core parameters, including `STORE_BUFFER_BASE`,
  `STORE_BUFFER_BYTES`, `STORE_BUFFER_DEPTH`, `CACHE_BASE`, `CACHE_BYTES`,
  `L1I_LINES` and `L1D_LINES`.
- `stop_reason` (`normal_exit`, `timeout`, `user_stop` or `error`), `error`,
  `final_pc`, `next_pc` and `uart_pending` (the unterminated UART line).
- SoC counters: `L1D_*` and `L1I_*` hits, misses, fills, fill cycles, victim
  writebacks and core stall cycles (`L1D_STALL`, `L1I_STALL`), from the core's
  L1 perf events; `DBUS_OUT_*`, data requests outstanding at the core's L1D
  port per cycle (0-2, 3+); `L2_*` lookups by requester (`I`, `D_RD`, `D_WR`), victim
  writebacks, fill and writeback cycles; `ARB_*` DDR3 arbiter activity; `H_*`, one cause per cycle
  for the ROB head (they sum to `cycles`), with `H_MEM_ISSUE` further split into
  `H_MEM_ISSUE_*` (`EARLY` an early cacheable load or forward in flight, `PRE`
  not yet in the memory queue, `START` queued and waiting to start, `SB_ORDER` waiting for buffered stores, `DRAIN` bus held by a
  store-buffer drain, `SB_FULL` store buffer full, `COMPLETE` waiting for its
  completion slot, `OTHER`); `MQ_*`, why the memory queue is not
  ready; `SB_*` store-buffer accepts, drains, drain and full cycles, plus
  `SB_OCC_*` and `MQ_OCC_*` per-cycle occupancy histograms (0-3, 4+);
  `MEM_FORWARD` store-to-load forwards; and `B_*` branch kinds, mispredicts and refill cycles.
- `mem`: requests at the core's data port, in front of its L1D, by class (`load`, `store`, `amo`, `ptw`) and
  region (`ddr`, `rom`, `framebuffer` (the buffer of the latest flip), `mmio`), with count, request-to-ack
  cycles and a latency histogram (1, 2, 3-4, 5-8, 9-16, 17-32, 33-64, 65-128,
  129+ cycles). Empty entries are omitted. `fetch` has the same statistics for
  instruction fetches in front of the L1I, `l1d_line` for L1D line requests to the L2, `ddr_line`
  for L2 line requests to DDR3, and `lsu_life` for the dispatch-to-retire time
  of loads and stores.
- `derived`: cache hit rates, average fill cycles, L1D and L1I stall cycles,
  average outstanding data requests, average store-buffer and memory-queue occupancy and average refill cycles per mispredict.
- `pc_samples` (totals only): every 256 profiled cycles the simulator records
  the PC of the next instruction to retire; `top` lists the 512 most frequent
  PCs. `python util\profile_pcs.py <profile.json> build\sw\doom\doom.elf [--pcs N]`
  maps them to functions.
The `sections` array contains the counter and histogram deltas between
successive events, with `start_cycle` and `end_cycle` relative to the start of
profiling. A `newline` trigger includes the preceding UART line in `text`
(without the LF or CRLF terminator). A `frame` trigger includes a one-based
`frame` number and marks a page flip (the start of its cache clean), even in
headless mode; Doom also reports the frame's `gametic`. A `marker` trigger names the Doom phase marker that
ended the section (`display_start`, `render_end`, `copy_start`, `copy_end`,
`fb_submitted`, `fb_wait_done`, and `r_init_*_enter`/`_exit` for
`R_InitData`, `R_InitTextures`, `R_InitFlats` and `R_InitSpriteLumps`), plus
`uart_pending` when a UART line is incomplete. For Doom, `fb_wait_done` means
the previous flip has latched, `copy_*` brackets the palette conversion into the
back buffer, and `fb_submitted` follows the flip request. `fb_wait_done`
sections also carry `display_hash`, a 64-bit FNV-1a hash of the simulated HDMI
image, for checking that two runs drew the same frames (it can lag the flip by
a frame). The simulator does not model scanout DDR3 traffic, so profiles leave
out its bandwidth. Firmware writes
`0x50524F00 | code` to `0xC000FFFC`, and `0x47000000 | gametic` to
`0xC000FFF8`; both are unused words in the LED block that
hardware acknowledges and ignores (`sw\ports\doom\profile_marker.h`). Writes
without the tag or with an unrecognized code do not close a section. Each section has
the same counter, `mem`, `fetch`, latency and `derived` fields as the totals. Activity
since the last event is included in the
cumulative totals but not yet in a section.

## Programming the SoC

### Memory map

| Device    | Addr High   | Addr Low    |
| --        | --          | --          |
| LCL MEM   | 'h0000_FFFF | 'h0000_0000 |
| DDR3 MEM  | 'h2EFF_FFFF | 'h1000_0000 |
| LED       | 'hC000_FFFF | 'hC000_0000 |
| KEYS      | 'hC100_FFFF | 'hC100_0000 |
| DISPLAY   | 'hC200_FFFF | 'hC200_0000 |
| UART      | 'hC304_FFFF | 'hC304_0000 |
| SDCARD    | 'hC400_FFFF | 'hC400_0000 |
| DDR3 CNTL | 'hC500_FFFF | 'hC500_0000 |
| CLINT     | 'h0200_FFFF | 'h0200_0000 |
| PLIC      | 'h0FFF_FFFF | 'h0C00_0000 |
| RERI hart | 'hC600_0FFF | 'hC600_0000 |
| RERI SoC  | 'hC600_1FFF | 'hC600_1000 |
| DEBUG     | 'hD000_07FF | 'hD000_0000 |

Accesses outside these ranges, and unmapped offsets inside a device,
terminate with a bus error (see
[Error handling and interrupts](#error-handling-and-interrupts)). The CLINT,
PLIC and RERI registers are described under
[Interrupts](#interrupts), and the UART registers under [UART](#uart).
`sw/include/riscv.h` defines the register addresses for C code.

### Device Register Mapping

|Display (HDMI) ||
|--|--|
|'hC200_0000 | CTRL: [0] scan out the image, [1] XRGB8888 (else RGB565), [2] 2x scale, [3] built-in test pattern (colour bars, ramp and edge outline) instead of the image and border, with no DDR3 access, [8] write 1 to rerun the ADV7513 setup|
|'hC200_0004 | STATUS: [0] flip pending, [1] in vertical blank, [2] line-fetch underflow (write 1 to clear), [3] ADV7513 setup done, [4] ADV7513 did not acknowledge|
|'hC200_0008 | FRONT: buffer being scanned out (read only)|
|'hC200_000C | FLIP: write a 16-byte-aligned DDR3 buffer address; its cache lines are cleaned and it becomes FRONT at the next vertical blank|
|'hC200_0010 | SIZE: source width [9:0], height [25:16] in pixels|
|'hC200_0014 | STRIDE: source bytes per row, a multiple of 16|
|'hC200_0018 | FRAMES: vertical blank counter|
|'hC200_001C | BORDER: 0x00RRGGBB shown around the image|
|'hC200_0020 | INT_STATUS (write 1 to clear): [0] vertical blank started, [1] page flip done, [2] line-fetch underflow|
|'hC200_0024 | INT_ENABLE: [2:0] enables for INT_STATUS; the interrupt (PLIC source 11) is set while any enabled bit is|

The output is always 640x480 at 60 Hz. The source image is centred; its width
must be a multiple of 8 (RGB565) or 4 (XRGB8888) and its scaled size must fit,
otherwise only the border is shown. CTRL, SIZE and STRIDE take effect at the
next vertical blank. RGB565 pixels are little-endian 16-bit words with red in
bits [15:11]; XRGB8888 pixels are `0x00RRGGBB` words.

A FLIP write while a flip is pending, or with an unaligned or non-DDR3
address, returns a bus error, so check STATUS[0] first. The flip writes back
dirty L1D and L2 lines of the whole buffer (`SIZE` x `STRIDE`) without
invalidating them or writing back other addresses, so the image in DDR3 matches
what the CPU drew. Don't draw into a buffer while it is FRONT or pending; draw
into another one and flip. `sw/lib/display.c` wraps this as
`display_configure()`, `display_flip()` (waits for an earlier flip first) and
`display_wait_flip()`.

For Linux, `sw/linux/drivers/de10nano_drm.c` is a DRM driver with physically
contiguous DDR3 buffers and page flip at vblank; `simple-framebuffer` alone
doesn't clean the caches. It takes vblank and flip-done from the interrupt.

|SD card (native) ||
|--|--|
|'hC400_0000 | STATUS: [0] command busy, [1] data busy, [2] SD card granted to the FPGA, [3] DAT0 level (low = card busy); errors, write 1 to clear: [8] response timeout, [9] response CRC, [10] read timeout, [11] read CRC, [12] write CRC status|
|'hC400_0004 | CLKDIV: SD clock = 50 MHz / (2 x (CLKDIV + 1)); reset 62 (about 400 kHz); 0 gives 25 MHz|
|'hC400_0008 | CTRL: [0] 4-bit data bus|
|'hC400_000C | ARG: command argument|
|'hC400_0010 | CMD (write starts the command): [5:0] index, [9:8] response (0 none, 1 48-bit, 2 136-bit, 3 48-bit without CRC check), [12] read a block, [13] write the buffer as a block|
|'hC400_0014 - 'hC400_0020 | RSP0-RSP3: 48-bit response payload (card status) in RSP0 and the echoed index in RSP1[5:0]; 136-bit CID/CSD bits [127:0] in RSP0 (low) to RSP3|
|'hC400_0024 | RDLEN: read length in bytes minus 1 (reset 511; 7 for SCR, 63 for CMD6 status)|
|'hC400_0028 | INT_STATUS: [0] command finished, [1] data transfer finished (or its command failed), [3] grant withdrawn by the HPS; write 1 to clear. [2] card ready (granted and DAT0 high) is a live level|
|'hC400_002C | INT_ENABLE: [3:0] enables for INT_STATUS; the interrupt (PLIC source 10) is set while any enabled bit is|
|'hC400_0200 - 'hC400_03FF | Block buffer (512 bytes)|

Commands and transfers are single-block. A command written while busy, a read of CMD, or an unmapped offset ends with a bus error. Wait for STATUS[1:0] to clear (or for INT_STATUS[0], and [1] for data) before
the next command, and for DAT0 high (INT_STATUS[2]) after writes and R1b responses.

|Keys ||
|--|--|
|'hC100_0000 | KEY0: [0] pressed (debounced)|
|'hC100_0004 | KEY1: [0] pressed (debounced)|
|'hC100_0010 | DATA: [1:0] KEY1, KEY0 pressed (Altera PIO layout from here on)|
|'hC100_0014 | DIRECTION: reads 0 (inputs only)|
|'hC100_0018 | IRQ_MASK: [1:0] interrupt enables|
|'hC100_001C | EDGECAPTURE: [1:0] key pressed or released, write 1 to clear; the interrupt (PLIC source 12) is set while any unmasked bit is|
`sw/lib/sdcard.c` (`sdcard_init()`, `sdcard_read_block()`,
`sdcard_write_block()`) shows the initialization sequence.
### Boot flow

The default Quartus image and simulator both start the same on-chip boot ROM: upstream
U-Boot SPL (`sw/uboot/de10nano-spl.bin`, `.32.mif` for Quartus) in the 64 KiB
on-chip RAM at reset PC `0x200`. SPL waits until the HPS has granted the SD
card, initializes it in native 4-bit mode through U-Boot's MMC core, loads the
next stage into DDR3, and jumps to its entry point. On the board, the HPS must
also initialize DDR3 and enable the FPGA-to-SDRAM port before the RISC-V core
can use it; the ARM boot chain does both before handing over the card.

The boot sequence is: HPS preloader and ARM U-Boot (FPGA image load from the
card, SD and console handoff), then RISC-V SPL in boot RAM, then RISC-V U-Boot in DDR3, then
`boot.scr`, then the payload. `make fpga BOOT_ROM=bringup` replaces SPL with the
[bring-up diagnostic](#bring-up-diagnostic), which needs neither DDR3 nor the
SD card.

#### SD card layout

One card holds both processors' boot files, with an MBR:

| Area | Start | Contents |
| -- | -- | -- |
| Raw RISC-V U-Boot | sector `0x100` (128 KiB) | legacy-header image, read by SPL; must end below 1 MiB |
| MBR entry 2, type `0xA2` | 1 MiB, 8 MiB long | HPS preloader and ARM U-Boot (read by the Cyclone V boot ROM, which finds it in any entry) |
| MBR entry 1, FAT32 | 9 MiB | ARM `u-boot.scr`, `fpga.rbf`, RISC-V `u-boot.img` and `boot.scr`, `program.bin` and other files Windows can see |
| MBR entry 3, ext4 (optional) | after FAT | Linux root filesystem |

FAT is MBR entry 1 (`mmc 0:1`) because Terasic's ARM U-Boot looks there for
`u-boot.scr`. Terasic's stock layout (FAT, ext4, `0xA2` as entries 1 through
3) works without repartitioning. With no RISC-V image at raw sector `0x100`,
SPL loads `u-boot.img` from FAT instead. The FAT-only installers do not
replace a valid raw-sector image; to update U-Boot on a card with one,
rebuild and reimage the card after backing it up.

`python util\plan_de10_sd.py` suggests partition sizes for a card;
`util\prepare_program_sd.py` builds images and updates the FAT files (see
[Prepare an SD card](#prepare-an-sd-card-and-run-a-binary-on-hardware)).

#### SD boot image format

RISC-V does not specify an SD boot layout. This board follows the
[U-Boot SPL raw MMC convention](https://docs.u-boot.org/en/latest/usage/spl_boot.html):
SPL reads an uncompressed RISC-V image in U-Boot's legacy `mkimage` format
from raw SD sector `0x100` (128 KiB), below the first partition at 1 MiB. SPL
checks the header and data CRCs before executing the payload. The CRCs detect
corruption, not tampering. SPL loads the 64-byte header just below the load
address, so it needs RAM there; U-Boot loads at `0x10200000`.

Use `python util\make_sd_boot_image.py <program.bin> <card.img>` to package a
different payload. The default load and entry addresses are `0x10000000`;
`--load` and `--entry` must match the payload's link and entry addresses.
Payloads linked at the DDR3 base (such as the echo test) leave no room for
SPL's header copy, so they boot with the `bootloader_sd` test loader via
`+boot=`. It applies the same header and CRC checks, then starts the payload in
machine mode with `a0` set to the hart ID and `a1` zero.
#### U-Boot second stage

SPL copies U-Boot into DDR3 at `0x10200000`, flushes the caches, and enters
it in machine mode. U-Boot uses its built-in device tree to configure the UART
console, CLINT timer, DDR3 memory map and SD card. Both stages share a
small MMC host driver (`sw/uboot/mmc.c`) for the SoC's native SD host;
U-Boot's MMC core handles card setup. U-Boot loads `boot.scr` from the FAT
partition (`mmc 0:1`). A missing script leaves the console prompt available;
`fatls mmc 0:1` lists the partition.

`util/build_uboot.sh` rebuilds U-Boot v2025.10 and SPL from upstream source with
this board port and regenerates the committed SPL ROM and U-Boot SD image.

`sw/uboot/de10nano-uboot.img` is the reusable first part of a raw-layout SD
image, including padding up to the raw boot sector. `sw/uboot/u-boot.img` is
the same U-Boot image without that padding. SPL first tries raw sector `0x100`;
if no valid image is there, it loads `u-boot.img` from FAT partition 1. To build a complete echo card
with `mkimage` and mtools on `PATH`:

```powershell
make uart-echo-uboot-sd
.\build\soc-sim\soc_sim.exe --sd-image build\sw\uart-echo-uboot.img
```

With the simulator built, `python dv\verilator\check_uboot.py [card.img]`
exercises the complete boot chain and sends a UART message once echo is running.

For another payload, create its own `boot.scr` with `mkimage -T script` and
pass it and the payload files to `python util\make_uboot_sd.py <card.img>
<boot.scr> <payload>`. The tool writes an MBR with FAT32 at 9 MiB as entry 1 and
a `0xA2` partition at 1 MiB as entry 2, the reusable U-Boot image at the raw boot
sector, and `u-boot.img` on the FAT partition; `--no-raw` leaves out the raw copy.
`--hps FILE` fills the `0xA2` partition with an HPS preloader and ARM U-Boot,
from a raw partition dump or copied out of a card image such as Terasic's; it is
empty otherwise, which the simulator doesn't need. The Makefile card targets
(`make uart-echo-uboot-sd`, `make doom-sd`) pass `HPS=<file>` through and also
add the ARM `u-boot.scr` (`make hps-script`) and `build\fpga.rbf` if it exists,
so a card imaged from them boots the whole board. The echo example is a non-returning
bare-metal application; it loads at `0x10000000` and takes ownership of DDR3.
The port does not initialize the HPS DDR controller or bridge, or provide
display or network support.

To rebuild the second stage, extract
[U-Boot v2025.10](https://github.com/u-boot/u-boot/tree/v2025.10) into a
disposable directory and run `bash util/build_uboot.sh <source-dir>` in a POSIX
build environment with U-Boot's host dependencies and a RISC-V GCC toolchain
on `PATH` (set `CROSS_COMPILE` if its prefix isn't `riscv-none-elf-`). The
linker must support RV32 PIE; set `UBOOT_LD=ld.lld` if the toolchain's linker
doesn't. The script installs the board port into that source tree and writes
the reusable image. U-Boot itself is licensed under GPL-2.0-or-later; the
linked upstream release and this tree's board port are its source.

### Board bring-up

The board boots entirely from the microSD card; no USB-Blaster is needed. Set
the **MSEL** switches (SW10) to `01010` (FPPx32 with compression, the
DE10-Nano default). SW10 has six sliders; set each individually with power
off. For these active-low MSEL inputs, `1` means the slider is toward **OFF**
(away from the printed ON mark), and `0` means toward **ON**:

| SW10 switch | MSEL bit | Value | Slider |
|--|--|--|--|
| 1 | MSEL0 | 0 | ON |
| 2 | MSEL1 | 1 | OFF |
| 3 | MSEL2 | 0 | ON |
| 4 | MSEL3 | 1 | OFF |
| 5 | MSEL4 | 0 | ON |
| 6 | — | — | N/A |

This is MSEL[4:0] = `01010`; switch 1 is MSEL0 (the least-significant bit).
With this setting ARM U-Boot can load `fpga.rbf` from the card. Everything
is watched on one serial console:
the mini-USB **UART** port next to Ethernet (FTDI FT232R; install the FTDI VCP
driver if Windows shows no COM port), 115200 8N1, for example
`python -m serial.tools.miniterm COM3 115200` or PuTTY. It shows the HPS
preloader and ARM U-Boot first, then, after the handoff, the RISC-V SoC.

Bring-up uses one bitstream with two boot ROMs. The diagnostic ROM
(`BOOT_ROM=bringup`, `sw/tests/onchip/05_bringup.c`) needs no DDR3 or SD card
and tests each subsystem on request, so a failure points at one block. The
normal ROM is U-Boot SPL. Swapping ROMs doesn't need a full compile:

```powershell
make fpga BOOT_ROM=spl QUARTUS_BIN=C:/altera/25.1std/quartus/bin64/   # once, about 50 minutes
make fpga-swap-rom BOOT_ROM=bringup QUARTUS_BIN=C:/altera/25.1std/quartus/bin64/
copy hw\boards\de10nano\quartus\output\quartus\DE10Nano.sof build\bringup.sof
make fpga-rbf SOF=build/bringup.sof RBF=build/bringup.rbf QUARTUS_BIN=C:/altera/25.1std/quartus/bin64/
make fpga-swap-rom BOOT_ROM=spl QUARTUS_BIN=C:/altera/25.1std/quartus/bin64/
copy hw\boards\de10nano\quartus\output\quartus\DE10Nano.sof build\spl.sof
make fpga-rbf QUARTUS_BIN=C:/altera/25.1std/quartus/bin64/                # build\fpga.rbf (SPL)
```

`build\bringup.rbf` is the diagnostic and `build\fpga.rbf` the normal SD
boot; both are compressed FPP RBFs for the HPS FPGA manager. The ARM script
always loads `fpga.rbf`, so copy whichever one a step needs under that name.
The `.sof` files are only for an optional JTAG load (below).

`QUARTUS_BIN` can be left out if Quartus is on `PATH`. Run `git submodule
update --init --recursive` first on a fresh checkout. Check the compile met
timing (`output\quartus\DE10Nano.sta.rpt`); a programming file alone does not
show it.

#### What the ARM boot script does

The card's FAT partition holds `u-boot.scr`, built from `sw/hps/handoff.cmd`
by `make hps-script` (`build\hps\u-boot.scr`). Terasic's ARM U-Boot and
mainline U-Boot both source it from `mmc 0:1` on boot. It:

1. loads `fpga.rbf` into the FPGA and checks the SoC's `0x5344` signature in
   `hps_gp_in` (`ff706014`);
2. enables the FPGA bridges (`bridge enable`, or `run bridge_enable_handoff`
   on Terasic's U-Boot 2013), checks the SDRAM port 0 mapping, and releases
   that port's command and data FIFOs from reset without changing the DDR3
   configuration;
3. holds the HPS SD controller in reset, moves the six SD pads to LoanIO and
   sets the SD grant (`ff706010` bit 0); readback `ff706014` = `53440001`;
4. prints `console handed to the RISC-V SoC`, moves the UART0 pads to LoanIO
   and sets the console grant (bit 1); from here the COM port shows the RISC-V
   16550 at the same 115200 8N1;
5. parks the ARM core, so it never touches the card or DDR3 again.

If the FPGA load or the signature check fails, it prints why and falls back to
the stock boot (Terasic's Linux). To keep a resource with the ARM, interrupt
autoboot and use `setenv riscv_sd no` and/or `setenv riscv_console no`, then
`source ${scriptaddr}` after `fatload mmc 0:1 ${scriptaddr} u-boot.scr` (or
`run bootcmd`). With `riscv_console=no` the ARM keeps the console and the
RISC-V console is silent unless **SW0** is up. `rbfaddr` (default
`03000000`) sets where the RBF is staged in HPS RAM.

The script reports its progress on the console before handing it over: a
banner, then `HPS [1/5]` to `HPS [5/5]` lines for the FPGA load (with the RBF
size), the SoC signature check, the bridge enable (followed by a dump of the
SDRAM controller's FPGA port registers, `md.l ffc25060 9`), the SD handoff
(with the `ff706014` readback) and the console handoff, ending with
`==== RISC-V SoC output follows ====`. Failures print `FAILED:` with the
reason, and the board then continues with its normal boot. The **HPS LED**
(`HPS_GPIO53`) is lit while the script runs and
blinks at 0.5 Hz once the ARM is parked, so it shows the ARM is alive after
the console belongs to the RISC-V SoC; it stays as it was if the preloader
didn't configure that pin as a GPIO.

The handoff, HDMI, DDR3, SD reads, and bare-metal Doom have been exercised on
a DE10-Nano booting from the stock Terasic card. Cyclone V does not document
runtime changes to the `FLASHIO`, `GENERALIO` and `GPLMUX` pin-mux registers
as supported. Cold power-cycle between attempts; a warm reset does not restore
the pins. Keep the HPS watchdog from resetting the parked ARM.

#### Steps

The diagnostic's LEDs: LED 0 on entry; LED 7 when its RAM, CLINT and UART
register checks pass, or LED 6 plus LED 0/1/2 for a RAM/timer/UART failure.
While a menu test that could hang runs, the LEDs show its code (`0x20` DDR3,
`0x10` SD, `0x08` HDMI from DDR3); press **KEY0** (reset) if it stays lit. Menu
keys: `h` HDMI test pattern, `k` LEDs and KEY1, `s` SD card, `d` DDR3, `f`
HDMI from a DDR3 frame buffer, `?` menu; other keys echo. Its output starts
once the console is granted, so its LEDs show progress before that.

Each step depends on the previous ones:

1. **HPS boot.** With the stock Terasic card (or one prepared as in
   [the steps below](#prepare-an-sd-card-and-run-a-binary-on-hardware)),
   open the COM port and power the board. Expect the preloader banner and ARM
   U-Boot; interrupt autoboot and check `fatls mmc 0:1` lists the FAT
   partition.
2. **FPGA load, console, clocks.** With the card in the PC as drive `D:`, run
   `python util\prepare_program_sd.py --bringup --dry-run` to preview, then
   rerun without `--dry-run`. Pass the card's drive letter after `--bringup`
   if it isn't `D:`. It installs `build\bringup.rbf` as `fpga.rbf`
   and the ARM `u-boot.scr`, and saves Terasic's script as
   `u-boot.scr.terasic` (rename it back to boot Linux again). If the card
   needs repartitioning, use the [bring-up card recovery command](#bring-up-card-recovery).
   Eject the card, insert it, open the console, and power-cycle. Expect the
   script's messages, `console handed to the RISC-V SoC`, then the
   diagnostic's three `PASS` lines and menu, with LED 7 lit; typed characters
   echo. Then `k`: LEDs count up and all light while KEY1 is held. LED 7 with
   a silent console after the handoff message points at the console pin
   handoff; no LEDs at all points at the FPGA load, core clock PLL or reset.
   If `fpga load` fails after `fpga.rbf` is read, check SW10 and use the
   compressed FPP image from `make fpga-rbf`. The script prints the FPGA
   manager and configuration-pin status on a load failure.
3. **HDMI.** Connect a monitor. The diagnostic shows the built-in test pattern
   (CTRL[3]), which needs no DDR3. The startup lines should read
   `PASS ADV7513 setup finished` and `PASS ADV7513 acknowledged every I2C
   write`; `h` reruns the setup and checks the frame rate. Expect colour bars
   (white, yellow, cyan, green, magenta, red, blue, black, repeating), a
   black-to-white ramp at the bottom and a one-pixel white outline at all four
   edges, which shows the 640x480 timing is complete. An I2C NACK points at
   the ADV7513 pins or its power-up; a pattern with no sync on the monitor
   points at the pixel clock, sync or data pins.
4. **DDR3 port.** Run `d`. This design uses one 128-bit Avalon-MM
   FPGA-to-SDRAM port (port 0). The preloader must map its command and FIFO
   ports. The ARM script verifies that mapping and releases the port from
   reset (`fpgaportrst` at `ffc25080`, mask `0x133`). If the script reports a
   port failure, skip this test; a stalled access leaves LED `0x20` lit.
   Expect two 1 MiB pattern passes with their times. If it hangs, send the
   SDRAM port register dump the script printed under `HPS [3/5]`; the fix is a preloader with this design's
   port settings (the `hps_isw_handoff` directory alone isn't enough, because
   its HPS has SD and UART0 disabled).
5. **SD handoff.** `s` should show the grant, `PASS` for 4-bit initialization
   and the MBR read, the partition table, and a 1 MiB read speed (about
   9.5 MiB/s in simulation). If initialization fails after a grant, the
   runtime pin-mux change is the first suspect.
6. **HDMI from DDR3.** `f` reruns the DDR3 test, draws a 320x240 frame buffer
   in DDR3 and page-flips it at 2x. Expect eight bars over the full screen,
   `PASS page flip latched` and no underflow for one second.
7. **Normal boot.** Replace `fpga.rbf` with the SPL `build\fpga.rbf` and add
   the RISC-V `u-boot.img`, `boot.scr` and program (see below; `make
   uart-echo-uboot-sd` builds a complete echo card). After the handoff, RISC-V
   SPL and U-Boot print on the same COM port and the echo program answers
   typed lines.
8. **Doom.** Install it on the same card with the [Doom setup below](#run-doom-on-the-board).

#### Optional: JTAG

Without the USB-Blaster II the board loses only JTAG features: SignalTap
logic analysis, `.sof` programming, the JTAG UART mirror and System Console.
On a host with the driver (Quartus Programmer, **USB-Blaster II**, **JTAG**,
**Auto Detect**, assign the `.sof` to the Cyclone V FPGA, device 2; or
`python util\program_fpga.py --cable 1 build\bringup.sof`), a volatile `.sof`
load replaces the card's image until the next power cycle. A JTAG-loaded SoC
gets no grants from the ARM: switch **SW0** up and use `juart-terminal` as the
console, and boot the ARM with `riscv_sd=no riscv_console=no` or an empty FAT.
`openFPGALoader` can also load an RBF over the USB-Blaster II on hosts
without Intel's driver. See the [Terasic DE10-Nano User Manual][de10-manual],
sections 3.1 to 3.2, for JTAG and the `MSEL` switches.

`sw/tests/onchip/05_bringup.c` also runs in the simulator, where the SD card is
always granted: `build\soc-sim\soc_sim.exe +boot=build\sw\bringup\bringup.bin
--sd-image build\sw\uart-echo-uboot.img` (build it with `make -C
sw/tests/onchip bringup`).

[de10-manual]: https://www.terasic.com.tw/attachment/archive/1046/DE10-Nano_User_manual.pdf

### Prepare an SD card and run a binary on hardware

The RISC-V SoC uses the DE10-Nano's onboard microSD slot, which is wired to the
HPS. The ARM side boots from the card first, then lends the SD and console
pins to the FPGA through LoanIO:

1. The Cyclone V boot ROM loads the HPS preloader from the `0xA2` partition;
   the preloader initializes DDR3 and the FPGA-to-SDRAM port and starts ARM
   U-Boot.
2. ARM U-Boot sources `u-boot.scr` from FAT partition 1 (`mmc 0:1`). The
   script ([above](#what-the-arm-boot-script-does)) loads `fpga.rbf`, hands
   over the SD card and console, and parks the ARM core.
3. The RISC-V core waits in SPL until it sees the SD grant, then initializes
   the card from scratch and boots RISC-V U-Boot, which runs the RISC-V
   `boot.scr`, also on the FAT partition.

The FAT root of a working card therefore holds:

| File | From | Used by |
| -- | -- | -- |
| `u-boot.scr` | `make hps-script` (`build\hps\u-boot.scr`) | ARM U-Boot |
| `fpga.rbf` | `make fpga-rbf` (`build\fpga.rbf`) | ARM U-Boot (FPGA load) |
| `u-boot.img` | `sw\uboot\u-boot.img` | RISC-V SPL, if raw sector `0x100` has no image |
| `boot.scr` | `mkimage -A riscv -T script` | RISC-V U-Boot |
| `program.bin` and data files | your build | RISC-V `boot.scr` |

There are two ways to get the HPS preloader and ARM U-Boot onto a card:

- **Reuse the Terasic card** (or the DE10-Nano image from Terasic's CD). It
  already has the `0xA2` partition and FAT as partition 1. Copy the files
  above to its FAT partition (`prepare_program_sd.py --card`, below). The
  helper saves Terasic's `u-boot.scr` as `u-boot.scr.terasic`; rename it back
  to return to Linux.
- **Build an image** with the preloader copied in: pass the Terasic card image
  (or a raw dump of its `0xA2` partition) as `HPS=` or `--hps`, for example
  `make uart-echo-uboot-sd HPS=C:\path\to\DE10_Nano_LXDE.img`. The HPS
  preloader must use the normal 3.3 V SD configuration (no UHS voltage switch)
  and release and map this design's FPGA-to-SDRAM port; [bring-up step
  4](#steps) checks this.

Card preparation:

1. Plan the partition sizes without writing to a disk. Use a mounted card
   drive letter or substitute `--size-mib 7630` to plan offline. Repeat
   `--fat-file` for boot images and supporting files, and use `--rootfs` to
   check a raw ext4 image fits:

   ```powershell
   python util\plan_de10_sd.py --drive E: --fat-file build\fpga.rbf --fat-file build\program.bin
   ```

2. Build a starter image with the [firmware build tools](#building-firmware),
   `mkimage`, and mtools on `PATH`: `make uart-echo-uboot-sd HPS=...` writes
   `build\sw\uart-echo-uboot.img` with the [card layout](#sd-card-layout),
   including `u-boot.scr` and `build\fpga.rbf` if it exists. Write it **as a
   disk image** with an imaging tool after confirming the target removable
   drive; imaging replaces its contents.
3. For the default SW10 setting, the FPGA image must be a **compressed, full
   FPP** RBF: `make fpga-rbf` (or
   `quartus_cpf -c -m FPP -o bitstream_compression=on DE10Nano.sof fpga.rbf`).

On power-up the ARM messages, then the `> ` prompt of the echo program on
the same COM port, exercise the handoff, SD boot path, DDR3 and UART.

For another bare-metal binary linked at `0x10000000`, the helper can copy
`u-boot.img`, `program.bin`, an autoboot `boot.scr`, the ARM `u-boot.scr` and
(with `--fpga-image`) `fpga.rbf` to the FAT partition of an existing card, or create a fresh card `.img` file for a disk imager:

```powershell
python util\prepare_program_sd.py C:\path\to\program.bin --card E: --overwrite
python util\prepare_program_sd.py C:\path\to\program.bin --image build\program-sd.img --hps C:\path\to\terasic.img
```

A bare drive letter is checked to be a removable, non-system disk whose
layout can boot the board: an MBR partition table, an HPS `0xA2` partition,
and the drive itself being FAT partition 1. `C:` is always refused as a card
target, before any Windows disk query. The layout check uses Windows'
partition list; run as administrator to also check the raw MBR entry order.
A staging directory path skips the physical disk checks. The FPGA
image defaults to `build\fpga.rbf` (`--fpga-image` overrides it), and
`--bringup` installs just `build\bringup.rbf` and the ARM script for
[board bring-up](#steps). The diagnostic program is in the bitstream's boot
ROM, so it needs no separate `program.bin`. Add `--overwrite` to update
existing boot files (such as Terasic's `u-boot.scr`, which is first saved as
`u-boot.scr.terasic`) or replace an image. `--dry-run` reports the detected
layout, input files, tools and planned writes without changing the card or
creating an image. It cannot test that the card will accept writes.

#### Bring-up card recovery

If the card has a drive letter but the layout check fails, **back up the
card** and use an Administrator PowerShell. Pass the target drive letter
explicitly and an uncompressed Terasic card image (or a raw dump of its
`0xA2` partition). Install a version of
[Raspberry Pi Imager](https://www.raspberrypi.com/documentation/computers/imager.html)
that supports `--cli` on Windows. If `rpi-imager.exe` is not on `PATH`, pass
its full path with `--imager`:

```powershell
python util\prepare_program_sd.py --bringup D: --reimage-from "C:\path\to\terasic.img" --dry-run
```

Confirm the disk number, model and size in the preview, then rerun without
`--dry-run`. If the layout already passes, this only copies the FPGA image
and script. Otherwise it **erases the entire selected card** and writes a
64 MiB bring-up image with FAT32 as MBR entry 1, the recovered HPS boot data
in entry 2 (`0xA2`), and the diagnostic FPGA image already installed. The
rest of the card stays unallocated. If the card has no drive letter at all,
restore the uncompressed Terasic disk image with a disk imager first and use
the letter Windows assigns.

#### Update existing boot files

To refresh an already-prepared FAT volume without touching `boot.scr`, the
program, or supporting files, use `--update-fat`. It installs the RISC-V
`u-boot.img`, the FPGA image as `fpga.rbf` and the ARM `u-boot.scr`. Use `--update-program` to
replace just `program.bin` when the existing boot script already loads it:

```powershell
python util\prepare_program_sd.py --update-fat E: --overwrite
python util\prepare_program_sd.py C:\path\to\program.bin --update-program E: --overwrite
```

These copy modes do not touch the partition table, HPS bootloader, or Linux
root filesystem. All modes except `--update-program` need `mkimage`; building
a disk image (including recovery) also needs mtools.

Use `--payload` to install a program with its own RISC-V `boot.scr` and any
supporting files. Put them in a dedicated directory laid out as they should
appear on the FAT partition. The installer preserves subdirectories and adds
the common boot files; don't include `fpga.rbf`, `u-boot.img`, or the ARM
`u-boot.scr` in the payload. It doesn't remove files from previous installs.

```powershell
python util\prepare_program_sd.py --payload build\my-program --overwrite --dry-run
python util\prepare_program_sd.py --payload build\my-program --overwrite
```

The card defaults to `D:`; use `--card E:` to change it. Omit `--overwrite`
to refuse to replace existing files.

For manual launch instead of autoboot, copy the binary to the FAT partition of
a card that already boots RISC-V U-Boot. With no `boot.scr`, U-Boot leaves a
console prompt; on the starter card, interrupt autoboot to bypass its echo
script. For a raw RV32 bare-metal program linked to run at `0x10000000` with
its entry at the first byte (the repository's `sw/common/ld/ddr3.ld` and
`sw/common/crt0.s` convention):

```text
fatls mmc 0:1
fatload mmc 0:1 0x10000000 program.bin
go 0x10000000
```

Run `go` only after `fatload` succeeds. For automatic boot, use the same commands
in a script guarded by `if fatload ...; then go ...; fi`, as in
`sw/uboot/echo.cmd`, and wrap it with
`mkimage -A riscv -O u-boot -T script -C none -d boot.cmd boot.scr`.
The `.bin` is a flat image (use `riscv-none-elf-objcopy -O binary` on a
correctly linked ELF), not an arbitrary executable. Match the load and entry
addresses to the link layout, stay within the DDR3 window, and leave room for
the stack and U-Boot's working memory. An ELF or Linux image needs its own
loader or boot procedure. See [SD boot image format](#sd-boot-image-format)
for raw-sector boot and why payloads at the DDR3 base should go through U-Boot.

The checked-in HDL includes the generated LoanIO interfaces alongside the
existing DDR3 IP. Full Platform Designer regeneration with Quartus 25.1
on Windows needs the WSL-backed Nios II tools for the HPS DDR sequencer.
### Run firmware with a UART console (Verilator)

Install GNU Make and a native GCC/Clang C++17 compiler (MinGW-w64 GCC on
Windows, not the RISC-V cross-compiler). The Python scripts call
`util/tool_env.py` at startup, which puts Git's `usr\bin`, the xPack build
tools, the Questa-bundled GCC, xPack MinGW/RISC-V GCC and the local U-Boot
tools on `PATH` in the required order when they are installed in their
standard locations, so no manual `PATH` setup is needed. Run
`python util/tool_env.py` to list the directories it found.
In addition to the firmware build
tools, the simulator needs the Quartus simulation libraries. If Quartus isn't
on `PATH`, pass `--sim-lib` with the path to Quartus's `eda\sim_lib` directory.

Build the simulator once, then pass it a raw bare-metal binary:

```powershell
python util\build_soc_sim.py
python util\run_soc_sim.py C:\path\to\program.bin
```

The boot ROM returns one word per fetch. DDR3 instruction fetches hit the
core's own L1I, which returns whole 16-byte lines that the core consumes
natively (`FETCH_LINES=1`). Cacheable DDR3 loads may issue early, ahead of the
ROB head, into the pipelined L1D. The core's
post-commit store buffer (4 entries) covers the cacheable DDR3 window
`0x10000000`-`0x2EFFFFFF`; MMIO stays outside it, and MMIO accesses wait for
the buffer to drain.

To compare configurations, build additional simulators in separate directories
with extra Verilog defines, and select one with the launcher's `--simulator`:

```powershell
python util\build_soc_sim.py --out build\soc-sim-nosb -D DE10_STORE_BUFFER_BYTES=0
python util\run_soc_sim.py program.bin --simulator build\soc-sim-nosb\soc_sim.exe
```

The binary must start at DDR3 address `0x10000000` and be no larger than 8 MiB
so it does not overwrite `boot.scr`. The launcher needs U-Boot's `mkimage` and
mtools (`mformat` and `mcopy`); it uses the copies under `build\uboot` from
`util/build_uboot.sh` automatically, or falls back to `PATH`. It creates a temporary SD card image,
boots it through SPL and U-Boot, and removes the image when the simulator exits.
The terminal is the UART console. To try it with the repository's echo program,
run `make sw` and pass `build\sw\tests\ddr3\10_uart_echo.bin` to the launcher.

The first run is slow in RTL simulation. The launcher caches a checkpoint in
`build\soc-sim` just before U-Boot's first FAT read. Later runs, even with a
different program, resume there and load from the new SD image. A change to the
simulator, SPL, or the card's pre-FAT contents bypasses the old checkpoint.
Use `--cold-boot` to run the full boot chain without the cache. On a resumed
run, `--cycles` counts from the checkpoint.

To skip SD boot entirely, use `--preloaded`. The simulator copies the raw
binary into DDR3 at `0x10000000`; a small on-chip boot program jumps there.
This mode does not require `mkimage`, mtools, or a checkpoint. Run `make sw`
to build the default boot program, or pass `--boot-rom` to use a custom one.

```powershell
python util\run_soc_sim.py build\sw\tests\ddr3\10_uart_echo.bin --preloaded
```

On Windows, the launcher opens a window that shows the 640x480 HDMI output.
Pass `--nodisplay` to run headless. When invoking `soc_sim.exe` directly, the
window is off unless you pass `--display`. The runner rebuilds the image from
the scanout pins with or without the window, so this choice does not change
the boot checkpoint. The window refreshes at most about 30 times a second and
shows black until the firmware enables scanout. When the run ends, the window
stays open until you close it; closing it earlier stops the simulation.
`build\sw\tests\ddr3\11_display_demo.bin` draws color bars and a bouncing box
with double-buffered page flips:

```powershell
python util\run_soc_sim.py build\sw\tests\ddr3\11_display_demo.bin
```

RTL simulation runs at about 0.2% of real time (roughly 150k core cycles per
second on a desktop PC), so one 60 Hz frame takes several seconds.
For a quicker echo smoke test without U-Boot, use the small `bootloader_sd`
test loader in place of the default ROM:

```powershell
make uart-echo-sd
.\build\soc-sim\soc_sim.exe --sd-image build\sw\tests\ddr3\10_uart_echo.img `
  +boot=build\sw\bootloader\bootloader_sd.bin
```

The echo firmware prints `> ` and sends typed input back through the SoC's
UART. Use Ctrl+C to stop. Input can also come from a pipe; stdout carries UART
bytes. Use `--cycles N` for a bounded run in automation; add `--nodisplay`
when using the launcher so it exits at the limit on Windows. The **Run: SoC
simulator (UART echo)** VS Code task builds and launches this example.
After building, `python dv\verilator\check_uart_echo.py` checks SD boot and
round-trip UART I/O with piped input, including a multi-sector payload.

Tests can still use their own smaller firmware: pass `+boot=<on-chip.bin>`
to override the default SPL in the Verilator runner, or use the existing boot
RAM initialization override in SVUnit. For debugging without SD boot use
`+boot=build\sw\bootloader\bootloader_preloaded.bin --ddr <program.bin>`.
The runner models a native-mode SD card backed by the `--sd-image` file
(1- and 4-bit; writes change only the in-memory copy), grants it to the FPGA at reset, and models
the DDR3 Avalon port, not DRAM timing. It connects the UART console stream
(the serial console on hardware) to stdin and stdout.

## Large programs

### CoreMark

The benchmark uses the pinned, unmodified [EEMBC CoreMark](https://github.com/eembc/coremark)
workload with the DE10-Nano UART and timer port. First run **Build: SoC simulator
(Verilator)** and **Build: Firmware** in VS Code. Then use **Tasks: Run Task**:

| Task | Expected wall-clock time (measured on `41831fca8d69`) |
| --- | --- |
| **CoreMark: Smoke (1 iteration)** | About 35 seconds |
| **CoreMark: Performance (450 iterations)** | About 80-85 minutes |
| **CoreMark: Validation (450 iterations)** | About 80-85 minutes |

Each task builds its binary, preloads it into DDR3 without U-Boot or a display
window, and stops at `CoreMark finished`. Results appear in the terminal and
in `<mode>-<iterations>.log` under `build\sw\benchmarks\coremark\`, along with
the simulator's SHA-256 and elapsed wall time. Copy logs you want to keep before
rerunning the same task or rebuilding firmware. The first CoreMark build needs
Git and network access; set `RISCV_GCC` or pass `--gcc` if GCC isn't found.

The same tasks can be run from PowerShell:

```powershell
python util\build_coremark.py --run-cycles 7000000
python util\build_coremark.py --iterations 450 --run-cycles 800000000
python util\build_coremark.py --mode validation --iterations 450 --run-cycles 800000000
```

Omit `--run-cycles` to build without running. The binary can also be passed to
`util\run_soc_sim.py` with `--nodisplay` to load it via U-Boot. Both seed sets
use the standard 2,000-byte workload and measure **guest** time using the 50 MHz
`time` CSR. The 10-second minimum warning (and consequently `Errors detected`)
is expected for the smoke test, but CRC errors are not.

The 450-iteration wall-clock estimates are based on about 10.6 guest seconds
at roughly 150,000 simulated core cycles per wall-clock second. For a
reportable score, verify that both full runs meet the 10-second guest minimum
and validate their CRCs. Keep each run below 85 guest seconds so the 32-bit
tick interval does not overflow.

The baseline used the RTL in SoC commit `41831fca8d69` (core `378a74690b76`).
The simulator was built before the RTL was committed; its executable SHA-256 is
`f689bc37487431f9c6dd921b6fb91e421ac24eb9588b13c708f97f608076e4b6`.
The workload ran bare-metal in M-mode (Sv32 inactive) from DDR3, using xPack
GCC 15.2.0 with `-O2 -march=rv32imc_zicsr -mabi=ilp32` and one context.
For future rows, describe the design changes and note any benchmark
configuration changes.

### Doom

#### Run Doom on the board

Reuse a bootable Terasic microSD card with FAT32 as MBR partition 1 and the
stock HPS preloader and ARM U-Boot in the `0xA2` partition. No formatting or
USB-Blaster is needed. If the card is blank or fails the layout check, use
[card recovery](#bring-up-card-recovery) first.

The [DoomGeneric](https://github.com/ozkl/doomgeneric) submodule supplies the
GPL-licensed engine, not the game data. Supply your own Doom-compatible IWAD
up to 32 MiB, such as `freedoom1.wad` from [Freedoom v0.13.0](https://github.com/freedoom/freedoom/releases/tag/v0.13.0).
WAD files are ignored by Git and are not needed to compile the engine.

From the repository root, with the [firmware build tools](#building-firmware),
Quartus, U-Boot's `mkimage`, and mtools (`mformat`, `mcopy`) on `PATH`:

```powershell
git submodule update --init --recursive
make fpga BOOT_ROM=spl
make fpga-rbf
make doom-sd "WAD=C:\path\to\freedoom1.wad"
```

Skip the FPGA build if you already have this design's normal `build\fpga.rbf`
with SPL, not `build\bringup.rbf`. If Quartus isn't on `PATH`, pass
`QUARTUS_BIN=C:/altera/25.1std/quartus/bin64/` to both FPGA commands.
`make doom-sd` builds the payload and also creates `build\sw\doom\doom-sd.img`.
Do **not** write that image over a working Terasic card: it omits the HPS
bootloader unless you pass `HPS=<file>`. Instead, insert the card into the PC
and install the files on its existing FAT partition:

```powershell
python util\prepare_program_sd.py --doom --dry-run
python util\prepare_program_sd.py --doom
```

The target defaults to `D:`; use `--doom E:` for a different drive. Confirm the
target and planned files in the preview. `--doom` replaces the common boot
files and Doom payload, backs up the original Terasic `u-boot.scr` when
present, and leaves the partitions unchanged.

Eject the card, insert it with power off, and connect HDMI and the mini-USB
**UART** port next to Ethernet. Set SW10 switches 1–5 to **ON, OFF, ON, OFF,
ON** (MSEL[4:0] = `01010`); switch 6 is unused. On SW10, the slider toward the
printed **ON** mark is `0`, and toward **OFF** is `1`. Install pySerial
(`python -m pip install pyserial`) and open the console before powering on:

```powershell
python -m serial.tools.miniterm COM3 115200
```

Replace `COM3` with the COM port Windows assigned. Expect the HPS handoff
banner, RISC-V SPL and U-Boot, then `boot.scr` loading `doom.bin` and
`doom/game.wad` into DDR3. On a stock Terasic card a raw MMC read error from
SPL is expected if it continues into RISC-V U-Boot: SPL falls back to
`u-boot.img` on FAT. If U-Boot reports `Reading file would overwrite reserved
memory` for the IWAD, make sure the card is booting the updated U-Boot;
older builds reserved 16 MiB of stack space and blocked the IWAD load.

Doom shows its title screen on HDMI. On the UART terminal, use `w`/`s` to
move, `a`/`d` to turn, `f` to fire, `e` or Space to use, `q` or Esc for the
menu, and Enter to select. Terminal key repeat extends a held key. Audio,
saves, and persistent configuration are not supported.

#### Run Doom in the simulator

Preload the executable and IWAD to skip SD card loading:

```powershell
make doom-sim-image WAD=path/to/freedoom1.wad
python util\run_soc_sim.py build\sw\doom\doom-ddr.bin --preloaded --boot-rom build\sw\doom\sim-boot.bin
```

The Doom simulator boot ROM advances to the built-in first demo after two
title-screen frames when the IWAD contains `DEMO1`. It also enables Doom's
single-tic mode, so each frame advances the game by exactly one tic regardless
of simulation speed and runs are repeatable. SD boot keeps the normal
title-screen delay and real-time pacing.

The port centers the 320x200 image doubled to 640x400 on HDMI and presents
each frame with a page flip at vertical blank. The simulator uses the same
UART controls as the board.

See [Profiling](#profiling) to record per-frame performance data from a
Doom run.

### Linux and OpenSBI

For normal Linux processes the RV32 standard is [Sv32](https://docs.riscv.org/reference/isa/priv/supervisor.html): Linux gives each process a page-table root in `satp`, so the same virtual addresses can map to different physical pages. Sv32 supports 4 KiB pages and 4 MiB megapages. Bare-metal binaries still use physical addresses.

Linux 6.12 reached the initramfs launcher in Verilator with the earlier nine-source PLIC design. The current twelve-source design has also reached the launcher and mounted the SD card's FAT partition on the physical board. Running SD-backed apps still needs board verification. The pieces are:

1. The core translates S/U-mode instruction fetches and data accesses before the physical caches and bus. It uses an 8-entry instruction TLB and a 32-entry data TLB, a shared data-bus page-table walker, and precise page faults with supervisor trap delegation. `SFENCE.VMA` and writes to `satp` invalidate both TLBs. ASID is fixed at zero, and Svade leaves accessed/dirty bit updates to software.
2. OpenSBI 1.7 (`generic` platform, `fw_jump`) runs in M-mode at `0x1000_0000` with the device tree embedded, uses the CLINT for the timer and IPIs and the 16550 for its console, emulates misaligned accesses, and enters the kernel in S-mode at `0x1040_0000` ([kernel boot requirements](https://docs.kernel.org/arch/riscv/boot.html)).
3. Linux 6.12 (tinyconfig plus `sw/linux/de10nano.config`) runs without an FPU and uses SBI earlycon, then the 8250 driver on `ttyS0` with its receive interrupt through PLIC context 1. Its libc-free initramfs launcher mounts the FAT boot partition and can start the RV32IMAC/ILP32 soft-float Doom and Bad Apple apps from it.

`sw/linux/de10nano.dts` describes the platform: `riscv,clint0`, `sifive,plic-1.0.0` with M- and S-mode contexts, the `ns16550a` UART, 496 MiB of DDR3, native SD host, HDMI DRM controller, and SiFive-compatible PIO SPI connected to an external W5500 module. The PLIC has twelve sources; the SPI controller and W5500 use sources 8 and 9, the SD host 10, HDMI 11, and the keys (`altr,pio-1.0` GPIO with a `gpio-keys` node for KEY1) 12. The timebase and peripheral clock are 50 MHz.

To build, put `linux-6.12.x/` and `opensbi-1.7/` source trees in a work directory (outside OneDrive on Windows, for example `C:\tmp\rvlinux`) and run `util/build_linux.sh <work-dir>` from the repository root in Linux or MSYS2. In addition to the base kernel, the script stages and builds the in-tree SD host and HDMI DRM drivers, plus the upstream SiFive SPI and W5500 drivers. It needs the RISC-V bare-metal toolchain, `ld.lld`, `make`, `gcc`, `bison`, `flex`, `bc`, `perl` and `cpio`. The build outputs are in `build/linux/out`, including `linux-ddr.bin` (OpenSBI at offset 0, kernel at 4 MiB), and FAT boot files. `python dv/verilator/check_linux.py` boots the simulator image and checks the serial launcher/echo.

To boot from a prepared board card, build the soft-float apps and stage the boot files, then use the existing safe FAT installer (replace `E:` with the card's drive letter):

```powershell
python util\build_linux_apps.py --stage
python util\prepare_program_sd.py --payload build\linux\out\sd --card E: --overwrite
```

The last command installs files on the FAT partition; it does not repartition
the card or create an ext4 root. The RISC-V U-Boot `boot.scr` loads OpenSBI
and Linux from FAT. OpenSBI passes its embedded device tree to Linux. In the UART launcher,
type `doom` or `badapple` to run the corresponding app. Staging with `--apps`
installs all four converted `badapple-*.mono` clips in the FAT root. Add `freedoom1.wad`
there separately. Doom needs `/dev/dri/card0` and is controlled from the UART (`w`/`s`
move, `a`/`d` turn, `f` fires, `e` or Space uses, `q` opens the menu, Enter
selects, Ctrl-C exits).
An external W5500 module on GPIO header JP1 is required for Ethernet; it is not
the onboard RJ45 connector. Linux currently starts with an initramfs, not a
persistent root filesystem or package manager.

#### Linux HDMI apps

Linux Doom and a silent **Bad Apple!!** player live in `sw/linux/apps`. Both
use the new single-CRTC, 640x480 RGB565 HDMI DRM/KMS driver and page flips. They
cannot be run on the older UART-only kernel image. Run them in the foreground from the UART launcher with
permission to open and become DRM master on `/dev/dri/card0` (set `DRM_DEVICE`
if it has another name). They do not change VT mode and attempt to restore the
previous scanout on normal exit or Ctrl-C.

The simplest build, on Windows or Linux, is `python util\build_linux_apps.py`
(optionally `doom` or `badapple`, and `--stage` to also run
`make_linux_sd_payload.py --apps`). It puts the repository's `make` and Git
tools on PATH and uses `zig cc` as the RV32IMAC/ILP32 musl compiler with zig's
bundled DRM UAPI headers. It uses `zig` and `ffmpeg` from PATH, or installs
them with pip into `build/linux/tools` (ziglang 0.15.2 and imageio-ffmpeg).

To call make directly, use a Linux userspace cross-compiler (not `riscv-none-elf-gcc`) and
installed DRM UAPI headers, e.g. from `libdrm-dev` or a target SDK. Set
`DRM_INCLUDE` to the directory containing `drm.h` and `drm_fourcc.h` if needed.
There is no libdrm runtime dependency. The core has no FPU, so build soft-float
(`ilp32`). Bad Apple is integer-only, and Doom's soft-float build uses software
floating point where needed. A hard-float (`ilp32d`) libc would fault on this
core:

```sh
LDFLAGS=-static make -C sw/linux/apps \
  CC='riscv32-linux-musl-gcc -march=rv32imac_zicsr_zifencei -mabi=ilp32'
```

The wrapper uses the same `zig cc -target riscv32-linux-musl -mcpu=generic_rv32+m+a+c+zicsr+zifencei -mabi=ilp32`
as `CC`, with `DRM_INCLUDE=<zig>/lib/libc/include/any-linux-any/drm`.

Copy `build/linux/apps/doom` and `build/linux/apps/badapple` to the target. Launch
`./doom -iwad freedoom1.wad -nosound` with a Doom-compatible IWAD such as
[Freedoom Phase 1](https://freedoom.github.io/). UART controls: `w`/`s` move,
`a`/`d` turn, `f` fires, `e` or Space uses, `q` opens the menu, Enter selects,
and Ctrl-C exits. Serial terminals send characters rather than key-up events,
so holding a key relies on terminal repeat.

The Linux apps build uses host `curl` and `ffmpeg` to download
[Shawn Hwang's silent Bad Apple!! remake](https://shawn-hwang.github.io/Bad-Apple-3D/)
and convert it to four raw monochrome clips in `build/linux/apps`. The source
WebM is cached there and is not copied to the card. To build just the player
and clips, run `python util\build_linux_apps.py badapple`.

| UART launcher command | Framebuffer | Target |
| --- | --- | --- |
| `badapple native15` | 640×480, no scaling | 15 fps |
| `badapple native30` | 640×480, no scaling | 30 fps |
| `badapple 2x15` (also `badapple`) | 320×240, FPGA 2× scaling | 15 fps |
| `badapple 2x30` | 320×240, FPGA 2× scaling | 30 fps |

All four use the same 640×480 HDMI timing. Rebuild Linux for the updated
launcher and DRM driver. On a system with a shell, the equivalent manual
invocation is, for example, `./badapple 2x 30 badapple-2x30.mono`. The player
loops until any key is pressed on the UART (Ctrl-C also works), skips late
frames instead of slowing down, and reports completed flips, skipped frames,
loop count, and achieved fps at exit, plus the worst draw and flip times and
how often its background SD reader (a 64-frame ring, filled before playback
starts and reported as SD KB/s, that hides readahead stalls) ran dry. No runtime video decoder or sound
support is needed.

The board boot path loads RISC-V U-Boot, OpenSBI and Linux from FAT into an
initramfs launcher; physical-board validation is pending. The native SD driver is interrupt-driven PIO with
single-block transfers. KEY1 is a `gpio-keys` input (`BTN_0`). The display is supported through DRM/KMS with an fbcon
text console: kernel messages and the launcher's output appear on both the UART and HDMI, and Doom input is from UART rather than keyboard.
Ethernet uses a GPIO-attached W5500 with a PIO SiFive-compatible SPI controller
(not the board's HPS-connected RJ45); it requires an external 3.3 V W5500 module.
There is no persistent ext4 root, network configuration utility, or package
manager yet. Linux has no RERI driver, so error records need a small platform
driver or must be read from M-mode firmware. Other platform gaps:
- SD data CRC16 is captured but not checked.
- There is no ECC on DDR3 or on the FPGA memories.

### U-Boot

U-Boot v2025.10 and its SPL are the standard boot path: SPL is the default
boot ROM and U-Boot loads programs from the SD card. See
[U-Boot second stage](#u-boot-second-stage) for the board port and how to
rebuild it.

## Small custom programs

`make sw` builds every program below into `build/sw/<directory>/` as an ELF
and a flat `.bin`. Programs in `sw/tests/onchip` and `sw/bootloader` run from
the boot RAM (`sw/common/ld/onchip.ld`). Programs in `sw/tests/ddr3` and
`sw/apps` are linked at `0x10000000` (`sw/common/ld/ddr3.ld`) and are loaded
by U-Boot, `bootloader_sd`, or the simulator's `--preloaded` mode. Most early
tests report progress on the LEDs; newer ones use the UART console.

### Bring-up diagnostic

`sw/tests/onchip/05_bringup.c` is the first program to run on new hardware.
`make fpga BOOT_ROM=bringup` (or `make fpga-swap-rom BOOT_ROM=bringup` after a
compile) builds it into the boot ROM. It checks the boot RAM, the CLINT timer
and the UART registers, shows the HDMI test pattern, then offers a console
menu of HDMI, LED/key, SD card, DDR3 and DDR3 frame-buffer tests on the
serial console. On the board, copy its RBF (`build\bringup.rbf`) to the card
as `fpga.rbf`; the ARM boot script loads it and grants the console. See
[Board bring-up](#board-bring-up) for the LED codes and the bring-up steps.

### On-chip tests (`sw/tests/onchip`)

| Program | What it does |
| --- | --- |
| `00_led123.c`, `led_123.c` | Writes 1, 2, 3 to the LEDs; the simplest smoke test |
| `01_debug.c` | Writes 8- to 64-bit values to the DEBUG RAM and reads them back |
| `02_debug_sweep.c` | Fills and checks the start and end of the DEBUG RAM |
| `03_sdcard.c` | Initializes the SD card in 4-bit mode and checks the signature of sector 0 |
| `04_ddr3_sweep.c` | Writes and checks the first and last words of DDR3 |
| `05_bringup.c` | Hardware bring-up diagnostic (above) |
| `09_framebuffer.c` | Flips a small RGB565 image onto HDMI, checking the cache clean, the FRONT register and scanout underflow |

### DDR3 tests (`sw/tests/ddr3`)

| Program | What it does |
| --- | --- |
| `05_soft_float.c` | Prints software floating-point results with `printf` |
| `06_uart_interrupt.c` | Echoes UART input from a machine-mode PLIC interrupt handler |
| `07_ras.c` | Exercises error reporting: access faults, RERI records and their PLIC interrupts |
| `08_cache_stress.c` | Runs code and data larger than the L1s and L2 to stress fills, writebacks and flushes |
| `10_uart_echo.c` | Prints `> ` and echoes UART input; the default SD and simulator smoke test |
| `11_display_demo.c` | Draws color bars and a bouncing box on HDMI with double-buffered page flips |
| `12_smode_uart_interrupt.c` | Handles the UART interrupt in supervisor mode through PLIC context 1 |

### Applications (`sw/apps`)

| Program | What it does |
| --- | --- |
| `add`, `debug` | Minimal arithmetic programs that store a result to memory |
| `blinky` | Counts on the LEDs |
| `timer` | Steps a Fibonacci sequence on the LEDs once a second using the `time` CSR |
| `ddr3_test` | Writes a few DDR3 words and shows them on the LEDs |
| `demo` | Shows the push buttons on the LEDs and a moving pattern (KEY0) or noise on HDMI |
| `demo_uart` | UART and `printf` output test |
| `dungeon_crawler` | Start of a text adventure over the UART |

### Boot loaders (`sw/bootloader`)

| Program | What it does |
| --- | --- |
| `bootloader_sd.c` | Loads a `mkimage` payload from raw SD sector `0x100` into DDR3, checks its CRCs and runs it (see [SD boot image format](#sd-boot-image-format)) |
| `bootloader_preloaded.c` | Jumps straight to `0x10000000`, for programs the simulator preloads into DDR3 |
| `bootloader_sdtest.c` | Finds `BLINKY.BIN` on a FAT32 card, loads it to DDR3 and runs it |
| `bootloader.c` | Older SD card and DDR3 self-test with an on-screen console |

The Doom simulator boot ROM and the CoreMark and Linux images are built by
their own scripts; see [Large programs](#large-programs).
