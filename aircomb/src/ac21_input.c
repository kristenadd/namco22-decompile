/*
 * ac21_input.c -- Air Combat's cabinet on a keyboard, gamepads and joysticks, for the shared System 21 host (s21_host.h): a flight
 * stick (the C68's A-D channels 1 = roll, 2 = pitch), a throttle (channel 3), the trigger (SHOOT1) and missile (SHOOT2) buttons
 * -- the two the game's SWITCH TEST lists --, coin, start, the Test switch (a TOGGLE, F2) and the Service button. Every row is bound on the Controls page (engine/twin_stick.c): a key, a gamepad
 * button or stick, or any joystick's axis, hat or button. MAME's ranges (INPUT_PORTS_START( aircomb )): stick X 0x40..0xC0, stick Y
 * 0x08..0xF8, throttle 0x40..0xC0, each centred at 0x80; a held key ramps the axis (PORT_KEYDELTA) and the stick and throttle spring
 * back when released, an axis sets it directly. Measured in the game: stick X low rolls left; stick Y 0x08 (the stick pushed forward)
 * dives, 0xF8 climbs (MAME: "reversed AD stick Y ... is correct"); the throttle's LOW end is faster (held at 0xC0 the speed fell from
 * 378 to 162 in level flight), 0x80 cruises.
 */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <math.h>
#include "eng_cfg.h"
#include "eng_ui.h"
#include "twin_stick.h"
#include "s21_host.h"
#include "s21_board.h"
#include "s21_io.h"

/* the Controls page's rows (twin_stick.h: the eight directions first; the right stick's up / down is the throttle) */
enum { AC_GUN = TS_NDIR, AC_MISSILE, AC_COIN, AC_START, AC_SERVICE, AC_NCTL };
static const ts_def ac_ctl[AC_NCTL] = {
    [TS_L_UP]    = { "Stick forward (dive)", "stick_up",    "Up",    "-lefty" },  [TS_L_DOWN]  = { "Stick back (climb)", "stick_down", "Down",  "+lefty" },
    [TS_L_LEFT]  = { "Stick left",           "stick_left",  "Left",  "-leftx" },  [TS_L_RIGHT] = { "Stick right",        "stick_right", "Right", "+leftx" },
    [TS_R_UP]    = { "Throttle up",          "throttle_up", "A",     "-righty,+righttrigger" }, [TS_R_DOWN]  = { "Throttle down",      "throttle_down", "Z",   "+righty,+lefttrigger" },
    [TS_R_LEFT]  = { "(not used)",           "unused_left", NULL,    NULL },      [TS_R_RIGHT] = { "(not used)",         "unused_right", NULL,   NULL },
    [AC_GUN]     = { "Trigger (gun)", "gun",     "Left Ctrl,Space", "a,rightshoulder" },
    [AC_MISSILE] = { "Missile",       "missile", "Left Alt,X",      "b,leftshoulder" },
    [AC_COIN]    = { "Coin",          "coin",    "5",               "back" },
    [AC_START]   = { "Start",         "start",   "1,Return",        "start" },
    [AC_SERVICE] = { "Service button", "service", "9",              NULL },
};
/* the cabinet's port bits (MAME aircomb, active low): MCUH SHOOT1 0x20 / SHOOT2 0x08 (MAME's buttons 3-6 -- 0x02 0x01 0x10 0x04 --
 * are not on the SWITCH TEST page), MCUB start, MCUC coin / service */
static const uint8_t btn_bit[2] = { 0x20, 0x08 };

static void cfg_save(const char *k, const char *v) { eng_cfg_set(k, v); }
static int test_on, test_prev;
static int pitch_inv, roll_inv;                         /* Invert pitch / Invert roll (pitch_invert / roll_invert in the cfg): keys, pad, joystick */
static int axis[3] = { 0x80, 0x80, 0x80 };              /* an1 stick X, an2 stick Y, an3 throttle */
static const int lo[3] = { 0x40, 0x08, 0x40 }, hi[3] = { 0xC0, 0xF8, 0xC0 };

void s21_input_init(void)
{
    SDL_InitSubSystem(SDL_INIT_GAMECONTROLLER | SDL_INIT_JOYSTICK);
    ts_init(ac_ctl, AC_NCTL, cfg_save);
    ts_load_from(eng_cfg_get);
    pitch_inv = eng_cfg_int("pitch_invert", 0) != 0;
    roll_inv = eng_cfg_int("roll_invert", 0) != 0;
}
void s21_input_event(const SDL_Event *e) { ts_event(e); }

/* a key ramps the axis 12 counts a frame toward its end; released, it springs back to the centre */
static void ramp(int i, int dec, int inc)
{
    const int c = 0x80, step = 12;
    int *v = &axis[i];
    if (dec && !inc) *v = *v - step < lo[i] ? lo[i] : *v - step;
    else if (inc && !dec) *v = *v + step > hi[i] ? hi[i] : *v + step;
    else if (*v < c) *v = *v + step > c ? c : *v + step;
    else if (*v > c) *v = *v - step < c ? c : *v - step;
}

static s21_inputs base_in(void)
{
    s21_inputs in; s21_io_default_inputs(&in);
    in.an[0] = 0xFF;                                     /* AN0 and AN4..7 are not connected (MAME: IP_ACTIVE_LOW unused) */
    for (int i = 0; i < 3; i++) in.an[1 + i] = 0x80;
    in.dsw = (uint8_t)((in.dsw & ~1) | 1);               /* DSW1 is not the test switch on this game: off */
    return in;
}

void s21_input_update(void)
{
    SDL_GameControllerUpdate();
    static const int lev[3][2] = { { TS_L_LEFT, TS_L_RIGHT }, { TS_L_UP, TS_L_DOWN }, { TS_R_UP, TS_R_DOWN } };
    s21_inputs in = base_in();
    for (int i = 0; i < 3; i++) {
        bool dig; double a = ts_lever(lev[i][0], lev[i][1], &dig);   /* -1 (up / left) .. +1 (down / right) */
                                                                     /* the throttle: up = faster = the LOW end */
        if ((i == 0 && roll_inv) || (i == 1 && pitch_inv)) a = -a;   /* Invert roll / pitch: every source of that axis */
        ramp(i, dig && a < 0, dig && a > 0);
        int v = axis[i];
        if (!dig && a != 0) {                                        /* an axis out of its deadzone sets the channel */
            v = 0x80 + (int)lround(a * (a < 0 ? 0x80 - lo[i] : hi[i] - 0x80));
            v = v < lo[i] ? lo[i] : v > hi[i] ? hi[i] : v;
        }
        in.an[1 + i] = (uint8_t)v;
    }
    uint8_t h = 0xFF;
    for (int b = 0; b < 2; b++) if (ts_held(AC_GUN + b)) h &= (uint8_t)~btn_bit[b];
    in.mcuh = h;
    in.mcub = (uint8_t)(0xFF & ~(ts_held(AC_START) ? 0x80 : 0));
    const int test = SDL_GetKeyboardState(NULL)[SDL_SCANCODE_F2];
    if (test && !test_prev) { test_on = !test_on; fprintf(stderr, "[INPUT] test switch %s\n", test_on ? "ON" : "OFF"); }
    test_prev = test;
    /* the operator test mode: Air Combat's DSW1 is not the test switch (MAME), the "Service Button" toggle MCUC 0x40 is */
    in.mcuc = (uint8_t)(0xFF & ~(ts_held(AC_COIN) ? 0x20 : 0) & ~(ts_held(AC_SERVICE) ? 0x80 : 0) & ~(test_on ? 0x40 : 0));
    { static s21_inputs prev; static int log = -1; if (log < 0) log = getenv("CS_INLOG") != NULL;   /* CS_INLOG=1: every change of the ports */
      if (log && memcmp(&prev, &in, sizeof in)) { fprintf(stderr, "[INPUT] b %02X c %02X h %02X dsw %02X an %02X %02X %02X\n", in.mcub, in.mcuc, in.mcuh, in.dsw, in.an[1], in.an[2], in.an[3]); prev = in; } }
    s21_io_set_inputs(&in);
}

void s21_input_set_test(int on) { if (test_on != !!on) fprintf(stderr, "[INPUT] test switch %s\n", on ? "ON" : "OFF"); test_on = !!on; }

void s21_input_neutral(void)
{
    s21_inputs in = base_in();
    if (test_on) in.mcuc &= (uint8_t)~0x40;
    for (int i = 0; i < 3; i++) axis[i] = 0x80;
    s21_io_set_inputs(&in);
}

/* the Controls page: every control (twin_stick.c), the axis deadzone, the Test switch, a reset */
enum { P_PITCH = AC_NCTL, P_ROLL, P_DEADZONE, P_TEST, P_RESET, P_N };
static int nrows(void) { return P_N; }
static bool has_value(int r) { return r != P_RESET; }
static bool capture_cb(const SDL_Event *e, void *u) { (void)u; return ts_capture_event(e); }
static void text(int r, char *l, size_t ln, char *v, size_t vn)
{
    if (r < AC_NCTL) { snprintf(l, ln, "%s", ts_label(r)); ts_value_text(r, v, vn); return; }
    switch (r) {
    case P_PITCH: snprintf(l, ln, "Invert pitch"); snprintf(v, vn, "%s", pitch_inv ? "ON (stick back dives)" : "OFF (stick forward dives)"); break;
    case P_ROLL: snprintf(l, ln, "Invert roll"); snprintf(v, vn, "%s", roll_inv ? "ON" : "OFF"); break;
    case P_DEADZONE: snprintf(l, ln, "Stick deadzone"); snprintf(v, vn, "%d%%", ts_deadzone()); break;
    case P_TEST: snprintf(l, ln, "Test switch"); snprintf(v, vn, "%s (F2)", test_on ? "ON" : "OFF"); break;
    default: snprintf(l, ln, "Reset all controls"); snprintf(v, vn, "Enter: every row above back to its defaults"); break;
    }
}
static void change(int r, int dir)
{
    if (r < AC_NCTL) {
        ts_change(r, dir);
        if (dir == 0) eng_ui_capture_input(capture_cb, NULL);
        return;
    }
    switch (r) {
    case P_PITCH: pitch_inv = !pitch_inv; eng_cfg_set_int("pitch_invert", pitch_inv); break;
    case P_ROLL: roll_inv = !roll_inv; eng_cfg_set_int("roll_invert", roll_inv); break;
    case P_DEADZONE: { int v = ts_deadzone() + (dir ? dir : 1) * 5; if (!dir && v > 50) v = 0; ts_set_deadzone(v); break; }   /* Enter cycles */
    case P_TEST: test_on = !test_on; fprintf(stderr, "[INPUT] test switch %s\n", test_on ? "ON" : "OFF"); break;
    default: if (dir == 0) for (int c = 0; c < AC_NCTL; c++) ts_change(c, +1); break;
    }
}
static void notes(void (*line)(const char *fmt, ...))
{
    line("Enter on a row, then press a key or button, push a hat or move a stick (Esc cancels).");
    line("Arrows fly (Up dives), A / Z throttle, Ctrl or Space trigger, Alt or X missile, 5 coin (four a credit), 1 start, F2 test.");
    line("Left clears a row, Right puts its defaults back.");
}
static const eng_ui_page page = { "Controls", 640, 170, 20, nrows, has_value, NULL, text, change, notes };
const eng_ui_page *s21_input_page(void) { return &page; }

/* no developer pages on this game (Cyber Sled's src/board/s21_debug.c and src/host/s21_debug_page.c are its own) */
const eng_ui_page *s21_extra_page(void) { return NULL; }
