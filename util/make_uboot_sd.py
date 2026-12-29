"""Build an MBR/FAT SD image using the reusable DE10-Nano U-Boot image."""

import argparse
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

from make_sd_boot_image import FIRST_PARTITION, IMAGE_OFFSET, SECTOR_SIZE
from tool_env import setup_tool_path


def build_image(output, files, *, mib=64, no_raw=False):
    size = mib * 1024 * 1024
    sectors = (size - FIRST_PARTITION) // SECTOR_SIZE
    if not 65525 <= sectors <= 0xFFFFFFFF - FIRST_PARTITION // SECTOR_SIZE:
        raise ValueError("image size must leave room for FAT32 and fit in an MBR")

    stage = Path(__file__).resolve().parents[1] / "sw" / "uboot" / "de10nano-uboot.img"
    fat_stage = stage.with_name("u-boot.img")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as directory:
        image = Path(directory) / "sd.img"
        if not IMAGE_OFFSET < stage.stat().st_size <= FIRST_PARTITION:
            raise ValueError("U-Boot stage overlaps the FAT partition or is missing its header")
        if no_raw:
            image.touch()
        else:
            shutil.copyfile(stage, image)
        with image.open("r+b") as card:
            card.truncate(size)
            card.seek(446)
            card.write(struct.pack("<B3sB3sII", 0, b"\xfe\xff\xff", 0x0C,
                                   b"\xfe\xff\xff", FIRST_PARTITION // SECTOR_SIZE, sectors))
            card.seek(510)
            card.write(b"\x55\xaa")
        volume = f"{image}@@{FIRST_PARTITION}"
        subprocess.run(["mformat", "-i", volume, "-F", "-T", str(sectors),
                        "-H", str(FIRST_PARTITION // SECTOR_SIZE), "::"], check=True)
        subprocess.run(["mcopy", "-i", volume, str(fat_stage), "::/u-boot.img"], check=True)
        subprocess.run(["mcopy", "-s", "-i", volume, *map(str, files), "::/"], check=True)
        image.replace(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("files", type=Path, nargs="+", help="files and directories for the FAT partition")
    parser.add_argument("--mib", type=int, default=64, help="total image size in MiB")
    parser.add_argument("--no-raw", action="store_true",
                        help="only store u-boot.img on FAT, not also at raw sector 0x100")
    args = parser.parse_args()
    try:
        build_image(args.image, args.files, mib=args.mib, no_raw=args.no_raw)
    except ValueError as error:
        parser.error(str(error))
    except (OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Cannot build U-Boot SD image: {error}\n")


if __name__ == "__main__":
    setup_tool_path()
    main()
