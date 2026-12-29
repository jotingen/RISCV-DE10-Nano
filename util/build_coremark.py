"""Build unmodified EEMBC CoreMark for the DE10-Nano DDR3 firmware target."""

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
from time import perf_counter

from tool_env import setup_tool_path


ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = "https://github.com/eembc/coremark.git"
REVISION = "96a71e474305e2ba177bcc5427a46f5429582bc8"
SOURCES = ("core_list_join.c", "core_main.c", "core_matrix.c", "core_state.c", "core_util.c")


def find_gcc():
    for prefix in ("riscv-none-elf", "riscv32-unknown-elf", "riscv64-unknown-elf"):
        if gcc := shutil.which(prefix + "-gcc"):
            return gcc
    if local := os.getenv("LOCALAPPDATA"):
        for gcc in sorted(Path(local).glob("xPacks/xpack-riscv-none-elf-gcc-*/bin/riscv-none-elf-gcc.exe"),
                          reverse=True):
            return str(gcc)
    return None


def run_simulator(image, cycles, smoke):
    exe = "soc_sim.exe" if os.name == "nt" else "soc_sim"
    simulator = ROOT / "build" / "soc-sim" / exe
    boot = ROOT / "build" / "sw" / "bootloader" / "bootloader_preloaded.bin"
    if not simulator.is_file():
        raise ValueError("SoC simulator not found; run the Build: SoC simulator (Verilator) task")
    if not boot.is_file():
        raise ValueError("Preload bootloader not found; run the Build: Firmware task")

    log_path = image.with_suffix(".log")
    log_name = log_path.relative_to(ROOT)
    print(f"Writing results to {log_name}", flush=True)
    with log_path.open("w", encoding="utf-8") as log:
        def report(line):
            print(line, end="", flush=True)
            log.write(line)
            log.flush()

        report(f"Simulator SHA-256: {hashlib.sha256(simulator.read_bytes()).hexdigest()}\n")
        started = perf_counter()
        validated = False
        failed = False
        with subprocess.Popen(
            [simulator, f"+boot={boot}", "--ddr", image, "--cycles", str(cycles)],
            cwd=ROOT, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, encoding="ascii",
        ) as sim:
            try:
                for line in sim.stdout:
                    report(line)
                    if line.rstrip("\n") == "CoreMark finished":
                        break
                    if line.startswith("Correct operation validated."):
                        validated = True
                    elif smoke and line == "ERROR! Must execute for at least 10 secs for a valid result!\n":
                        validated = True
                    elif "ERROR" in line or line.startswith("Cannot validate operation"):
                        failed = True
                else:
                    status = sim.wait()
                    raise ValueError(f"Simulator exited ({status}) before CoreMark finished "
                                     f"with a {cycles:,}-cycle budget; see {log_name}")
            finally:
                if sim.poll() is None:
                    sim.terminate()
        report(f"Wall clock (including startup and UART output): {perf_counter() - started:.1f} s\n")
        if failed or not validated:
            raise ValueError(f"Benchmark did not pass; see {log_name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iterations", type=int, default=1, help="fixed iteration count (default: 1)")
    parser.add_argument("--mode", choices=("performance", "validation"), default="performance")
    parser.add_argument("--gcc", default=os.getenv("RISCV_GCC") or find_gcc())
    parser.add_argument("--run-cycles", type=int, metavar="N",
                        help="also run the simulator headless, with a budget of N core cycles")
    args = parser.parse_args()
    if not 0 < args.iterations <= 0x7fffffff:
        parser.error("--iterations must be a positive signed 32-bit integer")
    if not args.gcc:
        parser.error("RISC-V GCC not found; set RISCV_GCC or pass --gcc")
    if args.run_cycles is not None and args.run_cycles < 1:
        parser.error("--run-cycles must be positive")

    source = ROOT / "build" / "coremark-src"
    output = ROOT / "build" / "sw" / "benchmarks" / "coremark"
    port = ROOT / "sw" / "ports" / "coremark"
    lib = ROOT / "sw" / "lib"
    common = ROOT / "sw" / "common"
    image = output / f"{args.mode}-{args.iterations}.bin"
    elf = image.with_suffix(".elf")

    def run(*command, check=True, **kwargs):
        return subprocess.run(command, check=check, cwd=ROOT, **kwargs)

    try:
        if not source.exists():
            run("git", "init", "--quiet", source)
        git = ("git", "-C", source)
        if not (source / ".git").is_dir():
            raise ValueError(f"CoreMark source is not a standalone Git checkout: {source}")
        if run(*git, "status", "--porcelain", capture_output=True).stdout:
            raise ValueError(f"CoreMark source is modified: {source}")
        if run(*git, "cat-file", "-e", REVISION + "^{commit}",
               capture_output=True, check=False).returncode != 0:
            run(*git, "fetch", "--quiet", "--depth=1", UPSTREAM, REVISION)
        run(*git, "checkout", "--quiet", "--detach", REVISION)

        output.mkdir(parents=True, exist_ok=True)
        flags = ("-O2", "-march=rv32imc_zicsr", "-mabi=ilp32", "-mcmodel=medany",
                 "-ffreestanding", "-msmall-data-limit=0", "-mno-relax")
        run(args.gcc, *flags, "-nostdlib", f"-T{common / 'ld' / 'ddr3.ld'}",
            "-Wl,-e,_start", f"-I{source}", f"-I{port}", f"-I{lib}",
            f"-D{args.mode.upper()}_RUN=1", f"-DITERATIONS={args.iterations}",
            '-DFLAGS_STR="' + " ".join(flags) + '"',
            port / "start.S", *(source / name for name in SOURCES), port / "core_portme.c",
            lib / "uart.c", lib / "utils.c", lib / "printf.c", "-lgcc", "-o", elf)
        objcopy = run(args.gcc, "-print-prog-name=objcopy", capture_output=True, text=True).stdout.strip()
        run(objcopy, "-O", "binary", elf, image)
        print(image.relative_to(ROOT), flush=True)
        if args.run_cycles is not None:
            run_simulator(image, args.run_cycles, smoke=args.iterations == 1)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"CoreMark: {error}\n")
    except KeyboardInterrupt:
        parser.exit(130)


if __name__ == "__main__":
    setup_tool_path()
    main()
