"""Build the soft-float Linux HDMI apps (Doom and Bad Apple) for the board.

Finds make through tool_env, and zig (used as the riscv32-linux-musl C compiler
and the source of sanitized DRM UAPI headers) and ffmpeg on PATH or from a pip
cache in build/linux/tools. Missing tools are installed into that cache.
"""

import argparse
import glob
import os
from pathlib import Path
import shutil
import subprocess
import sys

from tool_env import setup_tool_path


ROOT = Path(__file__).resolve().parents[1]
APPS = ROOT / "sw" / "linux" / "apps"
TOOLS = ROOT / "build" / "linux" / "tools"
ZIG_PACKAGE = "ziglang==0.15.2"
FFMPEG_PACKAGE = "imageio-ffmpeg"
ZIG_TARGET = ("-target riscv32-linux-musl -mcpu=generic_rv32+m+a+c+zicsr+zifencei -mabi=ilp32")
TARGETS = ("all", "doom", "badapple")


def _pip_install(package):
    print(f"Installing {package} into {TOOLS.relative_to(ROOT)}", flush=True)
    subprocess.run([sys.executable, "-m", "pip", "--disable-pip-version-check", "install", "--quiet",
                    "--upgrade", "--target", str(TOOLS), package], check=True)


def _cached_zig():
    exe = TOOLS / "ziglang" / ("zig.exe" if os.name == "nt" else "zig")
    return exe if exe.is_file() else None


def _cached_ffmpeg():
    found = sorted(glob.glob(str(TOOLS / "imageio_ffmpeg" / "binaries" / "ffmpeg*")))
    return Path(found[-1]) if found else None


def find_zig(install=True):
    if not (zig := _cached_zig()):
        if path := shutil.which("zig"):
            return Path(path)
        if not install:
            return None
        _pip_install(ZIG_PACKAGE)
        zig = _cached_zig()
    return zig


def find_ffmpeg(install=True):
    if path := shutil.which("ffmpeg"):
        return Path(path)
    if not (ffmpeg := _cached_ffmpeg()) and install:
        _pip_install(FFMPEG_PACKAGE)
        ffmpeg = _cached_ffmpeg()
    return ffmpeg


def drm_include(zig):
    """Return the sanitized DRM UAPI headers bundled with zig's Linux libc."""
    result = subprocess.run([str(zig), "env"], check=True, capture_output=True, text=True)
    lib_dir = next((line.split('"')[-2] for line in result.stdout.splitlines()
                    if "lib_dir" in line and '"' in line), None)
    candidates = [zig.resolve().parent / "lib"]
    if lib_dir:
        candidates.append(Path(lib_dir).resolve())
    for lib in candidates:
        include = lib / "libc" / "include" / "any-linux-any" / "drm"
        if (include / "drm.h").is_file():
            return include
    raise FileNotFoundError("zig's bundled DRM headers (any-linux-any/drm/drm.h) were not found")


def make_command(target, zig, ffmpeg, include, jobs):
    def posix(path):
        return Path(path).as_posix()

    return ["make", "-s", f"-j{jobs}", "-C", posix(APPS), target,
            f"CC={posix(zig)} cc {ZIG_TARGET}",
            f"FFMPEG={posix(ffmpeg)} -hide_banner -loglevel error",
            f"DRM_INCLUDE={posix(include)}",
            "LDFLAGS=-static"]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", nargs="?", choices=TARGETS, default="all",
                        help="app to build (default: all)")
    parser.add_argument("--stage", action="store_true",
                        help="also stage build/linux/out/sd with the apps (make_linux_sd_payload.py --apps)")
    parser.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    args = parser.parse_args(argv)

    setup_tool_path()
    for tool in ("make", "curl"):
        if not shutil.which(tool):
            parser.exit(1, f"{tool} not found; install the xPack build tools and Git for Windows\n")
    try:
        zig = find_zig()
        ffmpeg = find_ffmpeg() if args.target != "doom" else Path("ffmpeg")
        if not zig or not ffmpeg:
            parser.exit(1, "zig or ffmpeg could not be installed\n")
        subprocess.run(make_command(args.target, zig, ffmpeg, drm_include(zig), args.jobs), check=True)
        if args.stage:
            subprocess.run([sys.executable, str(ROOT / "util" / "make_linux_sd_payload.py"), "--apps"],
                           check=True)
    except (OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Linux apps build failed: {error}\n")
    print("Linux apps are in build/linux/apps")


if __name__ == "__main__":
    main()
