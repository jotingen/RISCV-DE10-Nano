#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
root=$PWD
port=$root/sw/uboot
src=${1:-$root/build/uboot/u-boot-2025.10}
cross=${CROSS_COMPILE:-riscv-none-elf-}
if [[ ! -f $src/arch/riscv/Kconfig ]]; then
    echo "Pass an extracted U-Boot v2025.10 source tree as the first argument." >&2
    exit 1
fi
src=$(cd "$src" && pwd)

insert_after() {
    local file=$1 anchor=$2 line=$3 key=${4:-$3}
    if ! grep -Fxq "$key" "$file"; then
        if ! grep -Fxq "$anchor" "$file"; then
            echo "U-Boot integration point missing in $file: $anchor" >&2
            exit 1
        fi
        awk -v anchor="$anchor" -v line="$line" \
            '{print; if ($0 == anchor) print line}' "$file" > "$file.de10-tmp"
        mv "$file.de10-tmp" "$file"
    fi
}

mkdir -p "$src/board/riscv-de10-nano"
copy_text() {
    local dest=$1 file
    shift
    for file; do
        sed 's/\r$//' "$file" > "$src/$dest/${file##*/}"
    done
}
copy_text board/riscv-de10-nano "$port"/{Kconfig,Makefile,board.c,mmc.c}
copy_text configs "$port/de10nano_defconfig"
copy_text include/configs "$port/riscv-de10-nano.h"
copy_text arch/riscv/dts "$port/riscv-de10-nano.dts"
insert_after "$src/arch/riscv/Kconfig" '	optional' \
    $'\nconfig TARGET_RISCV_DE10_NANO\n\tbool "DE10-Nano FPGA RISC-V SoC"' \
    'config TARGET_RISCV_DE10_NANO'
insert_after "$src/arch/riscv/Kconfig" '# board-specific options below' \
    'source "board/riscv-de10-nano/Kconfig"'
insert_after "$src/arch/riscv/dts/Makefile" '# SPDX-License-Identifier: GPL-2.0+' \
    'dtb-$(CONFIG_TARGET_RISCV_DE10_NANO) += riscv-de10-nano.dtb'
# The SoC's SD engine speaks SPI mode but is not a generic SPI bus, so
# use the MMC core's SPI-mode protocol without the mmc_spi bus driver.
spi_guard='#if defined(CONFIG_MMC_SPI) || defined(CONFIG_TARGET_RISCV_DE10_NANO)'
if ! grep -Fxq "$spi_guard" "$src/include/mmc.h"; then
    awk -v guard="$spi_guard" '
      $0 == "#ifdef CONFIG_MMC_SPI" { held = $0; next }
      held != "" {
          if ($0 ~ /^#define mmc_host_is_spi\(mmc\)/) { print guard; done = 1 } else print held
          held = ""
      }
      { print }
      END { if (!done) exit 1 }
    ' "$src/include/mmc.h" > "$src/include/mmc.h.de10-tmp" || {
        echo "U-Boot integration point missing in include/mmc.h" >&2
        exit 1
    }
    mv "$src/include/mmc.h.de10-tmp" "$src/include/mmc.h"
fi

make_args=(CROSS_COMPILE="$cross" RISCV_MARCH=rv32imac_zicsr_zifencei)
if [[ -n ${UBOOT_LD:-} ]]; then
    make_args+=(LD="$UBOOT_LD")
fi
if [[ $(uname -s) == MSYS* ]]; then
    # Native Windows GCC emits CRLF dependency files and DOS paths for its headers.
    kbuild=$src/scripts/Kbuild.include
    if ! grep -Fq 'DE10 MSYS dependency' "$kbuild"; then
        awk '
          /^[[:space:]]*scripts\/basic\/fixdep / {
              print "\ttr -d \"\\r\" < $(depfile) | sed -E \"s|([A-Za-z]):/|/\\L\\1/|g\" > $(depfile).posix; mv $(depfile).posix $(depfile); \\"
          }
          { print }
        ' "$kbuild" > "$kbuild.de10-tmp"
        printf '\n# DE10 MSYS dependency normalization\n' >> "$kbuild.de10-tmp"
        mv "$kbuild.de10-tmp" "$kbuild"
    fi
    # Use a real directory for headers read by the native compiler.
    asm=$src/arch/riscv/include/asm
    mkdir -p "$asm/arch"
    cp -R "$asm/arch-generic/." "$asm/arch/"
    make_args+=(CONFIG_CREATE_ARCH_SYMLINK= DTC=./scripts/dtc/dtc.exe)
fi

export SOURCE_DATE_EPOCH=1759708800
make -s -C "$src" "${make_args[@]}" de10nano_defconfig
make -s -C "$src" "${make_args[@]}" -j "${JOBS:-4}" u-boot.bin spl/u-boot-spl.bin

# OF_SEPARATE reads the DTB at _end. An ELF linker can round _end up
# beyond the last file-backed byte that objcopy wrote to the raw image.
end=$("${cross}nm" "$src/u-boot" | awk '$3 == "_end" { print $1 }')
if [[ ! $end =~ ^[[:xdigit:]]+$ ]]; then
    echo "Cannot find the U-Boot device tree address in its ELF." >&2
    exit 1
fi
span=$((16#$end - 0x10200000))
if (( span < $(wc -c < "$src/u-boot-nodtb.bin") )); then
    echo "U-Boot code overlaps its device tree." >&2
    exit 1
fi
cp "$src/u-boot-nodtb.bin" "$src/de10nano.bin"
truncate -s "$span" "$src/de10nano.bin"
cat "$src/dts/dt.dtb" >> "$src/de10nano.bin"
"${PYTHON:-python3}" "$root/util/make_sd_boot_image.py" \
    "$src/de10nano.bin" "$port/de10nano-uboot.img" --load 0x10200000 --entry 0x10200000
# The same legacy image without raw-sector padding, for copying to a FAT card.
tail -c +$((0x20000 + 1)) "$port/de10nano-uboot.img" > "$port/u-boot.img"

# SPL is the on-chip boot ROM; objcopy starts it at the 0x200 reset PC.
spl_bin=$src/spl/u-boot-spl.bin
spl_end=$("${cross}nm" "$src/spl/u-boot-spl" | awk '$3 == "__bss_end" { print $1 }')
if (( $(wc -c < "$spl_bin") + 0x200 > 0x10000 || 16#$spl_end > 0x10000 )); then
    echo "U-Boot SPL does not fit in the 64 KiB on-chip RAM." >&2
    exit 1
fi
cp "$spl_bin" "$port/de10nano-spl.bin"
"${PYTHON:-python3}" "$root/util/bin_to_mif.py" "$port/de10nano-spl.bin" \
    "$port/de10nano-spl.32.mif" --offset 0x200 --words 16384
