"""Boot a bare-metal binary in the SoC simulator via a temporary SD card."""

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from make_sd_boot_image import DDR_BASE, FIRST_PARTITION
from make_uboot_sd import build_image

ROOT = Path(__file__).resolve().parents[1]
BOOT_SCRIPT_ADDR = 0x10800000  # CONFIG_SYS_LOAD_ADDR in de10nano_defconfig
# Local copies of mkimage/mtools installed by util/build_uboot.sh.
TOOL_DIRS = (
    ROOT / "build" / "uboot" / "u-boot-2025.10" / "tools",
    ROOT / "build" / "uboot" / "msys64" / "ucrt64" / "bin",
    ROOT / "build" / "uboot" / "msys64" / "usr" / "bin",
)


def add_local_tools_to_path():
    found = [str(path) for path in TOOL_DIRS if path.is_dir()]
    if found:
        os.environ["PATH"] = os.pathsep.join([*found, os.environ.get("PATH", "")])


def boot_cache_path(simulator, card):
    key = hashlib.sha256(simulator.read_bytes())
    key.update((ROOT / "sw" / "uboot" / "de10nano-spl.bin").read_bytes())
    key.update(card.stat().st_size.to_bytes(8, "big"))
    with card.open("rb") as image:
        # Nothing in the FAT partition has been read at the checkpoint.
        key.update(image.read(FIRST_PARTITION))
    return simulator.with_name(f"boot-{key.hexdigest()}.state")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path, help=f"raw binary linked to start at {DDR_BASE:#x}")
    parser.add_argument("--cycles", type=int, help="stop after this many core cycles from launch or restore")
    parser.add_argument("--cold-boot", action="store_true", help="boot from reset without using the checkpoint cache")
    parser.add_argument("--fetch-lines", action="store_true", help="use the simulator built with --core-root")
    parser.add_argument("--nodisplay", action="store_true", help="run without the Waveshare TFT window (shown by default on Windows)")
    args = parser.parse_args()
    if args.cycles is not None and args.cycles < 1:
        parser.error("--cycles must be positive")

    exe = "soc_sim.exe" if os.name == "nt" else "soc_sim"
    simulator = ROOT / "build" / ("soc-sim-lines" if args.fetch_lines else "soc-sim") / exe
    try:
        max_size = BOOT_SCRIPT_ADDR - DDR_BASE
        if not 0 < args.program.stat().st_size <= max_size:
            parser.error(f"the program must be 1 to {max_size} bytes to fit below boot.scr")
        if not simulator.is_file():
            options = " --core-root <path-to-sv-riscv>" if args.fetch_lines else ""
            parser.exit(1, f"Simulator not found: {simulator}. Run python util\\build_soc_sim.py{options} first.\n")
        add_local_tools_to_path()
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

            sim_args = [simulator, "--sd-image", card]
            if args.cycles is not None:
                sim_args.extend(["--cycles", str(args.cycles)])
            if os.name == "nt" and not args.nodisplay:
                sim_args.append("--display")
            if args.cold_boot:
                return subprocess.run(sim_args, cwd=ROOT).returncode
            cache = boot_cache_path(simulator, card)
            if cache.is_file():
                print("Resuming from the U-Boot checkpoint.", file=sys.stderr, flush=True)
                return subprocess.run([*sim_args, "--restore-boot-state", cache], cwd=ROOT).returncode
            pending = work / "boot.state"
            try:
                return subprocess.run([*sim_args, "--save-boot-state", pending], cwd=ROOT).returncode
            finally:
                if pending.is_file():
                    pending.replace(cache)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Cannot run SoC simulator: {error}\n")
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
