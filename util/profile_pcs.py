"""Map a soc_sim profile's PC samples to functions.

The simulator samples the PC of the next instruction to retire every
pc_samples.interval profiled cycles, so a function's share of the samples
approximates its share of run time, including stalls at the ROB head.

Usage: python util/profile_pcs.py <profile.json> <program.elf> [--top N] [--pcs N]
"""

import argparse
import bisect
import json
import subprocess
import sys

from tool_env import setup_tool_path


def load_symbols(elf):
    setup_tool_path()
    out = subprocess.run(["riscv-none-elf-nm", "-n", "-S", "--defined-only", "-C", elf],
                         check=True, capture_output=True, text=True).stdout
    starts, names, ends = [], [], []
    for line in out.splitlines():
        parts = line.split(maxsplit=3)
        if len(parts) == 4 and parts[2] in "tTwW":
            start = int(parts[0], 16)
            starts.append(start)
            ends.append(start + int(parts[1], 16))
            names.append(parts[3])
    return starts, ends, names


def lookup(symbols, pc):
    starts, ends, names = symbols
    i = bisect.bisect_right(starts, pc) - 1
    return names[i] if i >= 0 and pc < ends[i] else f"?{pc:#010x}"


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("profile")
    parser.add_argument("elf")
    parser.add_argument("--top", type=int, default=30, help="functions to list")
    parser.add_argument("--pcs", type=int, default=0, help="also list the hottest N PCs")
    args = parser.parse_args()

    with open(args.profile, encoding="utf-8") as f:
        samples = json.load(f).get("pc_samples")
    if not samples or not samples["total"]:
        sys.exit("Profile has no PC samples")
    symbols = load_symbols(args.elf)
    total = samples["total"]
    listed = sum(count for _, count in samples["top"])
    by_function = {}
    for pc, count in samples["top"]:
        name = lookup(symbols, int(pc, 16))
        by_function[name] = by_function.get(name, 0) + count

    print(f"{total} samples every {samples['interval']} cycles; "
          f"top {len(samples['top'])} of {samples['distinct']} PCs cover {100 * listed / total:.1f}%")
    print(f"{'samples':>9} {'share':>6}  function")
    for name, count in sorted(by_function.items(), key=lambda kv: -kv[1])[:args.top]:
        print(f"{count:9d} {100 * count / total:5.1f}%  {name}")
    if args.pcs:
        print(f"\n{'samples':>9} {'share':>6}  pc          function")
        for pc, count in samples["top"][:args.pcs]:
            print(f"{count:9d} {100 * count / total:5.1f}%  {pc}  {lookup(symbols, int(pc, 16))}")


if __name__ == "__main__":
    main()
