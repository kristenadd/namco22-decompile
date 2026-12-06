/* eng_stereo.c -- stereo 3D for Apple Vision Pro: the right eye's framebuffer and depth shift (eng_stereo.h). Built
 * everywhere; it holds code only for NAMCO2X_VISION builds. */
#include "eng_stereo.h"
#ifdef NAMCO2X_VISION
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "eng_gl.h"

#ifndef GL_FRAMEBUFFER
#define GL_FRAMEBUFFER          0x8D40
#define GL_RENDERBUFFER         0x8D41
#define GL_COLOR_ATTACHMENT0    0x8CE0
#define GL_DEPTH_ATTACHMENT     0x8D00
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_FRAMEBUFFER_BINDING  0x8CA6
#endif
#ifndef GL_DEPTH_COMPONENT24
#define GL_DEPTH_COMPONENT24    0x81A6
#endif

int g_eng_stereo_eye;
bool eng_stereo_linked(void) { return true; }       /* packaging/ios/ios_vision.m: this game can draw a right eye */

typedef void   (APIENTRY *pfn_gen)(GLsizei, GLuint *);
typedef void   (APIENTRY *pfn_del)(GLsizei, const GLuint *);
typedef void   (APIENTRY *pfn_bind)(GLenum, GLuint);
typedef void   (APIENTRY *pfn_rbstore)(GLenum, GLenum, GLsizei, GLsizei);
typedef void   (APIENTRY *pfn_fbrb)(GLenum, GLenum, GLenum, GLuint);
typedef GLenum (APIENTRY *pfn_status)(GLenum);
static pfn_gen gen_fb, gen_rb;
static pfn_del del_fb, del_rb;
static pfn_bind bind_fb, bind_rb;
static pfn_rbstore rb_storage;
static pfn_fbrb fb_rb;
static pfn_status fb_status;
static int loaded;                                  /* 0 not tried, 1 usable, -1 unavailable */
static GLuint fbo, rb_color, rb_depth;
static int fb_w, fb_h;
static GLint prev_fbo;
static bool drawn;                                  /* a right eye was drawn this frame */
static bool collecting;                             /* stereo is on: note the polygons' depths */

static int load(void)
{
    if (loaded) return loaded > 0;
    gen_fb     = (pfn_gen)SDL_GL_GetProcAddress("glGenFramebuffers");
    del_fb     = (pfn_del)SDL_GL_GetProcAddress("glDeleteFramebuffers");
    bind_fb    = (pfn_bind)SDL_GL_GetProcAddress("glBindFramebuffer");
    gen_rb     = (pfn_gen)SDL_GL_GetProcAddress("glGenRenderbuffers");
    del_rb     = (pfn_del)SDL_GL_GetProcAddress("glDeleteRenderbuffers");
    bind_rb    = (pfn_bind)SDL_GL_GetProcAddress("glBindRenderbuffer");
    rb_storage = (pfn_rbstore)SDL_GL_GetProcAddress("glRenderbufferStorage");
    fb_rb      = (pfn_fbrb)SDL_GL_GetProcAddress("glFramebufferRenderbuffer");
    fb_status  = (pfn_status)SDL_GL_GetProcAddress("glCheckFramebufferStatus");
    loaded = gen_fb && del_fb && bind_fb && gen_rb && del_rb && bind_rb && rb_storage && fb_rb && fb_status ? 1 : -1;
    if (loaded < 0) fprintf(stderr, "[STEREO] no framebuffer objects: no stereo\n");
    return loaded > 0;
}

static bool ensure(int w, int h)
{
    if (fbo && fb_w == w && fb_h == h) return true;
    if (fbo) { del_fb(1, &fbo); del_rb(1, &rb_color); del_rb(1, &rb_depth); fbo = rb_color = rb_depth = 0; }
    gen_fb(1, &fbo); gen_rb(1, &rb_color); gen_rb(1, &rb_depth);
    bind_rb(GL_RENDERBUFFER, rb_color);
    rb_storage(GL_RENDERBUFFER, GL_RGBA8, w, h);
    bind_rb(GL_RENDERBUFFER, rb_depth);
    rb_storage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT24, w, h);
    bind_rb(GL_RENDERBUFFER, 0);
    bind_fb(GL_FRAMEBUFFER, fbo);
    fb_rb(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, rb_color);
    fb_rb(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, rb_depth);
    const GLenum st = fb_status(GL_FRAMEBUFFER);
    bind_fb(GL_FRAMEBUFFER, (GLuint)prev_fbo);
    if (st != GL_FRAMEBUFFER_COMPLETE) {
        fprintf(stderr, "[STEREO] %dx%d right-eye target incomplete (0x%x): no stereo\n", w, h, st);
        del_fb(1, &fbo); del_rb(1, &rb_color); del_rb(1, &rb_depth); fbo = rb_color = rb_depth = 0;
        return false;
    }
    fb_w = w; fb_h = h;
    fprintf(stderr, "[STEREO] right eye %dx%d\n", w, h);
    return true;
}

/* ---- the depth ------------------------------------------------------------------------------------------------------
 * A histogram of log2 of each polygon's nearest depth, over the left eye's pass; the near distance is where the nearest 3 %
 * of polygons end, followed slowly so the scene does not breathe as things pass close by. */
#define NBIN 128                                    /* 1/4-octave bins over 0..2^32 */
static uint32_t hist[NBIN], hist_n;
static float near_z = 0.0f;                         /* 0: not measured yet */

void eng_stereo_note_z(int32_t z)
{
    if (!collecting || z <= 0) return;
    int b = (int)(log2f((float)z) * 4.0f);
    hist[b < 0 ? 0 : b >= NBIN ? NBIN - 1 : b]++;
    hist_n++;
}

static void near_update(void)
{
    if (hist_n >= 16) {
        const uint32_t want = hist_n * 3 / 100 + 1;
        uint32_t acc = 0; int b = 0;
        for (; b < NBIN - 1; b++) if ((acc += hist[b]) >= want) break;
        const float z = exp2f((b + 1) / 4.0f);
        near_z = near_z <= 0.0f ? z : near_z + (z - near_z) * (z < near_z ? 0.15f : 0.03f);   /* closer: sooner */
    }
    memset(hist, 0, sizeof hist); hist_n = 0;
}

float eng_stereo_dx(int32_t z)
{
    if (!g_eng_stereo_eye || z <= 0 || near_z <= 0.0f) return 0.0f;
    const float f = 1.0f - near_z / (float)z;
    return f <= 0.0f ? 0.0f : f * namco_vision_stereo_sep() * 480.0f;
}

/* ---- the frame ------------------------------------------------------------------------------------------------------ */
bool eng_stereo_right_begin(SDL_Window *win, int res_w, int res_h, int *w, int *h)
{
    drawn = false;
    collecting = namco_vision_stereo_wanted();
    if (!collecting || !load()) return false;
    int dw, dh;
    SDL_GL_GetDrawableSize(win, &dw, &dh);
    if (res_w > 0 && res_h > 0) { dw = res_w; dh = res_h; }    /* as rt_begin: the render size, else the window's */
    if (dw < 16 || dh < 16) return false;
    glGetIntegerv(GL_FRAMEBUFFER_BINDING, &prev_fbo);
    if (!ensure(dw, dh)) return false;
    bind_fb(GL_FRAMEBUFFER, fbo);
    g_eng_stereo_eye = 1;
    *w = dw; *h = dh;
    return true;
}

void eng_stereo_right_end(void)
{
    g_eng_stereo_eye = 0;
    drawn = true;
    bind_fb(GL_FRAMEBUFFER, (GLuint)prev_fbo);
}

void eng_stereo_submit(int w, int h)
{
    if (collecting) near_update();
    if (drawn && w == fb_w && h == fb_h) {
        glFlush();                                  /* gl4es: out with what it holds, before the platform copies the eyes */
        namco_vision_stereo_present(fbo, w, h);
    } else namco_vision_stereo_hide();
    drawn = false;
}
#endif
