#!/bin/bash
# lift.sh -- Victory Lap's 68020 program, lifted to C: gen/rr_lifted.c, gen/rr_lifted.h (../tools/lift/lift_game.sh).
#   Seeds: tools/lift/seeds.txt (what MAME ran: tools/mame/trace.sh + cov.py) and tools/lift/seeds_found.txt (jump targets the
#   lifted game itself hit: tools/discover.sh). 0x47C is the reset PC (src/vl_game.c).
exec "$(dirname "$0")/../../tools/lift/lift_game.sh" "$(dirname "$0")/.." victlap_main.bin 47C
