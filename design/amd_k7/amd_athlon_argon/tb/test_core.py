#!/usr/bin/env python3
"""Tests of the integer core behind the real decoders.

usage: test_core.py SIMULATOR SEED COUNT [part ...]     parts: tables latency throughput random misses faults real
"""
import random
import re
import subprocess
import sys

import capstone
import unicorn
from unicorn import x86_const as ux

from test_decode import ROWS, make, path_of

SIM = sys.argv[1]
REGS = [ux.UC_X86_REG_EAX, ux.UC_X86_REG_ECX, ux.UC_X86_REG_EDX, ux.UC_X86_REG_EBX, ux.UC_X86_REG_ESP, ux.UC_X86_REG_EBP,
        ux.UC_X86_REG_ESI, ux.UC_X86_REG_EDI]
NAMES = ["ax", "cx", "dx", "bx", "sp", "bp", "si", "di"]
SEGS = [ux.UC_X86_REG_ES, ux.UC_X86_REG_CS, ux.UC_X86_REG_SS, ux.UC_X86_REG_DS, ux.UC_X86_REG_FS, ux.UC_X86_REG_GS]
OF, SF, ZF, AF, PF, CF = 0x800, 0x80, 0x40, 0x10, 4, 1
ALL = OF | SF | ZF | AF | PF | CF
M32, MISS, FAULT, TRACE, HOLES = 1, 2, 4, 8, 16        # flags of core.cpp
UD = b"\x0f\x0b"
h = bytes.fromhex


class Run:
    """What the simulator printed for one program."""
    def __init__(self):
        self.states, self.writes, self.trap, self.events, self.clocks = [], [], None, [], 0


def simulate(programs):
    """programs: (flags, eip, seed, count, {at: target}, six bases, bytes)."""
    text = "".join("%d %x %d %d %d %s %s %s\n" % (f, e, s, n, len(p), " ".join("%d %d" % x for x in p.items()),
                                                 " ".join(map(str, b)), c.hex()) for f, e, s, n, p, b, c in programs)
    out = subprocess.run([SIM], input=text, capture_output=True, text=True, check=True).stdout
    result, r = [], Run()
    for line in out.splitlines():
        kind, *w = line.split()
        assert kind != "!", "%s in program %d: %s" % (line, len(result), programs[len(result)])
        w = tuple(map(int, w))
        if kind == ".":
            r.clocks, r.seen = w
            result.append(r)
            r = Run()
        elif kind == "R":
            r.states.append(w)
        elif kind == "W":
            r.writes.append(w)
        elif kind == "E":
            r.trap = w
        else:
            r.events.append((kind,) + w)
    assert len(result) == len(programs), "simulator output"
    return result


def flags_of(f):
    """flags_t as EFLAGS bits"""
    return sum(b for i, b in enumerate((CF, PF, AF, ZF, SF, OF)) if f >> i & 1)


# ---------------------------------------------------------------- timing

def stages(run, eip):
    """{stage: clock} of the MacroOp of the instruction at `eip`. I and G: issue to IEU and AGU; X: result; L: loaded value;
    A: address; S: into the cache pipeline."""
    tag = next(e[2] for e in run.events if e[0] == "D" and e[3] == eip)
    first = next(e[1] for e in run.events if e[0] == "D" and e[3] == eip)
    out = {"D": first}
    for e in run.events:
        if e[0] != "D" and e[2] == tag and e[1] > first:
            out.setdefault(e[0], e[1])
    return out


def table(name, code, expect):
    """expect: one string per instruction, a column per clock, in the letters of OPT p. 228."""
    r = simulate([(M32 | TRACE, 0x1000, 1, 100, {}, [0] * 6, b"".join(code) + UD)])[0]
    at, start = 0x1000, None
    for number, (b, want) in enumerate(zip(code, expect), 1):
        s = stages(r, at)
        at += len(b)
        start = start or s["D"] - 1
        have = {}

        def put(clock, letter):
            have[clock - start] = have.get(clock - start, "") + letter
        put(s["D"], "D")
        if "G" in s:
            put(s["G"], "I"), put(s["A"], "&"), put(s["S"], "S"), put(s["S"] + 1, "A"), put(s["S"] + 2, "$")
            assert s.get("L", s["S"] + 2) == s["S"] + 2
        if "I" in s:
            put(s["I"], "I")
            for c in range(s["I"] + 1, s.get("X", s["I"] + 4) + 1):
                put(c, "E")
        want = {c: w for c, w in enumerate(want.split(), 1) if w != "."}
        assert have == want, "%s, instruction %d: %s, expected %s" % (name, number, have, want)


def test_tables(rng, count):
    """OPT tables 7 and 8, clock by clock."""
    table("OPT table 7", [h(x) for x in ("0fafc1", "46", "bff4070000", "03fb", "c1e008", "83c80f", "43", "03f2")],
          ["D I E E E E",                           # the M of the table is an E here
           ". D I E", ". D I E", ". D . I E",
           ". . D . . I E", ". . D . . . I E", ". . D . I E",
           ". . . D I E"])
    # Table 8 has the address of instruction 3 in the clock that computes its register (specification 8.2). As printed with
    # another register in instruction 1; one clock later for instructions 3 and 4 with EDX
    rest = [h(x) for x in ("8b39", "2b4214", "c1f805", "034f04", "83e31f", "8b3500f10000", "0b4c8608")]
    late = {3: "D . I &S A $I E", 4: ". D . . . . I E"}
    printed = ["D I E", "D I &S A $", "D I &S A $I E",
               ". D . . . I E", ". D . . I &S A $I E", ". D I E",
               ". . D I & S A $", ". . D . . . . I &S A $I E"]
    table("OPT table 8", [h("4d")] + rest, printed)
    table("OPT table 8 with EDX", [h("4a")] + rest, [late.get(i, p) for i, p in enumerate(printed, 1)])
    print("PASS: tables, OPT tables 7 and 8, all clocks")


def test_latency(rng, count):
    """The latency of every direct-path integer row of OPT tables 19 to 24, and when a user can start."""
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32)
    md.detail = True
    programs, info = [], []
    setup = b"".join(bytes([0xB8 + r]) + (0x00100000 + 0x1000 * r).to_bytes(4, "little") for r in range(8)) + h("90") * 24
    for row in ROWS:
        if row[3] != "-" or path_of(row, True) != "direct" or not re.fullmatch(r"\d+", row[4]) or row[0][:2] in ("9B", "90"):
            continue
        for d32 in (True, False):
            if row[5].startswith("LEA") and (not d32 or "reg16" in row[5]) or (not d32 and "16" not in row[5]) or (not d32 and row[5].startswith("J")):
                continue
            b, m = make(rng, row, d32, True, b"" if d32 else b"\x66", None if row[1][:2] == "11" or row[1] == "-" else
                        (0x43 | (rng.randrange(8) if "xxx" in row[1][3:6] else int(row[1][3:6], 2)) << 3))
            if row[5].startswith("J"):              # the jump must go to the next instruction
                if m is not None:
                    continue                        # in `random`
                size = {"E9": 4, "0F": 4}.get(row[0][:2], 1)
                b = b[:-size] + bytes(size)
            i = next(md.disasm(b, 0x1000))
            want = int(row[4])
            reg = None
            if i.operands and i.operands[0].type == capstone.x86.X86_OP_REG and i.operands[0].access & capstone.CS_AC_WRITE:
                name = i.reg_name(i.operands[0].reg)
                reg = NAMES.index(name.removeprefix("e")) if len(name) > 2 or name[1] in "xpi" else "acdb".index(name[0])
                # The merge of 8 and 16 bits takes a clock more than printed (specification 8.1)
                if i.mnemonic == "mov" and i.operands[1].type == capstone.x86.X86_OP_MEM and i.operands[0].size < 4:
                    assert want == 3
                    want = 4
            writes = (i.eflags & (capstone.x86.X86_EFLAGS_MODIFY_CF | capstone.x86.X86_EFLAGS_RESET_CF |
                                  capstone.x86.X86_EFLAGS_SET_CF)) if not row[5].startswith("J") else 0
            if i.mnemonic == "push":
                user, reg = h("85e4"), 4
            elif reg is not None:
                user = bytes([0x85, 0xC0 | reg * 9])                # TEST reg, reg
            elif writes and not (row[0][:2] in ("C0", "C1") and not b[-1] & 31):      # by 0: no flag changes
                user = h("0f92c3")                                  # SETB BL
            else:
                user = b""
            programs.append((M32 | TRACE, 0x1000, 1, 200, {}, [0] * 6, setup + b + user + UD))
            info.append((row, b, want, bool(user), i.mnemonic))
    n = 0
    for (row, b, want, user, name), r in zip(info, simulate(programs)):
        at, what = 0x1000 + len(setup), "%s: %s" % (row[5], b.hex())
        s = stages(r, at)
        start = min(s[k] for k in "IG" if k in s)
        end = max(s.get("X", 0), s.get("L", 0), s["S"] + 2 if "S" in s else 0)
        assert end - start == want, "latency %d, not %d, of %s: %s" % (end - start, want, what, s)
        if user:
            u = stages(r, at + len(b))["I"]
            first = s["X"] if name == "push" or "X" in s else s["L"]
            assert u == first and (name != "push" or u - s["I"] == 1), "user of %s starts at %d: %s" % (what, u, s)
        n += 1
    assert n > 250
    # Division (table 19). The register that a user waits for is written by a second line of microcode
    programs, want = [], []
    for op, name in ((0xF0, "div"), (0xF8, "idiv")):
        for prefix, size, clocks in ((b"\xf6", 8, 17), (b"\x66\xf7", 16, 24), (b"\xf7", 32, 40)):
            for value, reg in ((100, 0), (7, 0), (100, 2)):
                if size == 8 and reg:
                    continue
                b = prefix + bytes([op | 1])                        # by CL, CX, ECX
                code = h("b8") + value.to_bytes(4, "little") + h("ba00000000 b907000000".replace(" ", "")) + h("90") * 21 + b
                programs.append((M32 | TRACE, 0x1000, 1, 200, {}, [0] * 6, code + bytes([0x85, 0xC0 | reg * 9]) + UD))
                want.append((name, size, clocks + 2 * (name == "idiv"), 0x1000 + len(code) - len(b), len(b)))
    for (name, size, clocks, at, length), r in zip(want, simulate(programs)):
        start = stages(r, at)["I"]
        have = stages(r, at + length)["I"] - start
        assert have == clocks, "%s of %d bits: %d clocks, not %d" % (name, size, have, clocks)
    print("PASS: latency, %d forms of the direct path, %d divisions" % (n, len(want)))


def test_throughput(rng, count):
    """What the core can do per clock, and what limits it. Clocks between the 8th and the 40th of equal lines."""
    n, base = 48, h("b80000 1000 bb0010 1000".replace(" ", "")) + h("909090") * 7 + h("90")
    cases = [
            ("three operations", "40 41 42", 1), ("a chain through all pipes", "40 40 40", 3),
            ("two loads and an operation", "8b4b04 8b5308 46", 1), ("three loads", "8b4b04 8b5308 8b730c", 1.5),
            ("two loads with arithmetic", "034b04 035308 46", 1), ("three stores", "894b04 895308 89730c", 1.5),
            ("LEA in all pipes", "8d4b04 8d5308 8d730c", 1), ("a chain of LEA", "8d4004 41 42", 2),
            ("a chain of loads", "8b00 41 42", 3), ("a chain of long rotations", "c1d003 41 42", 5),
            ("multiplications", "6bca05", 1), ("a chain of multiplications", "0fafc9", 4),
            ("dependent flags", "11c0 41 42", 1), ("INC does not wait for the carry", "40 41 f8", 1),
            ("a chain of PUSH", "50 41 42", 1)]
    for name, line, want in cases:
        code = base + h(line) * n
        r = simulate([(M32 | TRACE, 0x1000, 1, 10000, {}, [0] * 6, code + UD)])[0]
        size = len(h(line))
        # The queues are full by then, so dispatch goes on as fast as the slowest unit
        at = {e[3]: e[1] for e in reversed(r.events) if e[0] == "D"}
        have = (at[0x1000 + len(base) + 44 * size] - at[0x1000 + len(base) + 32 * size]) / 12
        assert have == want, "%s: %s clocks per line, not %s" % (name, have, want)
    print("PASS: throughput, %d kinds of lines" % len(cases))


# ---------------------------------------------------------------- random programs

BLOB = bytearray(65536)
_x = 1
for _i in range(65536):
    _x = (_x * 1664525 + 1013904223) & 0xFFFFFFFF
    BLOB[_i] = _x >> 24


def page_bytes(page):
    k = page * 0x1D3 & 15
    return bytes(BLOB[k << 12:(k + 1) << 12])


def page_faults(page):
    return (page * 0x9E3779B1 & 0xFFFFFFFF) >> 28 == 0


ARITH = [r for r in ROWS if r[3] == "-" and r[0][:2] not in ("9B", "D8", "D9", "DA", "DB", "DC", "DD", "DE", "DF") and
         path_of(r, True) == "direct" and r[5][0] != "J" and not r[5].startswith(("NOP", "LEA reg16"))]
MULS = [("0F AF", "11-xxx-xxx", "v", "-", "4", "IMUL reg16/32, mreg16/32"), ("0F AF", "mm-xxx-xxx", "v", "-", "4", "IMUL reg32, mem32"),
        ("69", "11-xxx-xxx", "v", "-", "4", "IMUL reg16/32, mreg16/32, imm16/32"),
        ("6B", "11-xxx-xxx", "v", "-", "4", "IMUL reg16/32, mreg16/32, imm8")] + \
       [(c, p + "-%s-xxx" % x, "v", "-", "5", "%s %s" % (n, "mem32" if p == "mm" else "mreg")) for x, n in (("100", "MUL"), ("101", "IMUL"))
        for c, p in (("F6", "11"), ("F7", "11"), ("F7", "mm"))]
READS = re.compile(r"ADC|SBB|CMOV|SET|CMC|RCL|RCR")
DEFINE = [r for r in ARITH if re.match(r"(ADD|SUB|CMP|NEG)\b", r[5])]
KEEP = [r for r in ARITH if re.match(r"(INC|DEC|NOT|MOV|MOVZX|CLC|STC|LEA|BSWAP|PUSH)\b", r[5]) or
        re.match(r"RO[LR] \S+ 1$", r[5])]


class Builder:
    """Random programs. No instruction reads a flag that the architecture leaves undefined."""
    def __init__(self, rng, d32, mul=0.04, mem=0.5):
        self.rng, self.d, self.mul, self.mem = rng, d32, mul, mem

    def insn(self, row):
        rng = self.rng
        for _ in range(1000):
            pfx = b""
            if rng.random() < 0.15:
                pfx += b"\x66"
            if rng.random() < (0.04 if self.d else 0.3):
                pfx += b"\x67"
            if rng.random() < 0.05:
                pfx += bytes([rng.choice([0x26, 0x36, 0x3E, 0x2E] + ([] if self.d else [0x64, 0x65]))])
            if (row[5].startswith("MUL") or "mem32" in row[5]) and self.d != (0x66 not in pfx) and "mem32" in row[5]:
                continue
            d32, a32 = self.d ^ (0x66 in pfx), self.d ^ (0x67 in pfx)
            if row[2] != "v" and path_of(row, d32) == "vector" or "BSWAP" in row[5] and not d32:
                continue
            m = None
            if row[1][:2] == "mm" and rng.random() < 0.9:           # a register and 8 bits: addresses meet again
                reg = rng.randrange(8) if row[1][3:6] == "xxx" else int(row[1][3:6], 2)
                m = 0x40 | reg << 3 | rng.randrange(8)
            b, _ = make(rng, row, d32, a32, pfx, m)
            return b
        raise AssertionError(row)

    def unit(self):
        """Bytes; or a jump that still needs its target: bytes before, opcode bytes; or bytes with a branch inside: end, target, None."""
        rng = self.rng
        x = rng.random()
        if x < self.mul:
            return self.insn(rng.choice(MULS))
        if self.mem > 0.5 and x > 0.98:                 # a loaded value is stored
            r, p = rng.randrange(8), b"" if self.d else b"\x67"
            a, c = rng.choice([0, 1, 2, 3, 5, 6, 7]), rng.choice([0, 1, 2, 3, 5, 6, 7])
            return p + bytes([0x8B, 0x40 | r << 3 | a]) + rng.randbytes(1) + p + bytes([0x89, 0x40 | r << 3 | c]) + rng.randbytes(1)
        if x < 0.55:
            while True:
                row = rng.choice(ARITH)
                if "mem" in row[5] and rng.random() > self.mem or READS.match(row[5]):
                    continue
                return self.insn(row)
        flags = self.insn(rng.choice(DEFINE)) + b"".join(self.insn(rng.choice(KEEP)) for _ in range(rng.choice([0, 0, 1, 2, 3])))
        if x < 0.8:
            return flags + self.insn(rng.choice([r for r in ARITH if READS.match(r[5])]))
        if x < 0.85:
            return b"", rng.choice([b"\xeb", b"\xe9"])
        if x < 0.88:                                    # MOV reg, target; JMP reg. With 16 bits the upper half does not count
            r = rng.choice([0, 1, 2, 3, 6, 7])
            return (b"" if self.d else b"\x66") + bytes([0xB8 + r]), bytes([0xFF, 0xE0 + r])
        cc = rng.randrange(16)
        if x < 0.93:                                    # the flags are read behind the branch, on both ways
            over = b"".join(self.insn(rng.choice(rng.choice([KEEP, DEFINE]))) for _ in range(rng.choice([1, 1, 2, 3, 6])))
            back = self.insn(rng.choice([r for r in ARITH if READS.match(r[5])]))
            return flags + bytes([0x70 + cc, len(over)]) + over + back, len(flags) + 1, len(flags) + 2 + len(over), None
        return flags, rng.choice([bytes([0x70 + cc]), bytes([0x0F, 0x80 + cc])])

    def program(self, units, base):
        """Bytes, starts of instructions behind jumps, predictions {at: target}."""
        rng = self.rng
        parts = [self.unit() for _ in range(units)]
        long_ = 4 if self.d else 2

        def size(p):
            if isinstance(p, bytes):
                return len(p)
            if len(p) == 4:
                return len(p[0])
            if p[1][:1] == b"\xff":
                return len(p[0]) + 6
            return len(p[0]) + len(p[1]) + (1 if p[1][0] == 0xEB or 0x70 <= p[1][0] < 0x80 else long_)
        at = [0]
        for p in parts:
            at.append(at[-1] + size(p))
        out, pred = b"", {}
        for i, p in enumerate(parts):
            if isinstance(p, bytes):
                out += p
                continue
            if len(p) == 4:
                out += p[0]
                if rng.random() < 0.5:
                    pred[at[i] + p[1]] = at[i] + p[2]
                continue
            goal = at[min(rng.randrange(i + 1, i + 6), units)] if rng.random() < 0.8 else at[rng.randrange(max(0, i - 8), i + 1)]
            if p[1][:1] == b"\xff":
                out += p[0] + ((base + goal) & 0xFFFFFFFF | (0 if self.d else rng.getrandbits(16) << 16)).to_bytes(4, "little") + p[1]
            else:
                n = at[i + 1] - at[i] - len(p[0]) - len(p[1])
                off = goal - at[i + 1]
                if not -1 << 8 * n - 1 <= off < 1 << 8 * n - 1:
                    off, goal = 0, at[i + 1]
                out += p[0] + p[1] + off.to_bytes(n, "little", signed=True)
            x = rng.random()
            if x < 0.45:
                pred[at[i + 1] - 1] = goal
            elif x < 0.55:
                pred[at[i + 1] - 1] = at[rng.randrange(units + 1)]
        assert len(out) == at[-1]
        return out + UD, pred


# Situations that tb_core.sv reports, and the parts that must reach them
SEEN = [("the ICU is full", "misses"), ("queue 0 is full", "random misses"), ("queue 1 is full", "random misses"),
        ("queue 2 is full", "random misses"), ("LS1 is full", "misses"), ("wrong branch at place 0", "random misses faults real"),
        ("wrong branch at place 1", "random misses faults real"), ("wrong branch at place 2", "random misses faults real"),
        ("two wrong branches in one clock", "random misses"), ("retirement up to a fault", "faults"),
        ("fault and wrong branch in one clock", "faults"), ("arithmetic with the data of a miss", "misses faults real"),
        ("address with the data of a miss", "misses"), ("store with the data of a miss", "misses"),
        ("a multiplication is removed", "random misses"), ("a multiplication takes a result bus", "random misses"),
        ("two misses in one clock", "misses"), ("recovery at once", "random"), ("three retire", "random misses faults real"),
        ("a multiplication with two results", "random misses"), ("arithmetic takes the way to the store unit", "random misses"),
        ("a load is removed in $", "misses"), ("two addresses with a segment base", "real")]


class Oracle:
    """Unicorn, one instruction at a time."""
    def __init__(self, d32):
        self.d = d32
        self.uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_32 if d32 else unicorn.UC_MODE_16)
        self.uc.hook_add(unicorn.UC_HOOK_MEM_UNMAPPED, self.unmapped)
        self.uc.hook_add(unicorn.UC_HOOK_MEM_WRITE, self.write)
        self.uc.hook_add(unicorn.UC_HOOK_MEM_READ, self.read)
        self.md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32 if d32 else capstone.CS_MODE_16)
        self.md.detail = True

    def unmapped(self, uc, kind, addr, n, value, x):
        for page in {addr >> 12, (addr + n - 1 & 0xFFFFFFFF) >> 12}:
            if page not in self.pages:
                self.pages.add(page)
                uc.mem_map(page << 12, 4096)
                uc.mem_write(page << 12, page_bytes(page))
        return True

    def touch(self, addr, n):
        # Not for this comparison: the code itself, the end of memory or of a segment
        if self.code[0] - 64 < addr < self.code[1] + 64 or addr + n > 0xFFFFFFFF or (not self.d and addr > 0xFFFF0):
            self.stop = True
        for page in {addr >> 12, (addr + n - 1 & 0xFFFFFFFF) >> 12}:
            self.fault = self.fault or (self.faults and page_faults(page))

    def write(self, uc, kind, addr, n, value, x):
        self.touch(addr, n)
        self.writes.append((addr, n, value & (1 << 8 * n) - 1))

    def read(self, uc, kind, addr, n, value, x):
        self.touch(addr, n)

    def run(self, code, eip, linear, faults, limit, sels):
        """States after 0, 1, ... instructions with the mask of defined flags; writes with the instruction's number;
        True at the end if the last instruction faults."""
        uc = self.uc
        self.pages, self.faults, self.code = set(), faults, (linear, linear + len(code))
        for page in range(linear >> 12, (linear + len(code) >> 12) + 1):
            self.pages.add(page)
            uc.mem_map(page << 12, 4096)
            uc.mem_write(page << 12, page_bytes(page))
        uc.mem_write(linear, code)
        for r in REGS:
            uc.reg_write(r, 0)
        if not self.d:
            for r, v in zip(SEGS, sels):
                uc.reg_write(r, v)
        uc.reg_write(ux.UC_X86_REG_EFLAGS, 2)
        states, writes, undef, fault = [(eip, [0] * 8, 0, ALL)], [], 0, False
        while len(states) <= limit:
            off = eip - states[0][0]
            if code[off:off + 2] == UD:
                break
            i = next(self.md.disasm(code[off:off + 15], eip))
            self.stop = self.fault = False
            self.writes = []
            cl = uc.reg_read(ux.UC_X86_REG_CL) & 31
            if not self.d and i.operands and any(o.type == capstone.x86.X86_OP_MEM for o in i.operands) and self.wraps(i):
                break
            uc.emu_start(eip if self.d else linear + off, 0xFFFFFFFF, count=1)
            if self.stop:
                break
            if self.fault:
                fault = True
                break
            eip = uc.reg_read(ux.UC_X86_REG_EIP)
            undef = self.undefined(i, cl, undef)
            states.append((eip, [uc.reg_read(r) for r in REGS], uc.reg_read(ux.UC_X86_REG_EFLAGS) & ALL, ALL & ~undef))
            writes += [(len(states) - 1,) + w for w in self.writes]
        for page in self.pages:
            uc.mem_unmap(page << 12, 4096)
        return states, writes, fault

    def wraps(self, i):
        """An operand at the end of a 64-Kbyte segment, or beyond it."""
        for o in i.operands:
            if o.type == capstone.x86.X86_OP_MEM:
                get = lambda r: self.uc.reg_read(getattr(ux, "UC_X86_REG_" + i.reg_name(r).upper())) if r else 0
                ea = get(o.mem.base) + get(o.mem.index) * o.mem.scale + o.mem.disp
                ea &= 0xFFFFFFFF if i.addr_size == 4 else 0xFFFF
                if ea > 0xFFF8:
                    return i.mnemonic != "lea"
        return False

    @staticmethod
    def undefined(i, cl, undef):
        name = i.mnemonic
        if name in ("and", "or", "xor", "test"):
            return AF
        if name in ("add", "adc", "sub", "sbb", "cmp", "neg"):
            return 0
        if name in ("inc", "dec"):
            return undef & CF
        if name in ("clc", "stc", "cmc"):
            return undef & ~CF
        if name == "bt":
            return OF | SF | AF | PF | ZF
        if name in ("mul", "imul"):
            return SF | ZF | AF | PF
        if name in ("shl", "sal", "shr", "sar", "rol", "ror", "rcl", "rcr"):
            o = i.operands[1] if len(i.operands) > 1 else None
            n = 1 if o is None else cl if o.type == capstone.x86.X86_OP_REG else o.imm & 31
            if n == 0:
                return undef
            u = undef & ~(CF | OF) if name[0] == "r" else AF
            if n > 1:
                u |= OF
            if name[0] == "s" and name != "sar" and n > 8 * i.operands[0].size:
                u |= CF
            return u
        return undef


def random_part(rng, count, flags, d32, name, mul=0.04, mem=0.5):
    oracle, programs, info = Oracle(d32), [], []
    used = set()
    while len(programs) < count:
        build = Builder(rng, d32, mul, mem)
        eip = rng.randrange(0x10000000, 0xE0000000) if d32 else rng.randrange(0x100, 0x8000)
        near = rng.getrandbits(32)
        start = b""
        for r in rng.sample(range(8), 8):           # most registers point to one area
            v = rng.choice([near + rng.randrange(-64, 64), near + rng.randrange(-64, 64), rng.getrandbits(32), rng.getrandbits(5)])
            start += (b"" if d32 else b"\x66") + bytes([0xB8 + r]) + (v & (0xFFFFFFFF if d32 else 0x7FFF)).to_bytes(4, "little")
        body, pred = build.program(rng.randrange(8, 60), eip + len(start))
        code = start + body
        pred = {a + len(start): t + len(start) for a, t in pred.items()}
        sels = [rng.randrange(0x1000, 0xE000) for _ in range(6)]
        sels[1] = 0
        if not d32 and rng.random() < 0.3:
            sels[3] = 0
        states, writes, fault = oracle.run(code, eip, eip, flags & FAULT, 400, sels)
        n = len(states) - 1
        if n < 9:
            continue
        used |= {0}
        bases = [0] * 6 if d32 else [s << 4 for s in sels]
        programs.append((flags | d32, eip, rng.randrange(1 << 30), 100000 if fault else n, pred, bases, code))
        info.append((states, writes, fault))
    total, faults, clocks, lines, seen = 0, 0, 0, [0] * 4, 0
    for p, (states, writes, fault), r in zip(programs, info, simulate(programs)):
        what = "program at %x, flags %d, seed %d, predictions %s: %s" % (p[1], p[0], p[2], p[4], p[6].hex())

        def near(n):                            # the last instructions before state n
            return "\n" + "\n".join("%x %s %s" % (e, " ".join(next(oracle.md.disasm_lite(p[6][e - p[1]:e - p[1] + 15], e))[2:]),
                                                 " ".join("%x" % v for v in g)) for e, g, *_ in states[max(0, n - 6):n])
        last = 0
        for n, eip, *regs, f in r.states:
            if n >= len(states):
                assert not fault, "went on behind a fault, " + what
                break
            want = states[n]
            assert (eip, regs) == (want[0], want[1]), "after %d instructions: EIP %x %s\nUnicorn %x %s\n%s" % (
                n, eip, ["%x" % v for v in regs], want[0], ["%x" % v for v in want[1]], what + near(n))
            assert flags_of(f) & want[3] == want[2] & want[3], "after %d instructions: flags %x, Unicorn %x of %x, %s" % (
                n, flags_of(f), want[2], want[3], what + near(n))
            lines[n - last] += 1
            last = n
        assert last >= len(states) - 1 - (2 if not fault else 0), "only %d of %d instructions, %s, %s" % (
            last, len(states) - 1, r.trap, what + near(last + 3))
        mine = r.writes
        if fault:
            assert r.trap == (5, states[-1][0]) and last == len(states) - 1, "exception %s, %s" % (r.trap, what)
            assert mine == [w[1:] for w in writes], "stores before a fault, " + what
            faults += 1
        else:
            want = [w[1:] for w in writes if w[0] <= last]
            assert mine[:len(want)] == want, "stores, " + what
        total += last
        clocks += r.clocks
        seen |= r.seen
    missing = [s for i, s in enumerate(SEEN) if not seen >> i & 1 and name in s[1]]
    assert not missing or count < 300, "%s never reached: %s" % (name, missing)
    assert not flags & FAULT or faults > count // 5
    print("PASS: %s, %d programs, %d instructions, %.2f per clock, lines of 1, 2, 3: %d, %d, %d, %d faults" % (
        name, count, total, total / clocks, *lines[1:], faults))


def test_random(rng, count):
    """Hits only, every result bus and queue as busy as possible."""
    random_part(rng, count, 0, 1, "random")


def test_misses(rng, count):
    """Loads that miss or wait for older stores; the fetch stops now and then."""
    random_part(rng, count, MISS | HOLES, 1, "misses", mul=0.1, mem=0.8)


def test_faults(rng, count):
    """Loads and stores that fault: everything before is complete, nothing behind leaves a trace."""
    random_part(rng, count, MISS | FAULT, 1, "faults", mem=0.8)


def test_real(rng, count):
    """16-bit code with segment bases."""
    random_part(rng, count, MISS, 0, "real")


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    for part in sys.argv[4:] or "tables latency throughput random misses faults real".split():
        globals()["test_" + part](random.Random("%d %s" % (seed, part)), count)


if __name__ == "__main__":
    main()
