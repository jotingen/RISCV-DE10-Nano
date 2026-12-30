r"""Prepare or selectively update DE10-Nano SD card boot files.

Every mode except --update-program also installs the ARM boot script
(u-boot.scr from sw/hps/handoff.cmd) that makes the HPS load fpga.rbf and hand
the SD card and serial console to the RISC-V SoC. Card paths may be a bare
drive letter such as E:, which must be a removable, non-system disk.

Quick start for the first board test, with the Terasic card in drive D:
    python util\prepare_program_sd.py --bringup --dry-run
    python util\prepare_program_sd.py --bringup

Install Doom (after make doom-sd) on the same card:
    python util\prepare_program_sd.py --doom
"""

import argparse
import ctypes
import ntpath
from pathlib import Path, PureWindowsPath
import re
import shutil
import stat
import subprocess
import tempfile

from make_sd_boot_image import DDR_BASE, FAT_PARTITION
from make_uboot_sd import (BOOT_SCRIPT_ADDR, DEFAULT_IMAGE_MIB, HPS_SCRIPT_NAME, HPS_SCRIPT_SOURCE,
                           PROGRAM_NAME, UBOOT_STAGE, build_image, check_uboot_stage, read_hps_partition,
                           write_hps_boot_script, write_program_boot_script)
from plan_de10_sd import MIB, card_partitions, check_boot_layout, file_size, read_mbr, windows_card
from tool_env import setup_tool_path


ROOT = Path(__file__).resolve().parents[1]
FPGA_NAME = "fpga.rbf"
BRINGUP_RBF = ROOT / "build" / "bringup.rbf"
NORMAL_RBF = ROOT / "build" / "fpga.rbf"
HPS_SCRIPT_TITLE = b"RISC-V SoC handoff"  # mkimage -n name used by write_hps_boot_script
TERASIC_BACKUP = HPS_SCRIPT_NAME + ".terasic"
DRIVE_LETTER = re.compile(r"([A-Za-z]):[\\/]?")
DEFAULT_CARD = "D:"
OMITTED_CARD = object()
DOOM_BUILD = ROOT / "build" / "sw" / "doom"
DOOM_FILES = ("boot.scr", "doom.bin", "doom/game.wad")
ARM_SCRIPT = {HPS_SCRIPT_NAME: write_hps_boot_script}
PROGRAM_SCRIPTS = {**ARM_SCRIPT, "boot.scr": write_program_boot_script}


def is_link(info):
    return stat.S_ISLNK(info.st_mode) or bool(
        getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    )


def payload_files(root, reserved):
    def collect(directory):
        info = directory.lstat()
        if is_link(info) or not stat.S_ISDIR(info.st_mode):
            raise ValueError(f"not a regular payload directory: {directory}")
        seen = set()
        for entry in sorted(directory.iterdir()):
            name = entry.name
            key = name.casefold()
            if (key in seen or (directory == root and key in reserved)
                    or name.endswith((".", " ")) or windows_reserved(name)
                    or re.search(r'[<>:"/\\|?*\x00-\x1f]', name)):
                raise ValueError(f"invalid or conflicting FAT payload path: {entry}")
            seen.add(key)
            info = entry.lstat()
            if is_link(info):
                raise ValueError(f"links are not allowed in payloads: {entry}")
            if stat.S_ISDIR(info.st_mode):
                yield from collect(entry)
            elif stat.S_ISREG(info.st_mode):
                yield entry, entry.relative_to(root)
            else:
                raise ValueError(f"not a regular payload file: {entry}")

    windows_reserved = getattr(ntpath, "isreserved", lambda name: PureWindowsPath(name).is_reserved())
    files = list(collect(root))
    if not any(name.parts == ("boot.scr",) for _, name in files):
        raise ValueError(f"{root} must contain a RISC-V boot.scr at its root")
    return files


def inspect_card(text, *, dry_run, allow_reimage):
    if not text:
        raise ValueError("card path cannot be empty")
    match = DRIVE_LETTER.fullmatch(text)
    if not match:
        card = Path(text)
        resolved = card.resolve()
        system_root = Path("C:\\")
        if (resolved == system_root or
                (resolved.drive and resolved.is_dir() and system_root.is_dir() and resolved.samefile(system_root))):
            raise ValueError("C: is reserved for the Windows system drive; select the SD card's drive letter")
        if dry_run:
            print(f"Staging directory: {resolved} (physical disk checks skipped)")
        return card, None
    drive = f"{match[1].upper()}:"
    disk = windows_card(drive)
    print(f"Card {drive} is disk {disk['Number']}, {disk['FriendlyName']} "
          f"({disk['BusType']}, {disk['Size'] // MIB:,} MiB)")
    info = card_partitions(drive, disk["Number"])
    mbr = read_mbr(disk["Number"])
    parts = info["Partitions"]
    if isinstance(parts, dict):
        parts = [parts]
    if dry_run:
        print(f"  Windows sees {info['Style']}, {drive} filesystem: {info['FileSystem'] or 'unformatted'}")
        print(f"  Raw MBR {'read' if mbr is not None else 'unavailable; using Windows partition data'}")
        for part in parts:
            letter = (part["DriveLetter"] or "").strip("\0")
            kind = part["MbrType"]
            print(f"  Partition {part['PartitionNumber']}: {letter + ':' if letter else 'no drive letter'}, "
                  f"offset {part['Offset']:,} bytes, size {part['Size']:,} bytes"
                  + (f", MBR type {kind:#04x}" if info["Style"] == "MBR" and kind is not None else ""))
    if disk["IsReadOnly"] or any(p["DriveLetter"] == drive[0] and p["IsReadOnly"] for p in parts):
        raise ValueError(f"{drive} is read-only")
    try:
        check_boot_layout(info, drive, mbr)
    except ValueError as error:
        if not allow_reimage:
            raise ValueError(f"{drive} cannot boot the board: {error}. No files will be written.") from error
        print(f"Card layout does not match: {error}")
        return Path(f"{drive}\\"), disk
    print(f"Card layout OK: {drive} is FAT partition 1 and an HPS 0xA2 boot partition exists"
          + ("" if mbr is not None else " (from Windows partition data)"))
    return Path(f"{drive}\\"), None


def needs_hps_backup(card):
    script, backup = card / HPS_SCRIPT_NAME, card / TERASIC_BACKUP
    if not script.is_file() or backup.exists() or backup.is_symlink():
        return False
    with script.open("rb") as source:
        return source.read(64)[32:64].rstrip(b"\0") != HPS_SCRIPT_TITLE


def check_output(output, overwrite):
    if output.is_symlink() or (output.exists() and not output.is_file()):
        raise ValueError(f"not a regular output file: {output}")
    if output.exists() and not overwrite:
        raise ValueError(f"{output} already exists; use --overwrite to replace it")


def require_tools(names, dry_run):
    for name in names:
        path = shutil.which(name)
        if not path:
            raise ValueError(f"required tool not found: {name}")
        if dry_run:
            print(f"  Found {name}: {path}")


def update_files(card, files, overwrite, *, scripts, dry_run):
    names = [name for _, name in files] + list(scripts)
    sizes = [(source, name, file_size(source)) for source, name in files]
    for name in names:
        parent = card
        for part in Path(name).parts[:-1]:
            parent = parent / part
            try:
                info = parent.lstat()
            except FileNotFoundError:
                break
            if is_link(info) or not stat.S_ISDIR(info.st_mode):
                raise ValueError(f"not a regular output directory: {parent}")
        check_output(card / name, overwrite)
    backup = HPS_SCRIPT_NAME in scripts and needs_hps_backup(card)
    free = shutil.disk_usage(card).free
    minimum = sum(size for _, _, size in sizes) + ((card / HPS_SCRIPT_NAME).stat().st_size if backup else 0)
    if free < minimum:
        raise ValueError(f"{card} has {free:,} bytes free; staging the files needs at least {minimum:,}")
    if dry_run:
        print(f"  {card} has {free:,} bytes free; partition table and raw partitions stay unchanged")
        if backup:
            print(f"  Back up {HPS_SCRIPT_NAME} as {card / TERASIC_BACKUP}")
        for source, name, size in sizes:
            action = "Replace" if (card / name).exists() else "Install"
            print(f"  {action} {card / name} from {source} ({size:,} bytes)")
        for name in scripts:
            action = "replace" if (card / name).exists() else "install"
            print(f"  Generate and {action} {card / name}"
                  + (f" from {HPS_SCRIPT_SOURCE}" if name == HPS_SCRIPT_NAME else " to start program.bin"))
    if scripts:
        file_size(HPS_SCRIPT_SOURCE)
        require_tools(("mkimage",), dry_run)
    if dry_run:
        return

    with tempfile.TemporaryDirectory(prefix="de10-sd-", dir=card) as directory:
        staging = Path(directory)
        for source, name in files:
            (staging / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, staging / name)
        for name, generate in scripts.items():
            generate(staging / name)
        if backup:
            shutil.copyfile(card / HPS_SCRIPT_NAME, staging / TERASIC_BACKUP)
            (staging / TERASIC_BACKUP).replace(card / TERASIC_BACKUP)
            print(f"Saved the card's original {HPS_SCRIPT_NAME} as {card / TERASIC_BACKUP}; "
                  "rename it back to restore the original boot")
        for name in names:
            (card / name).parent.mkdir(parents=True, exist_ok=True)
            (staging / name).replace(card / name)


def preflight_image(files, hps, dry_run):
    file_size(HPS_SCRIPT_SOURCE)
    check_uboot_stage()
    stage = UBOOT_STAGE.with_name("u-boot.img")
    payloads = [(stage, stage.name), *files]
    sizes = [(source, name, file_size(source)) for source, name in payloads]
    if sum(size for _, _, size in sizes) >= DEFAULT_IMAGE_MIB * MIB - FAT_PARTITION:
        raise ValueError("boot files are too large for the image's FAT32 partition")
    if hps is not None:
        file_size(hps)
        size = len(read_hps_partition(hps))
        if dry_run:
            print(f"  Copy HPS boot data from {hps} ({size:,} bytes before padding)")
    elif dry_run:
        print("  No --hps supplied: the 0xA2 partition will be empty (simulator only)")
    if dry_run:
        for source, name, size in sizes:
            print(f"  Include {name} from {source} ({size:,} bytes)")
        print(f"  Generate and include {HPS_SCRIPT_NAME} from {HPS_SCRIPT_SOURCE}")
    require_tools(("mkimage", "mformat", "mcopy"), dry_run)


def reimage_card(card, disk, fpga, hps, imager, dry_run):
    device = rf"\\.\PhysicalDrive{disk['Number']}"
    print(f"Reimage {card.drive} ({device}): erase all existing partitions and write a "
          f"{DEFAULT_IMAGE_MIB} MiB image with MBR, FAT32 partition 1 and HPS 0xA2 partition 2",
          flush=True)
    if disk["Size"] < DEFAULT_IMAGE_MIB * MIB:
        raise ValueError("the disk is smaller than the bring-up image")
    preflight_image(fpga, hps, dry_run)
    executable = shutil.which(imager)
    if not executable:
        raise ValueError("Raspberry Pi Imager was not found; pass --imager with the path to rpi-imager.exe")
    if dry_run:
        print(f"  Use {executable} to write and verify {device}")
    if not running_as_admin():
        raise ValueError("reimaging requires an Administrator PowerShell")
    if dry_run:
        return
    with tempfile.TemporaryDirectory(prefix="de10-sd-") as directory:
        staging = Path(directory)
        rbf = staging / FPGA_NAME
        hps_script = staging / HPS_SCRIPT_NAME
        image = staging / "bringup.img"
        shutil.copyfile(fpga[0][0], rbf)
        write_hps_boot_script(hps_script)
        build_image(image, [rbf, hps_script], hps=hps, no_raw=True)
        if windows_card(card.drive) != disk:
            raise ValueError(f"{card.drive} no longer resolves to the same disk; refusing to write it")
        subprocess.run([executable, "--cli", str(image), device], check=True)


def running_as_admin():
    return bool(ctypes.windll.shell32.IsUserAnAdmin())


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("program", type=Path, nargs="?", help=f"raw binary linked to start at {DDR_BASE:#x}")
    target = parser.add_mutually_exclusive_group()
    target.add_argument("--bringup", nargs="?", const=OMITTED_CARD, metavar="CARD",
                        help="install the bring-up diagnostic (build/bringup.rbf as fpga.rbf) and the "
                             f"ARM u-boot.scr, replacing both (default card: {DEFAULT_CARD})")
    target.add_argument("--card", help="existing FAT32 card root (or a staging directory)")
    target.add_argument("--image", type=Path, help="write a new MBR/FAT32 disk image file")
    target.add_argument("--update-fat", metavar="CARD",
                        help="copy only u-boot.img, fpga.rbf, and the ARM u-boot.scr")
    target.add_argument("--update-program", metavar="CARD", help="copy only program.bin")
    target.add_argument("--doom", nargs="?", const=OMITTED_CARD, metavar="CARD",
                        help="install the normal boot files plus Doom (boot.scr, doom.bin, doom/game.wad "
                             f"from build/sw/doom, built by make doom-sd), replacing them "
                             f"(default card: {DEFAULT_CARD})")
    parser.add_argument("--payload", type=Path, metavar="DIR",
                        help=f"install normal boot files and a directory containing RISC-V boot.scr and its "
                             f"supporting files (default {DEFAULT_CARD}; override with --card)")
    parser.add_argument("--fpga-image", type=Path,
                        help="source .rbf file, installed as fpga.rbf (default: build/bringup.rbf "
                             "with --bringup, otherwise build/fpga.rbf if it exists)")
    parser.add_argument("--uboot", type=Path,
                        help="override the RISC-V u-boot.img source for --update-fat, --doom, or --payload")
    parser.add_argument("--hps", type=Path,
                        help="with --image: HPS preloader + ARM U-Boot (raw 0xA2 dump or card image)")
    parser.add_argument("--reimage-from", type=Path, metavar="HPS_IMAGE",
                        help="with --bringup DRIVE: erase and reimage only if the layout fails checks, "
                             "using HPS boot data from a Terasic card image or raw 0xA2 dump")
    parser.add_argument("--imager", metavar="EXE",
                        help="Raspberry Pi Imager executable for --reimage-from (default: rpi-imager.exe on PATH)")
    parser.add_argument("--overwrite", action="store_true", help="allow replacing existing output files")
    parser.add_argument("--dry-run", action="store_true", help="inspect inputs and report actions without writing")
    args = parser.parse_args(argv)
    if args.payload is not None:
        if any(value is not None for value in
               (args.bringup, args.doom, args.image, args.update_fat, args.update_program)):
            parser.error("--payload can only be combined with the --card target")
        if args.card is None:
            args.card = DEFAULT_CARD
    if all(value is None for value in
           (args.bringup, args.card, args.doom, args.image, args.update_fat, args.update_program)):
        parser.error("select a target or use --payload")
    if args.reimage_from is not None and (not isinstance(args.bringup, str) or not DRIVE_LETTER.fullmatch(args.bringup)):
        parser.error("--reimage-from requires --bringup with an explicit Windows drive letter")
    if args.imager is not None and args.reimage_from is None:
        parser.error("--imager requires --reimage-from")
    if args.bringup is OMITTED_CARD:
        args.bringup = DEFAULT_CARD
    if args.doom is OMITTED_CARD:
        args.doom = DEFAULT_CARD

    try:
        uboot = UBOOT_STAGE.with_name("u-boot.img")
        if args.dry_run:
            print("Dry run: no card or image changes", flush=True)
        card_text = next((target for target in (args.bringup, args.card, args.update_fat, args.update_program,
                                                args.doom)
                          if target is not None), None)
        card, disk = (inspect_card(card_text, dry_run=args.dry_run, allow_reimage=args.reimage_from is not None)
                      if card_text is not None else (None, None))
        if card is not None and disk is None and not card.is_dir():
            raise ValueError(f"card path must be an existing directory: {card}")
        if args.fpga_image is None and args.update_program is None:
            default = BRINGUP_RBF if args.bringup is not None else NORMAL_RBF
            if default.is_file():
                args.fpga_image = default
        if args.fpga_image is not None and args.fpga_image.suffix.lower() != ".rbf":
            parser.error("--fpga-image must be an .rbf file")
        if args.hps is not None and args.image is None:
            parser.error("--hps requires --image")
        if args.uboot is not None and all(value is None for value in (args.update_fat, args.doom, args.payload)):
            parser.error("--uboot requires --update-fat, --doom, or --payload")
        if args.update_program is None:
            setup_tool_path()
        fpga = [(args.fpga_image, FPGA_NAME)] if args.fpga_image is not None else []
        if args.bringup is not None:
            if args.program is not None or not fpga:
                parser.error(f"--bringup takes no program and needs {BRINGUP_RBF} or --fpga-image")
            if disk is not None:
                reimage_card(card, disk, fpga, args.reimage_from, args.imager or "rpi-imager.exe", args.dry_run)
            else:
                if args.dry_run and args.reimage_from is not None:
                    print("  Recovery image is not needed for this layout")
                update_files(card, fpga, True, scripts=ARM_SCRIPT, dry_run=args.dry_run)
            if not args.dry_run:
                print(f"Installed {args.fpga_image} as {FPGA_NAME} and the ARM {HPS_SCRIPT_NAME} on {card}")
                print("Safely remove the card, insert it in the DE10-Nano, open the console "
                      "(python -m serial.tools.miniterm COM3 115200), then power on.")
            return
        if args.update_fat is not None:
            if args.program is not None or not fpga:
                parser.error(f"--update-fat takes no program and needs {NORMAL_RBF} or --fpga-image")
            update_files(card, [(args.uboot or uboot, uboot.name), *fpga], args.overwrite,
                         scripts=ARM_SCRIPT, dry_run=args.dry_run)
            if not args.dry_run:
                print(f"Updated {uboot.name}, {FPGA_NAME}, and {HPS_SCRIPT_NAME} on {card}")
            return
        if args.doom is not None or args.payload is not None:
            mode = "--doom" if args.doom is not None else "--payload"
            if args.program is not None or not fpga:
                parser.error(f"{mode} takes no positional program and needs {NORMAL_RBF} or --fpga-image")
            if args.doom is not None:
                missing = [name for name in DOOM_FILES if not (DOOM_BUILD / name).is_file()]
                if missing:
                    raise ValueError(f"missing {', '.join(missing)} in {DOOM_BUILD}; run make doom-sd first")
                files = [(DOOM_BUILD / name, name) for name in DOOM_FILES]
            else:
                reserved = {name.casefold() for name in (uboot.name, FPGA_NAME, HPS_SCRIPT_NAME, TERASIC_BACKUP)}
                files = payload_files(args.payload, reserved)
            update_files(card, [(args.uboot or uboot, uboot.name), *fpga, *files],
                         args.overwrite or args.doom is not None,
                         scripts=ARM_SCRIPT, dry_run=args.dry_run)
            if not args.dry_run:
                print(f"Installed the normal boot files and {args.payload or 'Doom'} on {card}")
                print("Safely remove the card, insert it in the DE10-Nano, open the console "
                      "(python -m serial.tools.miniterm COM3 115200), then power on.")
            return
        if args.update_program is not None and args.fpga_image is not None:
            parser.error("--update-program takes no --fpga-image")

        max_size = BOOT_SCRIPT_ADDR - DDR_BASE
        if args.program is None or not args.program.is_file() or not 0 < args.program.stat().st_size <= max_size:
            parser.error(f"program must be a nonempty raw file no larger than {max_size} bytes")
        if card is not None:
            scripts = {} if args.update_program is not None else PROGRAM_SCRIPTS
            files = [(uboot, uboot.name), *fpga] if scripts else []
            update_files(card, [*files, (args.program, PROGRAM_NAME)], args.overwrite,
                         scripts=scripts, dry_run=args.dry_run)
            if not args.dry_run:
                print(f"Updated {PROGRAM_NAME} on {card}" if not scripts else f"Prepared {card}")
            return
        if args.image.suffix.lower() != ".img":
            parser.error("--image must name an .img file, not a drive or raw device")
        check_output(args.image, args.overwrite)
        if args.dry_run:
            action = "Replace" if args.image.exists() else "Create"
            print(f"  {action} {args.image} ({DEFAULT_IMAGE_MIB} MiB, MBR/FAT32 + HPS 0xA2 partition)")
            print("  Generate and include boot.scr to start program.bin")
        preflight_image([(args.program, PROGRAM_NAME), *fpga], args.hps, args.dry_run)
        if args.dry_run:
            return
        with tempfile.TemporaryDirectory(prefix="de10-sd-") as directory:
            work = Path(directory)
            script = work / "boot.scr"
            write_program_boot_script(script)
            hps_script = work / HPS_SCRIPT_NAME
            write_hps_boot_script(hps_script)
            payload = work / PROGRAM_NAME
            shutil.copyfile(args.program, payload)
            extra = []
            if fpga:
                extra.append(work / FPGA_NAME)
                shutil.copyfile(args.fpga_image, extra[0])
            build_image(args.image, [script, payload, hps_script, *extra], hps=args.hps)
        print(f"Prepared {args.image}")
    except subprocess.CalledProcessError as error:
        detail = error.stderr.strip() if error.stderr else str(error)
        parser.exit(1, f"Cannot prepare SD card: {detail}\n")
    except (OSError, ValueError) as error:
        parser.exit(1, f"Cannot prepare SD card: {error}\n")


if __name__ == "__main__":
    main()
