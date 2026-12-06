#!/usr/bin/env python3
"""patch_sdl2.py SDL2_SOURCE_DIR -- SDL 2's UIKit windows, attached to the app's window scene (iOS 13+).

iOS 27 ends apps that do not use the UIScene life cycle, and SDL 2 (2.32) still makes its windows the pre-scene way:
UIWindow initWithFrame:, never shown in a scene. packaging/ios/ios_main.m declares the scene (Info.plist
UIApplicationSceneManifest), and this gives each window SDL makes (the game's, a message box's) that scene.
namco_sdl_window_scene() is in ios_main.m.

visionOS: SDL leaves spatial controllers (PlayStation VR2 Sense) alone. It would add each hand as a joystick of its own,
mapped by guesswork; packaging/ios/ios_vision.m reads both and makes them one game controller (and the light guns).
Idempotent: a patched file is left as it is.
"""
import os, sys

src = os.path.join(sys.argv[1], 'src', 'video', 'uikit')
MARK = '/* namco2x: window scene */'
DECL = MARK + '\n#import <UIKit/UIKit.h>\nextern UIWindowScene *namco_sdl_window_scene(void);\n'
SITES = {
    'SDL_uikitwindow.m':     ['uiwindow = [[SDL_uikitwindow alloc] initWithFrame:data.uiscreen.bounds];'],
    'SDL_uikitmessagebox.m': ['alertwindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];'],
}
for f, lines in SITES.items():
    p = os.path.join(src, f)
    s = open(p).read()
    if MARK in s:
        continue
    for l in lines:
        assert l in s, '%s: %r not found (another SDL version?)' % (f, l)
        var = l.split('=')[0].strip()
        s = s.replace(l, l + ' if (namco_sdl_window_scene()) %s.windowScene = namco_sdl_window_scene();' % var)
    i = s.index('#include "SDL_uikit')          # after SDL's own includes start, before any use
    s = s[:i] + DECL + s[i:]
    open(p, 'w').write(s)
    print('patched', f)

p = os.path.join(sys.argv[1], 'src', 'joystick', 'iphoneos', 'SDL_mfijoystick.m')
s = open(p).read()
MARK2 = '/* namco2x: no spatial controllers */'
if MARK2 not in s:
    at = 'static BOOL IOS_AddMFIJoystickDevice(SDL_JoystickDeviceItem *device, GCController *controller)\n{\n'
    assert s.count(at) == 1, 'SDL_mfijoystick.m: IOS_AddMFIJoystickDevice not found (another SDL version?)'
    i = s.index(at) + len(at)
    decl = s.index('\n\n', i) + 1                         # after the function's declarations (C89 style)
    s = s[:decl] + MARK2 + '''
#if TARGET_OS_VISION
    if (@available(visionOS 26.0, *)) {
        if ([controller.productCategory isEqualToString:GCProductCategorySpatialController]) {
            return FALSE;
        }
    }
#endif
''' + s[decl:]
    open(p, 'w').write(s)
    print('patched', os.path.basename(p))
