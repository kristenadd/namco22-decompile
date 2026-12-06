/* ios_layer.h -- the iOS layer's own interfaces (packaging/ios/). */
#ifndef NAMCO2X_IOS_LAYER_H
#define NAMCO2X_IOS_LAYER_H
#include <SDL2/SDL.h>
#include <stdbool.h>

void namco_ios_touch_init(const char *layout);     /* the game's layout: rr, aircombat, gun, ... (Info.plist NamcoTouchLayout; ios_touch.m) */
void namco_ios_touch_attach(SDL_Window *win);      /* once SDL's video and joysticks are up (ios_glue.c, at context creation) */
void namco_ios_touch_shutdown(void);               /* before a restart (ios_main.m): the overlay and its virtual pad go */
void namco_ios_request_restart(void);              /* File > Restart was chosen (the native menu): the game's exit restarts it */
void namco_ios_touch_draw(SDL_Window *win);        /* before each swap: keeps the controls' view in front */

/* Apple Vision Pro (ios_vision.m) */
void namco_vision_frame(SDL_Window *win);          /* every frame, at the swap: the window's shape, the spatial controllers */
/* the spatial controllers (PlayStation VR2 Sense), both hands, as ios_vision.m reads them: they play through the game's touch
 * layout (ios_touch.m), so each game gets the controls its iOS touch layout gives it */
typedef struct {
    bool present;                                   /* false: none connected (everything released) */
    float lx, ly, rx, ry;                           /* the left / right hand's stick, -1..1, +y up */
    float lt, rt;                                   /* the triggers, 0..1 (a light gun's own trigger is left out: it is the shot) */
    bool lgrip, rgrip;                              /* the grips (L1 / R1; a light gun's own grip is cover instead) */
    bool cross, circle, square, triangle, l3, r3, create, options;
    bool cover;                                     /* light guns: the gun's grip is held (out of the pedal: cover, a reload) */
} namco_spatial_t;
void namco_ios_touch_spatial(const namco_spatial_t *s);
void namco_vision_shutdown(void);                  /* before a restart in place */

/* the SDL_GL_* calls ios_prefix.h routes: ios_glue.c (Apple's OpenGL ES) or ios_mgl.m (MetalANGLE) */
void namco_ios_gl_get_drawable_size(SDL_Window *win, int *w, int *h);
SDL_Window *namco_ios_gl_get_current_window(void);

#endif
