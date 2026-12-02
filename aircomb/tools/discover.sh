#!/bin/bash
# discover.sh [BUILD_DIR] [ROUNDS] -- find the 68000 code MAME's traces did not reach: run the lifted game headless (attract, coined
# games with scripted inputs, a random walk over every input with the test switch on for a while); every "jump to an address that is
# no known instruction" target goes into tools/lift/acm_seeds_found.txt (master) or acs_seeds_found.txt (slave), that program is
# lifted again (tools/lift.sh) and the game rebuilt, until a whole round is clean. As ridgerac/tools/discover.sh does.
set -e
cd "$(dirname "$0")/.."
B=${1:-../build-mac/aircomb}; ROUNDS=${2:-40}; FR=${FRAMES:-6000}
touch tools/lift/acm_seeds_found.txt tools/lift/acs_seeds_found.txt
export CS_COINS=4                                 # Air Combat: four coins a credit (src/host/s21_main.c's scripted cabinet)
run() {   # args...
    "$B/ac21" extracted --frames "${RUN_FRAMES:-$FR}" "$@" 2>&1 | grep -oE "\[s21-(master|slave)\] \[TRAP\] f[0-9]+ at 0x[0-9A-F]+ -> 0x[0-9A-F]+: jump to an address that is no known instruction" || true
}
for r in $(seq 1 "$ROUNDS"); do
    T=$( { run &
           run --coin 600 --start 800 --play 860 &
           run --coin 900 --start 1100 --play 1200 &
           RUN_FRAMES=12000 run --coin 1500 --start 1700 --play 1900 &
           RUN_FRAMES=30000 run --coin 1500 --start 1700 --play 1900 &     # a whole game and the attract cycle after it
           RUN_FRAMES=30000 run &                                           # every attract demo
           CS_FUZZ=1 run &
           CS_FUZZ=2 CS_FUZZ_TEST=1500:3000 run &
           CS_FUZZ=3 CS_FUZZ_TEST=600:4000 run &
           for k in 11 12 13 14 15 16; do RUN_FRAMES=15000 CS_FUZZ=$k run & done   # long random walks: coined games, odd menus
           wait; } | sort -u)
    any=0
    for cpu in master slave; do
        f=tools/lift/acm_seeds_found.txt; [ $cpu = slave ] && f=tools/lift/acs_seeds_found.txt
        NEW=$(echo "$T" | grep "s21-$cpu" | grep -oE -- "-> 0x[0-9A-F]+" | sed 's/-> 0x0*//' | sort -u)
        [ -n "$NEW" ] || continue
        any=1
        echo "round $r: $cpu: $(echo "$NEW" | wc -l | tr -d ' ') new: $(echo $NEW)"
        STUCK=1; for a in $NEW; do grep -qx "D $a" "$f" || STUCK=0; done
        if [ $STUCK = 1 ]; then echo "round $r: these were seeded already and still trap -- look at them by hand"; exit 1; fi
        for a in $NEW; do echo "D $a" >> "$f"; done
        tools/lift.sh $cpu | grep lifted
    done
    if [ $any = 0 ]; then echo "round $r: clean"; exit 0; fi
    if ! cmake --build "$B" --target ac21 > "$B/discover_build.log" 2>&1; then grep -E "error|FAILED" "$B/discover_build.log" | head; exit 1; fi
done
