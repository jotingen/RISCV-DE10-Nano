

# RISCV CPU implemented on an FGPA

## Playing the Game of Life

![Life](life.gif)

## What Why

Back in college I built a Little Computer 3 that eventually was run on an FPGA and made lights flicker. I work with FPGAs at work and I had the thought one day that it would be interesting to build the LC3 again on an FPGA and make it do something more useful than flicker lights.
 At work I use Quartus to build FPGA designs, and there is a free lite version that I could make use of. It limited the FPGA search to Altera/Intel, but familiarity with the software would make that part of the project easier. After some searching I chose the DE10Nano-Lite since it had a lot of built in things I could try and drive, such as HDMI, GPIO, Shield, DDR3, etc, for a sane amount of money.
 As I was starting to plan out I remembered back to how annoying it was to write in assembly for LC3, and I was not sure if there was a C compiler available for it. So I looked into other architectures. Z80 seemed to have a good library to work from, maybe the 68000 would to. Then I looked into this RISCV thing everyone was talking about, and its instruction set was simple enough at ~40 ops that I could fairly easily get it implemented. Plus there were different feature sets, so in the future I could expand on it (I ended up adding the Mulipliy/Divide instructions pretty early on). Another big plus was that that GCC can compile RISCV code, so I can wright things in C instead of assembly.  
 So far it has paid off for itself with experience of demystifying the magic that goes on between softwae/cpu/devices. I had to learn I2C/SPI interfacing, driving a display chip, reading form SDCards, the Wishbone Bus, etc. 
 The end goal at the moment is, of course, to play Doom on it.

## The System

### CPU

The DE10-Nano uses the [sv-riscv](https://github.com/jotingen/sv-riscv) RV32IMC core over separate instruction and data Wishbone ports. Initialize dependencies with `git submodule update --init --recursive`.

Open `quartus/DE10Nano.qpf` in Quartus to build the FPGA. The checked-in `src/main/sv/top.sv` is the board top; no Scala generation step is needed. The Verilator board build uses `sim/de10nano.f` with `SIM` defined and the Quartus simulation libraries.

The VS Code **Compile Altera Files** task uses Python 3.9+. It finds the Intel models via `QUARTUS_SIM_LIB`, `QUARTUS_ROOTDIR`, or a Quartus or Questa installation on `PATH`. If discovery fails, set `QUARTUS_SIM_LIB` to the directory containing `altera_mf.v` and `220model.v`.

On Windows, install Verilator from the repository root with `python -m pip install --target target\verilator-tool verilator==5.54.0`. The VS Code **Compile** task runs that local executable and generates the board's C++ model in `target\verilator`, without Docker or WSL.

Run `make test-peripherals` with Verilator to exercise the LED, keys, and UART without the Quartus simulation libraries.

The replacement CPU starts at `0x200`. The firmware linker scripts place code there, and the build emits word-addressed `.32.mif` images that initialize FPGA RAM in simulation.

### Building firmware

Install the [xPack RISC-V GCC](https://xpack-dev-tools.github.io/riscv-none-elf-gcc-xpack/) (`riscv-none-elf-`) or a `riscv32-unknown-elf-` toolchain, GNU `make`, and [SRecord](https://srecord.sourceforge.net/) `srec_cat`, and put them on `PATH`. On Windows, run `make -C programs` from Git Bash so the image pipelines use Git's shell. Output goes to `target/programs`.

### Simulation regressions

`python bin/run_svunit.py [tests or directories]` builds and runs the SVUnit tests with Questa or ModelSim. It finds the simulator through `QUESTA_HOME`, `PATH`, or a standard Intel/Altera install, generates `target/rvfi/riscv_rvfimon.v` from `submodules/riscv-formal` when missing, and writes each test to `target/regressions/...`. The default target is `sim/regression`; use `-w` to log waveforms and `-v` for full output. The Questa FSE license allows one simulator at a time, so compiles run in parallel and simulations run one at a time. The VS Code **Regression** task and `make` in each `sim` directory call the same script. Perl is not required.

### Quartus

Build with Quartus Prime Lite 25.1 Standard: run `quartus_sh --flow compile DE10Nano -c DE10Nano` from `quartus/`, or use the VS Code **Synthesize** tasks with Quartus on `PATH`. The design does not yet meet timing at 50 MHz because the core's single-cycle divider is too slow.

If the checkout is in OneDrive and Quartus reports `Cannot write to directory ... incremental_db`, OneDrive has marked the new folders read-only. Clear the attribute from PowerShell in `quartus/` and rebuild: `Get-ChildItem db,incremental_db -Recurse -Directory -Force | ForEach-Object { attrib -R -P $_.FullName }; attrib -R -P db; attrib -R -P incremental_db`.

Use the tests in `submodules/sv-riscv` for standalone CPU verification. The old CPU formal jobs in `formal/` target the removed implementations and have not been ported. The legacy SoC simulation monitor still exposes six RVFI slots, but only the replacement core's slots carry events and CSR trace fields are not available.

### Display

I am using a touch display to give more feedback than just flashing lights. It is based around the Arduino Shield format, and is driven via SPI.

### UART

The UART has 16-byte transmit and receive FIFOs, RTS/CTS flow control, and a receive interrupt. The data, baud divisor, and receive count registers are at offsets `0x0`, `0x4`, and `0x8`.

### SDCard

The display shield also has a sdcard port on it, accessed via SPI. I've figured out how to handshake with an SDCARD and am able to read sectors from it. The next step here is to work on a FAT driver so I will be able to load a program from it.

### DDR3

This one has been the most tricky. For this I have to interface with the ARM chip built into the FPGA to get to DDR3. The provided example isnt very complete and is buggy. I've managed to get it working, but there are a lot of unresolved timings. Essentially for each request I drive 3 of them back to back, afterwards they seem to take. More work to do here, but I really needed to get access to memory outside of the FPGA since memory limited in the FPGA

## TODO:

 - ~~SDCard read/write~~
 - ~~DDR3 read/write~~
 - ~~Branch Predictor~~
 - Out-of-order Execution
 - Decode FAT table
 - Implement Wishbone Bus
 - Interrupts

## Memory map:

| Device    | Addr High   | Addr Low    |
| --        | --          | --          |
| LCL MEM   | 'h0001_FFFF | 'h0000_0000 |
| DDR3 MEM  | 'h13FF_FFFF | 'h1000_0000 |
| LED       | 'hC000_FFFF | 'hC000_0000 |
| KEYS      | 'hC100_FFFF | 'hC100_0000 |
| JOYSTICK  | 'hC101_FFFF | 'hC101_0000 |
| DISPLAY   | 'hC200_FFFF | 'hC200_0000 |
| DISPBUFF  | 'hC301_FFFF | 'hC300_0000 |
| UART      | 'hC304_FFFF | 'hC304_0000 |
| SDCARD    | 'hC400_FFFF | 'hC400_0000 |
| DDR3 CNTL | 'hC500_FFFF | 'hC500_0000 |
| DEBUG     | 'hD000_FFFF | 'hD000_0000 |

## Device Register Mapping

|Display ||
|--|--|
|'hC200_0000 | NoOp|
|'hC200_0004 | Cmd|
|'hC200_0008 | Data|
|'hC200_0100 | Text Clear|
|'hC200_0104 | Text Cursor [23:16]-X [15:8]-Y|
|'hC200_0108 | Text Put                       [7:0]-Char|
|'hC200_010C | Text Put At [23:16]-X [15:8]-Y [7:0]-Char|
|'hC200_0110 | Text Color  [21:16]-R [13:8]-G [5:0]-B |

|DispBuff ||
|--|--|
|'hC300_0000 | Framebuffer (0,0)|
|'hC300_0004 | Framebuffer (1,0)|
|...|...|
|'hC301_3FF8 | Framebuffer (158,127)|
|'hC301_3FFC | Framebuffer (159,127)|
|'hC301_4000 | Textbuffer  (0,0)|
|'hC301_4004 | Textbuffer  (1,0)|
|...|...|
|'hC301_44F8 | Textbuffer  (18,15)|
|'hC301_44FC | Textbuffer  (19,15)|

|SDCard ||
|--|--|
|'hC400_0000 | NoOp|
|'hC400_0004 | Cmd Send|
|'hC400_0008 | Cmd [31:0]|
|'hC400_000C | Cmd [47:32]|
|'hC400_0010 | Cmd Rsp Arrived|
|'hC400_0014 | Cmd Rsp [31:0]|
|'hC400_0018 | Cmd Rsp [47:32]|
|'hC400_001C | Data In|
|'hC400_0020 | Data Out|

## DDR3 Caching

Starting work on using better caches for DDR3 access.

Emulting a ~25 cycle access time, with 500 instruction and memory ops

| Inst       | Mem        | Inst+Mem   | Config |
| --         | --         | --         | -- |
| 26.3cyc/op | 33.6cyc/op | 29.8cyc/op | 1 entry for inst, 16 entry lru for mem|
| 22.8cyc/op | 25.4cyc/op | 20.8cyc/op | Cache extracted from DDR3 and modularized. Inst cache matched to mem. Mem interface ported to wishbone.
| 21.5cyc/op | 25.2cyc/op | 19.9cyc/op | Add dirty bit to skip writebacks
| 20.8cyc/op | 21.5cyc/op | 17.5cyc/op | Grow from 16-entry to 32-entry (256B to 512B)
