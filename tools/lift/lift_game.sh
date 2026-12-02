#!/bin/bash
# lift_game.sh GAME_DIR PROGRAM_IMAGE ENTRY -- a System 22 game's 68020 program, lifted to C: GAME_DIR/gen/rr_lifted.c + .h.
#   GAME_DIR/tools/lift/seeds.txt (and seeds_found.txt, if there) are the seeds (see tools/lift/README.md); ENTRY is the reset PC,
#   exported as L_<ENTRY> for the game's table. A board with more than one program (System 21: two 68000s) names each one:
#   LIFT_BASE=<base> writes gen/<base>_lifted.c from tools/lift/<base>_seeds.txt (+ <base>_seeds_found.txt, <base>_seeds_scan.txt). LIFT_WORK=<dir>: the
#   work folder (default build-lift/; Ghidra refuses a project path with a folder whose name starts with a dot). Ghidra is looked for in $GHIDRA, ~/Utilities/Ghidra, /Applications, /opt, the PATH.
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
BASE=${LIFT_BASE:-rr}; SEEDS=seeds; [ -n "$LIFT_BASE" ] && SEEDS=${LIFT_BASE}_seeds
W=${LIFT_WORK:-$TOP/build-lift}/$(basename "$GAME")${LIFT_BASE:+_$LIFT_BASE}; mkdir -p "$W/ghidra"
# tools/lift/copies.txt (<base>_copies.txt): blocks the program copies out of its ROM and runs elsewhere (romimage.py)
COPIES=$GAME/tools/lift/${LIFT_BASE:+${LIFT_BASE}_}copies.txt; export LIFT_COPIES=$COPIES
{ cat tools/lift/$SEEDS.txt; cat tools/lift/${SEEDS}_found.txt tools/lift/${SEEDS}_scan.txt 2>/dev/null || true; } > "$W/seeds.txt"
# Ghidra, then the jump tables it does not follow (jumptables.py), until no table adds a target. Run from $W: Ghidra takes a
# script of the same name in the working folder over -scriptPath.
for pass in 1 2 3 4 5 6; do
    ( cd "$W" && "$G/support/analyzeHeadless" "$W/ghidra" lift -overwrite -import "$GAME/$IMG" -processor 68000:BE:32:MC68020 \
        -loader BinaryLoader -scriptPath "$LIFT" -preScript SeedEntries.java "$W/seeds.txt" "$COPIES" -postScript ExportPcode.java "$W/pcode.txt" \
        > "$W/ghidra.log" 2>&1 ) || { tail -20 "$W/ghidra.log"; exit 1; }
    grep "SeedEntries.java>" "$W/ghidra.log" | sed 's/.*> /ghidra: /' | sort -u || true
    python3 "$LIFT/jumptables.py" "$W/pcode.txt" "$IMG" > "$W/jt.txt"
    [ -s "$W/jt.txt" ] || break
    cat "$W/jt.txt" >> "$W/seeds.txt"
done
python3 "$LIFT/lift.py" "$W/pcode.txt" gen "$BASE" --rom "$IMG" --entry "$ENTRY"
