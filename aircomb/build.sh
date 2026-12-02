#!/bin/bash
# Build Air Combat (Namco System 21, on Cyber Sled's shared host: ../cybsled/host.cmake).
#
#   ./build.sh /path/to/aircomb.zip /path/to/namcoc67.zip /path/to/namcoc68.zip     first time
#   ./build.sh                                                                        later: just rebuild
#
# The ROM sets are MAME's aircomb.zip (Air Combat, AC2 US), namcoc67.zip (c67.bin, the C67 DSP's internal ROM) and
# namcoc68.zip (c68.bin, the C68 I/O MCU's internal ROM).
# Without paths this looks in this folder, the folder above, roms/ and ~/Downloads. Missing tools? Run ../install-deps.sh.
set -e
ARGS=()
for a in "$@"; do ARGS+=("$(realpath -m -- "$a" 2>/dev/null || realpath -- "$a")"); done
set -- ${ARGS[@]+"${ARGS[@]}"}
cd "$(dirname "$0")"

fail() { printf '\n*** %s\n\n' "$*" >&2; exit 1; }

CC=${CC:-gcc}; [ "$(uname)" = Darwin ] && CC=${CC_MAC:-clang}
for t in "$CC" cmake make pkg-config python3; do
    command -v "$t" >/dev/null 2>&1 || fail "'$t' is not installed. Run ../install-deps.sh first."
done
pkg-config --exists sdl2 || fail "SDL2 development files are missing. Run ../install-deps.sh first."

if [ $# -gt 0 ]; then
    python3 tools/setup_roms.py "$@" || exit 1
elif ! python3 tools/setup_roms.py --check; then
    ZIPS=()
    for z in aircomb.zip namcoc67.zip namcoc68.zip; do
        for d in . .. roms ../roms "$HOME/Downloads"; do
            if [ -f "$d/$z" ]; then ZIPS+=("$d/$z"); echo "Found ROMs: $d/$z"; break; fi
        done
    done
    [ ${#ZIPS[@]} -gt 0 ] && python3 tools/setup_roms.py "${ZIPS[@]}" || true
    python3 tools/setup_roms.py --check || fail \
"No ROMs yet. Run:   ./build.sh /path/to/aircomb.zip /path/to/namcoc67.zip /path/to/namcoc68.zip
    (MAME's Air Combat, C67 and C68 sets. They are not included: you need your own copy.)"
fi

# The game's two 68000 programs are big generated C (gen/acm_lifted.c, gen/acs_lifted.c): compiled one at a time (-j1) on Linux,
# so the first build takes several minutes.
if [ -f build/CMakeCache.txt ] && ! grep -q "CMAKE_C_COMPILER:[A-Z]*=.*$CC" build/CMakeCache.txt; then
    rm -rf build
fi
LDF=""; [ "$(uname)" = Darwin ] && LDF="-framework Cocoa"     # the macOS menu (packaging/apple/native_menu.m)
cmake -S . -B build -DCMAKE_C_COMPILER="$CC" -DCMAKE_BUILD_TYPE=RelWithDebInfo ${LDF:+-DCMAKE_EXE_LINKER_FLAGS="$LDF"}
cmake --build build --target ac21 -j"${JOBS:-1}"

printf '\nDone! From the top folder, start the game with:   ./launch.sh ac21\n'
printf '  5 = coin   1/Enter = start   arrows = stick   A/Z = throttle   Ctrl/Space = trigger   Alt/X = missile   F2 = test switch   Esc = menu\n\n'
