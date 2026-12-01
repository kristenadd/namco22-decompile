#!/usr/bin/env python3
"""restart_keep.py LINK.map OUT -- the variables File > Restart must NOT put back on iOS (packaging/ios/ios_main.m).

iOS restarts a game in place: its variables (__data, __bss, __common) go back to a copy taken before it first started. The
graphics stack lives on across a restart -- MetalANGLE (OpenGL ES on Metal), gl4es and the iOS layer's GL glue keep their
context, layer and state -- so their variables are left as they are. This lists their address ranges from the linker's map
(-Wl,-map: every symbol with its address, size and the object it came from), one "address size" pair (link-time, hex) a line.
"""
import re
import sys

KEEP = ("libMetalANGLE_static.a", "libgl4es.a", "libnamco_ios_gl4es_fbo.a", "ios_mgl.m.o", "ios_glue.c.o")
SECTS = {"__data", "__bss", "__common"}
SEGS = {"__DATA", "__DATA_DIRTY"}


def main():
    files, sections, keep = {}, [], []
    part = None
    with open(sys.argv[1], errors="replace") as f:
        for line in f:
            if line.startswith("# Object files:"): part = "obj"; continue
            if line.startswith("# Sections:"): part = "sect"; continue
            if line.startswith("# Symbols:"): part = "sym"; continue
            if line.startswith("# Dead Stripped Symbols:"): break
            if line.startswith("#"): continue
            if part == "obj":
                m = re.match(r"\[\s*(\d+)\]\s+(.*)$", line.rstrip("\n"))
                if m: files[int(m.group(1))] = m.group(2)
            elif part == "sect":
                p = line.split()
                if len(p) >= 4 and p[2] in SEGS and p[3] in SECTS:
                    sections.append((int(p[0], 16), int(p[1], 16)))
            elif part == "sym":
                m = re.match(r"0x([0-9A-Fa-f]+)\s+0x([0-9A-Fa-f]+)\s+\[\s*(\d+)\]", line)
                if not m: continue
                a, n, i = int(m.group(1), 16), int(m.group(2), 16), int(m.group(3))
                if not n or not any(s <= a < s + l for s, l in sections): continue
                if any(k in files.get(i, "") for k in KEEP):
                    if keep and keep[-1][0] + keep[-1][1] == a: keep[-1][1] += n
                    else: keep.append([a, n])
    with open(sys.argv[2], "w") as o:
        for a, n in keep: o.write("%x %x\n" % (a, n))
    print("restart_keep: %d ranges, %d bytes kept" % (len(keep), sum(n for _, n in keep)))


if __name__ == "__main__":
    main()
