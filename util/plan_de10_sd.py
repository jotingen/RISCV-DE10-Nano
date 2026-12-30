"""Suggest an MBR layout for a DE10-Nano microSD card without writing to it."""

import argparse
import json
from pathlib import Path
import re
import struct
import subprocess


MIB = 1024 * 1024
SECTOR_SIZE = 512
HPS_MIB = 8
FAT_FILE_LIMIT = 2**32 - 1


def windows_card(drive):
    match = re.fullmatch(r"([A-Za-z]):[\\/]?", drive)
    if not match:
        raise ValueError("--drive must be a Windows drive letter such as E:")
    letter = match[1].upper()
    if letter == "C":
        raise ValueError("C: is reserved for the Windows system drive; select the SD card's drive letter")
    command = (
        "$ErrorActionPreference = 'Stop'; "
        f"$drive = '{letter}'; "
        "Get-Partition -DriveLetter $drive | Get-Disk | "
        "Select-Object Number,FriendlyName,Size,LogicalSectorSize,IsBoot,IsSystem,IsReadOnly,Path,UniqueId,"
        "@{Name='DriveType';Expression={[System.IO.DriveInfo]::new($drive).DriveType.ToString()}},"
        "@{Name='BusType';Expression={$_.BusType.ToString()}} | "
        "ConvertTo-Json -Compress"
    )
    result = subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", command],
                            capture_output=True, text=True, check=True)
    disk = json.loads(result.stdout)
    if not isinstance(disk, dict):
        raise ValueError(f"{letter}: must resolve to one disk")
    if disk["IsBoot"] or disk["IsSystem"]:
        raise ValueError(f"{letter}: is on a Windows boot or system disk")
    bus, drive_type = disk["BusType"], disk["DriveType"]
    if bus not in ("SD", "MMC", "USB") and not (bus == "SCSI" and drive_type == "Removable"):
        raise ValueError(f"{letter}: is {disk['FriendlyName']} ({bus}, {drive_type}), not a removable card")
    if disk["LogicalSectorSize"] != SECTOR_SIZE:
        raise ValueError("only disks with 512-byte logical sectors are supported")
    return disk


def card_partitions(drive, disk_number):
    """Return the card's partition style, its partitions, and the drive's file system."""
    letter = drive[0].upper()
    command = (
        "$ErrorActionPreference = 'Stop'; "
        f"$d = Get-Disk -Number {int(disk_number)}; "
        f"$p = @(Get-Partition -DiskNumber {int(disk_number)} | Select-Object PartitionNumber,Offset,Size,"
        "MbrType,IsReadOnly,@{Name='DriveLetter';Expression={[string]$_.DriveLetter}}); "
        f"$v = Get-Volume -DriveLetter '{letter}'; "
        "@{Style=$d.PartitionStyle.ToString(); FileSystem=$v.FileSystem; Partitions=$p} | "
        "ConvertTo-Json -Compress -Depth 3"
    )
    result = subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", command],
                            capture_output=True, text=True, check=True)
    return json.loads(result.stdout)


def read_mbr(disk_number):
    """Read sector 0 of a physical disk, or return None without the rights to (needs admin)."""
    try:
        with open(rf"\\.\PhysicalDrive{int(disk_number)}", "rb", buffering=0) as disk:
            return disk.read(SECTOR_SIZE)
    except OSError:
        return None


def check_boot_layout(info, drive, mbr=None):
    """Raise ValueError unless the card can boot the HPS and its U-Boot finds drive on mmc 0:1."""
    letter = drive[0].upper()
    if info["Style"] != "MBR":
        raise ValueError(f"the card uses a {info['Style']} partition table; the Cyclone V boot ROM needs MBR")
    if not (info["FileSystem"] or "").upper().startswith("FAT"):
        raise ValueError(f"{letter}: is {info['FileSystem'] or 'unformatted'}, not FAT; ARM U-Boot reads FAT")
    parts = info["Partitions"]
    if isinstance(parts, dict):
        parts = [parts]
    fat = next((p for p in parts if (p.get("DriveLetter") or "").upper() == letter), None)
    if fat is None:
        raise ValueError(f"{letter}: is not a partition of this card")
    if mbr is not None:
        if mbr[510:512] != b"\x55\xaa":
            raise ValueError("the disk has no valid MBR signature")
        entries = [struct.unpack_from("<B3sB3sII", mbr, 446 + 16 * n) for n in range(4)]
        types = [e[2] for e in entries]
        first = entries[0][4] * SECTOR_SIZE
        if first != fat["Offset"]:
            raise ValueError(f"{letter}: is not MBR entry 1 (entry types {['%#04x' % t for t in types]}); "
                             "ARM U-Boot loads its script from mmc 0:1")
        has_hps = any(e[2] == 0xA2 and e[4] and e[5] for e in entries)
    else:
        # Windows numbers MBR partitions in table order.
        if fat["PartitionNumber"] != 1:
            raise ValueError(f"{letter}: is partition {fat['PartitionNumber']}, not 1; "
                             "ARM U-Boot loads its script from mmc 0:1")
        has_hps = any(p.get("MbrType") == 0xA2 for p in parts)
    if not has_hps:
        raise ValueError("the card has no 0xA2 partition with the HPS preloader and ARM U-Boot, so the board "
                         "cannot boot from it; start from the Terasic card image")


def file_size(path):
    if not path.is_file() or path.stat().st_size == 0:
        raise ValueError(f"expected a nonempty file: {path}")
    return path.stat().st_size


def partition_layout(size, fat_sizes, root_size):
    if not 0 < size // SECTOR_SIZE <= 0xffffffff:
        raise ValueError("card size must be positive and fit in a 512-byte-sector MBR")
    if any(n > FAT_FILE_LIMIT for n in fat_sizes):
        raise ValueError("a FAT32 file cannot exceed 4 GiB minus one byte")

    fat_start = 1 + HPS_MIB
    # Allow for filesystem overhead and room to refresh files without deleting them first.
    fat_default = 1024 if size >= 8_000_000_000 else 512
    fat_mib = max(fat_default, (2 * sum(fat_sizes) + MIB - 1) // MIB + 32)
    root_start = fat_start + fat_mib
    root_mib = size // MIB - root_start
    if root_mib < 64 or root_mib * MIB < root_size:
        raise ValueError("card has insufficient space for FAT32 and the Linux root partition")
    # MBR entry 1 must be FAT: Terasic's ARM U-Boot loads u-boot.scr from mmc 0:1.
    return (
        (2, "HPS raw (0xA2)", 1, HPS_MIB),
        (1, "FAT32 (0x0C)", fat_start, fat_mib),
        (3, "Linux ext4 (0x83)", root_start, root_mib),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    capacity = parser.add_mutually_exclusive_group(required=True)
    capacity.add_argument("--drive", help="mounted Windows SD card volume (e.g. E:)")
    capacity.add_argument("--size-mib", type=int, help="card capacity in MiB for offline planning")
    parser.add_argument("--fat-file", type=Path, action="append", default=[],
                        help="include a boot image, program, or supporting file; repeat as needed")
    parser.add_argument("--rootfs", type=Path, help="raw ext4 image; verify it fits")
    parser.add_argument("--hps-image", type=Path, help="raw HPS partition image; verify it fits")
    args = parser.parse_args()
    try:
        disk = windows_card(args.drive) if args.drive else None
        size = disk["Size"] if disk else args.size_mib * MIB
        if args.hps_image and file_size(args.hps_image) > HPS_MIB * MIB:
            raise ValueError("HPS image exceeds the raw boot partition")
        layout = partition_layout(size, [file_size(p) for p in args.fat_file],
                                  file_size(args.rootfs) if args.rootfs else 0)
    except subprocess.CalledProcessError as error:
        parser.exit(1, f"Could not identify SD card: {error.stderr.strip()}\n")
    except (OSError, ValueError) as error:
        parser.exit(1, f"Cannot plan SD card: {error}\n")
    if disk:
        print(f"Disk {disk['Number']}: {disk['FriendlyName']} ({disk['BusType']})")
    print(f"Capacity: {size // MIB} MiB; MBR plan only (no writes)")
    for entry, kind, start, length in layout:
        print(f"p{entry} {kind:20} start {start:>7} MiB   size {length:>7} MiB")


if __name__ == "__main__":
    main()
