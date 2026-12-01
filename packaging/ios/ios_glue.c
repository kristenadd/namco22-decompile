/* ios_glue.c -- the SDL calls packaging/ios/ios_prefix.h routes here (see there), for every game built for iOS. */
#define NAMCO_IOS_SHIM_IMPL
#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>
#include <OpenGLES/ES2/gl.h>            /* the system's OpenGL ES (no gl4es renames in this file) */
#include <stdio.h>
#include "ios_layer.h"

/* gl4es (include/gl4esinit.h) */
void set_getprocaddress(void *(*new_proc_address)(const char *));
void set_getmainfbsize(void (*new_getMainFBSize)(int *width, int *height));
void initialize_gl4es(void);
void *gl4es_GetProcAddress(const char *name);
void gl4es_pre_swap(void);              /* NOX11 + NOEGL: the context's owner (SDL here) swaps; gl4es must flush first */
void gl4es_post_swap(void);
void namco_ios_gl4es_set_main_fbo(unsigned fbo, int w, int h);
void namco_ios_after_swap(void);          /* ios_main.m */

static SDL_Window *gl_win;
static int gl4es_up;

static void main_fb_size(int *w, int *h)
{
    if (gl_win) SDL_GL_GetDrawableSize(gl_win, w, h); else *w = *h = 0;
}

/* the screen: the framebuffer of SDL's view (SDL_SysWMinfo), and its size, which follows the drawable (rotation, split view) */
static void sync_main_fbo(void)
{
    SDL_SysWMinfo info; int w = 0, h = 0;
    SDL_VERSION(&info.version);
    if (!gl_win || !SDL_GetWindowWMInfo(gl_win, &info)) return;
    main_fb_size(&w, &h);
    namco_ios_gl4es_set_main_fbo(info.info.uikit.framebuffer, w, h);
}

SDL_GLContext namco_ios_gl_create_context(SDL_Window *win)
{
    /* the games ask for a desktop OpenGL 2.1 compatibility context; on iOS that is OpenGL ES 2 under gl4es */
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 2);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
    SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24);
    SDL_GL_SetAttribute(SDL_GL_STENCIL_SIZE, 8);
    SDL_GLContext c = SDL_GL_CreateContext(win);
    if (!c) return NULL;
    gl_win = win;
    SDL_GL_MakeCurrent(win, c);
    if (!gl4es_up) {
        set_getmainfbsize(main_fb_size);
        initialize_gl4es();           /* NO_INIT_CONSTRUCTOR on Apple: started by hand, on a current context */
        gl4es_up = 1;
    }
    sync_main_fbo();
    namco_ios_touch_attach(win);
    return c;
}

void namco_ios_gl_swap_window(SDL_Window *win)
{
    namco_ios_touch_draw(win);        /* the on-screen controls (a UIKit view): kept in front */
    gl4es_pre_swap();                 /* gl4es batches drawing: send what it holds before SDL presents */
    /* SDL presents the BOUND renderbuffer and expects its view's to be bound; the engine's render targets bind their
     * own. Bind SDL's for the present, then put back what gl4es believes is bound. */
    SDL_SysWMinfo info; GLint rb = 0;
    SDL_VERSION(&info.version);
    const int wm = SDL_GetWindowWMInfo(win, &info);
    glGetIntegerv(GL_RENDERBUFFER_BINDING, &rb);
    if (wm) glBindRenderbuffer(GL_RENDERBUFFER, info.info.uikit.colorbuffer);
    SDL_GL_SwapWindow(win);
    if (wm) glBindRenderbuffer(GL_RENDERBUFFER, (GLuint)rb);
    gl4es_post_swap();
    namco_ios_after_swap();
    sync_main_fbo();
}

void *namco_ios_gl_get_proc_address(const char *name)
{
    return gl4es_GetProcAddress(name);
}

/* the rest of the routed calls: SDL's own, on its EAGL context */
int namco_ios_gl_make_current(SDL_Window *win, SDL_GLContext c) { return SDL_GL_MakeCurrent(win, c); }
void namco_ios_gl_delete_context(SDL_GLContext c) { SDL_GL_DeleteContext(c); }
void namco_ios_gl_get_drawable_size(SDL_Window *win, int *w, int *h) { SDL_GL_GetDrawableSize(win, w, h); }
SDL_Window *namco_ios_gl_get_current_window(void) { return SDL_GL_GetCurrentWindow(); }
int namco_ios_gl_set_swap_interval(int interval) { return SDL_GL_SetSwapInterval(interval); }
int namco_ios_gl_get_swap_interval(void) { return SDL_GL_GetSwapInterval(); }
