"""romimage.py -- a game's program image as the 68020 sees it: the ROM at 0, plus any block the program copies out of its ROM
and runs at another address (Ace Driver: Victory Lap copies ROM 0x50000..0x57DEF to work RAM 0x10010000 at reset and runs it
there). GAME/tools/lift/copies.txt lists those ('#' comments), one per line: RUN_ADDR ROM_OFFSET LENGTH, in hex. lift_game.sh
hands the file to Ghidra (SeedEntries.java maps each block at its run address) and, through LIFT_COPIES, to lift.py and
jumptables.py, which read instruction words and jump tables at run addresses through this."""
import os


def read_copies(path):
    out = []
    if path and os.path.exists(path):
        for l in open(path):
            l = l.split("#")[0].split()
            if len(l) == 3:
                out.append(tuple(int(x, 16) for x in l))
    return out


class Image:
    def __init__(self, data, copies=()):
        self.data, self.copies = data, list(copies)

    def region(self, a):
        """(start, end, rom offset of start) of the region holding address a, or None"""
        if 0 <= a < len(self.data):
            return 0, len(self.data), 0
        for run, off, n in self.copies:
            if run <= a < run + n:
                return run, run + n, off
        return None

    def contains(self, a):
        return self.region(a) is not None

    def __len__(self):  # the end of the highest region: an address past it is in none
        return max([len(self.data)] + [run + n for run, _, n in self.copies])

    def __getitem__(self, k):
        if isinstance(k, slice):
            return bytes(self[i] for i in range(k.start, k.stop))
        r = self.region(k)
        return self.data[k - r[0] + r[2]] if r else 0


def load(path, copies_file=None):
    data = open(path, "rb").read()
    copies = read_copies(copies_file if copies_file is not None else os.environ.get("LIFT_COPIES"))
    return Image(data, copies) if copies else data
