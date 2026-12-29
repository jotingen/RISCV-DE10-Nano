"""Preload the Doom binary and IWAD into the simulator's DDR3 image."""

import argparse
from pathlib import Path
import shutil

from tool_env import setup_tool_path


WAD_OFFSET = 26 * 1024**2  # 0x11a00000, see sw/ports/doom/doom.ld
WAD_LIMIT = 32 * 1024**2


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path)
    parser.add_argument("wad", type=Path)
    parser.add_argument("image", type=Path)
    args = parser.parse_args()
    try:
        size = args.wad.stat().st_size
        if not 0 < args.program.stat().st_size < WAD_OFFSET:
            parser.error("Doom binary must fit below the IWAD in DDR3")
        with args.wad.open("rb") as wad, args.program.open("rb") as program:
            if not 12 <= size <= WAD_LIMIT or wad.read(4) != b"IWAD":
                parser.error("game data must be a Doom IWAD of at most 32 MiB")
            wad.seek(0)
            with args.image.open("wb") as image:
                shutil.copyfileobj(program, image)
                image.seek(WAD_OFFSET)
                shutil.copyfileobj(wad, image)
                image.seek(WAD_OFFSET + WAD_LIMIT)
                image.write(f"{size:x}\0".encode("ascii"))
    except OSError as error:
        parser.exit(1, f"Cannot build Doom DDR3 image: {error}\n")


if __name__ == "__main__":
    setup_tool_path()
    main()
