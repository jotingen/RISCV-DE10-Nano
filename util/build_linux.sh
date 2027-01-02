#!/usr/bin/env bash
# Build OpenSBI (FW_JUMP with the embedded device tree), an RV32 Linux kernel
# with a built-in initramfs, and the echo-terminal /init for the DE10-Nano SoC.
#
# Run from the repository root in a Linux or MSYS2 shell with riscv-none-elf-gcc,
# ld.lld, make, gcc, bison, flex, bc, perl and cpio on PATH:
#   util/build_linux.sh [work-dir]
# work-dir (default build/linux) must hold linux-<ver>/ and opensbi-<ver>/
# source trees; on Windows keep it outside OneDrive and use a short path.
#
# Memory layout (DDR3 0x1000_0000-0x2EFF_FFFF, 496 MiB):
#   0x1000_0000 OpenSBI fw_jump (reserves the first 512 KiB)
#   0x1040_0000 Linux Image (4 MiB aligned)
#   0x13E0_0000 device tree passed to Linux
# Outputs go to build/linux/out; linux-ddr.bin packs OpenSBI and the kernel for
#   soc_sim +boot=build/sw/bootloader/bootloader_preloaded.bin --ddr build/linux/out/linux-ddr.bin
set -euo pipefail

REPO=$(pwd)
WORK=${1:-build/linux}
LINUX_SRC=${LINUX_SRC:-$(ls -d "$WORK"/linux-*/ | head -1)}
OPENSBI_SRC=${OPENSBI_SRC:-$(ls -d "$WORK"/opensbi-*/ | head -1)}
OUT=${OUT:-$REPO/build/linux/out}
JOBS=${JOBS:-8}
CROSS=${CROSS_COMPILE:-riscv-none-elf-}
mkdir -p "$OUT"

# Native Windows cross tools print CRLF and write DOS paths into dependency
# files, which Kbuild's version probes and fixdep cannot parse. Under MSYS2,
# wrap each tool to strip CR from stdout and rewrite depfiles to POSIX paths.
if [ "$(uname -o)" = Msys ]; then
  export MSYS=winsymlinks:lnk
  WRAP=$(cd "$WORK" && pwd)/xbin
  mkdir -p "$WRAP"
  export PATH=$PATH:/ucrt64/bin
  for tool in ${CROSS}{gcc,cpp,as,ld,ld.bfd,nm,objcopy,objdump,ar,readelf,strip,size} ld.lld; do
    real=$(command -v "$tool" || true)
    [ -n "$real" ] || continue
    # lld picks its flavor from the program name, which must keep ".exe".
    [ -f "$real.exe" ] && real=$real.exe
    cat > "$WRAP/$tool" <<EOF
#!/bin/bash
set -o pipefail
dep=
args=()
for a in "\$@"; do
  case \$a in
    -Wp,-MMD,*|-Wp,-MD,*) dep=\${a#-Wp,-M*D,}; args+=("\$a") ;;
    # MinGW lld only selects its ELF driver for a separate "-m elf*".
    -melf*) [ "$tool" = ld.lld ] && args+=(-m "\${a#-m}") || args+=("\$a") ;;
    *) args+=("\$a") ;;
  esac
done
"$real" "\${args[@]}" | tr -d '\r'
rc=\$?
if [ \$rc = 0 ] && [ -n "\$dep" ] && [ -f "\$dep" ]; then
  sed -i -E 's/\r\$//; s|([A-Za-z]):/|/\L\1/|g' "\$dep"
fi
exit \$rc
EOF
    chmod +x "$WRAP/$tool"
  done
  export PATH=$WRAP:$PATH
fi

echo "== init"
# -mno-relax: there is no crt0 to set gp, so data must not be gp-relative.
${CROSS}gcc -march=rv32imac_zicsr -mabi=ilp32 -Os -static -nostdlib -ffreestanding \
  -fno-pic -mno-relax -Wl,--no-relax -Wl,-e,_start -Wl,--build-id=none -o "$OUT/init" sw/linux/init.c
sed "s|INIT_PATH|$OUT/init|" sw/linux/initramfs.list.in > "$OUT/initramfs.list"

stage_kernel_drivers() {
  local mmc_kconfig="$LINUX_SRC/drivers/mmc/host/Kconfig"
  local mmc_makefile="$LINUX_SRC/drivers/mmc/host/Makefile"
  local drm_kconfig="$LINUX_SRC/drivers/gpu/drm/Kconfig"
  local drm_makefile="$LINUX_SRC/drivers/gpu/drm/Makefile"

  cp sw/linux/drivers/de10nano_mmc.c "$LINUX_SRC/drivers/mmc/host/de10nano_mmc.c"
  if ! grep -q '^config MMC_DE10NANO$' "$mmc_kconfig"; then
    cat >> "$mmc_kconfig" <<'EOF'

config MMC_DE10NANO
	tristate "DE10-Nano FPGA SD host"
	depends on HAS_IOMEM && OF
	help
	  Enable the FPGA-native four-bit SD host on the DE10-Nano.
EOF
  fi
  grep -q '^obj-\$(CONFIG_MMC_DE10NANO).*de10nano_mmc.o$' "$mmc_makefile" ||
    printf '\nobj-$(CONFIG_MMC_DE10NANO) += de10nano_mmc.o\n' >> "$mmc_makefile"

  cp sw/linux/drivers/de10nano_drm.c "$LINUX_SRC/drivers/gpu/drm/de10nano.c"
  if ! grep -q '^config DRM_DE10NANO$' "$drm_kconfig"; then
    cat >> "$drm_kconfig" <<'EOF'

config DRM_DE10NANO
	tristate "DE10-Nano FPGA HDMI"
	depends on DRM && OF && MMU
	select DRM_KMS_HELPER
	select DRM_TTM_HELPER if DRM_FBDEV_EMULATION
	help
	  DRM/KMS driver for the DE10-Nano FPGA HDMI scanout controller.
EOF
  fi
  # Source trees staged before the fbdev console support need the select added.
  grep -q 'select DRM_TTM_HELPER if DRM_FBDEV_EMULATION' "$drm_kconfig" ||
    sed -i '/^config DRM_DE10NANO$/,/^\thelp$/ s/^\tselect DRM_KMS_HELPER$/&\n\tselect DRM_TTM_HELPER if DRM_FBDEV_EMULATION/' "$drm_kconfig"
  grep -q '^obj-\$(CONFIG_DRM_DE10NANO).*de10nano.o$' "$drm_makefile" ||
    printf '\nobj-$(CONFIG_DRM_DE10NANO) += de10nano.o\n' >> "$drm_makefile"
}

echo "== linux ($LINUX_SRC)"
stage_kernel_drivers
KOBJ=$(cd "$WORK" && pwd)/linux-obj
# The bare-metal GNU ld cannot link the shared vDSO, so link the kernel with lld.
KMAKE=(make -C "$LINUX_SRC" O="$KOBJ" ARCH=riscv CROSS_COMPILE="$CROSS" LD="${LINUX_LD:-ld.lld}" -j"$JOBS")
"${KMAKE[@]}" tinyconfig > /dev/null
"$LINUX_SRC"/scripts/kconfig/merge_config.sh -m -O "$KOBJ" "$KOBJ/.config" sw/linux/de10nano.config > /dev/null
sed -i "s|^CONFIG_INITRAMFS_SOURCE=.*|CONFIG_INITRAMFS_SOURCE=\"$OUT/initramfs.list\"|" "$KOBJ/.config"
"${KMAKE[@]}" olddefconfig > /dev/null
if [ -n "${WRAP:-}" ]; then
  # make's implicit-rule search does not see MSYS2's ".exe" suffix, so name dtc explicitly.
  "${KMAKE[@]}" scripts_dtc > /dev/null
  KMAKE+=(DTC="$KOBJ/scripts/dtc/dtc.exe")
fi
# Report fragment options that Kconfig dropped.
grep -E '^CONFIG_[A-Z0-9_]+=' sw/linux/de10nano.config | while IFS= read -r opt; do
  key=${opt%%=*}; val=${opt#*=}
  if [ "$val" = n ]; then
    grep -q "^$key=" "$KOBJ/.config" && echo "warning: $key still set" || true
  elif ! grep -qxF "$opt" "$KOBJ/.config"; then
    [ "$key" = CONFIG_INITRAMFS_SOURCE ] || echo "warning: $opt not applied"
  fi
done
"${KMAKE[@]}" Image
cat "$KOBJ/arch/riscv/boot/Image" > "$OUT/Image"

echo "== device tree"
"${DTC_BIN:-$KOBJ/scripts/dtc/dtc}" -I dts -O dtb -o "$OUT/de10nano.dtb" sw/linux/de10nano.dts

echo "== opensbi ($OPENSBI_SRC)"
# OpenSBI is position independent; bare-metal GNU ld cannot link PIEs, so use
# lld. A separate "-m elf32lriscv" also keeps MinGW lld on its ELF driver, and
# OPENSBI_LD_PIE skips a probe that fails only because lld cannot write /dev/null
# from Windows.
make -C "$OPENSBI_SRC" LD="${LINUX_LD:-ld.lld}" \
  USE_LD_FLAG="-fuse-ld=lld -Wl,-m,elf32lriscv" OPENSBI_LD_PIE=y O="$(cd "$WORK" && pwd)/opensbi-obj" -j"$JOBS" \
  CROSS_COMPILE="$CROSS" PLATFORM=generic PLATFORM_RISCV_XLEN=32 \
  PLATFORM_RISCV_ISA=rv32imac_zicsr_zifencei PLATFORM_RISCV_ABI=ilp32 \
  FW_TEXT_START=0x10000000 FW_JUMP=y FW_JUMP_ADDR=0x10400000 \
  FW_JUMP_FDT_ADDR=0x13E00000 FW_FDT_PATH="$OUT/de10nano.dtb" \
  FW_PAYLOAD=n FW_DYNAMIC=n > /dev/null
cat "$WORK/opensbi-obj/platform/generic/firmware/fw_jump.bin" > "$OUT/fw_jump.bin"

# Flat DDR3 image for the simulator (--ddr loads it at 0x1000_0000).
cat "$OUT/fw_jump.bin" > "$OUT/linux-ddr.bin"
truncate -s $((0x400000)) "$OUT/linux-ddr.bin"
cat "$OUT/Image" >> "$OUT/linux-ddr.bin"

ls -l "$OUT"/fw_jump.bin "$OUT"/Image "$OUT"/de10nano.dtb "$OUT"/init "$OUT"/linux-ddr.bin
