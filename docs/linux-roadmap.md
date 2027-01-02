# Linux roadmap: HDMI console, Doom, Ethernet and packages

Status: Linux has reached the initramfs launcher and mounted the SD card's
FAT partition on the physical board. Doom has started from the card; gameplay
with an IWAD still needs board verification. Persistent storage, shell/network utilities and the
package-managed distribution remain future work.

## Goals

- Boot RISC-V Linux from microSD on the board.
- Linux starts a serial launcher, mirrored on the HDMI text console; HDMI runs graphics applications.
- Programs such as Doom are started from that shell, take over HDMI, and hand it
  back on exit or crash. Nothing launches automatically at boot.
- A persistent root filesystem with a package manager, fetching packages over Ethernet.
- Lightweight: 32-bit RISC-V, 59 MHz core clock target, no desktop, BusyBox-class userspace.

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
this board's cache-block settings). The integrated 65 MHz fit reached
62.92 MHz for the core, so the board now targets 59 MHz. A new fit is needed
to confirm timing closure.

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
`f2h_sdram0`, which can address all of it, but today `ddr3.sv` maps a 496 MiB
window (`0x1000_0000`-`0x2EFF_FFFF` to HPS `0x2000_0000`-`0x3EFF_FFFF`). After the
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

The intermediate step is done: keeping the `0x2000_0000` offset, the window grew
from 64 MiB to 496 MiB, which stays clear of everything the ARM uses. The
launcher's `memtest` command writes and reads back all free RAM on the board.
U-Boot's device tree still describes only the first 64 MiB, which is all it uses.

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

- Before power-on, set SW10 for the DE10-Nano's FPPx32 compressed mode:
  MSEL[4:0] = `01010`. SW10 has six switches; the switch-by-switch settings are:

  | SW10 switch | MSEL bit | Value | Slider |
  |--|--|--|--|
  | 1 | MSEL0 | 0 | ON |
  | 2 | MSEL1 | 1 | OFF |
  | 3 | MSEL2 | 0 | ON |
  | 4 | MSEL3 | 1 | OFF |
  | 5 | MSEL4 | 0 | ON |
  | 6 | — | — | N/A |

  The sliders are active-low: toward the printed ON mark is `0`; toward OFF
  is `1`. Switch 1 is MSEL0, so switch order is opposite the written
  MSEL[4:0] bit order.
- RISC-V U-Boot loads OpenSBI and `Image` from FAT, then jumps to OpenSBI.
  OpenSBI passes its embedded device tree to Linux after taking control;
  U-Boot must not load a separate DTB into its reserved memory. The existing
  HPS handoff grants the SD card to the FPGA and remains unchanged.
- The kernel uses the current 496 MiB DDR3 mapping and a built-in initramfs;
  the UART launcher mounts `devtmpfs` to expose device nodes before mounting
  FAT. The kernel builds in VFAT's default CP437 and ISO-8859-1 tables so
  the launcher can mount the card without kernel modules. A persistent ext4
  root and default Linux boot policy still need board testing.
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
- New application demos target Linux, not bare metal. The Linux Bad Apple
  build downloads a silent remake and generates `badapple-*.mono` for the
  FAT payload; `python util/build_linux_apps.py` builds it without a
  preinstalled make, compiler, or ffmpeg.
- HDMI text console: DRM fbdev emulation (`drm_fbdev_ttm`, a vmalloc shadow
  blitted into a driver buffer) feeds fbcon, 80x30 with the 8x16 font. The
  kernel logs to `console=tty0 console=ttyS0`. `/init` runs the launcher on a
  pty and relays its output to both the UART and `/dev/tty1`, so
  userspace text appears on HDMI too; input is still from the UART. The
  framebuffer uses `drm_gem_fb_create_with_dirty`: each fbcon update re-flips
  the shown buffer, and that flip cleans the CPU cache to DDR3. A DRM app that
  sets its own mode takes over HDMI; closing it restores the console.
- The driver reruns the FPGA's ADV7513 I2C setup whenever scanout starts and
  logs `ADV7513 configured`, or a warning if the transmitter did not answer.
- HDMI keyboard input is not implemented yet.

## 5. Storage

- Implemented interrupt-driven Linux MMC host driver for the FPGA's native SD
  controller (PLIC source 10). The MMC block layer accepts page-sized requests
  and completes them one sector at a time using single-block PIO commands.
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
| Building packages on the board | Too slow at the board's core clock |

The current image is a soft-float initramfs with a small serial launcher.
Enable ext4 in Linux and boot the persistent root on partition 3. Build the
soft-float Yocto root filesystem with a shell, network configuration, SSH/SFTP
and package management, then publish matching packages to a signed LAN feed.
Keep the initramfs launcher as a bring-up and recovery option.
