// SPDX-License-Identifier: GPL-2.0-only

#include <linux/dma-fence.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/iosys-map.h>
#include <linux/iopoll.h>
#include <linux/mm.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/spinlock.h>
#include <linux/wait.h>

#include <drm/drm_atomic.h>
#include <drm/drm_atomic_helper.h>
#include <drm/drm_drv.h>
#include <drm/drm_fbdev_ttm.h>
#include <drm/drm_file.h>
#include <drm/drm_fourcc.h>
#include <drm/drm_framebuffer.h>
#include <drm/drm_gem.h>
#include <drm/drm_gem_framebuffer_helper.h>
#include <drm/drm_ioctl.h>
#include <drm/drm_mode_config.h>
#include <drm/drm_modeset_helper_vtables.h>
#include <drm/drm_probe_helper.h>
#include <drm/drm_simple_kms_helper.h>
#include <drm/drm_vblank.h>

#define DE10_CTRL		0x00
#define DE10_SCANOUT		BIT(0)
#define DE10_SCALE_2X		BIT(2)
#define DE10_TX_SETUP		BIT(8)
#define DE10_STATUS		0x04
#define DE10_PENDING		BIT(0)
#define DE10_UNDERFLOW		BIT(2)
#define DE10_TX_DONE		BIT(3)
#define DE10_TX_NACK		BIT(4)
#define DE10_FRONT		0x08
#define DE10_FLIP		0x0c
#define DE10_SIZE		0x10
#define DE10_STRIDE		0x14
#define DE10_FRAMES		0x18
#define DE10_BORDER		0x1c
#define DE10_INT_STATUS		0x20
#define DE10_INT_ENABLE		0x24
#define DE10_INT_VBLANK		BIT(0)
#define DE10_INT_FLIP		BIT(1)
#define DE10_INT_UNDERFLOW	BIT(2)

#define DE10_RAM_BASE		0x10000000
#define DE10_RAM_END		0x14000000
#define DE10_WIDTH		640
#define DE10_HEIGHT		480
#define DE10_PITCH		(DE10_WIDTH * 2)
#define DE10_POLL_US		1000
#define DE10_TIMEOUT_US		200000

struct de10_bo {
	struct drm_gem_object gem;
	void *memory;
	u32 address;
	bool quarantine;
};

struct de10_drm {
	struct drm_device drm;
	struct drm_plane plane;
	struct drm_crtc crtc;
	struct drm_encoder encoder;
	struct drm_connector connector;
	void __iomem *regs;
	u32 last_frame;

	spinlock_t irq_lock;		/* int_enable, flip_done */
	u32 int_enable;
	bool flip_done;
	wait_queue_head_t flip_wq;

	struct mutex hw_lock;
	struct de10_bo *front;
	bool active;
	bool scaled;
	bool failed;
};

static const struct drm_display_mode de10_mode = {
	DRM_MODE("640x480", DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED,
		 25000, 640, 656, 752, 800, 0, 480, 490, 492, 525, 0,
		 DRM_MODE_FLAG_NHSYNC | DRM_MODE_FLAG_NVSYNC),
};

static struct de10_drm *to_de10(struct drm_device *drm)
{
	return container_of(drm, struct de10_drm, drm);
}

static struct de10_bo *to_bo(struct drm_gem_object *gem)
{
	return container_of(gem, struct de10_bo, gem);
}

static void de10_bo_free(struct drm_gem_object *gem)
{
	struct de10_bo *bo = to_bo(gem);

	drm_gem_object_release(gem);
	if (!bo->quarantine)
		free_pages_exact(bo->memory, gem->size);
	kfree(bo);
}

static int de10_bo_mmap(struct drm_gem_object *gem, struct vm_area_struct *vma)
{
	if (!(vma->vm_flags & VM_SHARED))
		return -EINVAL;

	/* Keep the normal cached mapping. FLIP cleans the CPU's caches to DDR3. */
	vm_flags_set(vma, VM_DONTEXPAND | VM_DONTDUMP);
	vma->vm_pgoff = 0;
	return remap_pfn_range(vma, vma->vm_start, PHYS_PFN(to_bo(gem)->address),
			       vma->vm_end - vma->vm_start, vma->vm_page_prot);
}

static const struct vm_operations_struct de10_vm_ops = {
	.open = drm_gem_vm_open,
	.close = drm_gem_vm_close,
};

/* Buffers are linear lowmem, so the kernel mapping is always present. */
static int de10_bo_vmap(struct drm_gem_object *gem, struct iosys_map *map)
{
	iosys_map_set_vaddr(map, to_bo(gem)->memory);
	return 0;
}

static void de10_bo_vunmap(struct drm_gem_object *gem, struct iosys_map *map)
{
}

static const struct drm_gem_object_funcs de10_bo_funcs = {
	.free = de10_bo_free,
	.mmap = de10_bo_mmap,
	.vmap = de10_bo_vmap,
	.vunmap = de10_bo_vunmap,
	.vm_ops = &de10_vm_ops,
};

static int de10_dumb_create(struct drm_file *file, struct drm_device *drm,
			    struct drm_mode_create_dumb *args)
{
	size_t size;
	struct de10_bo *bo;
	phys_addr_t address;
	int ret;

	if (args->bpp != 16 ||
	    !((args->width == DE10_WIDTH && args->height == DE10_HEIGHT) ||
	      (args->width == DE10_WIDTH / 2 && args->height == DE10_HEIGHT / 2)))
		return -EINVAL;
	size = PAGE_ALIGN(args->width * 2 * args->height);

	bo = kzalloc(sizeof(*bo), GFP_KERNEL);
	if (!bo)
		return -ENOMEM;

	/* The FPGA consumes CPU physical addresses, not DMA-mapped addresses. */
	bo->memory = alloc_pages_exact(size, GFP_KERNEL | __GFP_ZERO | __GFP_NOWARN);
	if (!bo->memory) {
		kfree(bo);
		return -ENOMEM;
	}
	address = virt_to_phys(bo->memory);
	if (address < DE10_RAM_BASE || address > DE10_RAM_END - size) {
		free_pages_exact(bo->memory, size);
		kfree(bo);
		return -ERANGE;
	}
	bo->address = address;
	drm_gem_private_object_init(drm, &bo->gem, size);
	bo->gem.funcs = &de10_bo_funcs;

	ret = drm_gem_handle_create(file, &bo->gem, &args->handle);
	drm_gem_object_put(&bo->gem);
	if (!ret) {
		args->pitch = args->width * 2;
		args->size = size;
	}
	return ret;
}

static u32 de10_get_vblank_counter(struct drm_crtc *crtc)
{
	struct de10_drm *disp = to_de10(crtc->dev);
	u32 frame = READ_ONCE(disp->last_frame);
	int idx;

	if (drm_dev_enter(crtc->dev, &idx)) {
		frame = readl(disp->regs + DE10_FRAMES);
		drm_dev_exit(idx);
	}
	return frame;
}

static void de10_irq_update(struct de10_drm *disp, u32 clear, u32 set)
{
	unsigned long flags;

	spin_lock_irqsave(&disp->irq_lock, flags);
	/* Drop any event that happened while the source was masked. */
	writel(set, disp->regs + DE10_INT_STATUS);
	disp->int_enable = (disp->int_enable & ~clear) | set;
	writel(disp->int_enable, disp->regs + DE10_INT_ENABLE);
	spin_unlock_irqrestore(&disp->irq_lock, flags);
}

static int de10_enable_vblank(struct drm_crtc *crtc)
{
	de10_irq_update(to_de10(crtc->dev), 0, DE10_INT_VBLANK);
	return 0;
}

static void de10_disable_vblank(struct drm_crtc *crtc)
{
	de10_irq_update(to_de10(crtc->dev), DE10_INT_VBLANK, 0);
}

static irqreturn_t de10_irq(int irq, void *dev_id)
{
	struct de10_drm *disp = dev_id;
	u32 status;

	spin_lock(&disp->irq_lock);
	status = readl(disp->regs + DE10_INT_STATUS) & disp->int_enable;
	if (!status) {
		spin_unlock(&disp->irq_lock);
		return IRQ_NONE;
	}
	writel(status, disp->regs + DE10_INT_STATUS);
	/* Underflow repeats every line once it starts: report it once per enable. */
	if (status & DE10_INT_UNDERFLOW) {
		disp->int_enable &= ~DE10_INT_UNDERFLOW;
		writel(disp->int_enable, disp->regs + DE10_INT_ENABLE);
	}
	if (status & DE10_INT_FLIP)
		disp->flip_done = true;
	spin_unlock(&disp->irq_lock);

	if (status & DE10_INT_UNDERFLOW)
		drm_warn(&disp->drm, "HDMI scanout underflow\n");
	if (status & DE10_INT_FLIP)
		wake_up(&disp->flip_wq);
	if (status & DE10_INT_VBLANK) {
		WRITE_ONCE(disp->last_frame, readl(disp->regs + DE10_FRAMES));
		drm_crtc_handle_vblank(&disp->crtc);
	}
	return IRQ_HANDLED;
}
static int de10_set_scanout(struct de10_drm *disp, u32 ctrl)
{
	u32 frame, now;

	writel(ctrl, disp->regs + DE10_CTRL);
	frame = readl(disp->regs + DE10_FRAMES);
	return readl_poll_timeout(disp->regs + DE10_FRAMES, now, now != frame,
				  DE10_POLL_US, DE10_TIMEOUT_US);
}

/* Report the ADV7513 I2C setup result; the FPGA runs it, software only observes. */
static void de10_check_tx(struct de10_drm *disp)
{
	u32 status;

	if (readl_poll_timeout(disp->regs + DE10_STATUS, status, status & DE10_TX_DONE,
			       DE10_POLL_US, DE10_TIMEOUT_US))
		drm_warn(&disp->drm, "ADV7513 setup did not finish (status %#x)\n", status);
	else if (status & DE10_TX_NACK)
		drm_warn(&disp->drm, "ADV7513 did not acknowledge its I2C setup\n");
	else
		drm_info(&disp->drm, "ADV7513 configured\n");
}

static void de10_set_front(struct de10_drm *disp, struct de10_bo *bo)
{
	struct de10_bo *old = disp->front;

	if (bo)
		drm_gem_object_get(&bo->gem);
	disp->front = bo;
	if (old)
		drm_gem_object_put(&old->gem);
}

static int de10_flip(struct de10_drm *disp, struct de10_bo *bo)
{
	unsigned long flags;
	u32 status;
	int ret;

	if (readl(disp->regs + DE10_STATUS) & DE10_PENDING)
		return -EBUSY;

	/*
	 * writel() orders the CPU's buffer stores before triggering the cache
	 * clean. Cleaning can span vblanks; even a same-address flip must wait
	 * for PENDING to clear, not just for FRONT or FRAMES to change.
	 */
	spin_lock_irqsave(&disp->irq_lock, flags);
	disp->flip_done = false;
	writel(DE10_INT_FLIP, disp->regs + DE10_INT_STATUS);
	spin_unlock_irqrestore(&disp->irq_lock, flags);

	writel(bo->address, disp->regs + DE10_FLIP);
	wait_event_timeout(disp->flip_wq, READ_ONCE(disp->flip_done),
			   usecs_to_jiffies(DE10_TIMEOUT_US) + 1);
	status = readl(disp->regs + DE10_STATUS);
	ret = (!(status & DE10_PENDING) &&
	       readl(disp->regs + DE10_FRONT) == bo->address) ? 0 : -ETIMEDOUT;
	if (ret) {
		/* No cancel/reset register: never recycle a possibly live buffer. */
		bo->quarantine = true;
		return ret;
	}

	de10_set_front(disp, bo);
	return 0;
}

static int de10_stop(struct de10_drm *disp)
{
	int ret = de10_set_scanout(disp, 0);

	de10_irq_update(disp, DE10_INT_UNDERFLOW, 0);
	if (disp->active) {
		drm_crtc_handle_vblank(&disp->crtc);
		drm_crtc_vblank_off(&disp->crtc);
		drm_crtc_vblank_put(&disp->crtc);
		disp->active = false;
	}

	if (disp->front && ret)
		disp->front->quarantine = true;
	de10_set_front(disp, NULL);
	return ret;
}

static int de10_start(struct de10_drm *disp)
{
	struct drm_crtc *crtc = &disp->crtc;
	int ret;

	WRITE_ONCE(disp->last_frame, readl(disp->regs + DE10_FRAMES));
	drm_crtc_vblank_on(crtc);
	ret = drm_crtc_vblank_get(crtc);
	if (ret) {
		drm_crtc_vblank_off(crtc);
		return ret;
	}
	disp->active = true;
	/* Rerun the transmitter setup in case the monitor was attached or replugged. */
	ret = de10_set_scanout(disp, DE10_SCANOUT | DE10_TX_SETUP |
				    (disp->scaled ? DE10_SCALE_2X : 0));
	if (!ret) {
		de10_check_tx(disp);
		de10_irq_update(disp, 0, DE10_INT_UNDERFLOW);
	}
	return ret;
}

static void de10_finish_event(struct drm_crtc_state *state, int ret)
{
	struct drm_crtc *crtc = state->crtc;
	struct drm_device *drm = crtc->dev;
	struct drm_pending_vblank_event *event = state->event;
	unsigned long flags;

	state->event = NULL;
	if (!event)
		return;

	if (ret) {
		/* Don't report a flip completion that hardware never confirmed. */
		if (event->base.fence) {
			dma_fence_set_error(event->base.fence, ret);
			dma_fence_signal(event->base.fence);
		}
		if (event->base.completion) {
			complete_all(event->base.completion);
			event->base.completion_release(event->base.completion);
		}
		drm_event_cancel_free(drm, &event->base);
		return;
	}

	spin_lock_irqsave(&drm->event_lock, flags);
	drm_crtc_send_vblank_event(crtc, event);
	spin_unlock_irqrestore(&drm->event_lock, flags);
}

static void de10_commit_tail(struct drm_atomic_state *state)
{
	struct de10_drm *disp = to_de10(state->dev);
	struct drm_crtc *crtc = &disp->crtc;
	struct drm_crtc_state *new = drm_atomic_get_new_crtc_state(state, crtc);
	struct drm_plane_state *plane = drm_atomic_get_new_plane_state(state, &disp->plane);
	int ret = 0;

	mutex_lock(&disp->hw_lock);
	if (!new)
		goto done;

	drm_atomic_helper_update_legacy_modeset_state(state->dev, state);
	drm_atomic_helper_calc_timestamping_constants(state);

	if (!new->active) {
		if (disp->active)
			ret = de10_stop(disp);
	} else if (disp->failed || drm_dev_is_unplugged(state->dev)) {
		ret = -ENODEV;
	} else {
		if (plane && plane->fb) {
			struct drm_framebuffer *fb = plane->fb;
			bool scaled = fb->width == DE10_WIDTH / 2;

			/* Geometry latches independently of flips. Blank first so the
			 * old front is never scanned using the new buffer's dimensions.
			 */
			if (disp->active && disp->scaled != scaled)
				ret = de10_stop(disp);
			if (!ret && !disp->active) {
				writel(fb->height << 16 | fb->width, disp->regs + DE10_SIZE);
				writel(fb->pitches[0], disp->regs + DE10_STRIDE);
				disp->scaled = scaled;
			}
			if (!ret)
				ret = de10_flip(disp, to_bo(drm_gem_fb_get_obj(fb, 0)));
		}

		/* Never enable scanout while FRONT points at unowned memory. */
		if (!ret && !disp->active)
			ret = disp->front ? de10_start(disp) : -EINVAL;
	}

	if (ret && ret != -ENODEV) {
		drm_err(state->dev, "HDMI commit failed (%d); disabling scanout\n", ret);
		WRITE_ONCE(disp->failed, true);
		de10_stop(disp);
	}

	/* Account for the flip vblank if its interrupt hasn't been handled yet. */
	if (!ret && disp->active && new->event)
		drm_crtc_handle_vblank(crtc);
	de10_finish_event(new, ret);
done:
	mutex_unlock(&disp->hw_lock);
	drm_atomic_helper_commit_hw_done(state);
	drm_atomic_helper_cleanup_planes(state->dev, state);
}

static enum drm_mode_status de10_mode_valid(struct drm_crtc *crtc,
					    const struct drm_display_mode *mode)
{
	return drm_mode_match(mode, &de10_mode, DRM_MODE_MATCH_TIMINGS |
			      DRM_MODE_MATCH_CLOCK | DRM_MODE_MATCH_FLAGS) ? MODE_OK : MODE_BAD;
}

static int de10_crtc_check(struct drm_crtc *crtc, struct drm_atomic_state *state)
{
	struct drm_crtc_state *new = drm_atomic_get_new_crtc_state(state, crtc);
	int ret;

	if (new->active && READ_ONCE(to_de10(crtc->dev)->failed))
		return -EIO;

	if (new->enable) {
		ret = drm_atomic_helper_check_crtc_primary_plane(new);
		if (ret)
			return ret;
	}

	return 0;
}

static int de10_plane_check(struct drm_plane *plane, struct drm_atomic_state *state)
{
	struct drm_plane_state *new = drm_atomic_get_new_plane_state(state, plane);
	struct drm_framebuffer *fb = new->fb;
	struct drm_crtc_state *crtc_state;

	if (!new->crtc || !fb)
		return 0;

	if (!((fb->width == DE10_WIDTH && fb->height == DE10_HEIGHT) ||
	      (fb->width == DE10_WIDTH / 2 && fb->height == DE10_HEIGHT / 2)) ||
	    fb->offsets[0] || fb->pitches[0] != fb->width * 2 ||
	    drm_gem_fb_get_obj(fb, 0)->funcs != &de10_bo_funcs ||
	    new->src_x || new->src_y || new->src_w != fb->width << 16 ||
	    new->src_h != fb->height << 16 || new->crtc_x || new->crtc_y ||
	    new->crtc_w != DE10_WIDTH || new->crtc_h != DE10_HEIGHT)
		return -EINVAL;

	crtc_state = drm_atomic_get_new_crtc_state(state, new->crtc);
	return drm_atomic_helper_check_plane_state(new, crtc_state, DRM_PLANE_NO_SCALING / 2,
						   DRM_PLANE_NO_SCALING, false, false);
}

static int de10_get_modes(struct drm_connector *connector)
{
	struct drm_display_mode *mode = drm_mode_duplicate(connector->dev, &de10_mode);

	if (!mode)
		return 0;
	drm_mode_probed_add(connector, mode);
	return 1;
}

static enum drm_connector_status de10_detect(struct drm_connector *connector, bool force)
{
	return connector_status_connected;
}

static const struct drm_plane_funcs de10_plane_funcs = {
	.update_plane = drm_atomic_helper_update_plane,
	.disable_plane = drm_atomic_helper_disable_plane,
	.destroy = drm_plane_cleanup,
	.reset = drm_atomic_helper_plane_reset,
	.atomic_duplicate_state = drm_atomic_helper_plane_duplicate_state,
	.atomic_destroy_state = drm_atomic_helper_plane_destroy_state,
};

static const struct drm_plane_helper_funcs de10_plane_helpers = {
	.atomic_check = de10_plane_check,
};

static const struct drm_crtc_funcs de10_crtc_funcs = {
	.set_config = drm_atomic_helper_set_config,
	.page_flip = drm_atomic_helper_page_flip,
	.destroy = drm_crtc_cleanup,
	.reset = drm_atomic_helper_crtc_reset,
	.atomic_duplicate_state = drm_atomic_helper_crtc_duplicate_state,
	.atomic_destroy_state = drm_atomic_helper_crtc_destroy_state,
	.get_vblank_counter = de10_get_vblank_counter,
	.enable_vblank = de10_enable_vblank,
	.disable_vblank = de10_disable_vblank,
};

static const struct drm_crtc_helper_funcs de10_crtc_helpers = {
	.mode_valid = de10_mode_valid,
	.atomic_check = de10_crtc_check,
};

static const struct drm_connector_funcs de10_connector_funcs = {
	.detect = de10_detect,
	.fill_modes = drm_helper_probe_single_connector_modes,
	.destroy = drm_connector_cleanup,
	.reset = drm_atomic_helper_connector_reset,
	.atomic_duplicate_state = drm_atomic_helper_connector_duplicate_state,
	.atomic_destroy_state = drm_atomic_helper_connector_destroy_state,
};

static const struct drm_connector_helper_funcs de10_connector_helpers = {
	.get_modes = de10_get_modes,
};

static const struct drm_mode_config_funcs de10_mode_config_funcs = {
	/* DIRTYFB re-flips the shown buffer, which cleans the CPU cache to DDR3. */
	.fb_create = drm_gem_fb_create_with_dirty,
	.atomic_check = drm_atomic_helper_check,
	.atomic_commit = drm_atomic_helper_commit,
};

static const struct drm_mode_config_helper_funcs de10_mode_config_helpers = {
	.atomic_commit_tail = de10_commit_tail,
};

DEFINE_DRM_GEM_FOPS(de10_fops);

static const struct drm_driver de10_driver = {
	.driver_features = DRIVER_GEM | DRIVER_MODESET | DRIVER_ATOMIC,
	.fops = &de10_fops,
	.dumb_create = de10_dumb_create,
	.name = "de10nano",
	.desc = "DE10-Nano FPGA HDMI",
	.major = 1,
	.minor = 0,
};

static int de10_probe(struct platform_device *pdev)
{
	static const u32 formats[] = { DRM_FORMAT_RGB565 };
	struct de10_drm *disp;
	struct drm_device *drm;
	u32 status;
	int irq, ret;

	disp = devm_drm_dev_alloc(&pdev->dev, &de10_driver, struct de10_drm, drm);
	if (IS_ERR(disp))
		return PTR_ERR(disp);
	drm = &disp->drm;
	disp->regs = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(disp->regs))
		return PTR_ERR(disp->regs);
	mutex_init(&disp->hw_lock);
	spin_lock_init(&disp->irq_lock);
	init_waitqueue_head(&disp->flip_wq);

	irq = platform_get_irq(pdev, 0);
	if (irq < 0)
		return irq;
	writel(0, disp->regs + DE10_INT_ENABLE);
	writel(DE10_INT_VBLANK | DE10_INT_FLIP | DE10_INT_UNDERFLOW,
	       disp->regs + DE10_INT_STATUS);
	ret = devm_request_irq(&pdev->dev, irq, de10_irq, 0, dev_name(&pdev->dev), disp);
	if (ret)
		return ret;

	ret = de10_set_scanout(disp, 0);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "HDMI vblank counter not advancing\n");
	de10_check_tx(disp);

	ret = readl_poll_timeout(disp->regs + DE10_STATUS, status, !(status & DE10_PENDING),
				 DE10_POLL_US, DE10_TIMEOUT_US);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "previous HDMI flip did not finish\n");

	writel(DE10_UNDERFLOW, disp->regs + DE10_STATUS);
	writel(DE10_HEIGHT << 16 | DE10_WIDTH, disp->regs + DE10_SIZE);
	writel(DE10_PITCH, disp->regs + DE10_STRIDE);
	writel(0, disp->regs + DE10_BORDER);

	ret = drmm_mode_config_init(drm);
	if (ret)
		return ret;
	drm->mode_config.min_width = DE10_WIDTH / 2;
	drm->mode_config.max_width = DE10_WIDTH;
	drm->mode_config.min_height = DE10_HEIGHT / 2;
	drm->mode_config.max_height = DE10_HEIGHT;
	drm->mode_config.preferred_depth = 16;
	drm->mode_config.funcs = &de10_mode_config_funcs;
	drm->mode_config.helper_private = &de10_mode_config_helpers;

	ret = drm_universal_plane_init(drm, &disp->plane, BIT(0), &de10_plane_funcs,
				       formats, ARRAY_SIZE(formats), NULL,
				       DRM_PLANE_TYPE_PRIMARY, NULL);
	if (ret)
		return ret;
	drm_plane_helper_add(&disp->plane, &de10_plane_helpers);

	ret = drm_crtc_init_with_planes(drm, &disp->crtc, &disp->plane, NULL,
					&de10_crtc_funcs, NULL);
	if (ret)
		return ret;
	drm_crtc_helper_add(&disp->crtc, &de10_crtc_helpers);

	ret = drm_simple_encoder_init(drm, &disp->encoder, DRM_MODE_ENCODER_TMDS);
	if (ret)
		return ret;
	disp->encoder.possible_crtcs = drm_crtc_mask(&disp->crtc);

	ret = drm_connector_init(drm, &disp->connector, &de10_connector_funcs,
				 DRM_MODE_CONNECTOR_HDMIA);
	if (ret)
		return ret;
	drm_connector_helper_add(&disp->connector, &de10_connector_helpers);
	ret = drm_connector_attach_encoder(&disp->connector, &disp->encoder);
	if (ret)
		return ret;

	drm->max_vblank_count = U32_MAX;
	ret = drm_vblank_init(drm, 1);
	if (ret)
		return ret;
	drm_mode_config_reset(drm);
	drm_crtc_vblank_off(&disp->crtc);
	de10_irq_update(disp, 0, DE10_INT_FLIP);

	platform_set_drvdata(pdev, disp);
	ret = drm_dev_register(drm, 0);
	if (ret)
		return ret;
	/* fbcon on HDMI; the kernel console and /init's mirror draw here. */
	drm_fbdev_ttm_setup(drm, 16);
	return 0;
}

static void de10_shutdown(struct platform_device *pdev)
{
	struct de10_drm *disp = platform_get_drvdata(pdev);

	mutex_lock(&disp->hw_lock);
	WRITE_ONCE(disp->failed, true);
	de10_stop(disp);
	de10_irq_update(disp, ~0u, 0);
	mutex_unlock(&disp->hw_lock);
}

static void de10_remove(struct platform_device *pdev)
{
	struct de10_drm *disp = platform_get_drvdata(pdev);

	drm_dev_unplug(&disp->drm);
	drm_atomic_helper_shutdown(&disp->drm);
	de10_shutdown(pdev);
}

static const struct of_device_id de10_of_match[] = {
	{ .compatible = "jotingen,de10nano-hdmi" },
	{ }
};
MODULE_DEVICE_TABLE(of, de10_of_match);

static struct platform_driver de10_platform_driver = {
	.probe = de10_probe,
	.remove_new = de10_remove,
	.shutdown = de10_shutdown,
	.driver = {
		.name = "de10nano-drm",
		.of_match_table = de10_of_match,
	},
};
module_platform_driver(de10_platform_driver);

MODULE_DESCRIPTION("DE10-Nano FPGA HDMI DRM driver");
MODULE_LICENSE("GPL");
