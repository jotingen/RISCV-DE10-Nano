// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * DE10-Nano FPGA native SD host (hw/rtl/periph/sdcard/sd_host.sv).
 * The HPS must hand the socket to the FPGA. Command, data and busy-end
 * completion are interrupt driven; the host has no DMA.
 */

#include <linux/delay.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/iopoll.h>
#include <linux/math64.h>
#include <linux/mm.h>
#include <linux/mmc/host.h>
#include <linux/mmc/slot-gpio.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/scatterlist.h>
#include <linux/spinlock.h>
#include <linux/unaligned.h>

#define SD_STATUS		0x00
#define SD_CLKDIV		0x04
#define SD_CTRL			0x08
#define SD_ARG			0x0c
#define SD_CMD			0x10
#define SD_RSP(n)		(0x14 + 4 * (n))
#define SD_RDLEN		0x24
#define SD_INT_STATUS		0x28
#define SD_INT_ENABLE		0x2c
#define SD_DATA			0x200
#define SD_BLOCK_SIZE		512

#define SD_ST_CMD_BUSY		BIT(0)
#define SD_ST_DATA_BUSY		BIT(1)
#define SD_ST_GRANT		BIT(2)
#define SD_ST_DAT0		BIT(3)
#define SD_ST_RSP_TIMEOUT	BIT(8)
#define SD_ST_RSP_CRC		BIT(9)
#define SD_ST_RD_TIMEOUT	BIT(10)
#define SD_ST_RD_CRC		BIT(11)
#define SD_ST_WR_ERROR		BIT(12)
#define SD_ST_ERRORS		GENMASK(12, 8)
#define SD_ST_BUSY		(SD_ST_CMD_BUSY | SD_ST_DATA_BUSY)

#define SD_INT_CMD		BIT(0)	/* sticky: command phase finished */
#define SD_INT_DATA		BIT(1)	/* sticky: data phase finished */
#define SD_INT_READY		BIT(2)	/* level: granted and DAT0 high */
#define SD_INT_GRANT		BIT(3)	/* sticky: HPS grant withdrawn */
#define SD_INT_STICKY		(SD_INT_CMD | SD_INT_DATA | SD_INT_GRANT)

#define SD_CTRL_WIDE		BIT(0)
#define SD_CMD_INDEX		GENMASK(5, 0)
#define SD_CMD_RSP_SHORT	BIT(8)
#define SD_CMD_RSP_LONG		(2 << 8)
#define SD_CMD_RSP_NOCRC	(3 << 8)
#define SD_CMD_READ		BIT(12)
#define SD_CMD_WRITE		BIT(13)

#define SD_REF_HZ		50000000
#define SD_F_MIN		400000
#define SD_F_MAX		(SD_REF_HZ / 2)
#define SD_CMD_TIMEOUT_US	20000
#define SD_MAX_BUSY_MS		3000

struct de10_mmc {
	void __iomem *regs;
	spinlock_t lock;		/* events, int_enable */
	wait_queue_head_t wq;
	u32 events;
	u32 int_enable;
	u8 buffer[SD_BLOCK_SIZE];
};

static u32 de10_mmc_read_busy(void __iomem *regs, u32 mask)
{
	u32 status = readl(regs + SD_STATUS);

	/* Older bitstreams briefly reported idle between command and write data. */
	if ((status & SD_ST_GRANT) && !(status & mask)) {
		udelay(1);
		status = readl(regs + SD_STATUS);
	}

	return status;
}

static int de10_mmc_wait_idle(struct de10_mmc *host, u32 mask,
			      unsigned int timeout_us, u32 *status)
{
	int ret;

	ret = read_poll_timeout(de10_mmc_read_busy, *status,
				!(*status & SD_ST_GRANT) || !(*status & mask),
				10, timeout_us, false, host->regs, mask);
	if (!(*status & SD_ST_GRANT))
		return -ENOMEDIUM;

	return ret;
}

static irqreturn_t de10_mmc_irq(int irq, void *dev_id)
{
	struct de10_mmc *host = dev_id;
	u32 status;

	spin_lock(&host->lock);
	status = readl(host->regs + SD_INT_STATUS) & host->int_enable;
	if (!status) {
		spin_unlock(&host->lock);
		return IRQ_NONE;
	}
	if (status & SD_INT_STICKY)
		writel(status & SD_INT_STICKY, host->regs + SD_INT_STATUS);
	/* READY is a level; mask it until the next busy wait asks for it. */
	if (status & SD_INT_READY) {
		host->int_enable &= ~SD_INT_READY;
		writel(host->int_enable, host->regs + SD_INT_ENABLE);
	}
	/* Writes are posted: make them land before the PLIC completion. */
	readl(host->regs + SD_INT_STATUS);
	host->events |= status;
	spin_unlock(&host->lock);

	wake_up(&host->wq);
	return IRQ_HANDLED;
}

static void de10_mmc_set_ready_irq(struct de10_mmc *host, bool on)
{
	unsigned long flags;

	spin_lock_irqsave(&host->lock, flags);
	host->events &= ~SD_INT_READY;
	if (on)
		host->int_enable |= SD_INT_READY;
	else
		host->int_enable &= ~SD_INT_READY;
	writel(host->int_enable, host->regs + SD_INT_ENABLE);
	spin_unlock_irqrestore(&host->lock, flags);
}

/* Clear stale completion events before issuing a command. */
static void de10_mmc_clear_events(struct de10_mmc *host)
{
	unsigned long flags;

	spin_lock_irqsave(&host->lock, flags);
	writel(SD_INT_STICKY, host->regs + SD_INT_STATUS);
	readl(host->regs + SD_INT_STATUS);
	host->events = 0;
	spin_unlock_irqrestore(&host->lock, flags);
}

static int de10_mmc_wait_event(struct de10_mmc *host, u32 event,
			       unsigned int timeout_us)
{
	u32 events;

	wait_event_timeout(host->wq,
			   READ_ONCE(host->events) & (event | SD_INT_GRANT),
			   usecs_to_jiffies(timeout_us) + 1);
	events = READ_ONCE(host->events);
	if ((events & SD_INT_GRANT) ||
	    !(readl(host->regs + SD_STATUS) & SD_ST_GRANT))
		return -ENOMEDIUM;
	return (events & event) ? 0 : -ETIMEDOUT;
}
static unsigned int de10_mmc_data_timeout(struct mmc_host *mmc,
					  struct mmc_data *data)
{
	unsigned int clock = mmc->actual_clock ?: mmc->f_min;
	u64 timeout_us = DIV_ROUND_UP_ULL(data->timeout_ns, NSEC_PER_USEC);

	timeout_us += DIV_ROUND_UP_ULL((u64)data->timeout_clks * USEC_PER_SEC,
				       clock);
	return clamp_t(u64, timeout_us, SD_CMD_TIMEOUT_US, 5 * USEC_PER_SEC);
}

static void de10_mmc_request(struct mmc_host *mmc, struct mmc_request *mrq)
{
	struct de10_mmc *host = mmc_priv(mmc);
	struct mmc_command *cmd = mrq->cmd;
	struct mmc_data *data = mrq->data;
	void __iomem *regs = host->regs;
	unsigned int i, len = 0, timeout_ms;
	u32 status, flags = 0;
	int ret;

	memset(cmd->resp, 0, sizeof(cmd->resp));
	if (mrq->sbc || mrq->stop || cmd->opcode > SD_CMD_INDEX) {
		cmd->error = -EINVAL;
		goto done;
	}

	if (data) {
		data->bytes_xfered = 0;
		len = data->blksz;
		if (data->blocks != 1 || !len || len > SD_BLOCK_SIZE) {
			data->error = -EINVAL;
			goto done;
		}

		switch (data->flags & (MMC_DATA_READ | MMC_DATA_WRITE)) {
		case MMC_DATA_READ:
			flags = SD_CMD_READ;
			break;
		case MMC_DATA_WRITE:
			if (len != SD_BLOCK_SIZE) {
				data->error = -EINVAL;
				goto done;
			}
			flags = SD_CMD_WRITE;
			break;
		default:
			data->error = -EINVAL;
			goto done;
		}
	}

	/* A timed-out engine cannot be reset in software; never issue while busy. */
	cmd->error = de10_mmc_wait_idle(host, SD_ST_BUSY,
					SD_CMD_TIMEOUT_US, &status);
	if (cmd->error)
		goto done;

	writel(SD_ST_ERRORS, regs + SD_STATUS);
	de10_mmc_clear_events(host);
	if (flags & SD_CMD_READ)
		writel(len - 1, regs + SD_RDLEN);
	if (flags & SD_CMD_WRITE) {
		if (sg_copy_to_buffer(data->sg, data->sg_len, host->buffer, len) != len) {
			data->error = -EINVAL;
			goto done;
		}
		for (i = 0; i < len; i += sizeof(u32))
			writel(get_unaligned_le32(host->buffer + i), regs + SD_DATA + i);
	}

	if (cmd->flags & MMC_RSP_136)
		flags |= SD_CMD_RSP_LONG;
	else if (cmd->flags & MMC_RSP_CRC)
		flags |= SD_CMD_RSP_SHORT;
	else if (cmd->flags & MMC_RSP_PRESENT)
		flags |= SD_CMD_RSP_NOCRC;

	writel(cmd->arg, regs + SD_ARG);
	writel(cmd->opcode | flags, regs + SD_CMD);
	ret = de10_mmc_wait_event(host, SD_INT_CMD, SD_CMD_TIMEOUT_US);
	status = readl(regs + SD_STATUS);
	if (ret || (status & SD_ST_RSP_TIMEOUT)) {
		cmd->error = ret ?: -ETIMEDOUT;
		goto done;
	}
	if (status & SD_ST_RSP_CRC) {
		cmd->error = -EILSEQ;
		goto done;
	}

	if (cmd->flags & MMC_RSP_136) {
		for (i = 0; i < ARRAY_SIZE(cmd->resp); i++)
			cmd->resp[i] = readl(regs + SD_RSP(3 - i));
	} else if (cmd->flags & MMC_RSP_PRESENT) {
		cmd->resp[0] = readl(regs + SD_RSP(0));
		if ((cmd->flags & MMC_RSP_OPCODE) &&
		    (readl(regs + SD_RSP(1)) & SD_CMD_INDEX) != cmd->opcode) {
			cmd->error = -EILSEQ;
			goto done;
		}
	}

	if (data) {
		ret = de10_mmc_wait_event(host, SD_INT_DATA,
					  de10_mmc_data_timeout(mmc, data));
		status = readl(regs + SD_STATUS);
		if (ret || (status & SD_ST_RD_TIMEOUT))
			data->error = ret ?: -ETIMEDOUT;
		else if (status & SD_ST_RD_CRC)
			data->error = -EILSEQ;
		else if (status & SD_ST_WR_ERROR)
			data->error = -EIO;
		if (data->error)
			goto done;
	}

	if (cmd->flags & MMC_RSP_BUSY) {
		timeout_ms = min(cmd->busy_timeout ?: 500U, mmc->max_busy_timeout);
		de10_mmc_set_ready_irq(host, true);
		cmd->error = de10_mmc_wait_event(host, SD_INT_READY,
						 timeout_ms * USEC_PER_MSEC);
		de10_mmc_set_ready_irq(host, false);
		if (cmd->error)
			goto done;
	}

	if (flags & SD_CMD_READ) {
		for (i = 0; i < len; i += sizeof(u32))
			put_unaligned_le32(readl(regs + SD_DATA + i), host->buffer + i);
		if (sg_copy_from_buffer(data->sg, data->sg_len, host->buffer, len) != len) {
			data->error = -EINVAL;
			goto done;
		}
	}

	if (data)
		data->bytes_xfered = len;
done:
	mmc_request_done(mmc, mrq);
}

static void de10_mmc_set_ios(struct mmc_host *mmc, struct mmc_ios *ios)
{
	struct de10_mmc *host = mmc_priv(mmc);
	unsigned int half_period;

	/* The clock runs whenever the HPS grant is present; it cannot be gated. */
	mmc->actual_clock = 0;
	if (ios->clock) {
		half_period = DIV_ROUND_UP(SD_REF_HZ, 2 * ios->clock);
		writel(half_period - 1, host->regs + SD_CLKDIV);
		mmc->actual_clock = SD_REF_HZ / (2 * half_period);
	}

	writel(ios->bus_width == MMC_BUS_WIDTH_4 ? SD_CTRL_WIDE : 0,
	       host->regs + SD_CTRL);
}

static int de10_mmc_get_cd(struct mmc_host *mmc)
{
	struct de10_mmc *host = mmc_priv(mmc);

	if (!(readl(host->regs + SD_STATUS) & SD_ST_GRANT))
		return 0;
	if (mmc_can_gpio_cd(mmc))
		return mmc_gpio_get_cd(mmc);

	/* Grant indicates bus ownership, not physical card presence. */
	return 1;
}

static int de10_mmc_card_busy(struct mmc_host *mmc)
{
	struct de10_mmc *host = mmc_priv(mmc);
	u32 status = readl(host->regs + SD_STATUS);

	return (status & (SD_ST_GRANT | SD_ST_DAT0)) == SD_ST_GRANT;
}

static int de10_mmc_multi_io_quirk(struct mmc_card *card,
				  unsigned int direction, int blocks)
{
	return 1;
}

static const struct mmc_host_ops de10_mmc_ops = {
	.request = de10_mmc_request,
	.set_ios = de10_mmc_set_ios,
	.get_cd = de10_mmc_get_cd,
	.get_ro = mmc_gpio_get_ro,
	.card_busy = de10_mmc_card_busy,
	.multi_io_quirk = de10_mmc_multi_io_quirk,
};

static int de10_mmc_probe(struct platform_device *pdev)
{
	struct mmc_host *mmc;
	struct de10_mmc *host;
	struct resource *res;
	int irq, ret;

	mmc = devm_mmc_alloc_host(&pdev->dev, sizeof(*host));
	if (!mmc)
		return -ENOMEM;

	host = mmc_priv(mmc);
	host->regs = devm_platform_get_and_ioremap_resource(pdev, 0, &res);
	if (IS_ERR(host->regs))
		return PTR_ERR(host->regs);
	if (resource_size(res) < SD_DATA + SD_BLOCK_SIZE)
		return -EINVAL;

	irq = platform_get_irq(pdev, 0);
	if (irq < 0)
		return irq;
	spin_lock_init(&host->lock);
	init_waitqueue_head(&host->wq);
	writel(0, host->regs + SD_INT_ENABLE);
	writel(SD_INT_STICKY, host->regs + SD_INT_STATUS);
	ret = devm_request_irq(&pdev->dev, irq, de10_mmc_irq, 0,
			       dev_name(&pdev->dev), host);
	if (ret)
		return ret;
	host->int_enable = SD_INT_STICKY;
	writel(host->int_enable, host->regs + SD_INT_ENABLE);

	mmc->ops = &de10_mmc_ops;
	mmc->f_min = SD_F_MIN;
	mmc->f_max = SD_F_MAX;
	mmc->ocr_avail = MMC_VDD_32_33 | MMC_VDD_33_34;
	mmc->max_busy_timeout = SD_MAX_BUSY_MS;
	/* The block layer needs page-sized I/O; MMC splits it via multi_io_quirk. */
	mmc->max_blk_count = PAGE_SIZE / SD_BLOCK_SIZE;
	mmc->max_blk_size = SD_BLOCK_SIZE;
	mmc->max_req_size = PAGE_SIZE;
	mmc->max_seg_size = PAGE_SIZE;
	mmc->max_segs = 128;

	ret = mmc_of_parse(mmc);
	if (ret)
		goto disable_irq;
	mmc->f_max = min_t(unsigned int, mmc->f_max, SD_F_MAX);
	if (mmc->f_max < mmc->f_min) {
		ret = -EINVAL;
		goto disable_irq;
	}

	/* Fixed 3.3 V, legacy SD timing only, with no built-in CD or WP. */
	mmc->caps &= MMC_CAP_4_BIT_DATA | MMC_CAP_NONREMOVABLE | MMC_CAP_NEEDS_POLL;
	mmc->caps |= MMC_CAP_WAIT_WHILE_BUSY;
	mmc->caps2 |= MMC_CAP2_NO_SDIO | MMC_CAP2_NO_MMC;
	if (!(mmc->caps & MMC_CAP_NONREMOVABLE) && !mmc_can_gpio_cd(mmc))
		mmc->caps |= MMC_CAP_NEEDS_POLL;

	ret = mmc_add_host(mmc);
	if (ret)
		goto disable_irq;

	platform_set_drvdata(pdev, mmc);
	return 0;

disable_irq:
	writel(0, host->regs + SD_INT_ENABLE);
	return ret;
}

static void de10_mmc_remove(struct platform_device *pdev)
{
	struct mmc_host *mmc = platform_get_drvdata(pdev);

	struct de10_mmc *host = mmc_priv(mmc);

	mmc_remove_host(mmc);
	writel(0, host->regs + SD_INT_ENABLE);
}

static const struct of_device_id de10_mmc_of_match[] = {
	{ .compatible = "jotingen,de10-sd" },
	{ }
};
MODULE_DEVICE_TABLE(of, de10_mmc_of_match);

static struct platform_driver de10_mmc_driver = {
	.probe = de10_mmc_probe,
	.remove = de10_mmc_remove,
	.driver = {
		.name = "de10nano-mmc",
		.of_match_table = de10_mmc_of_match,
	},
};
module_platform_driver(de10_mmc_driver);

MODULE_DESCRIPTION("DE10-Nano FPGA native SD host driver");
MODULE_LICENSE("GPL");
