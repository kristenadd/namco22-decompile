#!/usr/bin/env python3
"""cov.py TRACEDIR... -- MAME traces (trace.sh) -> the coverage Air Combat's build reads. Addresses only: no ROM data is kept.
Merges into what is there already (a session adds to the earlier ones).

    aircomb/tools/lift/acm_seeds.txt   the master 68000: "F addr" call targets, "D addr" every executed instruction
    aircomb/tools/lift/acs_seeds.txt    the slave 68000 (tools/lift/SeedEntries.java reads both kinds)
    aircomb/tools/gen/c67_master.cov      the master C67: "addr tag" (bios = the C67's internal ROM, 38326 = the master program
    aircomb/tools/gen/c67_slave.cov       the slave C67        block in the 68000 ROM, 3A280 = the slave's) -- c25_translate.py
    aircomb/tools/gen/ac_6809.cov         the 6809: "addr" (the fixed ROM 0xC000-0xFFFF only) -- m6809_translate.py
    aircomb/tools/gen/ac_c68.cov          the C68: "addr len" (len from the ROM through m740_decode.py) -- m740_translate.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
GAME = os.path.dirname(os.path.dirname(HERE))
TOP = os.path.dirname(GAME)
sys.path.insert(0, os.path.join(TOP, "tools", "gen"))
LINE = re.compile(r"^([0-9A-F]+): (\S+)")
BLOCK = {"dspm": "38326", "dsps": "3A280"}          # the programs' count words in the master 68000 ROM


def lines(path):
    with open(path, errors="replace") as f:
        for l in f:
            m = LINE.match(l)
            if m:
                yield int(m.group(1), 16), m.group(2).lower()


def m68k(paths, out, who):
    executed, funcs = set(), set()
    for p in paths:
        prev = None
        for pc, mn in lines(p):
            executed.add(pc)
            if prev is not None and (prev.startswith("jsr") or prev.startswith("bsr")):
                funcs.add(pc)                          # the instruction after a call: the callee's entry
            prev = mn
    old = set()
    if os.path.exists(out):
        old = {l.strip() for l in open(out) if l.strip() and not l.startswith("#")}
    new = old | {"F %X" % a for a in funcs} | {"D %X" % a for a in executed}
    with open(out, "w") as f:
        f.write("# Air Combat's %s 68000: what MAME ran (aircomb/tools/mame/cov.py) -- F = function entry, D = instruction\n" % who)
        for l in sorted(new, key=lambda s: (int(s[2:], 16), s[0])):
            f.write(l + "\n")
    print("%s: %d entries (%d new)" % (out, len(new), len(new - old)))


def merge(out, header, items):
    old = set()
    if os.path.exists(out):
        old = {l.rstrip("\n") for l in open(out) if l.strip() and not l.startswith("#")}
    new = old | items
    with open(out, "w") as f:
        f.write(header + "\n")
        for l in sorted(new, key=lambda s: int(s.split()[0], 16)):
            f.write(l + "\n")
    print("%s: %d lines (%d new)" % (out, len(new), len(new - old)))


def main():
    dirs = sys.argv[1:]
    if not dirs:
        print(__doc__.strip()); sys.exit(2)
    tr = lambda n: [os.path.join(d, n) for d in dirs if os.path.exists(os.path.join(d, n))]
    os.makedirs(os.path.join(GAME, "tools", "lift"), exist_ok=True)
    os.makedirs(os.path.join(GAME, "tools", "gen"), exist_ok=True)
    m68k(tr("main.tr"), os.path.join(GAME, "tools", "lift", "acm_seeds.txt"), "master")
    m68k(tr("slave.tr"), os.path.join(GAME, "tools", "lift", "acs_seeds.txt"), "slave")
    for n, chip in (("dspm", "master"), ("dsps", "slave")):
        items = set()
        for p in tr(n + ".tr"):
            for pc, mn in lines(p):
                items.add("%04X %s" % (pc, "bios" if pc < 0x8000 else BLOCK[n]))
        merge(os.path.join(GAME, "tools", "gen", "c67_%s.cov" % chip),
              "# the C67 %s's executed instructions (MAME, aircomb/tools/mame/cov.py): \"addr tag\" -- addresses only" % chip, items)
    items = set()
    for p in tr("snd.tr"):
        for pc, mn in lines(p):
            if pc >= 0xC000:
                items.add("%04X" % pc)
            elif pc < 0x4000:
                print("snd: banked code at %04X (the bank is not in the trace): not kept" % pc)
    merge(os.path.join(GAME, "tools", "gen", "ac_6809.cov"),
          "# the 6809's executed instructions in the fixed ROM (MAME, aircomb/tools/mame/cov.py) -- addresses only", items)
    import m740_decode
    rom = open(os.path.join(GAME, "extracted", "c68.bin"), "rb").read()
    items = set()
    for p in tr("c68.tr"):
        for pc, mn in lines(p):
            if 0x8000 <= pc < 0x10000:
                o = pc - 0x8000
                n = m740_decode.decode(rom[o:o + 3] + b"\0\0\0")[2]
                items.add("%04X %d" % (pc, n))
    merge(os.path.join(GAME, "tools", "gen", "ac_c68.cov"),
          "# the C68 (c68.bin) instructions MAME executed: \"PPPP LEN\" -- addresses only, no ROM data", items)


if __name__ == "__main__":
    main()
