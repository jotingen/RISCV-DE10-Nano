"""Build the board's Verilated RTL and native UART console runner."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

from prepare_verilator_models import LIBRARIES, find_libraries, prepare
from prepare_line_fetch import BOARD, LINE_DEFINE, core_sources

ROOT = Path(__file__).resolve().parents[1]


def line_fetch_sources(core, out):
    sources = ["hw/rtl/soc/wishbone_pkg.sv", *core_sources(core), "hw/boards/de10nano/rtl/de10_cpu.sv"]
    core_list, _, board_sources = (BOARD / "de10nano.f").read_text().partition("\n")
    if core_list != "-f hw/boards/de10nano/sv-riscv.f":
        raise ValueError("unexpected board source list")
    source_list = out / "de10nano-line-fetch.f"
    out.mkdir(parents=True, exist_ok=True)
    source_list.write_text("\n".join(sources) + "\n" + board_sources)
    return source_list


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verilator", help="Verilator executable (defaults to the local install or PATH)")
    parser.add_argument("--sim-lib", help="Directory holding Intel simulation libraries")
    parser.add_argument("--cxx", default=os.getenv("CXX", "g++"), help="Host GCC/Clang C++ compiler")
    parser.add_argument("--jobs", "-j", type=int, default=min(os.cpu_count() or 1, 8))
    parser.add_argument("--core-root", type=Path, help="build native-line fetch with this sv-riscv checkout")
    args = parser.parse_args()
    env = os.environ.copy()
    exe = ".exe" if os.name == "nt" else ""
    local = ROOT / "build" / "verilator-tool" / "verilator"
    local_bin = local / "bin" / ("verilator_bin.exe" if exe else "verilator")
    verilator = args.verilator or (str(local_bin) if local_bin.is_file() else "verilator")
    if Path(verilator).resolve() == local_bin.resolve():
        env["VERILATOR_ROOT"] = local.as_posix()
    cxx = shutil.which(args.cxx)
    make = shutil.which("make") or shutil.which("mingw32-make")
    if not cxx or not make or not shutil.which(verilator):
        parser.exit(1, "Verilator, GNU Make and a host GCC/Clang C++ compiler must be installed.\n")
    if args.jobs < 1:
        parser.error("--jobs must be positive")

    build = ROOT / "build"
    out = build / ("soc-sim-lines" if args.core_root else "soc-sim")
    try:
        board_sources = line_fetch_sources(args.core_root, out) if args.core_root else "hw/boards/de10nano/de10nano.f"
        if args.sim_lib or not all((build / lib / model).is_file() for lib, model in
                                   (("altera_mf", "dcfifo.v"), ("220model", "lpm_add_sub.v"))):
            source = find_libraries(args.sim_lib)
            for lib in LIBRARIES:
                prepare(source / f"{lib}.v", build / lib)
        subprocess.run([
            verilator, "--cc", "--exe", "--savable", "--no-timing", "--no-std-package", "-Wno-fatal",
            "--Mdir", str(out), "--top-module", "top",
            "-o", "soc_sim" + exe, "+define+SIM+SOC_RUNNER",
            *([f"+define+{LINE_DEFINE}"] if args.core_root else []),
            "-CFLAGS", "-DVL_TIME_CONTEXT",
            *(["-LDFLAGS", "-lpsapi -lgdi32"] if exe else []),
            "-Ibuild/220model", "-Ibuild/altera_mf",
            "-f", str(board_sources), "hw/lint/verilator.vlt",
            "dv/verilator/sim_boot_ram.sv", (ROOT / "dv" / "verilator" / "soc_runner.cpp").as_posix(),
        ], cwd=ROOT, env=env, check=True)
        # The Windows Verilator wheel records the MSVC path of its build host.
        # Override it with the user's native compiler and use GNU make rules.
        compiler = Path(cxx).resolve().as_posix()
        ar_name = subprocess.check_output([cxx, "-print-prog-name=ar"], text=True).strip()
        ar = shutil.which(ar_name)
        if not ar:
            raise ValueError(f"Cannot find archiver reported by {cxx}: {ar_name}")
        # Quote tool paths inside make recipe expansions too (not just argv).
        ar = Path(ar).resolve().as_posix().replace(" ", r"\ ")
        subprocess.run([
            make, "-C", str(out), "-f", "Vtop.mk", f"-j{args.jobs}",
            f'CXX="{compiler}"', f'LINK="{compiler}"', f"AR={ar}",
            f'PYTHON3="{Path(sys.executable).as_posix()}"', "CFG_CXXFLAGS_STD=-std=c++17",
        ], env=env, check=True)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Cannot build SoC simulator: {error}\n")
    print(out / ("soc_sim" + exe))


if __name__ == "__main__":
    main()
