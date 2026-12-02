#!/bin/bash
# trace.sh SCENARIO FRAMES OUTDIR -- run Ace Driver: Victory Lap in MAME (the user's own ROMs) with the debugger tracing the 68020, the master
# DSP and the sound MCU, while play.lua plays SCENARIO (attract | race | test) for FRAMES frames. Writes OUTDIR/{main,master,mcu}.tr;
# cov.py turns them into the coverage the lifter and the translators read (addresses only: no ROM data is kept).
#   ROMS=/path/to/roms (default ../Roms beside the repository)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SCEN=${1:-race}; FRAMES=${2:-21600}; OUT=${3:-trace-$SCEN}
ROMS=${ROMS:-$(cd "$HERE/../../../.." && pwd)/Roms}
mkdir -p "$OUT"; cd "$OUT"
printf 'skip_warnings 1\n' > ui.ini
cat > trace.cmd <<CMD
trace master.tr,master,noloop
trace mcu.tr,mcu,noloop
go
CMD
SCENARIO=$SCEN FRAMES=$FRAMES mame victlap -inipath . -rompath "$ROMS" -debug -debugscript trace.cmd \
    -autoboot_script "$HERE/play.lua" -video none -sound none -nothrottle > mame.log 2>&1 || true
ls -la *.tr
