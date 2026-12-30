"""Put locally installed build tools on PATH for this process and its children.

Every repository script calls setup_tool_path() at startup so commands work
from a plain shell without manual PATH edits. Directories that do not exist
are skipped, and existing PATH entries keep working after the added ones.
"""

import glob
import os
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]


def _newest(pattern):
    return [Path(path) for path in sorted(glob.glob(pattern), reverse=True)]


def _git_usr_bin():
    if os.name != "nt":
        return []
    git = shutil.which("git")
    candidates = [Path(git).resolve().parents[1] / "usr" / "bin"] if git else []
    for env in ("ProgramFiles", "ProgramW6432", "LOCALAPPDATA"):
        if base := os.getenv(env):
            candidates += [Path(base) / "Git" / "usr" / "bin", Path(base) / "Programs" / "Git" / "usr" / "bin"]
    return candidates


def tool_dirs():
    local = os.getenv("LOCALAPPDATA", "")
    xpacks = Path(local) / "xPacks" if local else None
    dirs = []
    # Git's POSIX tools must precede the xPack build tools: with the reverse
    # order Verilator's generated make recipes fail on Windows.
    dirs += _git_usr_bin()
    if xpacks:
        dirs += _newest(str(xpacks / "xpack-windows-build-tools-*" / "bin"))
    # Host C++ compiler for Verilator; the Questa-bundled MinGW is the verified one.
    if home := os.getenv("QUESTA_HOME"):
        dirs += _newest(str(Path(home) / "gcc-*" / "bin"))
    if os.name == "nt":
        for root in ("C:/altera", "C:/intelFPGA", "C:/intelFPGA_lite", "C:/intelFPGA_pro"):
            dirs += _newest(f"{root}/*/questa_fse/gcc-*/bin")
    if xpacks:
        dirs += _newest(str(xpacks / "xpack-mingw-w64-gcc-*" / "bin"))
        dirs += _newest(str(xpacks / "xpack-riscv-none-elf-gcc-*" / "bin"))
        dirs += _newest(str(xpacks / "srecord*" / "bin"))
        dirs += _newest(str(xpacks / "srecord*" / "srecord-*" / "bin"))
    # mkimage/mtools installed by util/build_uboot.sh.
    dirs += [
        ROOT / "build" / "uboot" / "u-boot-2025.10" / "tools",
        ROOT / "build" / "uboot" / "msys64" / "ucrt64" / "bin",
        ROOT / "build" / "uboot" / "msys64" / "usr" / "bin",
    ]
    return dirs


def _key(path):
    return os.path.normcase(os.path.normpath(str(path)))


def setup_tool_path():
    """Move found tool directories to the front of PATH; return them in order."""
    found = []
    for path in tool_dirs():
        if path.is_dir() and _key(path) not in map(_key, found):
            found.append(str(path))
    # Drop existing copies so the required order wins over the user's PATH.
    keys = set(map(_key, found))
    rest = [entry for entry in os.environ.get("PATH", "").split(os.pathsep) if entry and _key(entry) not in keys]
    os.environ["PATH"] = os.pathsep.join([*found, *rest])
    return found


if __name__ == "__main__":
    for directory in setup_tool_path():
        print(directory)
