"""Build an MBR/FAT SD image using the reusable DE10-Nano U-Boot image.

Layout: RISC-V U-Boot raw at sector 0x100, the HPS 0xA2 partition at 1 MiB
(MBR entry 2) and FAT32 at 9 MiB (MBR entry 1, as Terasic's ARM U-Boot expects).
The 0xA2 partition is empty unless --hps supplies the preloader and ARM U-Boot;
the simulator does not need the ARM boot chain.
"""

import argparse
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

from make_sd_boot_image import (DDR_BASE, FAT_PARTITION, HPS_PARTITION, HPS_PARTITION_SIZE,
                                IMAGE_OFFSET, RAW_LIMIT, SECTOR_SIZE)
from tool_env import setup_tool_path


ROOT = Path(__file__).resolve().parents[1]
UBOOT_STAGE = ROOT / "sw" / "uboot" / "de10nano-uboot.img"
HPS_SCRIPT_SOURCE = ROOT / "sw" / "hps" / "handoff.cmd"
HPS_SCRIPT_NAME = "u-boot.scr"  # the script Terasic's ARM U-Boot sources from FAT partition 1
BOOT_SCRIPT_ADDR = 0x10800000  # CONFIG_SYS_LOAD_ADDR in de10nano_defconfig
PROGRAM_NAME = "program.bin"
DEFAULT_IMAGE_MIB = 64


def write_hps_boot_script(script):
    """Package sw/hps/handoff.cmd as the ARM U-Boot boot script."""
    command = script.with_suffix(".cmd")
    command.write_bytes(HPS_SCRIPT_SOURCE.read_bytes().replace(b"\r\n", b"\n"))
    subprocess.run(["mkimage", "-A", "arm", "-O", "u-boot", "-T", "script", "-C", "none",
                    "-n", "RISC-V SoC handoff", "-d", command.name, script.name],
                   cwd=script.parent, stdout=subprocess.DEVNULL, check=True)


def write_program_boot_script(script):
    command = script.with_suffix(".cmd")
    addr = f"{DDR_BASE:#x}"
    command.write_bytes(f"if fatload mmc 0:1 {addr} {PROGRAM_NAME}; then go {addr}; fi\n".encode("ascii"))
    subprocess.run(["mkimage", "-A", "riscv", "-O", "u-boot", "-T", "script", "-C", "none",
                    "-n", "DE10 bare-metal program", "-d", command.name, script.name],
                   cwd=script.parent, stdout=subprocess.DEVNULL, check=True)

def write_linux_boot_script(script):
    """Package the Linux boot command for the RISC-V U-Boot on the board."""
    command = script.with_suffix(".cmd")
    source = ROOT / "sw" / "linux" / "boot.cmd"
    command.write_bytes(source.read_bytes().replace(b"\r\n", b"\n"))
    subprocess.run(["mkimage", "-A", "riscv", "-O", "u-boot", "-T", "script", "-C", "none",
                    "-n", "DE10 Linux boot", "-d", command.name, script.name],
                   cwd=script.parent, stdout=subprocess.DEVNULL, check=True)


def read_hps_partition(path):
    """Return the 0xA2 partition of a card image, or the file itself if it is a raw dump."""
    with path.open("rb") as source:
        size = path.stat().st_size
        if size <= HPS_PARTITION_SIZE:
            data = source.read()
        else:
            mbr = source.read(SECTOR_SIZE)
            entries = (struct.unpack_from("<B3sB3sII", mbr, 446 + 16 * n) for n in range(4))
            hps = next((e for e in entries if e[2] == 0xA2), None) if mbr[510:512] == b"\x55\xaa" else None
            if hps is None or not hps[4] or not 0 < hps[5] * SECTOR_SIZE <= HPS_PARTITION_SIZE:
                raise ValueError(f"{path} has no 0xA2 partition of at most 8 MiB")
            start, length = hps[4] * SECTOR_SIZE, hps[5] * SECTOR_SIZE
            if start + length > size:
                raise ValueError(f"{path} ends inside its 0xA2 partition")
            source.seek(start)
            data = source.read(length)
    data = data.rstrip(b"\0")
    if not data:
        raise ValueError(f"HPS boot data in {path} is empty")
    return data


def check_uboot_stage():
    if not IMAGE_OFFSET < UBOOT_STAGE.stat().st_size <= RAW_LIMIT:
        raise ValueError("U-Boot stage overlaps the HPS partition or is missing its header")


def build_image(output, files, *, mib=DEFAULT_IMAGE_MIB, no_raw=False, hps=None):
    size = mib * 1024 * 1024
    hps_data = read_hps_partition(hps) if hps is not None else b""
    sectors = (size - FAT_PARTITION) // SECTOR_SIZE
    if not 65525 <= sectors <= 0xFFFFFFFF - FAT_PARTITION // SECTOR_SIZE:
        raise ValueError("image size must leave room for FAT32 and fit in an MBR")

    stage = UBOOT_STAGE
    fat_stage = stage.with_name("u-boot.img")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as directory:
        image = Path(directory) / "sd.img"
        check_uboot_stage()
        if no_raw:
            image.touch()
        else:
            shutil.copyfile(stage, image)
        with image.open("r+b") as card:
            card.truncate(size)
            card.seek(HPS_PARTITION)
            card.write(hps_data)
            card.seek(446)
            card.write(struct.pack("<B3sB3sII", 0, b"\xfe\xff\xff", 0x0C,
                                   b"\xfe\xff\xff", FAT_PARTITION // SECTOR_SIZE, sectors))
            card.write(struct.pack("<B3sB3sII", 0, b"\xfe\xff\xff", 0xA2, b"\xfe\xff\xff",
                                   HPS_PARTITION // SECTOR_SIZE, HPS_PARTITION_SIZE // SECTOR_SIZE))
            card.seek(510)
            card.write(b"\x55\xaa")
        volume = f"{image}@@{FAT_PARTITION}"
        subprocess.run(["mformat", "-i", volume, "-F", "-T", str(sectors),
                        "-H", str(FAT_PARTITION // SECTOR_SIZE), "::"], check=True)
        subprocess.run(["mcopy", "-i", volume, str(fat_stage), "::/u-boot.img"], check=True)
        subprocess.run(["mcopy", "-s", "-i", volume, *map(str, files), "::/"], check=True)
        image.replace(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("files", type=Path, nargs="+", help="files and directories for the FAT partition")
    parser.add_argument("--mib", type=int, default=DEFAULT_IMAGE_MIB, help="total image size in MiB")
    parser.add_argument("--no-raw", action="store_true",
                        help="only store u-boot.img on FAT, not also at raw sector 0x100")
    parser.add_argument("--hps", type=Path,
                        help="HPS preloader + ARM U-Boot for the 0xA2 partition: a raw partition "
                             "dump or a card image to copy it from (e.g. Terasic's)")
    args = parser.parse_args()
    try:
        build_image(args.image, args.files, mib=args.mib, no_raw=args.no_raw, hps=args.hps)
    except ValueError as error:
        parser.error(str(error))
    except (OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Cannot build U-Boot SD image: {error}\n")


if __name__ == "__main__":
    setup_tool_path()
    main()
