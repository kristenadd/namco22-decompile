/* TIME CRISIS 2'S OWN COPY of namco-2x-systems engine/eng_pad.h (copied 2026-10-05). TC2 is independent of the System 22 project: change it here. */
/* eng_pad.h -- what a game pad needs that no game's own table has (header only: every game includes it, no build change).
 *
 * THE STEAM DECK HAS NO KEYBOARD. Esc, F2 and 9 are out of reach, so every game gives the pad a way to the menu:
 *   R3 (right-stick click)        opens and closes it (each game's event loop)
 *   Start held for one second     the Deck's Menu button; a TAP is still the game's own Start (eng_pad_start_hold)
 * and the menu carries what the keyboard shortcuts do (Test mode, Service) -- see the File page of each game.
 */
#ifndef ENG_PAD_H
#define ENG_PAD_H
#include <SDL2/SDL.h>
#include <stdbool.h>
#include <string.h>

#define ENG_PAD_MENU_HINT "Menu: R3 (right stick click) or hold Start"

/* is this button held on ANY attached game controller? (the ones the game opened) */
static inline bool eng_pad_held(SDL_GameControllerButton b)
{
    for (int j = 0, n = SDL_NumJoysticks(); j < n; j++) {
        if (!SDL_IsGameController(j)) continue;
        SDL_GameController *c = SDL_GameControllerFromInstanceID(SDL_JoystickGetDeviceInstanceID(j));
        if (c && SDL_GameControllerGetButton(c, b)) return true;
    }
    return false;
}

/* call once per frame: true ONCE when Start has been held for `frames` frames in a row; false again until it is released */
static inline bool eng_pad_start_hold(int frames)
{
    static int n; static bool fired;
    if (!eng_pad_held(SDL_CONTROLLER_BUTTON_START)) { n = 0; fired = false; return false; }
    if (fired) return false;
    if (++n >= frames) { fired = true; return true; }
    return false;
}

/* the iOS build's on-screen touch controls are a virtual game controller of this name (packaging/ios/ios_touch.m): they show their
 * own MENU button, so the pad's menu hint is not for them */
static inline bool eng_pad_is_touch(int device_index)
{
    const char *nm = SDL_JoystickNameForIndex(device_index);
    return nm && !strcmp(nm, "Touch Controls");
}

/* are the touch controls there? (they are on screen when a game starts: the pad hint would only cover them) */
static inline bool eng_pad_touch_present(void)
{
    for (int j = 0, n = SDL_NumJoysticks(); j < n; j++) if (eng_pad_is_touch(j)) return true;
    return false;
}

/* is a game controller attached, for the on-screen hint? (not while the touch controls are, with their own MENU button) */
static inline bool eng_pad_present(void)
{
    if (eng_pad_touch_present()) return false;
    for (int j = 0, n = SDL_NumJoysticks(); j < n; j++) if (SDL_IsGameController(j)) return true;
    return false;
}
#endif
