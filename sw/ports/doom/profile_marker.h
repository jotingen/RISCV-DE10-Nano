#ifndef DOOM_PROFILE_MARKER_H
#define DOOM_PROFILE_MARKER_H

#include <stdint.h>

// The simulator's profiler closes a section at each tagged write to an unused
// word of the LED block, which hardware acks and ignores. The address and tag
// match soc_profile.svh; codes match marker_name() in soc_runner.cpp.
#define PROFILE_MARKER     (*((volatile uint32_t *) 0xC000FFFCu))
#define PROFILE_MARKER_TAG 0x50524F00u
enum profile_marker {
    MARK_DISPLAY_START = 1,
    MARK_RENDER_END,
    MARK_COPY_START,
    MARK_COPY_END,
    MARK_FB_SUBMITTED,
    MARK_FB_WAIT_DONE,
    MARK_R_INIT_DATA_ENTER,
    MARK_R_INIT_DATA_EXIT,
    MARK_R_INIT_TEXTURES_ENTER,
    MARK_R_INIT_TEXTURES_EXIT,
    MARK_R_INIT_FLATS_ENTER,
    MARK_R_INIT_FLATS_EXIT,
    MARK_R_INIT_SPRITE_LUMPS_ENTER,
    MARK_R_INIT_SPRITE_LUMPS_EXIT,
};

__attribute__((no_instrument_function)) static inline void profile_mark(enum profile_marker code)
{
    PROFILE_MARKER = PROFILE_MARKER_TAG | (uint32_t) code;
}

// Frame sections report the gametic written here before each submit.
#define PROFILE_GAMETIC     (*((volatile uint32_t *) 0xC000FFF8u))
#define PROFILE_GAMETIC_TAG 0x47000000u

static inline void profile_gametic(int tic)
{
    PROFILE_GAMETIC = PROFILE_GAMETIC_TAG | ((uint32_t) tic & 0xFFFFFFu);
}

#endif
