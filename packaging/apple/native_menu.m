/* native_menu.m -- the games' menu drawn with the platform's own controls on macOS and iOS (eng_ui.h: "A NATIVE FRONT END").
 *
 * Nothing here knows a setting: the pages, their rows, labels, values, what is enabled and what a change does all come from
 * the game's own menu (engine/eng_ui.c, tc2/src/eng/eng_ui.c, Rave Racer's raverace/src/rr_ui.c) through eng_ui_npages /
 * eng_ui_page_at, the same tables of callbacks the desktop menu draws. A row upstream adds is here at once.
 *
 * How a row is shown, from what the page says about it:
 *   an action (has_value false)              a button (File > Resume / Restart / Exit, "Reset" rows, ...)
 *   a value that reads ON / OFF ...          a switch (the rest of the text under the label)
 *   a slider (eng_ui_row_slider)             a slider (Volume, the mixer, Brightness)
 *   a list (eng_ui_row_list)                 a list to pick from (Display > Resolution)
 *   any other value                          the value with previous / next buttons; clicking the row is the game's Enter
 *   a page's notes                           its footer text
 * Binding a control ("press a key"): the game's own capture runs (eng_ui_capturing); a prompt waits for it.
 *
 * iOS: a sheet like the Settings app -- Resume / Restart / Exit at the top, then one row per page. macOS: a Settings window
 * (pages in a sidebar), opened by Esc or Settings... (Cmd-,) and closed by Esc, its close box or Resume; the game's actions
 * are also in a Game menu in the menu bar. A pad steers both (eng_ui_event hands its buttons here as namco_native_menu_nav). */
#include <TargetConditionals.h>
#include <SDL2/SDL.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include "eng_ui.h"

#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#else
#import <Cocoa/Cocoa.h>
#endif

/* ---- Apple Vision Pro: a page of its own, "3D" ---------------------------------------------------------------------------
 * Stereo 3D and its depth are the platform's (packaging/ios/ios_vision.m keeps them), not a game's, so the page is added here,
 * after the game's own: the calls below stand in for eng_ui_npages / eng_ui_page_at and the slider calls in this file. */
#if TARGET_OS_VISION
bool namco_vision_stereo_on(void);
void namco_vision_stereo_set(bool on);
int  namco_vision_stereo_depth(void);                  /* 0..100 */
void namco_vision_stereo_set_depth(int v);
bool namco_vision_stereo_possible(void);               /* the game draws its 3D on the GPU (not System 23's software picture) */
static int  v3d_rows(void) { return 2; }
static bool v3d_enabled(int r) { return r == 0 || namco_vision_stereo_on(); }
static void v3d_text(int r, char *l, size_t ln, char *v, size_t vn)
{
    if (r == 0) { snprintf(l, ln, "Stereo 3D"); snprintf(v, vn, "%s", namco_vision_stereo_on() ? "ON" : "OFF"); }
    else { snprintf(l, ln, "Depth"); snprintf(v, vn, "%d%%", namco_vision_stereo_depth()); }
}
static void v3d_change(int r, int dir)
{
    if (r == 0) namco_vision_stereo_set(!namco_vision_stereo_on());
    else { int d = namco_vision_stereo_depth() + (dir ? dir * 10 : 10); namco_vision_stereo_set_depth(d > 100 ? (dir ? 100 : 0) : d < 0 ? 0 : d); }
}
static void v3d_notes(void (*line)(const char *fmt, ...))
{
    if (namco_vision_stereo_possible()) {
        line("The 3D is drawn a second time for the right eye, each polygon moved by its depth, so the scene goes back behind the window. "
             "The text and the 2D layers stay on the window's surface. Depth is how far apart the eyes' views of distant things are.");
        line("The menu is shown flat: the 3D comes back when it closes.");
    } else
        line("This game draws its picture in software here, so both eyes see the same picture.");
}
static const eng_ui_page v3d_page = { .name = "3D", .nrows = v3d_rows, .enabled = v3d_enabled, .text = v3d_text,
                                      .change = v3d_change, .notes = v3d_notes };
static int v3d_npages(void) { return eng_ui_npages() + 1; }
static const eng_ui_page *v3d_page_at(int i) { return i == eng_ui_npages() ? &v3d_page : eng_ui_page_at(i); }
static bool v3d_notes_text(int p) { return p == eng_ui_npages() || eng_ui_page_notes_text(p); }
static bool v3d_slider(int p, int r, int *lo, int *hi, int *v)
{
    if (p != eng_ui_npages()) return eng_ui_row_slider(p, r, lo, hi, v);
    if (r != 1) return false;
    *lo = 0; *hi = 100; *v = namco_vision_stereo_depth(); return true;
}
static void v3d_slider_set(int p, int r, int v) { if (p != eng_ui_npages()) eng_ui_row_slider_set(p, r, v); else if (r == 1) namco_vision_stereo_set_depth(v); }
#define eng_ui_npages v3d_npages
#define eng_ui_page_at v3d_page_at
#define eng_ui_page_notes_text v3d_notes_text
#define eng_ui_row_slider v3d_slider
#define eng_ui_row_slider_set v3d_slider_set
#endif

/* ---- what a row is ---------------------------------------------------------------------------------------------- */
typedef enum { R_ACTION, R_SWITCH, R_SLIDER, R_LIST, R_VALUE } rkind;
typedef struct { NSString *label, *value, *detail; rkind kind; bool enabled, on, stepped; int lo, hi, v; } rinfo;   /* stepped: Left/Right change it (else Enter) */

static NSString *str(const char *s) { return [NSString stringWithUTF8String:s ? s : ""] ?: @""; }

/* "[####------] text": the desktop's bar, as dots */
static NSString *pretty(NSString *v)
{
    if (v.length > 2 && [v hasPrefix:@"["]) {
        NSRange close = [v rangeOfString:@"]"];
        if (close.location != NSNotFound && close.location > 1) {
            NSString *bar = [v substringWithRange:NSMakeRange(1, close.location - 1)];
            if ([[bar stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"#-"]] length] == 0) {
                NSMutableString *dots = [NSMutableString string];
                for (NSUInteger i = 0; i < bar.length; i++) [dots appendString:[bar characterAtIndex:i] == '#' ? @"●" : @"○"];
                NSString *rest = [[v substringFromIndex:close.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                return rest.length ? [NSString stringWithFormat:@"%@  %@", dots, rest] : dots;
            }
        }
    }
    return v;
}

static NSString *screen_words(NSString *t)
{
    t = [t stringByReplacingOccurrencesOfString:@"fill the window" withString:@"fill the screen"];
    return [t stringByReplacingOccurrencesOfString:@"Fill the window" withString:@"Fill the screen"];
}

static rinfo row_info(int p, int r)
{
    const eng_ui_page *pg = eng_ui_page_at(p);
    rinfo ri = { 0 };
    char l[160] = "", v[200] = "";
    pg->text(r, l, sizeof l, v, sizeof v);
    ri.label = [str(l) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    ri.value = [str(v) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    ri.enabled = pg->enabled ? pg->enabled(r) : true;
    const bool val = pg->has_value ? pg->has_value(r) : true;
    if (eng_ui_row_slider(p, r, &ri.lo, &ri.hi, &ri.v)) ri.kind = R_SLIDER;
    else if (eng_ui_row_list(p, r) > 0) ri.kind = R_LIST;
    else if (!ri.value.length) ri.kind = R_ACTION;
    else {
        NSString *u = ri.value;
        const bool on = [u isEqualToString:@"ON"] || [u hasPrefix:@"ON "] || [u hasPrefix:@"ON("];
        const bool off = [u isEqualToString:@"OFF"] || [u hasPrefix:@"OFF "] || [u hasPrefix:@"OFF("];
        if (on || off) {                                   /* an ON / OFF row, a value or an action that toggles: a switch */
            ri.kind = R_SWITCH; ri.on = on;
            NSString *rest = [[u substringFromIndex:on ? 2 : 3] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ()"]];
            ri.detail = rest.length ? rest : nil;
        } else ri.kind = val ? R_VALUE : R_ACTION;
    }
    ri.stepped = val;
    ri.value = pretty(ri.value);
#if TARGET_OS_IPHONE                                   /* a phone has a screen, not a window */
    ri.label = screen_words(ri.label); ri.value = screen_words(ri.value); ri.detail = screen_words(ri.detail);
#endif
    return ri;
}

/* notes(line) takes a C variadic function: one that collects into a buffer */
static NSMutableArray<NSString *> *g_lines;
static void note_line(const char *fmt, ...)
{
    char b[512];
    va_list ap; va_start(ap, fmt); vsnprintf(b, sizeof b, fmt, ap); va_end(ap);
    [g_lines addObject:str(b)];
}
static NSString *notes_of(int p)
{
    const eng_ui_page *pg = eng_ui_page_at(p);
    if (!pg || !pg->notes || !eng_ui_page_notes_text(p)) return nil;
    g_lines = [NSMutableArray array];
    pg->notes(note_line);
    NSMutableArray *keep = [NSMutableArray array];
    for (NSString *s in g_lines) { NSString *t = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]; if (t.length) [keep addObject:t]; }
    return keep.count ? [keep componentsJoinedByString:@"\n"] : nil;
}

/* a page whose rows are all actions (File: Resume / Restart / Exit) is shown as buttons, not as a page of its own */
static bool page_is_actions(int p)
{
    const eng_ui_page *pg = eng_ui_page_at(p);
    if (!pg) return false;
    const int n = pg->nrows();
    if (!n) return false;
    for (int r = 0; r < n; r++) if (row_info(p, r).kind != R_ACTION) return false;
    return true;
}

/* THE CABINET'S TEST SWITCH AND SERVICE BUTTON, wherever the game's menu has them: "Test mode" (ON / OFF in the value or in the
 * label), Cyber Sled's "Test switch"; "Service button" (a press -- or, Cyber Sled, a binding row: its pad's LB is the button) */
static bool is_test_label(NSString *l) { return [l hasPrefix:@"Test mode"] || [l hasPrefix:@"Test switch"]; }
static bool is_service_label(NSString *l) { return [l hasPrefix:@"Service button"]; }
static bool is_restart_label(NSString *l) { return [l hasPrefix:@"Restart"]; }
static bool is_exit_label(NSString *l) { return [l isEqualToString:@"Exit"]; }
static bool find_row(bool (*is)(NSString *), int *page, int *row)
{
    for (int p = 0; p < eng_ui_npages(); p++) {
        const eng_ui_page *pg = eng_ui_page_at(p);
        for (int r = 0; pg && r < pg->nrows(); r++) {
            char l[160] = "", v[200] = "";
            pg->text(r, l, sizeof l, v, sizeof v);
            if (is(str(l))) { *page = p; *row = r; return true; }
        }
    }
    return false;
}
static bool test_state(int p, int r)                   /* is the test switch on? */
{
    char l[160] = "", v[200] = "";
    eng_ui_page_at(p)->text(r, l, sizeof l, v, sizeof v);
    NSString *t = [NSString stringWithFormat:@"%s %s", l, v];
    return [t containsString:@": ON"] || [str(v) hasPrefix:@"ON"];
}
static void test_toggle(int p, int r)
{
    const eng_ui_page *pg = eng_ui_page_at(p);
    pg->change(r, (pg->has_value ? pg->has_value(r) : true) ? +1 : 0);
}
bool namco_menu_test_on(void) { int p, r; return find_row(is_test_label, &p, &r) && test_state(p, r); }
/* the Service button, pressed once: the game's own press row, else (a binding row: Cyber Sled) false -- the caller presses LB */
bool namco_menu_service(void)
{
    int p, r;
    if (!find_row(is_service_label, &p, &r)) return false;
    char l[160] = "", v[200] = "";
    eng_ui_page_at(p)->text(r, l, sizeof l, v, sizeof v);
    if (!strcmp(v, "press") || strstr(l, "(press)")) { eng_ui_page_at(p)->change(r, 0); return true; }
    return false;
}

/* the rows a page shows here. iOS: no window, so no Window mode / Window size / Resolution (the game draws at the screen's
 * size there); and no Exit (an iOS app is left with the Home gesture, it does not quit itself) */
static bool row_hidden(int p, int r)
{
#if TARGET_OS_IPHONE
    NSString *l = row_info(p, r).label;
    return [l isEqualToString:@"Window mode"] || [l isEqualToString:@"Window size"] || [l isEqualToString:@"Resolution"] ||
           [l isEqualToString:@"Exit"] ||
           is_test_label(l) ||                         /* the Test switch is on the first screen */
           is_service_label(l);                        /* the Service button is on the game's screen while Test is on (ios_touch.m) */
#else
    (void)p; (void)r; return false;
#endif
}
static NSArray<NSNumber *> *page_rows(int p)
{
    NSMutableArray *a = [NSMutableArray array];
    const eng_ui_page *pg = eng_ui_page_at(p);
    for (int r = 0; pg && r < pg->nrows(); r++) if (!row_hidden(p, r)) [a addObject:@(r)];
    return a;
}

static void do_change(int p, int r, int dir) { const eng_ui_page *pg = eng_ui_page_at(p); if (pg && r < pg->nrows()) pg->change(r, dir); }

static NSString *game_title(void)
{
    NSString *t = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"];
    if (t.length) return t;
    SDL_Window *w = SDL_GL_GetCurrentWindow();          /* run from a build folder, not an app: the game window's title */
    const char *wt = w ? SDL_GetWindowTitle(w) : NULL;
    return wt && *wt ? str(wt) : @"Game";
}

#if TARGET_OS_IPHONE
static NSString *page_symbol(NSString *name)
{
    NSString *n = name.lowercaseString;
    if ([n containsString:@"display"] || [n containsString:@"video"]) return @"display";
    if ([n containsString:@"audio"] || [n containsString:@"sound"]) return @"speaker.wave.2.fill";
    if ([n containsString:@"control"] || [n containsString:@"input"]) return @"gamecontroller.fill";
    if ([n containsString:@"online"] || [n containsString:@"net"]) return @"network";
    if ([n containsString:@"cabinet"]) return @"person.2.fill";
    if ([n containsString:@"subtitle"]) return @"captions.bubble.fill";
    if ([n containsString:@"record"]) return @"record.circle";
    if ([n containsString:@"debug"]) return @"ladybug.fill";
    if ([n containsString:@"level"] || [n containsString:@"course"]) return @"flag.checkered";
    if ([n isEqualToString:@"3d"]) return @"cube.transparent.fill";
    return @"slider.horizontal.3";
}
static UIColor *page_color(NSString *name)
{
    NSString *n = name.lowercaseString;
    if ([n containsString:@"display"]) return UIColor.systemBlueColor;
    if ([n containsString:@"audio"]) return UIColor.systemPinkColor;
    if ([n containsString:@"control"]) return UIColor.systemGreenColor;
    if ([n containsString:@"online"]) return UIColor.systemIndigoColor;
    if ([n containsString:@"cabinet"]) return UIColor.systemOrangeColor;
    if ([n containsString:@"subtitle"]) return UIColor.systemTealColor;
    return UIColor.systemGrayColor;
}
static UIImage *icon(NSString *name)
{
    /* a white symbol on a rounded coloured square, as the Settings app's rows */
    const CGFloat s = 29;
    UIGraphicsImageRenderer *g = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s, s)];
    return [g imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [page_color(name) setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, s, s) cornerRadius:7] fill];
        UIImage *sym = [[UIImage systemImageNamed:page_symbol(name) withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]
                        imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        const CGSize z = sym.size;
        [sym drawInRect:CGRectMake((s - z.width) / 2, (s - z.height) / 2, z.width, z.height)];
    }];
}

@class NMPageController;
static UINavigationController *g_nav;
static bool g_shown;
static NSTimer *g_timer;
static void menu_closed_by_user(void);

/* ---- one page (or, page -1, the top: the actions and the list of pages) ---- */
@interface NMPageController : UITableViewController <UIAdaptivePresentationControllerDelegate>
@property (nonatomic) int page;
@property (nonatomic) int listRow;          /* >= 0: this is the choice list of that row */
@property (nonatomic) NSIndexPath *focus;   /* a pad's selection */
- (void)refresh;
- (void)nav:(char)k;
@end

@implementation NMPageController {
    NSArray<NSNumber *> *_actionPages, *_pages;
    int _testPage, _testRow;                    /* the game's Test row (-1: none) */
    int _exitPage, _exitRow;                    /* a Restart made from Exit (-1: none), for a game whose menu has no Restart */
    BOOL _dragging;
    UIAlertController *_capture;
}

- (instancetype)initWithPage:(int)page list:(int)listRow
{
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    _page = page; _listRow = listRow;
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.cellLayoutMarginsFollowReadableWidth = YES;
    if (_page < 0) {
        self.title = game_title();                         /* the game's own Resume row is right there */
        if (!eng_ui_npages() || !page_is_actions(0))
            self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Resume" style:UIBarButtonItemStyleDone
                                                                                    target:self action:@selector(resume)];
    } else if (_listRow >= 0) {
        self.title = row_info(_page, _listRow).label;
    } else {
        self.title = str(eng_ui_page_at(_page)->name);
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Resume" style:UIBarButtonItemStyleDone
                                                                                target:self action:@selector(resume)];
    }
    [self scan];
}

- (void)resume { eng_ui_set_open(false); }

- (void)scan
{
    NSMutableArray *a = [NSMutableArray array], *p = [NSMutableArray array];
    for (int i = 0; i < eng_ui_npages(); i++) [page_is_actions(i) ? a : p addObject:@(i)];
    _actionPages = a; _pages = p;
    if (!find_row(is_test_label, &_testPage, &_testRow)) _testPage = _testRow = -1;
    /* every game gets a Restart: one whose menu has none (Rave Racer's runtime) restarts through its Exit -- iOS restarts a game
     * that quits after a restart was asked for (ios_main.m) */
    int rp, rr;
    if (_actionPages.count && !find_row(is_restart_label, &rp, &rr) && find_row(is_exit_label, &_exitPage, &_exitRow)) {}
    else _exitPage = _exitRow = -1;
}

- (void)refresh
{
    if (_dragging || self.tableView.isTracking) return;
    [self scan];
    [self.tableView reloadData];
    if (_focus && _focus.section < self.tableView.numberOfSections && _focus.row < [self.tableView numberOfRowsInSection:_focus.section])
        [self.tableView selectRowAtIndexPath:_focus animated:NO scrollPosition:UITableViewScrollPositionNone];
}

/* ---- the table ---- */
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv
{
    if (_page < 0) return (NSInteger)_actionPages.count + 1 + (_testPage >= 0);
    return 1;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    if (_page < 0) return s < (NSInteger)_actionPages.count ? (NSInteger)page_rows(_actionPages[s].intValue).count + (s == 0 && _exitPage >= 0) :
                          s == [self testSection] ? 1 : (NSInteger)_pages.count;
    if (_listRow >= 0) return eng_ui_row_list(_page, _listRow);
    return (NSInteger)page_rows(_page).count;
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s
{
    if (_page < 0 && s == [self pagesSection]) return @"Settings";
    return nil;
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s
{
    if (_page >= 0 && _listRow < 0) return notes_of(_page);
    if (_page < 0 && s == [self testSection]) return @"The cabinet's own test and settings menu. While it is on, a SERVICE button is on the game's screen.";
    if (_page < 0 && s == [self pagesSection]) return @"Changes apply at once and are saved.";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    UIListContentConfiguration *cfg;
    if ([self isMadeRestart:ip]) {                                           /* Restart, made from Exit */
        cfg = [UIListContentConfiguration cellConfiguration];
        cfg.text = @"Restart";
        cfg.textProperties.color = UIColor.tintColor;
        c.contentConfiguration = cfg;
        return c;
    }
    if (_page < 0 && ip.section == [self testSection]) {                     /* the Test switch */
        cfg = [UIListContentConfiguration cellConfiguration];
        cfg.text = @"Test Mode";
        c.contentConfiguration = cfg;
        UISwitch *sw = [UISwitch new];
        sw.on = test_state(_testPage, _testRow);
        [sw addTarget:self action:@selector(testSwitched:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (_page < 0 && ip.section == [self pagesSection]) {                    /* a page */
        const int p = _pages[ip.row].intValue;
        cfg = [UIListContentConfiguration valueCellConfiguration];
        cfg.text = str(eng_ui_page_at(p)->name);
        cfg.image = icon(cfg.text);
        c.contentConfiguration = cfg;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    if (_listRow >= 0) {                                                       /* a choice */
        char b[96]; bool on = false;
        eng_ui_row_list_item(_page, _listRow, (int)ip.row, b, sizeof b, &on);
        cfg = [UIListContentConfiguration cellConfiguration];
        cfg.text = str(b);
        c.contentConfiguration = cfg;
        c.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return c;
    }
    const int p = _page < 0 ? _actionPages[ip.section].intValue : _page, r = [self rowOf:ip];
    const rinfo ri = row_info(p, r);
    switch (ri.kind) {
    case R_ACTION: {
        cfg = [UIListContentConfiguration cellConfiguration];
        cfg.text = ri.label;
        const bool danger = [ri.label.lowercaseString hasPrefix:@"exit"] || [ri.label.lowercaseString hasPrefix:@"quit"];
        const bool primary = [ri.label.lowercaseString hasPrefix:@"resume"];
        cfg.textProperties.color = !ri.enabled ? UIColor.tertiaryLabelColor : danger ? UIColor.systemRedColor : UIColor.tintColor;
        if (primary) cfg.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        if (ri.value.length) cfg.secondaryText = ri.value;
        break; }
    case R_SWITCH: {
        cfg = [UIListContentConfiguration subtitleCellConfiguration];
        cfg.text = ri.label;
        cfg.secondaryText = ri.detail;
        UISwitch *sw = [UISwitch new];
        sw.on = ri.on; sw.enabled = ri.enabled; sw.tag = r;
        [sw addTarget:self action:@selector(switched:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        break; }
    case R_SLIDER: {
        cfg = [UIListContentConfiguration valueCellConfiguration];
        cfg.text = ri.label;
        cfg.secondaryText = ri.value;
        UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 200, 34)];
        sl.minimumValue = ri.lo; sl.maximumValue = ri.hi; sl.value = ri.v; sl.enabled = ri.enabled; sl.tag = r;
        [sl addTarget:self action:@selector(slid:) forControlEvents:UIControlEventValueChanged];
        [sl addTarget:self action:@selector(slideStart:) forControlEvents:UIControlEventTouchDown];
        [sl addTarget:self action:@selector(slideEnd:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        c.accessoryView = sl;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        break; }
    case R_LIST:
        cfg = [UIListContentConfiguration valueCellConfiguration];
        cfg.text = ri.label; cfg.secondaryText = ri.value;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        break;
    case R_VALUE: {
        cfg = [UIListContentConfiguration valueCellConfiguration];
        cfg.text = ri.label; cfg.secondaryText = ri.value;
        cfg.secondaryTextProperties.numberOfLines = 2;
        /* previous / next, as the desktop's arrows */
        UIStackView *st = [UIStackView new];
        st.spacing = 2;
        for (int d = -1; d <= 1; d += 2) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setImage:[UIImage systemImageNamed:d < 0 ? @"chevron.left.circle.fill" : @"chevron.right.circle.fill"
                             withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24]] forState:UIControlStateNormal];
            b.tag = r * 2 + (d > 0);
            b.enabled = ri.enabled;
            b.frame = CGRectMake(0, 0, 40, 40);
            [b.widthAnchor constraintEqualToConstant:40].active = YES;
            [b addTarget:self action:@selector(stepped:) forControlEvents:UIControlEventTouchUpInside];
            [st addArrangedSubview:b];
        }
        st.frame = CGRectMake(0, 0, 82, 40);
        c.accessoryView = st;
        break; }
    }
    if (!ri.enabled) { cfg.textProperties.color = UIColor.tertiaryLabelColor; c.selectionStyle = UITableViewCellSelectionStyleNone; }
    c.contentConfiguration = cfg;
    return c;
}

- (int)pageOf:(NSIndexPath *)ip { return _page < 0 ? _actionPages[ip.section].intValue : _page; }
- (BOOL)isMadeRestart:(NSIndexPath *)ip
{
    return _page < 0 && _exitPage >= 0 && ip.section == 0 && _actionPages.count &&
           ip.row == (NSInteger)page_rows(_actionPages[0].intValue).count;
}
- (NSInteger)testSection { return _testPage >= 0 ? (NSInteger)_actionPages.count : -1; }
- (NSInteger)pagesSection { return (NSInteger)_actionPages.count + (_testPage >= 0); }
- (void)testSwitched:(UISwitch *)sw { if (_testPage >= 0) test_toggle(_testPage, _testRow); [self refresh]; }
- (int)rowOf:(NSIndexPath *)ip
{
    NSArray<NSNumber *> *rows = page_rows([self pageOf:ip]);
    return ip.row < (NSInteger)rows.count ? rows[ip.row].intValue : (int)ip.row;
}
- (NSIndexPath *)pathOfRow:(int)r                      /* a page's row -> its place in the table */
{
    const NSUInteger i = [page_rows(_page) indexOfObject:@(r)];
    return [NSIndexPath indexPathForRow:i == NSNotFound ? 0 : (NSInteger)i inSection:0];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    _focus = ip;
    if ([self isMadeRestart:ip]) {
        void namco_ios_request_restart(void);
        namco_ios_request_restart();
        do_change(_exitPage, _exitRow, 0);                 /* the game quits, and is started again in place */
        [tv deselectRowAtIndexPath:ip animated:YES];
        return;
    }
    if (_page < 0 && ip.section == [self testSection]) {                     /* a pad's A on the switch */
        if (_testPage >= 0) test_toggle(_testPage, _testRow);
        [self refresh];
        return;
    }
    if (_page < 0 && ip.section == [self pagesSection]) {
        NMPageController *pc = [[NMPageController alloc] initWithPage:_pages[ip.row].intValue list:-1];
        [self.navigationController pushViewController:pc animated:YES];
        return;
    }
    if (_listRow >= 0) {
        eng_ui_row_list_set(_page, _listRow, (int)ip.row);
        [self refresh];
        return;
    }
    const int p = [self pageOf:ip], r = [self rowOf:ip];
    const rinfo ri = row_info(p, r);
    if (!ri.enabled) { [tv deselectRowAtIndexPath:ip animated:YES]; return; }
    if (ri.kind == R_LIST) {
        [self.navigationController pushViewController:[[NMPageController alloc] initWithPage:p list:r] animated:YES];
        return;
    }
    if (ri.kind == R_SWITCH || ri.kind == R_SLIDER) { [tv deselectRowAtIndexPath:ip animated:YES]; return; }
    if (ri.kind == R_ACTION && [ri.label.lowercaseString hasPrefix:@"restart"]) {
        void namco_ios_request_restart(void);              /* iOS restarts the game in place when it quits (ios_main.m) */
        namco_ios_request_restart();
    }
    do_change(p, r, 0);                                    /* the game's Enter */
    [tv deselectRowAtIndexPath:ip animated:YES];
    [self afterChange:p row:r];
}

- (void)afterChange:(int)p row:(int)r
{
    if (eng_ui_capturing()) {                              /* a binding row: the game waits for a key / button */
        _capture = [UIAlertController alertControllerWithTitle:row_info(p, r).label
                                                       message:@"Press the button on your controller (or the key) you want for this. B cancels."
                                                preferredStyle:UIAlertControllerStyleAlert];
        [_capture addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            eng_ui_set_open(true);                         /* re-opening the menu cancels the capture */
        }]];
        [self presentViewController:_capture animated:YES completion:nil];
    }
    [self refresh];
}

- (void)pollCapture
{
    if (_capture && !eng_ui_capturing()) { [_capture dismissViewControllerAnimated:YES completion:nil]; _capture = nil; [self refresh]; }
}

- (int)rowPage { return _page < 0 ? -1 : _page; }
- (void)switched:(UISwitch *)sw { const int p = _page; do_change(p, (int)sw.tag, row_info(p, (int)sw.tag).stepped ? +1 : 0); [self refresh]; }
- (void)stepped:(UIButton *)b { const int r = (int)b.tag / 2; do_change(_page, r, (b.tag & 1) ? +1 : -1); [self refresh]; }
- (void)slideStart:(UISlider *)s { _dragging = YES; }
- (void)slideEnd:(UISlider *)s { _dragging = NO; [self refresh]; }
- (void)slid:(UISlider *)s
{
    const int v = (int)lrintf(s.value);
    eng_ui_row_slider_set(_page, (int)s.tag, v);
    UITableViewCell *c = [self.tableView cellForRowAtIndexPath:[self pathOfRow:(int)s.tag]];
    UIListContentConfiguration *cfg = (UIListContentConfiguration *)c.contentConfiguration;
    cfg.secondaryText = row_info(_page, (int)s.tag).value;
    c.contentConfiguration = cfg;
}

/* ---- a pad ---- */
- (void)nav:(char)k
{
    UITableView *tv = self.tableView;
    if (_capture) return;
    NSIndexPath *f = _focus ?: [NSIndexPath indexPathForRow:0 inSection:0];
    if (k == 'u' || k == 'd') {
        NSInteger s = f.section, r = f.row + (k == 'd' ? 1 : -1);
        if (r < 0) { do s--; while (s >= 0 && ![tv numberOfRowsInSection:s]); if (s < 0) return; r = [tv numberOfRowsInSection:s] - 1; }
        else if (r >= [tv numberOfRowsInSection:s]) { do s++; while (s < tv.numberOfSections && ![tv numberOfRowsInSection:s]); if (s >= tv.numberOfSections) return; r = 0; }
        _focus = [NSIndexPath indexPathForRow:r inSection:s];
        [tv selectRowAtIndexPath:_focus animated:YES scrollPosition:UITableViewScrollPositionMiddle];
        return;
    }
    if (!_focus) { _focus = f; [tv selectRowAtIndexPath:f animated:YES scrollPosition:UITableViewScrollPositionMiddle]; return; }
    if (k == 'o') { [self tableView:tv didSelectRowAtIndexPath:_focus]; return; }
    if (k == 'b') { if (self.navigationController.viewControllers.count > 1) [self.navigationController popViewControllerAnimated:YES]; else [self resume]; return; }
    if ((k == 'l' || k == 'r') && _page >= 0 && _listRow < 0) {
        const int r = [self rowOf:_focus]; const rinfo ri = row_info(_page, r);
        if (!ri.enabled) return;
        if (ri.kind == R_SLIDER) eng_ui_row_slider_set(_page, r, ri.v + (k == 'r' ? 1 : -1) * ((ri.hi - ri.lo) >= 50 ? 5 : 1));
        else if (ri.kind == R_VALUE) do_change(_page, r, k == 'r' ? +1 : -1);
        else if (ri.kind == R_SWITCH) do_change(_page, r, ri.stepped ? (k == 'r' ? +1 : -1) : 0);
        [self refresh];
    }
}
@end

static NMPageController *top_page(void) { return (NMPageController *)g_nav.topViewController; }

static UIViewController *host_controller(void)
{
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)sc).windows)
                if (w.isKeyWindow && w.rootViewController) return w.rootViewController;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)sc).windows.firstObject.rootViewController)
            return ((UIWindowScene *)sc).windows.firstObject.rootViewController;
    return nil;
}

@interface NMSheetDelegate : NSObject <UIAdaptivePresentationControllerDelegate>
@end
@implementation NMSheetDelegate
- (void)presentationControllerDidDismiss:(UIPresentationController *)pc { g_shown = false; g_nav = nil; menu_closed_by_user(); }
@end
static NMSheetDelegate *g_sheet_delegate;

static void menu_closed_by_user(void) { if (eng_ui_is_open()) eng_ui_set_open(false); }

static void hide(void);
static void show(void)
{
    UIViewController *host = host_controller();
    if (!host || g_shown) return;
    static int hooked;                                   /* File > Restart restarts the game in place (ios_main.m): the sheet goes first */
    if (!hooked) { hooked = 1; namco_ios_atrestart(hide); }
    NMPageController *root = [[NMPageController alloc] initWithPage:-1 list:-1];
    g_nav = [[UINavigationController alloc] initWithRootViewController:root];
    g_nav.navigationBar.prefersLargeTitles = YES;
    g_nav.modalPresentationStyle = UIModalPresentationFormSheet;
    if (!g_sheet_delegate) g_sheet_delegate = [NMSheetDelegate new];
    g_nav.presentationController.delegate = g_sheet_delegate;
    UIViewController *top = host; while (top.presentedViewController) top = top.presentedViewController;
    [top presentViewController:g_nav animated:YES completion:nil];
    g_shown = true;
    g_timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) {
        NMPageController *pc = top_page();
        if (![pc isKindOfClass:NMPageController.class]) return;
        [pc pollCapture];
        static int n; if (++n % 4 == 0) [pc refresh];          /* once a second: values the game changes itself (online) */
    }];
}

static void hide(void)
{
    [g_timer invalidate]; g_timer = nil;
    if (g_nav) [g_nav.presentingViewController dismissViewControllerAnimated:YES completion:nil];
    g_nav = nil; g_shown = false;
}

void namco_native_menu_sync(bool open)
{
#if TARGET_OS_IPHONE
    { static int told;                                 /* the touch controls' SERVICE button, while Test is on (ios_touch.m) */
      if (!told) { told = 1; void namco_ios_touch_set_service(bool (*)(void), bool (*)(void));
                   namco_ios_touch_set_service(namco_menu_test_on, namco_menu_service); } }
#endif
    static int test_open = -1;                         /* NAMCO_MENU_OPEN=1: open the menu at start (tests, screenshots) */
    if (test_open < 0) test_open = getenv("NAMCO_MENU_OPEN") != NULL;
    if (test_open && !open) { test_open = 0; eng_ui_set_open(true); return; }
    if (open && !g_shown) show();
    else if (!open && g_shown) hide();
}

void namco_native_menu_nav(char k)
{
    NMPageController *pc = top_page();
    if (![pc isKindOfClass:NMPageController.class]) return;
    if (k == 'n' || k == 'p') return;
    [pc nav:k];
}

#else  /* ================================== macOS ================================== */

static NSWindow *g_win;
static NSTableView *g_side;
static NSScrollView *g_scroll;
static NSStackView *g_rows;
static NSArray<NSNumber *> *g_pages;   /* the pages in the sidebar (all of them) */
static int g_cur = -1;                 /* the page shown */
static bool g_shown, g_dragging, g_capturing_shown;
static NSTimer *g_timer;
static NSPanel *g_capture;
static id g_target;
static NSMenu *g_game_menu;

static void rebuild(void);

@interface NMTarget : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate, NSMenuDelegate>
@end
@implementation NMTarget
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv { return (NSInteger)g_pages.count; }
- (NSView *)tableView:(NSTableView *)tv viewForTableColumn:(NSTableColumn *)col row:(NSInteger)r
{
    NSTableCellView *c = [NSTableCellView new];
    NSTextField *t = [NSTextField labelWithString:str(eng_ui_page_at(g_pages[r].intValue)->name)];
    t.font = [NSFont systemFontOfSize:13];
    t.translatesAutoresizingMaskIntoConstraints = NO;
    [c addSubview:t]; c.textField = t;
    NSString *n = t.stringValue.lowercaseString;
    NSString *sym = [n containsString:@"file"] ? @"play.circle" : [n containsString:@"display"] ? @"display" :
                    [n containsString:@"audio"] ? @"speaker.wave.2" : [n containsString:@"control"] ? @"gamecontroller" :
                    [n containsString:@"online"] ? @"network" : [n containsString:@"cabinet"] ? @"person.2" :
                    [n containsString:@"subtitle"] ? @"captions.bubble" : @"slider.horizontal.3";
    NSImageView *iv = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:sym accessibilityDescription:nil]];
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    [c addSubview:iv]; c.imageView = iv;
    [NSLayoutConstraint activateConstraints:@[
        [iv.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:4], [iv.centerYAnchor constraintEqualToAnchor:c.centerYAnchor],
        [iv.widthAnchor constraintEqualToConstant:18],
        [t.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:6], [t.centerYAnchor constraintEqualToAnchor:c.centerYAnchor],
        [t.trailingAnchor constraintLessThanOrEqualToAnchor:c.trailingAnchor constant:-4]]];
    return c;
}
- (void)tableViewSelectionDidChange:(NSNotification *)n
{
    const NSInteger r = g_side.selectedRow;
    if (r >= 0 && r < (NSInteger)g_pages.count) { g_cur = g_pages[r].intValue; rebuild(); [g_scroll.documentView scrollPoint:NSZeroPoint]; }
}
- (BOOL)windowShouldClose:(NSWindow *)w { eng_ui_set_open(false); return NO; }   /* the close box resumes the game */
- (void)cancelOperation:(id)s { eng_ui_set_open(false); }
- (void)action:(NSButton *)b { const int r = (int)b.tag; do_change(g_cur, r, 0); [self after:r]; }
- (void)prev:(NSButton *)b { do_change(g_cur, (int)b.tag, -1); rebuild(); }
- (void)next:(NSButton *)b { do_change(g_cur, (int)b.tag, +1); rebuild(); }
- (void)toggled:(NSSwitch *)s { do_change(g_cur, (int)s.tag, row_info(g_cur, (int)s.tag).stepped ? +1 : 0); rebuild(); }
- (void)picked:(NSPopUpButton *)p { eng_ui_row_list_set(g_cur, (int)p.tag, (int)p.indexOfSelectedItem); rebuild(); }
- (void)slid:(NSSlider *)s
{
    eng_ui_row_slider_set(g_cur, (int)s.tag, s.intValue);
    const NSEventType t = NSApp.currentEvent.type;
    g_dragging = t == NSEventTypeLeftMouseDragged || t == NSEventTypeLeftMouseDown;
    NSTextField *v = [s.superview viewWithTag:1000 + s.tag];
    if ([v isKindOfClass:NSTextField.class]) v.stringValue = row_info(g_cur, (int)s.tag).value;
    if (!g_dragging) rebuild();
}
- (void)after:(int)r
{
    if (eng_ui_capturing()) {                                /* the game's window must have the keyboard for "press a key" */
        g_capturing_shown = true;
        [g_win orderOut:nil];
        SDL_Window *w = SDL_GL_GetCurrentWindow();
        if (w) SDL_RaiseWindow(w);
        if (!g_capture) {
            g_capture = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 360, 90) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskUtilityWindow
                                                     backing:NSBackingStoreBuffered defer:NO];
            g_capture.floatingPanel = YES; g_capture.becomesKeyOnlyIfNeeded = YES;
        }
        g_capture.title = row_info(g_cur, r).label;
        NSTextField *t = [NSTextField wrappingLabelWithString:@"Press the key, or the button on your controller, you want for this.\nEsc cancels."];
        t.frame = NSMakeRect(16, 16, 328, 58);
        g_capture.contentView = [NSView new];
        [g_capture.contentView addSubview:t];
        [g_capture center];
        [g_capture orderFront:nil];
        return;
    }
    rebuild();
}
- (void)openSettings:(id)s { eng_ui_set_open(true); }
- (void)testItem:(id)s { int p, r; if (find_row(is_test_label, &p, &r)) test_toggle(p, r); }
- (void)gameAction:(NSMenuItem *)it { const int p = (int)it.tag >> 8, r = (int)it.tag & 0xFF; do_change(p, r, 0); }
- (void)menuNeedsUpdate:(NSMenu *)m
{
    [m removeAllItems];
    for (int p = 0; p < eng_ui_npages(); p++) {
        if (!page_is_actions(p)) continue;
        for (int r = 0; r < eng_ui_page_at(p)->nrows(); r++) {
            const rinfo ri = row_info(p, r);
            NSString *key = [ri.label.lowercaseString hasPrefix:@"restart"] ? @"r" : @"";
            if ([ri.label.lowercaseString hasPrefix:@"exit"] || [ri.label.lowercaseString hasPrefix:@"resume"]) continue;   /* Quit and Settings cover those */
            NSMenuItem *it = [m addItemWithTitle:ri.label action:@selector(gameAction:) keyEquivalent:key];
            it.target = self; it.tag = p << 8 | r; it.enabled = ri.enabled;
        }
    }
    int tp, tr;
    if (find_row(is_test_label, &tp, &tr)) {                 /* the cabinet's Test switch */
        NSMenuItem *t = [m addItemWithTitle:@"Test Mode" action:@selector(testItem:) keyEquivalent:@""];
        t.target = self; t.state = test_state(tp, tr) ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (m.numberOfItems) [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *s = [m addItemWithTitle:@"Settings…" action:@selector(openSettings:) keyEquivalent:@","];
    s.target = self;
}
@end

@interface NMWindow : NSWindow
@end
@interface NMFlipped : NSView                          /* a scroll view's page that starts at the top */
@end
@implementation NMFlipped
- (BOOL)isFlipped { return YES; }
@end
@implementation NMWindow
- (void)cancelOperation:(id)s { eng_ui_set_open(false); }
@end

static NSTextField *label(NSString *s, bool secondary)
{
    NSTextField *t = [NSTextField wrappingLabelWithString:s ?: @""];
    if (secondary) { t.textColor = NSColor.secondaryLabelColor; t.font = [NSFont systemFontOfSize:11]; }
    return t;
}

static void rebuild(void)
{
    if (!g_rows) return;
    for (NSView *v in g_rows.arrangedSubviews.copy) { [g_rows removeArrangedSubview:v]; [v removeFromSuperview]; }
    const eng_ui_page *pg = eng_ui_page_at(g_cur);
    if (!pg) return;
    NSTextField *h = [NSTextField labelWithString:str(pg->name)];
    h.font = [NSFont systemFontOfSize:22 weight:NSFontWeightBold];
    [g_rows addArrangedSubview:h];
    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    grid.rowSpacing = 10; grid.columnSpacing = 16;
    for (int r = 0; r < pg->nrows(); r++) {
        const rinfo ri = row_info(g_cur, r);
        NSView *ctl;
        switch (ri.kind) {
        case R_ACTION: {
            NSButton *b = [NSButton buttonWithTitle:ri.value.length ? ri.value : ri.label target:g_target action:@selector(action:)];
            b.tag = r; b.enabled = ri.enabled;
            if ([ri.label.lowercaseString hasPrefix:@"resume"]) b.keyEquivalent = @"\r";
            if ([ri.label.lowercaseString hasPrefix:@"exit"]) b.hasDestructiveAction = YES;
            ctl = b;
            if (!ri.value.length) { [grid addRowWithViews:@[[NSGridCell emptyContentView], b]]; continue; }
            break; }
        case R_SWITCH: {
            NSSwitch *s = [NSSwitch new]; s.state = ri.on ? NSControlStateValueOn : NSControlStateValueOff; s.enabled = ri.enabled; s.tag = r;
            s.target = g_target; s.action = @selector(toggled:);
            NSStackView *st = [NSStackView stackViewWithViews:ri.detail ? @[s, label(ri.detail, true)] : @[s]];
            ctl = st;
            break; }
        case R_SLIDER: {
            NSSlider *s = [NSSlider sliderWithValue:ri.v minValue:ri.lo maxValue:ri.hi target:g_target action:@selector(slid:)];
            s.continuous = YES; s.tag = r; s.enabled = ri.enabled;
            [s.widthAnchor constraintEqualToConstant:220].active = YES;
            NSTextField *v = [NSTextField labelWithString:ri.value]; v.tag = 1000 + r;
            ctl = [NSStackView stackViewWithViews:@[s, v]];
            break; }
        case R_LIST: {
            NSPopUpButton *pb = [NSPopUpButton new];
            const int n = eng_ui_row_list(g_cur, r); int sel = 0;
            for (int i = 0; i < n; i++) { char b[96]; bool on = false; eng_ui_row_list_item(g_cur, r, i, b, sizeof b, &on); [pb addItemWithTitle:str(b)]; if (on) sel = i; }
            [pb selectItemAtIndex:sel]; pb.tag = r; pb.enabled = ri.enabled; pb.target = g_target; pb.action = @selector(picked:);
            ctl = pb;
            break; }
        case R_VALUE: {
            NSButton *l = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:@"Previous"] target:g_target action:@selector(prev:)];
            NSButton *rr = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:@"Next"] target:g_target action:@selector(next:)];
            l.tag = rr.tag = r; l.enabled = rr.enabled = ri.enabled; l.bezelStyle = rr.bezelStyle = NSBezelStyleCircular;
            NSButton *v = [NSButton buttonWithTitle:ri.value target:g_target action:@selector(action:)];   /* the game's Enter */
            v.tag = r; v.enabled = ri.enabled; v.bordered = NO;
            v.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
            ctl = [NSStackView stackViewWithViews:@[l, v, rr]];
            break; }
        }
        NSTextField *lt = label(ri.label, false);
        lt.alignment = NSTextAlignmentRight;
        if (!ri.enabled) lt.textColor = NSColor.disabledControlTextColor;
        [grid addRowWithViews:@[lt, ctl]];
    }
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    for (NSInteger i = 0; i < grid.numberOfRows; i++) [grid rowAtIndex:i].yPlacement = NSGridCellPlacementCenter;
    [g_rows addArrangedSubview:grid];
    NSString *notes = notes_of(g_cur);
    if (notes) { NSTextField *n = label(notes, true); n.preferredMaxLayoutWidth = 480; [g_rows addArrangedSubview:n]; }
}

static void build_window(void)
{
    g_target = [NMTarget new];
    g_win = [[NMWindow alloc] initWithContentRect:NSMakeRect(0, 0, 760, 520)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                                         backing:NSBackingStoreBuffered defer:NO];
    g_win.title = [NSString stringWithFormat:@"%@ Settings", game_title()];
    g_win.titlebarAppearsTransparent = YES;
    g_win.releasedWhenClosed = NO;
    g_win.delegate = g_target;
    g_win.minSize = NSMakeSize(620, 380);

    NSView *root = [NSView new];
    /* the sidebar */
    NSVisualEffectView *side = [NSVisualEffectView new];
    side.material = NSVisualEffectMaterialSidebar; side.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    NSScrollView *ss = [NSScrollView new];
    g_side = [NSTableView new];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"p"];
    col.resizingMask = NSTableColumnAutoresizingMask;
    [g_side addTableColumn:col];
    g_side.headerView = nil; g_side.style = NSTableViewStyleSourceList; g_side.rowHeight = 28;
    g_side.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    g_side.dataSource = g_target; g_side.delegate = g_target;
    ss.documentView = g_side; ss.drawsBackground = NO; ss.hasVerticalScroller = YES;
    ss.contentInsets = NSEdgeInsetsMake(40, 0, 0, 0); ss.automaticallyAdjustsContentInsets = NO;
    /* the page */
    g_scroll = [NSScrollView new];
    g_scroll.hasVerticalScroller = YES; g_scroll.drawsBackground = NO;
    g_rows = [NSStackView new];
    g_rows.orientation = NSUserInterfaceLayoutOrientationVertical; g_rows.alignment = NSLayoutAttributeLeading; g_rows.spacing = 18;
    g_rows.edgeInsets = NSEdgeInsetsMake(44, 32, 28, 32);
    NSView *doc = [NMFlipped new];
    for (NSView *v in @[side, ss, g_scroll, doc, g_rows]) v.translatesAutoresizingMaskIntoConstraints = NO;
    [doc addSubview:g_rows];
    g_scroll.documentView = doc;
    [side addSubview:ss];
    [root addSubview:side];
    [root addSubview:g_scroll];
    [NSLayoutConstraint activateConstraints:@[
        [side.leadingAnchor constraintEqualToAnchor:root.leadingAnchor], [side.topAnchor constraintEqualToAnchor:root.topAnchor],
        [side.bottomAnchor constraintEqualToAnchor:root.bottomAnchor], [side.widthAnchor constraintEqualToConstant:200],
        [ss.leadingAnchor constraintEqualToAnchor:side.leadingAnchor], [ss.trailingAnchor constraintEqualToAnchor:side.trailingAnchor],
        [ss.topAnchor constraintEqualToAnchor:side.topAnchor], [ss.bottomAnchor constraintEqualToAnchor:side.bottomAnchor],
        [g_scroll.leadingAnchor constraintEqualToAnchor:side.trailingAnchor], [g_scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [g_scroll.topAnchor constraintEqualToAnchor:root.topAnchor], [g_scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [g_rows.topAnchor constraintEqualToAnchor:doc.topAnchor], [g_rows.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor],
        [g_rows.trailingAnchor constraintLessThanOrEqualToAnchor:doc.trailingAnchor], [g_rows.bottomAnchor constraintEqualToAnchor:doc.bottomAnchor],
        [doc.widthAnchor constraintEqualToAnchor:g_scroll.contentView.widthAnchor]]];
    g_win.contentView = root;
}

static void install_menu(void)
{
    if (g_game_menu || !NSApp.mainMenu) return;
    if (!g_target) g_target = [NMTarget new];
    /* the app menu's Settings... (Cmd-,) and a Game menu with the game's own actions (File > Restart, ...) */
    NSMenu *app = NSApp.mainMenu.numberOfItems ? [NSApp.mainMenu itemAtIndex:0].submenu : nil;
    if (app && [app indexOfItemWithTitle:@"Settings…"] < 0) {
        NSMenuItem *s = [[NSMenuItem alloc] initWithTitle:@"Settings…" action:@selector(openSettings:) keyEquivalent:@","];
        s.target = g_target;
        [app insertItem:s atIndex:app.numberOfItems > 1 ? 2 : app.numberOfItems];
        [app insertItem:NSMenuItem.separatorItem atIndex:app.numberOfItems > 2 ? 2 : app.numberOfItems];
    }
    g_game_menu = [[NSMenu alloc] initWithTitle:@"Game"];
    g_game_menu.delegate = g_target;
    NSMenuItem *gi = [[NSMenuItem alloc] initWithTitle:@"Game" action:nil keyEquivalent:@""];
    gi.submenu = g_game_menu;
    [NSApp.mainMenu insertItem:gi atIndex:NSApp.mainMenu.numberOfItems > 1 ? 1 : NSApp.mainMenu.numberOfItems];
}

static void show(void)
{
    if (!g_win) build_window();
    NSMutableArray *p = [NSMutableArray array];
    for (int i = 0; i < eng_ui_npages(); i++) [p addObject:@(i)];
    g_pages = p;
    [g_side reloadData];
    /* open on the first page with settings (File is all buttons: it opens there only when it is the only page) */
    int first = 0;
    for (int i = 0; i < (int)g_pages.count; i++) if (!page_is_actions(i)) { first = i; break; }
    if (g_cur < 0 || g_cur >= (int)g_pages.count) {     /* the first time: where the game's menu is, unless that is File's buttons */
        const int c = eng_ui_current_page();
        g_cur = c >= 0 && c < (int)g_pages.count && !page_is_actions(c) ? c : first;
    }
    [g_side selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)g_cur] byExtendingSelection:NO];
    rebuild();
    if (!g_win.isVisible) [g_win center];
    [g_win makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    g_shown = true;
    g_timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) {
        if (g_capturing_shown && !eng_ui_capturing()) {     /* the binding is done (or cancelled): back to the settings */
            g_capturing_shown = false;
            [g_capture orderOut:nil];
            [g_win makeKeyAndOrderFront:nil];
            rebuild();
        }
        static int n;
        if (!g_capturing_shown && !g_dragging && ++n % 4 == 0) rebuild();   /* once a second: what the game changes itself */
    }];
}

static void hide(void)
{
    [g_timer invalidate]; g_timer = nil;
    [g_capture orderOut:nil];
    g_capturing_shown = false;
    [g_win orderOut:nil];
    g_shown = false;
    SDL_Window *w = SDL_GL_GetCurrentWindow();
    if (w) SDL_RaiseWindow(w);
}

void namco_native_menu_sync(bool open)
{
#if TARGET_OS_IPHONE
    { static int told;                                 /* the touch controls' SERVICE button, while Test is on (ios_touch.m) */
      if (!told) { told = 1; void namco_ios_touch_set_service(bool (*)(void), bool (*)(void));
                   namco_ios_touch_set_service(namco_menu_test_on, namco_menu_service); } }
#endif
    static int test_open = -1;                         /* NAMCO_MENU_OPEN=1: open the menu at start (tests, screenshots) */
    if (test_open < 0) test_open = getenv("NAMCO_MENU_OPEN") != NULL;
    if (test_open && !open) { test_open = 0; eng_ui_set_open(true); return; }
    install_menu();
    if (open && !g_shown) show();
    else if (!open && g_shown) hide();
}

void namco_native_menu_nav(char k)
{
    if (!g_shown) return;
    if (k == 'b') { if (g_capturing_shown) return; eng_ui_set_open(false); return; }
    if (k == 'n' || k == 'p') {
        const int n = (int)g_pages.count;
        if (!n) return;
        g_cur = ((g_cur + (k == 'n' ? 1 : -1)) % n + n) % n;
        [g_side selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)g_cur] byExtendingSelection:NO];
        return;
    }
    /* up / down / left / right / OK: the window's own keyboard focus (Tab, arrows, Space) */
    NSWindow *w = g_win;
    if (k == 'u') [w selectPreviousKeyView:nil];
    else if (k == 'd') [w selectNextKeyView:nil];
    else if (k == 'o' || k == 'l' || k == 'r') {
        NSResponder *f = w.firstResponder;
        if ([f isKindOfClass:NSSlider.class]) { NSSlider *s = (NSSlider *)f; s.intValue += (k == 'r' ? 5 : k == 'l' ? -5 : 0); [s sendAction:s.action to:s.target]; }
        else if ([f isKindOfClass:NSControl.class] && k == 'o') [(NSControl *)f performClick:nil];
    }
}
#endif
