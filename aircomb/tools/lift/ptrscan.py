#!/usr/bin/env python3
"""ptrscan.py PROG.bin [MIN_RUN] -- code pointers in a 68000 program's data, as low-priority seeds ("J addr", tools/lift/SeedEntries.java).

Air Combat keeps its objects' handlers in records and tables of 32-bit code addresses (0x27680 records of 0x22 bytes, 0x37B8E,
0x2A984, 0x721C ...) that the program calls through a register, so neither Ghidra nor jumptables.py sees them; the lifted game
trapped on them one at a time. This takes every run of at least MIN_RUN (3) consecutive longs, on any even offset, that all look
like code addresses (even, 0x400..the end of the image), where at least half the targets follow an rts / rte / jmp / bra (the end
of the code before a routine). A wrong seed costs little: SeedEntries takes J seeds after every trusted one and Ghidra never
overwrites an instruction. Prints the seeds; addresses only.
"""
import sys

rom = open(sys.argv[1], "rb").read()
min_run = int(sys.argv[2]) if len(sys.argv) > 2 else 3
end = len(rom)


def ptr(o):
    v = int.from_bytes(rom[o:o + 4], "big")
    return v if (v & 1) == 0 and 0x400 <= v < end else None


def after_end(t):
    p = rom[t - 2:t]
    return p in (b"\x4e\x75", b"\x4e\x73") or rom[t - 6:t - 4] == b"\x4e\xf9" or rom[t - 2] == 0x60


seeds = set()
o = 0x400
while o + 4 <= end:
    run = []
    k = o
    while k + 4 <= end and ptr(k) is not None:
        run.append(ptr(k))
        k += 4
    if len(run) >= min_run and sum(after_end(t) for t in run) * 2 >= len(run):
        seeds.update(run)
        o = k
    else:
        o += 2
for s in sorted(seeds):
    print("J %X" % s)
print("ptrscan: %d seeds" % len(seeds), file=sys.stderr)
