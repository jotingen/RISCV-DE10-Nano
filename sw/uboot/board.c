// SPDX-License-Identifier: GPL-2.0+
#include <spl.h>
#include <asm/io.h>

void flush_dcache_all(void)
{
	writel(1, (void __iomem *)0xc5000000);
}

void flush_dcache_range(unsigned long start, unsigned long end)
{
	flush_dcache_all();
}


#ifdef CONFIG_XPL_BUILD
u32 spl_boot_device(void)
{
	return BOOT_DEVICE_MMC1;
}

/* Raw mode tries sector 0x100 first, then falls back to u-boot.img on FAT. */
u32 spl_mmc_boot_mode(struct mmc *mmc, const u32 boot_device)
{
	return MMCSD_MODE_RAW;
}

/* Loaded data is still in the write-back caches; DDR3 must see it first. */
void spl_board_prepare_for_boot(void)
{
	flush_dcache_all();
}
#endif