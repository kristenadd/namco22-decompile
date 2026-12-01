#!/bin/bash
# trace.sh SCENARIO FRAMES OUTDIR -- run Air Combat in MAME (the user's own ROMs) with the debugger tracing both 68000s, the C67
# master and slave DSPs, the 6809 and the C68, while play.lua plays SCENARIO (attract | play | test) for FRAMES frames. Writes
# OUTDIR/{main,slave,dspm,dsps,snd,c68}.tr; cov.py turns them into the coverage the lifter and the translators read
# (addresses only: no ROM data is kept). The traces are large: delete them once cov.py has read them.
#   ROMS=/path/to/roms (default ../Roms beside the repository)
#   TRACE_FROM=n  start the traces at frame n (default 0: from reset; the power-on tests alone take minutes when traced)
#   DSP_FRAMES=n  stop the two DSP traces n frames after they start (default 300: they are by far the largest and slowest)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SCEN=${1:-play}; FRAMES=${2:-21600}; OUT=${3:-trace-$SCEN}
ROMS=${ROMS:-$(cd "$HERE/../../../.." && pwd)/Roms}
mkdir -p "$OUT"; cd "$OUT"
printf 'skip_warnings 1\n' > ui.ini
printf 'go\n' > trace.cmd
SCENARIO=$SCEN FRAMES=$FRAMES TRACE=1 mame aircomb -inipath . -rompath "$ROMS" -debug -debugscript trace.cmd -skip_gameinfo \
    -autoboot_script "$HERE/play.lua" -video none -sound none -nothrottle -nvram_directory nvram > mame.log 2>&1 || true
ls -la *.tr
