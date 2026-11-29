/* ios_layer.h -- the iOS layer's own interfaces (packaging/ios/). */
#ifndef NAMCO2X_IOS_LAYER_H
#define NAMCO2X_IOS_LAYER_H
#include <SDL2/SDL.h>

void namco_ios_touch_init(const char *layout);     /* "pad" or "gun" (Info.plist NamcoTouchLayout) */
void namco_ios_touch_attach(SDL_Window *win);      /* once SDL's video and joysticks are up (ios_glue.c, at context creation) */
void namco_ios_touch_draw(SDL_Window *win);        /* before each swap */

#endif
