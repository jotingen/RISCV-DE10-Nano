#!/usr/bin/env python3
"""Build and run SVUnit unit tests with Questa/ModelSim or Verilator.

Replaces SVUnit's Perl runSVUnit/buildSVUnit flow. Each *_unit_test.sv file is
compiled and simulated in its own directory under build/dv-verilator (Verilator,
the default) or build/dv (--sim questa), mirroring dv/:

    dv/soc/soc_00_unit_test.sv -> build/dv-verilator/soc/soc_00_unit_test
    dv/apps/uart_demo/uart_demo_unit_test.sv -> build/dv-verilator/apps/uart_demo/uart_demo_unit_test

The repository root is on the include path, so tests and harnesses include
sources by repo-relative path, and `REPO_ROOT holds its absolute path for
run-time files such as firmware images.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import glob
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

from tool_env import setup_tool_path

ROOT = Path(__file__).resolve().parent.parent
SVUNIT_BASE = ROOT / "third_party" / "svunit" / "svunit_base"
BUILD = ROOT / "build"
DEFAULT_LIBS = ["altera_mf_ver", "220model_ver"]
DEFAULT_DEFINES = ["SIM", "RISCV_FORMAL"]
# Questa FSE's nodelocked license allows a single vsim session per machine.
SIM_SLOTS = threading.Semaphore(1)

TESTSUITE = """module __testsuite;
  import svunit_pkg::svunit_testsuite;

  string name = "__ts";
  svunit_testsuite svunit_ts;

  {name}_unit_test {name}_ut();

  function void build();
    {name}_ut.build();
    svunit_ts = new(name);
    svunit_ts.add_testcase({name}_ut.svunit_ut);
  endfunction

  task run();
    svunit_ts.run();
    {name}_ut.run();
    svunit_ts.report();
  endtask
endmodule
"""

TESTRUNNER = """module testrunner();
  import svunit_pkg::svunit_testrunner;

  string name = "testrunner";
  svunit_testrunner svunit_tr;

  __testsuite __ts();

  initial begin
    build();
    run();
    $finish();
  end

  function void build();
    svunit_tr = new(name);
    __ts.build();
    svunit_tr.add_testsuite(__ts.svunit_ts);
  endfunction

  task run();
    __ts.run();
    svunit_tr.report();
  endtask
endmodule
"""

# Verilator waves: bound into testrunner only when -w is given.
WAVES = """module __waves;
  initial begin
    $dumpfile("waves.vcd");
    $dumpvars;
  end
endmodule
bind testrunner __waves __waves();
"""


def find_verilator() -> Path:
    """Locate the local Verilator install (build/verilator-tool) or one on PATH."""
    local = BUILD / "verilator-tool" / "verilator" / "bin" / ("verilator_bin.exe" if os.name == "nt" else "verilator")
    if local.is_file():
        return local
    which = shutil.which("verilator_bin") or shutil.which("verilator")
    if which:
        return Path(which)
    sys.exit("error: could not find Verilator; pip install --target build/verilator-tool verilator==5.54.0 (see README)")


def find_timing_cxx() -> Path:
    """Find a C++20 compiler; Verilator --timing needs coroutines, which Questa's GCC 7 lacks."""
    if os.environ.get("CXX"):
        found = shutil.which(os.environ["CXX"])
        if found:
            return Path(found)
    local = os.getenv("LOCALAPPDATA")
    if local:
        for path in sorted(glob.glob(str(Path(local) / "xPacks" / "xpack-mingw-w64-gcc-*" / "bin" / "x86_64-w64-mingw32-g++.exe")),
                           reverse=True):
            return Path(path)
    which = shutil.which("x86_64-w64-mingw32-g++") or shutil.which("g++")
    if which:
        return Path(which)
    sys.exit("error: could not find a C++20 compiler for Verilator; install xPack MinGW-w64 GCC or set CXX")


def ensure_verilator_models() -> None:
    """Split the Intel altera_mf/220model libraries into per-module files for Verilator's -y search."""
    if all((BUILD / lib / model).is_file() for lib, model in (("altera_mf", "dcfifo.v"), ("220model", "lpm_add_sub.v"))):
        return
    from prepare_verilator_models import LIBRARIES, find_libraries, prepare
    source = find_libraries(None)
    for lib in LIBRARIES:
        prepare(source / f"{lib}.v", BUILD / lib)


def find_simulator() -> Path:
    """Locate the directory containing vlog/vsim."""
    candidates: list[Path] = []
    for env in ("QUESTA_HOME", "MODELSIM_HOME", "MTI_HOME"):
        if os.environ.get(env):
            home = Path(os.environ[env])
            candidates += [home, home / "win64", home / "win32aloem", home / "bin"]
    which = shutil.which("vsim")
    if which:
        candidates.append(Path(which).parent)
    for pattern in ("C:/altera/*/questa_fse/win64", "C:/intelFPGA*/*/questa_fse/win64",
                    "C:/intelFPGA*/*/modelsim_ase/win32aloem",
                    str(Path.home() / "intelFPGA*/*/questa_fse/bin"),
                    str(Path.home() / "intelFPGA*/*/modelsim_ase/bin")):
        candidates += [Path(p) for p in sorted(glob.glob(pattern), reverse=True)]
    for directory in candidates:
        if any((directory / name).exists() for name in ("vsim", "vsim.exe")):
            return directory
    sys.exit("error: could not find Questa/ModelSim vsim; add it to PATH or set QUESTA_HOME")


def output_dir(test: Path, simulator: str = "questa") -> Path:
    try:
        relative = test.parent.relative_to(ROOT / "dv")
    except ValueError:
        relative = Path(test.parent.name)
    return BUILD / ("dv" if simulator == "questa" else "dv-verilator") / relative / test.stem


def unit_name(test: Path) -> str:
    match = re.search(r"^\s*module\s+(\w+)_unit_test\b", test.read_text(), re.MULTILINE)
    if not match:
        raise ValueError(f"{test}: no 'module <name>_unit_test' declaration found")
    return match.group(1)


def ensure_rvfi_monitor() -> None:
    """Generate the riscv-formal RVFI monitor included by the SoC testbench."""
    target = BUILD / "rvfi" / "riscv_rvfimon.v"
    if target.exists():
        return
    monitor = ROOT / "third_party" / "riscv-formal" / "monitor"
    target.parent.mkdir(parents=True, exist_ok=True)
    print(f"Generating {target.relative_to(ROOT).as_posix()}")
    result = subprocess.run([sys.executable, "generate.py", "-irv32imc", "-c", "6", "-a", "-p", "riscv_rvfimon"],
                            cwd=monitor, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"error: RVFI monitor generation failed:\n{result.stderr}")
    target.write_text(result.stdout)


def _force_remove(func, path, _exc):
    os.chmod(path, 0o777)
    func(path)


def run_test(test: Path, sim_dir: Path, args: argparse.Namespace) -> tuple[Path, bool, str]:
    out = output_dir(test)
    if (out / "work").exists():
        # OneDrive can mark generated directories read-only; stale vopt data breaks vsim.
        shutil.rmtree(out / "work", onerror=_force_remove)
    out.mkdir(parents=True, exist_ok=True)

    (out / ".__testsuite.sv").write_text(TESTSUITE.format(name=unit_name(test)))
    (out / ".testrunner.sv").write_text(TESTRUNNER)
    filelist = [
        f"+incdir+{test.parent.as_posix()}",
        f"+incdir+{ROOT.as_posix()}",
        f"+incdir+{SVUNIT_BASE.as_posix()}",
        f'+define+REPO_ROOT=\\"{ROOT.as_posix()}\\"',
        (SVUNIT_BASE / "svunit_pkg.sv").as_posix(),
        test.as_posix(),
        ".__testsuite.sv",
        ".testrunner.sv",
    ]
    (out / ".svunit.f").write_text("\n".join(filelist) + "\n")

    libs = [arg for lib in args.lib for arg in ("-L", lib)]
    defines = [f"+define+{d}" for d in args.define]
    vlog = [str(sim_dir / "vlog"), "-l", "compile.log", "-f", ".svunit.f", *defines, *libs, *args.compile_arg]
    # 8630: the generated RVFI DIVU checker evaluates rs1/rs2 for every retired
    # instruction, and warns whenever rs2 is zero even though that result is unused.
    vsim = [str(sim_dir / "vsim"), "-c", *libs, "-lib", "work", "-l", "run.log", "-suppress", "8630", *args.sim_arg]
    if args.wlf:
        vsim += ["-wlf", f"{test.stem}.wlf"]
    vsim += ["-do", "log -r /*; run -all; quit -f" if args.wlf else "run -all; quit -f", "testrunner"]

    log = []
    for cmd in ([str(sim_dir / "vlib"), "work"], vlog, vsim):
        if cmd is vsim:
            with SIM_SLOTS:
                result = subprocess.run(cmd, cwd=out, capture_output=True, text=True)
        else:
            result = subprocess.run(cmd, cwd=out, capture_output=True, text=True)
        log.append(result.stdout + result.stderr)
        if result.returncode != 0:
            return test, False, "".join(log)

    run_log = (out / "run.log").read_text(errors="replace")
    passed = re.search(r"\[testrunner\]: PASSED", run_log) is not None and not re.search(
        r"\[testrunner\]: FAILED|Error loading design|\*\* Fatal", run_log)
    return test, passed, "".join(log)


def run_test_verilator(test: Path, tools: tuple[Path, Path], args: argparse.Namespace) -> tuple[Path, bool, str]:
    verilator, cxx = tools
    out = output_dir(test, "verilator")
    out.mkdir(parents=True, exist_ok=True)
    (out / ".__testsuite.sv").write_text(TESTSUITE.format(name=unit_name(test)))
    (out / ".testrunner.sv").write_text(TESTRUNNER)
    (out / ".waves.sv").write_text(WAVES)
    obj = out / ("obj-waves" if args.wlf else "obj")
    env = os.environ.copy()
    if verilator.parent.parent.joinpath("include", "verilated.h").is_file():
        env["VERILATOR_ROOT"] = verilator.parent.parent.as_posix()
    env["PATH"] = str(cxx.parent) + os.pathsep + env["PATH"]
    defines = [f"+define+{d}" for d in args.define]
    command = [
        str(verilator), "--cc", "--exe", "--main", "--timing", "--assert", "-Wno-fatal", "-Wno-lint", "-Wno-style",
        "--Mdir", obj.as_posix(), "--top-module", "testrunner", "-o", "sim" + (".exe" if os.name == "nt" else ""),
        "-CFLAGS", "-DVL_TIME_CONTEXT",
        *(["-LDFLAGS", "-static -lpsapi -lgdi32"] if os.name == "nt" else []),
        *(["--trace", "--trace-structs", "--trace-underscore"] if args.wlf else []),
        f"+incdir+{test.parent.as_posix()}", f"+incdir+{ROOT.as_posix()}", f"+incdir+{SVUNIT_BASE.as_posix()}",
        f'+define+REPO_ROOT="{ROOT.as_posix()}"', *defines,
        "-y", (BUILD / "altera_mf").as_posix(), "-y", (BUILD / "220model").as_posix(),
        (ROOT / "hw" / "lint" / "verilator.vlt").as_posix(),
        (SVUNIT_BASE / "svunit_pkg.sv").as_posix(), test.as_posix(),
        (out / ".__testsuite.sv").as_posix(), (out / ".testrunner.sv").as_posix(),
        *([(out / ".waves.sv").as_posix()] if args.wlf else []),
        *args.compile_arg,
    ]
    with open(out / "compile.log", "w", encoding="utf-8") as report:
        result = subprocess.run(command, cwd=out, env=env, stdout=report, stderr=subprocess.STDOUT)
        if result.returncode == 0:
            ar = shutil.which(subprocess.run([str(cxx), "-print-prog-name=ar"], text=True,
                                             capture_output=True).stdout.strip())
            compiler = cxx.resolve().as_posix()
            make = shutil.which("make") or shutil.which("mingw32-make")
            make_args = ["SHELL=sh.exe", "VK_PCH_I_FAST=", "VK_PCH_I_SLOW="] if os.name == "nt" else []
            result = subprocess.run([
                make, "-C", obj.as_posix(), "-f", "Vtestrunner.mk", f"-j{args.make_jobs}", *make_args,
                f'CXX="{compiler}"', f'LINK="{compiler}"',
                f"AR={Path(ar).resolve().as_posix().replace(' ', chr(92) + ' ')}" if ar else "AR=ar",
                f'PYTHON3="{Path(sys.executable).as_posix()}"',
                "CFG_CXXFLAGS_STD=-std=c++20", "CFG_CXXFLAGS_COROUTINES=-fcoroutines", "OPT_FAST=-O2",
            ], env=env, stdout=report, stderr=subprocess.STDOUT)
    compile_text = (out / "compile.log").read_text(errors="replace")
    if result.returncode != 0:
        errors = [line for line in compile_text.splitlines() if "%Error" in line or "error:" in line]
        return test, False, "\n".join((errors or compile_text.splitlines())[-40:])

    exe = obj / ("sim" + (".exe" if os.name == "nt" else ""))
    sim = [str(exe), *args.sim_arg]
    with open(out / "run.log", "w", encoding="utf-8") as report:
        result = subprocess.run(sim, cwd=out, env=env, stdout=report, stderr=subprocess.STDOUT)
    run_log = (out / "run.log").read_text(errors="replace")
    passed = result.returncode == 0 and re.search(r"\[testrunner\]: PASSED", run_log) is not None and not re.search(
        r"\[testrunner\]: FAILED|%Error|%Fatal", run_log)
    return test, passed, run_log


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("tests", nargs="*", help="unit test files or directories (default: dv)")
    parser.add_argument("--sim", choices=["verilator", "questa"], default="verilator",
                        help="simulator (default verilator: no license, tests run in parallel; questa: Questa/ModelSim)")
    parser.add_argument("-j", "--jobs", type=int, default=None,
                        help="parallel tests (default: CPU count for questa compiles, CPU/4 for verilator)")
    parser.add_argument("--make-jobs", type=int, default=4, help="C++ compile jobs per Verilator model")
    parser.add_argument("-s", "--sim-jobs", type=int, default=1, help="concurrent vsim sessions (default 1, Questa FSE license limit)")
    parser.add_argument("-d", "--define", action="append", default=None, help=f"macro (default: {DEFAULT_DEFINES})")
    parser.add_argument("-L", "--lib", action="append", default=None, help=f"simulation library (default: {DEFAULT_LIBS})")
    parser.add_argument("-c", "--compile-arg", action="append", default=[], help="extra compile argument (vlog or verilator)")
    parser.add_argument("-r", "--sim-arg", action="append", default=[], help="extra simulation argument (vsim or the Verilator executable)")
    parser.add_argument("-w", "--wlf", action="store_true",
                        help="log all signals (Questa: <test>.wlf; Verilator: waves.vcd)")
    parser.add_argument("-v", "--verbose", action="store_true", help="print simulator output for passing tests")
    args = parser.parse_args()
    args.define = args.define if args.define is not None else DEFAULT_DEFINES
    args.lib = args.lib if args.lib is not None else DEFAULT_LIBS

    tests: list[Path] = []
    for item in args.tests or [str(ROOT / "dv")]:
        path = Path(item).resolve()
        tests += sorted(path.rglob("*_unit_test.sv")) if path.is_dir() else [path]
    if not tests:
        sys.exit("error: no *_unit_test.sv files found")

    global SIM_SLOTS
    SIM_SLOTS = threading.Semaphore(max(1, args.sim_jobs))
    ensure_rvfi_monitor()
    if args.sim == "verilator":
        ensure_verilator_models()
        tools = (find_verilator(), find_timing_cxx())
        print(f"Simulator: {tools[0]} (C++: {tools[1]})")
        jobs = args.jobs or max(1, (os.cpu_count() or 4) // 4)
        runner = lambda t: run_test_verilator(t, tools, args)
    else:
        sim_dir = find_simulator()
        print(f"Simulator: {sim_dir}")
        jobs = args.jobs or os.cpu_count() or 1
        runner = lambda t: run_test(t, sim_dir, args)
    start = time.monotonic()
    failures = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as pool:
        for test, passed, log in pool.map(runner, tests):
            name = test.relative_to(ROOT).as_posix() if test.is_relative_to(ROOT) else str(test)
            print(f"{'PASS' if passed else 'FAIL'}  {name}  ({output_dir(test, args.sim).relative_to(ROOT).as_posix()})",
                  flush=True)
            if not passed:
                failures.append(name)
            if args.verbose or not passed:
                print(log)
    print(f"\n{len(tests) - len(failures)}/{len(tests)} passed in {time.monotonic() - start:.0f}s")
    return 1 if failures else 0


if __name__ == "__main__":
    setup_tool_path()
    sys.exit(main())
