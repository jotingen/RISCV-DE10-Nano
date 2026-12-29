"""Load a volatile DE10-Nano .sof over the onboard USB-Blaster JTAG cable."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOF = ROOT / "hw" / "boards" / "de10nano" / "quartus" / "output" / "quartus" / "DE10Nano.sof"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sof", type=Path, nargs="?", default=DEFAULT_SOF)
    parser.add_argument("--quartus-pgm", help="path to quartus_pgm if not on PATH")
    parser.add_argument("--cable", help="Quartus cable name or index; see --list")
    parser.add_argument("--device", type=int, default=2, help="FPGA's 1-based position on the JTAG chain (default: 2)")
    parser.add_argument("--list", action="store_true", help="list Quartus cables without programming")
    args = parser.parse_args()
    if args.device < 1:
        parser.error("--device must be positive")

    programmer = args.quartus_pgm or shutil.which("quartus_pgm")
    if programmer is None and (root := os.getenv("QUARTUS_ROOTDIR")):
        executable = "quartus_pgm.exe" if os.name == "nt" else "quartus_pgm"
        programmer = next((path for folder in ("bin64", "bin")
                           if (path := Path(root) / folder / executable).is_file()), None)
    if programmer is None:
        parser.error("quartus_pgm not found; set QUARTUS_ROOTDIR or pass --quartus-pgm")

    if args.list:
        command = [programmer, "-l"]
    else:
        sof = args.sof.resolve()
        if sof.suffix.lower() != ".sof" or not sof.is_file() or sof.stat().st_size == 0:
            parser.error(f"not a nonempty .sof file: {sof}")
        if any(char in str(sof) for char in ";@"):
            parser.error("the .sof path must not contain Quartus operation delimiters ';' or '@'")
        command = [programmer, "-m", "jtag"]
        if args.cable:
            command.extend(["-c", args.cable])
        command.extend(["-o", f"p;{sof}@{args.device}"])
    try:
        subprocess.run(command, check=True)
    except (OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Quartus Programmer failed: {error}\n")


if __name__ == "__main__":
    main()
