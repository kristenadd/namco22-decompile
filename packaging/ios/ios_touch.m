/* ios_touch.m -- on-screen touch controls for the iOS builds (packaging/ios/), one layout per game.
 *
 * The controls ARE a game controller: an SDL virtual gamepad ("Touch Controls") that the games find like any other pad, so
 * every game's own pad bindings work unchanged and a real controller (MFi, Xbox, PlayStation) can be used instead: once one
 * is used the overlay hides, and touching the screen brings it back. They are a UIKit view over SDL's (not drawn into the
 * game's frame), so they stay sharp, press with a haptic tap, and touches that miss them reach the game as SDL touches and
 * mouse clicks (the light guns' shots, the menus).
 *
 * Three families, chosen per game by Info.plist NamcoTouchLayout (packaging/ios/build-ios.sh's touch column):
 *   driving  (rr, dirtdash, motocross) -- the Daytona USA 3 port's race controls: a steering zone on the left (steer by
 *            the thumb's distance from the middle of the two arrows), a tall GAS pedal and a square BRAKE on the right with
 *            SHIFT up / down above them, VIEW at bottom left; slide a thumb between gas and brake. They fade while racing.
 *   stick    (aircombat, tokyowars, twinstick, twinstick-cc, propcycle, trackball) -- the Star Wars Battle Pod port's: a
 *            floating stick (it centres where the left thumb lands and follows it past its edge), a big primary button,
 *            a second one beside it and two pills above, all labelled for the game; slide between them without lifting.
 *   gun      (gun, gun-esc, angler) -- point and shoot: a tap anywhere is the gun (SDL's touch-as-mouse), the foot pedal
 *            is held for you (out of cover) and a big COVER button takes cover and reloads while held. Angler King: the
 *            rod is aimed and cast the same way, with REEL and the two select buttons.
 * COIN, START, VIEW and MENU (as the game has them) are pills along the top. */
#define NAMCO_IOS_SHIM_IMPL
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>
#include <math.h>
#include <string.h>
#include "ios_layer.h"

/* ---- what a control does ------------------------------------------------------------------------------------------- */
enum { O_NONE, O_BTN, O_AXIS, O_KEY_ESC, O_COVER, O_SERVICE };   /* O_SERVICE: the cabinet's Service button (Test mode only) */               /* O_AXIS: a trigger axis held full */
typedef struct { int kind, code; } out_t;
#define BTN(b) ((out_t){ O_BTN, SDL_CONTROLLER_BUTTON_##b })
#define TRIG(t) ((out_t){ O_AXIS, SDL_CONTROLLER_AXIS_TRIGGER##t })
#define ESC ((out_t){ O_KEY_ESC, 0 })
#define COVER ((out_t){ O_COVER, 0 })
#define NOTHING ((out_t){ O_NONE, 0 })
#define SERVICE ((out_t){ O_SERVICE, 0 })

enum { FAM_DRIVE, FAM_STICK, FAM_GUN };
enum { S_LEFT, S_TANK, S_TWIN };                                   /* how the floating stick reaches the game */
/* the Daytona art */
enum { ART_NONE, ART_STEER_L, ART_STEER_R, ART_GAS, ART_BRAKE, ART_VIEW, ART_SHIFT_UP, ART_SHIFT_DOWN, ART_START };

typedef struct {
    const char *name;
    int family, stick;
    /* driving: what the game's host does to a pad's stick, which the touch steering undoes so the game gets exactly the steering
     * asked for -- its deadzone (of full deflection; the travel past it is rescaled to 0..1) and its default response curve */
    float steer_dz, steer_curve;
    /* driving */
    out_t gas, brake, shift_up, shift_down, view, start;
    /* stick: the big button, the one beside it, the pills above them (top, bottom) */
    const char *l_primary, *l_second, *l_pill1, *l_pill2;
    out_t primary, second, pill1, pill2;
    /* gun: the big button, the pills above it */
    const char *l_big; out_t big;
    /* the top row */
    out_t coin, top_start, top_view, menu;
    const char *l_top_start;
} layout_t;

static const layout_t layouts[] = {
    /* Rave Racer, Ace Driver, Ace Driver: Victory Lap, Ridge Racer, Ridge Racer 2 (raverace/src/rr_input.c): Start is the menu, there is no cabinet start */
    { .name = "rr", .family = FAM_DRIVE, .steer_dz = 8000 / 32767.f, .steer_curve = 1.0f,   /* rr_input.c g_pad_deadzone, stick steering Linear */ .gas = TRIG(RIGHT), .brake = TRIG(LEFT), .shift_up = BTN(RIGHTSHOULDER),
      .shift_down = BTN(LEFTSHOULDER), .view = BTN(Y), .coin = BTN(BACK), .menu = BTN(START) },
    /* Dirt Dash (dirtdash/src/dd_game.c): A is view / select */
    { .name = "dirtdash", .family = FAM_DRIVE, .steer_dz = 4000 / 32767.f, .steer_curve = 1.5f,   /* engine/ss22_input.c PAD_DEADZONE, stick steering Medium */ .gas = TRIG(RIGHT), .brake = TRIG(LEFT), .shift_up = BTN(RIGHTSHOULDER),
      .shift_down = BTN(LEFTSHOULDER), .view = BTN(A), .coin = BTN(BACK), .menu = BTN(RIGHTSTICK) },
    /* Motocross Go! (tc2/src/tc2_input.c mx_actions): throttle A, brake B (the triggers lean); System 23's menu is Esc */
    { .name = "motocross", .family = FAM_DRIVE, .steer_dz = 4000 / 32767.f, .steer_curve = 1.5f,   /* tc2/src/eng/ss22_input.c PAD_DEADZONE, stick steering Medium */ .gas = BTN(A), .brake = BTN(B), .view = BTN(Y), .start = BTN(START),
      .coin = BTN(BACK), .menu = ESC },
    /* Air Combat 22 (airco22/src/ac_game.c): roll / pitch on the stick, the throttle on the triggers (up / down) */
    { .name = "aircombat", .family = FAM_STICK, .stick = S_LEFT, .l_primary = "GUN", .primary = BTN(A),
      .l_second = "MISSILE", .second = BTN(B), .l_pill1 = "FASTER", .pill1 = TRIG(RIGHT), .l_pill2 = "SLOWER", .pill2 = TRIG(LEFT),
      .coin = BTN(BACK), .top_start = BTN(START), .l_top_start = "START / VIEW", .menu = BTN(RIGHTSTICK) },
    /* Tokyo Wars (tokyowar/src/tw_game.c): the wheel and the two pedals on the stick, the handles' two triggers */
    { .name = "tokyowars", .family = FAM_STICK, .stick = S_TANK, .l_primary = "FIRE R", .primary = BTN(B),
      .l_second = "FIRE L", .second = BTN(X), .coin = BTN(BACK), .top_start = BTN(START), .l_top_start = "START / VIEW",
      .menu = BTN(RIGHTSTICK) },
    /* Cyber Sled (cybsled/src/host/s21_input.c): the two levers from one stick (forward, and turn by pushing them apart) */
    { .name = "twinstick", .family = FAM_STICK, .stick = S_TWIN, .l_primary = "GUN", .primary = BTN(A),
      .l_second = "MISSILE", .second = BTN(B), .coin = BTN(BACK), .top_start = BTN(START), .l_top_start = "START",
      .top_view = BTN(Y), .menu = BTN(RIGHTSTICK) },
    /* Cyber Commando (raverace runtime: Start is the menu) */
    { .name = "twinstick-cc", .family = FAM_STICK, .stick = S_TWIN, .l_primary = "GUN", .primary = BTN(A),
      .l_second = "MISSILE", .second = BTN(B), .coin = BTN(BACK), .top_view = BTN(Y), .menu = BTN(START) },
    /* Prop Cycle (src/input.c): the handlebar on the stick, the pedals on the right trigger; A starts (Start pauses) */
    { .name = "propcycle", .family = FAM_STICK, .stick = S_LEFT, .l_primary = "PEDAL", .primary = TRIG(RIGHT),
      .coin = BTN(BACK), .top_start = BTN(A), .l_top_start = "START", .menu = BTN(RIGHTSTICK) },
    /* Armadillo Racing (adillor/src/am_game.c): the trackball on the stick */
    { .name = "trackball", .family = FAM_STICK, .stick = S_LEFT, .l_primary = "START", .primary = BTN(START),
      .coin = BTN(BACK), .menu = BTN(RIGHTSTICK) },
    /* Time Crisis (timecris/src/tc_game.c): the trigger starts; the pedal held = out of cover */
    { .name = "gun", .family = FAM_GUN, .l_big = "COVER", .big = COVER, .coin = BTN(BACK), .menu = BTN(RIGHTSTICK) },
    /* Time Crisis 2, Crisis Zone (tc2/src/tc2_input.c): System 23's menu is Esc */
    { .name = "gun-esc", .family = FAM_GUN, .l_big = "COVER", .big = COVER, .coin = BTN(BACK), .menu = ESC },
    /* Angler King (tc2/src/tc2_input.c ak_actions): the rod aims and casts like the gun; reel B, select LB / RB */
    { .name = "angler", .family = FAM_GUN, .l_big = "REEL", .big = BTN(B), .l_pill1 = "SELECT ▲", .pill1 = BTN(LEFTSHOULDER),
      .l_pill2 = "SELECT ▼", .pill2 = BTN(RIGHTSHOULDER), .coin = BTN(BACK), .top_start = BTN(START), .l_top_start = "START",
      .menu = ESC },
};
static const layout_t *L = &layouts[0];

/* ---- the virtual pad ------------------------------------------------------------------------------------------------- */
static SDL_Joystick *vjs;
static SDL_Window *g_win;
static int btn_count[SDL_CONTROLLER_BUTTON_MAX];
static float trig[2];                                 /* LEFT, RIGHT: 0..1 from buttons */
static float stick_ax[SDL_CONTROLLER_AXIS_MAX];       /* from the stick / steering, -1..1 (triggers 0..1) */
static int cover_held, cover_on;                      /* gun layouts: the pedal, released while COVER is held */
static int hidden;                                    /* a real controller is in use */
static int spatial_on;                                /* Apple Vision Pro: spatial controllers play through the layout */
/* the game's menu (packaging/apple/native_menu.m): is its Test switch on, and press its Service button (false: it has no press
 * row -- Cyber Sled -- so the pad's LB, its Service binding, is pressed instead) */
static bool (*g_test_on)(void), (*g_service)(void);
static int service_lb;
void namco_ios_touch_set_service(bool (*test_on)(void), bool (*press)(void)) { g_test_on = test_on; g_service = press; }

static Sint16 ax16(float v) { v = v < -1 ? -1 : v > 1 ? 1 : v; return (Sint16)lrintf(v * 32767); }

static int trace(void) { static int t = -1; if (t < 0) t = getenv("NAMCO_TOUCH_TRACE") != NULL; return t; }

static void push_state(void)
{
    if (!vjs) return;
    if (trace()) {
        static char last[160];
        char now[160]; int n = 0;
        for (int b = 0; b < SDL_CONTROLLER_BUTTON_MAX && n < 100; b++) if (btn_count[b]) n += snprintf(now + n, sizeof now - n, "b%d ", b);
        snprintf(now + n, sizeof now - n, "lx %.2f ly %.2f ry %.2f lt %.2f rt %.2f cover %d", stick_ax[0], stick_ax[1], stick_ax[3],
                 fmaxf(stick_ax[4], trig[0]), fmaxf(stick_ax[5], trig[1]), cover_held);
        if (strcmp(now, last)) {
            /* what a game reads (SDL's game-controller view of the pad, as of the last event pump) */
            SDL_GameController *gc = SDL_GameControllerFromInstanceID(SDL_JoystickInstanceID(vjs));
            SDL_Log("touch: %s | game reads lt %d rt %d lx %d", now, gc ? SDL_GameControllerGetAxis(gc, SDL_CONTROLLER_AXIS_TRIGGERLEFT) : -1,
                    gc ? SDL_GameControllerGetAxis(gc, SDL_CONTROLLER_AXIS_TRIGGERRIGHT) : -1, gc ? SDL_GameControllerGetAxis(gc, SDL_CONTROLLER_AXIS_LEFTX) : -1);
            strcpy(last, now);
        }
    }
    for (int b = 0; b < SDL_CONTROLLER_BUTTON_MAX; b++) {
        int on = btn_count[b] > 0;
        if (b == SDL_CONTROLLER_BUTTON_B && cover_on && (!hidden || spatial_on)) on = on || !cover_held;
        SDL_JoystickSetVirtualButton(vjs, b, on ? SDL_PRESSED : SDL_RELEASED);
    }
    for (int a = 0; a < SDL_CONTROLLER_AXIS_MAX; a++) {
        float v = stick_ax[a];
        if (a == SDL_CONTROLLER_AXIS_TRIGGERLEFT) v = fmaxf(v, trig[0]);
        if (a == SDL_CONTROLLER_AXIS_TRIGGERRIGHT) v = fmaxf(v, trig[1]);
        /* a virtual pad's trigger is read over the joystick axis's FULL range (SDL's mapping "a4": -32768 = released,
         * 32767 = full), so 0..1 goes to -1..1 -- a raw 0 is a trigger half pressed, which held the pedals down */
        if (a == SDL_CONTROLLER_AXIS_TRIGGERLEFT || a == SDL_CONTROLLER_AXIS_TRIGGERRIGHT)
            SDL_JoystickSetVirtualAxis(vjs, a, v <= 0 ? SDL_JOYSTICK_AXIS_MIN : ax16(v * 2 - 1));
        else SDL_JoystickSetVirtualAxis(vjs, a, ax16(v));
    }
}

static void escape_key(int down)
{
    SDL_Event e; SDL_zero(e);
    e.type = down ? SDL_KEYDOWN : SDL_KEYUP;
    e.key.state = down ? SDL_PRESSED : SDL_RELEASED;
    e.key.windowID = g_win ? SDL_GetWindowID(g_win) : 0;
    e.key.keysym.scancode = SDL_SCANCODE_ESCAPE; e.key.keysym.sym = SDLK_ESCAPE;
    SDL_PushEvent(&e);
}

static void apply(out_t o, int down)
{
    switch (o.kind) {
    case O_BTN: btn_count[o.code] += down ? 1 : -1; if (btn_count[o.code] < 0) btn_count[o.code] = 0; break;
    case O_AXIS: trig[o.code == SDL_CONTROLLER_AXIS_TRIGGERRIGHT] = down ? 1.0f : 0.0f; break;
    case O_KEY_ESC: escape_key(down); break;
    case O_COVER: cover_held = down; break;
    case O_SERVICE:
        if (down) { service_lb = !(g_service && g_service()); if (service_lb) btn_count[SDL_CONTROLLER_BUTTON_LEFTSHOULDER]++; }
        else if (service_lb) { service_lb = 0; if (btn_count[SDL_CONTROLLER_BUTTON_LEFTSHOULDER] > 0) btn_count[SDL_CONTROLLER_BUTTON_LEFTSHOULDER]--; }
        break;
    default: break;
    }
    push_state();
}

/* ---- Apple Vision Pro: the spatial controllers through the same layout ---------------------------------------------------
 * Each game gets the controls its touch layout gives it (ios_vision.m reads the two hands): Create is COIN, Options the game's
 * START (a driving game without one: the gas, as its cabinet starts), either stick's click the MENU.
 *   driving: the left stick steers, right trigger gas, left trigger brake, right / left grip shift up / down, Triangle view
 *   stick:   the left stick is the stick (Cyber Sled's two levers: both sticks), right trigger / Cross the big button,
 *            left trigger / Circle the one beside it, right / left grip the two pills, Triangle view
 *   gun:     the gun's trigger shoots (SDL's mouse, ios_vision.m) and its grip takes cover (the pedal let go: a reload);
 *            Angler King: the other hand's trigger or Cross reels, Triangle / Square select up / down */
void namco_ios_touch_spatial(const namco_spatial_t *s)
{
    if (!vjs || !s) return;
    enum { NSLOT = 12 };
    static bool prev_on[NSLOT];
    out_t o[NSLOT]; bool on[NSLOT]; int n = 0;
#define SLOT(out, cond) do { o[n] = (out); on[n] = s->present && (cond); n++; } while (0)
    for (int a = 0; a < SDL_CONTROLLER_AXIS_MAX; a++) stick_ax[a] = 0;
    /* a trigger axis follows the hand's trigger; a button is pressed past a third of its travel */
#define ANALOG(out, v) do { if ((out).kind == O_AXIS) { if (s->present) stick_ax[(out).code] = fmaxf(stick_ax[(out).code], (v)); SLOT(NOTHING, false); } \
                            else SLOT((out), (v) > 0.33f); } while (0)
    const out_t start = L->start.kind != O_NONE ? L->start : L->top_start.kind != O_NONE ? L->top_start :
                        L->family == FAM_DRIVE ? L->gas : L->coin;        /* a gun game without one: the coin */
    SLOT(L->coin, s->create);
    SLOT(start, s->options);
    /* the menu: the layout's, but never the pad's Start, which is the game's start on Apple Vision Pro (rr_host.c) */
    const out_t menu = L->menu.kind == O_BTN && L->menu.code == SDL_CONTROLLER_BUTTON_START ? BTN(RIGHTSTICK) : L->menu;
    SLOT(menu, s->l3 || s->r3);
    switch (L->family) {
    case FAM_DRIVE:
        if (s->present) stick_ax[SDL_CONTROLLER_AXIS_LEFTX] = s->lx;
        ANALOG(L->gas, s->rt);
        ANALOG(L->brake, s->lt);
        SLOT(L->shift_up, s->rgrip);
        SLOT(L->shift_down, s->lgrip);
        SLOT(L->view, s->triangle);
        break;
    case FAM_STICK:
        if (s->present) switch (L->stick) {
        case S_LEFT: stick_ax[SDL_CONTROLLER_AXIS_LEFTX] = s->lx; stick_ax[SDL_CONTROLLER_AXIS_LEFTY] = -s->ly; break;
        case S_TANK:                                       /* the wheel, and the forward / backward pedals (as the touch stick) */
            stick_ax[SDL_CONTROLLER_AXIS_LEFTX] = s->lx;
            stick_ax[SDL_CONTROLLER_AXIS_TRIGGERRIGHT] = fmaxf(s->ly, 0);
            stick_ax[SDL_CONTROLLER_AXIS_TRIGGERLEFT] = fmaxf(-s->ly, 0);
            break;
        case S_TWIN: stick_ax[SDL_CONTROLLER_AXIS_LEFTY] = -s->ly; stick_ax[SDL_CONTROLLER_AXIS_RIGHTY] = -s->ry; break;   /* a lever a hand */
        }
        ANALOG(L->primary, s->rt);
        SLOT(L->primary, s->cross);
        ANALOG(L->second, s->lt);
        SLOT(L->second, s->circle);
        SLOT(L->pill1, s->rgrip);
        SLOT(L->pill2, s->lgrip);
        SLOT(L->top_view, s->triangle);
        break;
    case FAM_GUN:
        cover_held = s->present && s->cover;
        if (L->big.kind != O_COVER) SLOT(L->big, s->lt > 0.33f || s->rt > 0.33f || s->cross || s->circle);
        SLOT(L->pill1, s->triangle);
        SLOT(L->pill2, s->square);
        break;
    }
#undef ANALOG
#undef SLOT
    spatial_on = s->present;
    for (int i = 0; i < n; i++)
        if (on[i] != prev_on[i]) { prev_on[i] = on[i]; apply(o[i], on[i]); }
    push_state();
}

/* ---- the Daytona art: distance functions drawn into images at the size shown (white glyph, dark edge, dark fill) ---- */
static float clamp01(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
static float seg(float px, float py, float ax, float ay, float bx, float by)
{
    const float pax = px - ax, pay = py - ay, bax = bx - ax, bay = by - ay;
    const float h = clamp01((pax * bax + pay * bay) / (bax * bax + bay * bay));
    return hypotf(pax - bax * h, pay - bay * h);
}
static float circ(float px, float py, float cx, float cy, float r) { return hypotf(px - cx, py - cy) - r; }
static float box(float px, float py, float cx, float cy, float hx, float hy, float rad)
{
    const float qx = fabsf(px - cx) - hx + rad, qy = fabsf(py - cy) - hy + rad;
    return hypotf(fmaxf(qx, 0), fmaxf(qy, 0)) + fminf(fmaxf(qx, qy), 0) - rad;
}
static float tri(float px, float py, const float *v)              /* a triangle's signed distance */
{
    float d = 1e9f, sign = 1;
    for (int i = 0, j = 2; i < 3; j = i, i++) {
        const float ex = v[2 * j] - v[2 * i], ey = v[2 * j + 1] - v[2 * i + 1], wx = px - v[2 * i], wy = py - v[2 * i + 1];
        const float h = clamp01((wx * ex + wy * ey) / (ex * ex + ey * ey));
        const float bx = wx - ex * h, by = wy - ey * h;
        d = fminf(d, bx * bx + by * by);
        const int c1 = py >= v[2 * i + 1], c2 = py < v[2 * j + 1], c3 = ex * wy > ey * wx;
        if ((c1 && c2 && c3) || (!c1 && !c2 && !c3)) sign = -sign;
    }
    return sign * sqrtf(d);
}
static float ring_with(float x, float y, float sym) { return fminf(fabsf(circ(x, y, 0, 0, 0.86f)) - 0.04f, sym); }

/* the glyph (and fill, 1e9 = none) of an art piece at (x, y): y -1..1 over the height, x scaled alike */
static void art_at(int art, float x, float y, float *glyph, float *fill)
{
    *fill = 1e9f;
    const float disc = circ(x, y, 0, 0, 0.92f);
    switch (art) {
    case ART_STEER_L: case ART_STEER_R: {
        const float xx = art == ART_STEER_L ? x : -x;
        *glyph = fminf(seg(xx, y, 0.32f, -0.72f, -0.30f, 0), seg(xx, y, -0.30f, 0, 0.32f, 0.72f)) - 0.15f;
        break; }
    case ART_GAS: {
        *fill = box(x, y, 0, 0, 0.30f, 0.92f, 0.14f);
        float d = fabsf(box(x, y, 0, 0, 0.27f, 0.88f, 0.12f)) - 0.035f;
        for (int i = 0; i < 7; i++) { const float sy = -0.66f + 0.22f * i; d = fminf(d, seg(x, y, -0.14f, sy, 0.14f, sy) - 0.05f); }
        *glyph = d; break; }
    case ART_BRAKE: {
        *fill = box(x, y, 0, 0, 0.90f, 0.90f, 0.18f);
        float d = fabsf(box(x, y, 0, 0, 0.86f, 0.86f, 0.16f)) - 0.04f;
        for (int i = 0; i < 4; i++) { const float sy = -0.48f + 0.32f * i; d = fminf(d, seg(x, y, -0.55f, sy, 0.55f, sy) - 0.07f); }
        *glyph = d; break; }
    case ART_VIEW: {
        static const float t[] = { 0.08f, 0, 0.45f, -0.24f, 0.45f, 0.24f };
        *fill = disc; *glyph = ring_with(x, y, fminf(box(x, y, -0.17f, 0, 0.30f, 0.24f, 0.06f), tri(x, y, t))); break; }
    case ART_SHIFT_UP: {
        static const float t[] = { 0, -0.40f, 0.40f, 0.28f, -0.40f, 0.28f };
        *fill = disc; *glyph = ring_with(x, y, tri(x, y, t)); break; }
    case ART_SHIFT_DOWN: {
        static const float t[] = { -0.40f, -0.28f, 0.40f, -0.28f, 0, 0.40f };
        *fill = disc; *glyph = ring_with(x, y, tri(x, y, t)); break; }
    case ART_START: {                                         /* a chequered flag on its pole */
        const float pole = box(x, y, -0.30f, 0.04f, 0.045f, 0.46f, 0.02f);
        const float flag = fabsf(box(x, y, 0.04f, -0.18f, 0.30f, 0.20f, 0.03f)) - 0.045f;
        const float c = fminf(fminf(box(x, y, -0.11f, -0.28f, 0.075f, 0.075f, 0), box(x, y, 0.19f, -0.28f, 0.075f, 0.075f, 0)),
                              box(x, y, 0.04f, -0.08f, 0.075f, 0.075f, 0));
        *fill = disc; *glyph = ring_with(x, y, fminf(fminf(pole, flag), c)); break; }
    default: *glyph = 1e9f; break;
    }
}

static CGImageRef render_art(int art, int tw, int th)
{
    tw = tw < 8 ? 8 : tw; th = th < 8 ? 8 : th;
    uint8_t *px = calloc((size_t)tw * th * 4, 1);
    const float a = (float)tw / th, pixel = 2.f / th;
    for (int y = 0; y < th; y++)
        for (int x = 0; x < tw; x++) {
            const float fx = ((x + 0.5f) / tw * 2 - 1) * a, fy = (y + 0.5f) / th * 2 - 1;
            float g, f; art_at(art, fx, fy, &g, &f);
            const float cg = clamp01(0.5f - g / pixel), cs = clamp01(0.5f - (g - 0.07f) / pixel) * 0.55f;
            const float cf = f < 1e8f ? clamp01(0.5f - f / pixel) * 0.38f : 0;
            const float dark = cs + cf * (1 - cs), alpha = cg + dark * (1 - cg);
            uint8_t *o = &px[((size_t)y * tw + x) * 4];
            o[0] = o[1] = o[2] = (uint8_t)(cg * 255 + 0.5f);
            o[3] = (uint8_t)(alpha * 255 + 0.5f);
        }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, tw, th, 8, (size_t)tw * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGImageRef img = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
    if (ctx) CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    free(px);
    return img;
}

/* ---- the view ------------------------------------------------------------------------------------------------------ */
typedef struct {
    out_t out;
    int art;                 /* ART_* (a Daytona widget), or ART_NONE: a labelled pill / disc (the Battle Pod look) */
    int slides;              /* a sliding thumb may move onto it from another sliding control */
    int round;
    float cx, cy, w, h;      /* in screen heights */
    UIView *view;
    UIColor *tint;
    int held;
    int hidden;              /* not on screen now (SERVICE outside Test mode) */
} ctl_t;

enum { T_NONE, T_BUTTON, T_STICK, T_STEER, T_PEDALS };
#define MAXC 16
#define MAXF 12
typedef struct { void *touch; int target, button; float x, y; } finger_t;

static const float kAlphaIdle = 0.9f, kAlphaPlaying = 0.35f;

@interface NamcoTouchView : UIView
@end

@implementation NamcoTouchView {
    ctl_t _c[MAXC];
    int _n;
    int _gas, _brake, _steerL, _steerR;                   /* indices into _c (driving) */
    int _service;                                         /* the SERVICE button (Test mode) */
    float _steer_split, _steer_right, _pedal_split, _pedal_left, _zone_top;
    finger_t _f[MAXF];
    UIView *_stickBase, *_stickKnob;
    float _stickHomeX, _stickHomeY, _stickCX, _stickCY, _stickR, _sx, _sy;
    int _artH;
    float _alpha;
    double _playingSince, _idleSince;
    CADisplayLink *_link;
#if !TARGET_OS_VISION                                  /* (no haptics on Apple Vision Pro) */
    UIImpactFeedbackGenerator *_light, *_medium;
#endif
}

- (int)add:(out_t)o label:(const char *)label art:(int)art tint:(UIColor *)tint round:(int)round slides:(int)slides
{
    if (_n >= MAXC || (o.kind == O_NONE && art != ART_STEER_L && art != ART_STEER_R)) return -1;
    ctl_t *c = &_c[_n];
    c->out = o; c->art = art; c->tint = tint; c->round = round; c->slides = slides;
    if (art) {
        c->view = [UIView new];
        c->view.layer.contentsGravity = kCAGravityResize;
    } else {
        UILabel *v = [UILabel new];
        v.text = [NSString stringWithUTF8String:label];
        v.textColor = UIColor.whiteColor;
        v.textAlignment = NSTextAlignmentCenter;
        v.adjustsFontSizeToFitWidth = YES;
        v.minimumScaleFactor = 0.5;
        v.clipsToBounds = YES;
        v.shadowColor = [UIColor colorWithWhite:0 alpha:0.6];
        v.shadowOffset = CGSizeMake(0, 1);
        v.layer.borderWidth = 2;
        v.layer.borderColor = [tint colorWithAlphaComponent:0.85].CGColor;
        c->view = v;
    }
    c->view.userInteractionEnabled = NO;
    [self addSubview:c->view];
    return _n++;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    if (!(self = [super initWithFrame:frame])) return nil;
    self.multipleTouchEnabled = YES;
    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _gas = _brake = _steerL = _steerR = _service = -1;
    _alpha = kAlphaIdle;
    UIColor *red = [UIColor colorWithRed:1.0 green:0.27 blue:0.23 alpha:1], *orange = [UIColor colorWithRed:1.0 green:0.62 blue:0.04 alpha:1];
    UIColor *cyan = [UIColor colorWithRed:0.35 green:0.78 blue:0.98 alpha:1], *white = UIColor.whiteColor;
    UIColor *gold = [UIColor colorWithRed:1.0 green:0.80 blue:0.25 alpha:1];

    if (L->family == FAM_STICK) {
        _stickBase = [UIView new]; _stickBase.userInteractionEnabled = NO;
        _stickBase.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
        _stickBase.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.6].CGColor; _stickBase.layer.borderWidth = 2;
        [self addSubview:_stickBase];
        _stickKnob = [UIView new]; _stickKnob.userInteractionEnabled = NO;
        _stickKnob.backgroundColor = [UIColor colorWithWhite:0.85 alpha:0.7];
        _stickKnob.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.35].CGColor; _stickKnob.layer.borderWidth = 1;
        [self addSubview:_stickKnob];
    }
    /* the controls, in the order the layout places them (layoutSubviews walks the same order) */
    if (L->family == FAM_DRIVE) {
        _steerL = [self add:NOTHING label:"" art:ART_STEER_L tint:white round:0 slides:0];
        _steerR = [self add:NOTHING label:"" art:ART_STEER_R tint:white round:0 slides:0];
        _gas = [self add:L->gas label:"" art:ART_GAS tint:white round:0 slides:0];
        _brake = [self add:L->brake label:"" art:ART_BRAKE tint:white round:0 slides:0];
        [self add:L->view label:"" art:ART_VIEW tint:white round:1 slides:0];
        [self add:L->shift_down label:"" art:ART_SHIFT_DOWN tint:white round:1 slides:0];
        [self add:L->shift_up label:"" art:ART_SHIFT_UP tint:white round:1 slides:0];
        [self add:L->start label:"" art:ART_START tint:white round:1 slides:0];
    } else if (L->family == FAM_STICK) {
        [self add:L->primary label:L->l_primary art:0 tint:red round:1 slides:1];
        [self add:L->second label:L->l_second art:0 tint:orange round:1 slides:1];
        [self add:L->pill1 label:L->l_pill1 art:0 tint:cyan round:0 slides:1];
        [self add:L->pill2 label:L->l_pill2 art:0 tint:cyan round:0 slides:1];
    } else {
        [self add:L->big label:L->l_big art:0 tint:L->big.kind == O_COVER ? cyan : red round:1 slides:1];
        [self add:L->pill1 label:L->l_pill1 art:0 tint:orange round:0 slides:1];
        [self add:L->pill2 label:L->l_pill2 art:0 tint:orange round:0 slides:1];
    }
    [self add:L->coin label:"COIN" art:0 tint:gold round:0 slides:0];
    [self add:L->top_start label:L->l_top_start ? L->l_top_start : "START" art:0 tint:white round:0 slides:0];
    [self add:L->top_view label:"VIEW" art:0 tint:white round:0 slides:0];
    [self add:L->menu label:"MENU" art:0 tint:white round:0 slides:0];
    _service = [self add:SERVICE label:"SERVICE" art:0 tint:[UIColor colorWithRed:1.0 green:0.27 blue:0.23 alpha:1] round:0 slides:0];
    _c[_service].hidden = 1; _c[_service].view.hidden = YES;
    for (int i = 0; i < _n; i++) [self show:i];

#if !TARGET_OS_VISION
    _light = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    _medium = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [_light prepare]; [_medium prepare];
#endif
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    _link.preferredFrameRateRange = CAFrameRateRangeMake(30, 60, 60);
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    return self;
}

/* the places, in screen heights (y 0..1 down, x 0..aspect) */
- (void)layoutSubviews
{
    [super layoutSubviews];
    const CGSize size = self.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    const float H = (float)size.height, A = (float)size.width / H;
    const UIEdgeInsets e = self.safeAreaInsets;
    const float left = (float)e.left / H + 0.03f, right = A - (float)e.right / H - 0.03f;
    const float top = (float)e.top / H + 0.03f, bottom = 1 - (float)e.bottom / H - 0.02f;
    int k = 0;
#define PUT(cx_, cy_, w_, h_) do { if (k < _n) { _c[k].cx = (cx_); _c[k].cy = (cy_); _c[k].w = (w_); _c[k].h = (h_); } k++; } while (0)
#define SKIP(o) ((o).kind == O_NONE)
    if (L->family == FAM_DRIVE) {                        /* the Daytona USA 3 port's race layout */
        PUT(left + 0.13f, 0.64f, 0.17f, 0.25f);                                  /* steer left */
        PUT(left + 0.40f, 0.64f, 0.17f, 0.25f);                                  /* steer right */
        PUT(right - 0.08f, bottom - 0.05f - 0.19f, 0.14f, 0.38f);                /* gas */
        PUT(right - 0.30f, bottom - 0.05f - 0.11f, 0.22f, 0.22f);                /* brake */
        if (!SKIP(L->view)) PUT(left + 0.07f, bottom - 0.07f, 0.11f, 0.11f);
        if (!SKIP(L->shift_down)) PUT(right - 0.30f - 0.065f, bottom - 0.27f - 0.09f, 0.11f, 0.11f);
        if (!SKIP(L->shift_up)) PUT(right - 0.30f + 0.065f, bottom - 0.27f - 0.09f, 0.11f, 0.11f);
        if (!SKIP(L->start)) PUT(right - 0.06f, top + 0.06f, 0.10f, 0.10f);
        _steer_split = (_c[_steerL].cx + _c[_steerR].cx) * 0.5f;
        _steer_right = left + 0.70f;
        _pedal_split = right - 0.17f;
        _pedal_left = right - 0.30f - 0.17f;
        _zone_top = 0.30f;
    } else if (L->family == FAM_STICK) {                 /* the Star Wars Battle Pod port's */
        const float m = 20 / 390.f, fire = 108 / 390.f, sec = 76 / 390.f, pw = 92 / 390.f, ph = 44 / 390.f;
        const float r = right - m + 0.03f, b = bottom - m + 0.02f;
        const float fx = r - fire / 2, fy = b - fire / 2;
        PUT(fx, fy, fire, fire);
        if (!SKIP(L->second)) PUT(fx - fire / 2 - 18 / 390.f - sec / 2, b - sec / 2, sec, sec);
        const float y2 = fy - fire / 2 - 14 / 390.f - ph / 2;
        if (!SKIP(L->pill1)) PUT(fx, y2 - ph - 10 / 390.f, pw, ph);
        if (!SKIP(L->pill2)) PUT(fx, y2, pw, ph);
        _stickR = 58 / 390.f;
        _stickHomeX = left - 0.03f + m + _stickR + 16 / 390.f;
        _stickHomeY = b - _stickR - 8 / 390.f;
    } else {                                             /* the gun: the big button for the left thumb, its pills above */
        const float big = 0.30f, pw = 0.26f, ph = 0.11f, bx = left + big / 2, by = bottom - big / 2;
        PUT(bx, by, big, big);
        if (!SKIP(L->pill1)) PUT(bx, by - big / 2 - 0.04f - ph * 1.5f - 0.025f, pw, ph);
        if (!SKIP(L->pill2)) PUT(bx, by - big / 2 - 0.04f - ph / 2, pw, ph);
    }
    /* the top row, centred */
    int ntop = 0;
    const out_t tops[] = { L->coin, L->top_start, L->top_view, L->menu };
    for (int i = 0; i < 4; i++) ntop += !SKIP(tops[i]);
    /* each pill as wide as its label needs (START / VIEW is longer than COIN), at least 0.22 */
    const float th = 0.085f, gap = 0.03f;
    float tws[4], total = 0;
    UIFont *tf = [UIFont systemFontOfSize:th * H * 0.36f weight:UIFontWeightHeavy];
    for (int j = 0; j < ntop && k + j < _n; j++) {
        NSString *t = [_c[k + j].view isKindOfClass:UILabel.class] ? ((UILabel *)_c[k + j].view).text : @"";
        const float need = (float)[t sizeWithAttributes:@{ NSFontAttributeName: tf }].width / H + th * 0.9f;
        tws[j] = need > 0.22f ? need : 0.22f;
        total += tws[j];
    }
    float tx = A / 2 - (total + (ntop - 1) * gap) / 2;
    const float ty = (float)e.top / H + 0.02f + th / 2;
    for (int i = 0, j = 0; i < 4; i++) if (!SKIP(tops[i])) { PUT(tx + tws[j] / 2, ty, tws[j], th); tx += tws[j] + gap; j++; }
    PUT(left + 0.13f, ty, 0.26f, th);                    /* SERVICE, top left (shown in Test mode) */
#undef PUT
#undef SKIP
    /* draw */
    const CGFloat scale = self.traitCollection.displayScale > 0 ? self.traitCollection.displayScale : 2;
    const int artH = (int)lrintf(H * (float)scale);
    for (int i = 0; i < _n; i++) {
        ctl_t *c = &_c[i];
        c->view.bounds = CGRectMake(0, 0, c->w * H, c->h * H);
        c->view.center = CGPointMake(c->cx * H, c->cy * H);
        if (c->art) {
            if (artH != _artH) {
                CGImageRef img = render_art(c->art, (int)lrintf(c->w * H * scale), (int)lrintf(c->h * H * scale));
                c->view.layer.contents = (__bridge id)img;
                c->view.layer.contentsScale = scale;
                if (img) CGImageRelease(img);
            }
        } else {
            UILabel *v = (UILabel *)c->view;
            v.layer.cornerRadius = fminf(c->w, c->h) * H / 2;
            const float fs = c->round ? c->w * H * (c->w > 0.25f ? 0.2f : 0.18f) : c->h * H * 0.36f;
            v.font = [UIFont systemFontOfSize:fs weight:UIFontWeightHeavy];
        }
    }
    _artH = artH;
    if (_stickBase) {
        const CGFloat r = _stickR * H;
        _stickBase.bounds = CGRectMake(0, 0, 2 * r, 2 * r); _stickBase.layer.cornerRadius = r;
        _stickKnob.bounds = CGRectMake(0, 0, 0.95 * r, 0.95 * r); _stickKnob.layer.cornerRadius = 0.475 * r;
        if (![self stickFinger]) [self resetStick];
    }
}

/* ---- showing ---- */
- (void)show:(int)i
{
    ctl_t *c = &_c[i];
    const int down = c->held > 0;
    if (c->art) {
        c->view.transform = down ? CGAffineTransformMakeScale(0.92, 0.92) : CGAffineTransformIdentity;
        c->view.alpha = down ? 1.0 : 0.9;
        return;
    }
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [c->tint getRed:&r green:&g blue:&b alpha:&a];
    const CGFloat k = down ? 0.85 : 0.3;
    c->view.backgroundColor = [UIColor colorWithRed:r * k green:g * k blue:b * k alpha:down ? 0.85 : 0.55];
    c->view.transform = down ? CGAffineTransformMakeScale(0.93, 0.93) : CGAffineTransformIdentity;
}

- (void)resetStick
{
    const float H = (float)self.bounds.size.height;
    _stickCX = _stickHomeX; _stickCY = _stickHomeY;
    _stickBase.center = _stickKnob.center = CGPointMake(_stickHomeX * H, _stickHomeY * H);
    _stickBase.alpha = _stickKnob.alpha = 0.45;
}

/* driving games fade the controls while they are played (the Daytona port fades them with the race clock: here, while a
 * thumb has been on the steering or the pedals for a moment), back to full when the thumbs have been off for a second */
- (void)tick:(CADisplayLink *)link
{
    if (self.hidden) return;
    static int every;
    if (_service >= 0 && ++every % 10 == 0) {           /* SERVICE only while the game's Test switch is on */
        const int show = g_test_on && g_test_on();
        if (show == _c[_service].hidden) {
            _c[_service].hidden = !show; _c[_service].view.hidden = !show;
            if (!show && _c[_service].held) { _c[_service].held = 1; [self set:_service down:0]; }
        }
    }
    const double now = CACurrentMediaTime();
    int playing = 0;
    for (int i = 0; i < MAXF; i++) if (_f[i].touch && (_f[i].target == T_STEER || _f[i].target == T_PEDALS || _f[i].target == T_STICK)) playing = 1;
    if (playing) { if (_playingSince == 0) _playingSince = now; _idleSince = 0; }
    else { if (_idleSince == 0) _idleSince = now; if (now - _idleSince > 1.0) _playingSince = 0; }
    const float target = (L->family == FAM_DRIVE && _playingSince != 0 && now - _playingSince > 0.75) ? kAlphaPlaying : kAlphaIdle;
    const float step = (float)(link.targetTimestamp - link.timestamp) / 0.5f * (kAlphaIdle - kAlphaPlaying);
    _alpha = _alpha < target ? fminf(target, _alpha + step) : fmaxf(target, _alpha - step);
    for (int i = 0; i < _n; i++) if (_c[i].art) _c[i].view.alpha = _c[i].held > 0 ? fmaxf(0.9f, _alpha) : _alpha;
}

/* ---- state ---- */
- (void)set:(int)i down:(int)down
{
    if (i < 0) return;
    ctl_t *c = &_c[i];
    c->held += down ? 1 : -1;
    if (c->held < 0) c->held = 0;
    if (c->held != (down ? 1 : 0)) return;               /* another finger still holds it, or it was already held */
    [self show:i];
#if !TARGET_OS_VISION
    if (down) { UIImpactFeedbackGenerator *g = (i == _gas || i == _brake) ? _light : _medium; [g impactOccurred]; [g prepare]; }
#endif
    apply(c->out, down);
}

- (finger_t *)stickFinger
{
    for (int i = 0; i < MAXF; i++) if (_f[i].touch && _f[i].target == T_STICK) return &_f[i];
    return NULL;
}

/* the control under (x, y), in screen heights: the nearest whose slightly enlarged shape holds it */
- (int)controlAtX:(float)x y:(float)y
{
    int best = -1; float bd = 1e9f;
    const float slop = 10 / 390.f;
    for (int i = 0; i < _n; i++) {
        const ctl_t *c = &_c[i];
        if (i == _steerL || i == _steerR || i == _gas || i == _brake) continue;      /* those are zones */
        if (_c[i].hidden) continue;
        if (fabsf(x - c->cx) > c->w / 2 + slop || fabsf(y - c->cy) > c->h / 2 + slop) continue;
        const float d = hypotf(x - c->cx, y - c->cy);
        if (c->round && d > c->w / 2 + slop) continue;
        if (d < bd) { bd = d; best = i; }
    }
    return best;
}

- (int)targetAtX:(float)x y:(float)y button:(int *)button
{
    *button = [self controlAtX:x y:y];
    if (*button >= 0) return T_BUTTON;
    const float A = (float)(self.bounds.size.width / self.bounds.size.height);
    if (L->family == FAM_DRIVE) {
        if (y >= _zone_top && x <= _steer_right) return T_STEER;
        if (y >= _zone_top && x >= _pedal_left) return T_PEDALS;
    } else if (L->family == FAM_STICK) {
        if (x < A * 0.5f && y > 0.15f && ![self stickFinger]) return T_STICK;
    }
    return T_NONE;
}

/* touches that land on nothing go on to the game (SDL's view: its touches and the mouse it makes of them) */
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event
{
    if (self.hidden || !CGRectContainsPoint(self.bounds, p)) return nil;
    const float H = (float)self.bounds.size.height;
    int b;
    const int t = [self targetAtX:(float)p.x / H y:(float)p.y / H button:&b];
    if (t != T_NONE) return self;
    if (L->family == FAM_STICK && p.x < self.bounds.size.width * 0.5 && p.y > H * 0.15f) return self;   /* a second thumb on the stick side */
    return nil;
}

- (void)moveStickX:(float)x y:(float)y
{
    const float H = (float)self.bounds.size.height, r = _stickR;
    float dx = x - _stickCX, dy = y - _stickCY, len = hypotf(dx, dy);
    if (len > r) {                                         /* the base follows the thumb past its edge */
        _stickCX = x - dx / len * r; _stickCY = y - dy / len * r;
        dx = dx / len * r; dy = dy / len * r; len = r;
    }
    _stickBase.center = CGPointMake(_stickCX * H, _stickCY * H);
    _stickKnob.center = CGPointMake((_stickCX + dx) * H, (_stickCY + dy) * H);
    const float mag = len / r, dead = 0.08f, sc = mag <= dead ? 0 : (mag - dead) / (1 - dead);
    _sx = len > 0 ? dx / len * sc : 0;
    _sy = len > 0 ? -dy / len * sc : 0;                    /* +y up */
    [self sendStick];
}

- (void)sendStick
{
    for (int a = 0; a < SDL_CONTROLLER_AXIS_MAX; a++) stick_ax[a] = 0;
    switch (L->stick) {
    case S_LEFT: stick_ax[SDL_CONTROLLER_AXIS_LEFTX] = _sx; stick_ax[SDL_CONTROLLER_AXIS_LEFTY] = -_sy; break;
    case S_TANK:                                           /* the wheel, and the forward / backward pedals */
        stick_ax[SDL_CONTROLLER_AXIS_LEFTX] = _sx;
        stick_ax[SDL_CONTROLLER_AXIS_TRIGGERRIGHT] = fmaxf(_sy, 0);
        stick_ax[SDL_CONTROLLER_AXIS_TRIGGERLEFT] = fmaxf(-_sy, 0);
        break;
    case S_TWIN: {                                         /* both levers forward = ahead; apart = turn */
        const float l = fmaxf(-1, fminf(1, _sy + _sx)), r = fmaxf(-1, fminf(1, _sy - _sx));
        stick_ax[SDL_CONTROLLER_AXIS_LEFTY] = -l; stick_ax[SDL_CONTROLLER_AXIS_RIGHTY] = -r;
        break; }
    }
    push_state();
}

/* the steering (by position) and the pedals, from the fingers on them */
- (void)updateZones
{
    float steer = 0;
    int gas = 0, brake = 0, sl = 0, sr = 0;
    for (int i = 0; i < MAXF; i++) {
        const finger_t *f = &_f[i];
        if (!f->touch) continue;
        if (f->target == T_STEER) {
            /* full lock from the inner quarter of either arrow, nearly linear before it. The left thumb steers: on the left arrow
             * it lands on or past the arrow's middle, but reaching across to the right arrow it lands on that arrow's inner half
             * (a Rave Racer recording from the phone: right turns at 40-55% of the lock, left ones at full), and full lock at
             * the middle under a t^1.5 curve gave the right arrow's inner edge 17% of the lock. The value sent undoes the host's
             * pad deadzone and curve (Dirt Dash's and Motocross Go!'s Medium t^1.5 came on top of this one), so the game turns
             * by exactly g. */
            const float dead = 0.012f, full = _c[_steerR].cx - _steer_split - _c[_steerR].w * 0.25f;
            const float d = f->x - _steer_split, t = clamp01((fabsf(d) - dead) / (full - dead));
            const float g = powf(t, 1.25f);
            steer = t > 0 ? copysignf(L->steer_dz + (1 - L->steer_dz) * powf(g, 1 / L->steer_curve), d) : 0;
            if (steer < 0) sl = 1; else if (steer > 0) sr = 1;
        } else if (f->target == T_PEDALS) {
            if (f->x >= _pedal_split) gas = 1; else brake = 1;
        }
    }
    stick_ax[SDL_CONTROLLER_AXIS_LEFTX] = steer;
    push_state();
    const int want[4] = { sl, sr, gas, brake }, idx[4] = { _steerL, _steerR, _gas, _brake };
    for (int k = 0; k < 4; k++) {
        if (idx[k] < 0) continue;
        if (want[k] && !_c[idx[k]].held) [self set:idx[k] down:1];
        else if (!want[k] && _c[idx[k]].held) { _c[idx[k]].held = 1; [self set:idx[k] down:0]; }
    }
}

- (finger_t *)fingerFor:(UITouch *)t
{
    for (int i = 0; i < MAXF; i++) if (_f[i].touch == (__bridge void *)t) return &_f[i];
    return NULL;
}

- (void)place:(finger_t *)f touch:(UITouch *)t
{
    const CGPoint p = [t locationInView:self];
    const float H = (float)self.bounds.size.height;
    f->x = (float)p.x / H; f->y = (float)p.y / H;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    int zones = 0;
    for (UITouch *t in touches) {
        finger_t *f = NULL;
        for (int i = 0; i < MAXF; i++) if (!_f[i].touch) { f = &_f[i]; break; }
        if (!f) break;
        f->touch = (__bridge void *)t;
        [self place:f touch:t];
        f->target = [self targetAtX:f->x y:f->y button:&f->button];
        if (f->target == T_BUTTON) [self set:f->button down:1];
        else if (f->target == T_STICK) {
            _stickCX = fmaxf(f->x, _stickR); _stickCY = fminf(f->y, 1 - _stickR);   /* centred under the thumb, on screen */
            _stickBase.alpha = _stickKnob.alpha = 0.9;
            [self moveStickX:f->x y:f->y];
        } else if (f->target == T_STEER || f->target == T_PEDALS) zones = 1;
    }
    if (zones) [self updateZones];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    int zones = 0;
    for (UITouch *t in touches) {
        finger_t *f = [self fingerFor:t];
        if (!f) continue;
        [self place:f touch:t];
        if (f->target == T_STICK) [self moveStickX:f->x y:f->y];
        else if (f->target == T_STEER || f->target == T_PEDALS) zones = 1;
        else if (f->target == T_BUTTON && _c[f->button].slides) {     /* slide onto another action button */
            const int now = [self controlAtX:f->x y:f->y];
            if (now >= 0 && now != f->button && _c[now].slides) { [self set:now down:1]; [self set:f->button down:0]; f->button = now; }
        }
    }
    if (zones) [self updateZones];
}

- (void)lift:(NSSet<UITouch *> *)touches
{
    int zones = 0;
    for (UITouch *t in touches) {
        finger_t *f = [self fingerFor:t];
        if (!f) continue;
        if (f->target == T_BUTTON) [self set:f->button down:0];
        else if (f->target == T_STICK) {
            _sx = _sy = 0; [self sendStick];
            f->touch = NULL;
            [UIView animateWithDuration:0.15 animations:^{ [self resetStick]; }];
        } else if (f->target == T_STEER || f->target == T_PEDALS) zones = 1;
        f->touch = NULL;
    }
    if (zones) [self updateZones];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self lift:touches]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self lift:touches]; }

- (void)stop { [_link invalidate]; _link = nil; }

- (void)releaseAll
{
    for (int i = 0; i < MAXF; i++) _f[i].touch = NULL;
    for (int i = 0; i < _n; i++) if (_c[i].held) { _c[i].held = 1; [self set:i down:0]; }
    _sx = _sy = 0;
    if (L->family == FAM_STICK) { [self sendStick]; [self resetStick]; }
    for (int a = 0; a < SDL_CONTROLLER_AXIS_MAX; a++) stick_ax[a] = 0;
    push_state();
}
@end

/* ---- the game's side -------------------------------------------------------------------------------------------- */
static NamcoTouchView *g_view;

static void set_hidden(int h)
{
    if (h == hidden) return;
    hidden = h;
    if (g_view) { if (h) [g_view releaseAll]; g_view.hidden = h ? YES : NO; }
    push_state();                                          /* the gun's pedal is let go while a real controller plays */
}

static int SDLCALL filter(void *ud, SDL_Event *e)
{
    (void)ud;
    switch (e->type) {
    case SDL_FINGERDOWN:                                   /* the overlay is hidden (a controller was used): a touch brings it back */
#if !TARGET_OS_VISION                                      /* (on visionOS it never shows) */
        if (hidden) set_hidden(0);
#endif
        return 1;
    case SDL_CONTROLLERBUTTONDOWN:                         /* a real controller in use: get the overlay out of the way */
        if (vjs && e->cbutton.which != SDL_JoystickInstanceID(vjs)) set_hidden(1);
        return 1;
    case SDL_CONTROLLERAXISMOTION:
        if (vjs && e->caxis.which != SDL_JoystickInstanceID(vjs) && (e->caxis.value > 20000 || e->caxis.value < -20000)) set_hidden(1);
        return 1;
    default:
        return 1;
    }
}

void namco_ios_touch_init(const char *layout)
{
    for (unsigned i = 0; i < sizeof layouts / sizeof *layouts; i++)
        if (layout && !strcmp(layout, layouts[i].name)) L = &layouts[i];
    if (layout && !strcmp(layout, "pad")) L = &layouts[0];           /* builds from before the per-game layouts */
}

void namco_ios_touch_attach(SDL_Window *win)
{
    g_win = win;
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
    cover_on = L->big.kind == O_COVER;                     /* the light gun's pedal: held (out of cover) until COVER is */
    SDL_SetEventFilter(filter, NULL);

    SDL_SysWMinfo info; SDL_VERSION(&info.version);
    UIView *host = nil;
    if (SDL_GetWindowWMInfo(win, &info)) host = info.info.uikit.window.rootViewController.view;
#if TARGET_OS_VISION
    /* Apple Vision Pro: no touch controls on the window -- a game controller or spatial controllers play (ios_vision.m); a
     * look and pinch still reaches the game as a tap (the light guns' shot, the menus) */
    hidden = 1;
    host = nil;
#endif
    if (host) {
        g_view = [[NamcoTouchView alloc] initWithFrame:host.bounds];
        [host addSubview:g_view];
    }
    push_state();
    SDL_Log("touch controls: virtual pad %d, %s layout%s", idx, L->name, host ? "" : " (no view to draw on)");
}

void namco_ios_touch_shutdown(void)
{
    if (g_view) { [g_view stop]; [g_view removeFromSuperview]; g_view = nil; }
    if (vjs) { const SDL_JoystickID id = SDL_JoystickInstanceID(vjs); SDL_JoystickClose(vjs); vjs = NULL;
               for (int i = 0; i < SDL_NumJoysticks(); i++) if (SDL_JoystickGetDeviceInstanceID(i) == id) SDL_JoystickDetachVirtual(i); }
    SDL_SetEventFilter(NULL, NULL);
}

void namco_ios_touch_draw(SDL_Window *win)
{
    (void)win;
    if (g_view && g_view.superview && g_view.superview.subviews.lastObject != g_view)
        [g_view.superview bringSubviewToFront:g_view];    /* over anything SDL adds later (its own views) */
}
