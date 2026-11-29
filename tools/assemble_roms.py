#!/usr/bin/env python3
"""Find every chip of every romset in docs/roms/romsets.json and gather each set into its own folder.

    python3 tools/assemble_roms.py SOURCE_DIR OUTPUT_DIR [--set NAME ...] [--zip] [--db romsets.json]

SOURCE_DIR is searched recursively: loose files, files inside .zip archives, and zips inside zips. A chip
is recognised by its size and CRC32, not its name (or as another revision the list gives under "alternates"), so renamed chips (another MAME version's spelling,
a clone's subfolder, a BIOS chip in another game's zip) are still found. Each one is written under the
name the project uses, and checked again after it is written (CRC32, plus MD5 where the list has one).

OUTPUT_DIR/<set>/ ends up holding exactly what the game's extracted/ folder holds, BIOS chips included,
so it can be handed to that game's tools/setup_roms.py as a folder. With --zip, OUTPUT_DIR/<set>.zip
instead. Sets with no chips found at all get no folder. A report of what was assembled and what is
missing goes to the screen, OUTPUT_DIR/report.txt and OUTPUT_DIR/report.json.

With --install, every complete set is then handed to the game's own tools/setup_roms.py (named in the
list's "setup"), which checks it again, copies it into that game's extracted/ folder and builds the program
images the game needs (*_main.bin and so on). Sets whose script reads only MAME's zips get temporary
zips laid out as MAME's are (the game's zip plus its BIOS / device zips).

Exits 0 when every requested set is complete (optional files aside), 1 when something is missing.
"""
import argparse
import hashlib
import io
import json
import os
import subprocess
import sys
import tempfile
import zipfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DEFAULT_DB = os.path.join(ROOT, "docs", "roms", "romsets.json")
CHUNK = 1 << 20


def crc_md5(data):
    return f"{zlib.crc32(data) & 0xFFFFFFFF:08x}", hashlib.md5(data).hexdigest()


def file_crc(path):
    crc = 0
    with open(path, "rb") as f:
        while True:
            b = f.read(CHUNK)
            if not b:
                break
            crc = zlib.crc32(b, crc)
    return f"{crc & 0xFFFFFFFF:08x}"


class Index:
    """(size, crc32) -> where a copy of that data lives: ("file", path) or ("zip", [zip path, member, member, ...])."""

    def __init__(self, wanted_sizes):
        self.wanted = wanted_sizes
        self.found = {}
        self.names = {}            # (size, crc) -> the name it had where it was found
        self.scanned_files = self.scanned_zips = 0
        self.bad = []

    def add(self, key, loc, name):
        if key not in self.found:
            self.found[key] = loc
            self.names[key] = name

    def scan_zip(self, zf, chain):
        self.scanned_zips += 1
        for info in zf.infolist():
            if info.is_dir():
                continue
            if info.filename.lower().endswith(".zip"):
                try:
                    with zipfile.ZipFile(io.BytesIO(zf.read(info))) as inner:
                        self.scan_zip(inner, chain + [info.filename])
                except (zipfile.BadZipFile, zlib.error, OSError) as e:
                    self.bad.append(f"{' > '.join(chain + [info.filename])}: {e}")
                continue
            self.scanned_files += 1
            if info.file_size in self.wanted:
                self.add((info.file_size, f"{info.CRC:08x}"), ("zip", chain + [info.filename]),
                         os.path.basename(info.filename))

    def scan_dir(self, root, skip):
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if os.path.abspath(os.path.join(dirpath, d)) != skip)
            for fn in sorted(filenames):
                path = os.path.join(dirpath, fn)
                if fn.lower().endswith(".zip"):
                    try:
                        with zipfile.ZipFile(path) as zf:
                            self.scan_zip(zf, [path])
                    except (zipfile.BadZipFile, OSError) as e:
                        self.bad.append(f"{path}: {e}")
                    continue
                try:
                    size = os.path.getsize(path)
                except OSError:
                    continue
                self.scanned_files += 1
                if size in self.wanted:
                    self.add((size, file_crc(path)), ("file", path), fn)


def read_loc(loc):
    kind, where = loc
    if kind == "file":
        with open(where, "rb") as f:
            return f.read()
    zf = zipfile.ZipFile(where[0])
    try:
        for member in where[1:-1]:
            zf = zipfile.ZipFile(io.BytesIO(zf.read(member)))
        return zf.read(where[-1])          # zipfile checks the member's CRC as it reads
    finally:
        zf.close()


def describe(loc):
    kind, where = loc
    return where if kind == "file" else " > ".join(where)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("source", help="folder to search (recursively, including inside zips)")
    ap.add_argument("output", help="folder to assemble the sets into (created if missing)")
    ap.add_argument("--set", dest="sets", action="append", metavar="NAME", help="only this set (repeatable)")
    ap.add_argument("--zip", action="store_true", help="write OUTPUT/<set>.zip instead of OUTPUT/<set>/")
    ap.add_argument("--install", action="store_true",
                    help="put each complete set in place in this repository with the game's own setup_roms.py")
    ap.add_argument("--db", default=DEFAULT_DB, help="romset list (default: docs/roms/romsets.json)")
    args = ap.parse_args()

    with open(args.db, encoding="utf-8") as f:
        db = json.load(f)
    sets = db["sets"]
    if args.sets:
        known = {s["name"] for s in sets}
        unknown = [n for n in args.sets if n not in known]
        if unknown:
            raise SystemExit(f"Unknown set(s): {', '.join(unknown)}. Known: {', '.join(sorted(known))}")
        sets = [s for s in sets if s["name"] in args.sets]

    source, output = os.path.abspath(args.source), os.path.abspath(args.output)
    if not os.path.isdir(source):
        raise SystemExit(f"Can't find the folder '{args.source}'.")

    print(f"Searching {source} ...")
    index = Index({f["size"] for s in sets for e in s["files"] for f in [e] + e.get("alternates", [])})
    index.scan_dir(source, skip=output)
    print(f"  {index.scanned_files} files looked at ({index.scanned_zips} zips)\n")

    os.makedirs(output, exist_ok=True)
    results, lines, all_ok = [], [], True
    for s in sets:
        have, missing, renamed, errors = [], [], [], []
        for e in s["files"]:
            loc = index.found.get((e["size"], e["crc32"]))
            for alt in e.get("alternates", []):        # another revision the game also takes, kept under its own name
                if loc is None and (alt["size"], alt["crc32"]) in index.found:
                    e = dict(alt, optional=e.get("optional", False))
                    loc = index.found[(e["size"], e["crc32"])]
            if loc is None:
                missing.append(e)
            else:
                have.append((e, loc))
                if index.names[(e["size"], e["crc32"])].lower() != e["name"].lower():
                    renamed.append((e["name"], index.names[(e["size"], e["crc32"])]))
        required_missing = [e for e in missing if not e.get("optional")]
        complete = not required_missing
        written = None
        if have:
            if args.zip:
                written = os.path.join(output, s["name"] + ".zip")
                zf = zipfile.ZipFile(written + ".tmp", "w", zipfile.ZIP_DEFLATED)
            else:
                written = os.path.join(output, s["name"])
                os.makedirs(written, exist_ok=True)
            for e, loc in have:
                try:
                    data = read_loc(loc)
                except (zipfile.BadZipFile, zlib.error, OSError) as ex:
                    errors.append(f"{e['name']}: can't read {describe(loc)} ({ex})")
                    continue
                crc, md5 = crc_md5(data)
                if len(data) != e["size"] or crc != e["crc32"] or ("md5" in e and md5 != e["md5"]):
                    errors.append(f"{e['name']}: {describe(loc)} does not check out (crc {crc}, md5 {md5})")
                    continue
                if args.zip:
                    zf.writestr(e["name"], data)
                else:
                    with open(os.path.join(written, e["name"]), "wb") as f:
                        f.write(data)
            if args.zip:
                zf.close()
                os.replace(written + ".tmp", written)
        complete = complete and not errors
        all_ok = all_ok and complete

        status = "COMPLETE" if complete else ("NOT FOUND" if not have else "INCOMPLETE")
        lines.append(f"{s['name']:10} {status:10} {len(have) - len(errors):3}/{len(s['files']):<3} {s['title']} ({s['version']})")
        if have and missing:
            for e in missing:
                opt = "  (optional)" if e.get("optional") else ""
                if e.get("mame_zip"):
                    opt += f"  (in {e['mame_zip']}.zip)"
                for alt in e.get("alternates", []):
                    opt += f"  (or {alt['name']} crc32 {alt['crc32']}" + (f", in {alt['mame_zip']}.zip)" if alt.get("mame_zip") else ")")
                lines.append(f"    missing  {e['name']:24} size {e['size']:>9}  crc32 {e['crc32']}{opt}")
        elif not have:
            needed_zips = sorted({s["name"]} | {e["mame_zip"] for e in s["files"] if "mame_zip" in e})
            lines.append(f"    none of its {len(s['files'])} files found (MAME zips: {', '.join(z + '.zip' for z in needed_zips)})")
        for msg in errors:
            lines.append(f"    ERROR    {msg}")
        results.append({"set": s["name"], "title": s["title"], "status": status.lower().replace(" ", "_"),
                        "found": len(have) - len(errors), "total": len(s["files"]),
                        "output": os.path.relpath(written, output) if written else None,
                        "missing": [{k: e[k] for k in ("name", "size", "crc32", "optional") if k in e} for e in missing],
                        "renamed": [{"name": a, "found_as": b} for a, b in renamed],
                        "sources": {e["name"]: describe(loc) for e, loc in have},
                        "errors": errors})

    if index.bad:
        lines.append("\nCould not read:")
        lines += [f"    {b}" for b in index.bad]
    done = sum(r["status"] == "complete" for r in results)
    lines.append(f"\n{done} of {len(results)} sets complete. Output: {output}")
    text = "\n".join(lines)
    print(text)
    with open(os.path.join(output, "report.txt"), "w", encoding="utf-8") as f:
        f.write(text + "\n")
    with open(os.path.join(output, "report.json"), "w", encoding="utf-8") as f:
        json.dump({"source": source, "output": output, "sets": results, "unreadable": index.bad}, f, indent=1)
        f.write("\n")
    if args.install:
        print("\nInstalling into the build:")
        by_name = {s["name"]: s for s in sets}
        for r in results:
            if r["status"] != "complete":
                print(f"  {r['set']:10} skipped ({r['status'].replace('_', ' ')})")
                continue
            ok, out = install(by_name[r["set"]], os.path.join(output, r["output"]), args.zip)
            r["installed"] = ok
            all_ok = all_ok and ok
            print(f"  {r['set']:10} {'OK    ' if ok else 'FAILED'} {out}")
        with open(os.path.join(output, "report.json"), "w", encoding="utf-8") as f:
            json.dump({"source": source, "output": output, "sets": results, "unreadable": index.bad}, f, indent=1)
            f.write("\n")
    return 0 if all_ok else 1


def set_files(path, is_zip):
    """name -> bytes of an assembled set (its folder or its zip)."""
    if is_zip:
        with zipfile.ZipFile(path) as zf:
            return {n: zf.read(n) for n in zf.namelist()}
    return {n: open(os.path.join(path, n), "rb").read() for n in sorted(os.listdir(path))}


def install(s, assembled, is_zip):
    """Run the game's setup_roms.py on an assembled set. Returns (ok, the script's last line)."""
    setup = s["setup"]
    script = os.path.join(ROOT, setup["script"])
    with tempfile.TemporaryDirectory(prefix="romset-") as tmp:
        if setup["input"] == "folder" and not is_zip:
            inputs = [assembled]
        else:
            # MAME's layout: the set's own chips in <set>.zip, each BIOS / device chip in the zip MAME keeps it in.
            zips = {}
            device = {e["name"]: e["mame_zip"] for e in s["files"] if "mame_zip" in e}
            device.update({a["name"]: a["mame_zip"] for e in s["files"] for a in e.get("alternates", []) if "mame_zip" in a})
            for name, data in set_files(assembled, is_zip).items():
                zips.setdefault(device.get(name, s["name"]), {})[name] = data
            inputs = []
            for zname in [s["name"]] + sorted(z for z in zips if z != s["name"]):
                if zname not in zips:
                    continue
                path = os.path.join(tmp, zname + ".zip")
                with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as zf:
                    for name, data in zips[zname].items():
                        zf.writestr(name, data)
                inputs.append(path)
        proc = subprocess.run([sys.executable, script] + setup["args"] + inputs, cwd=os.path.dirname(os.path.dirname(script)),
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    lines = [l for l in proc.stdout.splitlines() if l.strip()]
    last = lines[-1].strip() if lines else ""
    if proc.returncode != 0:
        return False, f"{setup['script']} exited {proc.returncode}: " + " | ".join(l.strip() for l in lines[-4:])
    return True, last


if __name__ == "__main__":
    sys.exit(main())
