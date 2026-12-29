"""Wrap a DDR3-linked binary in a U-Boot legacy header at SD sector 0x100."""

import argparse
from pathlib import Path
import struct
import zlib

from tool_env import setup_tool_path

SECTOR_SIZE = 512
IMAGE_OFFSET = 0x100 * SECTOR_SIZE
FIRST_PARTITION = 0x4000 * SECTOR_SIZE
HEADER = struct.Struct(">7I4B32s")
DDR_BASE = 0x10000000
DDR_END = 0x14000000


def address(value):
    return int(value, 0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path)
    parser.add_argument("image", type=Path)
    parser.add_argument("--load", type=address, default=DDR_BASE)
    parser.add_argument("--entry", type=address, help="defaults to --load")
    args = parser.parse_args()
    load = args.load
    entry = load if args.entry is None else args.entry
    max_size = FIRST_PARTITION - IMAGE_OFFSET - HEADER.size
    try:
        with args.program.open("rb") as program:
            payload = program.read(max_size + 1)
        size = len(payload)
        if not 0 < size <= max_size:
            parser.error(f"the SD boot program must be 1 to {max_size} bytes")
        if not DDR_BASE <= load <= DDR_END - size or not load <= entry < load + size or entry & 1:
            parser.error("payload must fit in DDR3 and its entry must be aligned within it")

        name = args.program.stem.encode("ascii", "replace")[:32]
        header = HEADER.pack(0x27051956, 0, 0, size, load, entry, zlib.crc32(payload),
                             17, 26, 5, 0, name)
        header = header[:4] + struct.pack(">I", zlib.crc32(header)) + header[8:]
        with args.image.open("wb") as image:
            image.write(bytes(IMAGE_OFFSET))
            image.write(header)
            image.write(payload)
            image.write(bytes((-(HEADER.size + size)) % SECTOR_SIZE))
    except OSError as error:
        parser.exit(1, f"Cannot create SD boot image: {error}\n")


if __name__ == "__main__":
    setup_tool_path()
    main()
