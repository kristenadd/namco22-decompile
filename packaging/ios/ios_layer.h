/* ios_layer.h -- the iOS layer's own interfaces (packaging/ios/). */
#ifndef NAMCO2X_IOS_LAYER_H
#define NAMCO2X_IOS_LAYER_H
#include <SDL2/SDL.h>

void namco_ios_touch_init(const char *layout);     /* the game's layout: rr, aircombat, gun, ... (Info.plist NamcoTouchLayout; ios_touch.m) */
void namco_ios_touch_attach(SDL_Window *win);      /* once SDL's video and joysticks are up (ios_glue.c, at context creation) */
void namco_ios_touch_shutdown(void);               /* before a restart (ios_main.m): the overlay and its virtual pad go */
void namco_ios_request_restart(void);              /* File > Restart was chosen (the native menu): the game's exit restarts it */
void namco_ios_touch_draw(SDL_Window *win);        /* before each swap: keeps the controls' view in front */

/* the SDL_GL_* calls ios_prefix.h routes: ios_glue.c (Apple's OpenGL ES) or ios_mgl.m (MetalANGLE) */
void namco_ios_gl_get_drawable_size(SDL_Window *win, int *w, int *h);
SDL_Window *namco_ios_gl_get_current_window(void);

#endif
