/* eng_stereo.h -- stereo 3D for Apple Vision Pro (docs/APPLE.md: "Apple Vision Pro").
 *
 * The frame is drawn twice: first the right eye, into a framebuffer of this file's, with every 3D vertex moved right by an
 * amount that grows with its depth (engine/quad_gl.c asks eng_stereo_dx), then the left eye -- the ordinary frame, exactly as
 * without stereo, so screenshots, the light gun and every other platform are unchanged. The platform layer
 * (packaging/ios/ios_vision.m) puts the two side by side and shows each eye its own (vision_stereo.swift).
 *
 * The depth: a vertex at the scene's near distance stays on the window's surface and one far away moves by the full
 * separation, shift = sep * (1 - near / z), so the scene goes back behind the window and nothing comes out of it. The near
 * distance is measured from the frames themselves (the nearest few percent of polygons, smoothed), since each board's depth
 * units differ. 2D layers (HUD, text, sprites) are not moved: they stay on the surface.
 *
 * Only NAMCO2X_VISION builds draw a right eye; elsewhere every call here is an inline no-op. */
#ifndef ENG_STEREO_H
#define ENG_STEREO_H
#include <stdbool.h>
#include <stdint.h>

#ifdef NAMCO2X_VISION
#include <SDL2/SDL.h>
extern int g_eng_stereo_eye;                       /* 1 while the right eye is drawn */
/* how far (scene pixels, the board's 640-wide frame) a vertex at depth z moves in the right eye; 0 for the left */
float eng_stereo_dx(int32_t z);
/* note a polygon's depth for the near-distance estimate (the left eye's pass calls it) */
void  eng_stereo_note_z(int32_t z);
/* The right eye, at the size rt_begin(win, res_w, res_h, ...) would draw: binds this file's framebuffer and returns true
 * (*w, *h the size), or returns false when stereo is off this frame (the setting, an open menu). Draw the frame, then call
 * eng_stereo_right_end. */
bool  eng_stereo_right_begin(SDL_Window *win, int res_w, int res_h, int *w, int *h);
void  eng_stereo_right_end(void);
/* the left eye has just been drawn (w x h, into the framebuffer that is bound now): hand both eyes to the platform. Call it
 * every frame; with no right eye drawn this frame it hides the stereo picture. */
void  eng_stereo_submit(int w, int h);

/* the platform (packaging/ios/ios_vision.m) */
bool  namco_vision_stereo_wanted(void);            /* on, and nothing flat (the menu) over the picture */
float namco_vision_stereo_sep(void);               /* the full separation, as a fraction of the picture's height */
void  namco_vision_stereo_present(unsigned right_fbo, int w, int h);   /* left: the framebuffer bound now */
void  namco_vision_stereo_hide(void);
#else
#define g_eng_stereo_eye 0
static inline float eng_stereo_dx(int32_t z) { (void)z; return 0.0f; }
static inline void  eng_stereo_note_z(int32_t z) { (void)z; }
#endif

#endif
