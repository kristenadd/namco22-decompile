/* ios_vision.m -- Apple Vision Pro (visionOS builds of packaging/ios/; docs/APPLE.md "Apple Vision Pro").
 *
 * The iOS app runs on visionOS as one window in the Shared Space. This adds what is particular to it:
 *   THE WINDOW'S SHAPE   4:3, or 16:9 while the game's widescreen is on (namco_vision_widescreen(), from the game's own
 *                        setting); resizing it by its corner keeps that shape. A change keeps the window's area.
 *   STEREO 3D            (the menu's 3D page: on / off and depth, kept here) the engine draws a right eye as well
 *                        (engine/eng_stereo.h); both are copied side by side into a Metal texture through MetalANGLE, and
 *                        vision_stereo.swift shows each eye its half on a RealityKit plane over the window.
 *   SPATIAL CONTROLLERS  (PlayStation VR2 Sense) the two hands are ONE game controller, "Spatial Controllers", with a standard
 *                        pad's layout: left stick / right stick, L2 / R2 the triggers, L1 / R1 the grips, Square X,
 *                        Triangle Y, Cross A, Circle B, the sticks pressed L3 / R3, Create Back, Options Start. SDL leaves
 *                        them alone (patch_sdl2.py), so nothing reads them twice.
 *   POINT AND SHOOT      in the light-gun games (the touch layouts gun, gun-esc, angler) a controller pointed at the window
 *                        is the gun: its trigger shoots where it points (the games' mouse gun), pointing away from the
 *                        window and shooting reloads, and its grip takes cover (the pedal is held otherwise, as on the touch
 *                        controls). A crosshair shows where it points.
 * Every frame (ios_mgl.m, at the swap) namco_vision_frame() updates the window's shape, the controllers and the crosshair. */
#define NAMCO_IOS_SHIM_IMPL
#import <UIKit/UIKit.h>
#import <GameController/GameController.h>
#import <Metal/Metal.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <EGL/eglext_angle.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#include <math.h>
#include <stdarg.h>
#include "ios_layer.h"

/* vision_stereo.swift */
void namco_vision_swift_present(void *view, void *texture, int w, int h, bool show, float aspect);
void namco_vision_swift_crosshairs(void *view, const float *values, int count);
int  namco_vision_swift_aim_poll(void *view, const void **controllers, float *values, int max);

/* the game: its widescreen setting (engine/eng_display.c, tc2/src/eng/eng_display.c, raverace/src/rr_host.c, src/ui_menu.c),
 * its menu, and whether it draws its 3D on the GPU (engine/eng_stereo.c is linked: System 23's software picture is not) */
int  namco_vision_widescreen(void);
bool eng_ui_is_open(void);
__attribute__((weak)) bool eng_stereo_linked(void) { return false; }   /* engine/eng_stereo.c's, where it is linked */

/* SDL's own (src/events/SDL_mouse_c.h): the light gun is SDL's mouse, as a tap on the touch screen is */
int SDL_SendMouseMotion(SDL_Window *window, Uint32 mouseID, int relative, int x, int y);
int SDL_SendMouseButton(SDL_Window *window, Uint32 mouseID, Uint8 state, Uint8 button);
void namco_vision_stereo_hide(void);

static UIView *sdl_view(SDL_Window *win)
{
    SDL_SysWMinfo info;
    SDL_VERSION(&info.version);
    if (!win || !SDL_GetWindowWMInfo(win, &info)) return nil;
    return info.info.uikit.window.rootViewController.view;
}

/* ---- the settings ---------------------------------------------------------------------------------------------------- */
static NSString *const kStereo = @"NamcoStereo3D", *const kDepth = @"NamcoStereoDepth";
bool namco_vision_stereo_on(void) { return [NSUserDefaults.standardUserDefaults boolForKey:kStereo]; }
void namco_vision_stereo_set(bool on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:kStereo]; }
int namco_vision_stereo_depth(void)
{
    id v = [NSUserDefaults.standardUserDefaults objectForKey:kDepth];
    return v ? (int)[v integerValue] : 50;
}
void namco_vision_stereo_set_depth(int v) { [NSUserDefaults.standardUserDefaults setInteger:v < 0 ? 0 : v > 100 ? 100 : v forKey:kDepth]; }
bool namco_vision_stereo_possible(void) { return eng_stereo_linked(); }

/* ---- the window's shape ------------------------------------------------------------------------------------------------ */
static void window_shape(SDL_Window *win)
{
    static float sent = -1;
    const float aspect = namco_vision_widescreen() ? 16.0f / 9.0f : 4.0f / 3.0f;
    UIView *v = sdl_view(win);
    UIWindowScene *scene = v.window.windowScene;
    if (!scene || aspect == sent) return;
    sent = aspect;
    /* keep the area the player chose and change only the shape; uniform resizing then keeps it as the corner is dragged */
    const CGSize now = v.window.bounds.size;
    const double area = fmax(now.width * now.height, 960.0 * 720.0);
    const double w = sqrt(area * aspect);
    UIWindowSceneGeometryPreferencesVision *prefs = [[UIWindowSceneGeometryPreferencesVision alloc] initWithSize:CGSizeMake(w, w / aspect)];
    prefs.resizingRestrictions = UIWindowSceneResizingRestrictionsUniform;
    [scene requestGeometryUpdateWithPreferences:prefs errorHandler:^(NSError *e) {
        fprintf(stderr, "[vision] the window kept its shape: %s\n", e.localizedDescription.UTF8String);
    }];
    fprintf(stderr, "[vision] window %s (%.0f x %.0f)\n", aspect > 1.5f ? "16:9" : "4:3", w, w / aspect);
}

/* ---- stereo: both eyes into one Metal texture, side by side ----------------------------------------------------------
 * The texture is MetalANGLE's too (an EGLImage of it, EGL_MTL_TEXTURE_MGL, is a framebuffer's colour), so the eyes are
 * copied into it with two framebuffer blits -- the GPU's own copy, no read back. These calls are MetalANGLE's own, below
 * gl4es: what they change (the framebuffer and texture bindings, the scissor) is put back as gl4es left it. */
static SDL_Window *g_win;
static id<MTLDevice> mtl_dev;
static id<MTLTexture> sbs_tex;
static GLuint sbs_gl, sbs_fbo;
static EGLImageKHR sbs_img;
static int sbs_w, sbs_h;
static bool stereo_shown;
static PFNEGLCREATEIMAGEKHRPROC p_create_image;
static PFNEGLDESTROYIMAGEKHRPROC p_destroy_image;
static PFNGLEGLIMAGETARGETTEXTURE2DOESPROC p_image_target;
static PFNGLBLITFRAMEBUFFERANGLEPROC p_blit;

bool namco_vision_stereo_wanted(void)
{
    /* off with the menu open (it is flat, and the 3D would cover it) */
    static int test = -1;                               /* NAMCO_STEREO_SHOW=right (tests, below): on, whatever else is shown */
    if (test < 0) test = getenv("NAMCO_STEREO_SHOW") != NULL;
    if (test) return !eng_ui_is_open();
    return namco_vision_stereo_on() && !eng_ui_is_open();
}
float namco_vision_stereo_sep(void) { return namco_vision_stereo_depth() / 100.0f * 0.07f; }  /* 100 %: 7 % of the picture's height */

static void sbs_free(void)
{
    if (sbs_fbo) glDeleteFramebuffers(1, &sbs_fbo);
    if (sbs_gl) glDeleteTextures(1, &sbs_gl);
    if (sbs_img && p_destroy_image) p_destroy_image(eglGetCurrentDisplay(), sbs_img);
    sbs_fbo = sbs_gl = 0; sbs_img = NULL; sbs_tex = nil; sbs_w = sbs_h = 0;
}

static bool sbs_ensure(int w, int h)
{
    if (sbs_tex && sbs_w == w && sbs_h == h) return true;
    sbs_free();
    if (!p_blit) {
        p_create_image  = (PFNEGLCREATEIMAGEKHRPROC)eglGetProcAddress("eglCreateImageKHR");
        p_destroy_image = (PFNEGLDESTROYIMAGEKHRPROC)eglGetProcAddress("eglDestroyImageKHR");
        p_image_target  = (PFNGLEGLIMAGETARGETTEXTURE2DOESPROC)eglGetProcAddress("glEGLImageTargetTexture2DOES");
        p_blit          = (PFNGLBLITFRAMEBUFFERANGLEPROC)eglGetProcAddress("glBlitFramebufferANGLE");
        if (!p_create_image || !p_image_target || !p_blit) { fprintf(stderr, "[vision] MetalANGLE lacks the calls stereo needs\n"); return false; }
    }
    if (!mtl_dev) mtl_dev = MTLCreateSystemDefaultDevice();
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:(NSUInteger)w
                                                                                height:(NSUInteger)h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView;
    d.storageMode = MTLStorageModePrivate;
    sbs_tex = [mtl_dev newTextureWithDescriptor:d];
    const EGLint none[] = { EGL_NONE };
    sbs_img = sbs_tex ? p_create_image(eglGetCurrentDisplay(), EGL_NO_CONTEXT, EGL_MTL_TEXTURE_MGL, (__bridge EGLClientBuffer)sbs_tex, none) : NULL;
    if (!sbs_img) { fprintf(stderr, "[vision] no EGL image of the stereo texture (0x%x)\n", eglGetError()); sbs_tex = nil; return false; }
    GLint tex0 = 0, fb0 = 0;
    glGetIntegerv(GL_TEXTURE_BINDING_2D, &tex0);
    glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fb0);
    glGenTextures(1, &sbs_gl);
    glBindTexture(GL_TEXTURE_2D, sbs_gl);
    p_image_target(GL_TEXTURE_2D, (GLeglImageOES)sbs_img);
    glGenFramebuffers(1, &sbs_fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, sbs_fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, sbs_gl, 0);
    const GLenum st = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)fb0);
    glBindTexture(GL_TEXTURE_2D, (GLuint)tex0);
    if (st != GL_FRAMEBUFFER_COMPLETE) { fprintf(stderr, "[vision] the stereo framebuffer is incomplete (0x%x)\n", st); sbs_free(); return false; }
    sbs_w = w; sbs_h = h;
    fprintf(stderr, "[vision] stereo picture %dx%d\n", w, h);
    return true;
}

void namco_vision_stereo_present(unsigned right_fbo, int w, int h)
{
    UIView *v = sdl_view(g_win);
    if (!v || !sbs_ensure(2 * w, h)) { namco_vision_stereo_hide(); return; }
    GLint left = 0;
    glGetIntegerv(GL_FRAMEBUFFER_BINDING, &left);       /* the left eye: where the game just drew its frame */
    const GLboolean sc = glIsEnabled(GL_SCISSOR_TEST);
    if (sc) glDisable(GL_SCISSOR_TEST);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER_ANGLE, sbs_fbo);
    glBindFramebuffer(GL_READ_FRAMEBUFFER_ANGLE, (GLuint)left);
    p_blit(0, 0, w, h, 0, 0, w, h, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER_ANGLE, right_fbo);
    p_blit(0, 0, w, h, w, 0, 2 * w, h, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)left);
    if (sc) glEnable(GL_SCISSOR_TEST);
    glFinish();                                         /* done on the GPU before RealityKit's copy reads it */
    static int dump = -1, frames;                       /* NAMCO_STEREO_DUMP=<frame>: both eyes of that stereo frame into the
                                                         * app's folder, stereo_left.ppm / stereo_right.ppm (tests) */
    if (dump < 0) { const char *e = getenv("NAMCO_STEREO_DUMP"); dump = e ? atoi(e) : 0; }
    if (dump && ++frames == dump) {
        unsigned char *px = malloc((size_t)w * h * 4);
        for (int eye = 0; eye < 2 && px; eye++) {
            glBindFramebuffer(GL_FRAMEBUFFER, eye ? right_fbo : (GLuint)left);
            glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, px);
            FILE *f = fopen(eye ? "stereo_right.ppm" : "stereo_left.ppm", "wb");
            if (f) {
                fprintf(f, "P6\n%d %d\n255\n", w, h);
                for (int y = h - 1; y >= 0; y--) for (int x = 0; x < w; x++) fwrite(px + ((size_t)y * w + x) * 4, 1, 3, f);
                fclose(f);
            }
        }
        glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)left);
        free(px);
        fprintf(stderr, "[vision] stereo frame %d written (stereo_left.ppm, stereo_right.ppm)\n", frames);
    }
    static int show_right = -1;                         /* NAMCO_STEREO_SHOW=right: the right eye on the flat window too (tests: the
                                                         * Simulator draws one view, the left eye) */
    if (show_right < 0) { const char *e = getenv("NAMCO_STEREO_SHOW"); show_right = e && !strcmp(e, "right"); }
    if (show_right) {
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER_ANGLE, (GLuint)left);
        glBindFramebuffer(GL_READ_FRAMEBUFFER_ANGLE, right_fbo);
        if (sc) glDisable(GL_SCISSOR_TEST);
        p_blit(0, 0, w, h, 0, 0, w, h, GL_COLOR_BUFFER_BIT, GL_NEAREST);
        glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)left);
        if (sc) glEnable(GL_SCISSOR_TEST);
    }
    namco_vision_swift_present((__bridge void *)v, (__bridge void *)sbs_tex, 2 * w, h, true, (float)w / (float)h);
    stereo_shown = true;
}

void namco_vision_stereo_hide(void)
{
    if (!stereo_shown) return;
    stereo_shown = false;
    UIView *v = sdl_view(g_win);
    if (v) namco_vision_swift_present((__bridge void *)v, NULL, 0, 0, false, 4.0f / 3.0f);
}

/* ---- spatial controllers ----------------------------------------------------------------------------------------------- */
/* They play through the game's touch layout (ios_touch.m namco_ios_touch_spatial): the same controls as on iOS, per game. */
static bool gun_layout;                                 /* the touch layout says: a light gun (or Angler King's rod) */
static bool gun_down, off_down;                         /* SDL's mouse: the left button, the "off the screen" button (X1) */
static int  aimed_hand = -1;                            /* which controller is the gun: 0 left, 1 right */
static bool spatial_was;                                /* controllers were seen last frame */

static bool spatial(GCController *c)
{
    if (@available(visionOS 26.0, *)) return [c.productCategory isEqualToString:GCProductCategorySpatialController];
    return false;
}
/* Read through the controller's physical input profile (what SDL and the Battle Pod port read), an element under the first
 * of its names it has: visionOS 26's one-hand names, else the gamepad's left / right ones. A PlayStation VR2 Sense
 * controller names its parts "Button A", "Button B", "Button Menu", "Grip", "Trigger", "Thumbstick" and "Thumbstick
 * Button" on both hands (seen on the headset): the left's A / B are Square / Triangle, its Menu is Create; the right's
 * A / B are Cross / Circle, its Menu is Options. */
static GCControllerButtonInput *button(GCController *c, NSArray<NSString *> *names)
{
    GCPhysicalInputProfile *p = c ? c.physicalInputProfile : nil;
    if (!p) return nil;
    for (NSString *n in names) { GCControllerButtonInput *b = p.buttons[n]; if (b) return b; }
    return nil;
}
static bool pressed(GCController *c, NSArray<NSString *> *names) { GCControllerButtonInput *b = button(c, names); return b && b.isPressed; }
static float value(GCController *c, NSArray<NSString *> *names)
{
    GCControllerButtonInput *b = button(c, names);
    if (!b) return 0.0f;
    return b.value > 0.0f ? b.value : b.isPressed ? 1.0f : 0.0f;
}
#define N_TRIGGER  (@[ GCInputTrigger, GCInputRightTrigger, GCInputLeftTrigger ])
#define N_GRIP     (@[ GCInputGripButton, GCInputRightShoulder, GCInputLeftShoulder ])
#define N_STICKBTN (@[ GCInputThumbstickButton, GCInputRightThumbstickButton, GCInputLeftThumbstickButton ])
#define N_MENU     (@[ GCInputButtonMenu, GCInputButtonOptions, GCInputButtonShare ])
static void stick(GCController *c, float *x, float *y)
{
    *x = *y = 0.0f;
    GCPhysicalInputProfile *p = c ? c.physicalInputProfile : nil;
    if (!p) return;
    GCControllerDirectionPad *d = p.dpads[GCInputThumbstick] ?: p.dpads[GCInputLeftThumbstick] ?: p.dpads[GCInputRightThumbstick];
    if (!d) for (NSString *n in p.dpads) { d = p.dpads[n]; break; }
    if (d) { *x = d.xAxis.value; *y = d.yAxis.value; }
}
/* a controller's hand: its name says ("... (L)" / "(R)"), else its buttons (X / Y on the left), else the right */
static int hand_of(GCController *c)
{
    NSString *name = (c.vendorName ?: @"").lowercaseString;
    if ([name containsString:@"(l)"] || [name containsString:@"left"]) return 0;
    if ([name containsString:@"(r)"] || [name containsString:@"right"]) return 1;
    GCPhysicalInputProfile *p = c.physicalInputProfile;
    if (p.buttons[GCInputButtonX] || p.buttons[GCInputButtonY]) return 0;
    return 1;
}
/* once per controller: what it calls its parts (the device console shows it) */
static void describe(GCController *c)
{
    static NSMutableSet *seen;
    if (!seen) seen = [NSMutableSet set];
    NSValue *k = [NSValue valueWithNonretainedObject:c];
    if ([seen containsObject:k]) return;
    [seen addObject:k];
    NSArray *b = c.physicalInputProfile.buttons.allKeys, *d = c.physicalInputProfile.dpads.allKeys;
    NSLog(@"[vision] spatial controller \"%@\": buttons %@  dpads %@", c.vendorName, [b componentsJoinedByString:@", "], [d componentsJoinedByString:@", "]);
}

static void mouse_button(SDL_Window *win, bool *state, bool on, Uint8 b)
{
    if (*state == on) return;
    *state = on;
    SDL_SendMouseButton(win, 0, on ? SDL_PRESSED : SDL_RELEASED, b);
}

static void spatial_frame(SDL_Window *win, UIView *view)
{
    GCController *hand[2] = { nil, nil };               /* left, right */
    int n = 0;
    for (GCController *c in GCController.controllers)
        if (spatial(c)) { n++; describe(c); int h = hand_of(c); if (!hand[h]) hand[h] = c; else hand[!h] = c; }
    if (!n) {
        if (spatial_was) {
            spatial_was = false;
            const namco_spatial_t none = { .present = false };
            namco_ios_touch_spatial(&none);
            mouse_button(win, &gun_down, false, SDL_BUTTON_LEFT); mouse_button(win, &off_down, false, SDL_BUTTON_X1);
        }
        if (aimed_hand >= 0) { aimed_hand = -1; namco_vision_swift_crosshairs((__bridge void *)view, (const float[6]){ 0 }, 0); }
        return;
    }
    spatial_was = true;

    /* where each controller points, and which hand it is (tracking runs once a controller is seen: the first time, a
     * permission prompt) -- every game, so the hands are known for the sticks too */
    bool tracked[2] = { false, false }, on[2] = { false, false };
    float ax[2] = { 0, 0 }, ay[2] = { 0, 0 };
    {
        const void *who[4] = { 0 }; float vals[16] = { 0 };
        const int k = namco_vision_swift_aim_poll((__bridge void *)view, who, vals, 4);
        for (int i = 0; i < k; i++) {
            GCController *c = (__bridge GCController *)who[i];
            int h = vals[i * 4] == 2.0f ? 1 : vals[i * 4] == 1.0f ? 0 : -1;
            if (h < 0) h = c == hand[0] ? 0 : 1;
            NSString *nm = (c.vendorName ?: @"").lowercaseString;
            if ([nm containsString:@"(l)"]) h = 0; else if ([nm containsString:@"(r)"]) h = 1;   /* its name is surest */
            if (hand[h] != c) { hand[!h] = hand[h]; hand[h] = c; }
            tracked[h] = vals[i * 4 + 1] != 0.0f;
            ax[h] = vals[i * 4 + 2]; ay[h] = vals[i * 4 + 3];
            on[h] = tracked[h] && ax[h] >= 0 && ax[h] <= 1 && ay[h] >= 0 && ay[h] <= 1;
        }
    }
    if (gun_layout) {
        /* the gun is the hand pointed at the window (the right one if both are); it stays the gun while it points away */
        if (on[1]) aimed_hand = 1; else if (on[0]) aimed_hand = 0;
        else if (aimed_hand >= 0 && !tracked[aimed_hand]) aimed_hand = tracked[1] ? 1 : tracked[0] ? 0 : -1;
        else if (aimed_hand < 0) aimed_hand = hand[1] ? 1 : 0;   /* not tracked yet: the right hand is the gun */
    }
    const int g = gun_layout ? aimed_hand : -1;         /* the gun's hand, or -1 */

    namco_spatial_t s = { .present = true };
    stick(hand[0], &s.lx, &s.ly); stick(hand[1], &s.rx, &s.ry);
    if (!hand[0] && hand[1]) { s.lx = s.rx; s.ly = s.ry; }   /* one controller: its stick is the left one too (the steering) */
    s.lt = g == 0 ? 0 : value(hand[0], N_TRIGGER);
    s.rt = g == 1 ? 0 : value(hand[1], N_TRIGGER);
    s.lgrip = g != 0 && pressed(hand[0], N_GRIP);
    s.rgrip = g != 1 && pressed(hand[1], N_GRIP);
    s.cover = gun_layout && (pressed(hand[0], N_GRIP) || pressed(hand[1], N_GRIP));   /* either grip: cover (a reload) */
    /* the face buttons by hand: the left's A / B are Square / Triangle (or X / Y where they are so named), the right's Cross / Circle */
    s.cross = pressed(hand[1], @[ GCInputButtonA ]);
    s.circle = pressed(hand[1], @[ GCInputButtonB ]);
    s.square = pressed(hand[0], @[ GCInputButtonX, GCInputButtonA ]);
    s.triangle = pressed(hand[0], @[ GCInputButtonY, GCInputButtonB ]);
    s.l3 = pressed(hand[0], N_STICKBTN);
    s.r3 = pressed(hand[1], N_STICKBTN);
    s.create = pressed(hand[0], N_MENU);                /* the left's Menu is Create */
    s.options = pressed(hand[1], N_MENU);               /* the right's Menu is Options */
    namco_ios_touch_spatial(&s);

    /* point and shoot: SDL's mouse follows the gun, its left button is the trigger; pointed away from the window, the
     * "off the screen" button (X1, the games' reload without moving the gun) is held */
    if (g >= 0) {
        int ww = 0, wh = 0; SDL_GetWindowSize(win, &ww, &wh);
        if (on[g]) SDL_SendMouseMotion(win, 0, 0, (int)lrintf(ax[g] * (ww - 1)), (int)lrintf(ay[g] * (wh - 1)));
        mouse_button(win, &off_down, tracked[g] && !on[g], SDL_BUTTON_X1);
        mouse_button(win, &gun_down, pressed(hand[g], N_TRIGGER), SDL_BUTTON_LEFT);
        if (on[g] && !eng_ui_is_open()) {
            const float mark[6] = { ax[g], ay[g], 0.035f, 1.0f, 0.1f, 0.1f };   /* red, as the games' own */
            namco_vision_swift_crosshairs((__bridge void *)view, mark, 1);
        } else namco_vision_swift_crosshairs((__bridge void *)view, (const float[6]){ 0 }, 0);
    }
}

/* ---- the game's window: no SDL_WINDOW_OPENGL (ios_prefix.h) ------------------------------------------------------------ */
SDL_Window *namco_vision_create_window(const char *title, int x, int y, int w, int h, unsigned flags)
{
    return SDL_CreateWindow(title, x, y, w, h, flags & ~(unsigned)SDL_WINDOW_OPENGL);
}

/* ---- the input checker: NAMCO_SPATIAL_CHECK=1 (or a file "spatial_check" in the app's Documents) asks for each
 *      PlayStation control in turn and logs what the system reports for it -- to the console and Documents/spatial_inputs.txt */
static const char *const check_prompts[] = {
    "LEFT controller: press SQUARE", "LEFT controller: press TRIANGLE", "LEFT controller: press CREATE",
    "LEFT controller: press L1 (grip)", "LEFT controller: pull L2 (trigger)", "LEFT controller: press L3 (click the stick)",
    "LEFT controller: push the stick LEFT", "LEFT controller: push the stick RIGHT", "LEFT controller: push the stick UP",
    "LEFT controller: push the stick DOWN",
    "RIGHT controller: press CROSS", "RIGHT controller: press CIRCLE", "RIGHT controller: press OPTIONS",
    "RIGHT controller: press R1 (grip)", "RIGHT controller: pull R2 (trigger)", "RIGHT controller: press R3 (click the stick)",
    "RIGHT controller: push the stick RIGHT", "RIGHT controller: push the stick UP",
    "Either controller: press the PS button (if nothing happens, wait)",
    "XBOX controller: push the LEFT stick RIGHT", "XBOX controller: pull the RIGHT trigger", "XBOX controller: pull the LEFT trigger",
};
enum { CHECK_N = sizeof check_prompts / sizeof *check_prompts };
static int check_step = -2;                             /* -2 not decided, -1 off, CHECK_N done */
static UILabel *check_label;
static FILE *check_log;
static double check_since;
static bool check_wait_release;

/* every control of every controller, as "name=value" strings, active ones only */
static NSDictionary<NSString *, NSString *> *check_active(NSDictionary<NSValue *, NSString *> *hands)
{
    NSMutableDictionary *a = [NSMutableDictionary dictionary];
    int i = 0;
    for (GCController *c in GCController.controllers) {
        NSString *who = [NSString stringWithFormat:@"#%d \"%@\" %@ %@", i++, c.vendorName ?: @"?", c.productCategory ?: @"?",
                         hands[[NSValue valueWithNonretainedObject:c]] ?: @"hand ?"];
        GCPhysicalInputProfile *pp = c.physicalInputProfile;
        for (NSString *bn in pp.buttons) {
            GCControllerButtonInput *b = pp.buttons[bn];
            if (b.isPressed || b.value > 0.5f)
                a[[NSString stringWithFormat:@"%@ button [%@]", who, bn]] = [NSString stringWithFormat:@"value %.2f", b.value];
        }
        for (NSString *dn in pp.dpads) {
            GCControllerDirectionPad *d = pp.dpads[dn]; const float x = d.xAxis.value, y = d.yAxis.value;
            if (fabsf(x) > 0.6f || fabsf(y) > 0.6f)
                a[[NSString stringWithFormat:@"%@ dpad [%@] %s", who, dn,
                   fabsf(x) > fabsf(y) ? (x < 0 ? "left" : "right") : (y > 0 ? "up" : "down")]] = [NSString stringWithFormat:@"x %.2f y %.2f", x, y];
        }
    }
    return a;
}
static void check_say(const char *fmt, ...)
{
    char line[1024]; va_list ap; va_start(ap, fmt); vsnprintf(line, sizeof line, fmt, ap); va_end(ap);
    fprintf(stderr, "[spatial-check] %s\n", line);
    if (check_log) { fprintf(check_log, "%s\n", line); fflush(check_log); }
}
static void check_frame(UIView *view)
{
    if (check_step == -2) {
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        const bool on = getenv("NAMCO_SPATIAL_CHECK") ||
                        [NSFileManager.defaultManager fileExistsAtPath:[docs stringByAppendingPathComponent:@"spatial_check"]];
        check_step = on ? 0 : -1;
        if (!on) return;
        check_log = fopen([docs stringByAppendingPathComponent:@"spatial_inputs.txt"].fileSystemRepresentation, "w");
        check_label = [[UILabel alloc] initWithFrame:view.bounds];
        check_label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        check_label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
        check_label.textColor = UIColor.whiteColor;
        check_label.font = [UIFont boldSystemFontOfSize:40];
        check_label.numberOfLines = 0;
        check_label.textAlignment = NSTextAlignmentCenter;
        [view addSubview:check_label];
        check_since = CACurrentMediaTime();
        check_say("spatial controller check: %d controls", CHECK_N);
        for (GCController *c in GCController.controllers) check_say("  controller \"%s\" %s", c.vendorName.UTF8String ?: "?", c.productCategory.UTF8String ?: "?");
    }
    if (check_step < 0 || check_step >= CHECK_N) return;
    [view bringSubviewToFront:check_label];

    /* the hands, as tracking tells them */
    NSMutableDictionary<NSValue *, NSString *> *hands = [NSMutableDictionary dictionary];
    {
        const void *who[4] = { 0 }; float vals[16] = { 0 };
        const int k = namco_vision_swift_aim_poll((__bridge void *)view, who, vals, 4);
        for (int i = 0; i < k; i++)
            hands[[NSValue valueWithNonretainedObject:(__bridge GCController *)who[i]]] =
                vals[i * 4] == 2.0f ? @"hand RIGHT" : vals[i * 4] == 1.0f ? @"hand LEFT" : @"hand unknown";
    }
    NSDictionary *act = check_active(hands);
    const double t = CACurrentMediaTime();
    if (check_wait_release) {                           /* let go of everything before the next */
        if (act.count == 0) { check_wait_release = false; check_since = t; }
        return;
    }
    int nctl = 0; for (GCController *c in GCController.controllers) { (void)c; nctl++; }
    check_label.text = [NSString stringWithFormat:@"Controller check  %d / %d\n\n%s\n\n(%d controllers seen; skips after 15 s)",
                        check_step + 1, CHECK_N, check_prompts[check_step], nctl];
    if (act.count) {
        check_say("%s:", check_prompts[check_step]);
        for (NSString *k in act) check_say("    %s  (%s)", k.UTF8String, [act[k] UTF8String]);
        check_step++; check_wait_release = true;
    } else if (t - check_since > 15) {
        check_say("%s: NOTHING reported (skipped)", check_prompts[check_step]);
        check_step++; check_since = t;
    }
    if (check_step >= CHECK_N) {
        check_say("done");
        if (check_log) { fclose(check_log); check_log = NULL; }
        check_label.text = @"Controller check done -- thank you!\nThe game goes on in a moment.";
        UILabel *l = check_label; check_label = nil;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [l removeFromSuperview]; });
    }
}

/* ---- every frame --------------------------------------------------------------------------------------------------- */
void namco_vision_frame(SDL_Window *win)
{
    static bool once;
    if (!once) {
        once = true;
        NSString *t = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NamcoTouchLayout"] ?: @"";
        gun_layout = [t isEqualToString:@"gun"] || [t isEqualToString:@"gun-esc"] || [t isEqualToString:@"angler"];
    }
    if (win != g_win) g_win = win;                      /* the game restarted in place: a new window */
    UIView *view = sdl_view(win);
    if (!view) return;
    /* the game reads its controllers itself (GameController, and SDL's MFi joysticks): without this interaction visionOS turns
     * a controller's buttons into pinches at whatever is looked at, so they reach the game only now and then (seen on the
     * headset: presses lost, sticks and triggers dead). As SDL 3 does (Keisho's SDL_uikitvideo.m). */
    static __weak UIView *gc_view;
    if (view != gc_view) {
        gc_view = view;
        GCEventInteraction *gi = [[GCEventInteraction alloc] init];
        gi.handledEventTypes = GCUIEventTypeGamepad;
        [view addInteraction:gi];
        fprintf(stderr, "[vision] game controllers: delivered to the game (GCEventInteraction)\n");
    }
    window_shape(win);
    spatial_frame(win, view);
    check_frame(view);
}

/* a restart in place (ios_main.m) shuts SDL down: the pad goes with it */
void namco_vision_shutdown(void)
{
    spatial_was = false;
    gun_down = off_down = false;
    aimed_hand = -1;
    stereo_shown = false;
}
