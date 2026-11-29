#!/bin/bash
# lift.sh -- Ridge Racer's 68020 program, lifted to C: gen/rr_lifted.c, gen/rr_lifted.h (../tools/lift/: Ghidra headless + lift.py).
#   Seeds: tools/lift/seeds.txt (what MAME ran: tools/mame/trace.sh + cov.py) and tools/lift/seeds_found.txt (jump targets the
#   lifted game itself hit: tools/discover.sh). GHIDRA=<Ghidra install> if it is not found.
set -e
cd "$(dirname "$0")/.."
G=${GHIDRA:-}
for c in "$G" "$HOME/Utilities/Ghidra" /Applications/ghidra* /opt/ghidra* "$(dirname "$(command -v analyzeHeadless 2>/dev/null)")/.."; do
    [ -n "$c" ] && [ -x "$c/support/analyzeHeadless" ] && { G=$c; break; }
done
[ -x "$G/support/analyzeHeadless" ] || { echo "Ghidra not found: GHIDRA=/path/to/ghidra $0"; exit 1; }
[ -f ridgerac_main.bin ] || python3 ../acedriver/tools/setup_roms.py --game ridgerac --check || { echo "set up the ROMs first"; exit 1; }
W=$(cd .. && pwd)/build-lift/ridgerac; mkdir -p "$W/ghidra"
cat tools/lift/seeds.txt tools/lift/seeds_found.txt 2>/dev/null > "$W/seeds.txt"
# Ghidra, then the offset jump tables it does not follow (../tools/lift/jumptables.py), until no table adds a target
for pass in 1 2 3 4 5 6; do
    "$G/support/analyzeHeadless" "$W/ghidra" rc -overwrite -import ridgerac_main.bin -processor 68000:BE:32:MC68020 -loader BinaryLoader \
        -scriptPath "$(cd ../tools/lift && pwd)" -preScript SeedEntries.java "$W/seeds.txt" -postScript ExportPcode.java "$W/pcode.txt" > "$W/ghidra.log" 2>&1 \
        || { tail -20 "$W/ghidra.log"; exit 1; }
    grep "SeedEntries.java>" "$W/ghidra.log" | sed 's/.*> /ghidra: /' || true
    python3 ../tools/lift/jumptables.py "$W/pcode.txt" ridgerac_main.bin > "$W/jt.txt"
    [ -s "$W/jt.txt" ] || break
    cat "$W/jt.txt" >> "$W/seeds.txt"
done
python3 ../tools/lift/lift.py "$W/pcode.txt" gen rr --rom ridgerac_main.bin --entry 9C74   # the reset PC (src/rc_game.c)
