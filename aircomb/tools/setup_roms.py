#!/usr/bin/env python3
"""Put Air Combat's ROM files where the game looks for them and build its two 68000 program images.

    python3 tools/setup_roms.py /path/to/aircomb.zip /path/to/namcoc67.zip /path/to/namcoc68.zip
    python3 tools/setup_roms.py /path/to/folder-with-the-zips  (a folder holding the three zips)
    python3 tools/setup_roms.py --check                         exit 0 if extracted/ is already complete (build.sh)

Set: MAME `aircomb` (Air Combat AC2, US), namco/namcos21_c67.cpp -- Namco System 21, the same board as Cyber Sled
(../cybsled): two 68000s (master + slave), five C67 (TMS320C25) DSPs, a 6809 + YM2151 + C140 sound board, a C68 (M37450)
I/O MCU, C355 sprites. The aircombj/ files in the zip are the Japanese AC1 set and are not used.

Every chip is checked by name, size AND CRC32 (MAME -listxml aircomb / namcoc67 / namcoc68) before anything is written.
Builds (MAME ROM_LOAD16_BYTE: the 'u' chip is the EVEN byte of each word, the 'l' chip the ODD byte):
  aircomb_master.bin  1 MB    master 68000 program (ac2-mpr-u/l)
  aircomb_slave.bin   256 KB  slave 68000 program  (ac2-spr-u/l)
  aircomb_data.bin    1 MB    the shared data ROM   (ac1-data-u/l)
  aircomb_edata.bin   1 MB    the extra data ROM    (ac1-edata1-u/l)
The other chips are written as they are. The program images are inputs of the developer's lift (tools/lift.sh) only.
"""
import os, sys, zlib, zipfile

# (region, name, offset in its region, size, crc32) -- from MAME -listxml aircomb
CHIPS = [
    ("maincpu", "ac2-mpr-u.3j", 0x0, 0x80000, 0xa7133f85),
    ("maincpu", "ac2-mpr-l.1j", 0x1, 0x80000, 0x520a52e6),
    ("slave", "ac2-spr-u.6c", 0x0, 0x20000, 0x42aca956),
    ("slave", "ac2-spr-l.4c", 0x1, 0x20000, 0x3e15fa19),
    ("audiocpu", "ac1-snd0.8j", 0x0, 0x20000, 0x5c1fb84b),
    ("c355spr", "ac2-obj0.5s", 0x0, 0x80000, 0x8327ff22),
    ("c355spr", "ac2-obj1.5x", 0x1, 0x80000, 0x43af566d),
    ("c355spr", "ac2-obj2.3s", 0x2, 0x80000, 0xdafbf489),
    ("c355spr", "ac2-obj3.3x", 0x3, 0x80000, 0xbd555a1d),
    ("c355spr", "ac2-obj4.4s", 0x200000, 0x80000, 0xe433e344),
    ("c355spr", "ac2-obj5.4x", 0x200001, 0x80000, 0xecb19199),
    ("c355spr", "ac2-obj6.2s", 0x200002, 0x80000, 0x24cc3f36),
    ("c355spr", "ac2-obj7.2x", 0x200003, 0x80000, 0xd561fbe3),
    ("data", "ac1-data-u.3a", 0x0, 0x80000, 0x82320c71),
    ("data", "ac1-data-l.1a", 0x1, 0x80000, 0xfd7947d3),
    ("edata", "ac1-edata1-u.3c", 0x0, 0x80000, 0xa9547509),
    ("edata", "ac1-edata1-l.1c", 0x1, 0x80000, 0xa87087dd),
    ("namcos21dsp_c67:point24", "ac1-poi-h.2f", 0x1, 0x80000, 0x573bbc3b),
    ("namcos21dsp_c67:point24", "ac1-poi-lu.2k", 0x2, 0x80000, 0xd99084b9),
    ("namcos21dsp_c67:point24", "ac1-poi-ll.2n", 0x3, 0x80000, 0xabb32307),
    ("c140", "ac1-voi0.12b", 0x0, 0x80000, 0xf427b119),
    ("c140", "ac1-voi1.12c", 0x100000, 0x80000, 0xc9490667),
    ("c140", "ac1-voi2.12d", 0x200000, 0x80000, 0x1fcb51ba),
    ("c140", "ac1-voi3.12e", 0x300000, 0x80000, 0xcd202e06),
    ("nvram", "aircomb.nv", 0x0, 0x2000, 0xa97ea3e0),
]
BIOS = {  # zip -> (name, size, crc32)
    "namcoc67.zip": ("c67.bin", 0x2000, 0x6bd8988e),   # the C67 (TMS320C25) DSP's internal ROM
    "namcoc68.zip": ("c68.bin", 0x8000, 0xca64550a),   # the C68 (M37450) I/O MCU's internal ROM
}
PAIRS = {"aircomb_master.bin": ("ac2-mpr-u.3j", "ac2-mpr-l.1j"), "aircomb_slave.bin": ("ac2-spr-u.6c", "ac2-spr-l.4c"),
         "aircomb_data.bin": ("ac1-data-u.3a", "ac1-data-l.1a"), "aircomb_edata.bin": ("ac1-edata1-u.3c", "ac1-edata1-l.1c")}
ZIPS = ("aircomb.zip", "namcoc67.zip", "namcoc68.zip")

# for tools/rom_checksums.py (the shared checksum lister): every chip by name and size, and a zip's top-level files
REQUIRED = {c[1]: c[3] for c in CHIPS}
REQUIRED.update({n: sz for n, sz, _ in BIOS.values()})


def find_zips(args):
    zips = []
    for a in args:
        if os.path.isdir(a):
            zips += [os.path.join(a, z) for z in ZIPS]
        else:
            zips.append(a)
    return {os.path.basename(z): z for z in zips if os.path.exists(z)}


def read_all(zips):
    files = {}
    for z in zips.values():
        with zipfile.ZipFile(z) as zf:
            for n in zf.namelist():
                if "/" not in n: files.setdefault(n, zf.read(n))   # aircombj/ (AC1) is not used
    return files


def main():
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    args = sys.argv[1:]
    if args == ["--check"]:
        out = os.path.join(here, "extracted")
        ok = all(os.path.isfile(os.path.join(out, n)) and os.path.getsize(os.path.join(out, n)) == sz for n, sz in REQUIRED.items())
        sys.exit(0 if ok else 1)
    if not args:
        print(__doc__.strip()); sys.exit(2)
    files = read_all(find_zips(args))
    want = [(c[1], c[3], c[4]) for c in CHIPS] + list(BIOS.values())
    bad = []
    for name, size, crc in want:
        b = files.get(name)
        if b is None: bad.append(f"{name}: missing")
        elif len(b) != size: bad.append(f"{name}: size {len(b):#x}, want {size:#x}")
        elif zlib.crc32(b) & 0xffffffff != crc: bad.append(f"{name}: crc {zlib.crc32(b) & 0xffffffff:08x}, want {crc:08x}")
    if bad:
        print("ROM set incomplete or wrong:\n  " + "\n  ".join(bad)); sys.exit(1)
    out = os.path.join(here, "extracted"); os.makedirs(out, exist_ok=True)
    for name, _, _ in want:
        open(os.path.join(out, name), "wb").write(files[name])
    for dst, (u, l) in PAIRS.items():
        a, b = files[u], files[l]
        img = bytearray(2 * len(a)); img[0::2] = a; img[1::2] = b
        open(os.path.join(here, dst), "wb").write(img)
        ssp = int.from_bytes(img[0:4], "big"); pc = int.from_bytes(img[4:8], "big")
        print(f"{dst}: {len(img):#x} bytes  (vectors: SSP {ssp:08X}  PC {pc:08X})")
    print(f"{len(want)} chips CRC-checked -> {out}")


if __name__ == "__main__":
    main()
