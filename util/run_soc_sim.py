"""Run a bare-metal binary in the SoC simulator from SD or preloaded DDR3."""

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from make_sd_boot_image import DDR_BASE, DDR_END, FIRST_PARTITION
from make_uboot_sd import build_image
from tool_env import setup_tool_path

ROOT = Path(__file__).resolve().parents[1]
BOOT_SCRIPT_ADDR = 0x10800000  # CONFIG_SYS_LOAD_ADDR in de10nano_defconfig
PRELOAD_ROM = ROOT / "build" / "sw" / "bootloader" / "bootloader_preloaded.bin"


def boot_cache_path(simulator, card):
    key = hashlib.sha256(simulator.read_bytes())
    key.update((ROOT / "sw" / "uboot" / "de10nano-spl.bin").read_bytes())
    key.update(card.stat().st_size.to_bytes(8, "big"))
    with card.open("rb") as image:
        # Nothing in the FAT partition has been read at the checkpoint.
        key.update(image.read(FIRST_PARTITION))
    return simulator.with_name(f"boot-{key.hexdigest()}.state")


def run(args):
    """Run the simulator, letting it finish its profile after Ctrl-C."""
    with subprocess.Popen(args, cwd=ROOT) as process:
        while True:
            try:
                return process.wait()
            except KeyboardInterrupt:
                pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path, help=f"raw binary linked to start at {DDR_BASE:#x}")
    parser.add_argument("--cycles", type=int, help="stop after this many core cycles from launch or restore")
    boot = parser.add_mutually_exclusive_group()
    boot.add_argument("--cold-boot", action="store_true", help="run SD boot from reset without the checkpoint cache")
    boot.add_argument("--preloaded", action="store_true", help="load the binary directly into DDR3 and skip U-Boot")
    parser.add_argument("--boot-rom", type=Path, help="override the on-chip boot binary for --preloaded")
    parser.add_argument("--profile", type=Path, metavar="JSON", help="save core profiling counters to this file")
    parser.add_argument("--nodisplay", action="store_true", help="run without the Waveshare TFT window (shown by default on Windows)")
    parser.add_argument("--simulator", type=Path, help="simulator executable (default build/soc-sim/soc_sim; see build_soc_sim.py --out)")
    args = parser.parse_args()
    if args.cycles is not None and args.cycles < 1:
        parser.error("--cycles must be positive")
    if args.boot_rom is not None and not args.preloaded:
        parser.error("--boot-rom requires --preloaded")

    exe = "soc_sim.exe" if os.name == "nt" else "soc_sim"
    simulator = (args.simulator or ROOT / "build" / "soc-sim" / exe).resolve()
    try:
        max_size = (DDR_END if args.preloaded else BOOT_SCRIPT_ADDR) - DDR_BASE
        if not 0 < args.program.stat().st_size <= max_size:
            limit = "fit in DDR3" if args.preloaded else "fit below boot.scr"
            parser.error(f"the program must be 1 to {max_size} bytes to {limit}")
        if not simulator.is_file():
            parser.exit(1, f"Simulator not found: {simulator}. Run python util\\build_soc_sim.py first.\n")

        sim_args = [simulator]
        if args.cycles is not None:
            sim_args.extend(["--cycles", str(args.cycles)])
        if args.profile is not None:
            sim_args.extend(["--profile", str(args.profile.resolve())])
        if os.name == "nt" and not args.nodisplay:
            sim_args.append("--display")
        if args.preloaded:
            rom = (args.boot_rom or PRELOAD_ROM).resolve()
            if not rom.is_file():
                hint = " Run make sw to build it." if args.boot_rom is None else ""
                parser.exit(1, f"Preloaded boot ROM not found: {rom}.{hint}\n")
            return run([*sim_args, "--ddr", args.program.resolve(), f"+boot={rom}"])

        missing = [tool for tool in ("mkimage", "mformat", "mcopy") if not shutil.which(tool)]
        if missing:
            parser.exit(1, f"SD image tools not found on PATH: {', '.join(missing)}\n")

        with tempfile.TemporaryDirectory(prefix="de10-sim-", dir=simulator.parent) as directory:
            work = Path(directory)
            payload = work / "program.bin"
            shutil.copyfile(args.program, payload)
            script = work / "boot.scr"
            command = script.with_suffix(".cmd")
            addr = f"{DDR_BASE:#x}"
            command.write_bytes(f"if fatload mmc 0:1 {addr} {payload.name}; then go {addr}; fi\n".encode("ascii"))
            subprocess.run(["mkimage", "-A", "riscv", "-O", "u-boot", "-T", "script", "-C", "none",
                            "-n", "DE10 bare-metal program", "-d", command.name, script.name],
                           cwd=work, stdout=subprocess.DEVNULL, check=True)
            card = work / "card.img"
            build_image(card, [script, payload])

            sim_args.extend(["--sd-image", card])
            if args.cold_boot:
                return run(sim_args)
            cache = boot_cache_path(simulator, card)
            if cache.is_file():
                print("Resuming from the U-Boot checkpoint.", file=sys.stderr, flush=True)
                return run([*sim_args, "--restore-boot-state", cache])
            pending = work / "boot.state"
            try:
                return run([*sim_args, "--save-boot-state", pending])
            finally:
                if pending.is_file():
                    pending.replace(cache)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Cannot run SoC simulator: {error}\n")
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    setup_tool_path()
    sys.exit(main())
