#!/usr/bin/env python3
"""lift.py PCODE.txt OUTDIR BASE -- a 68020 program, lifted to C for the shared System 22 runtime (the rr_* ABI).

    tools/lift/ghidra_export.sh prog.bin seeds.txt PCODE.txt      (Ghidra headless: ExportPcode.java, SeedEntries.java)
    python3 tools/lift/lift.py PCODE.txt gen rr                   -> gen/rr_lifted.c, gen/rr_lifted.h

The input is Ghidra's RAW p-code of every instruction (no decompiler): its 68020 register space is the runtime's R[]
(engine/lift_rt.h: D0 at 0x00, A0 at 0x20, SP 0x3C, the flag bytes 0x40.., PC 0x50, SR 0x200), memory goes through
rr_read/rr_write, and every p-code op becomes one C statement, so the lifted program does exactly what Ghidra's model of
each instruction does -- except where that model is known to be wrong (below), which is done by hand instead.

Control flow: one C function per Ghidra function, L_<entry>_at(pc), with a switch over the function's instructions so a
jump INTO the middle of it (a computed jump, an rts used as a jump, a resumed call) lands on the right one. A 68K call
is a C call plus a shadow-stack entry (engine/lift_cpu.c): rts finds its call site there and unwinds the C frames; an
rts that matches no call is a jump. Calls and backward branches poll the scheduler (RR_POLL). An address no lifted
function owns traps ("jump to an address that is no known instruction") -- add it to the seeds and lift again.

Done by hand, not from Ghidra's p-code (each is wrong there):
  abcd / sbcd / nbcd   Ghidra leaves the byte binary: rr_abcd / rr_sbcd (engine/lift_rt.h)
  bitfield ops         bfset/bfclr/bfchg on memory store the field over the whole word: rr_bf_* (engine/lift_rt.h)
  move from SR         Ghidra composes SR in one-byte temporaries (only the CCR survives): rr_get_sr()
  rte                  a bare return in Ghidra: rr_rte() (the host saved SR when it delivered the interrupt)
  stop / reset         stop waits for the next interrupt: it hands the CPU back to the scheduler
The output's shape (names, P_<addr>_<n> labels, one statement per p-code op) is the one the earlier lifter of this
project produced, so the readable-C layer (src/rd) and the debugging tools work on it unchanged.
"""
import os
import re
import sys
from collections import defaultdict

# ---------------------------------------------------------------------------------------------------------------- input

class Ins:
    __slots__ = ("addr", "length", "flow", "ft", "text", "ops", "fn")

def load(path):
    funcs, ins, userops = [], {}, {}
    cur = None
    with open(path) as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("P "):
                p = line.split(" ")
                cur.ops.append((p[1], None if p[2] == "-" else vn(p[2]), [vn(x) for x in p[3:]]))
            elif line.startswith("I "):
                p = line.split(" ", 5)
                cur = Ins()
                cur.addr, cur.length, cur.flow = int(p[1], 16), int(p[2]), p[3]
                cur.ft = None if p[4] == "-" else int(p[4], 16)
                cur.text, cur.ops, cur.fn = p[5], [], None
                ins[cur.addr] = cur
            elif line.startswith("F "):
                p = line.split(" ")
                body = [] if p[4] == "-" else [tuple(int(x, 16) for x in r.split("-")) for r in p[4].split(",")]
                funcs.append({"entry": int(p[1], 16), "name": p[2], "thunk": None if p[3] == "-" else int(p[3], 16), "body": body})
            elif line.startswith("U "):
                p = line.split(" ", 2)
                userops[int(p[1], 16)] = p[2]
    return funcs, ins, userops

def vn(s):
    sp, off, size = s.split(":")
    return (sp, int(off, 16), int(size))

# ------------------------------------------------------------------------------------------------------- expressions

def mask(sz):
    return "0x%XULL" % ((1 << (8 * sz)) - 1) if sz < 8 else "0xFFFFFFFFFFFFFFFFULL"

def const(v, sz):
    v &= (1 << (8 * sz)) - 1 if sz < 8 else (1 << 64) - 1
    return "0x%XULL" % v

def uname(off):
    return "u%x" % off

def rd(v, uniques):
    """a varnode read, as C"""
    sp, off, sz = v
    if sp == "const":
        return const(off, sz)
    if sp == "register":
        return "RG%d(0x%X)" % (sz, off)
    if sp == "unique":
        uniques.add(off)
        return "(%s & %s)" % (uname(off), mask(sz))
    if sp == "ram":
        return "(uint64_t)MRD%d(0x%XU)" % (sz, off)
    raise ValueError("varnode %r" % (v,))

def wr(v, expr, uniques):
    """a varnode write, as C"""
    sp, off, sz = v
    if sp == "register":
        return "RS%d(0x%X, %s)" % (sz, off, expr)
    if sp == "unique":
        uniques.add(off)
        return "%s = (%s) & %s" % (uname(off), expr, mask(sz))
    if sp == "ram":
        return "MWR%d(0x%XU, %s)" % (sz, off, expr)
    raise ValueError("write to %r" % (v,))

BIN = {"INT_ADD": "+", "INT_SUB": "-", "INT_MULT": "*", "INT_AND": "&", "INT_OR": "|", "INT_XOR": "^",
       "BOOL_AND": "&", "BOOL_OR": "|", "BOOL_XOR": "^"}
CMP = {"INT_EQUAL": "==", "INT_NOTEQUAL": "!=", "INT_LESS": "<", "INT_LESSEQUAL": "<="}
SCMP = {"INT_SLESS": "<", "INT_SLESSEQUAL": "<="}

def expr_of(op, out, ins_, u, userops):
    """the value a p-code op computes, as C (None: not a value op)"""
    a = [rd(v, u) for v in ins_] if op not in ("LOAD", "STORE") else None
    if op == "COPY":
        return a[0]
    if op in BIN:
        return "%s %s %s" % (a[0], BIN[op], a[1])
    if op in CMP:
        return "(%s %s %s)" % (a[0], CMP[op], a[1])
    if op in SCMP:
        sz = ins_[0][2]
        return "(SX%d(%s) %s SX%d(%s))" % (sz, a[0], SCMP[op], sz, a[1])
    if op == "INT_SEXT":
        return "(uint64_t)SX%d(%s)" % (ins_[0][2], a[0])
    if op == "INT_ZEXT":
        return a[0]
    if op == "INT_2COMP":
        return "(0 - %s)" % a[0]
    if op == "INT_NEGATE":
        return "~%s" % a[0]
    if op == "BOOL_NEGATE":
        return "(%s ^ 1)" % a[0]
    if op == "INT_LEFT":
        return "SHL(%s, %s, %d)" % (a[0], a[1], out[2])
    if op == "INT_RIGHT":
        return "SHR(%s, %s, %d)" % (a[0], a[1], ins_[0][2])
    if op == "INT_SRIGHT":
        return "SAR(%s, %s, %d)" % (a[0], a[1], ins_[0][2])
    if op == "INT_CARRY":
        return "CARRY(%s, %s, %d)" % (a[0], a[1], ins_[0][2])
    if op == "INT_SCARRY":
        return "SCARRY(%s, %s, %d)" % (a[0], a[1], ins_[0][2])
    if op == "INT_SBORROW":
        return "SBORROW(%s, %s, %d)" % (a[0], a[1], ins_[0][2])
    if op == "INT_DIV":
        return "UDIVREM(%s, %s, '/')" % (a[0], a[1])
    if op == "INT_REM":
        return "UDIVREM(%s, %s, '%%')" % (a[0], a[1])
    if op == "INT_SDIV":
        sz = ins_[0][2]
        return "(uint64_t)SDIVREM(SX%d(%s), SX%d(%s), '/')" % (sz, a[0], sz, a[1])
    if op == "INT_SREM":
        sz = ins_[0][2]
        return "(uint64_t)SDIVREM(SX%d(%s), SX%d(%s), '%%')" % (sz, a[0], sz, a[1])
    if op == "SUBPIECE":
        k = ins_[1][1]
        return "(%s >> %d)" % (a[0], 8 * k) if k else a[0]
    if op == "POPCOUNT":
        return "(uint64_t)__builtin_popcountll(%s)" % a[0]
    return None

# ------------------------------------------------------------------------------------------------- special instructions

DREG = {"D%d" % i: 4 * i for i in range(8)}
AREG = {"A%d" % i: 0x20 + 4 * i for i in range(8)}
AREG["SP"] = 0x3C

def dreg_byte(name):
    """'D3b' -> the byte register offset"""
    m = re.fullmatch(r"D([0-7])b", name)
    return 4 * int(m.group(1)) + 3 if m else None

def bcd(i):
    """abcd / sbcd / nbcd (Ghidra leaves the byte binary)"""
    m = re.fullmatch(r"(abcd|sbcd)\s+(\S+),(\S+)", i.text)
    if m:
        fn = "rr_" + m.group(1)
        s, d = m.group(2), m.group(3)
        if dreg_byte(s) is not None and dreg_byte(d) is not None:
            return ["{ uint32_t r = %s(RG1(0x%X), RG1(0x%X)); RS1(0x%X, r); }" % (fn, dreg_byte(d), dreg_byte(s), dreg_byte(d))]
        ms, md = re.fullmatch(r"-\((A[0-7]|SP)\)", s), re.fullmatch(r"-\((A[0-7]|SP)\)", d)
        if ms and md:
            ra, rb = AREG[ms.group(1)], AREG[md.group(1)]
            return ["{ RS4(0x%X, RG4(0x%X) - %d); RS4(0x%X, RG4(0x%X) - %d);" % (ra, ra, 2 if ra == 0x3C else 1, rb, rb, 2 if rb == 0x3C else 1),
                    "  uint32_t r = %s(MRD1((uint32_t)RG4(0x%X)), MRD1((uint32_t)RG4(0x%X))); MWR1((uint32_t)RG4(0x%X), r); }" % (fn, rb, ra, rb)]
    m = re.fullmatch(r"nbcd\s+(\S+)", i.text)
    if m and dreg_byte(m.group(1)) is not None:
        r = dreg_byte(m.group(1))
        return ["{ uint32_t r = rr_sbcd(0, RG1(0x%X)); RS1(0x%X, r); }" % (r, r)]
    return None

def ea_expr(text):
    """a control addressing mode (bit-field operand), as a C address expression, or ('D', offset) for a data register"""
    t = text.strip()
    if t in DREG:
        return ("D", DREG[t])
    m = re.fullmatch(r"\((A[0-7]|SP)\)", t)
    if m:
        return "(uint32_t)RG4(0x%X)" % AREG[m.group(1)]
    m = re.fullmatch(r"\((-?0x[0-9a-f]+|-?\d+),(A[0-7]|SP)\)", t)
    if m:
        return "(uint32_t)(RG4(0x%X) + (uint64_t)(int64_t)(%d))" % (AREG[m.group(2)], int(m.group(1), 0))
    m = re.fullmatch(r"\((0x[0-9a-f]+)\)\.[wl]", t)
    if m:
        v = int(m.group(1), 16)
        if t.endswith(".w") and v & 0x8000:
            v |= 0xFFFF0000
        return "0x%XU" % v
    return None

def bitfield(i):
    """bfextu/bfexts/bfffo/bftst/bfclr/bfset/bfchg/bfins"""
    m = re.fullmatch(r"(bf\w+)\s+(.*)", i.text)
    if not m:
        return None
    op, rest = m.group(1), m.group(2)
    mf = re.search(r"(\S*?)\{(\S+?):(\S+?)\}", rest)
    if not mf:
        return None
    ea = ea_expr(mf.group(1))
    if ea is None:
        return None
    def part(s):
        if s in DREG:
            return "(int32_t)RG4(0x%X)" % DREG[s]
        return "%d" % int(s, 0)
    off = part(mf.group(2))
    w = mf.group(3)
    wexpr = "(uint32_t)(RG4(0x%X) & 31)" % DREG[w] if w in DREG else "%d" % (int(w, 0) & 31)
    others = [x for x in re.split(r",", rest.replace(mf.group(0), "@")) if x and x != "@"]
    reg = DREG.get(others[0].strip()) if others else None
    out = ["{ int32_t off = %s; uint32_t w = %s; if (!w) w = 32;" % (off, wexpr)]
    if isinstance(ea, tuple):
        get = "rr_bf_reg_get((uint32_t)RG4(0x%X), off, w)" % ea[1]
        put = lambda v: "RS4(0x%X, rr_bf_reg_set((uint32_t)RG4(0x%X), off, w, %s));" % (ea[1], ea[1], v)
    else:
        out[0] += " uint32_t ea = %s;" % ea
        get = "rr_bf_mem_get(ea, off, w)"
        put = lambda v: "rr_bf_mem_set(ea, off, w, %s);" % v
    if op == "bfins":
        out.append("  uint32_t fld = (uint32_t)RG4(0x%X) & rr_bf_mask(w); rr_bf_flags(fld, w); %s" % (reg, put("fld")))
    else:
        out.append("  uint32_t fld = %s; rr_bf_flags(fld, w);" % get)
        if op == "bfset":
            out.append("  " + put("rr_bf_mask(w)"))
        elif op == "bfclr":
            out.append("  " + put("0"))
        elif op == "bfchg":
            out.append("  " + put("~fld & rr_bf_mask(w)"))
        elif op == "bfextu":
            out.append("  RS4(0x%X, fld);" % reg)
        elif op == "bfexts":
            out.append("  RS4(0x%X, w >= 32 ? fld : (uint32_t)((int32_t)(fld << (32 - w)) >> (32 - w)));" % reg)
        elif op == "bfffo":
            out.append("  { uint32_t k = 0; while (k < w && !((fld >> (w - 1 - k)) & 1)) k++; RS4(0x%X, (uint32_t)off + k); }" % reg)
        elif op != "bftst":
            return None
    out.append("}")
    return out


# ------------------------------------------------------------------------------------------ Ghidra p-code corrections
# Each rewrites one instruction's p-code before it is emitted, and returns a note for the C comment. A ("RAW", text)
# op is emitted as the C text itself.

NEWU = [0x7F0000]
def new_unique(sz):
    NEWU[0] += 0x100
    return ("unique", NEWU[0], sz)

def word(rom, a):
    return rom[a] << 8 | rom[a + 1] if rom and a + 1 < len(rom) else None

def fix_memory_indirect(i, ops, rom):
    """68020 memory-indirect ([bd,An,Xn],od) / ([bd,An],Xn,od): Ghidra decodes the pre/post-indexed choice the wrong way
    round (its text and p-code agree with each other, not with the extension word). The true mode is read from the
    extension word in the ROM; when it differs, the index is moved to the other side of the pointer fetch."""
    if "([" not in i.text or not rom:
        return ops, None
    ghidra_post = bool(re.search(r"\(\[[^\]]*\],[^)]*\*", i.text))      # index after the brackets: post-indexed
    true_mode = None
    for k in range(1, i.length // 2):
        w = word(rom, i.addr + 2 * k)
        if w is None or not (w & 0x100) or (w & 0x8) or not (w >> 4) & 3 or (w & 0x40):
            continue
        iis = w & 7
        if 1 <= iis <= 3:
            true_mode = "pre"
        elif 5 <= iis <= 7:
            true_mode = "post"
        if true_mode:
            break
    if true_mode is None or (true_mode == "post") == ghidra_post:
        return ops, None
    # the scaled index: the output of the INT_MULT that scales it
    idx = next((o for op, o, a in ops if op == "INT_MULT"), None)
    if idx is None:
        return ops, None
    ops = list(ops)
    if true_mode == "pre":          # Ghidra: t = LOAD(p); e = t + idx   ->   n = p + idx; t = LOAD(n); e = t
        for k, (op, o, a) in enumerate(ops):
            if op == "LOAD" and o[2] == 4:
                t, p = o, a[1]
                for m in range(k + 1, len(ops)):
                    op2, o2, a2 = ops[m]
                    if op2 == "INT_ADD" and t in a2 and idx in a2:
                        n = new_unique(4)
                        ops[m] = ("COPY", o2, [t])
                        ops[k:k + 1] = [("INT_ADD", n, [p, idx]), ("LOAD", t, [a[0], n])]
                        return ops, "memory-indirect: the ROM's pre-indexed mode; Ghidra's p-code had it the other way round"
    else:                           # Ghidra: s = p + idx; t = LOAD(s)   ->   n = LOAD(p); t = n + idx
        for k, (op, o, a) in enumerate(ops):
            if op == "INT_ADD" and idx in a and o[0] == "unique":
                s_, p = o, [x for x in a if x != idx][0]
                cur, chain = s_, False
                for m in range(k + 1, len(ops)):
                    op2, o2, a2 = ops[m]
                    if op2 == "LOAD" and a2[1] == cur and o2[2] == 4:
                        n = new_unique(4)
                        if not chain:
                            ops[k] = ("LOAD", n, [a2[0], p])
                            ops[m] = ("INT_ADD", o2, [n, idx])
                        else:               # ([bd,An],Xn): Ghidra adds the index to An BEFORE the base displacement
                            ops[k] = ("COPY", s_, [p])                     # s = An (no index), then + bd as before
                            ops[m:m + 1] = [("LOAD", n, [a2[0], cur]), ("INT_ADD", o2, [n, idx])]
                        return ops, "memory-indirect: the ROM's post-indexed mode; Ghidra's p-code had it the other way round"
                    if op2 == "INT_ADD" and cur in a2 and o2[0] == "unique" and idx not in a2:
                        cur, chain = o2, True                              # + bd: the pointer's address is the end of the chain
    return ops, None

def fix_cmp2(i, ops):
    """cmp2/chk2: the bounds are AT <ea> (Ghidra loads a pointer from <ea> first), a data register compares only its
    low byte/word (sign-extended, like the bounds), and C = out of bounds is computed modularly, as a 68020 does"""
    m = re.match(r"(cmp2|chk2)\.([bwl])\s+.*,(D[0-7]|A[0-7]|SP)$", i.text)
    if not m:
        return ops, None
    sz = {"b": 1, "w": 2, "l": 4}[m.group(2)]
    ops = list(ops)
    notes = []
    # the pointer load: LOAD x <- ea ; ZEXT/COPY P <- x ; ... LOAD <- P
    for k, (op, o, a) in enumerate(ops):
        if op in ("INT_ZEXT", "COPY") and o[0] == "unique" and o[2] == 4:
            used_as_addr = any(op2 == "LOAD" and a2[1] == o for op2, o2, a2 in ops[k + 1:])
            if not used_as_addr:
                continue
            src = a[0]
            if src[0] == "ram":                                  # absolute <ea>: Ghidra read the pointer from it
                ops[k] = ("COPY", o, [("const", src[1], 4)])
                notes.append("cmp2: bounds at <ea> (the absolute address)")
            elif src[0] == "unique":
                ld = next((j for j in range(k) if ops[j][0] == "LOAD" and ops[j][1] == src), None)
                if ld is not None:
                    ea = ops[ld][2][1]
                    ops[ld] = ("RAW", ";   /* cmp2: no pointer load -- the bounds are AT <ea> */", None)
                    ops[k] = ("COPY", o, [ea])
                    notes.append("cmp2: bounds at <ea>")
            break
    reg = m.group(3)
    if reg.startswith("D") and sz < 4:
        for k, (op, o, a) in enumerate(ops):
            if op == "COPY" and a[0] == ("register", DREG[reg], 4):
                ops[k] = ("INT_SEXT", o, [("register", DREG[reg] + 4 - sz, sz)])
                r = o
                break
    else:
        r = next((o for op, o, a in ops if op == "COPY" and a[0][0] == "register" and a[0][2] == 4), None)
    eqs = [(o, a) for op, o, a in ops if op == "INT_EQUAL"]
    if r is not None and len(eqs) >= 2:
        lo, hi = [x for x in eqs[0][1] if x != r][0], [x for x in eqs[1][1] if x != r][0]
        mk = mask(sz)
        for k, (op, o, a) in enumerate(ops):
            if op == "BOOL_NEGATE" and o == ("register", 0x47, 1):
                ops[k] = ("RAW", "RS1(0x47, (((%s - %s) & %s) > ((%s - %s) & %s)) ? 1ULL : 0ULL);   /* cmp2: C = out of bounds, modular (68020) */"
                          % (uname(r[1]), uname(lo[1]), mk, uname(hi[1]), uname(lo[1]), mk), None)
    return ops, "; ".join(notes) if notes else None

def fix_divide(i, ops):
    """divu.w / divs.w: an overflowing quotient sets V and leaves the register alone (Ghidra writes it anyway); divu's N is
    bit 15 of the 16-bit quotient. 64/32 divides: the low half of Dr:Dq is zero-extended (Ghidra sign-extends it)."""
    mn = i.text.split()[0]
    ops = list(ops)
    if mn in ("divu.w", "divs.w"):
        q = next((o for op, o, a in ops if op in ("INT_DIV", "INT_SDIV")), None)
        if q is None:
            return ops, None
        for k, (op, o, a) in enumerate(ops):
            if mn == "divu.w" and op == "INT_SLESS" and o == ("register", 0x44, 1):
                ops[k] = ("RAW", "RS1(0x44, ((%s >> 15) & 1ULL));   /* N = bit 15 of the 16-bit quotient */" % uname(q[1]), None)
        k = max(j for j, (op, o, a) in enumerate(ops) if op == "INT_OR" and o[0] == "register")
        op, o, a = ops[k]
        u = set()
        val = "%s | %s" % (rd(a[0], u), rd(a[1], u))
        cond = ("(%s & 0xFFFFFFFFULL) > 0xFFFFULL" % uname(q[1]) if mn == "divu.w"
                else "(uint32_t)(SX4(%s & 0xFFFFFFFFULL) + 0x8000) > 0xFFFFu" % uname(q[1]))
        ops[k] = ("RAW", "if (%s) { RS1(0x46, 1ULL); RS1(0x47, 0ULL); }   /* overflow: V set, register unchanged */\n"
                         "    else { RS1(0x46, 0ULL); RS4(0x%X, %s); }" % (cond, o[1], val), None)
        return ops, None
    if mn.startswith("div") and mn.endswith(".l"):
        ors = [a for op, o, a in ops if op == "INT_OR" and o[2] == 8]
        for k, (op, o, a) in enumerate(ops):
            if op == "INT_SEXT" and o[2] == 8 and any(o in x for x in ors):
                ops[k] = ("INT_ZEXT", o, a)
                return ops, "64/32 divide: the dividend is Dr:Dq -- the low half zero-extended, which Ghidra's p-code sign-extends"
    return ops, None

def fix_pc_relative(i, ops, rom):
    """(d16,PC) and (d8,PC,Xn) are relative to their OWN extension word; Ghidra measures from the word after the opcode
    even when an immediate (or a second opcode word) sits in between"""
    if ",PC" not in i.text or not rom:
        return ops, None
    mn = i.text.split()[0]
    if "#" not in i.text and not mn.startswith(("cmp2", "chk2", "bf", "mulu.l", "muls.l", "divu.l", "divs.l", "divul", "divsl")):
        return ops, None           # nothing sits between the opcode and the PC-relative extension word
    if word(rom, i.addr + 2) is not None and word(rom, i.addr + 2) & 0x100 and "#" not in i.text and not mn.startswith(("cmp2", "chk2", "bf", "mul", "div")):
        return ops, None
    a0 = i.addr
    ops = list(ops)
    for k, (op, o, a) in enumerate(ops):
        # (d16,PC): t = addr + c ; e = t + d
        if op == "INT_ADD" and a[0] == ("const", a0, 4) and a[1][0] == "const":
            c = a[1][1]
            nxt = next(((m, x) for m, x in enumerate(ops) if x[0] == "INT_ADD" and o in x[2] and m > k), None)
            if nxt is None:
                continue
            dv = [x for x in nxt[1][2] if x != o][0]
            if dv[0] != "const":
                continue
            d = dv[1] & 0xFFFF
            if word(rom, a0 + c) == d:
                return ops, None
            cand = [kk for kk in range(1, i.length // 2) if word(rom, a0 + 2 * kk) == d]
            if len(cand) == 1:
                ops[k] = (op, o, [a[0], ("const", 2 * cand[0], 4)])
                return ops, "PC-relative base corrected to 0x%X: Ghidra measures it before the immediate" % (a0 + 2 * cand[0])
        # (d8,PC,Xn): base = const V (= addr + 2 + d8)
        if op == "COPY" and a[0][0] == "const" and o[0] == "unique" and o[2] == 4:
            v = a[0][1]
            d8 = v - (a0 + 2)
            if not -128 <= d8 <= 127:
                continue
            ext = word(rom, a0 + 2)
            if ext is not None and not (ext & 0x100) and (ext & 0xFF) == (d8 & 0xFF):
                return ops, None
            cand = [kk for kk in range(2, i.length // 2) if word(rom, a0 + 2 * kk) is not None
                    and not (word(rom, a0 + 2 * kk) & 0x100) and (word(rom, a0 + 2 * kk) & 0xFF) == (d8 & 0xFF)]
            if len(cand) == 1:
                nv = a0 + 2 * cand[0] + d8
                ops[k] = (op, o, [("const", nv, 4)])
                return ops, "PC-relative base corrected to 0x%X: Ghidra measures it before the immediate" % (a0 + 2 * cand[0])
    return ops, None

def fix_movem_w_predec(i, ops):
    """movem.w <list>,-(An): 2 bytes per register (Ghidra's p-code steps 4)"""
    if not (i.text.startswith("movem.w") and ",-(" in i.text):
        return ops, None
    ops = [(op, o, [("const", 2, x[2]) if x[0] == "const" and x[1] == 4 else x for x in a]) if op == "INT_SUB" else (op, o, a)
           for op, o, a in ops]
    return ops, "movem.w -(An): 2 bytes per register -- Ghidra's p-code stepped 4"

def correct(i, rom):
    ops, notes = i.ops, []
    for f in (lambda o: fix_memory_indirect(i, o, rom), lambda o: fix_cmp2(i, o), lambda o: fix_divide(i, o),
              lambda o: fix_pc_relative(i, o, rom), lambda o: fix_movem_w_predec(i, o)):
        ops, n = f(ops)
        if n:
            notes.append(n)
    return ops, notes

# ---------------------------------------------------------------------------------------------------------- the lifter

class Lifter:
    def __init__(self, funcs, ins, userops, rom=None):
        self.ins, self.userops, self.rom = ins, userops, rom
        self.funcs = []
        owned = set()
        for f in sorted(funcs, key=lambda f: f["entry"]):
            addrs = sorted(a for a in ins if any(lo <= a <= hi for lo, hi in f["body"]) and a not in owned)
            if f["entry"] in ins and f["entry"] not in addrs and f["entry"] not in owned:
                addrs = sorted(set(addrs) | {f["entry"]})
            if not addrs:
                continue
            owned.update(addrs)
            f["addrs"] = addrs
            self.funcs.append(f)
        # instructions no Ghidra function owns (code reached only through a computed jump, disassembled from a seed): each
        # run of them that falls through from one to the next becomes a function of its own, so a jump there lands on code
        orphans = sorted(a for a in ins if a not in owned)
        run = []
        def close(run):
            if run:
                self.funcs.append({"entry": run[0], "name": "code_%06x" % run[0], "thunk": None, "body": [], "addrs": list(run)})
        for a in orphans:
            if run and self.ins[run[-1]].addr + self.ins[run[-1]].length != a:
                close(run); run = []
            run.append(a)
        close(run)
        self.funcs.sort(key=lambda f: f["entry"])
        self.entries = {f["entry"]: f for f in self.funcs}
        self.owner = {}
        for k, f in enumerate(self.funcs):
            f["index"] = k
            for a in f["addrs"]:
                self.owner[a] = f
        self.stats = defaultdict(int)

    # a transfer of control to address t, from instruction `at`, inside function f
    def goto(self, f, t, at, poll):
        """the statements that transfer control to t (no braces)"""
        p = "RR_POLL(); " if poll else ""
        if t in f["addrset"]:
            return p + "goto A_%X;" % t
        if t in self.entries:
            return p + "if (rd_stop_on && rd_jump_stop(0x%XU, 0x%XU)) return; L_%X(); return;" % (t, at, t)
        return p + "rr_jump(0x%XU, 0x%XU); return;" % (t, at)

    def resume(self, f, var, at):
        return "if (%s >= 0x%XU && %s <= 0x%XU) { pc_ = %s; goto resume_; } rr_jump(%s, 0x%XU); return;" % (
            var, f["lo"], var, f["hi"], var, var, at)

    def call_tail(self, f, ret, at):
        return "if (rr_after_call(j_)) return; " + self.resume(f, "rr_ret_to", at)

    def special(self, i):
        mn = i.text.split()[0] if i.text else ""
        if mn in ("abcd", "sbcd", "nbcd"):
            r = bcd(i)
            if r:
                self.stats["bcd"] += 1
                return r
        if mn.startswith("bf"):
            r = bitfield(i)
            if r:
                self.stats["bitfield"] += 1
                return r
            self.stats["bitfield (not lifted)"] += 1
            return ['rr_trap(0x%XU, 0, "bit-field operand the lifter does not handle: %s");' % (i.addr, i.text)]
        return None

    def lift_ins(self, f, i, u):
        """the C lines of one instruction"""
        ops, notes = correct(i, self.rom)
        for n in notes:
            self.stats[n.split(":")[0]] += 1
        head_note = [n for n in notes if not n.startswith("cmp2")]
        out = ["A_%X: RR_INS(0x%XU); /* %s */%s" % (i.addr, i.addr, i.text.replace("*/", "* /"),
                                                     "".join("  /* %s */" % n for n in head_note))]
        sp = self.special(i)
        if sp is not None:
            out += ["  " + l for l in sp]
            return out
        mn = i.text.split()[0] if i.text else ""
        if mn == "rte":
            out.append("  P_%X_0: rr_rte(); return;" % i.addr)
            self.stats["rte"] += 1
            out.append("  A_END_%X: ;" % i.addr)
            return out
        if mn == "stop":
            # wait for the next interrupt: give the CPU back to the scheduler (the SR load is done by the p-code below)
            pass
        for n, (op, o, a) in enumerate(ops):
            lab = "  P_%X_%d: " % (i.addr, n)
            if op == "RAW":
                out.append(lab + o)
                continue
            # move from SR: Ghidra composes it in one-byte temporaries -- only the CCR survives
            if op == "INT_ZEXT" and o == ("register", 0x200, 2) and a[0][0] == "unique" and a[0][2] == 1:
                out.append(lab + "RS2(0x200, rr_get_sr());")
                continue
            if op == "LOAD":
                addr = rd(a[1], u)
                out.append(lab + wr(o, "(uint64_t)MRD%d((uint32_t)%s)" % (o[2], addr), u) + ";")
                continue
            if op == "STORE":
                out.append(lab + "MWR%d((uint32_t)%s, %s);" % (a[2][2], rd(a[1], u), rd(a[2], u)))
                continue
            if op == "CBRANCH":
                cond = rd(a[1], u)
                if a[0][0] == "const":            # a branch inside the instruction's own p-code
                    t = n + (a[0][1] if a[0][1] < 1 << 31 else a[0][1] - (1 << 64))
                    out.append(lab + "if (%s) { goto P_%X_%d; }" % (cond, i.addr, t))
                    i_internal_targets.add((i.addr, t))
                else:
                    t = a[0][1]
                    out.append(lab + "if (%s) { %s }" % (cond, self.goto(f, t, i.addr, t <= i.addr)))
                continue
            if op == "BRANCH":
                if a[0][0] == "const":
                    t = n + (a[0][1] if a[0][1] < 1 << 31 else a[0][1] - (1 << 64))
                    out.append(lab + "goto P_%X_%d;" % (i.addr, t))
                    i_internal_targets.add((i.addr, t))
                else:
                    t = a[0][1]
                    g = self.goto(f, t, i.addr, t <= i.addr)
                    out.append(lab + "{ %s }" % g)
                continue
            if op == "CALL":
                t = a[0][1]
                ret = i.ft if i.ft is not None else i.addr + i.length
                callee = "L_%X();" % t if t in self.entries else "rr_call_ind(0x%XU, 0x%XU);" % (t, i.addr)
                out.append(lab + "{ int j_ = rr_call_push(0x%XU); RR_POLL(); %s %s }" % (ret, callee, self.call_tail(f, ret, i.addr)))
                continue
            if op == "CALLIND":
                ret = i.ft if i.ft is not None else i.addr + i.length
                out.append(lab + "{ uint32_t t_ = (uint32_t)%s; int j_ = rr_call_push(0x%XU); RR_POLL(); rr_call_ind(t_, 0x%XU); %s }" % (
                    rd(a[0], u), ret, i.addr, self.call_tail(f, ret, i.addr)))
                continue
            if op == "BRANCHIND":
                out.append(lab + "{ uint32_t t_ = (uint32_t)%s; RR_POLL(); %s }" % (rd(a[0], u), self.resume(f, "t_", i.addr)))
                continue
            if op == "RETURN":
                out.append(lab + "{ uint32_t t_ = (uint32_t)%s; if (rr_return(t_)) return; RR_POLL(); %s }" % (
                    rd(a[0], u), self.resume(f, "t_", i.addr)))
                continue
            if op == "CALLOTHER":
                name = self.userops.get(a[0][1], "userop_%d" % a[0][1])
                out.append(lab + 'rr_trap(0x%XU, 0, "unimplemented userop %s");' % (i.addr, name))
                self.stats["userop " + name] += 1
                continue
            e = expr_of(op, o, a, u, self.userops)
            if e is None:
                out.append(lab + 'rr_trap(0x%XU, 0, "p-code op %s");' % (i.addr, op))
                self.stats["unknown op " + op] += 1
                continue
            out.append(lab + wr(o, e, u) + ";")
        if mn == "stop":
            out.append("  rr_budget = 0; RR_POLL();")     # stop: idle until the scheduler's next interrupt
        out.append("  A_END_%X: ;" % i.addr)
        return out

    def lift_fn(self, f):
        global i_internal_targets
        f["addrset"] = set(f["addrs"])
        f["lo"], f["hi"] = f["addrs"][0], f["addrs"][-1]
        u = set()
        body = []
        i_internal_targets = set()
        for k, a in enumerate(f["addrs"]):
            i = self.ins[a]
            body += self.lift_ins(f, i, u)
            nxt_listed = f["addrs"][k + 1] if k + 1 < len(f["addrs"]) else None
            ft = a + i.length
            if nxt_listed is not None and nxt_listed != ft:      # the next instruction in the list is not the fall-through
                if ft in self.entries:
                    body.append("  if (rd_stop_on && rd_jump_stop(0x%XU, 0x%XU)) return;" % (ft, a))
                    body.append("  L_%X(); return;   /* fall through into the next function (list gap) */" % ft)
                else:
                    body.append("  rr_jump(0x%XU, 0x%XU); return;   /* fall through (list gap) */" % (ft, a))
        # p-code labels that are never jumped to are fine in C only if used: keep them all (they cost nothing), but
        # silence -Wunused-label by the build flags (-w)
        last = self.ins[f["addrs"][-1]]
        nxt = last.addr + last.length
        e = f["entry"]
        out = ["/* ---- %s @ 0x%06X ---- */" % (f["name"], e), "void L_%X_at(uint32_t pc_)" % e, "{"]
        out += ["  uint64_t %s = 0;" % uname(o) for o in sorted(u)]
        out += ["  if (pc_ == 0x%XU && rd_on && rd_hook(0x%XU)) return;" % (e, e), "resume_:", "  switch (pc_) {"]
        out += ["  case 0x%XU: goto A_%X;" % (a, a) for a in f["addrs"]]
        out += ["  default: rr_jump(pc_, pc_); return;   /* another function owns it */", "  }"]
        out += body
        out.append("  if (rd_stop_on && rd_jump_stop(0x%XU, 0x%XU)) return;" % (nxt, last.addr))
        out.append("  L_%X(); return;" % nxt if nxt in self.entries else "  rr_jump(0x%XU, 0x%XU); return;" % (nxt, last.addr))
        out += ["}", ""]
        return out

    def write(self, outdir, base, split=1, entries=()):
        os.makedirs(outdir, exist_ok=True)
        hname = "%s_lifted.h" % base
        with open(os.path.join(outdir, hname), "w") as h:
            h.write("/* GENERATED by tools/lift/lift.py -- do not edit */\n")
            h.write("#ifndef %s_LIFTED_H\n#define %s_LIFTED_H\n" % (base.upper(), base.upper()))
            for f in self.funcs:
                h.write("void L_%X_at(uint32_t pc);   /* %s */\n" % (f["entry"], f["name"]))
                h.write("static inline void L_%X(void) { L_%X_at(0x%XU); }\n" % (f["entry"], f["entry"], f["entry"]))
            # entry points the game's C names (the reset routine): L_<addr>() even when the address is inside a function
            for a in entries:
                if a in self.entries:
                    continue
                if a not in self.owner:
                    raise SystemExit("lift.py: --entry %X is no lifted instruction" % a)
                h.write("static inline void L_%X(void) { L_%X_at(0x%XU); }   /* inside %s */\n" % (a, self.owner[a]["entry"], a, self.owner[a]["name"]))
            h.write("void rr_jump(uint32_t target, uint32_t at);\n")
            h.write("#endif\n")
        head = ["/* GENERATED by tools/lift/lift.py from Ghidra raw p-code -- do not edit.",
                " * One C function per Ghidra function; registers in R[], memory via rr_read/rr_write. */",
                '#include "rr_lift_rt.h"', '#include "%s"' % hname, "extern int rd_on;", "int rd_hook(uint32_t ep);",
                "extern int rd_stop_on;", "int rd_jump_stop(uint32_t t, uint32_t at);   /* src/rd: stop a checked run at its tail jump */", ""]
        parts = [[] for _ in range(split)]
        per = (len(self.funcs) + split - 1) // split
        for k, f in enumerate(self.funcs):
            parts[k // per] += self.lift_fn(f)
        tables = self.tables()
        if split == 1:
            with open(os.path.join(outdir, "%s_lifted.c" % base), "w") as c:
                c.write("\n".join(head + parts[0] + tables) + "\n")
        else:
            for k in range(split):
                with open(os.path.join(outdir, "%s_lifted_%02d.c" % (base, k)), "w") as c:
                    c.write("\n".join(head + parts[k]) + "\n")
            with open(os.path.join(outdir, "%s_lifted_tab.c" % base), "w") as c:
                c.write("\n".join(head + tables) + "\n")

    def tables(self):
        ia = sorted(self.owner)
        out = ["static void (*const rr_fnp_[])(uint32_t) = {"] + ["  L_%X_at," % f["entry"] for f in self.funcs] + ["};"]
        out.append("static const uint32_t rr_ia_[] = {")
        for k in range(0, len(ia), 8):
            out.append("  " + " ".join("0x%XU," % a for a in ia[k:k + 8]))
        out.append("};")
        idx_t = "uint16_t" if len(self.funcs) < 65536 else "uint32_t"
        out.append("static const %s rr_if_[] = {" % idx_t)
        fi = [self.owner[a]["index"] for a in ia]
        for k in range(0, len(fi), 16):
            out.append("  " + " ".join("%d," % x for x in fi[k:k + 16]))
        out.append("};")
        out += """extern int rd_stop_on;
int rd_jump_stop(uint32_t t, uint32_t at);
void rr_jump(uint32_t t, uint32_t at)
{
  if (rd_stop_on && rd_jump_stop(t, at)) return;   /* src/rd: a checked function jumping out */
  int lo = 0, hi = (int)(sizeof rr_ia_ / sizeof rr_ia_[0]) - 1;
  while (lo <= hi) {
    int mid = (lo + hi) / 2;
    if (t < rr_ia_[mid]) hi = mid - 1;
    else if (t > rr_ia_[mid]) lo = mid + 1;
    else { rr_fnp_[rr_if_[mid]](t); return; }
  }
  if (t & 1) { rr_address_error(t, at); return; }   /* the 68K cannot fetch there: vector 3 */
  rr_trap(at, t, "jump to an address that is no known instruction");
}
/* an indirect CALL (jsr (An) / jsr through a table): the same dispatch as
 * rr_jump, but never a checked function "jumping out" -- the callee returns */
void rr_call_ind(uint32_t t, uint32_t at)
{
  int s = rd_stop_on; rd_stop_on = 0;
  rr_jump(t, at);
  rd_stop_on = s;
}
/* src/rd/rd_core.c: the lifted function that owns entry ep, to run it directly */
void (*rd_lifted_entry(uint32_t ep))(uint32_t)
{
  int lo = 0, hi = (int)(sizeof rr_ia_ / sizeof rr_ia_[0]) - 1;
  while (lo <= hi) {
    int mid = (lo + hi) / 2;
    if (ep < rr_ia_[mid]) hi = mid - 1;
    else if (ep > rr_ia_[mid]) lo = mid + 1;
    else return rr_fnp_[rr_if_[mid]];
  }
  return 0;
}""".split("\n")
        return out


i_internal_targets = set()

def main():
    import argparse
    ap = argparse.ArgumentParser(description="lift a 68020 program's Ghidra p-code to C (the rr_* ABI)")
    ap.add_argument("pcode"); ap.add_argument("outdir"); ap.add_argument("base")
    ap.add_argument("--rom", help="the program image (its extension words settle what Ghidra decodes wrongly)")
    ap.add_argument("--split", type=int, default=1, help="write the functions in N files plus a table file")
    ap.add_argument("--entry", action="append", default=[], help="an address the game calls by name (L_<addr>), function entry or not")
    args = ap.parse_args()
    funcs, ins, userops = load(args.pcode)
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import romimage
    rom = romimage.load(args.rom) if args.rom else None      # + any block the program runs from RAM (tools/lift/copies.txt)
    lf = Lifter(funcs, ins, userops, rom)
    lf.write(args.outdir, args.base, args.split, [int(x, 16) for x in args.entry])
    n = sum(len(f["addrs"]) for f in lf.funcs)
    print("lifted %d functions, %d instructions" % (len(lf.funcs), n))
    for k, v in sorted(lf.stats.items()):
        print("  %-40s %d" % (k, v))
    return 0

if __name__ == "__main__":
    sys.exit(main())
