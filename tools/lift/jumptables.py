#!/usr/bin/env python3
"""jumptables.py PCODE.txt PROG.bin -- code Ghidra does not reach on its own, as seeds: the targets of the program's offset
jump tables and code-pointer tables, and the return points of calls Ghidra wrongly takes for calls that never return.

The idiom (Namco's 68020 programs use it for every state machine):

    move.w  (T,PC,Dn.w*s),Dn        ; a 16-bit offset from table T (move.l: a 32-bit one)
    [nop]
    jmp     (T,PC,Dn.w*1)           ; to T + offset   (or jsr: a table of subroutines -- their targets become functions)

Ghidra's switch recovery does not see through the load, so the targets stay undisassembled until something else reaches
them. Each table is read from the ROM: entries run from T while their target is even and inside the program, and stop at
the lowest address any entry points to (the code after the table). Prints "D addr" for every target not yet an
instruction in the export; tools/lift/SeedEntries.java takes them.
"""
import re
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import romimage
pcode, rom = sys.argv[1], romimage.load(sys.argv[2])   # + any block the program runs from RAM (tools/lift/copies.txt)
def code_at(a):
    return 0x400 <= a < len(rom) and (not isinstance(rom, romimage.Image) or rom.contains(a))
def table_end(t):           # a table is read no further than the end of the region it starts in
    r = rom.region(t) if isinstance(rom, romimage.Image) else None
    return r[1] if r else len(rom)
ins = {}                      # addr -> (len, text)
calls = []
for l in open(pcode):
    if l.startswith("I "):
        p = l.rstrip("\n").split(" ", 5)
        ins[int(p[1], 16)] = (int(p[2]), p[5])
        if p[3] in ("UNCONDITIONAL_CALL", "CONDITIONAL_CALL", "COMPUTED_CALL") or p[5].startswith(("jsr", "bsr")):
            calls.append(int(p[1], 16) + int(p[2]))
order = sorted(ins)
pos = {a: k for k, a in enumerate(order)}
JMP = re.compile(r"(jmp|jsr) \((0x[0-9a-f]+),PC,(D[0-7])w?\*0x1\)")
LOAD = re.compile(r"move\.([wl]) \((0x[0-9a-f]+),PC,(D[0-7])w?\*0x[124]\),(D[0-7])w?")
end = len(rom)
found, funcs = set(), set()
for a in order:
    m = JMP.fullmatch(ins[a][1])
    if not m:
        continue
    t = int(m.group(2), 16)
    is_call = m.group(1) == "jsr"
    k = pos[a]
    ld = [LOAD.fullmatch(ins[order[j]][1]) for j in range(max(0, k - 3), k)]
    ld = [x for x in ld if x and int(x.group(2), 16) == t]
    if not ld:
        continue
    esz = 2 if ld[-1].group(1) == "w" else 4                 # move.w: 16-bit offsets; move.l: 32-bit
    limit, e, tabs = table_end(t), t, []
    while e + esz <= limit and e - t < esz * 512:
        off = int.from_bytes(rom[e:e + esz], "big", signed=True)
        tg = t + off
        if tg & 1 or not code_at(tg):
            break
        if tg > t:
            limit = min(limit, tg)
        tabs.append(tg)
        e += esz
    tg_ok = [x for x in tabs if not t <= x < e]          # a target inside the table itself is an entry read past its end
    found.update(tg_ok)
    if is_call:
        funcs.update(tg_ok)
# pointer tables: movea.l (T,PC,Dn*4),An then jmp/jsr (An) within a few instructions -- 32-bit code addresses at T
PTR = re.compile(r"movea\.l \((0x[0-9a-f]+),PC,D[0-7][wl]?\*0x[124]\),(A[0-7])")   # *1: a pre-scaled byte offset (Air Combat)
for a in order:
    m = PTR.fullmatch(ins[a][1])
    if not m:
        continue
    t, reg = int(m.group(1), 16), m.group(2)
    k = pos[a]
    use = next((ins[order[j]][1].split()[0] for j in range(k + 1, min(k + 5, len(order)))
                if re.fullmatch(r"(jmp|jsr) \(%s\)" % reg, ins[order[j]][1])), None)
    if not use:
        continue
    limit, e, tabs = table_end(t), t, []
    while e + 4 <= limit and e - t < 4 * 256:
        tg = int.from_bytes(rom[e:e + 4], "big")
        if tg & 1 or not code_at(tg):
            break
        if tg > t:
            limit = min(limit, tg)
        tabs.append(tg)
        e += 4
    tg_ok = [x for x in tabs if not t <= x < e]
    found.update(tg_ok)
    if use == "jsr":
        funcs.update(tg_ok)

# offset tables through a register (Ace Driver: Victory Lap, 0x10014992):
#     lea (d16,PC),An ; move.l (0,An,Dn*4),Dm ; jsr/jmp (0,An,Dm*1)     -- 32-bit offsets from the table at An
# (move.w for 16-bit ones). Ghidra prints a lea's (d16,PC) as the displacement, measured from the extension word.
LEA = re.compile(r"lea \((-?0x[0-9a-f]+),PC\),(A[0-7])")
for a in order:
    m = LEA.fullmatch(ins[a][1])
    if not m:
        continue
    t, reg = a + 2 + int(m.group(1), 16), m.group(2)
    k, esz, use = pos[a], None, None
    for j in range(k + 1, min(k + 6, len(order))):
        txt = ins[order[j]][1]
        ld = re.fullmatch(r"move\.([wl]) \(0x0,%s,(D[0-7])[wl]?\*0x[124]\),(D[0-7])[wl]?" % reg, txt)
        if ld:
            esz, dreg = (2 if ld.group(1) == "w" else 4), ld.group(3)
            continue
        if esz and re.fullmatch(r"(jmp|jsr) \(0x0,%s,%s[wl]?\*0x1\)" % (reg, dreg), txt):
            use = txt.split()[0]
            break
        if re.search(r"\b%s\b" % reg, txt):     # the register is changed or used another way first
            break
    if not use:
        continue
    limit, e, tabs = table_end(t), t, []
    while e + esz <= limit and e - t < esz * 512:
        tg = t + int.from_bytes(rom[e:e + esz], "big", signed=True)
        if tg & 1 or not code_at(tg):
            break
        if tg > t:
            limit = min(limit, tg)
        tabs.append(tg)
        e += esz
    tg_ok = [x for x in tabs if not t <= x < e]
    found.update(tg_ok)
    if use == "jsr":
        funcs.update(tg_ok)

# memory-indirect pointer tables: jmp/jsr ([bd,PC],Dn*4) -- 32-bit code addresses at the extension word + bd, read with the index
# applied BEFORE the fetch (the extension word's I/IS says pre-indexed; Ghidra's text puts the index either side). Ace Driver:
# Victory Lap's 0x10013450 jumps from its RAM-resident code through such a table into the ROM copy of that code (0x534E6).
MIND = re.compile(r"(jmp|jsr) \(\[(-?0x[0-9a-f]+),PC(?:,D[0-7][wl]?\*0x4)?\](?:,D[0-7][wl]?\*0x4)?\)")
for a in order:
    m = MIND.fullmatch(ins[a][1])
    if not m or "D" not in ins[a][1]:
        continue
    ext = int.from_bytes(rom[a + 2:a + 4], "big")
    if not ext & 0x100 or ext & 0x40 or (ext >> 9) & 3 != 2 or not 1 <= (ext & 7) <= 3:
        continue                                  # not a full-format, indexed, *4, pre-indexed operand
    t = a + 2 + int(m.group(2), 16)
    limit, e, tabs = table_end(t), t, []
    while e + 4 <= limit and e - t < 4 * 256:
        tg = int.from_bytes(rom[e:e + 4], "big")
        if tg & 1 or not code_at(tg):
            break
        if t < tg < limit:
            limit = tg
        tabs.append(tg)
        e += 4
    tg_ok = [x for x in tabs if not t <= x < e]
    found.update(tg_ok)
    if m.group(1) == "jsr":
        funcs.update(tg_ok)

# the return point of every call: Ghidra stops after a call to a function it believes never returns, but the 68K comes back
# there (Ridge Racer 0x88B2 -> 0x88B6)
covered = set()
for a, (n, _) in ins.items():
    covered.update(range(a, a + n))
rets = {r for r in calls if r not in covered}
found |= rets
new = sorted(x for x in found if x not in ins)
for x in new:                 # J / JF: a lower-priority seed (SeedEntries.java takes them after the others)
    print("%s %X" % ("JF" if x in funcs else "J", x))
print("jumptables: %d tables' targets, %d not yet disassembled" % (len(found), len(new)), file=sys.stderr)
