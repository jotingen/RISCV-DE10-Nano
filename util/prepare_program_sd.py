"""Package a bare-metal program for the shield SD card without formatting a drive."""

import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

from make_sd_boot_image import DDR_BASE
from make_uboot_sd import BOOT_SCRIPT_ADDR, PROGRAM_NAME, UBOOT_STAGE, build_image, write_program_boot_script
from tool_env import setup_tool_path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path, help=f"raw binary linked to start at {DDR_BASE:#x}")
    target = parser.add_mutually_exclusive_group(required=True)
    target.add_argument("--card", type=Path, help="existing FAT32 card root (or a staging directory)")
    target.add_argument("--image", type=Path, help="write a new MBR/FAT32 disk image file")
    parser.add_argument("--overwrite", action="store_true", help="allow replacing existing output files")
    args = parser.parse_args()

    try:
        max_size = BOOT_SCRIPT_ADDR - DDR_BASE
        if not args.program.is_file() or not 0 < args.program.stat().st_size <= max_size:
            parser.error(f"program must be a nonempty raw file no larger than {max_size} bytes")
        if args.card is not None and not args.card.is_dir():
            parser.error("--card must be an existing directory")
        if args.image is not None and args.image.suffix.lower() != ".img":
            parser.error("--image must name an .img file, not a drive or raw device")

        uboot = UBOOT_STAGE.with_name("u-boot.img")
        outputs = ([args.card / name for name in (uboot.name, PROGRAM_NAME, "boot.scr")]
                   if args.card is not None else [args.image])
        for path in outputs:
            if path.is_symlink() or (path.exists() and not path.is_file()):
                parser.error(f"not a regular output file: {path}")
            if path.exists() and not args.overwrite:
                parser.error(f"{path} already exists; use --overwrite to replace it")

        with tempfile.TemporaryDirectory(prefix="de10-sd-") as directory:
            work = Path(directory)
            payload = work / PROGRAM_NAME
            shutil.copyfile(args.program, payload)
            script = work / "boot.scr"
            write_program_boot_script(script)
            if args.card is not None:
                for source, output in zip((uboot, payload, script), outputs):
                    shutil.copyfile(source, output)
            else:
                build_image(args.image, [script, payload])
        print(f"Prepared {args.card if args.card is not None else args.image}")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Cannot prepare shield SD card: {error}\n")


if __name__ == "__main__":
    setup_tool_path()
    main()
