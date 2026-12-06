# macOS, iOS and visionOS

The games build natively for Apple platforms with Apple's own compiler (clang, from Xcode). The game code is the same
as on Windows and Linux; what differs is the packaging and, on iOS, a thin layer between the games and the system.

| | macOS | iOS / iPadOS |
|---|---|---|
| Build | `packaging/macos/build-macos.sh` | `packaging/ios/build-ios.sh` |
| Result | one `.app` per game in `apple-release/macos/` | one app per game (Simulator, device, or an Xcode project) |
| Graphics | Apple's OpenGL (2.1) | gl4es on OpenGL ES 2 |
| Controls | keyboard, mouse, game controllers | touch controls, game controllers (MFi, Xbox, PlayStation) |
| ROMs | MAME zips in `~/Library/Application Support/namco-2x-systems/<game>/roms/` | imported in the app (Files / iCloud Drive) |

**No game data is included or downloaded.** As for the Windows and Linux builds, each game's sound and master-DSP
programs are translated to C from *your* ROMs when the game is built, so a game builds only once its ROMs are set up in
its `extracted/` folder ([ROM_SETUP.md](ROM_SETUP.md)). The quickest way to set up every game from a folder of MAME
zips:

```bash
python3 tools/assemble_roms.py /path/to/your/mame/roms /tmp/romsets --install
```

## macOS

Needs Xcode's command-line tools (`xcode-select --install`), CMake and Python 3. Ninja is used when it is installed
(`brew install cmake ninja pkg-config`).

```bash
packaging/macos/build-macos.sh
```

This builds every game whose ROMs are set up and writes `apple-release/macos/<Game>.app`. It downloads SDL2 2.32.10
the first time and links it in statically (in `build-mac/deps/`), so the apps need nothing installed. Copy them to
`/Applications` if you like.

Options:

| | |
|---|---|
| `packaging/macos/build-macos.sh /path/to/mame/roms` | set up the ROMs of every game first (`tools/assemble_roms.py --install`) |
| `GAMES="raverace propcycle"` | build only these games (folder names; `propcycle` is the top folder) |
| `ARCHS="arm64 x86_64"` | universal apps that also run on Intel Macs (twice the build time) |
| `JOBS=4` | fewer compiles at once (the default is one per 2 GB of memory) |

**Playing.** Each app works like the Linux packages: it plays from
`~/Library/Application Support/namco-2x-systems/<game>/`, which holds its `roms/` folder, the chips unpacked from the
zips, settings, scores and recordings. Put the game's MAME zips in that `roms/` folder (or in `~/Downloads`, where the
first start looks too) and open the app. Without them the app says which zips it needs and opens the folder in Finder.
The command-line options of [CLI.md](CLI.md) work too:

```bash
"/Applications/Rave Racer.app/Contents/MacOS/RaveRacer" --fullscreen --set widescreen=1
```

The apps are signed for this Mac only (ad hoc). To give them to someone else, sign them with a Developer ID and
notarize them.

**Running a build without an app.** The games also run straight from the build folders, from the game's own folder as
on Linux, e.g. `cd raverace && ../build-mac/raverace/rr extracted --window 2`.

### Status

| Game | macOS (Apple Silicon) |
|---|---|
| All 14: Prop Cycle, Rave Racer, Tokyo Wars, Dirt Dash, Armadillo Racing, Time Crisis, Ace Driver, Cyber Commando, Ridge Racer 2, Ridge Racer, Cyber Sled, Time Crisis 2, Crisis Zone, Angler King | build and run (attract mode checked in a window; Rave Racer and Ridge Racer also as installed .apps) |
| Air Combat 22 | builds and runs (attract mode checked headless, `--frames 1500 --shots`) |
| Motocross Go! | builds (System 23, Time Crisis 2's host, as Angler King); not run yet |

## iOS and iPadOS

Needs Xcode (with the iOS SDK and a Simulator), CMake and Python 3.

```bash
packaging/ios/build-ios.sh raverace
```

builds Rave Racer for the iOS Simulator and installs it on the running simulator (`SIM="iPad Pro 13-inch (M5)"` names
another one). The first run downloads and builds SDL2 2.32.10, gl4es and MetalANGLE for iOS (in `build-ios/deps/`).

| | |
|---|---|
| `packaging/ios/build-ios.sh raverace propcycle ...` | the games to build (folder names, as for macOS) |
| `--sim` | for the Simulator (the default) |
| `--device` with `TEAM=XXXXXXXXXX` | for an iPhone or iPad, signed with your team (Xcode > Settings > Accounts); install with `xcrun devicectl device install app --device <device> <app>` |
| `--xcode` | an Xcode project per game in `build-ios/<game>-xcode/`: open it, pick your team under Signing & Capabilities, and run on a device from Xcode |

An app built from your ROMs contains code translated from them: keep it to your own devices (it cannot go on the App
Store or be shared).

**ROMs on the device.** The first start shows what the game needs. Tap **Import ROM zips…** and choose the MAME zips
(Files, iCloud Drive, a USB drive...); they are copied into the app's `roms/` folder, and the game unpacks them on its
first start, exactly as the desktop builds do. The app's folder is also visible in the Files app (On My iPhone >
*Game* > `roms`), so zips can be copied there instead, e.g. from a Mac with Finder's file sharing.

**Controls.** Each game has touch controls of its own, laid over the picture (`packaging/ios/ios_touch.m`; the layout
is the touch column of `build-ios.sh`'s table):

* **Driving** (Rave Racer, Ace Driver, Ridge Racer, Ridge Racer 2, Dirt Dash, Motocross Go!): the Daytona USA 3 port's
  race controls. Steer with a thumb on the left, by how far it is from the middle of the two arrows (a little off
  centre is a small correction, far out a hard turn); a tall GAS pedal and a square BRAKE on the right (slide between
  them), SHIFT down / up above them, VIEW at the bottom left, START's flag at the top right where the game has one. They
  fade while you drive and come back when your thumbs are off.
* **Stick** (Air Combat 22, Tokyo Wars, Cyber Sled, Cyber Commando, Prop Cycle, Armadillo Racing): the Star Wars Battle
  Pod port's. A floating stick (it centres wherever the left thumb lands), a big primary button, a second beside it and
  two pills above, each named for the game: GUN / MISSILE / FASTER / SLOWER in Air Combat 22, FIRE R / FIRE L in Tokyo
  Wars (the stick is its wheel and pedals), GUN / MISSILE in the Cyber games (one stick drives both levers: push it
  ahead to go, sideways to turn), PEDAL in Prop Cycle.
* **Light gun** (Time Crisis, Time Crisis 2, Crisis Zone): point and shoot -- a tap anywhere is a shot where it lands.
  The foot pedal is held for you; hold COVER (bottom left) to take cover and reload. Angler King aims and casts the
  rod the same way, with REEL and SELECT up / down.

COIN, START, VIEW and MENU (as each game has them) are along the top. The controls are a game controller as far as the
game knows, so a real one (MFi, Xbox, PlayStation) works as on the desktop; once one is used the touch controls hide,
and touching the screen brings them back. `NAMCO_TOUCH_TRACE=1` logs what they send.

**Sound** follows the silent switch and stops other audio while playing (the "solo ambient" audio session).

### Status

| Game | iOS |
|---|---|
| All 16 | build for the Simulator and for devices, and are installed on an iPhone 18 Pro Max |
| Rave Racer, Prop Cycle | run in the Simulator (attract mode, coin, menus and touch controls checked) |
| Ridge Racer | runs on the iPhone 18 Pro Max and in the Simulator (measured on the phone: see below) |
| Air Combat 22, Time Crisis | run in the Simulator (coin, start, the stick / point-and-shoot and COVER checked) |
| Time Crisis 2, Angler King | run in the Simulator, System 23's software picture at 60 fps (attract mode, MENU checked) |
| the rest | built and installed, not yet run on iOS |

The System 23 games (Time Crisis 2, Crisis Zone, Angler King, Motocross Go!) draw with their software back end on
iOS: the GPU renderer (`tc2/src/tc2_gl.c`) needs GLSL 1.30, which OpenGL ES 2 through gl4es does not have, so it is
compiled as a stub there and the window shows `tc2_render.c`'s picture, as on a PC without GLSL 1.30.

## Apple Vision Pro (visionOS)

Each game is also an Apple Vision Pro app: the iOS app (everything in the iOS section applies -- ROM import, the native
menu, MetalANGLE under gl4es) built for visionOS, with what the headset adds (`packaging/ios/ios_vision.m`,
`packaging/ios/vision_stereo.swift`). Needs Xcode with the visionOS SDK and its Simulator.

```bash
packaging/ios/build-ios.sh --vision-sim raverace
```

builds Rave Racer for the visionOS Simulator and installs it on the booted Apple Vision Pro simulator. `--vision` (with
`TEAM=XXXXXXXXXX`) builds for a headset, `--vision-xcode` writes an Xcode project (`build-ios/<game>-vision-xcode/`), as
`--device` and `--xcode` do for iOS. visionOS 26 or newer.

* **A window in the Shared Space.** It is 4:3, or 16:9 while the game's Widescreen is on, and changes shape (keeping its
  size) when Widescreen is switched. Dragging its corner resizes it in that shape only. The game's own widescreen
  setting decides: `namco_vision_widescreen()`, from each family's settings (`engine/eng_display.c`,
  `tc2/src/eng/eng_display.c`, `raverace/src/rr_host.c`, Prop Cycle's `src/ui_menu.c`).
* **Stereo 3D** (the menu's **3D** page: Stereo 3D on / off and Depth; Prop Cycle: Display > Stereo 3D; off by default).
  The frame is drawn a second time for the right eye, every 3D vertex moved right by its depth
  (`engine/eng_stereo.c`, asked by the shared rasteriser `engine/quad_gl.c`): a vertex at the scene's near distance
  stays on the window's surface and a distant one moves by the full separation, so the scene goes back behind the
  window and nothing comes out of it. The near distance is measured from the frames (the nearest 3 % of polygons,
  smoothed), since each board's depth units differ. The 2D layers (HUD, text) stay on the surface. The left eye is the
  ordinary frame, so screenshots and the light gun are unchanged. Both eyes are copied side by side into a Metal texture
  that MetalANGLE shares (an EGL image of it, two framebuffer blits on the GPU), and a RealityKit plane over the window
  shows each eye its half (`packaging/ios/StereoMaterial.usda`). Depth 100 % is a separation of 7 % of the picture's
  height at infinity; the default is 50 %. The menu is shown flat: the 3D comes back when it closes. It costs a second
  draw of the frame. The System 23 games (Time Crisis 2, Crisis Zone, Angler King, Motocross Go!) draw a software picture
  on Apple's mobile systems, so both eyes see the same picture there. After Keisho's visionOS port.
* **Controllers reach the game.** visionOS turns a controller's buttons into pinches at whatever is looked at unless the
  view says the app reads controllers itself: `ios_vision.m` adds a `GCEventInteraction` (gamepad events) to the game's
  view, as SDL 3 does. Without it presses got through only now and then and sticks and triggers did nothing, for game
  controllers and spatial controllers alike (seen on the headset).
* **Controllers.** Game controllers (MFi, Xbox, PlayStation) work as on iOS: each game's own pad bindings, except that in
  the Ridge Racer runtime's games (Rave Racer, Ace Driver, Victory Lap, Ridge Racer 1 and 2, Cyber Commando) Start is the
  cabinet's start, the gas, and the menu is the right stick pressed (elsewhere Start opens their menu). **Spatial
  controllers** (PlayStation VR2 Sense) play through the game's iOS touch layout (`ios_touch.m`
  `namco_ios_touch_spatial`), so each game gets the controls its touch screen gives it: Create is COIN, Options the
  game's START (a driving game whose cabinet has none presses the gas, as its cabinet starts), either stick pressed the
  MENU. Driving: the left stick steers, the right / left triggers are gas / brake, the right / left grips shift up /
  down, Triangle the view. Stick games: the left stick is the stick (Cyber Sled: a stick a lever), the right trigger or
  Cross the big button, the left trigger or Circle the one beside it, the grips the two pills, Triangle the view. SDL
  leaves them alone (`patch_sdl2.py`) so nothing reads them twice. They are read through `physicalInputProfile` (as the
  Battle Pod port does). A Sense controller names its parts the same on both hands -- "Button A", "Button B", "Button
  Menu", "Grip", "Trigger", "Thumbstick", "Thumbstick Button" -- so the hand comes from its name ("... (L)" / "(R)"):
  the left's A / B are Square / Triangle and its Menu is Create, the right's A / B are Cross / Circle and its Menu is
  Options. `NAMCO_SPATIAL_CHECK=1` (or a file `spatial_check` in the app's Documents) asks for each control in turn and
  logs what it reports (`Documents/spatial_inputs.txt`). There are no touch controls on visionOS; a look and pinch
  reaches the game as a tap (the light guns' shot, the menus).
* **Point and shoot.** In the light-gun games (Time Crisis, Time Crisis 2, Crisis Zone, Angler King) a spatial
  controller pointed at the window is the gun: its trigger shoots where it points, pointing away from the window and
  shooting reloads, and either grip takes cover -- the pedal let go, a reload (out of cover the pedal is held for
  you). Angler King: the other hand's trigger or Cross reels, Triangle / Square select up / down. A crosshair is shown where it
  points (drawn by RealityKit just in front of the window, so it shows with and without stereo). The right controller is
  the gun when both point at the window. Its aim is tracked with RealityKit's accessory anchors (the first time, the
  system asks for permission); the ray is tipped down 22 degrees, as Keisho measured for the Sense controller's grip.
* **Tests.** `NAMCO_STEREO_SHOW=right` turns stereo on and puts the right eye on the flat window (the Simulator draws one
  view, the left eye); `NAMCO_STEREO_DUMP=<n>` writes both eyes of the n-th stereo frame into the app's folder
  (`stereo_left.ppm`, `stereo_right.ppm`). Pass them to the Simulator as `SIMCTL_CHILD_NAMCO_STEREO_SHOW=right`.

**What visionOS needed below the games.** visionOS has no OpenGL ES and no `UIScreen`:

* MetalANGLE (`patch_metalangle_vision.py`): its internal Metal shaders compiled for visionOS and added to its table of
  precompiled ones, its unused OpenGL ES (EAGL) back end left out, and MGLKit's UIKit code enabled for visionOS.
* SDL 2 (`patch_sdl2_vision.py`): SDL 2.32 does not build for visionOS. Its UIKit video code gets a stand-in for
  `UIScreen` (one display the size of the app's window scene) and stand-ins for the status bar calls; on iOS every
  change is the original code. HIDAPI's Apple back end is built for visionOS too (the virtual pads need it). SDL is
  built without OpenGL there, and the games' `SDL_WINDOW_OPENGL` is dropped (`ios_prefix.h`): MetalANGLE is the GL.

### Status

| Game | visionOS |
|---|---|
| Rave Racer | runs in the visionOS Simulator (attract mode at 59.9 fps, 4:3 window; stereo checked from both eyes of one frame: distant scenery 17 px apart at 50 %, the near road 0) |
| Prop Cycle | runs in the visionOS Simulator (stereo: the scenery 56 px apart at its 2218 px render, the same 16 board pixels; the HUD 0) |
| Time Crisis | runs in the visionOS Simulator (attract mode, 4:3 window, no touch controls) |
| Air Combat | runs in the visionOS Simulator (attract mode, 4:3 window) |
| the rest | built for the visionOS Simulator, not yet run |

Not yet tried on a headset: the stereo picture in both eyes, spatial controllers, and point and shoot need a Vision Pro
(the Simulator has neither a second eye nor spatial controllers).

## The menus: native on macOS and iOS

The menu a game opens (Esc, MENU on iOS) is drawn with the platform's own controls on Apple's systems
(`packaging/apple/native_menu.m`); Linux and Windows keep the Nuklear menu. Nothing in it names a setting: it reads the game's
own menu pages, the tables of callbacks the desktop menu draws (`engine/eng_ui.h`: "A NATIVE FRONT END" -- label, value,
enabled, change, notes), so a page or row upstream adds is in the native menu by itself.

* **macOS:** a Settings window with the pages in a sidebar, opened by Esc or Settings… (Cmd-,), closed by Esc, its close box
  or Resume. A Game menu in the menu bar holds the game's actions (Restart, ...).
* **iOS:** a sheet like the Settings app: the game's actions (Resume, Restart, Exit) at the top, then one row per page.
* **How rows are shown:** an action is a button; a value that reads ON / OFF is a switch; the volume, the mixer and the
  brightness are sliders; Display > Resolution is a list; any other value has previous / next buttons, and clicking it is the
  game's Enter. A page's notes are its footer. The desktop's `[####------]` bars show as dots.
* **Binding a control:** the game's own capture runs; a prompt waits for the key or button (macOS hands the keyboard back to
  the game's window for it).
* **A pad** steers the menu: D-pad, A, B (back / resume).
* **Which menus:** the Super 22 engine's (`engine/eng_ui.c`: Tokyo Wars, Dirt Dash, Armadillo Racing, Air Combat 22, Time
  Crisis, Cyber Sled), System 23's (`tc2/src/eng/eng_ui.c`: Time Crisis 2, Crisis Zone, Angler King, Motocross Go!) and Rave
  Racer's runtime (`raverace/src/rr_ui.c`: Rave Racer, Ace Driver, Ridge Racer 1 / 2, Cyber Commando; its tabs are offered as
  the same pages). Prop Cycle's menu (`src/ui_menu.c`) is still Nuklear. The Online windows (lobby, chat, room name) stay
  Nuklear: the native menu steps aside while one is open.
* **iOS leaves out** Window mode, Window size and Resolution (the game draws at the screen's size) and Exit (an iOS app is
  left with the Home gesture), and says "fill the screen" for "fill the window".
* **Display > Render scale** (1x / 2x / 3x) is how the render size is chosen there, and on macOS beside Resolution: it
  sets the resolution to 640k x 480k, and the width follows the picture's shape (4:3, or widescreen's), so the aspect ratio
  is kept. The picture is then scaled to the screen.
* **File > Restart on iOS** restarts the game in place (an iOS app cannot exec itself): `ios_prefix.h` routes the games'
  `execv` / `exit` / `SDL_Quit` to `ios_main.m`, which shuts SDL down, puts the program's variables back as they were before
  the game first started (a copy of `__data` / `__bss` / `__common`) and runs its `main()` again. The graphics stack lives
  on: MetalANGLE, gl4es and the GL glue keep their variables (the ranges `restart_keep.py` reads from the linker's map into
  the app's `restart_keep.txt`). Threads a game keeps stop first (`namco_ios_atrestart`: Time Crisis 2's renderer). What the
  game had allocated stays allocated, so many restarts in one session add up.
* `NAMCO_MENU_OPEN=1` opens the menu at start (tests, screenshots).

## App icons from SteamGridDB logos

Each game is linked to its [SteamGridDB](https://www.steamgriddb.com) entry in `packaging/steamgriddb.tsv` (the `id`
column: `https://www.steamgriddb.com/game/<id>`), with the logo its icon is drawn from (the `logo` column:
`https://www.steamgriddb.com/logo/<logo>`). With a SteamGridDB API key (free, from your SteamGridDB account:
Preferences, API), both build scripts draw each app's icon from that logo:

```bash
python3 packaging/steamgriddb.py key
```

The command asks for the key (or takes it on standard input), checks it with SteamGridDB, and stores it in
`~/.config/namco-2x-systems/steamgriddb.key` (readable only by you). `STEAMGRIDDB_API_KEY` in the environment takes
precedence.

The first build of each game downloads its logo into `build-icons/<game>-logo.png` (with `<game>.txt` naming the logo's
page and author), and `packaging/logo_icon.swift` (CoreGraphics, compiled once into `build-icons/`) draws the 1024 px
icon from it: the logo centred, on one pink gradient every game shares (Ace Driver's, #f0cccf to #cc8d92, so the set
looks like a collection; the program's `--logo-colors` draws it on the logo's own colours instead). iOS gets the full square (`<game>.png`; the system rounds it), macOS Apple's rounded square with its shadow
(`<game>-macos.png`). Later builds reuse both; changing the `logo` column fetches the new one, and
`steamgriddb.py icon <game> --refresh` fetches again. An empty `logo` takes the official logo that comes out largest in
the icon.

Linked, with a logo: Prop Cycle, Rave Racer, Dirt Dash, Air Combat 22, Time Crisis, Ace Driver, Ridge Racer 2, Ridge
Racer, Cyber Sled, Time Crisis II and Crisis Zone. SteamGridDB has no entry for Tokyo Wars, Armadillo Racing, Cyber
Commando, Angler King or Motocross Go!. Those five, a build with no key or no network, and a game whose logo cannot be fetched get the Linux icon
(`packaging/linux/pkg/*.png`, 256 px) instead; the build never fails over an icon. To link a game that has no id:

```bash
python3 packaging/steamgriddb.py lookup           # the SteamGridDB matches for each, the best one starred
python3 packaging/steamgriddb.py lookup --write   # put the starred ids in packaging/steamgriddb.tsv
```

The best match is the one with the same name whose release year is nearest the arcade's; check it on its page before
committing the table. The logos are the SteamGridDB artists' work: they stay in `build-icons/` (ignored by git) and in
the apps you build, never in the repository.

On iOS the icon is an asset catalog that `packaging/ios/CMakeLists.txt` compiles with `actool` when CMake configures
(the same for `--sim`, `--device` and `--xcode`); before this the iOS apps had no icon.

## How it works

### Compiling with clang

The games were written for gcc. Two things needed a change for clang, Apple's only compiler (and the only one that
targets iOS); gcc builds are unchanged:

* Prop Cycle's transpiled `src/game_*.c` call functions before they are defined, then define them with another return
  type, which clang rejects. For a clang build each one is compiled through a wrapper that adds the prototypes first
  (`tools/apple/clang_protos.py`, run by `CMakeLists.txt`); five calls that only gnu89 accepts are rewritten in the
  wrapper (listed in the script). The sources themselves are not changed.
* `<GL/gl.h>` is `include/apple/GL/gl.h` on Apple platforms (Apple's OpenGL framework on macOS, gl4es on iOS), put on
  the include path by `engine/engine.cmake`, `cybsled/CMakeLists.txt` and `tc2/host.cmake`.

Smaller fixes: a `const` in a function-pointer table (`raverace/src/rd/rd_b3.c`), File > Restart finding the program
with `_NSGetExecutablePath` instead of `/proc/self/exe` (`engine/ss22_run.c`), Cyber Sled's coroutines (`ucontext`)
asking for the X/Open definitions Darwin needs, Cyber Sled's two 68000 units made private with `nmedit` (Apple's
counterpart of `objcopy --keep-global-symbols`) and compiled with `-fno-common` (gcc's default, not Apple clang's:
without it the two CPUs shared one register file), and Prop Cycle running without its ROM mapping at the 68000's own
addresses (a 64-bit Apple process cannot map the lowest 4 GB; the same as `PROPCYCL_NO_ROMMAP=1`).

### The iOS layer (`packaging/ios/`)

Each game is built from its own CMakeLists, unchanged: `packaging/ios/CMakeLists.txt` adds it with `add_subdirectory`
and only adds to its target.

* **OpenGL.** iOS has OpenGL ES, not the desktop OpenGL 1.x/2.1 the engine uses (immediate mode, the matrix stack,
  texture combiners). [gl4es](https://github.com/ptitSeb/gl4es) runs those calls on OpenGL ES 2. On Apple it exports
  its functions as `gl4es_glFoo` only, so the game code is pointed at them by name (`gen_gl4es_names.py`), and SDL's own
  OpenGL ES calls keep the system's. `ios_glue.c` asks SDL for an OpenGL ES 2 context, starts gl4es on it, tells gl4es
  that SDL's framebuffer is the screen (`ios_gl4es_main_fbo.c`), and around each swap flushes gl4es, binds SDL's
  color buffer for the present and commits Core Animation (the game's loop never lets the run loop do it).
* **MetalANGLE** (the default; `IOS_GL=eagl packaging/ios/build-ios.sh ...` for Apple's OpenGL ES): gl4es runs on
  [MetalANGLE](https://github.com/kakashidinho/metalangle) (OpenGL ES on Metal) instead of Apple's deprecated OpenGL ES.
  The script downloads it at a pinned revision and builds its static library the first time. SDL 2 can make only EAGL
  contexts, so on this path SDL makes no GL context at all: `ios_mgl.m` puts an `MGLLayer` over SDL's view (which keeps
  touch, rotation and the scene), presents it, and answers the `SDL_GL_*` calls `ios_prefix.h` routes (drawable size,
  make current, swap interval). MetalANGLE goes first on the link line, ahead of the OpenGLES framework SDL's flags
  name, so its own GL calls stay inside it. Measured with Ridge Racer on an iPhone 18 Pro Max (85 s each, 120 Hz):

  | | missed refreshes (> 20 ms) per 600 frames | work per frame |
  |---|---|---|
  | Apple's OpenGL ES (`IOS_GL=eagl`) | 52–154 | 9.3–15.2 ms |
  | MetalANGLE (the default) | 2–11 | 3.4–4.9 ms |

  The other games have not been run on MetalANGLE yet.

  **Texture uploads** (`patch_metalangle.py`, applied to the source the script downloads): on Apple GPUs MetalANGLE writes
  `glTexSubImage2D` straight into a texture, and when the GPU is still using it -- the engine's texture atlas
  (`engine/tex_bake.c`) uploads new slots of a page between the draws that use it -- it first waits for the GPU to finish
  everything queued. The patch sends those uploads through MetalANGLE's staging-buffer blit instead (in order with the
  draws, no wait). Ridge Racer in the iOS Simulator, about 100 s of attract mode: 71-84 frames over 20 ms, up to 450 ms,
  before; 19, mostly 20-35 ms, after (`ENG_HITCH=20` prints each slow frame split into emulation, drawing, texture uploads
  and swap; `RR_PERFLOG=<file>` is `--perflog` for the iOS apps).
* **120 Hz.** `Info.plist` sets `CADisableMinimumFrameDurationOnPhone`: without it an iPhone app is held to 60 Hz while
  SDL reports a ProMotion screen's 120, and the engine's Auto picture rate showed 120 pictures a second into a 60 Hz
  composite (about 30 reached the screen, unevenly).
  **Auto is one picture per game frame on iOS** (`engine/eng_vsync.h` and `tc2/src/eng/eng_vsync.h`, `ENG_VSYNC_AUTO_IS_60`).
  Auto's desktop form on a 120 Hz screen -- 120 pictures a second, the extra ones placed between frames by a timer -- all but
  stopped every game on an iPhone 18 Pro Max (2026-12-01, 30 s of each attract): 1.5 to 77 of 120 pictures a second reached
  the screen for the System 22 / 21 games and Prop Cycle, 230-270 of 600 frames missing their refresh for the heaviest, and the
  System 23 games stalled before their attract. With one picture a frame all 17 run at 59.9 pictures a second, 0-9 of 600
  frames late. A fixed rate chosen in Display > Frame rate still uses the timer.
* **Start-up** (`ios_main.m`). The app's Documents folder is the game's folder; the ROM import screen; the audio session,
  landscape, the home indicator; then the game's own `main()` (renamed `namco_game_main` by `ios_prefix.h`) with the
  arguments the desktop launcher passes.
* **Scenes.** iOS 27 requires the UIScene life cycle, which SDL 2 predates. The app declares a scene and SDL's windows
  are put in it (`patch_sdl2.py`, applied to the SDL source the script downloads).
* **Touch controls** (`ios_touch.m`): an SDL virtual game controller fed from touches, drawn as a UIKit view over SDL's
  (touches that miss every control go on to SDL, which makes the light guns' mouse clicks of them).

### What iOS rules out, and how the project fares

* **No JIT, no writable+executable memory.** None is used: the game programs are lifted to C and the sound, DSP and H8
  programs are translated to C ahead of time. There is no interpreter or code generation at run time.
* **Build-time translation.** The translators are Python and run on the Mac at build time, reading the ROMs from the
  game's `extracted/` folder there. Nothing of the kind runs on the device. The ROM *setup* the device needs (unpacking
  the zips by CRC into `extracted/`) is the games' own C code (`engine/romzip.c` and each game's chip table); the
  `*_main.bin` images `setup_roms.py` builds are used only by the development tools, not by the games.
* **OpenGL is deprecated** on Apple platforms but still present (macOS: OpenGL 2.1; iOS: OpenGL ES, under gl4es). On iOS
  MetalANGLE (above) already puts it on Metal. On macOS Apple's OpenGL already runs on Metal on Apple silicon and the
  games keep 59.9 Hz with about 2 ms of work a frame, so MetalANGLE (which would also need gl4es there) is not used. A
  native Metal path would be a Metal back end for the engine's renderer (`engine/quad_gl.c`, `render_target.c`, `post_gl.c` and the per-game GL files).
* **Paths.** Everything is relative to the working folder, which the launchers set: the per-game Application Support
  folder on macOS, Documents on iOS.
* **Online and LAN play** use plain UDP sockets, which iOS allows (the app declares local-network use); not tested on iOS.
  File > Restart cannot restart the program on iOS (no `exec`): it quits.

## The rest of the games on iOS: the plan

1. **Run every game on a device**: all 16 build and install; most have only been run in the Simulator.
2. **System 23 link play:** the second copy on one device (`fork`/`exec`) is not possible on iOS; hide that menu item there.
   A GPU picture for System 23 would need its shaders rewritten for GLSL ES (or MetalANGLE's ES 3).
3. **Cyber Sled:** its coroutines (`ucontext`) are declared but deprecated on iOS, so a
   small assembly context switch (as the Windows build uses fibers) is the safe replacement.
4. **Armadillo Racing:** a drag-to-roll trackball instead of the stick.
5. **Ridge Racer and Ridge Racer 2's selection screens** (course, transmission) choose by where the wheel is, and these
   two games do not tell the runtime when they are on one (`rr_game_t.select_addr`, as Rave Racer and Ace Driver do),
   so a stick's or the touch steering's wheel springs back to the centre option when let go.
6. **Performance on devices:** the Simulator renders OpenGL ES in software. Ridge Racer is measured on an iPhone 18 Pro
   Max (above); with MetalANGLE a few hitches a minute remain (spikes of 30-90 ms, possibly first-use shader or texture
   work): find them, and measure the other games.
7. **One launcher app** holding every game is possible later (each game is a separate program today; they would need
   their globals and `main` namespaced), but one app per game matches the other platforms.
