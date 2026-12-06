/* ios_mgl.m -- the OpenGL ES context on MetalANGLE instead of Apple's OpenGL ES (IOS_GL=metalangle, docs/APPLE.md).
 *
 * MetalANGLE (github.com/kakashidinho/metalangle) implements OpenGL ES on Metal. gl4es runs on top of it exactly as it
 * does on Apple's OpenGL ES; what changes is who owns the context and the screen. SDL 2's UIKit GL code knows only
 * EAGLContext/CAEAGLLayer, so SDL makes no GL context at all here: the game's window stays a plain SDL view (touch,
 * rotation, the scene), an MGLLayer covering it is the screen, and the SDL_GL_* calls packaging/ios/ios_prefix.h routes
 * are answered from that layer. The same entry points as ios_glue.c (the Apple OpenGL ES build), plus the ones SDL
 * would otherwise answer about its own (here absent) GL view. */
#define NAMCO_IOS_SHIM_IMPL
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>
#import "MGLKit.h"
#include <stdio.h>
#include "ios_layer.h"

/* gl4es (include/gl4esinit.h) */
void set_getprocaddress(void *(*new_proc_address)(const char *));
void set_getmainfbsize(void (*new_getMainFBSize)(int *width, int *height));
void initialize_gl4es(void);
void *gl4es_GetProcAddress(const char *name);
void gl4es_pre_swap(void);
void gl4es_post_swap(void);
void namco_ios_gl4es_set_main_fbo(unsigned fbo, int w, int h);
void namco_ios_after_swap(void);          /* ios_main.m */

static MGLContext *ctx;
static MGLLayer *layer;
static SDL_Window *gl_win;
static int gl4es_up;

static UIView *sdl_view(SDL_Window *win)
{
    SDL_SysWMinfo info;
    SDL_VERSION(&info.version);
    if (!win || !SDL_GetWindowWMInfo(win, &info)) return nil;
    return info.info.uikit.window.rootViewController.view;
}

void namco_ios_gl_get_drawable_size(SDL_Window *win, int *w, int *h)
{
    (void)win;
    CGSize s = layer ? layer.drawableSize : CGSizeZero;
    if (s.width <= 0 && layer) s = CGSizeMake(layer.bounds.size.width * layer.contentsScale, layer.bounds.size.height * layer.contentsScale);
    if (w) *w = (int)s.width;
    if (h) *h = (int)s.height;
}

static void main_fb_size(int *w, int *h) { namco_ios_gl_get_drawable_size(gl_win, w, h); }

/* the layer follows SDL's view (rotation, split view); gl4es's "screen" follows the layer */
static void fit_layer(void)
{
    UIView *v = sdl_view(gl_win);
    if (!v || !layer) return;
    /* the screen's pixels: SDL's view is no GL view, so its own contentScaleFactor can still be 1 */
#if TARGET_OS_VISION
    const CGFloat scale = v.traitCollection.displayScale > 0 ? v.traitCollection.displayScale : 2.0;   /* visionOS has no UIScreen */
#else
    UIScreen *scr = v.window.windowScene.screen ?: UIScreen.mainScreen;
    const CGFloat scale = scr.nativeScale;
#endif
    if (!CGRectEqualToRect(layer.frame, v.bounds) || layer.contentsScale != scale) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        layer.frame = v.bounds;
        layer.contentsScale = scale;
        [CATransaction commit];
    }
    if (!gl4es_up) return;               /* gl4es's state exists only once initialize_gl4es has run */
    int w = 0, h = 0;
    main_fb_size(&w, &h);
    namco_ios_gl4es_set_main_fbo(layer.defaultOpenGLFrameBufferID, w, h);
}

static void *mgl_proc(const char *name) { return (void *)eglGetProcAddress(name); }

SDL_GLContext namco_ios_gl_create_context(SDL_Window *win)
{
    UIView *v = sdl_view(win);
    if (!v) { SDL_SetError("no UIKit view for the window"); return NULL; }
    if (!ctx) {
        ctx = [[MGLContext alloc] initWithAPI:kMGLRenderingAPIOpenGLES2];
        if (!ctx) { SDL_SetError("MetalANGLE: no OpenGL ES 2 context"); return NULL; }
        layer = [[MGLLayer alloc] init];
        layer.drawableColorFormat = MGLDrawableColorFormatRGBA8888;
        layer.drawableDepthFormat = MGLDrawableDepthFormat24;
        layer.drawableStencilFormat = MGLDrawableStencilFormat8;
        layer.opaque = YES;
        [v.layer addSublayer:layer];
    } else if (layer.superlayer != v.layer) {
        [v.layer addSublayer:layer];      /* the game restarted in place (File > Restart, ios_main.m): a new window, the same context */
    }
    gl_win = win;
    fit_layer();
    [MGLContext setCurrentContext:ctx forLayer:layer];
    if (!gl4es_up) {
        set_getprocaddress(mgl_proc);     /* MetalANGLE is linked statically: its functions by EGL, not dlsym */
        set_getmainfbsize(main_fb_size);
        initialize_gl4es();
        gl4es_up = 1;
    }
    fit_layer();
    fprintf(stderr, "[GL] MetalANGLE: OpenGL ES 2 on Metal, %dx%d\n", (int)layer.drawableSize.width, (int)layer.drawableSize.height);
    namco_ios_touch_attach(win);
    return (__bridge SDL_GLContext)ctx;
}

int namco_ios_gl_make_current(SDL_Window *win, SDL_GLContext c)
{
    if (!c) { [MGLContext setCurrentContext:nil]; return 0; }
    if (win) gl_win = win;
    return [MGLContext setCurrentContext:ctx forLayer:layer] ? 0 : SDL_SetError("MetalANGLE: make current failed");
}

SDL_Window *namco_ios_gl_get_current_window(void) { return [MGLContext currentContext] ? gl_win : NULL; }

void namco_ios_gl_delete_context(SDL_GLContext c)
{
    (void)c;              /* one context for the app's life: the game makes it once; gl4es keeps state in it */
}

/* SDL's UIKit GL has no swap interval either: the engine's timer paces (engine/eng_vsync.h) */
int namco_ios_gl_set_swap_interval(int interval) { return interval == 0 ? 0 : SDL_SetError("no swap interval on iOS"); }
int namco_ios_gl_get_swap_interval(void) { return 0; }

void namco_ios_gl_swap_window(SDL_Window *win)
{
    (void)win;
    namco_ios_touch_draw(gl_win);
    gl4es_pre_swap();
    [ctx present:layer];
    gl4es_post_swap();
    namco_ios_after_swap();
    fit_layer();
#if TARGET_OS_VISION
    namco_vision_frame(gl_win);
#endif
}

void *namco_ios_gl_get_proc_address(const char *name)
{
    return gl4es_GetProcAddress(name);
}
