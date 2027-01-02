"""Build everything the DE10-Nano SD card needs from the current tree.

Puts the local tools and Quartus on PATH, then:

1. compiles the FPGA with the U-Boot SPL boot ROM (make fpga BOOT_ROM=spl),
   reusing the last compile when none of its inputs changed,
2. checks timing and retries at a lower core PLL clock if core setup fails,
3. writes build/fpga.rbf (make fpga-rbf) and the ARM build/hps/u-boot.scr,
4. optionally builds build/bringup.rbf, stages the Linux boot payload, and
   installs it on a card.

Examples:
    python util\\build_board.py                     # bitstream + ARM script
    python util\\build_board.py --skip-compile      # reuse the last compile
    python util\\build_board.py --force-compile     # recompile even if unchanged
    python util\\build_board.py --linux --card D:   # also stage and install Linux
"""

import argparse
import glob
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "util"))
from make_linux_sd_payload import missing_app_files  # noqa: E402
from tool_env import setup_tool_path  # noqa: E402

QUARTUS_DIR = ROOT / "hw" / "boards" / "de10nano" / "quartus"
QUARTUS_OUT = QUARTUS_DIR / "output" / "quartus"
SOF = QUARTUS_OUT / "DE10Nano.sof"
STA_REPORT = QUARTUS_OUT / "DE10Nano.sta.rpt"
# Written after each compile this script runs; records the inputs it used.
BUILD_STAMP = QUARTUS_OUT / "build_board.json"
SPL_ROM = ROOT / "sw" / "uboot" / "de10nano-spl.32.mif"
QSF_FILE = re.compile(r'^\s*set_global_assignment\s+-name\s+\w+_FILE\s+"?([^"\s]+)', re.MULTILINE)
TOP = ROOT / "hw" / "boards" / "de10nano" / "rtl" / "top.sv"
CORE_FREQ = re.compile(rb'(localparam CORE_CLK_FREQ = ")[\d.]+( MHz";)')
MIN_CORE_MHZ = 50
RETRY_CLOCK_RATIO = 0.95
TIMING_SUMMARY = re.compile(r".+ Model (Setup|Hold|Recovery|Removal|Minimum Pulse Width|Fmax) Summary")
LINUX_OUT = ROOT / "build" / "linux" / "out"


def find_quartus_bin():
    candidates = []
    if rootdir := os.getenv("QUARTUS_ROOTDIR"):
        candidates.append(Path(rootdir) / "bin64")
    for base in ("C:/altera", "C:/intelFPGA", "C:/intelFPGA_lite", "C:/altera_lite"):
        candidates += [Path(p) for p in sorted(glob.glob(f"{base}/*/quartus/bin64"), reverse=True)]
    for path in candidates:
        if (path / "quartus_sh.exe").is_file() or (path / "quartus_sh").is_file():
            return path
    return None


def setup_path():
    setup_tool_path()
    if shutil.which("quartus_sh") is None:
        quartus = find_quartus_bin()
        if quartus is None:
            sys.exit("Quartus not found: put quartus_sh on PATH or set QUARTUS_ROOTDIR")
        os.environ["PATH"] = os.pathsep.join([str(quartus), str(quartus.parent / "sopc_builder" / "bin"),
                                              os.environ["PATH"]])
    for tool in ("make", "quartus_sh", "mkimage"):
        if shutil.which(tool) is None:
            sys.exit(f"{tool} not found on PATH (see util/tool_env.py)")


def step(title):
    print(f"\n==== {title} ====", flush=True)


def run(*args):
    print("+ " + " ".join(str(a) for a in args), flush=True)
    result = subprocess.run([str(a) for a in args], cwd=ROOT)
    if result.returncode:
        sys.exit(f"FAILED ({result.returncode}): {' '.join(str(a) for a in args)}")


def make(*targets):
    run("make", *targets)


def timing_tables(lines):
    for i, line in enumerate(lines):
        if not line.startswith(";"):
            continue
        title = line.strip(" ;")
        match = TIMING_SUMMARY.fullmatch(title)
        if title != "Clocks" and match is None:
            continue
        rows = []
        for j in range(i + 4, len(lines)):
            if not lines[j].startswith(";"):
                break
            rows.append([cell.strip() for cell in lines[j].strip().strip(";").split(";")])
        yield title, match[1] if match else "Clocks", rows


def read_timing(lines):
    tables = list(timing_tables(lines))
    core_clocks = [
        (row[0], float(row[2]), float(row[3].removesuffix(" MHz")))
        for _, kind, rows in tables if kind == "Clocks" for row in rows
        if row[0].startswith("core_pll|") and row[0].endswith("|divclk")
    ]
    if len(core_clocks) != 1:
        raise ValueError("expected one core PLL output in the Clocks table")
    core, period, frequency = core_clocks[0]
    if not (math.isfinite(period) and period > 0 and math.isfinite(frequency)):
        raise ValueError("invalid core PLL clock in Clocks table")

    core_checks = set()
    failures = []
    fmax = []
    for title, kind, rows in tables:
        if kind == "Clocks":
            continue
        if not rows:
            raise ValueError(f"empty {title} table")
        if kind == "Fmax":
            fmax.extend(float(row[1].removesuffix(" MHz")) for row in rows if row[2] == core)
            continue
        for clock, raw_slack, *_ in rows:
            slack = float(raw_slack)
            if not math.isfinite(slack):
                raise ValueError(f"invalid slack in {title}: {raw_slack}")
            if clock == core:
                core_checks.add(kind)
            if slack < 0:
                failures.append((title, clock, slack, kind == "Setup" and clock == core))
    if not {"Setup", "Hold"} <= core_checks:
        raise ValueError("missing core setup or hold results")
    if fmax and not all(math.isfinite(limit) and limit > 0 for limit in fmax):
        raise ValueError("invalid core Fmax result")

    # Treat the full setup miss as additional cycle time, even for multicycle paths.
    limits = [1000 / (period - slack) for _, _, slack, retryable in failures if retryable]
    limit = min(limits + fmax) if limits else None
    return frequency, failures, min(fmax, default=None), limit


def compile_inputs():
    """Files a Quartus compile reads: the project, every file the QSF names
    (with the whole directory of each QIP), the Platform Designer IP and the
    SPL boot ROM."""
    qsf = QUARTUS_DIR / "DE10Nano.qsf"
    files = {QUARTUS_DIR / "DE10Nano.qpf", qsf, SPL_ROM}
    for name in QSF_FILE.findall(qsf.read_text(errors="replace")):
        path = (QUARTUS_DIR / name).resolve()
        if path.suffix.lower() == ".qip":
            files.update(p for p in path.parent.rglob("*") if p.is_file())
        else:
            files.add(path)
    files.update(p for p in (QUARTUS_DIR / "ip").rglob("*") if p.is_file())
    return sorted(files)


def input_fingerprint():
    digest = hashlib.sha256(str(shutil.which("quartus_sh")).encode())
    for path in compile_inputs():
        digest.update(os.path.relpath(path, ROOT).replace("\\", "/").encode() + b"\0")
        digest.update(hashlib.sha256(path.read_bytes()).digest() if path.is_file() else b"missing")
    return digest.hexdigest()


def write_stamp(inputs):
    BUILD_STAMP.write_text(json.dumps({"inputs": inputs, "sof": SOF.stat().st_mtime_ns,
                                       "sta": STA_REPORT.stat().st_mtime_ns}), encoding="ascii")


def reusable_compile(inputs):
    """Return "fit" when the last compile matches the inputs, "rom" when only
    the SOF's boot ROM was swapped since, or None when a compile is needed."""
    try:
        stamp = json.loads(BUILD_STAMP.read_text(encoding="ascii"))
        if stamp["inputs"] != inputs or STA_REPORT.stat().st_mtime_ns != stamp["sta"]:
            return None
        return "fit" if SOF.stat().st_mtime_ns == stamp["sof"] else "rom"
    except (OSError, ValueError, KeyError, TypeError):
        return None


def compile_fpga(target=None, inputs=None):
    step("Quartus compile (SPL boot ROM)" if target is None
         else f"Quartus recompile at {target} MHz (SPL boot ROM)")
    BUILD_STAMP.unlink(missing_ok=True)
    previous_report = STA_REPORT.stat().st_mtime_ns if STA_REPORT.is_file() else None
    if target is None:
        make("fpga", "BOOT_ROM=spl")
    else:
        original = TOP.read_bytes()
        updated, count = CORE_FREQ.subn(lambda m: m[1] + f"{target}.0".encode("ascii") + m[2], original)
        if count != 1:
            sys.exit(f"Expected one CORE_CLK_FREQ declaration in {TOP}; found {count}")
        try:
            TOP.write_bytes(updated)
            make("fpga", "BOOT_ROM=spl")
        finally:
            if TOP.read_bytes() != updated:
                sys.exit(f"{TOP} changed during Quartus compile; not overwriting it")
            TOP.write_bytes(original)
    if not STA_REPORT.is_file() or STA_REPORT.stat().st_mtime_ns == previous_report:
        sys.exit(f"Quartus did not write a fresh timing report: {STA_REPORT}")
    if inputs is not None:
        write_stamp(inputs)


def build_with_timing(*, skip_compile, ignore_timing, force_compile=False):
    inputs = None
    if skip_compile:
        if not SOF.is_file():
            sys.exit(f"--skip-compile needs an existing {SOF}")
    else:
        inputs = input_fingerprint()
        reuse = None if force_compile else reusable_compile(inputs)
        if reuse is None:
            compile_fpga(inputs=inputs)
        else:
            step("Quartus compile")
            print("FPGA inputs unchanged since the last compile; reusing it (--force-compile to rebuild)")
            if reuse == "rom":
                print("The SOF's boot ROM was swapped since; restoring the SPL ROM")
                make("fpga-swap-rom", "BOOT_ROM=spl")
                write_stamp(inputs)

    retry_ceiling = None
    while True:
        step("Timing")
        try:
            frequency, failures, fmax, limit = read_timing(STA_REPORT.read_text(errors="replace").splitlines())
        except (OSError, ValueError, IndexError) as error:
            sys.exit(f"Cannot verify timing in {STA_REPORT}: {error}")
        print(f"Fitted core PLL: {frequency:g} MHz")
        if fmax is not None:
            print(f"Core clock Fmax (lowest reported): {fmax:.2f} MHz")
        if frequency < MIN_CORE_MHZ or (retry_ceiling is not None and frequency > retry_ceiling):
            sys.exit(f"Fitted core PLL is outside the safe retry range; see {STA_REPORT}")
        if not failures:
            print("Timing met")
            return
        for title, clock, slack, _ in failures:
            print(f"{title}: {clock} slack {slack:g} ns")
        if limit is not None:
            print(f"Estimated core clock limit: {limit:.2f} MHz")
        if ignore_timing:
            print(f"WARNING: ignoring timing violations in {STA_REPORT}")
            return
        if skip_compile:
            sys.exit("Timing not met; rerun without --skip-compile to allow a PLL retry")
        if not all(retryable for _, _, _, retryable in failures):
            sys.exit(f"Timing not met outside core setup; lowering the PLL cannot safely address this. See {STA_REPORT}")

        retry_ceiling = min(limit * RETRY_CLOCK_RATIO, math.ceil(frequency) - 1)
        target = math.floor(retry_ceiling)
        if target < MIN_CORE_MHZ:
            sys.exit(f"Safe retry target is {target} MHz, below the {MIN_CORE_MHZ} MHz minimum. See {STA_REPORT}")
        print(f"Retrying at {target} MHz (at least 5% below the estimated limit)", flush=True)
        compile_fpga(target, inputs)


def stage_linux(card, dry_run):
    missing = [name for name in ("fw_jump.bin", "Image", "de10nano.dtb") if not (LINUX_OUT / name).is_file()]
    if missing:
        sys.exit(f"missing {', '.join(missing)} in {LINUX_OUT}; build with util/build_linux.sh <work-dir>")
    args = [sys.executable, "util/make_linux_sd_payload.py"]
    if not (missing := missing_app_files()):
        args.append("--apps")
    else:
        print(f"Missing {', '.join(missing)} (python util/build_linux_apps.py); staging without Doom/Bad Apple")
    run(*args)
    if card:
        args = [sys.executable, "util/prepare_program_sd.py", "--payload", "build/linux/out/sd",
                "--card", card, "--overwrite"]
        if dry_run:
            args.append("--dry-run")
        run(*args)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    compile_mode = parser.add_mutually_exclusive_group()
    compile_mode.add_argument("--skip-compile", action="store_true",
                              help="reuse the last Quartus compile without checking its inputs or retrying")
    compile_mode.add_argument("--force-compile", action="store_true",
                              help="recompile even if the FPGA inputs match the last compile")
    parser.add_argument("--bringup", action="store_true",
                        help="also build build/bringup.rbf (diagnostic boot ROM) by swapping the ROM")
    parser.add_argument("--ignore-timing", action="store_true", help="continue on timing violations without retrying")
    parser.add_argument("--linux", action="store_true", help="stage the Linux SD payload in build/linux/out/sd")
    parser.add_argument("--card", help="install the Linux payload on this card drive (implies --linux), e.g. E:")
    parser.add_argument("--dry-run", action="store_true", help="with --card: report card actions without writing")
    args = parser.parse_args()
    started = time.monotonic()
    setup_path()

    build_with_timing(skip_compile=args.skip_compile, ignore_timing=args.ignore_timing,
                      force_compile=args.force_compile)

    if args.bringup:
        step("Bring-up RBF (diagnostic boot ROM)")
        stamped = not args.skip_compile and reusable_compile(input_fingerprint()) == "fit"
        make("fpga-swap-rom", "BOOT_ROM=bringup")
        make("fpga-rbf", "RBF=build/bringup.rbf")
        make("fpga-swap-rom", "BOOT_ROM=spl")
        if stamped:
            write_stamp(input_fingerprint())

    step("FPGA RBF")
    make("fpga-rbf")
    step("ARM handoff script")
    make("hps-script")

    if args.linux or args.card:
        step("Linux SD payload")
        stage_linux(args.card, args.dry_run)

    minutes = (time.monotonic() - started) / 60
    step(f"Done in {minutes:.1f} min")
    outputs = [ROOT / "build" / "fpga.rbf", ROOT / "build" / "hps" / "u-boot.scr"]
    if args.bringup:
        outputs.append(ROOT / "build" / "bringup.rbf")
    if args.linux or args.card:
        outputs.append(LINUX_OUT / "sd")
    for path in outputs:
        print(f"  {path.relative_to(ROOT)}")
    if not args.card:
        print("Install on a card: python util\\prepare_program_sd.py --payload build\\linux\\out\\sd --card D: --overwrite")


if __name__ == "__main__":
    main()
