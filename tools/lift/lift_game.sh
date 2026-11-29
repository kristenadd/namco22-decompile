#!/bin/bash
# lift_game.sh GAME_DIR PROGRAM_IMAGE ENTRY -- a System 22 game's 68020 program, lifted to C: GAME_DIR/gen/rr_lifted.c + .h.
#   GAME_DIR/tools/lift/seeds.txt (and seeds_found.txt, if there) are the seeds (see tools/lift/README.md); ENTRY is the reset PC,
#   exported as L_<ENTRY> for the game's table. Ghidra is looked for in $GHIDRA, ~/Utilities/Ghidra, /Applications, /opt, the PATH.
set -e
GAME=$(cd "$1" && pwd); IMG=$2; ENTRY=$3
LIFT=$(cd "$(dirname "$0")" && pwd); TOP=$(cd "$LIFT/../.." && pwd)
G=${GHIDRA:-}
for c in "$G" "$HOME/Utilities/Ghidra" /Applications/ghidra* /opt/ghidra* "$(dirname "$(command -v analyzeHeadless 2>/dev/null)")/.."; do
    [ -n "$c" ] && [ -x "$c/support/analyzeHeadless" ] && { G=$c; break; }
done
[ -x "$G/support/analyzeHeadless" ] || { echo "Ghidra not found: GHIDRA=/path/to/ghidra $0 ..."; exit 1; }
cd "$GAME"
[ -f "$IMG" ] || { echo "$GAME/$IMG is missing: set up the ROMs first"; exit 1; }
W=$TOP/build-lift/$(basename "$GAME"); mkdir -p "$W/ghidra"
{ cat tools/lift/seeds.txt; cat tools/lift/seeds_found.txt 2>/dev/null || true; } > "$W/seeds.txt"
# Ghidra, then the jump tables it does not follow (jumptables.py), until no table adds a target. Run from $W: Ghidra takes a
# script of the same name in the working folder over -scriptPath.
for pass in 1 2 3 4 5 6; do
    ( cd "$W" && "$G/support/analyzeHeadless" "$W/ghidra" lift -overwrite -import "$GAME/$IMG" -processor 68000:BE:32:MC68020 \
        -loader BinaryLoader -scriptPath "$LIFT" -preScript SeedEntries.java "$W/seeds.txt" -postScript ExportPcode.java "$W/pcode.txt" \
        > "$W/ghidra.log" 2>&1 ) || { tail -20 "$W/ghidra.log"; exit 1; }
    grep "SeedEntries.java>" "$W/ghidra.log" | sed 's/.*> /ghidra: /' || true
    python3 "$LIFT/jumptables.py" "$W/pcode.txt" "$IMG" > "$W/jt.txt"
    [ -s "$W/jt.txt" ] || break
    cat "$W/jt.txt" >> "$W/seeds.txt"
done
python3 "$LIFT/lift.py" "$W/pcode.txt" gen rr --rom "$IMG" --entry "$ENTRY"
