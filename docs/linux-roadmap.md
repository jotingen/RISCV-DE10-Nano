# Linux roadmap: HDMI console, Doom, Ethernet and packages

Status: initial RV32IMAC-compatible implementation is in the tree. The Linux
kernel drivers, boot script and W5500 GPIO interface are buildable, but Linux
has not yet been boot-tested on the physical board. The current kernel still
uses the initramfs; persistent storage, shell/network utilities and the
package-managed distribution remain future work.

## Goals

- Boot RISC-V Linux from microSD on the board.
- Linux starts a serial launcher; HDMI runs graphics applications.
- Programs such as Doom are started from that shell, take over HDMI, and hand it
  back on exit or crash. Nothing launches automatically at boot.
- A persistent root filesystem with a package manager, fetching packages over Ethernet.
- Lightweight: 32-bit RISC-V, about 65 MHz, no desktop, BusyBox-class userspace.

## 0. Core update: integer-only

The SoC uses sv-riscv `d5bbefa`, which retains the integer and supervisor timer
extensions and removes the F+D experiment. It adds line-BTB-directed L1I
lookahead (active while fetch translation is off) and a timing pass that
registers the CBO response and fetch MMU context. Firmware, U-Boot, Linux and apps
retain the existing RV32IMAC/ILP32 soft-float baseline. Linux still requests
timer events through SBI; advertising Sstc to let Linux program the timer
directly can be evaluated separately. Both cache-block options are disabled
for the board.

The earlier integer-only core fit measured 61.87 MHz (without the DE10 SoC or
this board's cache-block settings). Refit the integrated design before relying
on the 65 MHz board clock.

Other Linux-related core items, agreed with the sv-riscv work:

| Item | Decision |
|--|--|
| DTLB size | Keep the existing 32 entries; 8 to 32 costs about 150 ALMs and no Fmax |
| ITLB size | Keep 8; the 32-entry experiment cost about 1.5k ALMs. Measure ITLB walks on the board first |
| Zicbom to L2 | Defer; Ethernet uses SPI-attached W5500 and has no DMA path (section 2) |
| Hardware misaligned access | Defer until Linux trap counts justify it (estimated 300-600 ALMs) |
| Svadu | Defer; rarely exercised with about 1 GiB (estimated 200-400 ALMs) |
| ASIDs | Defer; revisit with TLB miss measurements |
| Sscofpmf | Skip; plain `mhpmcounter`s first if profiling needs them |

## 1. DDR3 expansion

The board has one 1 GiB DDR3 device on the HPS. The RISC-V reaches it through
`f2h_sdram0`, which can address all of it, but today `ddr3.sv` maps only a
64 MiB window (`0x1000_0000`-`0x13FF_FFFF` to HPS `0x2000_0000`). After the
handoff the ARM only runs the parking loop in `sw/hps/handoff.cmd`, from its
relocated U-Boot at the top of DDR3, so the RISC-V should get everything else.

1. Measure the parked ARM: run `bdinfo` on the ARM U-Boot console (relocation
   address, stack pointer, heap) and check what it keeps in low memory.
2. Size the split from those numbers. The starting proposal:

   | HPS physical | Owner |
   |--|--|
   | `0x0000_0000`-`0x003F_FFFF` (4 MiB) | ARM low memory, safety margin |
   | `0x0040_0000`-`0x3EFF_FFFF` (1004 MiB) | RISC-V |
   | `0x3F00_0000`-`0x3FFF_FFFF` (16 MiB) | Parked ARM U-Boot code, stack and heap |

   The `fpga.rbf` buffer at `0x0300_0000` is only used before the handoff, so it
   can fall inside the RISC-V range.
3. RTL: widen the DDR3 window in `mmc_wb`, the cacheable and store-buffer ranges
   in `de10_cpu.sv`, `BASE_WORD` and the address width in `ddr3.sv`, the cache
   tags, error decode, and the simulator's DDR3 model.
4. Software: OpenSBI, kernel and device tree addresses in `util/build_linux.sh`,
   the `memory` node in `sw/linux/de10nano.dts`, U-Boot's load address, heap and
   stack, bare-metal link scripts, the Doom IWAD region, `sw/include/riscv.h`
   and the README memory map.
5. Verify with the SoC regressions, a Linux simulator boot and a board memory
   test over the whole range.

If measuring is delayed, an intermediate step keeps the `0x2000_0000` offset and
grows the window to 496 MiB, which stays clear of everything the ARM uses.

## 2. Ethernet

The current implementation uses an external W5500 module on FPGA GPIO header
JP1 rather than the onboard RJ45, which is connected to the HPS MAC. This
avoids changing the HPS handoff and avoids DMA/cache-coherency requirements on
the current RV32IMAC core.

- `de10_pio_spi.sv` implements the SiFive-compatible PIO SPI registers; the
  Wishbone/PLIC path is at `0xC700_0000`, IRQ 8, with W5500 INT# on IRQ 9.
- Connect W5500 SCK/MOSI/MISO/CS#/INT#/RESET# to JP1 pins 1-6, power to pin
  29 (3.3 V), and ground to pin 30. Use a 3.3 V-compatible module.
- Linux 6.12 uses upstream `spi-sifive` and `w5100-spi`; the device tree
  describes the controller and `wiznet,w5500`.
- DMA and Zicbom are not needed. Expected speed is limited by the PIO SPI and
  the W5500's SPI link; measure on hardware before optimization.

Board validation still needed: confirm module wiring and reset, read the chip
version, establish link and DHCP, then fetch a test file. The physical RJ45 is
not part of this RISC-V network path.

## 3. Board Linux boot

- Implemented boot script: RISC-V U-Boot loads OpenSBI, `Image` and the device
  tree from FAT, then jumps to OpenSBI. The existing HPS handoff grants the SD
  card to the FPGA and remains unchanged.
- The kernel uses the current 64 MiB DDR3 mapping and a built-in initramfs;
  first board test is the UART launcher. A persistent ext4 root and default
  Linux boot policy still need board testing.
- `util/make_linux_sd_payload.py` stages files for the existing FAT installer.
  It does not repartition the card or overwrite the HPS boot partition.

## 4. Display

- Implemented single-mode DRM/KMS driver for `hdmi_display`: 640x480 RGB565
  dumb buffers and page flips. The hardware `FLIP` register cleans the CPU
  caches before the next vertical blank. Vblank and flip completion come from
  PLIC source 11.
- KEY1 is a `gpio-keys` input (`BTN_0`) through the keys block's Altera PIO
  window and upstream `gpio-altera` (PLIC source 12).
- Linux apps render directly with DRM; Doom input is read from the UART.
- There is no fbcon, HDMI text console, or HDMI keyboard input yet. Those can
  be added after the board graphics path is validated.

## 5. Storage

- Implemented interrupt-driven Linux MMC host driver for the FPGA's native SD
  controller (PLIC source 10); current driver supports single-block PIO
  transfers.
- Current install keeps the existing FAT boot partition and HPS `0xA2`
  partition. `util/make_linux_sd_payload.py` stages Linux files and the existing
  `util/prepare_program_sd.py --payload` installs them without reimaging.
- Persistent ext4 root on partition 3 is future work. Writing ext4 from
  Windows needs WSL or a raw image write.
- After first boot the SD card stays in the board: software arrives through the
  `apt` feed, and other files through `scp`/`sftp` (Dropbear or OpenSSH).

## 6. Distro and userspace

Use RV32IMAC soft-float (`ilp32`) for both the current image and the planned
Yocto distribution. For Yocto 6.0 (Wrynose), select `DEFAULTTUNE = "riscv32nf"`
in the DE10-Nano machine configuration, not the hard-float `riscv32` tune.

| Option | Verdict |
|--|--|
| Yocto/OpenEmbedded with `apt` (`package_deb`) | Chosen: Debian-style `apt install` from our own signed feed |
| Yocto/OpenEmbedded with `opkg` | Lighter fallback if `apt` is too slow on this CPU |
| Buildroot | Candidate for a small soft-float root filesystem |
| Debian, Ubuntu, Fedora or Alpine | RISC-V packages are riscv64 only; no 32-bit port to use or borrow from |
| Building packages on the board | Too slow at 65 MHz |

The current image is a soft-float initramfs with a small serial launcher.
Enable ext4 in Linux and boot the persistent root on partition 3. Build the
soft-float Yocto root filesystem with a shell, network configuration, SSH/SFTP
and package management, then publish matching packages to a signed LAN feed.
Keep the initramfs launcher as a bring-up and recovery option.
