#!/usr/bin/env python3
"""patch_sdl2_vision.py SDL2_SOURCE_DIR -- SDL 2's UIKit video for visionOS (Apple Vision Pro; docs/APPLE.md).

SDL 2 (2.32) is written around UIScreen: its displays and display modes are screens, its windows are put on one, and it
reads the status bar's orientation. visionOS has none of those (SDL 3 has its own visionOS paths; SDL 2 does not build).
This keeps SDL 2's code and gives it, on visionOS only:
  * a stand-in for UIScreen / UIScreenMode (NamcoVisionScreen): one display the size of the app's window scene, scale 2,
    90 Hz, with one mode -- SDL's display code then works unchanged, and the window follows its scene as on an iPad;
  * the few phone-only calls (the status bar and its orientation, a window's screen, the interface idiom function)
    through macros that are the original expressions on iOS and harmless stand-ins on visionOS.
The same patched source builds for iOS exactly as before: every change is the original code there. Idempotent.
"""
import os, re, sys

src = os.path.join(sys.argv[1], 'src')
uk = os.path.join(src, 'video', 'uikit')
MARK = '/* namco2x: visionOS */'

COMPAT = MARK + r'''
#if TARGET_OS_VISION
@interface NamcoVisionScreenMode : NSObject
@property (nonatomic, readonly) CGSize size;
@property (nonatomic, readonly) CGFloat pixelAspectRatio;
@end
@interface NamcoVisionScreen : NSObject
+ (NamcoVisionScreen *)mainScreen;
+ (NSArray<NamcoVisionScreen *> *)screens;
@property (nonatomic, readonly) CGRect bounds;
@property (nonatomic, readonly) CGRect nativeBounds;
@property (nonatomic, readonly) CGFloat scale;
@property (nonatomic, readonly) CGFloat nativeScale;
@property (nonatomic, readonly) NSArray<NamcoVisionScreenMode *> *availableModes;
@property (nonatomic) NamcoVisionScreenMode *currentMode;            /* (setting it changes nothing) */
@property (nonatomic, readonly) NamcoVisionScreenMode *preferredMode;
@property (nonatomic, readonly) NSInteger maximumFramesPerSecond;
@end
#define UIScreen NamcoVisionScreen
#define UIScreenMode NamcoVisionScreenMode
#define UIScreenDidConnectNotification @"NamcoVisionScreenDidConnect"
#define UIScreenDidDisconnectNotification @"NamcoVisionScreenDidDisconnect"
#define NAMCO_SB_ORIENTATION UIInterfaceOrientationLandscapeRight
#define NAMCO_SB_ORIENTATION_NOTE @"NamcoVisionNoStatusBar"
#define NAMCO_SET_SB_HIDDEN(v) ((void)(v))
#define NAMCO_SET_SB_STYLE(v) ((void)(v))
#define NAMCO_WINDOW_SCREEN(w) ((void)(w), [NamcoVisionScreen mainScreen])
#define NAMCO_SET_WINDOW_SCREEN(w, s) ((void)(w), (void)(s))
#define NAMCO_SB_APPEARANCE_UPDATE(vc) ((void)(vc))
#else
#define NAMCO_SB_ORIENTATION [UIApplication sharedApplication].statusBarOrientation
#define NAMCO_SB_ORIENTATION_NOTE UIApplicationDidChangeStatusBarOrientationNotification
#define NAMCO_SET_SB_HIDDEN(v) ([UIApplication sharedApplication].statusBarHidden = (v))
#define NAMCO_SET_SB_STYLE(v) ([UIApplication sharedApplication].statusBarStyle = (v))
#define NAMCO_WINDOW_SCREEN(w) ((w).screen)
#define NAMCO_SET_WINDOW_SCREEN(w, s) [(w) setScreen:(s)]
#define NAMCO_SB_APPEARANCE_UPDATE(vc) [(vc) setNeedsStatusBarAppearanceUpdate]
#endif
'''

IMPL = '\n' + MARK + r'''
#if TARGET_OS_VISION
/* the app's one window scene stands for the screen: its size (points), at the headset's scale */
static CGRect namco_vision_scene_bounds(void)
{
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) {
            CGRect b = ((UIWindowScene *)s).coordinateSpace.bounds;
            if (b.size.width > 0 && b.size.height > 0) return CGRectMake(0, 0, b.size.width, b.size.height);
        }
    }
    return CGRectMake(0, 0, 1280, 960);
}
@implementation NamcoVisionScreenMode
- (CGSize)size { CGRect b = namco_vision_scene_bounds(); return CGSizeMake(b.size.width * 2, b.size.height * 2); }
- (CGFloat)pixelAspectRatio { return 1.0; }
@end
@implementation NamcoVisionScreen
+ (NamcoVisionScreen *)mainScreen
{
    static NamcoVisionScreen *s;
    if (!s) s = [[NamcoVisionScreen alloc] init];
    return s;
}
+ (NSArray<NamcoVisionScreen *> *)screens { return @[ [NamcoVisionScreen mainScreen] ]; }
- (CGRect)bounds { return namco_vision_scene_bounds(); }
- (CGRect)nativeBounds { CGRect b = namco_vision_scene_bounds(); return CGRectMake(0, 0, b.size.width * 2, b.size.height * 2); }
- (CGFloat)scale { return 2.0; }
- (CGFloat)nativeScale { return 2.0; }
- (NamcoVisionScreenMode *)currentMode
{
    static NamcoVisionScreenMode *m;
    if (!m) m = [[NamcoVisionScreenMode alloc] init];
    return m;
}
- (void)setCurrentMode:(NamcoVisionScreenMode *)m { (void)m; }
- (NamcoVisionScreenMode *)preferredMode { return self.currentMode; }
- (NSArray<NamcoVisionScreenMode *> *)availableModes { return @[ self.currentMode ]; }
- (NSInteger)maximumFramesPerSecond { return 90; }
@end
#endif
'''

# (file, old, new): every old must be found unless the file is already patched
EDITS = [
    ('SDL_uikitvideo.h', '#include <UIKit/UIKit.h>\n', '#include <UIKit/UIKit.h>\n' + COMPAT),
    ('SDL_uikitmodes.m', None, IMPL),          # appended
]
# expression rewrites, every .m in video/uikit (each is the original on iOS)
SUBS = [
    (r'\[UIApplication sharedApplication\]\.statusBarOrientation', 'NAMCO_SB_ORIENTATION'),
    (r'UIApplicationDidChangeStatusBarOrientationNotification', 'NAMCO_SB_ORIENTATION_NOTE'),
    (r'(?:UIApplication\.sharedApplication|\[UIApplication sharedApplication\])\.statusBarHidden = ([^;]+);', r'NAMCO_SET_SB_HIDDEN(\1);'),
    (r'(?:UIApplication\.sharedApplication|\[UIApplication sharedApplication\])\.statusBarStyle = ([^;]+);', r'NAMCO_SET_SB_STYLE(\1);'),
    (r'\[(\w+) setScreen:([^\]]+)\];', r'NAMCO_SET_WINDOW_SCREEN(\1, \2);'),
    (r'(?<![\w.])((?:windata|data)\.uiwindow|self|uiwindow|window)\.screen\b', r'NAMCO_WINDOW_SCREEN(\1)'),
    (r'UI_USER_INTERFACE_IDIOM\(\)', '[UIDevice currentDevice].userInterfaceIdiom'),
    (r'\[(\w+) setNeedsStatusBarAppearanceUpdate\];', r'NAMCO_SB_APPEARANCE_UPDATE(\1);'),
]

changed = []
for f, old, new in EDITS:
    p = os.path.join(uk, f)
    s = open(p).read()
    if MARK in s:
        continue
    if old is None:
        s += new
    else:
        assert s.count(old) == 1, '%s: %r not found (another SDL version?)' % (f, old)
        s = s.replace(old, new)
    open(p, 'w').write(s)
    changed.append(f)

for f in sorted(os.listdir(uk)):
    if not f.endswith('.m'):
        continue
    p = os.path.join(uk, f)
    s = open(p).read()
    t = s
    for pat, rep in SUBS:
        t = re.sub(pat, rep, t)
    if t != s:
        open(p, 'w').write(t)
        changed.append(f)

p = os.path.join(src, 'misc', 'ios', 'SDL_sysurl.m')        # SDL 2 names visionOS SDL_PLATFORM_VISIONOS here, which it never defines
s = open(p).read()
if '#ifndef SDL_PLATFORM_VISIONOS' in s:
    open(p, 'w').write(s.replace('#ifndef SDL_PLATFORM_VISIONOS', '#if !TARGET_OS_VISION  ' + MARK))
    changed.append('SDL_sysurl.m')

p = os.path.join(sys.argv[1], 'cmake', 'sdlchecks.cmake')  # HIDAPI's Apple back end (and with it the virtual joysticks) on visionOS too
s = open(p).read()
old = '      if(IOS OR TVOS)\n        list(APPEND SOURCE_FILES ${SDL2_SOURCE_DIR}/src/hidapi/ios/hid.m)'
if old in s:
    open(p, 'w').write(s.replace(old, old.replace('IOS OR TVOS', 'IOS OR TVOS OR VISIONOS')))
    changed.append('sdlchecks.cmake')

for f in changed:
    print('patched', f)
