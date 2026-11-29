#!/usr/bin/env python3
"""Build docs/roms/romsets.json, the machine-readable list of every romset this project runs.

    python3 tools/gen_romsets.py

Sources, the same lists people read:
  * docs/ROM_CHECKSUMS.md: one section per game, a table of chip files (name, size, MD5, CRC32).
  * acedriver/tools/setup_roms.py GAMES["victlap"]: Ace Driver: Victory Lap, which has no table there (no MD5).

Each set's files are what ends up in the game's extracted/ folder, including the chips MAME keeps in zips of
their own (BIOS chips such as c74.bin from namcoc74.zip, I/O board programs such as namco_tssio.zip's):
"mame_zip" names that zip. "alternates" lists other revisions of a chip the game also takes.
"setup" names the game's own setup_roms.py, which tools/assemble_roms.py --install runs on the assembled set.
Run it again after changing ROM_CHECKSUMS.md.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DOC = os.path.join(ROOT, "docs", "ROM_CHECKSUMS.md")
OUT = os.path.join(ROOT, "docs", "roms", "romsets.json")

BIOS_ZIP = {"c67.bin": "namcoc67", "c68.bin": "namcoc68", "c71.bin": "namcoc71", "c74.bin": "namcoc74"}
# Chips current MAME sets keep in a device zip of their own, not in the game's zip.
DEVICE_ZIP = {("timecrs2", "tssioprog.ic3"): "namco_tssio", ("crszone", "csz1prg0a.8f"): "namco_csz1"}
# Another revision of a chip that the game also takes (see aking/tools/setup_roms.py, GitHub #89). It is kept
# under its own name; the game's setup_roms.py converts it.
ALTERNATES = {("aking", "asc3_io-c1.ic14"): [{"name": "asc3_io-c.ic14", "size": 0x20000, "crc32": "2f272a7b",
                                             "mame_zip": "namco_fca10"}]}
# The game's own setup script that puts a set in place (checks it, copies it into extracted/, builds the program
# images): script relative to the repository, its extra arguments, and whether it takes a folder of chips ("folder")
# or MAME's zips ("zips": the set's zip plus one per mame_zip).
SETUP = {
    "propcycl": ("tools/setup_roms.py", [], "folder"),
    "raverace": ("raverace/tools/setup_roms.py", [], "folder"),
    "tokyowar": ("tokyowar/tools/setup_roms.py", [], "folder"),
    "dirtdash": ("dirtdash/tools/setup_roms.py", [], "folder"),
    "adillor": ("adillor/tools/setup_roms.py", [], "folder"),
    "timecris": ("timecris/tools/setup_roms.py", [], "folder"),
    "acedrive": ("acedriver/tools/setup_roms.py", ["--game", "acedrive"], "folder"),
    "victlap": ("acedriver/tools/setup_roms.py", ["--game", "victlap"], "folder"),
    "cybrcomm": ("acedriver/tools/setup_roms.py", ["--game", "cybrcomm"], "folder"),
    "ridgera2": ("acedriver/tools/setup_roms.py", ["--game", "ridgera2"], "folder"),
    "ridgerac": ("acedriver/tools/setup_roms.py", ["--game", "ridgerac"], "folder"),
    "cybsled": ("cybsled/tools/setup_roms.py", [], "zips"),
    "timecrs2": ("tc2/tools/setup_roms.py", [], "zips"),
    "crszone": ("crszone/tools/setup_roms.py", [], "zips"),
    "aking": ("aking/tools/setup_roms.py", [], "zips"),
}
# Files a game runs without (see each game's setup_roms.py OPTIONAL).
OPTIONAL = {("tokyowar", "tokyowar_defaults.nv")}

SET_LINE = re.compile(r"^MAME set: `([^`]+)`\s*(\(([^)]*)\))?.*?Unpacked chips end up in `([^`]+)`")
ROW = re.compile(r"^\| `([^`]+)` \| (\d+) \| `([0-9a-f]{32})` \| `([0-9a-f]{8})` \|$")


def parse_doc():
    sets, title, cur = [], None, None
    with open(DOC, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("## "):
                title, cur = line[3:].strip(), None
                continue
            m = SET_LINE.match(line)
            if m and title:
                cur = {"name": m.group(1), "title": title, "version": m.group(3) or "",
                       "extracted_dir": m.group(4).rstrip("/"), "files": []}
                sets.append(cur)
                continue
            m = ROW.match(line)
            if m and cur is not None:
                name, size, md5, crc = m.group(1), int(m.group(2)), m.group(3), m.group(4)
                entry = {"name": name, "size": size, "crc32": crc, "md5": md5}
                if name in BIOS_ZIP:
                    entry["mame_zip"] = BIOS_ZIP[name]
                if (cur["name"], name) in DEVICE_ZIP:
                    entry["mame_zip"] = DEVICE_ZIP[(cur["name"], name)]
                if (cur["name"], name) in ALTERNATES:
                    entry["alternates"] = ALTERNATES[(cur["name"], name)]
                if (cur["name"], name) in OPTIONAL:
                    entry["optional"] = True
                cur["files"].append(entry)
    return sets


def victlap():
    sys.path.insert(0, os.path.join(ROOT, "acedriver", "tools"))
    import setup_roms  # noqa: E402  (the project's own script; importing it only defines tables)
    files = {}
    for _region, name, _off, size, crc in setup_roms.GAMES["victlap"]:
        files[name] = {"name": name, "size": size, "crc32": f"{crc:08x}"}   # rr1gam.* appear once each
    files["c74.bin"] = {"name": "c74.bin", "size": 0x4000, "crc32": "a3dce360", "mame_zip": "namcoc74"}
    return {"name": "victlap", "title": "Ace Driver: Victory Lap", "version": "World, ADV2 Ver.B",
            "extracted_dir": "acedriver/extracted_victlap", "files": sorted(files.values(), key=lambda e: e["name"])}


def main():
    sets = parse_doc()
    if not sets:
        raise SystemExit(f"No sets found in {DOC}")
    sets.append(victlap())
    for s in sets:
        script, extra, kind = SETUP[s["name"]]
        s["setup"] = {"script": script, "args": extra, "input": kind}
    bios = {}
    for s in sets:
        for e in s["files"]:
            if e.get("mame_zip") in BIOS_ZIP.values():
                bios[e["mame_zip"]] = {"name": e["mame_zip"], "files": [{k: e[k] for k in ("name", "size", "crc32", "md5") if k in e}]}
    doc = {
        "format": "namco22-romsets/1",
        "comment": "Generated by tools/gen_romsets.py from docs/ROM_CHECKSUMS.md. Sizes in bytes, crc32 as 8 hex digits. "
                   "Each set lists every file its extracted/ folder holds, BIOS chips included (mame_zip names their own zip).",
        "sets": sets,
        "bios": sorted(bios.values(), key=lambda b: b["name"]),
    }
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1)
        f.write("\n")
    print(f"Wrote {os.path.relpath(OUT, ROOT)}: {len(sets)} sets, {sum(len(s['files']) for s in sets)} files")
    for s in sets:
        print(f"  {s['name']:10} {len(s['files']):3} files  -> {s['extracted_dir']}")


if __name__ == "__main__":
    main()
