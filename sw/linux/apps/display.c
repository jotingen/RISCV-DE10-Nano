#include "display.h"

#include <drm.h>
#include <drm_fourcc.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

static int fd = -1;
static uint32_t connector;
static struct drm_mode_crtc saved;
static int modeset;
static int scaled;
enum { MODE_ID = 1, FB_ID = 3, PROPERTY_COUNT = 13 };
static uint32_t objects[3], props[PROPERTY_COUNT];
static uint64_t previous[PROPERTY_COUNT];
static struct buffer {
    struct drm_mode_create_dumb dumb;
    uint32_t fb;
    void *pixels;
} buffers[2];
static unsigned int back = 1;
volatile sig_atomic_t stop_requested;

static void fail(const char *operation)
{
    perror(operation);
    exit(EXIT_FAILURE);
}

static void request(unsigned long cmd, void *arg, const char *operation)
{
    int result;
    do {
        result = ioctl(fd, cmd, arg);
    } while (result < 0 && errno == EINTR);
    if (result < 0)
        fail(operation);
}

static int commit_plane(const uint64_t *values)
{
    const uint32_t counts[] = {1, 2, 10};
    struct drm_mode_atomic commit = {
        .flags = DRM_MODE_ATOMIC_ALLOW_MODESET, .count_objs = 3,
        .objs_ptr = (uintptr_t)objects, .count_props_ptr = (uintptr_t)counts,
        .props_ptr = (uintptr_t)props, .prop_values_ptr = (uintptr_t)values,
    };
    int result;
    do {
        result = ioctl(fd, DRM_IOCTL_MODE_ATOMIC, &commit);
    } while (result < 0 && errno == EINTR);
    return result;
}

static void cleanup(void)
{
    if (modeset && scaled) {
        if (commit_plane(previous) < 0)
            perror("restore HDMI plane");
    } else if (modeset) {
        saved.set_connectors_ptr = (uintptr_t)&connector;
        saved.count_connectors = saved.mode_valid ? 1 : 0;
        if (!saved.mode_valid)
            saved.fb_id = 0;
        if (ioctl(fd, DRM_IOCTL_MODE_SETCRTC, &saved) < 0)
            perror("restore HDMI mode");
    }
    for (unsigned int i = 0; i < 2; ++i)
        if (buffers[i].pixels)
            munmap(buffers[i].pixels, buffers[i].dumb.size);
    /* Closing the DRM file releases its framebuffer IDs and GEM handles. */
    close(fd);
}

static void stop(int sig)
{
    stop_requested = sig;
}

static void make_buffer(struct buffer *buffer, unsigned int width, unsigned int height)
{
    buffer->dumb.width = width;
    buffer->dumb.height = height;
    buffer->dumb.bpp = 16;
    request(DRM_IOCTL_MODE_CREATE_DUMB, &buffer->dumb, "create RGB565 dumb buffer");
    struct drm_mode_fb_cmd2 fb = {
        .width = width, .height = height, .pixel_format = DRM_FORMAT_RGB565,
        .handles = {buffer->dumb.handle}, .pitches = {buffer->dumb.pitch},
    };
    struct drm_mode_map_dumb map = { .handle = buffer->dumb.handle };
    request(DRM_IOCTL_MODE_ADDFB2, &fb, "register RGB565 framebuffer");
    request(DRM_IOCTL_MODE_MAP_DUMB, &map, "map dumb buffer");
    void *pixels = mmap(NULL, buffer->dumb.size, PROT_READ | PROT_WRITE,
                        MAP_SHARED, fd, map.offset);
    if (pixels == MAP_FAILED)
        fail("mmap dumb buffer");
    buffer->pixels = pixels;
    for (unsigned int y = 0; y < height; ++y) {
        uint16_t *row = (void *)((uint8_t *)pixels + y * buffer->dumb.pitch);
        for (unsigned int x = 0; x < width; ++x)
            row[x] = 0;
    }
    buffer->fb = fb.fb_id;
}

static void plane_properties(uint32_t id, uint32_t type, const char *const *names,
                             unsigned int first, unsigned int count)
{
    uint32_t ids[32];
    uint64_t values[32];
    struct drm_mode_obj_get_properties query = {
        .obj_id = id, .obj_type = type, .count_props = 32,
        .props_ptr = (uintptr_t)ids, .prop_values_ptr = (uintptr_t)values,
    };
    request(DRM_IOCTL_MODE_OBJ_GETPROPERTIES, &query, "query KMS object properties");
    for (unsigned int i = 0; query.count_props <= 32 && i < query.count_props; ++i) {
        struct drm_mode_get_property property = { .prop_id = ids[i] };
        request(DRM_IOCTL_MODE_GETPROPERTY, &property, "query KMS property name");
        for (unsigned int j = 0; j < count; ++j) {
            if (strcmp(property.name, names[j]) == 0) {
                props[first + j] = ids[i];
                previous[first + j] = values[i];
            }
        }
    }
    for (unsigned int j = 0; j < count; ++j)
        if (!props[first + j]) {
            fprintf(stderr, "missing KMS property %s\n", names[j]);
            exit(EXIT_FAILURE);
        }
}

static uint32_t mode_blob(const struct drm_mode_modeinfo *mode)
{
    struct drm_mode_create_blob blob = { .data = (uintptr_t)mode, .length = sizeof(*mode) };
    request(DRM_IOCTL_MODE_CREATEPROPBLOB, &blob, "create HDMI mode blob");
    return blob.blob_id;
}

static void set_scaled_plane(const struct drm_mode_modeinfo *mode)
{
    struct drm_set_client_cap cap = { .capability = DRM_CLIENT_CAP_ATOMIC, .value = 1 };
    request(DRM_IOCTL_SET_CLIENT_CAP, &cap, "enable atomic KMS");
    uint32_t plane_id;
    struct drm_mode_get_plane_res planes = { .plane_id_ptr = (uintptr_t)&plane_id, .count_planes = 1 };
    request(DRM_IOCTL_MODE_GETPLANERESOURCES, &planes, "query HDMI primary plane");
    if (planes.count_planes != 1) {
        fputs("expected one HDMI primary plane\n", stderr);
        exit(EXIT_FAILURE);
    }
    objects[0] = connector;
    objects[1] = saved.crtc_id;
    objects[2] = plane_id;
    const char *const connector_names[] = {"CRTC_ID"};
    const char *const crtc_names[] = {"MODE_ID", "ACTIVE"};
    const char *const plane_names[] = {"FB_ID", "CRTC_ID", "SRC_X", "SRC_Y", "SRC_W", "SRC_H",
                                      "CRTC_X", "CRTC_Y", "CRTC_W", "CRTC_H"};
    plane_properties(objects[0], DRM_MODE_OBJECT_CONNECTOR, connector_names, 0, 1);
    plane_properties(objects[1], DRM_MODE_OBJECT_CRTC, crtc_names, MODE_ID, 2);
    plane_properties(objects[2], DRM_MODE_OBJECT_PLANE, plane_names, FB_ID, 10);
    /* Keep a private copy; the original blob may be released on modeset. */
    if (previous[MODE_ID])
        previous[MODE_ID] = mode_blob(&saved.mode);
    const uint64_t values[] = {
        saved.crtc_id, mode_blob(mode), 1, buffers[0].fb, saved.crtc_id,
        0, 0, (DISPLAY_WIDTH / 2) << 16, (DISPLAY_HEIGHT / 2) << 16,
        0, 0, DISPLAY_WIDTH, DISPLAY_HEIGHT,
    };
    if (commit_plane(values) < 0)
        fail("set HDMI hardware 2x plane (requires updated driver and DRM master)");
}

static void open_display(int scale_2x)
{
    scaled = scale_2x;
    const char *device = getenv("DRM_DEVICE");
    if (!device)
        device = "/dev/dri/card0";
    fd = open(device, O_RDWR | O_CLOEXEC);
    if (fd < 0)
        fail(device);
    if (atexit(cleanup) != 0) {
        fputs("cannot register HDMI cleanup\n", stderr);
        exit(EXIT_FAILURE);
    }
    const struct sigaction action = { .sa_handler = stop };
    if (sigaction(SIGINT, &action, NULL) < 0 ||
        sigaction(SIGTERM, &action, NULL) < 0 ||
        sigaction(SIGHUP, &action, NULL) < 0)
        fail("install signal handlers");

    struct drm_mode_card_res resources = {
        .count_crtcs = 1, .crtc_id_ptr = (uintptr_t)&saved.crtc_id,
        .count_connectors = 1, .connector_id_ptr = (uintptr_t)&connector,
    };
    request(DRM_IOCTL_MODE_GETRESOURCES, &resources, "query KMS resources");
    if (resources.count_crtcs != 1 || resources.count_connectors != 1) {
        fputs("expected the DE10-Nano's single-CRTC, single-connector KMS device\n", stderr);
        exit(EXIT_FAILURE);
    }
    struct drm_mode_modeinfo modes[32];
    const unsigned int capacity = sizeof(modes) / sizeof(modes[0]);
    struct drm_mode_get_connector output = { .connector_id = connector };
    request(DRM_IOCTL_MODE_GETCONNECTOR, &output, "query HDMI connector");
    output.count_modes = capacity;
    output.count_props = 0;
    output.count_encoders = 0;
    output.modes_ptr = (uintptr_t)modes;
    request(DRM_IOCTL_MODE_GETCONNECTOR, &output, "read HDMI modes");
    const struct drm_mode_modeinfo *mode = NULL;
    for (unsigned int i = 0; output.count_modes <= capacity && i < output.count_modes; ++i) {
        if (modes[i].hdisplay == DISPLAY_WIDTH && modes[i].vdisplay == DISPLAY_HEIGHT) {
            mode = &modes[i];
            break;
        }
    }
    if (!mode) {
        fputs("KMS connector did not report the board's 640x480 mode\n", stderr);
        exit(EXIT_FAILURE);
    }

    request(DRM_IOCTL_MODE_GETCRTC, &saved, "save HDMI mode");
    unsigned int scale = scaled ? 2 : 1;
    make_buffer(&buffers[0], DISPLAY_WIDTH / scale, DISPLAY_HEIGHT / scale);
    make_buffer(&buffers[1], DISPLAY_WIDTH / scale, DISPLAY_HEIGHT / scale);
    if (scaled) {
        set_scaled_plane(mode);
    } else {
        struct drm_mode_crtc crtc = {
            .set_connectors_ptr = (uintptr_t)&connector, .count_connectors = 1,
            .crtc_id = saved.crtc_id, .fb_id = buffers[0].fb, .mode_valid = 1, .mode = *mode,
        };
        request(DRM_IOCTL_MODE_SETCRTC, &crtc, "set HDMI mode (requires DRM master)");
    }
    modeset = 1;
}

void display_open(void)
{
    open_display(0);
}

void display_open_scaled(void)
{
    open_display(1);
}

uint16_t *display_row(unsigned int y)
{
    return (void *)((uint8_t *)buffers[back].pixels + y * buffers[back].dumb.pitch);
}

int display_flip(void)
{
    if (stop_requested)
        return 0;
    struct drm_mode_crtc_page_flip flip = {
        .crtc_id = saved.crtc_id, .fb_id = buffers[back].fb, .flags = DRM_MODE_PAGE_FLIP_EVENT,
    };
    request(DRM_IOCTL_MODE_PAGE_FLIP, &flip, "queue HDMI page flip");
    struct pollfd event = { .fd = fd, .events = POLLIN };
    int ready;
    do {
        ready = poll(&event, 1, 1000);
    } while (ready < 0 && errno == EINTR);
    if (ready < 0)
        fail("wait for HDMI page flip");
    if (ready == 0 || !(event.revents & POLLIN)) {
        fputs("no HDMI page-flip event within one second\n", stderr);
        exit(EXIT_FAILURE);
    }
    struct drm_event_vblank done;
    ssize_t bytes;
    do {
        bytes = read(fd, &done, sizeof(done));
    } while (bytes < 0 && errno == EINTR);
    if (bytes < 0)
        fail("read HDMI page-flip event");
    if (bytes != sizeof(done) || done.base.type != DRM_EVENT_FLIP_COMPLETE) {
        fputs("unexpected HDMI page-flip event\n", stderr);
        exit(EXIT_FAILURE);
    }
    back ^= 1;
    return 1;
}

uint64_t monotonic_ns(void)
{
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) < 0)
        fail("clock_gettime");
    return (uint64_t)now.tv_sec * 1000000000 + now.tv_nsec;
}

void sleep_until(uint64_t ns)
{
    struct timespec deadline = { .tv_sec = ns / 1000000000, .tv_nsec = ns % 1000000000 };
    while (!stop_requested) {
        int status = clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &deadline, NULL);
        if (status == 0)
            return;
        if (status != EINTR) {
            errno = status;
            fail("clock_nanosleep");
        }
    }
}
