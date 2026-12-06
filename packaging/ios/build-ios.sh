#!/bin/bash
# Build the iOS apps (docs/APPLE.md).
#
#   packaging/ios/build-ios.sh [--sim | --device | --xcode] [GAME ...]
#
#   --sim      (default) for the iOS Simulator on this Mac; also installs and starts each app on the booted
#              simulator (or the one named by SIM="iPad Pro 13-inch (M5)")
#   --device   for an iPhone / iPad: signed with your Apple ID's team (TEAM=XXXXXXXXXX, from Xcode > Settings > Accounts)
#   --xcode    write an Xcode project per game instead (build-ios/<game>-xcode/), to sign, run and debug from Xcode
#   --vision-sim, --vision, --vision-xcode
#              the same three for Apple Vision Pro (visionOS): a window in the Shared Space, stereo 3D, spatial controllers
#              (docs/APPLE.md); the simulator is the booted Apple Vision Pro one unless SIM names another
#   GAME       folder names: raverace (the default), propcycle, tokyowar, ... -- as in packaging/macos/build-macos.sh
#   IOS_GL=metalangle   (the default) OpenGL ES on Metal (MetalANGLE) under gl4es; downloaded and built the first time
#                       (a few minutes). IOS_GL=eagl: Apple's deprecated OpenGL ES instead.
#
# As for the desktop builds, each game's sound and master-DSP programs are translated from its ROMs at BUILD time, so a
# game is built only when its extracted/ folder holds its ROMs (see docs/ROM_SETUP.md). The app ships NO game data: the
# player imports their own MAME zips on the device (the app's ROM import screen, or the Files app).
# SDL2 and gl4es are downloaded and built the first time, into build-ios/deps/. Needs Xcode, cmake and python3.
set -e
cd "$(dirname "$0")/../.."
TOP=$PWD
fail() { printf '\n*** %s\n\n' "$*" >&2; exit 1; }
MODE=sim; GAMES=()
for a in "$@"; do
    case "$a" in --sim) MODE=sim ;; --device) MODE=device ;; --xcode) MODE=xcode ;;
                 --vision-sim) MODE=sim; VISION=1 ;; --vision) MODE=device; VISION=1 ;; --vision-xcode) MODE=xcode; VISION=1 ;;
                 -*) fail "unknown option $a" ;; *) GAMES+=("$a") ;; esac
done
[ ${#GAMES[@]} -eq 0 ] && GAMES=(raverace)
for t in xcodebuild cmake python3 curl git; do command -v "$t" >/dev/null || fail "'$t' is missing"; done
GEN=("-G" "Unix Makefiles"); command -v ninja >/dev/null && GEN=("-G" "Ninja")
JOBS=${JOBS:-$(( $(sysctl -n hw.memsize) / 2147483648 ))}; [ "$JOBS" -gt "$(sysctl -n hw.ncpu)" ] && JOBS=$(sysctl -n hw.ncpu)
IOS_MIN=15.0
case "$MODE" in sim) SDK=iphonesimulator ;; *) SDK=iphoneos ;; esac
SYSNAME=iOS; MIN_VAR=IPHONEOS_DEPLOYMENT_TARGET
if [ -n "$VISION" ]; then
    # visionOS 26: RealityKit's LowLevelTexture and PlayStation VR2 Sense controller tracking (the stereo layer, the light guns)
    IOS_MIN=26.0; SYSNAME=visionOS; MIN_VAR=XROS_DEPLOYMENT_TARGET
    case "$MODE" in sim) SDK=xrsimulator ;; *) SDK=xros ;; esac
fi

# --- SDL2 and gl4es for the SDK ------------------------------------------------------------------------------------
SDL_VER=2.32.10
SDL_SHA=5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165
GL4ES_REV=8b1a3da5d2331d0f88b70be25963182d46eed857       # ptitSeb/gl4es, 2026-11-11
DEPS=$TOP/build-ios/deps
P=$DEPS/$SDK
mkdir -p "$DEPS"
if [ ! -f "$DEPS/SDL2-$SDL_VER/CMakeLists.txt" ]; then
    echo "Downloading SDL2 $SDL_VER..."
    curl -fsSL -o "$DEPS/sdl2.tgz" "https://github.com/libsdl-org/SDL/releases/download/release-$SDL_VER/SDL2-$SDL_VER.tar.gz"
    echo "$SDL_SHA  $DEPS/sdl2.tgz" | shasum -a 256 -c - >/dev/null || fail "SDL2 download: checksum mismatch"
    tar -C "$DEPS" -xzf "$DEPS/sdl2.tgz"
fi
if [ ! -d "$DEPS/gl4es/.git" ]; then
    echo "Downloading gl4es..."
    git clone -q https://github.com/ptitSeb/gl4es "$DEPS/gl4es"
fi
( cd "$DEPS/gl4es" && git checkout -q -- src/gl/directstate.c && git checkout -q "$GL4ES_REV" )
# gl4es on Apple: two GNU symbol aliases Mach-O has no equivalent of become small wrappers
sed -i '' -E 's/^AliasDecl\(void,(gl4es_gl[A-Za-z]+i),\(GLenum array, GLuint index\),(gl4es_gl[A-Za-z]+)\);/void APIENTRY_GL4ES \1(GLenum array, GLuint index) { \2(array, index); }/' \
    "$DEPS/gl4es/src/gl/directstate.c"
# SDL 2's UIKit windows, attached to the app's window scene (iOS 27 requires the scene life cycle; see the script)
python3 packaging/ios/patch_sdl2.py "$DEPS/SDL2-$SDL_VER"
python3 packaging/ios/patch_sdl2_vision.py "$DEPS/SDL2-$SDL_VER" >/dev/null   # its UIKit video on visionOS too (the original code on iOS)
IOSFLAGS=(-DCMAKE_SYSTEM_NAME=$SYSNAME -DCMAKE_OSX_SYSROOT=$SDK -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$IOS_MIN)
if [ ! -f "$P/lib/libSDL2.a" ] || [ packaging/ios/patch_sdl2.py -nt "$P/lib/libSDL2.a" ] || [ packaging/ios/patch_sdl2_vision.py -nt "$P/lib/libSDL2.a" ]; then
    echo "Building SDL2 for $SDK..."
    # visionOS has no OpenGL ES of its own: SDL without its GL code there (MetalANGLE is the game's GL, ios_mgl.m)
    cmake -S "$DEPS/SDL2-$SDL_VER" -B "$P-sdl2" "${GEN[@]}" "${IOSFLAGS[@]}" -DCMAKE_BUILD_TYPE=Release -DSDL_SHARED=OFF \
          -DSDL_STATIC=ON -DSDL_TEST=OFF ${VISION:+-DSDL_OPENGLES=OFF -DSDL_OPENGL=OFF} -DCMAKE_INSTALL_PREFIX="$P" >/dev/null
    cmake --build "$P-sdl2" --target install -j"$JOBS" >/dev/null
fi
if [ ! -f "$P/lib/libgl4es.a" ]; then
    echo "Building gl4es for $SDK..."
    rm -f "$DEPS/gl4es/lib/libGL.a"
    cmake -S "$DEPS/gl4es" -B "$P-gl4es" "${GEN[@]}" "${IOSFLAGS[@]}" -DCMAKE_BUILD_TYPE=Release -DNOX11=ON -DNOEGL=ON \
          -DSTATICLIB=ON -DNO_GBM=ON -DNO_LOADER=ON >/dev/null
    cmake --build "$P-gl4es" -j"$JOBS" >/dev/null
    mkdir -p "$P/lib"; cp "$DEPS/gl4es/lib/libGL.a" "$P/lib/libgl4es.a"
fi
IOS_GL=${IOS_GL:-metalangle}
MGL=()
if [ "$IOS_GL" = metalangle ]; then
    MGL_REV=ec925142edeb1da3158fd8710ecc6dc2fb1f1f97      # kakashidinho/metalangle master, 2023-02-11
    if [ ! -d "$DEPS/metalangle/.git" ]; then
        echo "Downloading MetalANGLE..."
        git clone -q https://github.com/kakashidinho/metalangle "$DEPS/metalangle"
    fi
    ( cd "$DEPS/metalangle" && git checkout -q "$MGL_REV" )
    [ -d "$DEPS/metalangle/third_party/glslang/src/.git" ] || bash "$DEPS/metalangle/ios/xcode/fetchDependencies.sh" >/dev/null
    ( cd "$DEPS/metalangle" && git checkout -q -- src/libANGLE/renderer/metal/TextureMtl.mm )
    python3 packaging/ios/patch_metalangle.py "$DEPS/metalangle" >/dev/null   # uploads without GPU waits (see the script)
    python3 packaging/ios/patch_metalangle_vision.py "$DEPS/metalangle" >/dev/null   # visionOS: its shaders, no EAGL (see the script)
    if [ ! -f "$P/metalangle/Release-$SDK/libMetalANGLE_static.a" ] || [ packaging/ios/patch_metalangle.py -nt "$P/metalangle/Release-$SDK/libMetalANGLE_static.a" ] \
       || [ packaging/ios/patch_metalangle_vision.py -nt "$P/metalangle/Release-$SDK/libMetalANGLE_static.a" ]; then
        echo "Building MetalANGLE for $SDK (a few minutes)..."
        xcodebuild -project "$DEPS/metalangle/ios/xcode/OpenGLES.xcodeproj" -target MetalANGLE_static -configuration Release \
            -sdk $SDK ARCHS=arm64 ONLY_ACTIVE_ARCH=NO $MIN_VAR=$IOS_MIN ${VISION:+SUPPORTED_PLATFORMS="xros xrsimulator"} \
            SYMROOT="$P/metalangle" build >"$P-metalangle.log" 2>&1 \
            || fail "MetalANGLE did not build (see $P-metalangle.log)"
    fi
    MGL=(-DIOS_GL=metalangle -DIOS_METALANGLE_SRC="$DEPS/metalangle" -DIOS_METALANGLE_LIB="$P/metalangle/Release-$SDK")
elif [ "$IOS_GL" != eagl ]; then
    fail "IOS_GL=$IOS_GL: eagl or metalangle"
elif [ -n "$VISION" ]; then
    fail "visionOS has no OpenGL ES of its own: IOS_GL=metalangle (the default)"
fi
SDL_LDFLAGS=$(PKG_CONFIG_PATH= PKG_CONFIG_LIBDIR="$P/lib/pkgconfig" pkg-config --static --libs sdl2)
# SDL's flags name Apple's OpenGLES framework (its EAGL code, unused here): MetalANGLE goes first on the link line, or the
# linker takes Apple's gl* for every call MetalANGLE's own code (MGLLayer) makes by name
[ "$IOS_GL" = metalangle ] && SDL_LDFLAGS="$P/metalangle/Release-$SDK/libMetalANGLE_static.a $SDL_LDFLAGS"

# --- the games -----------------------------------------------------------------------------------------------------
# folder | target | name | bundle id suffix | MAME zips | optional zips | command line | touch layout | environment
TABLE="
propcycle|propcycl|Prop Cycle|propcycle|propcycl.zip||extracted|propcycle|PROPCYCL_NO_AUTOSTART=1
raverace|rr|Rave Racer|raveracer|raverace.zip namcoc74.zip||extracted --window|rr
tokyowar|tw|Tokyo Wars|tokyowars|tokyowar.zip||extracted --window|tokyowars
dirtdash|dd|Dirt Dash|dirtdash|dirtdash.zip|dirtdasha.zip|extracted --window|dirtdash
adillor|am|Armadillo Racing|armadilloracing|adillor.zip||extracted --window|trackball
airco22|ac|Air Combat 22|aircombat22|airco22b.zip||extracted --window|aircombat
timecris|tc|Time Crisis|timecrisis|timecris.zip||extracted --window|gun
acedriver|ad|Ace Driver|acedriver|acedrive.zip namcoc74.zip||extracted --window|rr
cybrcomm|cc|Cyber Commando|cybercommando|cybrcomm.zip namcoc74.zip||extracted --window|twinstick-cc
ridgera2|r2|Ridge Racer 2|ridgeracer2|ridgera2.zip namcoc74.zip||extracted --window|rr
ridgerac|rc|Ridge Racer|ridgeracer|ridgerac.zip namcoc74.zip||extracted --window|rr
victlap|vl|Victory Lap|victorylap|victlap.zip namcoc74.zip||extracted --window|rr
cybsled|cs21|Cyber Sled|cybersled|cybsled.zip namcoc67.zip namcoc68.zip||extracted --window|twinstick
aircomb|ac21|Air Combat|aircombat|aircomb.zip namcoc67.zip namcoc68.zip||extracted --window|aircombat
tc2|tc2|Time Crisis 2|timecrisis2|timecrs2.zip|namco_tssio.zip|--window|gun-esc
crszone|crszone|Crisis Zone|crisiszone|crszone.zip|namco_csz1.zip|--window|gun-esc
aking|aking|Angler King|anglerking|aking.zip|namco_fca10.zip|--window|angler
motoxgo|motoxgo|Motocross Go!|motocrossgo|motoxgo.zip||--window|motocross
"
VERSION=$(git describe --tags --always 2>/dev/null || echo dev); VERSION=${VERSION#v}
built=()
for G in "${GAMES[@]}"; do
    line=$(echo "$TABLE" | grep "^$G|") || fail "unknown game '$G' (one of: $(echo "$TABLE" | cut -d'|' -f1 | xargs))"
    IFS='|' read -r SHORT TGT NAME BID ZIPS EXTRA ARGS TOUCH ENVV <<< "$line"
    DIR=$SHORT; [ "$SHORT" = propcycle ] && DIR=.
    [ -n "$(ls -A "$DIR/extracted" 2>/dev/null)" ] || fail "$NAME: $DIR/extracted/ is empty -- its programs are translated from the ROMs at build time (docs/ROM_SETUP.md)"
    case "$DIR" in tc2|crszone|aking|motoxgo) [ -f "$DIR/sub.bin" ] || ( cd "$DIR" && python3 tools/make_prog.py extracted >/dev/null ) ;; esac
    echo "--- $NAME ($MODE, $IOS_GL)"
    ICON=$(python3 packaging/steamgriddb.py icon "$SHORT") || ICON=""     # drawn from its SteamGridDB logo, else the Linux icon
    CFG=(-S packaging/ios "${IOSFLAGS[@]}" -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_EXE_LINKER_FLAGS="$SDL_LDFLAGS"
         -DIOS_DEPS="$P" -DIOS_GL4ES_SRC="$DEPS/gl4es" -DGAME_DIR="$DIR" -DGAME_TARGET="$TGT" -DIOS_NAME="$NAME"
         -DIOS_BUNDLE_ID="io.github.namco2x.$BID${BUNDLE_SUFFIX:+.$BUNDLE_SUFFIX}" -DIOS_ZIPS="${ZIPS// /;}" -DIOS_EXTRA_ZIPS="${EXTRA// /;}"
         -DIOS_ARGS="${ARGS// /;}" -DIOS_TOUCH="$TOUCH" -DIOS_ENV="${ENVV// /;}" -DIOS_VERSION="$VERSION" -DIOS_GL=$IOS_GL -DIOS_ICON="$ICON" "${MGL[@]}")
    if [ "$MODE" = xcode ]; then
        XC=build-ios/$SHORT-${VISION:+vision-}xcode
        rm -rf "$XC/CMakeCache.txt" "$XC/CMakeFiles"
        # the compiler checks build a static library: an app would have to be signed before a team is chosen
        cmake -B "$XC" -G Xcode "${CFG[@]}" -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY ${TEAM:+-DCMAKE_XCODE_ATTRIBUTE_DEVELOPMENT_TEAM=$TEAM} >/dev/null
        echo "    open $XC/namco2x_ios.xcodeproj  (scheme $TGT; set your team under Signing & Capabilities)"
        continue
    fi
    B=build-ios/$SHORT-$SDK
    cmake -B "$B" "${GEN[@]}" "${CFG[@]}" >/dev/null
    cmake --build "$B" --target "$TGT" -j"$JOBS" 2>&1 | grep -E "error|FAILED" || true
    APP=$B/game/$TGT.app
    [ -x "$APP/$TGT" ] || fail "$NAME did not build (cmake --build $B --target $TGT for the full log)"
    # File > Restart restarts the game in place (ios_main.m): the graphics stack's variables it must leave alone
    [ -f "$B/link.map" ] && python3 packaging/ios/restart_keep.py "$B/link.map" "$APP/restart_keep.txt" >/dev/null
    if [ "$MODE" = device ]; then
        [ -n "$TEAM" ] || fail "--device needs TEAM=<your team ID> (or use --xcode and sign in Xcode)"
        IDENT=${SIGN_IDENTITY:-Apple Development}
        # a provisioning profile of the team's that covers the app: its own (TEAM.io.github.namco2x.<game>) first, else
        # the team's wildcard (TEAM.*), which Xcode makes once any app is run from it. Xcode 16 and later keep them in
        # ~/Library/Developer/Xcode/UserData/Provisioning Profiles, older ones in ~/Library/MobileDevice/.
        APPID=$TEAM.io.github.namco2x.$BID${BUNDLE_SUFFIX:+.$BUNDLE_SUFFIX}; PROFILE=""; WILD=""; NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
        for f in ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.mobileprovision \
                 ~/Library/MobileDevice/Provisioning\ Profiles/*.mobileprovision; do
            [ -f "$f" ] && security cms -D -i "$f" > "$B/profile.plist" 2>/dev/null || continue
            ID=$(plutil -extract Entitlements.application-identifier raw "$B/profile.plist" 2>/dev/null)
            EXP=$(plutil -extract ExpirationDate raw "$B/profile.plist" 2>/dev/null)
            [[ "$EXP" > "$NOW" ]] || continue
            if [ "$ID" = "$APPID" ]; then PROFILE=$f; break; fi
            [ "$ID" = "$TEAM.*" ] && [ -z "$WILD" ] && WILD=$f
        done
        PROFILE=${PROFILE:-$WILD}
        [ -n "$PROFILE" ] || fail "no provisioning profile of team $TEAM covers $APPID: build and run any app with
    that team from Xcode once (or use --xcode, which lets Xcode make the profile)"
        cp "$PROFILE" "$APP/embedded.mobileprovision"
        # the entitlements the profile grants, narrowed to this app (iOS refuses an app without application-identifier)
        cat > "$B/entitlements.plist" <<ENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>application-identifier</key><string>$APPID</string>
    <key>com.apple.developer.team-identifier</key><string>$TEAM</string>
    <key>get-task-allow</key><true/>
    <key>keychain-access-groups</key><array><string>$APPID</string></array>
</dict></plist>
ENT
        codesign --force --sign "$IDENT" --entitlements "$B/entitlements.plist" --timestamp=none "$APP"
        echo "    signed; install with:  xcrun devicectl device install app --device <name or id> $APP"
    else
        codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || true
        DEV=${SIM:-booted}
        if [ -n "$VISION" ] && [ -z "$SIM" ]; then          # the booted Apple Vision Pro, not an iPhone that may be booted too
            DEV=$(xcrun simctl list devices booted | sed -n '/-- visionOS/,/^--/p' | grep -o '([0-9A-F-]\{36\})' | head -1 | tr -d '()')
            [ -n "$DEV" ] || DEV=booted
        fi
        if [ "$DEV" != booted ] || xcrun simctl list devices booted | grep -q Booted; then
            xcrun simctl install "$DEV" "$APP" && echo "    installed on the simulator ($DEV)"
            if [ -z "$NO_LAUNCH" ]; then
                xcrun simctl launch "$DEV" "io.github.namco2x.$BID${BUNDLE_SUFFIX:+.$BUNDLE_SUFFIX}" >/dev/null && echo "    started"
            fi
        else
            echo "    no simulator is running: open Simulator, then  xcrun simctl install booted $APP"
        fi
    fi
    built+=("$APP")
done
[ ${#built[@]} -gt 0 ] && { echo; echo "Built:"; printf '    %s\n' "${built[@]}"; }
exit 0
