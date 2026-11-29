#!/bin/bash
# lift.sh -- Ridge Racer 2's 68020 program, lifted to C: gen/rr_lifted.c, gen/rr_lifted.h (../tools/lift/lift_game.sh).
#   Seeds: tools/lift/seeds.txt, the function entries and instructions of the earlier lifter's output, so the program is lifted
#   with the same code found. 0xCCD0 is the reset PC (src/r2_game.c).
exec "$(dirname "$0")/../../tools/lift/lift_game.sh" "$(dirname "$0")/.." ridgera2_main.bin CCD0
