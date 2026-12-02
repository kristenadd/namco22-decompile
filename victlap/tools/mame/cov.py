#!/usr/bin/env python3
"""cov.py TRACEDIR... -- MAME traces (trace.sh) -> the coverage this game's build reads. Addresses only: no ROM data is kept.

    victlap/tools/lift/seeds.txt   the 68020: "F addr" call targets and interrupt entries (Ghidra makes them functions),
                                    "D addr" every executed instruction (Ghidra disassembles there) -- tools/lift/SeedEntries.java
    victlap/tools/gen/c25.cov      the master DSP: "addr tag" (bios / the game program's block) -- tools/gen/c25_translate.py
    victlap/tools/gen/snd.cov      the sound MCU: "addr mx len" -- raverace/tools/gen/snd_translate.py (the length from the
                                    ROM bytes: the C74 BIOS, the data ROM, and the data ROM's code copied to RAM 0xBB00)

The sound MCU (M37702) has M/X flags that set its instructions' operand sizes, and MAME's trace does not log them, so they
are tracked here along the trace: SEP/CLP/SEM/CLM change them, PHP/PLP and interrupt entry/RTI save and restore them, a reset
sets both. Every immediate operand in the trace (whose width MAME printed from the real flags) is checked against the tracked
state; a disagreement is reported and the trace's width wins.
"""
import os
import re
import sys
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
GAME = os.path.dirname(os.path.dirname(HERE))
MAIN_BLOCK = os.environ.get("C25_MAIN_BLOCK", "42C00")      # the game's master DSP program (count word in the 68K ROM)
RAMCODE = os.environ.get("SND_RAMCODE", "BB00:BFD5:BA12")     # MCU RAM LO..HI = data ROM byte (addr - BASE): the data ROM's copy loop at 0xC8
LINE = re.compile(r"^([0-9A-F]+): (\S+)\s*(.*)$")

def lines(path):
    with open(path, errors="replace") as f:
        for l in f:
            m = LINE.match(l)
            if m:
                yield int(m.group(1), 16), m.group(2).lower(), m.group(3)

def main_cpu(paths):
    executed, funcs = set(), set()
    prev = None
    for p in paths:
        prev = None
        for pc, mn, ops in lines(p):
            executed.add(pc)
            if prev is not None and (prev[1].startswith("jsr") or prev[1].startswith("bsr")):
                funcs.add(pc)                                   # the instruction after a call: the callee's entry
            prev = (pc, mn)
    return executed, funcs

# the seven MPU/DSP board test programs (OTHERS -> MPU/DSP BOARD TEST) are word for word Ridge Racer 2's (0x2B30A.. there,
# 0x3BAC4.. here; Ridge Racer's 0x20414..): its coverage of them applies under the new block addresses (MAME's test-mode run
# leaves them ambiguous: they all load at 0x4000)
TEST_BLOCKS = {"2B30A": "3BAC4", "2B36A": "3BB24", "2B462": "3BC1C", "2B5A2": "3BD5C", "2B822": "3BFDC", "2BB12": "3C2CC", "2BB70": "3C32A"}

def master(paths):
    """the game program's coverage: a test-mode trace runs the test programs at the same addresses, so it is left out here"""
    cov = set()
    for p in paths:
        if os.path.basename(os.path.dirname(os.path.abspath(p))).startswith("test"):
            continue
        for pc, mn, ops in lines(p):
            cov.add((pc, "bios" if pc < 0x4000 else MAIN_BLOCK))
    return cov

M_IMM = {"lda", "ldb", "adc", "adcb", "and", "andb", "cmp", "cmpb", "eor", "eorb", "ora", "orab", "sbc", "sbcb", "bit", "bitb"}
X_IMM = {"ldx", "ldy", "cpx", "cpy"}

def mcu(paths, vectors):
    out = set()
    bad = 0
    for p in paths:
        m, x = 1, 1                                               # reset: M = X = 1
        stack = []
        prev = None
        for pc, mn, ops in lines(p):
            if pc in vectors and (prev is None or not prev[1].startswith(("jmp", "jml", "bra", "brl", "jsr"))):
                stack.append((m, x))                              # interrupt entry: P saved (M/X kept)
            # the width MAME printed for an immediate is the truth: check, and resync
            im = re.match(r"#\$([0-9a-f]+)$", ops.strip().lower())
            if im and mn in M_IMM:
                w = 1 if len(im.group(1)) <= 2 else 0
                if w != m:
                    bad += 1; m = w
            if im and mn in X_IMM:
                w = 1 if len(im.group(1)) <= 2 else 0
                if w != x:
                    bad += 1; x = w
            out.add((pc, m * 2 + x))
            # a code address stored into a RAM vector (LDM #$bf11,$0154 -- the program then jumps through it): coverage at every
            # M/X, as the state at the jump is not known here; the variants the program never runs cost nothing
            lm = re.match(r"#\$([0-9a-f]{4}),", ops.strip().lower()) if mn == "ldm" else None
            if lm:
                v = int(lm.group(1), 16)
                if 0xBE00 <= v < 0x10000:
                    for k in range(4):
                        out.add((v, k))
            if mn == "sep" and im:
                v = int(im.group(1), 16); m |= (v >> 5) & 1; x |= (v >> 4) & 1
            elif mn == "clp" and im:
                v = int(im.group(1), 16)
                if v & 0x20: m = 0
                if v & 0x10: x = 0
            elif mn == "sem":
                m = 1
            elif mn == "clm":
                m = 0
            elif mn == "php":
                stack.append((m, x))
            elif mn in ("plp", "rti"):
                if stack:
                    m, x = stack.pop()
            prev = (pc, mn)
    return out, bad

def main():
    dirs = sys.argv[1:]
    tr = lambda n: [os.path.join(d, n) for d in dirs if os.path.exists(os.path.join(d, n))]
    if os.environ.get("COV_SKIP_MAIN"):          # COV_SKIP_MAIN=1: only the DSP and sound coverage (the 68020 trace is the slow part)
        ex = fn = None
    else:
        ex, fn = main_cpu(tr("main.tr"))
    os.makedirs(os.path.join(GAME, "tools", "lift"), exist_ok=True)
    if ex is not None:
      with open(os.path.join(GAME, "tools", "lift", "seeds.txt"), "w") as f:
        f.write("# Ace Driver: Victory Lap's 68020: what MAME ran (victlap/tools/mame/cov.py) -- F = function entry, D = instruction\n")
        for a in sorted(fn):
            f.write("F %X\n" % a)
        for a in sorted(ex):
            f.write("D %X\n" % a)
      print("68020: %d instructions, %d call targets" % (len(ex), len(fn)))
    cov = master(tr("master.tr"))
    os.makedirs(os.path.join(GAME, "tools", "gen"), exist_ok=True)
    r2cov = os.path.join(GAME, "..", "ridgera2", "tools", "gen", "c25.cov")
    if os.path.exists(r2cov):
        for l in open(r2cov):
            p = l.split()
            if len(p) == 2 and p[1] in TEST_BLOCKS:
                cov.add((int(p[0], 16), TEST_BLOCKS[p[1]]))
    with open(os.path.join(GAME, "tools", "gen", "c25.cov"), "w") as f:
        for pc, t in sorted(cov, key=lambda x: (x[1], x[0])):
            f.write("%04X %s\n" % (pc, t))
    print("master DSP: %d addresses" % len(cov))
    # the C74 BIOS's interrupt vectors (0xFFD0..0xFFFF) -> their targets
    c74 = os.path.join(GAME, "extracted", "c74.bin")
    vectors = set()
    if os.path.exists(c74):
        b = open(c74, "rb").read()
        for i in range(0x3FD0, 0x4000, 2):
            vectors.add(b[i] | b[i + 1] << 8)
    out, bad = mcu(tr("mcu.tr"), vectors)
    sys.path.insert(0, os.path.join(GAME, "..", "raverace", "tools", "gen"))
    from m7700_decode import decode
    data = open(os.path.join(GAME, "extracted", "adv1data.6r"), "rb").read()
    bios = open(c74, "rb").read()
    lo, hi, base = (int(x, 16) for x in RAMCODE.split(":"))
    def src(a):
        if 0xC000 <= a < 0x10000: return bios[a - 0xC000: a - 0xC000 + 6]
        if 0x200000 <= a < 0x280000: return data[a - 0x200000: a - 0x200000 + 6]
        if lo <= a < hi: return data[a - base: a - base + 6]
        return None
    n_out = 0
    with open(os.path.join(GAME, "tools", "gen", "snd.cov"), "w") as f:
        for pc, mx in sorted(out):
            b = src(pc)
            if b is None:
                print("sound MCU: no ROM behind executed code at %06X (left out)" % pc); continue
            f.write("%06X %d %d\n" % (pc, mx, decode(b, mx)[2])); n_out += 1
    print("sound MCU: %d (address, M/X) pairs, %d immediate widths disagreed with the tracked flags" % (len(out), bad))

if __name__ == "__main__":
    main()
