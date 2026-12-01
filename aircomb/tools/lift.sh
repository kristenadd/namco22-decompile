#!/bin/bash
# lift.sh [master|slave] -- Air Combat's two 68000 programs lifted to C (../../tools/lift/lift_game.sh): gen/acm_lifted.c (master,
# reset PC 0x1000) and gen/acs_lifted.c (slave, reset PC 0x68AA), from the images tools/setup_roms.py builds.
#   Seeds: tools/lift/acm_seeds.txt / acs_seeds.txt (what MAME ran: tools/mame/trace.sh + cov.py) and *_seeds_found.txt (jump
#   targets the lifted game itself hit: tools/discover.sh). LIFT_WORK=<dir> moves Ghidra's work folder (default ../build-lift).
set -e
cd "$(dirname "$0")/.."
L=../tools/lift/lift_game.sh
# the code pointers in the programs' data tables (tools/lift/ptrscan.py): low-priority seeds, *_seeds_scan.txt
python3 tools/lift/ptrscan.py aircomb_master.bin > tools/lift/acm_seeds_scan.txt
python3 tools/lift/ptrscan.py aircomb_slave.bin > tools/lift/acs_seeds_scan.txt
case "${1:-both}" in
    master) LIFT_BASE=acm $L . aircomb_master.bin 1000 ;;
    slave)  LIFT_BASE=acs $L . aircomb_slave.bin 68AA ;;
    *)      LIFT_BASE=acm $L . aircomb_master.bin 1000; LIFT_BASE=acs $L . aircomb_slave.bin 68AA ;;
esac
