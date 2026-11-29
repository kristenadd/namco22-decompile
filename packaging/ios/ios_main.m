/* ios_main.m -- the start of every game's iOS app (packaging/ios/).
 *
 * main() hands over to SDL's UIKit start-up, which calls ios_sdl_main() below on the main thread. That:
 *   1. makes the app's Documents folder the game's folder: roms/ (the player's MAME zips), extracted/ (the chips the game
 *      unpacks from them on its first start), settings, scores. Documents is visible in the Files app
 *      (On My iPhone > <game>), so zips can be dropped into roms/ there too;
 *   2. sets the audio session (SDL: "soloambient": the game's sound stops other audio and follows the silent switch)
 *      and the screen (landscape, home indicator dimmed);
 *   3. while the ROMs are not in place, shows the import screen: a document picker (Files, iCloud Drive, AirDrop'd
 *      downloads ...) copies the chosen zips into roms/. Nothing is downloaded, and the app ships no game data;
 *   4. sets up the touch controls (ios_touch.c) and runs the game's own main() (renamed namco_game_main by ios_prefix.h)
 *      with the arguments the desktop launcher gives it (Info.plist NamcoArgs). The game unpacks the zips itself
 *      (engine/romzip.c) exactly as the Windows and Linux builds do. If it still finds no usable ROMs, the import
 *      screen comes back with what it said.
 * The app uses the UIScene life cycle (iOS 27 requires it): NamcoSceneDelegate below only records the scene, and
 * SDL's windows are put in it (packaging/ios/patch_sdl2.py). SDL still hears about going to the background and back
 * from UIKit's application notifications.
 * Per-game values come from Info.plist (written by packaging/ios/CMakeLists.txt): NamcoZips, NamcoExtraZips, NamcoArgs,
 * NamcoEnv, NamcoTouchLayout. */
#define NAMCO_IOS_SHIM_IMPL
#define SDL_MAIN_HANDLED
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <SDL2/SDL.h>
#include <SDL2/SDL_main.h>
#include <sys/stat.h>
#include <unistd.h>
#include <dirent.h>
#include "ios_layer.h"

int namco_game_main(int argc, char *argv[]);

static NSString *docs_dir(void)
{
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

static NSArray<NSString *> *plist_list(NSString *key)
{
    id v = [NSBundle.mainBundle objectForInfoDictionaryKey:key];
    return [v isKindOfClass:NSArray.class] ? v : @[];
}

static BOOL has_zip(NSString *name)
{
    NSString *p = [[docs_dir() stringByAppendingPathComponent:@"roms"] stringByAppendingPathComponent:name];
    return [NSFileManager.defaultManager fileExistsAtPath:p];
}

/* the ROMs are in place: the game has unpacked them before (extracted/ has files), or every zip it needs is in roms/ */
static BOOL roms_ready(void)
{
    NSArray *ex = [NSFileManager.defaultManager contentsOfDirectoryAtPath:[docs_dir() stringByAppendingPathComponent:@"extracted"] error:nil];
    if (ex.count > 0) return YES;
    for (NSString *z in plist_list(@"NamcoZips")) if (!has_zip(z)) return NO;
    return YES;
}

/* ---- the window scene -------------------------------------------------------------------------------------------- */

static UIWindowScene *g_scene;

UIWindowScene *namco_sdl_window_scene(void) { return g_scene; }      /* SDL's windows join it (patch_sdl2.py) */

@interface NamcoSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (strong, nonatomic) UIWindow *window;
@end
@implementation NamcoSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options
{
    if ([scene isKindOfClass:UIWindowScene.class]) g_scene = (UIWindowScene *)scene;
}
@end

/* ---- the import screen ----------------------------------------------------------------------------------------- */

@interface NamcoImportController : UIViewController <UIDocumentPickerDelegate>
@property (nonatomic) BOOL finished;
@property (nonatomic, copy) NSString *problem;
@end

@implementation NamcoImportController {
    UILabel *_status;
    UIButton *_play;
}

- (UIButton *)button:(NSString *)title action:(SEL)action filled:(BOOL)filled
{
    UIButtonConfiguration *c = filled ? UIButtonConfiguration.filledButtonConfiguration : UIButtonConfiguration.tintedButtonConfiguration;
    c.title = title;
    c.buttonSize = UIButtonConfigurationSizeLarge;
    UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    NSString *title = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"Game";

    UILabel *head = [UILabel new];
    head.text = title;
    head.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];

    UILabel *body = [UILabel new];
    body.numberOfLines = 0;
    body.textColor = UIColor.secondaryLabelColor;
    NSArray *zips = plist_list(@"NamcoZips");
    body.text = [NSString stringWithFormat:
        @"%@ needs its ROMs: the MAME ROM set%@ %@. No game data comes with this app.\n\n"
        @"Tap Import and choose the zip%@ from Files or iCloud Drive. You can also copy them into this app's \"roms\" "
        @"folder in the Files app (On My %@ > %@ > roms).",
        title, zips.count > 1 ? @"s" : @"", [zips componentsJoinedByString:@" and "], zips.count > 1 ? @"s" : @"",
        UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? @"iPad" : @"iPhone", title];

    _status = [UILabel new];
    _status.numberOfLines = 0;
    _status.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightRegular];

    UIButton *import = [self button:@"Import ROM zips…" action:@selector(importZips) filled:NO];
    _play = [self button:@"Play" action:@selector(play) filled:YES];

    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[ import, _play ]];
    buttons.spacing = 16;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ head, body, _status, buttons ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 18;
    stack.alignment = UIStackViewAlignmentLeading;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [self.view addSubview:scroll];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:g.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:28],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-28],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:32],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-32],
    ]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh)
                                               name:UIApplicationDidBecomeActiveNotification object:nil];
    [self refresh];
}

- (void)refresh
{
    NSMutableString *s = [NSMutableString string];
    if (self.problem.length) [s appendFormat:@"%@\n\n", self.problem];
    for (NSString *z in plist_list(@"NamcoZips")) [s appendFormat:@"%@  %@\n", has_zip(z) ? @"✓" : @"✗", z];
    for (NSString *z in plist_list(@"NamcoExtraZips")) if (has_zip(z)) [s appendFormat:@"✓  %@ (optional)\n", z];
    _status.text = s;
    _play.enabled = roms_ready();
}

- (void)importZips
{
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeZIP ] asCopy:YES];
    p.allowsMultipleSelection = YES;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *roms = [docs_dir() stringByAppendingPathComponent:@"roms"];
    [fm createDirectoryAtPath:roms withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableArray *failed = [NSMutableArray array];
    for (NSURL *u in urls) {
        NSURL *dest = [NSURL fileURLWithPath:[roms stringByAppendingPathComponent:u.lastPathComponent.lowercaseString]];
        [fm removeItemAtURL:dest error:nil];
        NSError *e = nil;
        if (![fm moveItemAtURL:u toURL:dest error:&e] && ![fm copyItemAtURL:u toURL:dest error:&e])
            [failed addObject:[NSString stringWithFormat:@"%@: %@", u.lastPathComponent, e.localizedDescription]];
    }
    self.problem = failed.count ? [failed componentsJoinedByString:@"\n"] : nil;
    [self refresh];
}

- (void)play { self.finished = YES; }
@end

/* shows the import screen in a window of its own over SDL's launch screen, and runs the main loop until Play */
static void run_import_screen(NSString *problem)
{
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:g_scene];
    NamcoImportController *c = [NamcoImportController new];
    c.problem = problem;
    w.rootViewController = c;
    w.windowLevel = UIWindowLevelNormal + 1;
    [w makeKeyAndVisible];
    while (!c.finished)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    w.hidden = YES;
    w.rootViewController = nil;
}

static int ios_sdl_main(int argc, char *argv[])
{
    (void)argc;
    /* SDL calls this right after launching; the scene connects a moment later. Windows need it: wait. */
    for (int i = 0; !g_scene && i < 400; i++)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = docs_dir();
    [fm createDirectoryAtPath:[docs stringByAppendingPathComponent:@"roms"] withIntermediateDirectories:YES attributes:nil error:nil];
    chdir(docs.fileSystemRepresentation);

    SDL_SetHint(SDL_HINT_AUDIO_CATEGORY, "soloambient");
    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
    SDL_SetHint(SDL_HINT_IOS_HIDE_HOME_INDICATOR, "2");
    SDL_SetHint(SDL_HINT_ACCELEROMETER_AS_JOYSTICK, "0");
    SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1");

    NSString *layout = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NamcoTouchLayout"] ?: @"pad";
    namco_ios_touch_init(layout.UTF8String);

    for (NSString *kv in plist_list(@"NamcoEnv")) {           /* the environment the desktop launcher sets (KEY=VALUE) */
        NSRange eq = [kv rangeOfString:@"="];
        if (eq.location != NSNotFound) setenv([kv substringToIndex:eq.location].UTF8String, [kv substringFromIndex:eq.location + 1].UTF8String, 1);
    }
    NSArray<NSString *> *args = plist_list(@"NamcoArgs");
    NSString *problem = nil;
    for (;;) {
        if (!roms_ready() || problem) run_import_screen(problem);
        char *gv[32]; int gc = 0;
        gv[gc++] = argv[0];
        for (NSString *a in args) if (gc < 31) gv[gc++] = strdup(a.UTF8String);
        gv[gc] = NULL;
        const int r = namco_game_main(gc, gv);
        /* the game returns 2 when its ROMs are missing or unusable (it has said why in a message box): try again */
        if (r == 2) {
            problem = @"The game could not use the ROMs in the roms folder. Check that they are the MAME sets it names, "
                      @"then import them again.";
            continue;
        }
        return r;
    }
}

int main(int argc, char *argv[])
{
    return SDL_UIKitRunApp(argc, argv, ios_sdl_main);
}

/* after each presented frame (ios_glue.c): commit Core Animation's pending changes now. The game's loop runs inside SDL's
 * start-up call and pumps the run loop only for an instant per frame, so the commit UIKit would make before the run loop
 * waits never comes, and with the scene life cycle nothing reaches the screen without it. */
void namco_ios_after_swap(void)
{
    [CATransaction flush];
}
