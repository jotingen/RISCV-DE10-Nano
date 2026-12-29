# RISC-V SoC on the DE10-Nano FPGA

This project implements a 32-bit RISC-V system-on-chip on the DE10-Nano FPGA. An RV32IMAC core with Sv32 virtual memory and M/S/U privilege modes uses Wishbone to access on-chip memory, cached DDR3, and peripherals: a 16550-compatible UART, the display and SD card on an Arduino shield, and GPIO. The board boots bare-metal programs and U-Boot from the SD card, and OpenSBI plus Linux boot to a UART terminal in simulation.

Long-term goals are to boot Linux from the SD card on the board and run Doom using game data stored on the card.

![Life](docs/life.gif)

## Contents

1. [Performance and design history](#performance-and-design-history)
2. [SoC architecture](#soc-architecture)
3. [Programming the SoC](#programming-the-soc)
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
   sequencing. The most recent full Quartus fit of this design at 75 MHz has
   −0.394 ns worst setup slack, so it does not yet meet timing; CoreMark has
   not been re-measured for it.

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
 ddr3_line_arb <-- display DMA      |-- CLINT, PLIC, RERI (soc_sys.sv)
     |                              |-- LED, keys, DEBUG RAM, DDR3CNTL
 ddr3.sv (100 MHz Avalon)           |-- display / framebuffer (shield)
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

The caches use M10K block RAM and 16-byte lines. The L1s are part of the sv-riscv core (`riscv_cache`, enabled with `CACHE_BASE`, `CACHE_BYTES`, `L1I_LINES` and `L1D_LINES` in `de10_cpu.sv`) and cover DDR3 at `0x10000000`-`0x13FFFFFF`. The L2 is in `hw/rtl/mem/cache/`:

| Cache | Size | Organization |
| -- | -- | -- |
| L1I | 8 KB | in-core, direct-mapped, read-only, pipelined |
| L1D | 8 KB | in-core, direct-mapped, write-back, write-allocate, byte writes, pipelined |
| L2 | 256 KB | unified, 4-way, pseudo-LRU, write-back |

The core's L1 line ports go to `cache_hier`, which holds the L2, sequences flushes and cleans (core L1s first, then the L2), and connects the L2 to `ddr3.sv`, which only converts line reads and writes into Avalon requests in the 100 MHz memory clock domain. The L2 is 16 times the combined L1 size, in the usual 8–16x range. See [Performance](#performance-and-design-history) for per-design CoreMark, resource and timing results.

Load latency in core cycles, from the cycle the CPU presents the request to the cycle its Ack is visible. The L1 rows are from the Doom profile's latency histograms; the rest are read from the state machines:

| Case | Cycles | At 75 MHz |
| -- | -- | -- |
| L1 hit | 3 | 40 ns |
| L1 miss, L2 hit | 5–8 | 67–107 ns |
| L1 miss with a dirty L1D victim, L2 hit | 9–16 | 120–213 ns |
| L2 miss (estimate: DDR3 clock crossing both ways plus the HPS controller's read latency) | 22–32 | 293–427 ns |
| L2 miss with a dirty L2 victim | add 4–6 | add 53–80 ns |
| UART or SD card register read through `wb_cdc` | 8–11 | 107–147 ns |
| UART or SD card register write (posted) | 2 | 27 ns |

The L1s are pipelined: they accept a new request every cycle while requests hit, return responses in order, and keep accepting requests behind a miss. The `dv/ddr3` random-traffic tests, which use a small simulated DDR3 latency, average 3.0 to 5.9 cycles per access because their random addresses miss far more often than real code. In simulation each DDR3 miss takes about 300 core cycles, because the DDR3 model is slow; this only affects simulation time.

### Clocks and reset

| Clock | Source | Frequency | Logic |
| -- | -- | -- | -- |
| `clk` | `core_pll` from `FPGA_CLK1_50` | 75 MHz (`CORE_CLK_FREQ`) | CPU, caches, on-chip RAM, bus, CLINT, PLIC, LEDs, keys |
| `periph_clk` | `FPGA_CLK2_50` | 50 MHz | UART, shield SPI (display, SD card), `mtime` timebase |
| `DDR3_CLK` | Qsys PLL from `FPGA_CLK1_50` | 100 MHz | DDR3 Avalon port |

The UART and SD card buses cross into `periph_clk` through `wb_cdc` bridges (`hw/rtl/prim/`), so peripheral baud rates and SPI clocks do not change with the core clock. Writes through a bridge are posted: they are acknowledged the cycle after they are accepted, and an Err from the peripheral is dropped. Reads wait for the peripheral, about 8 to 11 core cycles, with one read in flight. Peripheral error events, the UART interrupt and the `mtime` tick cross through synchronizers. `mtime` keeps counting at exactly 50 MHz, which requires the core clock to be at least 50 MHz. The three clock groups are declared asynchronous in `DE10Nano.sdc`.

`KEY[0]` or loss of PLL lock asserts reset in both domains at once. Reset is released once the PLL has been locked for 1024 cycles of `periph_clk`: the peripheral domain comes out of reset 3 cycles later and the core domain after a further 6 core cycles, so the bridges are ready before the CPU fetches its first instruction.

Simulation drives the core at 66.7 MHz and the peripheral clock at 50 MHz with an unrelated phase. Define `CORE_CLK_HPERIOD` (half-period in 0.5 ns units; default 15) to run the SoC tests at another core speed.

### UART

The UART is a 16550A-compatible register model (`hw/rtl/periph/uart/uart.sv`), so it works with the standard `ns16550a` drivers in U-Boot and Linux and with `earlycon=uart8250,mmio32,0xc3040000`. Registers are 8 bits wide on a 4-byte stride (`reg-shift = <2>`, `reg-io-width = <4>`): RBR/THR/DLL `0x00`, IER/DLM `0x04`, IIR/FCR `0x08`, LCR `0x0C`, MCR `0x10`, LSR `0x14`, MSR `0x18`, SCR `0x1C`. Offsets from `0x20` return a bus error.

- 16-byte transmit and receive FIFOs with FCR resets and receive trigger levels 1, 4, 8 and 14, receive timeout, and per-character parity, framing and break flags.
- 5 to 8 data bits, none/even/odd/stick parity, 1 or 2 stop bits, and break transmission.
- IIR interrupt priorities (line status, received data, timeout, THR empty, modem status); the interrupt is PLIC source 1.
- MCR loopback, MSR with CTS (DSR and DCD read as asserted). Transmit waits for CTS; RTS is deasserted while the receive FIFO is full. A write to a full THR stalls the bus until there is room.

One bit lasts `divisor` 50 MHz cycles rather than the 16550's `16 * divisor`, so describe the reference clock as 800 MHz (`clock-frequency = <800000000>`): 115200 baud uses divisor 434. A divisor of 0 stops the receiver and transmitter.

### SD card

The shield's SD card slot shares its SPI bus. `hw/rtl/periph/sdcard/sdcard.sv` sends commands and transfers 512-byte blocks; U-Boot's MMC driver (`sw/uboot/mmc.c`) and `sw/lib/sdcard.c` use it to read raw sectors and FAT partitions (see [SD boot image format](#sd-boot-image-format)). Writes are not supported.

### Display

A Waveshare 480x320 ILI9486 touch shield in the Arduino header is driven over SPI. The display controller presents a DDR3 framebuffer (RGB565 or XRGB8888) to the panel by DMA; see [Device Register Mapping](#device-register-mapping).

### GPIO

`hw/rtl/periph/gpio/led.sv` drives the eight board LEDs, and `keys.sv`
debounces the board push buttons for software to read. `KEY0` also resets the
SoC (see [Clocks and reset](#clocks-and-reset)).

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
- **PLIC** (`0x0C00_0000`, `plic.sv`): SiFive layout (priority at `+4*id`, pending at `+0x1000`, enable at `+0x2000`, threshold at `+0x200000`, claim/complete at `+0x200004`), two contexts, 7 sources, priorities 0 to 7. Sources: 1 UART; 2, 3 and 4 the hart RERI bank's low, high and platform signals; 5, 6 and 7 the SoC RERI bank's low, high and platform signals. Context 0 drives the M-mode external interrupt (MEIP); context 1 (enable at `+0x2080`, threshold at `+0x201000`, claim/complete at `+0x201004`) drives the S-mode external interrupt (SEIP), which M-mode delegates with `mideleg`. A claim from either context takes the source.
- **RERI banks** (`0xC600_0000` hart, `0xC600_1000` SoC; sv-riscv `riscv_reri`). Each bank asserts the signal chosen in its `control_0` (all off at reset) while its record is valid. Clear a record by writing `0x00030000` to `control_0 + 4` (`sinv`/`srdp`) and then complete the PLIC claim.

The UART interrupt goes through the PLIC, so firmware must enable it in the UART's IER and enable PLIC source 1 (see `sw/tests/ddr3/06_uart_interrupt.c`; `12_smode_uart_interrupt.c` handles it in S-mode through context 1). `sw/tests/ddr3/07_ras.c` exercises the whole path: it triggers an access fault, reads the hart record, takes the PLIC interrupt, clears the record, and checks the SoC bank and status registers. `sw/include/riscv.h` defines the register addresses.

### Repository layout

```
hw/                 hardware
  rtl/              board-independent RTL
    soc/            bus decoder, Wishbone package, RAS (PLIC, SoC RERI)
    periph/         UART, SD card, SPI, display, GPIO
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

Run `make fpga-rom` before building `hw/boards/de10nano/quartus/DE10Nano.qpf` in the Quartus GUI so the on-chip boot RAM has its firmware image. `make fpga` and the VS Code analysis and full synthesis tasks prepare the ROM automatically. The board top is `hw/boards/de10nano/rtl/top.sv`; no Scala generation step is needed. The Verilator board build uses `hw/boards/de10nano/de10nano.f` with `SIM` defined and the Quartus simulation libraries.

Build with Quartus Prime Lite 25.1 Standard: run `make fpga` (or `quartus_sh --flow compile DE10Nano -c DE10Nano` from `hw/boards/de10nano/quartus/`), or use the VS Code **Synthesize** tasks with Quartus on `PATH`. The core clock is set by `CORE_CLK_FREQ` in `top.sv` (see [Clocks and reset](#clocks-and-reset)); the core's multiplier (2 cycles) and divider (17 cycles) are multicycle units, described in the [sv-riscv README](third_party/sv-riscv/README.md#multiplier-and-divider).

If the checkout is in OneDrive and Quartus reports `Cannot write to directory ... incremental_db`, OneDrive has marked the new folders read-only. Clear the attribute from PowerShell in `hw/boards/de10nano/quartus/` and rebuild: `Get-ChildItem db,incremental_db -Recurse -Directory -Force | ForEach-Object { attrib -R -P $_.FullName }; attrib -R -P db; attrib -R -P incremental_db`.

The VS Code **Compile Altera Files** task uses Python 3.9+. It finds the Intel models via `QUARTUS_SIM_LIB`, `QUARTUS_ROOTDIR`, or a Quartus or Questa installation on `PATH`. If discovery fails, set `QUARTUS_SIM_LIB` to the directory containing `altera_mf.v` and `220model.v`.

On Windows, install Verilator from the repository root with `python -m pip install --target build\verilator-tool verilator==5.54.0`. The VS Code **Compile: RTL (Verilator C++ model)** task runs that local executable and generates the board's C++ model in `build\verilator`, without Docker or WSL.

#### Simulation regressions

`python util/run_svunit.py [tests or directories]` builds and runs the SVUnit tests with Questa or ModelSim. It finds the simulator through `QUESTA_HOME`, `PATH`, or a standard Intel/Altera install, generates `build/rvfi/riscv_rvfimon.v` from `third_party/riscv-formal` when missing, and writes each test to `build/dv/...`. The default target is `dv` (SoC, DDR3 and application tests); includes are resolved from the repository root and the root is passed as `REPO_ROOT` for run-time data files; use `-w` to log waveforms and `-v` for full output. The Questa FSE license allows one simulator at a time, so compiles run in parallel and simulations run one at a time. The VS Code **Regression** tasks and `make test` call the same script. Perl is not required.

`.vscode/tasks.json` covers the usual flows: **Generate** (Altera models, RVFI monitor, Platform Designer IP), **Build: Firmware**, **Lint**/**Compile** (Verilator), **Regression** (all, per area, or the open test file with or without waves), **Synthesize** (full Quartus flow or single steps), **FPGA: Program over JTAG**, and **Clean**. Tool locations default to the standard Quartus 25.1, xPack and Git install paths in the file's global `PATH`; Git's `usr\bin` must come before the xPack build tools so the firmware image pipelines run.

Run `make test-peripherals` with Verilator to exercise the LED, keys, and UART without the Quartus simulation libraries.

Use the tests in `third_party/sv-riscv` for standalone CPU verification. The SoC simulation monitor exposes six RVFI slots; only the core's retirement channel carries events, and CSR trace fields are not available.

#### Profiling

The SoC simulator includes a core profiler. Doom is the main workload profiled
so far, so the example uses it; any program run through
`util\run_soc_sim.py` accepts `--profile`.

Rebuild the SoC simulator with `python util\build_soc_sim.py` to use the core
profiler. To run Doom with the TFT window and save profiling data:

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
  region (`ddr`, `rom`, `framebuffer`, `mmio`), with count, request-to-ack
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
`frame` number and marks the start of a framebuffer transfer, even in headless
mode; Doom also reports the frame's `gametic`. Doom's first transfer covers the whole screen; subsequent transfers
cover the game area. A `marker` trigger names the Doom phase marker that
ended the section (`display_start`, `render_end`, `copy_start`, `copy_end`,
`fb_submitted`, `fb_wait_done`, and `r_init_*_enter`/`_exit` for
`R_InitData`, `R_InitTextures`, `R_InitFlats` and `R_InitSpriteLumps`), plus
`uart_pending` when a UART line is incomplete. `fb_wait_done` sections also
carry `panel_hash`, a 64-bit FNV-1a hash of the simulated panel image after the
transfer, for checking that two runs drew the same frames. Firmware writes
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
| DDR3 MEM  | 'h13FF_FFFF | 'h1000_0000 |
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

|Display ||
|--|--|
|'hC200_0000 | Status: bit 0 busy (includes cache clean and SPI drain), bit 1 DMA error (write 1 to clear)|
|'hC200_0004 | Raw ILI9486 command word [15:0]|
|'hC200_0008 | Raw ILI9486 data word [15:0]|
|'hC200_000C | SPI SCK half-period in `periph_clk` cycles [7:0], 0 treated as 1 (reset 2: 12.5 MHz; 1: 25 MHz)|
|'hC200_0010 | Framebuffer base: 16-byte-aligned physical address in CPU DDR3 window|
|'hC200_0014 | Row stride in bytes [15:0], a multiple of 4|
|'hC200_0018 | Pixel format: bit 0 = 0 for RGB565, 1 for XRGB8888 (converted on output)|
|'hC200_001C | Damage origin: X [15:0], Y [31:16]|
|'hC200_0020 | Damage size: width [15:0], height [31:16]|
|'hC200_0024 | Present (write): clean and send the configured rectangle|

Use 32-bit MMIO and configure the ILI9486 for 480x320 landscape and RGB565
output before presenting (`framebuffer_init()` in `sw/lib/display.c`). The
source is a row-major 480x320 buffer in either format, with address and stride
describing the whole buffer. Submit `(0, 0, 480, 320)` for a full frame, or
submit only changed rectangles. Panel GRAM retains the rest of the image.
Writes during a present and presents with invalid bounds return a bus error.
Raw command/data writes serialize with earlier raw writes.

Present first writes back dirty L1D and L2 lines from the first through the
last byte of the rectangle (including row gaps), without invalidating those
lines, touching L1I, or writing back other addresses. DMA then reads DDR3
directly, sharing the existing port with L2 one 16-byte transaction at a time.
CPU cache hits don't compete with those reads. Software must keep submitted
pixels stable until busy clears; render into a different buffer to overlap
drawing with SPI output. Cacheable rendering itself can still displace
working data through normal cache replacement. The shield doesn't expose TE:
busy clearing means the SPI transfer finished, not panel vblank.

For DoomGeneric, copy its XRGB8888 output into a centered 320x200 viewport and
submit that rectangle rather than expanding every frame to fill the panel.
For Linux, the intended interface is a DRM damage-aware driver with a
physically contiguous DDR3 buffer, RGB565/XRGB8888 support and optional fbdev
emulation; the kernel driver is not part of this tree. The panel doesn't
automatically reflect writes to DDR3, so `simple-framebuffer` alone isn't
sufficient. A driver should order framebuffer writes before present and wait
for busy to clear before reusing submitted pixels.

|SDCard ||
|--|--|
|'hC400_0000 | NoOp|
|'hC400_0004 | Cmd Send|
|'hC400_0008 | Cmd [31:0]|
|'hC400_000C | Cmd [47:32]|
|'hC400_0010 | Cmd Rsp Arrived|
|'hC400_0014 | Cmd Rsp [31:0]|
|'hC400_0018 | Cmd Rsp [47:32]|
|'hC400_001C | Status (write 1 to clear): [0] response timeout, [1] data token timeout|
|'hC400_0020 | SPI SCK divider [15:0]: SCK = 50 MHz / (divider + 1), reset 6 (about 7.1 MHz). Use about 124 (400 kHz) during card initialization; `sdcard_on()` in `sw/lib/sdcard.c` does this and restores 6 afterwards|
|'hC400_0200 - 'hC400_040F | Data buffer (512-byte block, CRC and padding)|

### Boot flow

The default Quartus image and simulator both start the same on-chip boot ROM: upstream
U-Boot SPL (`sw/uboot/de10nano-spl.bin`, `.32.mif` for Quartus) in the 64 KiB
on-chip RAM at reset PC `0x200`. SPL initializes the shield's SD card in SPI
mode through U-Boot's MMC core, loads the next stage into DDR3, and jumps to its
entry point. On the board, the HPS must initialize DDR3 and enable the
FPGA-to-SDRAM port before the RISC-V core can use it.

The boot sequence is: SPL in boot RAM, then U-Boot in DDR3, then `boot.scr`,
then the payload. `make fpga BOOT_ROM=bringup` replaces SPL with the
[bring-up diagnostic](#bring-up-diagnostic), which needs neither DDR3 nor the
SD card.

#### SD boot image format

RISC-V does not specify an SD boot layout. This board follows the
[U-Boot SPL raw MMC convention](https://docs.u-boot.org/en/latest/usage/spl_boot.html):
SPL reads an uncompressed RISC-V image in U-Boot's legacy `mkimage` format
from raw SD sector `0x100` (128 KiB); filesystem partitions can start at
`0x4000` (8 MiB) or later. SPL checks the header and data CRCs before executing
the payload. The CRCs detect corruption, not tampering. SPL loads the 64-byte
header just below the load address, so it needs RAM there; U-Boot loads at
`0x10200000`.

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
console, CLINT timer, DDR3 memory map and read-only SD card. Both stages share a
small MMC host driver (`sw/uboot/mmc.c`) for the SoC's SPI SD command engine;
U-Boot's MMC core handles card setup. U-Boot loads `boot.scr` from the first FAT
partition (`mmc 0:1`). A missing script leaves the serial prompt available;
`fatls mmc 0:1` lists the partition.

`util/build_uboot.sh` rebuilds U-Boot v2025.10 and SPL from upstream source with
this board port and regenerates the committed SPL ROM and U-Boot SD image.

`sw/uboot/de10nano-uboot.img` is the reusable first part of a raw-layout SD
image, including padding up to the raw boot sector. `sw/uboot/u-boot.img` is
the same U-Boot image without that padding. SPL first tries raw sector `0x100`;
if no valid image is there, it loads `u-boot.img` from the first FAT partition
of an MBR-partitioned card. So a card can also be prepared by formatting it
FAT32 (one MBR partition, as Windows does) and copying `u-boot.img`, `boot.scr`
and the payload files to it. To build a complete echo card
with `mkimage` and mtools on `PATH`:

```powershell
make uart-echo-uboot-sd
.\build\soc-sim\soc_sim.exe --sd-image build\sw\uart-echo-uboot.img
```

With the simulator built, `python dv\verilator\check_uboot.py [card.img]`
exercises the complete boot chain and sends a UART message once echo is running.

For another payload, create its own `boot.scr` with `mkimage -T script` and
pass it and the payload files to `python util\make_uboot_sd.py <card.img>
<boot.scr> <payload>`. The tool writes an MBR with a FAT32 partition starting at
8 MiB, the reusable U-Boot image at the raw boot sector, and `u-boot.img` on the
FAT partition; `--no-raw` leaves out the raw copy. The echo example is a non-returning
bare-metal application; it loads at `0x10000000` and takes ownership of DDR3.
The port does not initialize the HPS DDR controller or bridge, or provide
TFT, network, or SD write support.

To rebuild the second stage, extract
[U-Boot v2025.10](https://github.com/u-boot/u-boot/tree/v2025.10) into a
disposable directory and run `bash util/build_uboot.sh <source-dir>` in a POSIX
build environment with U-Boot's host dependencies and a RISC-V GCC toolchain
on `PATH` (set `CROSS_COMPILE` if its prefix isn't `riscv-none-elf-`). The
linker must support RV32 PIE; set `UBOOT_LD=ld.lld` if the toolchain's linker
doesn't. The script installs the board port into that source tree and writes
the reusable image. U-Boot itself is licensed under GPL-2.0-or-later; the
linked upstream release and this tree's board port are its source.

### Program the DE10-Nano and run the first diagnostic

Install Quartus Prime Lite 25.1 with Cyclone V support and the USB-Blaster II
driver. Put Quartus, GNU Make, the RISC-V bare-metal toolchain and the firmware
image tools on `PATH` (see the tool paths below). Initialize the submodules,
then build the diagnostic image from the repository root:

```powershell
git submodule update --init --recursive
make fpga BOOT_ROM=bringup
```

In the Quartus GUI, the equivalent is `make fpga-rom BOOT_ROM=bringup` followed by
compiling `hw\boards\de10nano\quartus\DE10Nano.qpf`. Quartus embeds the selected
firmware from `build\sw\boot-rom.32.mif`. Check that the fit succeeded and met
timing; the presence of a `.sof` alone does not establish that.

1. Connect the board's 5 V supply and a data-capable mini-USB cable to **UB2**
   (USB-Blaster II). A USB-C adapter or hub works. Terasic's documented JTAG
   demo uses the factory `MSEL[4:0] = 01010` setting.
2. In **Tools > Programmer**, select **USB-Blaster II** in **Hardware Setup**,
   set mode to **JTAG**, and **Auto Detect**. Assign
   `hw\boards\de10nano\quartus\output\quartus\DE10Nano.sof` to the Cyclone V
   FPGA (device 2 on the normal chain, not the HPS). Check **Program/Configure**
   and click **Start**, or use the VS Code **FPGA: Program over JTAG** task.
   The `CONF_DONE` LED indicates configuration, not CPU execution. A `.sof`
   load is volatile and must be repeated after power-off.
3. Use a **3.3 V TTL** USB-UART adapter at **115200 8N1**, with a common ground:
   adapter RX to `GPIO_0_05` (FPGA TX), adapter TX to `GPIO_0_03` (FPGA RX).
   Hold `GPIO_0_07` (FPGA CTS) high for a three-wire adapter. The onboard
   HPS USB-UART is not the FPGA console. Press FPGA **KEY0** to replay the
   diagnostic after opening the terminal.

The diagnostic needs no HPS boot or SD card. It lights LED 0 on entry, then
prints pass/fail for on-chip RAM, the CLINT timer, and UART scratch-register
access. LED 7 means these checks passed; LED 6 plus LEDs 0/1/2 identifies
RAM/timer/UART-register failures respectively. Type at the `> ` prompt to
check physical UART receive and transmit. DDR3 and SD are deliberately not
tested. Rebuild and program with plain `make fpga` to restore SPL and boot
from SD. Both builds write the same `.sof` path; copy the diagnostic `.sof`
elsewhere first if you want to keep it. See the
[Terasic DE10-Nano User Manual][de10-manual], sections 3.1–3.2, for JTAG and
configuration switch details.

For command-line programming, the loader defaults to the `.sof` path above
and FPGA device 2. Run it from the repository root after compiling:

```powershell
python util\program_fpga.py --list
python util\program_fpga.py --cable 1
```

Use the cable number reported by `--list`. Pass an explicit `.sof` path to
load a saved image, or `--quartus-pgm C:\altera\25.1std\quartus\bin64\quartus_pgm.exe`
if the tool is not on `PATH` or under `QUARTUS_ROOTDIR`.

[de10-manual]: https://www.terasic.com.tw/attachment/archive/1046/DE10-Nano_User_manual.pdf

### Prepare a shield SD card and run a binary on hardware

Use the **SPI SD slot on the shield**, not the DE10-Nano's HPS microSD slot.
Before starting the normal SPL image, the HPS must initialize the board DDR3
and enable the FPGA-to-SDRAM port. No ARM application is required, but the
FPGA image does not perform that initialization. Keep the FPGA's DDR3 window
free from HPS allocations while running a payload.

With the [firmware build tools](#building-firmware), `mkimage`, and
mtools on `PATH`, run `make uart-echo-uboot-sd` and write
`build\sw\uart-echo-uboot.img` **as a disk image** to the card with an imaging
tool. Confirm the target removable drive first; imaging replaces its contents.
Insert it in the shield, program the normal `.sof`, and use the FPGA UART.
The `> ` prompt and echo exercise the shield SD boot path, DDR3 and UART.

For another bare-metal binary linked at `0x10000000`, the helper can copy
`u-boot.img`, `program.bin`, and an autoboot `boot.scr` to an existing MBR/FAT32
card. Alternatively it can create a fresh MBR/FAT32 `.img` file for a disk imager:

```powershell
python util\prepare_program_sd.py C:\path\to\program.bin --card E:\
python util\prepare_program_sd.py C:\path\to\program.bin --image build\program-sd.img
```

Use the correct drive letter and add `--overwrite` to update existing boot
files or replace an image. The helper does not format or image physical drives.
Copy mode needs `mkimage`; image mode also needs mtools. For manual launch
instead of autoboot, copy only the binary to a card that already boots U-Boot
and use the prompt commands below.

To load different programs without reimaging the card, use a single
**MBR/FAT32** partition and copy `sw\uboot\u-boot.img` plus the payload's
`.bin` to its root. With no `boot.scr`, U-Boot leaves a serial prompt; on the
starter card, interrupt autoboot to bypass its echo script. For a raw RV32
bare-metal program linked to run at `0x10000000` with its entry at the first
byte (the repository's `sw/common/ld/ddr3.ld` and `sw/common/crt0.s` convention):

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
`0x10000000`-`0x13FFFFFF`; MMIO stays outside it, and MMIO accesses wait for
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

On Windows, the launcher opens a window that shows what the shield's
Waveshare 3.5" TFT would show. Pass `--nodisplay` to run headless. When
invoking `soc_sim.exe` directly, the window is off unless you pass `--display`.
The runner models the ILI9486 and decodes the shield's display SPI words
with or without the window, so this choice does not change the boot checkpoint.
The window refreshes at most about 30 times a second and shows white until
`SLPOUT` and `DISPON`. When the run ends, the window stays open until you close
it; closing it earlier stops the simulation.
`build\sw\tests\ddr3\11_display_demo.bin` draws color bars and a bouncing box
through the framebuffer DMA:

```powershell
python util\run_soc_sim.py build\sw\tests\ddr3\11_display_demo.bin
```

RTL simulation runs at about 0.2% of real time (roughly 150k core cycles per
second on a desktop PC), so the ILI9486's 120 ms power-on waits take about a
minute each and a full-frame SPI transfer about a minute and a half. Present
small damage rectangles where possible.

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
The runner models SPI SD reads and the DDR3 Avalon port, not DRAM timing.
It bridges UART at the pin level, using the divisor and frame format (`LCR`)
programmed into the 16550; firmware and U-Boot use 8N1.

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

The [DoomGeneric](https://github.com/ozkl/doomgeneric) submodule supplies the
GPL-licensed engine, not the game data. Supply your own Doom-compatible IWAD
up to 32 MiB, such as `freedoom1.wad` from [Freedoom v0.13.0](https://github.com/freedoom/freedoom/releases/tag/v0.13.0).
WAD files are ignored by Git and are not needed to compile the engine.

```powershell
git submodule update --init third_party/doomgeneric
make doom
make doom-sd WAD=path/to/freedoom1.wad
```

`make doom` produces `build/sw/doom/doom.bin`. With `mkimage` and mtools on
`PATH`, `make doom-sd` also produces `build/sw/doom/doom-sd.img`. Write that
image to the SD card, or copy `sw/uboot/u-boot.img`, the generated `boot.scr`
and `doom.bin`, and the IWAD as `doom/game.wad` to an existing MBR/FAT32 card.
U-Boot loads the executable and IWAD into separate DDR3 regions, then jumps to
the executable. Doom reads the IWAD from RAM without Linux or a FAT driver.

For the simulator, preload both files to bypass the slow SPI card transfer:

```powershell
make doom-sim-image WAD=path/to/freedoom1.wad
python util\run_soc_sim.py build\sw\doom\doom-ddr.bin --preloaded --boot-rom build\sw\doom\sim-boot.bin
```

The Doom simulator boot ROM advances to the built-in first demo after two
title-screen frames when the IWAD contains `DEMO1`. It also enables Doom's
single-tic mode, so each frame advances the game by exactly one tic regardless
of simulation speed and runs are repeatable. SD boot keeps the normal
title-screen delay and real-time pacing.

The port centers the 320x200 image on the TFT. Use the UART terminal
(115200 baud on the board): `W`/`S` to move, `A`/`D` to turn, `F` to fire,
`E` or Space to use, `Q` or Esc for the menu, and Enter to select. Send
lowercase letters; terminal key repeat extends a held key. Audio, saves, and
persistent configuration are not supported.

See [Profiling](#profiling) to record per-frame performance data from a
Doom run.

### Linux and OpenSBI

For normal Linux processes the RV32 standard is [Sv32](https://docs.riscv.org/reference/isa/priv/supervisor.html): Linux gives each process a page-table root in `satp`, so the same virtual addresses can map to different physical pages. Sv32 supports 4 KiB pages and 4 MiB megapages. Bare-metal binaries still use physical addresses.

MMU Linux boots to a userspace echo terminal in the Verilator simulator; it has not yet been run on the board. The pieces are:

1. The core translates S/U-mode instruction fetches and data accesses before the physical caches and bus. It uses separate 8-entry TLBs, a shared data-bus page-table walker, and precise page faults with supervisor trap delegation. `SFENCE.VMA` and writes to `satp` invalidate both TLBs. ASID is fixed at zero, and Svade leaves accessed/dirty bit updates to software.
2. OpenSBI 1.7 (`generic` platform, `fw_jump`) runs in M-mode at `0x1000_0000` with the device tree embedded, uses the CLINT for the timer and IPIs and the 16550 for its console, emulates misaligned accesses, and enters the kernel in S-mode at `0x1040_0000` ([kernel boot requirements](https://docs.kernel.org/arch/riscv/boot.html)).
3. Linux 6.12 (tinyconfig plus `sw/linux/de10nano.config`, about 1.8 MB) uses SBI earlycon, then the 8250 driver on `ttyS0` with its receive interrupt through PLIC context 1. A built-in initramfs holds `sw/linux/init.c`, a raw-syscall echo loop built with the bare-metal toolchain, so no Linux libc is needed yet.

`sw/linux/de10nano.dts` describes the platform: `riscv,clint0`, `sifive,plic-1.0.0` with M- and S-mode contexts (`interrupts-extended = <&cpu_intc 11 &cpu_intc 9>`, `riscv,ndev = <7>`), the `ns16550a` UART and 64 MiB of DDR3; the timebase is 50 MHz.

To build, put `linux-6.12.x/` and `opensbi-1.7/` source trees in a work directory (outside OneDrive on Windows, for example `C:\tmp\rvlinux`) and run `util/build_linux.sh <work-dir>` from the repository root in a Linux or MSYS2 shell with `riscv-none-elf-gcc`, `ld.lld`, `make`, `gcc`, `bison`, `flex`, `bc`, `perl` and `cpio`. The bare-metal GNU linker cannot link the vDSO or the position-independent OpenSBI, so both use `ld.lld`; under MSYS2 the script also wraps the native Windows tools so Kbuild can parse their output. A full build takes about 15 minutes there. Outputs go to `build/linux/out`, including `linux-ddr.bin` (OpenSBI at offset 0, the kernel at 4 MiB). `python dv/verilator/check_linux.py` boots that image with `soc_sim` and checks the echo: the prompt appears after about 30–40 minutes of wall-clock time (about 2.3 s of guest time), and a typed line is echoed within seconds. On the board at 75 MHz the same boot should reach the prompt in a few seconds once the images are loaded from SD.

Next steps are an SD boot path (U-Boot SPL loading `fw_jump.bin` and the kernel), BusyBox with a Linux C library, two userspace processes with distinct mappings, and then the SD block driver, display and input for Doom. Linux has no RERI driver yet, so error records need a small platform driver or must be read from M-mode firmware. Other platform gaps:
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
tests report progress on the LEDs; newer ones use the UART at 115200 baud.

### Bring-up diagnostic

`sw/tests/onchip/05_bringup.c` is the first program to run on new hardware.
`make fpga BOOT_ROM=bringup` builds it into the boot ROM. It checks the boot
RAM, the CLINT timer and the UART registers without DDR3 or the SD card,
prints PASS/FAIL lines, then echoes typed characters. See
[Program the DE10-Nano](#program-the-de10-nano-and-run-the-first-diagnostic)
for the LED codes.

### On-chip tests (`sw/tests/onchip`)

| Program | What it does |
| --- | --- |
| `00_led123.c`, `led_123.c` | Writes 1, 2, 3 to the LEDs; the simplest smoke test |
| `01_debug.c` | Writes 8- to 64-bit values to the DEBUG RAM and reads them back |
| `02_debug_sweep.c` | Fills and checks the start and end of the DEBUG RAM |
| `03_sdcard.c` | Reads SD sector 0 into the DEBUG RAM |
| `04_ddr3_sweep.c` | Writes and checks the first and last words of DDR3 |
| `05_bringup.c` | Hardware bring-up diagnostic (above) |
| `09_framebuffer.c` | Presents RGB565 and XRGB8888 rectangles through the display DMA, including the selective cache clean |

### DDR3 tests (`sw/tests/ddr3`)

| Program | What it does |
| --- | --- |
| `05_soft_float.c` | Prints software floating-point results with `printf` |
| `06_uart_interrupt.c` | Echoes UART input from a machine-mode PLIC interrupt handler |
| `07_ras.c` | Exercises error reporting: access faults, RERI records and their PLIC interrupts |
| `08_cache_stress.c` | Runs code and data larger than the L1s and L2 to stress fills, writebacks and flushes |
| `10_uart_echo.c` | Prints `> ` and echoes UART input; the default SD and simulator smoke test |
| `11_display_demo.c` | Draws color bars and a bouncing box through the framebuffer DMA |
| `12_smode_uart_interrupt.c` | Handles the UART interrupt in supervisor mode through PLIC context 1 |

### Applications (`sw/apps`)

| Program | What it does |
| --- | --- |
| `add`, `debug` | Minimal arithmetic programs that store a result to memory |
| `blinky` | Counts on the LEDs |
| `timer` | Steps a Fibonacci sequence on the LEDs once a second using the `time` CSR |
| `ddr3_test` | Writes a few DDR3 words and shows them on the LEDs |
| `demo` | Display and button demo using raw ILI9486 commands |
| `demo_uart` | UART and `printf` output test |
| `dungeon_crawler` | Start of a text adventure over the UART |

### Boot loaders (`sw/bootloader`)

| Program | What it does |
| --- | --- |
| `bootloader_sd.c` | Loads a `mkimage` payload from raw SD sector `0x100` into DDR3, checks its CRCs and runs it (see [SD boot image format](#sd-boot-image-format)) |
| `bootloader_preloaded.c` | Jumps straight to `0x10000000`, for programs the simulator preloads into DDR3 |
| `bootloader_fast.c` | Copies the first SD sectors to DDR3 and runs them |
| `bootloader_sdtest.c` | Finds `BLINKY.BIN` on a FAT32 card, loads it to DDR3 and runs it |
| `bootloader.c` | Older SD card and DDR3 self-test with an on-screen console |

The Doom simulator boot ROM and the CoreMark and Linux images are built by
their own scripts; see [Large programs](#large-programs).
