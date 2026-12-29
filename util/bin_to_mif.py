"""Convert a raw binary into a 32-bit Quartus memory initialization file."""

import argparse
from pathlib import Path

from tool_env import setup_tool_path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("mif", type=Path)
    parser.add_argument("--offset", type=lambda value: int(value, 0), default=0,
                        help="byte address of the binary's first byte")
    parser.add_argument("--words", type=int, required=True, help="memory depth")
    args = parser.parse_args()

    data = args.binary.read_bytes()
    size = args.words * 4
    if args.offset % 4 or args.offset + len(data) > size:
        parser.error("binary does not fit in the memory at that offset")
    image = bytearray(size)
    image[args.offset:args.offset + len(data)] = data

    lines = [f"DEPTH = {args.words};", "WIDTH = 32;", "ADDRESS_RADIX = HEX;",
             "DATA_RADIX = HEX;", "CONTENT BEGIN"]
    # Each word lists its bytes in address order, matching the SoC's bus lanes.
    lines += [f"{word:04X}: {image[4 * word:4 * word + 4].hex().upper()};"
              for word in range(args.words)]
    lines.append("END;")
    args.mif.write_text("\n".join(lines) + "\n", newline="\n")


if __name__ == "__main__":
    setup_tool_path()
    main()
