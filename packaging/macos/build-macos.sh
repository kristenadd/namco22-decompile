#!/bin/bash
# Build the macOS versions of the games: one .app per game in apple-release/macos/. See docs/APPLE.md.
#
#   packaging/macos/build-macos.sh [ROMDIR]
#
# ROMDIR (optional): a folder of MAME ROM zips. tools/assemble_roms.py finds every set in it and installs each
# into its game's extracted/ folder first. Each game's sound and master-DSP programs are translated to C from
# its ROMs at BUILD time (as on Linux and Windows), so a game whose extracted/ folder is empty is skipped.
# The ROMs are never copied into an .app: each game unpacks the player's own zips on first start, from
#   ~/Library/Application Support/namco-2x-systems/<game>/roms/
#
# Environment:
#   GAMES="raverace propcycle ..."   build only these (the folder names below; propcycle = the top folder)
#   ARCHS="arm64 x86_64"             Apple Silicon only by default; add x86_64 for universal (Intel) apps
#   JOBS=N                           parallel compiles (default: one per 2 GB of memory, at most the CPU count)
# Needs Xcode's command-line tools (clang), cmake, ninja (or make) and python3. SDL2 is downloaded and built
# as a static library the first time, into build-mac/deps/, so the apps need nothing installed.
set -e
cd "$(dirname "$0")/../.."
TOP=$PWD
fail() { printf '\n*** %s\n\n' "$*" >&2; exit 1; }
for t in clang cmake python3 curl; do command -v "$t" >/dev/null || fail "'$t' is missing (xcode-select --install; brew install cmake)"; done
GEN=("-G" "Unix Makefiles"); command -v ninja >/dev/null && GEN=("-G" "Ninja")

ARCHS=${ARCHS:-$(uname -m)}
CM_ARCHS=$(echo "$ARCHS" | tr ' ' ';')
MIN_MACOS=11.0
if [ -z "$JOBS" ]; then
    mem_gb=$(( $(sysctl -n hw.memsize) / 1073741824 )); JOBS=$(( mem_gb / 2 )); ncpu=$(sysctl -n hw.ncpu)
    [ "$JOBS" -gt "$ncpu" ] && JOBS=$ncpu; [ "$JOBS" -lt 1 ] && JOBS=1
fi

# --- SDL2, static ------------------------------------------------------------------------------------------
SDL_VER=2.32.10
SDL_SHA=5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165
DEPS=$TOP/build-mac/deps
SDLP=$DEPS/sdl2-macos-$(echo "$ARCHS" | tr ' ' '-')
mkdir -p "$DEPS"
if [ ! -f "$DEPS/SDL2-$SDL_VER/CMakeLists.txt" ]; then
    echo "Downloading SDL2 $SDL_VER..."
    curl -fsSL -o "$DEPS/sdl2.tgz" "https://github.com/libsdl-org/SDL/releases/download/release-$SDL_VER/SDL2-$SDL_VER.tar.gz"
    echo "$SDL_SHA  $DEPS/sdl2.tgz" | shasum -a 256 -c - >/dev/null || fail "SDL2 download: checksum mismatch"
    tar -C "$DEPS" -xzf "$DEPS/sdl2.tgz"
fi
if [ ! -f "$SDLP/lib/libSDL2.a" ]; then
    echo "Building SDL2 ($ARCHS)..."
    cmake -S "$DEPS/SDL2-$SDL_VER" -B "$SDLP-build" "${GEN[@]}" -DCMAKE_BUILD_TYPE=Release -DSDL_SHARED=OFF -DSDL_STATIC=ON \
          -DSDL_TEST=OFF -DCMAKE_OSX_ARCHITECTURES="$CM_ARCHS" -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_MACOS \
          -DCMAKE_INSTALL_PREFIX="$SDLP" >/dev/null
    cmake --build "$SDLP-build" --target install -j"$JOBS" >/dev/null
fi
export PKG_CONFIG_PATH="$SDLP/lib/pkgconfig"
# the games' CMakeLists link SDL2's library names only; a static SDL2 also needs its frameworks
SDL_LDFLAGS=$(pkg-config --static --libs sdl2 2>/dev/null) || SDL_LDFLAGS="-L$SDLP/lib -lSDL2 -framework CoreVideo -framework Cocoa -framework IOKit -framework ForceFeedback -framework Carbon -framework CoreAudio -framework AudioToolbox -framework AVFoundation -framework Foundation -weak_framework GameController -weak_framework Metal -weak_framework QuartzCore -weak_framework CoreHaptics"
command -v pkg-config >/dev/null || fail "pkg-config is missing (brew install pkg-config)"

# --- the ROMs (optional) -----------------------------------------------------------------------------------
if [ -n "${1:-}" ]; then
    [ -d "$1" ] || fail "$1 is not a folder"
    python3 tools/assemble_roms.py "$1" "$TOP/build-mac/romsets" --install || echo "(some sets are incomplete: those games are skipped)"
fi

# --- the games ---------------------------------------------------------------------------------------------
# folder | CMake target | app name | launcher key | icon (packaging/linux/pkg/<icon>.png) | bundle id suffix | menu bar name
# (the last is optional: the name in the menu bar, CFBundleName, when it differs from the app's file name -- a colon cannot be
# in a file name)
TABLE="
.|propcycl|Prop Cycle|prop|propcycle|propcycle
raverace|rr|Rave Racer|rave|raveracer|raveracer
tokyowar|tw|Tokyo Wars|tokyo|tokyowars|tokyowars
dirtdash|dd|Dirt Dash|dirt|dirtdash|dirtdash
adillor|am|Armadillo Racing|am|armadilloracing|armadilloracing
airco22|ac|Air Combat 22|ac|aircombat22|aircombat22
timecris|tc|Time Crisis|tc|timecrisis|timecrisis
acedriver|ad|Ace Driver|ace|acedriver|acedriver
cybrcomm|cc|Cyber Commando|cc|cybercommando|cybercommando
ridgera2|r2|Ridge Racer 2|r2|ridgeracer2|ridgeracer2
ridgerac|rc|Ridge Racer|rr1|ridgeracer|ridgeracer
victlap|vl|Ace Driver Victory Lap|vl|victorylap|victorylap|Ace Driver: Victory Lap
cybsled|cs21|Cyber Sled|cs|cybersled|cybersled
aircomb|ac21|Air Combat|ac21|aircombat|aircombat
tc2|tc2|Time Crisis 2|tc2|timecrisis2|timecrisis2
crszone|crszone|Crisis Zone|csz|crisiszone|crisiszone
aking|aking|Angler King|ak|anglerking|anglerking
motoxgo|motoxgo|Motocross Go!|mx|motocrossgo|motocrossgo
"
VERSION=$(git describe --tags --always 2>/dev/null || echo dev)
OUT=$TOP/apple-release/macos
mkdir -p "$OUT"
built=(); skipped=()
while IFS='|' read -r DIR TGT NAME KEY ICON BID MENU; do
    MENU=${MENU:-$NAME}
    [ -n "$DIR" ] || continue
    short=$DIR; [ "$DIR" = . ] && short=propcycle
    if [ -n "$GAMES" ] && [[ " $GAMES " != *" $short "* ]]; then continue; fi
    if [ -z "$(ls -A "$DIR/extracted" 2>/dev/null)" ]; then
        echo "--- $NAME: skipped ($DIR/extracted/ is empty: install its ROMs first, see docs/ROM_SETUP.md)"; skipped+=("$NAME"); continue
    fi
    echo "--- $NAME"
    case "$DIR" in tc2|crszone|aking|motoxgo)        # System 23: the H8 programs are translated from images made from the ROMs
        [ -f "$DIR/sub.bin" ] && [ -f "$DIR/io.bin" ] || ( cd "$DIR" && python3 tools/make_prog.py extracted >/dev/null ) ;;
    esac
    B=$TOP/build-mac/$short; PCFLAG=""; [ "$DIR" = . ] && PCFLAG="-DPROPCYCL_DEV_TOOLS=OFF"
    cmake -S "$DIR" -B "$B" "${GEN[@]}" -DCMAKE_BUILD_TYPE=RelWithDebInfo \
          -DCMAKE_OSX_ARCHITECTURES="$CM_ARCHS" -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_MACOS \
          -DCMAKE_EXE_LINKER_FLAGS="$SDL_LDFLAGS" ${PCFLAG} >/dev/null
    cmake --build "$B" --target "$TGT" -j"$JOBS" 2>&1 | grep -E "error|FAILED" || true
    [ -x "$B/$TGT" ] || fail "$NAME did not build (cmake --build $B --target $TGT for the full log)"

    # the .app: the game binary, the shared launcher (folders, first-start unpack, play options) and a stub that starts it
    APP="$OUT/$NAME.app"; rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp "$B/$TGT" "$APP/Contents/MacOS/$TGT"
    strip -S "$APP/Contents/MacOS/$TGT" 2>/dev/null || true
    cp packaging/linux/pkg/namco-2x-launch "$APP/Contents/MacOS/"
    [ -f "$DIR/${DIR}_subtitles.txt" ] && cp "$DIR/${DIR}_subtitles.txt" "$APP/Contents/MacOS/"
    EXE=$(echo "$NAME" | tr -d ' ')
    cat > "$APP/Contents/MacOS/$EXE" <<RUN
#!/bin/sh
# $NAME: the same launcher as the Linux packages. Each game plays from
# ~/Library/Application Support/namco-2x-systems/<game>/ (its roms/, the unpacked chips, settings, scores).
HERE=\$(cd "\$(dirname "\$0")" && pwd)
export NAMCO2X_LIB="\$HERE" XDG_DATA_HOME="\$HOME/Library/Application Support"
exec "\$HERE/namco-2x-launch" $KEY "\$@"
RUN
    chmod 755 "$APP/Contents/MacOS/$EXE" "$APP/Contents/MacOS/namco-2x-launch"
    ICONKEY=""
    # drawn from the game's SteamGridDB logo in macOS's rounded square (1024 px; packaging/steamgriddb.py, with your API
    # key), else the Linux icon (256 px)
    ISRC=$(python3 packaging/steamgriddb.py icon "$short" --macos) || ISRC="packaging/linux/pkg/$ICON.png"
    if [ -f "$ISRC" ]; then
        IMAX=$(sips -g pixelWidth "$ISRC" | awk '/pixelWidth/ {print $2}')
        IS=$(mktemp -d)/icon.iconset; mkdir -p "$IS"
        for s in 16 32 128 256 512; do
            [ $s -le "$IMAX" ] && sips -s format png -z $s $s "$ISRC" --out "$IS/icon_${s}x${s}.png" >/dev/null
            d=$((s * 2)); [ $d -le "$IMAX" ] && sips -s format png -z $d $d "$ISRC" --out "$IS/icon_${s}x${s}@2x.png" >/dev/null
        done
        iconutil -c icns "$IS" -o "$APP/Contents/Resources/icon.icns" && ICONKEY="<key>CFBundleIconFile</key><string>icon</string>"
    fi
    cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$MENU</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>io.github.namco2x.$BID</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION#v}</string>
  <key>CFBundleVersion</key><string>${VERSION#v}</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.arcade-games</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>GCSupportsControllerUserInteraction</key><true/>
  $ICONKEY
</dict></plist>
PLIST
    codesign --force --deep -s - "$APP" 2>/dev/null || echo "(codesign failed: the app still runs on this Mac)"
    built+=("$NAME")
done <<< "$TABLE"

echo
echo "Built ${#built[@]} app(s) in $OUT:"; for n in "${built[@]}"; do echo "    $n.app"; done
[ ${#skipped[@]} -gt 0 ] && { echo "Skipped (no ROMs installed):"; for n in "${skipped[@]}"; do echo "    $n"; done; }
cat <<EOF

Put each game's MAME zips in ~/Library/Application Support/namco-2x-systems/<game>/roms/ (or ~/Downloads)
and open the app; the first start unpacks them. Copy the apps to /Applications if you like.
EOF
