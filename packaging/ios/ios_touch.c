/* ios_touch.c -- on-screen touch controls for the iOS builds (packaging/ios/).
 *
 * The controls ARE a game controller: an SDL virtual gamepad ("Touch Controls") that the games find like any other pad,
 * so every game's existing pad bindings (left stick, A/B/X/Y, shoulders, Back = coin, Start, R3 = menu) work unchanged
 * and a real controller (MFi, Xbox, PlayStation: SDL's GameController support) can be used beside or instead of it.
 * Once a real controller is used the overlay is hidden; touching the screen brings it back.
 *
 * Layouts (Info.plist NamcoTouchLayout, set per game by packaging/ios/CMakeLists.txt):
 *   pad  a stick on the left, A B X Y and two shoulder buttons on the right, COIN / START / MENU along the top
 *   gun  COIN / START / MENU only: the rest of the screen is the gun (a tap is a mouse click where it lands)
 * Touches that land on a control are kept from the game's mouse (SDL turns touches into mouse events too).
 * Drawn with plain OpenGL 1.x through gl4es, after the game's frame and before SDL presents it (ios_glue.c). */
#define NAMCO_IOS_SHIM_IMPL
#include <SDL2/SDL.h>
#include <GL/gl.h>                    /* include/apple/GL/gl.h: gl4es */
#include <math.h>
#include <string.h>
#include "ios_layer.h"

enum { C_STICK, C_A, C_B, C_X, C_Y, C_LB, C_RB, C_COIN, C_START, C_MENU, C_N };
typedef struct { float x, y, r; int round; int button; const char *label; float cr, cg, cb; } control_t;
/* x: fraction of the width, y and r: fractions of the height (the view is landscape) */
static control_t ctl[C_N] = {
    [C_STICK] = { 0.15f, 0.70f, 0.20f, 1, -1, "", 1, 1, 1 },
    [C_A]     = { 0.86f, 0.82f, 0.075f, 1, SDL_CONTROLLER_BUTTON_A, "A", 0.30f, 0.85f, 0.35f },
    [C_B]     = { 0.94f, 0.66f, 0.075f, 1, SDL_CONTROLLER_BUTTON_B, "B", 0.95f, 0.35f, 0.30f },
    [C_X]     = { 0.78f, 0.66f, 0.075f, 1, SDL_CONTROLLER_BUTTON_X, "X", 0.30f, 0.55f, 0.95f },
    [C_Y]     = { 0.86f, 0.50f, 0.075f, 1, SDL_CONTROLLER_BUTTON_Y, "Y", 0.95f, 0.85f, 0.30f },
    [C_LB]    = { 0.76f, 0.30f, 0.060f, 0, SDL_CONTROLLER_BUTTON_LEFTSHOULDER, "L", 0.8f, 0.8f, 0.8f },
    [C_RB]    = { 0.93f, 0.30f, 0.060f, 0, SDL_CONTROLLER_BUTTON_RIGHTSHOULDER, "R", 0.8f, 0.8f, 0.8f },
    [C_COIN]  = { 0.36f, 0.08f, 0.055f, 0, SDL_CONTROLLER_BUTTON_BACK, "COIN", 0.95f, 0.75f, 0.30f },
    [C_START] = { 0.50f, 0.08f, 0.055f, 0, SDL_CONTROLLER_BUTTON_START, "START", 0.95f, 0.75f, 0.30f },
    [C_MENU]  = { 0.64f, 0.08f, 0.055f, 0, SDL_CONTROLLER_BUTTON_RIGHTSTICK, "MENU", 0.8f, 0.8f, 0.8f },
};
static int gun_layout;
static SDL_Joystick *vjs;
static int down[C_N];
static float stick_x, stick_y;                 /* -1..1 */
static int hidden;                             /* a real controller is in use */
#define MAX_FINGERS 10
static struct { SDL_FingerID id; int c; int used; } fingers[MAX_FINGERS];

static int enabled(int c)
{
    if (!gun_layout) return 1;
    return c == C_COIN || c == C_START || c == C_MENU;
}

/* a point (normalised window coordinates) to a control, or -1 */
static int hit(float nx, float ny, float aspect)
{
    int best = -1; float bd = 1e9f;
    for (int c = 0; c < C_N; c++) {
        if (!enabled(c)) continue;
        const float dx = (nx - ctl[c].x) * aspect, dy = ny - ctl[c].y;
        const float reach = ctl[c].r * (c == C_STICK ? 1.25f : 1.35f) * (ctl[c].round ? 1.0f : 1.6f);
        const float d = ctl[c].round ? sqrtf(dx * dx + dy * dy) : fmaxf(fabsf(dx) / 1.6f, fabsf(dy));
        if (d <= reach && d < bd) { bd = d; best = c; }
    }
    return best;
}

static void push_state(void)
{
    if (!vjs) return;
    for (int c = 0; c < C_N; c++)
        if (ctl[c].button >= 0) SDL_JoystickSetVirtualButton(vjs, ctl[c].button, down[c] ? SDL_PRESSED : SDL_RELEASED);
    SDL_JoystickSetVirtualAxis(vjs, SDL_CONTROLLER_AXIS_LEFTX, (Sint16)(stick_x * 32767));
    SDL_JoystickSetVirtualAxis(vjs, SDL_CONTROLLER_AXIS_LEFTY, (Sint16)(stick_y * 32767));
}

static float aspect_of(void)
{
    SDL_Window *w = namco_ios_gl_get_current_window(); int ww = 4, wh = 3;
    if (w) SDL_GetWindowSize(w, &ww, &wh);
    return wh > 0 ? (float)ww / (float)wh : 4.0f / 3.0f;
}

static void finger(const SDL_TouchFingerEvent *f, int type)
{
    const float aspect = aspect_of();
    int slot = -1;
    for (int i = 0; i < MAX_FINGERS; i++) if (fingers[i].used && fingers[i].id == f->fingerId) slot = i;
    if (type == SDL_FINGERDOWN) {
        hidden = 0;
        if (slot < 0) for (int i = 0; i < MAX_FINGERS; i++) if (!fingers[i].used) { slot = i; break; }
        if (slot < 0) return;
        fingers[slot].used = 1; fingers[slot].id = f->fingerId; fingers[slot].c = hit(f->x, f->y, aspect);
    }
    if (slot < 0) return;
    int c = fingers[slot].c;
    if (type == SDL_FINGERMOTION && c >= 0 && c != C_STICK) {      /* slide across the face buttons */
        const int n = hit(f->x, f->y, aspect);
        if (n >= 0 && n != C_STICK && n != c) { down[c] = 0; fingers[slot].c = c = n; }
    }
    if (type == SDL_FINGERUP) {
        if (c >= 0) down[c] = 0;
        if (c == C_STICK) stick_x = stick_y = 0;
        fingers[slot].used = 0;
    } else if (c >= 0) {
        down[c] = 1;
        if (c == C_STICK) {
            float dx = (f->x - ctl[c].x) * aspect / ctl[c].r, dy = (f->y - ctl[c].y) / ctl[c].r;
            const float m = sqrtf(dx * dx + dy * dy);
            if (m > 1) { dx /= m; dy /= m; }
            stick_x = dx; stick_y = dy;
        }
    }
    push_state();
}

static int SDLCALL filter(void *ud, SDL_Event *e)
{
    (void)ud;
    switch (e->type) {
    case SDL_FINGERDOWN: case SDL_FINGERMOTION: case SDL_FINGERUP:
        finger(&e->tfinger, e->type);
        return 1;
    case SDL_MOUSEBUTTONDOWN: case SDL_MOUSEBUTTONUP:          /* a touch on a control is not also a click/shot */
        if (e->button.which == SDL_TOUCH_MOUSEID && !hidden) {
            SDL_Window *w = SDL_GetWindowFromID(e->button.windowID); int ww, wh;
            if (!w) return 1;
            SDL_GetWindowSize(w, &ww, &wh);
            if (ww > 0 && wh > 0 && hit((float)e->button.x / ww, (float)e->button.y / wh, (float)ww / wh) >= 0) return 0;
        }
        return 1;
    case SDL_CONTROLLERBUTTONDOWN:                          /* a real controller in use: get the overlay out of the way */
        if (vjs && e->cbutton.which != SDL_JoystickInstanceID(vjs)) hidden = 1;
        return 1;
    case SDL_CONTROLLERAXISMOTION:
        if (vjs && e->caxis.which != SDL_JoystickInstanceID(vjs) && (e->caxis.value > 20000 || e->caxis.value < -20000)) hidden = 1;
        return 1;
    default:
        return 1;
    }
}

void namco_ios_touch_init(const char *layout)
{
    gun_layout = layout && !strcmp(layout, "gun");
}

void namco_ios_touch_attach(SDL_Window *win)
{
    (void)win;
    if (vjs) return;
    if (!SDL_WasInit(SDL_INIT_JOYSTICK)) SDL_InitSubSystem(SDL_INIT_JOYSTICK | SDL_INIT_GAMECONTROLLER);
    SDL_VirtualJoystickDesc d;
    SDL_zero(d);
    d.version = SDL_VIRTUAL_JOYSTICK_DESC_VERSION;
    d.type = SDL_JOYSTICK_TYPE_GAMECONTROLLER;
    d.naxes = SDL_CONTROLLER_AXIS_MAX;
    d.nbuttons = SDL_CONTROLLER_BUTTON_MAX;
    d.name = "Touch Controls";
    const int idx = SDL_JoystickAttachVirtualEx(&d);
    if (idx < 0 || !(vjs = SDL_JoystickOpen(idx))) { SDL_Log("touch controls: %s", SDL_GetError()); return; }
    SDL_SetEventFilter(filter, NULL);
    SDL_Log("touch controls: virtual pad %d (%s layout), game controller: %s", idx, gun_layout ? "gun" : "pad",
            SDL_IsGameController(idx) ? "yes" : "no");
}

/* ---- drawing ------------------------------------------------------------------------------------------------ */

/* a 5x7 font for the labels (only the letters they use) */
static const struct { char c; unsigned char rows[7]; } font[] = {
    { 'A', { 0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11 } }, { 'B', { 0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E } },
    { 'C', { 0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E } }, { 'E', { 0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F } },
    { 'I', { 0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E } }, { 'L', { 0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F } },
    { 'M', { 0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11 } }, { 'N', { 0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11 } },
    { 'O', { 0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E } }, { 'R', { 0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11 } },
    { 'S', { 0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E } }, { 'T', { 0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04 } },
    { 'U', { 0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E } }, { 'X', { 0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11 } },
    { 'Y', { 0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04 } },
};

static void text(const char *s, float cx, float cy, float px)
{
    const int n = (int)strlen(s);
    float x = cx - (n * 6 - 1) * px / 2, y = cy - 3.5f * px;
    glBegin(GL_QUADS);
    for (; *s; s++, x += 6 * px)
        for (unsigned g = 0; g < sizeof font / sizeof font[0]; g++) {
            if (font[g].c != *s) continue;
            for (int r = 0; r < 7; r++)
                for (int b = 0; b < 5; b++)
                    if (font[g].rows[r] & (0x10 >> b)) {
                        const float qx = x + b * px, qy = y + r * px;
                        glVertex2f(qx, qy); glVertex2f(qx + px, qy); glVertex2f(qx + px, qy + px); glVertex2f(qx, qy + px);
                    }
        }
    glEnd();
}

static void disc(float x, float y, float r, int filled)
{
    glBegin(filled ? GL_TRIANGLE_FAN : GL_LINE_LOOP);
    if (filled) glVertex2f(x, y);
    for (int i = 0; i <= 40; i++) { const float a = (float)i * 6.2831853f / 40; glVertex2f(x + r * cosf(a), y + r * sinf(a)); }
    glEnd();
}

static void rect(float x, float y, float hw, float hh, int filled)
{
    glBegin(filled ? GL_QUADS : GL_LINE_LOOP);
    glVertex2f(x - hw, y - hh); glVertex2f(x + hw, y - hh); glVertex2f(x + hw, y + hh); glVertex2f(x - hw, y + hh);
    glEnd();
}

void namco_ios_touch_draw(SDL_Window *win)
{
    if (!vjs || hidden) return;
    int dw = 0, dh = 0;
    namco_ios_gl_get_drawable_size(win, &dw, &dh);
    if (dw <= 0 || dh <= 0) return;
    GLint prog = 0, fbo = 0, active = 0;
    glGetIntegerv(GL_CURRENT_PROGRAM, &prog);
    glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fbo);
    glGetIntegerv(GL_ACTIVE_TEXTURE, &active);
    if (prog) glUseProgram(0);
    if (fbo) glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glPushAttrib(GL_ALL_ATTRIB_BITS);
    glMatrixMode(GL_PROJECTION); glPushMatrix(); glLoadIdentity(); glOrtho(0, dw, dh, 0, -1, 1);
    glMatrixMode(GL_MODELVIEW); glPushMatrix(); glLoadIdentity();
    glViewport(0, 0, dw, dh);
    glDisable(GL_SCISSOR_TEST); glDisable(GL_DEPTH_TEST); glDisable(GL_ALPHA_TEST); glDisable(GL_FOG);
    glDisable(GL_CULL_FACE); glDisable(GL_LIGHTING); glDisable(GL_STENCIL_TEST);
    glActiveTexture(GL_TEXTURE1); glDisable(GL_TEXTURE_2D);
    glActiveTexture(GL_TEXTURE0); glDisable(GL_TEXTURE_2D);
    glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    glEnable(GL_BLEND); glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    glLineWidth(2.0f);

    const float H = (float)dh, W = (float)dw, px = H * 0.0065f;
    for (int c = 0; c < C_N; c++) {
        if (!enabled(c)) continue;
        const float x = ctl[c].x * W, y = ctl[c].y * H, r = ctl[c].r * H;
        const float a = down[c] ? 0.55f : 0.28f;
        if (c == C_STICK) {
            glColor4f(1, 1, 1, 0.16f); disc(x, y, r, 1);
            glColor4f(1, 1, 1, 0.45f); disc(x, y, r, 0);
            glColor4f(1, 1, 1, down[c] ? 0.65f : 0.40f); disc(x + stick_x * r * 0.7f, y + stick_y * r * 0.7f, r * 0.38f, 1);
            continue;
        }
        if (ctl[c].round) {
            glColor4f(ctl[c].cr, ctl[c].cg, ctl[c].cb, a); disc(x, y, r, 1);
            glColor4f(1, 1, 1, 0.55f); disc(x, y, r, 0);
        } else {
            glColor4f(ctl[c].cr, ctl[c].cg, ctl[c].cb, a); rect(x, y, r * 1.6f, r, 1);
            glColor4f(1, 1, 1, 0.55f); rect(x, y, r * 1.6f, r, 0);
        }
        glColor4f(1, 1, 1, 0.9f);
        text(ctl[c].label, x, y, ctl[c].round ? px * 1.5f : px);
    }

    glMatrixMode(GL_MODELVIEW); glPopMatrix();
    glMatrixMode(GL_PROJECTION); glPopMatrix();
    glPopAttrib();
    glActiveTexture((GLenum)active);
    if (fbo) glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)fbo);
    if (prog) glUseProgram((GLuint)prog);
}
