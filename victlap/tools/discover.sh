#!/bin/bash
# discover.sh [BUILD_DIR] [ROUNDS] -- find the code MAME's traces did not reach: run the lifted game headless through attract, coined
# races and the test menu (RR_TEST_INPUTS: the Test switch, INPUTS 0x0400, held on; gas and the shift lever pulsed to walk the menus);
# every "jump to an address that is no known instruction" target goes into tools/lift/seeds_found.txt, the program is lifted again
# (tools/lift.sh) and rebuilt, until a whole run is clean. As ridgerac/tools/discover.sh, and it also reports a run that stops for
# another reason (the sound program reaching untranslated code: "sound stopped"), which no seed fixes.
set -e
cd "$(dirname "$0")/.."
B=${1:-../build-mac/victlap}; ROUNDS=${2:-40}
touch tools/lift/seeds_found.txt
run() {   # scenario name, args...
    local name=$1; shift
    "$B/vl" extracted "$@" 2>&1 | grep -oE "\[TRAP\] f[0-9]+ at 0x[0-9A-F]+ -> 0x[0-9A-F]+: jump to an address that is no known instruction|.*(sound stopped|-- stopping).*" \
        | sed "/no known instruction/!s/^/$name: /" || true
}
for r in $(seq 1 "$ROUNDS"); do
    T=$( { run attract --frames 6000 &
           # coined races: the wheel's position at each select screen (transmission, class, course) picks it, driven in different ways
           for sel in 0x800 0x300 0xD00 0x500 0xB00; do
               run race --frames 9000 --coin 900,960,1020,1080 --gas 1500 --steer 1200:$sel --steer 2400:0x800 --steer 3000:0x600 \
                   --steer 3600:0xA00 --steer 4200:0x800 --steer 6000:0xC00 --steer 6400:0x500 &
               RR_TEST_INPUTS=3000-16000:2@400/6,3000-16000:1@700/6 run race2 --frames 16000 --coin 900,960,1020,1080 --gas 1500 \
                   --steer 1200:$sel --steer 2400:0x700 --steer 2900:0x900 --steer 3300:0x400 --steer 4000:0xC80 --steer 5200:0x800 \
                   --steer 7000:0x300 --steer 9000:0xD00 &
           done
           for p in 1 2 3 4 5 6 7; do   # the test menu: item p (Shift Up moves the cursor down), then gas pulses on each page
               ups=""; for k in $(seq 1 $p); do ups="$ups,$((1000 + 60 * k))-$((1005 + 60 * k)):2"; done
               RR_TEST_INPUTS="700-9000:400$ups,1600-9000:10000@240/8,2500-9000:2@500/6" run test$p --frames 9000 \
                   --steer 900:0x400 --steer 1800:0xC00 --steer 2700:0x800 --steer 3600:0x300 --steer 4500:0xD00 &
           done
           wait; } | sort -u)
    NEW=$(echo "$T" | grep "no known instruction" | grep -oE -- "-> 0x[0-9A-F]+" | sed 's/-> 0x//' | sort -u)
    # the sound program reaching code it has no translation for, or the run stopping for another reason: no seed fixes these
    OTHER=$(echo "$T" | grep -v "no known instruction" | grep -v "jump to an address that is no known" | grep -v "^$" || true)
    if [ -z "$NEW" ]; then
        if [ -n "$OTHER" ]; then echo "round $r: no new code, but:"; echo "$OTHER"; exit 1; fi
        echo "round $r: clean"; exit 0
    fi
    echo "round $r: $(echo "$NEW" | wc -l | tr -d ' ') new: $(echo $NEW)"
    STUCK=1; for a in $NEW; do grep -qx "D $a" tools/lift/seeds_found.txt || STUCK=0; done
    if [ $STUCK = 1 ]; then echo "round $r: these were seeded already and still trap -- look at them by hand"; exit 1; fi
    for a in $NEW; do echo "D $a" >> tools/lift/seeds_found.txt; done
    tools/lift.sh | grep lifted
    if ! cmake --build "$B" --target vl > "$B/discover_build.log" 2>&1; then grep -E "error|FAILED" "$B/discover_build.log" | head; exit 1; fi
done
