"""Build the board's Verilated RTL and native UART console runner."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

from prepare_verilator_models import LIBRARIES, find_libraries, prepare
from tool_env import setup_tool_path

ROOT = Path(__file__).resolve().parents[1]


def commit(path):
    """Return the checkout's commit, marked -dirty for uncommitted tracked changes."""
    try:
        head = subprocess.check_output(["git", "-C", str(path), "rev-parse", "HEAD"], text=True).strip()
        dirty = subprocess.check_output(["git", "-C", str(path), "status", "--porcelain",
                                         "--untracked-files=no", "--ignore-submodules=dirty"], text=True)
    except (OSError, subprocess.CalledProcessError):
        return "unknown"
    return head + ("-dirty" if dirty.strip() else "")


def write_build_info(out):
    """Record source revisions for profile metadata, rewriting only on change."""
    header = out / "soc_build_info.h"
    text = (f'#define SOC_COMMIT "{commit(ROOT)}"\n'
            f'#define SV_RISCV_COMMIT "{commit(ROOT / "third_party" / "sv-riscv")}"\n')
    if not header.is_file() or header.read_text() != text:
        header.write_text(text)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verilator", help="Verilator executable (defaults to the local install or PATH)")
    parser.add_argument("--sim-lib", help="Directory holding Intel simulation libraries")
    parser.add_argument("--cxx", default=os.getenv("CXX", "g++"), help="Host GCC/Clang C++ compiler")
    parser.add_argument("--jobs", "-j", type=int, default=min(os.cpu_count() or 1, 8))
    parser.add_argument("--define", "-D", action="append", default=[], metavar="NAME[=VALUE]",
                        help="extra Verilog define, e.g. DE10_STORE_BUFFER_BYTES=0")
    parser.add_argument("--out", type=Path, default=ROOT / "build" / "soc-sim",
                        help="build directory (default build/soc-sim); use one per configuration")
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
    out = args.out.resolve()
    try:
        if args.sim_lib or not all((build / lib / model).is_file() for lib, model in
                                   (("altera_mf", "dcfifo.v"), ("220model", "lpm_add_sub.v"))):
            source = find_libraries(args.sim_lib)
            for lib in LIBRARIES:
                prepare(source / f"{lib}.v", build / lib)
        subprocess.run([
            verilator, "--cc", "--exe", "--savable", "--no-timing", "--no-std-package", "-Wno-fatal",
            "--Mdir", str(out), "--top-module", "top",
            "-o", "soc_sim" + exe, "+define+SIM+SOC_RUNNER", *(f"+define+{d}" for d in args.define),
            "-CFLAGS", "-DVL_TIME_CONTEXT",
            *(["-LDFLAGS", "-lpsapi -lgdi32"] if exe else []),
            "-Ibuild/220model", "-Ibuild/altera_mf", "-Idv/verilator",
            "-f", "hw/boards/de10nano/de10nano.f", "hw/lint/verilator.vlt",
            "dv/verilator/sim_boot_ram.sv", (ROOT / "dv" / "verilator" / "soc_runner.cpp").as_posix(),
        ], cwd=ROOT, env=env, check=True)
        write_build_info(out)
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
    setup_tool_path()
    main()
