"""Stage the Linux boot files and optional userspace apps for FAT partition 1."""

import argparse
from pathlib import Path
import shutil

from make_uboot_sd import write_linux_boot_script


ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "linux" / "out"
PAYLOAD = OUT / "sd"
BOOT_FILES = ("fw_jump.bin", "Image", "de10nano.dtb")
APP_DIR = ROOT / "build" / "linux" / "apps"
APPS = ("doom", "badapple")


def stage(output=PAYLOAD, *, include_apps=False):
    missing = [name for name in BOOT_FILES if not (OUT / name).is_file()]
    if missing:
        raise FileNotFoundError(f"missing Linux boot files in {OUT}: {', '.join(missing)}")
    output.mkdir(parents=True, exist_ok=True)
    for name in BOOT_FILES:
        shutil.copyfile(OUT / name, output / name)
    write_linux_boot_script(output / "boot.scr")
    if include_apps:
        app_dir = output / "apps"
        app_dir.mkdir(exist_ok=True)
        for name in APPS:
            app = APP_DIR / name
            if not app.is_file():
                raise FileNotFoundError(f"missing {app}; build with make -C sw/linux/apps")
            shutil.copyfile(app, app_dir / name)
    return output


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=PAYLOAD)
    parser.add_argument("--apps", action="store_true", help="include prebuilt Doom and Bad Apple binaries")
    args = parser.parse_args(argv)
    try:
        result = stage(args.output, include_apps=args.apps)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Cannot stage Linux SD payload: {error}\n")
    print(f"Staged Linux boot payload at {result}")


if __name__ == "__main__":
    import sys

    sys.path.insert(0, str(ROOT / "util"))
    from tool_env import setup_tool_path

    setup_tool_path()
    main()
