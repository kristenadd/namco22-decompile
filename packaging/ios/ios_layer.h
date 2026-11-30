/* ios_layer.h -- the iOS layer's own interfaces (packaging/ios/). */
#ifndef NAMCO2X_IOS_LAYER_H
#define NAMCO2X_IOS_LAYER_H
#include <SDL2/SDL.h>

void namco_ios_touch_init(const char *layout);     /* "pad" or "gun" (Info.plist NamcoTouchLayout) */
void namco_ios_touch_attach(SDL_Window *win);      /* once SDL's video and joysticks are up (ios_glue.c, at context creation) */
void namco_ios_touch_draw(SDL_Window *win);        /* before each swap */

/* the SDL_GL_* calls ios_prefix.h routes: ios_glue.c (Apple's OpenGL ES) or ios_mgl.m (MetalANGLE) */
void namco_ios_gl_get_drawable_size(SDL_Window *win, int *w, int *h);
SDL_Window *namco_ios_gl_get_current_window(void);

#endif
