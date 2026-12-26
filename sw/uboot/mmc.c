// SPDX-License-Identifier: GPL-2.0+
/*
 * Host driver for the DE10-Nano SoC's SPI-mode SD command engine. The
 * engine sends one 48-bit command, captures its response bytes, and can
 * capture a single data block. Card protocol is left to U-Boot's MMC core
 * in SPI mode; response handling follows drivers/mmc/mmc_spi.c.
 */
#include <dm.h>
#include <mmc.h>
#include <asm/io.h>
#include <linux/bitops.h>
#include <linux/errno.h>
#include <linux/kernel.h>

#define SD_CMD_SEND	0x04
#define SD_CMD_LO	0x08
#define SD_CMD_HI	0x0c
#define SD_RSP_READY	0x10
#define SD_RSP_LO	0x14
#define SD_RSP_HI	0x18
#define SD_STATUS	0x1c
#define SD_SCK_DIV	0x20
#define SD_DATA		0x200
#define SD_DATA_MAX	512

#define SD_REF_HZ	50000000
#define SD_DIV_MAX	0xffff
/* The engine's reset divider, proven with the boards' SD sockets. */
#define SD_F_MAX	DIV_ROUND_UP(SD_REF_HZ, 7)

#define R1_IDLE		BIT(0)
#define R1_ILLEGAL	BIT(2)
#define R1_COM_CRC	BIT(3)

struct de10_mmc_plat {
	struct mmc_config cfg;
	struct mmc mmc;
};

struct de10_mmc_priv {
	void __iomem *regs;
};

static u8 crc7(const u8 *buf, unsigned int len)
{
	u8 crc = 0;

	while (len--) {
		u8 byte = *buf++;

		for (int bit = 0; bit < 8; ++bit, byte <<= 1) {
			bool fb = ((byte ^ (crc << 1)) & 0x80) != 0;

			crc = (crc << 1) & 0x7f;
			if (fb)
				crc ^= 0x09;
		}
	}
	return crc;
}

static u16 crc16(const u8 *buf, unsigned int len)
{
	u16 crc = 0;

	while (len--) {
		crc ^= (u16)*buf++ << 8;
		for (int bit = 0; bit < 8; ++bit)
			crc = (crc << 1) ^ (crc & 0x8000 ? 0x1021 : 0);
	}
	return crc;
}

/*
 * Run one command. @rsp receives @rsp_len response bytes, first byte (R1)
 * in the most significant position. A data block of @data_len bytes, if
 * requested, is copied out and checked against its CRC16.
 */
static int de10_mmc_xfer(struct de10_mmc_priv *priv, u8 idx, u32 arg,
			 unsigned int rsp_len, u64 *rsp, u8 *data,
			 unsigned int data_len)
{
	void __iomem *regs = priv->regs;
	u8 frame[5] = { 0x40 | idx, arg >> 24, arg >> 16, arg >> 8, arg };
	u32 status;
	u8 r1;

	writel(3, regs + SD_STATUS);
	writel(arg << 8 | crc7(frame, sizeof(frame)) << 1 | 1, regs + SD_CMD_LO);
	writel((u32)!!data << 31 | rsp_len << 24 | (u32)frame[0] << 8 | arg >> 24,
	       regs + SD_CMD_HI);
	writel(1, regs + SD_CMD_SEND);
	while (!readl(regs + SD_RSP_READY))
		;
	*rsp = (u64)readl(regs + SD_RSP_HI) << 32 | readl(regs + SD_RSP_LO);
	status = readl(regs + SD_STATUS);

	r1 = *rsp >> (8 * (rsp_len - 1));
	if (status & 1)
		return -ETIMEDOUT;
	if (r1 & R1_COM_CRC)
		return -EILSEQ;
	if (r1 & ~R1_IDLE)
		return -EIO;
	if (!data)
		return 0;
	if (status & 2)
		return -ETIMEDOUT;

	for (unsigned int i = 0; i < data_len; ++i)
		data[i] = readb(regs + SD_DATA + i);
	if (crc16(data, data_len) !=
	    (readb(regs + SD_DATA + data_len) << 8 |
	     readb(regs + SD_DATA + data_len + 1)))
		return -EILSEQ;
	return 0;
}

static int de10_mmc_send_cmd(struct udevice *dev, struct mmc_cmd *cmd,
			     struct mmc_data *data)
{
	struct de10_mmc_priv *priv = dev_get_priv(dev);
	u32 arg = cmd->cmdarg;
	u8 block[16];
	u8 *dest = NULL;
	unsigned int rsp_len = 1, data_len = 0;
	u64 rsp;
	int ret;

	memset(cmd->response, 0, sizeof(cmd->response));
	if (data) {
		if (!(data->flags & MMC_DATA_READ) || data->blocks != 1 ||
		    data->blocksize > SD_DATA_MAX)
			return -EOPNOTSUPP;
		dest = (u8 *)data->dest;
		data_len = data->blocksize;
	}

	switch (cmd->cmdidx) {
	case SD_CMD_APP_SEND_OP_COND:
	case MMC_CMD_SEND_OP_COND:
		arg = OCR_HCS;
		break;
	case SD_CMD_SEND_IF_COND:
	case MMC_CMD_SPI_READ_OCR:
		rsp_len = 5;
		break;
	case MMC_CMD_SEND_STATUS:
		rsp_len = 2;
		break;
	case MMC_CMD_SEND_CSD:
	case MMC_CMD_SEND_CID:
		dest = block;
		data_len = sizeof(block);
		break;
	case MMC_CMD_READ_MULTIPLE_BLOCK:
	case MMC_CMD_STOP_TRANSMISSION:
	case MMC_CMD_WRITE_SINGLE_BLOCK:
	case MMC_CMD_WRITE_MULTIPLE_BLOCK:
	case MMC_CMD_ERASE:
		return -EOPNOTSUPP;
	}

	/* A card may need several CMD0s after power-up to enter SPI mode. */
	for (int tries = cmd->cmdidx == MMC_CMD_GO_IDLE_STATE ? 8 : 1;;) {
		ret = de10_mmc_xfer(priv, cmd->cmdidx, arg, rsp_len, &rsp,
				    dest, data_len);
		if (cmd->cmdidx == MMC_CMD_GO_IDLE_STATE && !ret &&
		    rsp != R1_IDLE)
			ret = -ETIMEDOUT;
		if (!ret || !--tries)
			break;
	}
	if (ret)
		return ret;

	switch (cmd->cmdidx) {
	case SD_CMD_APP_SEND_OP_COND:
	case MMC_CMD_SEND_OP_COND:
		cmd->response[0] = (rsp & R1_IDLE) ? 0 : OCR_BUSY;
		break;
	case SD_CMD_SEND_IF_COND:
	case MMC_CMD_SPI_READ_OCR:
		cmd->response[0] = (u32)rsp;
		break;
	case MMC_CMD_SEND_STATUS:
		cmd->response[0] = (rsp & 0xffff) ? MMC_STATUS_ERROR :
				   MMC_STATUS_RDY_FOR_DATA;
		break;
	case MMC_CMD_SEND_CSD:
	case MMC_CMD_SEND_CID:
		for (int i = 0; i < 4; ++i)
			cmd->response[i] = block[4 * i] << 24 |
					   block[4 * i + 1] << 16 |
					   block[4 * i + 2] << 8 | block[4 * i + 3];
		break;
	default:
		cmd->response[0] = (u32)rsp;
		break;
	}
	return 0;
}

static int de10_mmc_set_ios(struct udevice *dev)
{
	struct de10_mmc_priv *priv = dev_get_priv(dev);
	struct mmc *mmc = mmc_get_mmc_dev(dev);
	unsigned int div;

	if (!mmc->clock)
		return 0;
	div = clamp_t(unsigned int, DIV_ROUND_UP(SD_REF_HZ, mmc->clock) - 1, 1, SD_DIV_MAX);
	writel(div, priv->regs + SD_SCK_DIV);
	return 0;
}

static const struct dm_mmc_ops de10_mmc_ops = {
	.send_cmd = de10_mmc_send_cmd,
	.set_ios = de10_mmc_set_ios,
};

static int de10_mmc_probe(struct udevice *dev)
{
	struct de10_mmc_plat *plat = dev_get_plat(dev);
	struct de10_mmc_priv *priv = dev_get_priv(dev);
	struct mmc_uclass_priv *upriv = dev_get_uclass_priv(dev);

	priv->regs = dev_read_addr_ptr(dev);
	if (!priv->regs)
		return -EINVAL;
	upriv->mmc = &plat->mmc;
	return 0;
}

static int de10_mmc_bind(struct udevice *dev)
{
	struct de10_mmc_plat *plat = dev_get_plat(dev);
	struct mmc_config *cfg = &plat->cfg;

	cfg->name = dev->name;
	cfg->host_caps = MMC_MODE_SPI;
	cfg->voltages = MMC_VDD_32_33 | MMC_VDD_33_34;
	cfg->f_min = 400000;
	cfg->f_max = SD_F_MAX;
	cfg->b_max = 1;
	return mmc_bind(dev, &plat->mmc, cfg);
}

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
