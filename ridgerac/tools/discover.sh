#!/bin/bash
# discover.sh [BUILD_DIR] [ROUNDS] -- find the code MAME's traces did not reach: run the lifted game headless through attract, a coined
# race and the test menu (RR_DSW: the Test switch on; scripted inputs); every "jump to an address that is no known instruction" target goes into
# tools/lift/seeds_found.txt, the program is lifted again (tools/lift.sh) and rebuilt, until a whole run is clean.
set -e
cd "$(dirname "$0")/.."
B=${1:-../build-mac/ridgerac}; ROUNDS=${2:-40}
touch tools/lift/seeds_found.txt
run() {   # scenario name, args...
    local name=$1; shift
    "$B/rc" extracted "$@" 2>&1 | grep -oE "\[TRAP\] f[0-9]+ at 0x[0-9A-F]+ -> 0x[0-9A-F]+: jump to an address that is no known instruction" || true
}
for r in $(seq 1 "$ROUNDS"); do
    T=$( { run attract --frames 4000 &
           # a coined race on each level (the wheel's position at the select screen picks it), driven in different ways
           for sel in 0x800 0x400 0xC00 0x300 0xD00; do
               run race --frames 9000 --coin 900,960,1020 --gas 1500 --steer 1200:$sel --steer 2400:0x800 --steer 3000:0x600 \
                   --steer 3600:0xA00 --steer 4200:0x800 --steer 6000:0xC00 --steer 6400:0x500 &
               run race2 --frames 16000 --coin 900,960,1020 --gas 1500 --steer 1200:$sel --steer 2400:0x700 --steer 2900:0x900 \
                   --steer 3300:0x400 --steer 4000:0xC80 --steer 5200:0x800 --steer 7000:0x300 --steer 9000:0xD00 &
           done
           RR_DSW=FFFEFFFF run test --frames 6000 --gas 2000 --steer 900:0x400 --steer 1800:0xC00 --steer 2700:0x800 --steer 3600:0x300 --steer 4500:0xD00 &
           wait; } | sort -u)
    NEW=$(echo "$T" | grep -oE -- "-> 0x[0-9A-F]+" | sed 's/-> 0x//' | sort -u)
    if [ -z "$NEW" ]; then echo "round $r: clean"; exit 0; fi
    echo "round $r: $(echo "$NEW" | wc -l | tr -d ' ') new: $(echo $NEW)"
    STUCK=1; for a in $NEW; do grep -qx "D $a" tools/lift/seeds_found.txt || STUCK=0; done
    if [ $STUCK = 1 ]; then echo "round $r: these were seeded already and still trap -- look at them by hand"; exit 1; fi
    for a in $NEW; do echo "D $a" >> tools/lift/seeds_found.txt; done
    tools/lift.sh | grep lifted
    if ! cmake --build "$B" --target rc > "$B/discover_build.log" 2>&1; then grep -E "error|FAILED" "$B/discover_build.log" | head; exit 1; fi
done
