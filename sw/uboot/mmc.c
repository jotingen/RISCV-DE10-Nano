// SPDX-License-Identifier: GPL-2.0+
/*
 * Host driver for the DE10-Nano SoC's native-mode SD host
 * (hw/rtl/periph/sdcard/sd_host.sv) on the microSD socket the HPS lends to
 * the FPGA. The host runs one command at a time with an optional single-block
 * read or 512-byte write; U-Boot's MMC core drives the card protocol.
 */
#include <dm.h>
#include <mmc.h>
#include <stdio.h>
#include <asm/io.h>
#include <linux/bitops.h>
#include <linux/delay.h>
#include <linux/errno.h>
#include <linux/kernel.h>

#define SD_STATUS	0x00
#define SD_CLKDIV	0x04
#define SD_CTRL		0x08
#define SD_ARG		0x0c
#define SD_CMD		0x10
#define SD_RSP(n)	(0x14 + 4 * (n))
#define SD_RDLEN	0x24
#define SD_DATA		0x200
#define SD_BLOCK	512

#define ST_BUSY		(BIT(0) | BIT(1))
#define ST_GRANT	BIT(2)
#define ST_DAT0		BIT(3)
#define ST_RSP_TIMEOUT	BIT(8)
#define ST_RSP_CRC	BIT(9)
#define ST_RD_TIMEOUT	BIT(10)
#define ST_RD_CRC	BIT(11)
#define ST_WR_ERROR	BIT(12)
#define ST_ERRORS	(0x1f << 8)

#define CMD_RSP_SHORT	(1 << 8)
#define CMD_RSP_LONG	(2 << 8)
#define CMD_RSP_NOCRC	(3 << 8)
#define CMD_READ	BIT(12)
#define CMD_WRITE	BIT(13)

#define SD_REF_HZ	50000000
#define SD_F_MAX	25000000
#define SD_BUSY_US	500000

struct de10_mmc_plat {
	struct mmc_config cfg;
	struct mmc mmc;
};

struct de10_mmc_priv {
	void __iomem *regs;
};

static int de10_mmc_wait_dat0(void __iomem *regs)
{
	for (unsigned int us = 0; us < SD_BUSY_US; ++us) {
		if (readl(regs + SD_STATUS) & ST_DAT0)
			return 0;
		udelay(1);
	}
	return -ETIMEDOUT;
}

static int de10_mmc_xfer(void __iomem *regs, struct mmc_cmd *cmd,
			 u32 flags, unsigned int len)
{
	u32 status;

	if (flags & CMD_READ)
		writel(len - 1, regs + SD_RDLEN);
	writel(cmd->cmdarg, regs + SD_ARG);
	writel(flags | cmd->cmdidx, regs + SD_CMD);
	do
		status = readl(regs + SD_STATUS);
	while (status & ST_BUSY);
	writel(ST_ERRORS, regs + SD_STATUS);

	if (status & (ST_RSP_TIMEOUT | ST_RD_TIMEOUT))
		return -ETIMEDOUT;
	if (status & (ST_RSP_CRC | ST_RD_CRC))
		return -EILSEQ;
	if (status & ST_WR_ERROR)
		return -EIO;

	if (cmd->resp_type & MMC_RSP_136) {
		for (int i = 0; i < 4; ++i)
			cmd->response[i] = readl(regs + SD_RSP(3 - i));
	} else if (cmd->resp_type & MMC_RSP_PRESENT) {
		cmd->response[0] = readl(regs + SD_RSP(0));
	}
	if ((cmd->resp_type & MMC_RSP_BUSY) || (flags & CMD_WRITE))
		return de10_mmc_wait_dat0(regs);
	return 0;
}

static int de10_mmc_send_cmd(struct udevice *dev, struct mmc_cmd *cmd,
			     struct mmc_data *data)
{
	struct de10_mmc_priv *priv = dev_get_priv(dev);
	void __iomem *regs = priv->regs;
	u32 flags = 0;
	int ret;

	memset(cmd->response, 0, sizeof(cmd->response));
	if (cmd->resp_type & MMC_RSP_136)
		flags = CMD_RSP_LONG;
	else if (cmd->resp_type & MMC_RSP_CRC)
		flags = CMD_RSP_SHORT;
	else if (cmd->resp_type & MMC_RSP_PRESENT)
		flags = CMD_RSP_NOCRC;

	if (!data)
		return de10_mmc_xfer(regs, cmd, flags, 0);
	if (data->blocks != 1 || data->blocksize > SD_BLOCK ||
	    ((data->flags & MMC_DATA_WRITE) && data->blocksize != SD_BLOCK))
		return -EOPNOTSUPP;

	if (data->flags & MMC_DATA_WRITE) {
		const u8 *src = (const u8 *)data->src;

		for (unsigned int i = 0; i < SD_BLOCK; i += 4)
			writel(src[i] | src[i + 1] << 8 | src[i + 2] << 16 |
			       (u32)src[i + 3] << 24, regs + SD_DATA + i);
		return de10_mmc_xfer(regs, cmd, flags | CMD_WRITE, SD_BLOCK);
	}

	ret = de10_mmc_xfer(regs, cmd, flags | CMD_READ, data->blocksize);
	if (!ret)
		for (unsigned int i = 0; i < data->blocksize; ++i)
			data->dest[i] = readb(regs + SD_DATA + i);
	return ret;
}

static int de10_mmc_set_ios(struct udevice *dev)
{
	struct de10_mmc_priv *priv = dev_get_priv(dev);
	struct mmc *mmc = mmc_get_mmc_dev(dev);

	if (mmc->clock) {
		unsigned int half = DIV_ROUND_UP(SD_REF_HZ, 2 * mmc->clock);

		writel(clamp_t(unsigned int, half, 1, 0x10000) - 1,
		       priv->regs + SD_CLKDIV);
	}
	writel(mmc->bus_width == 4, priv->regs + SD_CTRL);
	return 0;
}

static int de10_mmc_probe(struct udevice *dev)
{
	struct de10_mmc_plat *plat = dev_get_plat(dev);
	struct de10_mmc_priv *priv = dev_get_priv(dev);
	struct mmc_uclass_priv *upriv = dev_get_uclass_priv(dev);

	priv->regs = dev_read_addr_ptr(dev);
	if (!priv->regs)
		return -EINVAL;
	/* The card is the HPS's until its boot script hands it over. */
	if (!(readl(priv->regs + SD_STATUS) & ST_GRANT)) {
		printf("Waiting for the HPS to hand over the SD card\n");
		while (!(readl(priv->regs + SD_STATUS) & ST_GRANT))
			;
	}
	/* Give the card its 74 power-up clocks at the 400 kHz reset rate. */
	udelay(1000);
	upriv->mmc = &plat->mmc;
	return 0;
}

static int de10_mmc_bind(struct udevice *dev)
{
	struct de10_mmc_plat *plat = dev_get_plat(dev);
	struct mmc_config *cfg = &plat->cfg;

	cfg->name = dev->name;
	cfg->host_caps = MMC_MODE_4BIT;
	cfg->voltages = MMC_VDD_32_33 | MMC_VDD_33_34;
	cfg->f_min = 400000;
	cfg->f_max = SD_F_MAX;
	cfg->b_max = 1;
	return mmc_bind(dev, &plat->mmc, cfg);
}

static const struct dm_mmc_ops de10_mmc_ops = {
	.send_cmd = de10_mmc_send_cmd,
	.set_ios = de10_mmc_set_ios,
};

static const struct udevice_id de10_mmc_ids[] = {
	{ .compatible = "jotingen,de10-sd" },
	{ }
};

U_BOOT_DRIVER(de10_mmc) = {
	.name = "de10_mmc",
	.id = UCLASS_MMC,
	.of_match = de10_mmc_ids,
	.bind = de10_mmc_bind,
	.probe = de10_mmc_probe,
	.ops = &de10_mmc_ops,
	.plat_auto = sizeof(struct de10_mmc_plat),
	.priv_auto = sizeof(struct de10_mmc_priv),
};
