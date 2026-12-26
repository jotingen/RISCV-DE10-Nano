// SPDX-License-Identifier: GPL-2.0+
#include <dm.h>
#include <dm/device_compat.h>
#include <serial.h>
#include <spl.h>
#include <asm/io.h>
#include <linux/errno.h>

struct de10_uart_plat {
	void __iomem *regs;
	u32 clock;
};

static int uart_of_to_plat(struct udevice *dev)
{
	struct de10_uart_plat *plat = dev_get_plat(dev);

	plat->regs = dev_read_addr_ptr(dev);
	plat->clock = dev_read_u32_default(dev, "clock-frequency", 0);
	return plat->regs && plat->clock ? 0 : -EINVAL;
}

static int uart_setbrg(struct udevice *dev, int baud)
{
	struct de10_uart_plat *plat = dev_get_plat(dev);

	writel(plat->clock / baud, plat->regs + 4);
	return 0;
}

static int uart_putc(struct udevice *dev, char ch)
{
	struct de10_uart_plat *plat = dev_get_plat(dev);

	writel((u8)ch, plat->regs);
	return 0;
}

static int uart_pending(struct udevice *dev, bool input)
{
	struct de10_uart_plat *plat = dev_get_plat(dev);

	return input ? readl(plat->regs + 8) : 0;
}

static int uart_getc(struct udevice *dev)
{
	struct de10_uart_plat *plat = dev_get_plat(dev);

	return uart_pending(dev, true) ? readl(plat->regs) & 0xff : -EAGAIN;
}

static const struct dm_serial_ops de10_uart_ops = {
	.setbrg = uart_setbrg,
	.putc = uart_putc,
	.pending = uart_pending,
	.getc = uart_getc,
};

static const struct udevice_id de10_uart_ids[] = {
	{ .compatible = "jotingen,de10-uart" },
	{ }
};

U_BOOT_DRIVER(de10_uart) = {
	.name = "de10_uart",
	.id = UCLASS_SERIAL,
	.of_match = de10_uart_ids,
	.of_to_plat = uart_of_to_plat,
	.plat_auto = sizeof(struct de10_uart_plat),
	.ops = &de10_uart_ops,
};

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