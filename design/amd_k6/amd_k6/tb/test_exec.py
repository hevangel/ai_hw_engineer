#!/usr/bin/env python3
"""Tests of scheduler, register units and branch unit.

usage: test_exec.py SIMULATOR SEED COUNT [part ...]     parts: timing stream units ops
"""
import random
import subprocess
import sys
import tempfile

import unicorn
from unicorn import x86_const as ux

import risc86
from risc86 import Machine, Op
from test_decode import M8, REGS, SEGS, SPACE, Reference, random_instruction

SIM = sys.argv[1]
FILL = bytearray(random.Random(5).randbytes(SPACE))
FILL[0x2F00:0x3100] = bytes(0x200)              # small addresses for the pointers of AMD's samples
FILL[0xF100:0xF104] = FILL[0x2000:0x2004] = bytes(4)
FILL = bytes(FILL)
E_BITS = {risc86.CF: 4, risc86.PF: 8, risc86.AF: 16, risc86.ZF: 32, risc86.SF: 64, risc86.OF: 128,
          risc86.EZF: 2, risc86.ECF: 1}


def pack(flags):
    return sum(b for f, b in E_BITS.items() if flags & f)


def unpack(status):
    return sum(f for f, b in E_BITS.items() if status & b)


def simulate(programs):
    """A program is its input lines; returns the output lines, split into words, of each."""
    with tempfile.NamedTemporaryFile() as image:
        image.write(FILL)
        image.flush()
        out = subprocess.run([SIM, image.name], input="".join(programs), capture_output=True, text=True,
                             check=True).stdout
    result = [[]]
    for line in out.splitlines():
        result[-1].append(line.split())
        if line[0] == ".":
            result.append([])
    assert not result.pop() and len(result) == len(programs), "simulator output"
    return result


def head(mode, seed, eip, count, regs, flags, bases):
    regs = list(regs) + [0] * (24 - len(regs))
    return "P%x %x %x %x\nR%s %x\nS%s\n" % (
        mode, seed, eip, count, " ".join("%x" % r for r in regs), pack(flags), " ".join("%x" % b for b in bases))


# ---- operations --------------------------------------------------------------------------------

T0 = 15
NOP = 3 << 36 | T0 << 16, 0


def limm(dst, val):
    return 3 << 36 | (val >> 16) << 20 | dst << 16 | val & 0xFFFF, val


def reg(typ, dst, src1, src2=None, imm=None, size=4, stat=None, ext=0, x=False):
    """stat: status groups to change. imm: signed 8 bits, or any value."""
    op = typ << 30 | (ext if stat is None else stat) << 26 | x << 25 | (size >> 1) << 22 | dst << 17 | src1 << 12
    op |= (stat is not None) << 9
    if imm is None:
        return op | src2, 0
    if -128 <= imm < 128:
        return op | 1 << 8 | imm & 0xFF, 0
    return op | 1 << 8 | 1 << 10, imm & 0xFFFFFFFF


def mem(typ, data, base=T0, index=T0, scale=0, disp=0, size=4, seg=3):
    return (1 << 36 | typ << 32 | scale << 30 | seg << 26 | 2 << 24 | (size >> 1) << 22 | data << 17 | 1 << 16
            | base << 12 | index, disp & 0xFFFFFFFF)


def brcond(cc):
    return 5 << 35 | cc << 26, 0


def groups_text(groups):
    """groups: (from the ROM, where a wrong branch goes, operations)"""
    return "".join("G%x %x %s\n" % (emc, alt, " ".join("%x:%x" % o for o in (list(ops) + [NOP] * 4)[:4]))
                   for emc, alt, ops in groups)


ADD, OR, ADC, SBB, AND, SUB, XOR = 0, 2, 4, 6, 8, 10, 12
SLL, SRL, SLC, SRC, SRA, SLD, RLD, SRD, RRD = 0x10, 0x12, 0x14, 0x16, 0x1A, 0x1C, 0x1D, 0x1E, 0x1F
SEXT, ZEXT, RDFLGS, MOVCC = 0x22, 0x23, 0x24, 0x26
MUL1S, MUL1U, MULEH, MULEL, DIV1, DIV2, DIVER, DIVEQ = range(0x28, 0x30)
RDSR, BSWAP, WRX, DAA, DAS, AAA, AAS, WRSR, WRIP = 0x30, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x3A, 0x3E


# ---- AMD's sample tables, clock by clock -------------------------------------------------------

EAX, ECX, EDX, EBX, ESP, EBP, ESI, EDI = range(8)
# Stage names of OPT; "D" is the clock of decoding
SAMPLES = [
    ("OPT table 2", None, [
        (0, 0, [reg(MUL1S, T0, EAX, EBX, x=True), reg(MULEL, EAX, T0, T0, stat=5, x=True), reg(MULEH, 8, T0, T0, x=True)]),
        (0, 0, [reg(ADD, ESI, ESI, imm=1, stat=6), limm(EDI, 0x7F4)]),
        (0, 0, [reg(SLL, EAX, EAX, imm=8, stat=7, x=True), reg(OR, EAX, EAX, imm=15, stat=7)]),
        (0, 0, [reg(ADD, ESI, ESI, EDX, stat=7), reg(SUB, EDI, EDI, ECX, stat=7)])],
     # The first decode clock of the vector decoded IMUL is not part of this test
     {(0, 0): "2 D IX OX EX1", (0, 1): "4 IX OX EX1", (0, 2): "5 IX OX EX1",
      (1, 0): "3 D IY OY EY1", (2, 0): "4 D . IX OX EX1", (2, 1): "4 D IY OY IX OX EX1",
      (3, 0): "5 D IY OY EY1", (3, 1): "5 D . IY OY EY1"}),
    ("OPT table 3", "4A 8B39 2B4214 C1F805 034F04 81E31F000000 8B3500F10000 0B4C8608", None,
     {(0, 0): "1 D IX OX EX1", (0, 1): "1 D IL OL EL1 EL2",
      (3, 0): "2 D IL OL EL1 EL2", (3, 1): "3 IX OX IX OX EX1", (3, 2): "2 D . IX OX IX OX EX1",
      (9, 0): "3 D IL OL EL1 EL2", (9, 1): "4 IY OY IY OY EY1", (9, 2): "3 D . IY OY EY1",
      (18, 0): "4 D IL OL EL1 EL2", (18, 1): "4 D . IL OL OL EL1 EL2", (18, 2): "7 IX OX IX OX EX1"}),
    # Specification C11: AMD prints two stores in stage 2 in clock 8, and a LEA in
    # stage 1 in the clock in which its operand is computed. The rows of
    # instructions 4 to 6 here are what the text and the other rows ask for.
    ("OPT table 4", "8B15008F00A0 83421007 2B4210 50 8D5C8103 89DF", None,
     {(0, 0): "1 D IL OL EL1 EL2",
      (6, 0): "2 D IL OL OL EL1 EL2", (6, 1): "3 IX OX IX OX OX EX1", (6, 2): "3 IS OS OS ES1 ES2 ES2",
      (10, 0): "3 D IL IL OL EL1 EL2 EL2", (10, 1): "4 IX OX IX IX OX OX EX1",
      (10, 2): "3 D IS IS OS ES1 ES1 ES2 ES2",
      (14, 0): "4 D . IS OS OS OS OS ES1 ES2", (14, 1): "4 D IY OY IY OY IX OX OX EX1"}),
    # OPT table 1: MMX multiplications take two clocks, one can start each clock. PMULLW, a PADDW
    # that waits for it, PMULHW, PSRLQ, PMADDWD. OPT table 5 has a second multimedia pipe, which only later K6 have (C2)
    ("MMX latencies", "0FD5C1 0FFDD0 0FE5DC 0F73D501 0FF5F7 0F6FF2", None,
     {(0, 0): "1 IX OX EX1 EX2", (3, 0): "2 IX OX OX EX1", (6, 0): "3 IX IX OX EX1 EX2",
      (9, 0): "5 IX OX EX1", (13, 0): "6 IX OX EX1 EX2",
      (16, 0): "7 IX OX EX1"}),
]
if M8:
    SAMPLES[-1:] = [
        # Specification C204: with a displacement of 0 in instruction 4, which has no predecode bits otherwise
        ("OPT table 5", "0FEDC4 0FEDCD 0F71E003 0F6F541800 0FDBC3 0FD55708 0F7F542404 01CB 0FD5F7 0FF5D6", None,
         {(0, 0): "1 D IX OX EX1", (0, 1): "1 D IY OY EY1",
          (6, 0): "2 D IX OX EX1", (6, 1): "2 D IL OL EL1 EL2",
          (15, 0): "3 D IX OX EX1", (15, 1): "3 D IL OL EL1 EL2", (15, 2): "4 IY OY IX OX EX1 EX2",
          (22, 0): "4 D IS OS ES1 ES2 ES2", (22, 1): "4 D IX OX EX1",
          (29, 0): "5 D IY OY EY1 EY1 EY2", (29, 1): "5 D . IX OX OX OX EX1 EX2"}),
    ]


def test_timing(rng, count):
    programs = []
    for name, code, groups, _ in SAMPLES:
        regs = [0x100, 0x2000, 0x3000, 0x40, 0x8000, 0x5000, 0x6000, 0x7000]
        mode = 0x60 | (3 if code else 16)
        # Table 4 loads a pointer first; it lies behind the code
        base = (0x1001 + len((code or "").replace(" ", "")) // 2 - 0xA0008F00) & 0xFFFFFFFF
        pointer = (0x3000 - 16 - base & 0xFFFFFFFF).to_bytes(4, "little").hex()
        text = head(mode, 1, 0x1000 if code else 0, 100, regs, 2,
                    [0, 0, 0, base if "table 4" in name else 0] + [0] * 12)
        programs.append(text + ("C%sF4%s\n" % (code.replace(" ", ""), pointer) if code else groups_text(groups)) + "E\n")
    bad = rows = 0
    for (name, code, _, want), lines in zip(SAMPLES, simulate(programs)):
        # Clock numbers so that the first operation is issued as printed
        seen = {}
        for w in lines:
            if w[0] != "t":
                continue
            for entry in w[2:]:
                key, stage = (int(x, 16) for x in entry.split(":"))
                state, x = stage & 15, "X" if stage & 16 else "Y"
                pc = (key >> 2) - (0x1000 if code else 0)
                seen.setdefault((pc, key & 3), []).append(
                    (int(w[1], 16), "IX" if stage & 0x80 else "IY" if stage & 0x40 else "I" if stage & 0x20 else
                     {0: ".", 1: "O" + x, 3: "E%s1" % x, 7: "E%s2" % x, 15: ""}[state]))
        base = None
        for key, row in want.items():
            rows += 1
            first, *stages = row.split()
            first = int(first)
            unit = next(s for s in stages if s[0] in "IO")[1]
            if stages[0] == "D":
                stages, first = stages[1:], first + 1
            got = [(c, s) for c, s in seen.get(key, []) if s]
            while got and got[0][1] == "." and stages[0] != ".":
                got.pop(0)
            if base is None:
                base = got[0][0] - first
            names = [s if s == "." or unit in "XY" else s[0] + unit + (s[-1] if s[0] == "E" else "") for _, s in got]
            if names != stages or got[0][0] - base != first:
                bad += 1
                print("timing: %s, operation %s: from clock %d %s, expected from %d %s" % (
                    name, key, got[0][0] - base if got else -1, " ".join(names), first, " ".join(stages)))
    print("timing: %d operations of %d samples, %d wrong" % (rows, len(SAMPLES), bad))
    return bad


# ---- x86 programs against Unicorn --------------------------------------------------------------

def outside(rng, d):
    """mod r/m with a displacement beyond the memory: a fault. 16-bit code cannot do that."""
    return bytes([5 | rng.randrange(8) << 3]) + (0x1800000 + rng.randrange(1 << 20)).to_bytes(4, "little")


def tight_snippet(rng, d):
    """What random code has too rarely: bytes of two writers, right behind each other,
    a load that takes the data of a store just made, and a fault next to them."""
    r = rng.randrange(4)
    fault = d and rng.random() < 0.3
    where = outside(rng, d) if fault else bytes([4 | r << 3, 0x25 if d else 0]) + (
        rng.randrange(0x9000).to_bytes(4, "little")) if d else bytes([6 | r << 3]) + rng.randrange(0x9000).to_bytes(2, "little")
    full = bytes([rng.choice([0x40, 0x48, 0x50]) | r])
    k = rng.randrange(4)
    if k == 0:      # XOR or MOV r8, memory; then the whole register or LOOP
        if fault:
            where = bytes([where[0] & 0xC7 | r << 3]) + where[1:]
        return [bytes([rng.choice([0x32, 0x8A])]) + where, b"\xe2" if rng.random() < 0.5 else full]
    if k == 1:      # change r8, then ADC (K6-2: ADD, as its ADC needs the ROM) with the whole register
        return [bytes([0x80, 0xC0 | r, rng.randrange(256)]), bytes([0x03 if M8 else 0x13, 0xC0 | r << 3 | rng.randrange(4)]), full]
    if k == 2:      # push, pop, store
        return [bytes([0x50 | r]), bytes([0x58 | rng.randrange(8)]), bytes([0x89]) + where]
    return [bytes([0x89]) + where, bytes([0x8B]) + where, full]


def program(rng, d):
    """Instructions that need no ROM, with forward branches, and HLT at the end."""
    parts, branches = [], []
    tight = 0.4 if rng.random() < 0.4 else 0.03
    for _ in range(rng.randrange(6, 40)):
        if rng.random() < tight:
            for part in tight_snippet(rng, d):
                if part == b"\xe2":
                    branches.append((len(parts), 2))
                parts.append(part)
        elif rng.random() < 0.18:
            k = rng.randrange(5)
            branches.append((len(parts), k))
            parts.append([bytes([rng.randrange(0x70, 0x80)]), bytes([0x0F, rng.randrange(0x80, 0x90)]),
                          b"\xe2", b"\xeb", b"\xe8"][k])
        else:
            parts.append(random_instruction(rng, d))
    parts.append(b"\xf4")
    size = [len(p) for p in parts]
    for i, k in branches:
        size[i] += 1 if k in (0, 2, 3) else 4 if d else 2
    for i, k in branches:
        n = size[i] - len(parts[i])
        to = rng.randrange(i + 1, min(i + 7, len(parts)))
        while sum(size[i + 1:to]) > 127:
            to -= 1
        parts[i] += sum(size[i + 1:to]).to_bytes(n, "little")
    return b"".join(parts)


def test_stream(rng, count):
    refs = [Reference(d, FILL) for d in (0, 1)]
    programs, info = [], []
    for _ in range(count):
        d = rng.randrange(2)
        code = program(rng, d)
        eip = 0x4000 + rng.randrange(64)
        flags = (rng.getrandbits(12) & 0x8D5 | 2) | (0x400 if rng.random() < 0.3 else 0)
        sel = [0] * 6 if d else [rng.randrange(0x1000, 0x9000) for _ in range(6)]
        if d:
            sel = [refs[1].uc.reg_read(s) for s in SEGS]
        bases = [0 if d else s << 4 for s in sel] + [0] * 10
        regs = [rng.choice([rng.getrandbits(32) & 0x3FFFF, rng.getrandbits(32) & 0xFFFFFF, 0, 1]) for _ in range(8)]
        regs[4] = rng.randrange(0x1000, 0x8000) * 2 if not d else rng.randrange(0x200000, 0x300000)
        mode = d * 3 | (4 if flags & 0x400 else 0) | rng.choice([0, 0, 0, 8, 64])
        programs.append(head(mode, rng.getrandbits(31), eip, 1000, regs + sel, flags, bases) + "C%s\nE\n" % code.hex())
        info.append((d, code, eip, flags, sel, bases, regs))
    wrong = instrs = faults = clocks = skipped = 0
    for (d, code, eip, flags, sel, bases, regs), lines in zip(info, simulate(programs)):
        ref, cs = refs[d], bases[1]
        ref.start(regs, flags, sel, cs + eip, code)
        mask = 0xFFFFFFFF if d else 0xFFFF
        pc, writes, message = eip, {}, None
        faulted = False
        kept = regs, flags & 0x8D5
        clocks += int(lines[-1][1], 16)

        def step():
            """Runs one instruction; False if it left the memory."""
            nonlocal pc
            try:
                ref.run(cs + pc, 1)
            except unicorn.UcError:
                return False
            pc = ref.uc.reg_read(ux.UC_X86_REG_EIP) & mask
            return True

        for w in lines:
            if w[0] == "w":
                a, n, v = (int(x, 16) for x in w[1:])
                for i in range(n):
                    writes[a + i] = v >> (8 * i) & 0xFF
            elif w[0] == "c":
                v = [int(x, 16) for x in w[1:]]
                if v[0] and v[1] != pc:
                    message = "commit at %x, Unicorn at %x" % (v[1], pc)
                    break
                ok = all([step() for _ in range(v[0])])
                instrs += v[0]
                if not ok:
                    message = "Unicorn faults at %x" % pc
                    break
                want = [ref.uc.reg_read(r) for r in REGS]
                f = ref.uc.reg_read(ux.UC_X86_REG_EFLAGS) & 0x8D5
                kept = want, f
                if v[3:] != want:
                    message = "registers after %x: %s, Unicorn %s" % (v[1], w[4:], ["%x" % x for x in want])
                elif unpack(v[2]) & 0x8D5 != f:
                    message = "flags after %x: %x, Unicorn %x" % (v[1], unpack(v[2]) & 0x8D5, f)
                elif any(a < SPACE and ref.uc.mem_read(a, 1)[0] != b for a, b in writes.items()):
                    message = "memory after %x" % v[1]
                if any(cs + eip <= a < cs + eip + len(code) + 64 for a in writes):
                    skipped += 1                        # it wrote over its own code
                    message = None
                    break
                if message:
                    break
            elif w[0] == "x":
                faults += 1
                faulted = True
                if int(w[1], 16) != pc:
                    message = "fault at %s, Unicorn at %x" % (w[1], pc)
                elif step():
                    message = "fault at %s, not in Unicorn" % w[1]
            elif w[0] == "." and faulted:
                v = [int(x, 16) for x in w[1:]]
                if v[3:11] != kept[0] or unpack(v[2]) & 0x8D5 != kept[1]:
                    message = "the faulting instruction at %x changed something: %s" % (pc, w[4:12])
            elif w[0] == "v":
                if int(w[1], 16) != pc or ref.uc.mem_read(cs + pc, 1) != b"\xf4":
                    message = "stopped at %s, Unicorn at %x" % (w[1], pc)
            elif w[0] == "hang":
                message = "hang"
        if message:
            wrong += 1
            if wrong < 8:
                print("stream: D=%d EIP=%x %s: %s" % (d, eip, code.hex(), message))
        ref.restore()
    print("stream: %d programs, %d instructions in %d clocks, %d faults, %d wrote over their code, %d wrong" % (
        count, instrs, clocks, faults, skipped, wrong))
    return wrong


# ---- operations of unit X as microcode will use them, against Unicorn --------------------------

def unit_cases(rng):
    """(x86 instruction, groups, flags to compare). Operands: EAX, EBX, ECX, EDX."""
    ALL = 0x8D5
    for size in (1, 2, 4):
        pre = b"\x66" if size == 2 else b""
        w = int(size > 1)
        n = rng.choice([0, 1, 1, rng.randrange(32), rng.randrange(256)])
        bits = 8 * size
        for ext, typ in ((0, RLD), (1, RRD), (2, SLC), (3, SRC), (4, SLL), (5, SRL), (7, SRA)):
            stat = 7 if ext > 3 else 5
            # AMD and Intel leave OF undefined for distances other than 1
            care = ALL if n & 31 == 1 else ALL & ~0x800
            if ext > 3 and n & 31:
                care &= ~0x10
                if n & 31 > bits:
                    care &= ~1
            code = pre + bytes([0xC0 | w, 0xC0 | ext << 3 | 3, n])
            yield code, [[reg(typ, EBX, EBX, imm=n if n < 128 else n - 256, size=size, stat=stat, x=True)]], care
            yield pre + bytes([0xD2 | w, 0xC0 | ext << 3 | 3]), [
                [reg(typ, EBX, EBX, ECX, size=size, stat=stat, x=True)]], "count"
        if size > 1:
            for op, typ in ((0xA4, SLD), (0xAC, SRD)):
                k = rng.randrange(bits)
                yield pre + bytes([0x0F, op, 0xC3, k]), [
                    [reg(WRX, T0, T0, EAX, size=size, x=True), reg(typ, EBX, EBX, imm=k, size=size, stat=7, x=True)]
                ], ALL & ~0x10 if k == 1 else ALL & ~0x810
            cc = rng.randrange(16)
            yield pre + bytes([0x0F, 0x40 | cc, 0xD8]), [
                [reg(MOVCC | cc & 1, EBX, EBX, EAX, size=size, ext=8 | cc >> 1, x=True)]], ALL
            yield pre + bytes([0x0F, 0xAF, 0xD8]), [
                [reg(MUL1S, T0, EBX, EAX, size=size, x=True), reg(MULEL, EBX, T0, T0, size=size, stat=5, x=True)]], 0x801
        lo, hi = (EAX, EDX) if size > 1 else (0, 4)
        for ext, typ in ((4, MUL1U), (5, MUL1S)):
            yield pre + bytes([0xF6 | w, 0xC3 | ext << 3]), [
                [reg(typ, T0, 0, EBX, size=size, x=True), reg(MULEL, lo, T0, T0, size=size, stat=5, x=True),
                 reg(MULEH, hi, T0, T0, size=size, x=True)]], 0x801
        steps = [reg(DIV2, T0, T0, T0, size=size, x=True)] * (bits // 2)
        yield pre + bytes([0xF6 | w, 0xF3]), [
            [reg(WRX, T0, T0, lo, size=size, x=True), reg(DIV1, T0, hi, EBX, size=size, stat=8, x=True)],
            [brcond(3)]] + [steps[i:i + 4] for i in range(0, bits // 2, 4)] + [
            [reg(DIVEQ, lo, T0, T0, size=size, x=True), reg(DIVER, hi, T0, T0, size=size, x=True)]], 0
    for op, typ in ((0x27, DAA), (0x2F, DAS), (0x37, AAA), (0x3F, AAS)):
        yield bytes([op]), [[reg(typ, EAX, EAX, T0, size=2, stat=3, x=True)]], 0x11 if op & 16 else 0xD5
    cc = rng.randrange(16)
    yield bytes([0x0F, 0x90 | cc, 0xC3]), [
        [limm(8, 1), reg(MOVCC | cc & 1, EBX, T0, 8, size=1, ext=8 | cc >> 1, x=True)]], ALL
    yield b"\x9f", [[reg(RDFLGS, 8, T0, T0, size=1, x=True), reg(OR, 4, T0, 8, size=1, x=True)]], ALL
    yield b"\x9e", [[reg(WRSR, T0, T0, 4, size=1, stat=3, x=True)]], ALL
    yield bytes([0x0F, 0xC8 | EBX]), [[reg(BSWAP, EBX, T0, EBX)]], ALL


def test_units(rng, count):
    programs, info = [], []
    uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_32)
    uc.mem_map(0, 1 << 16)
    for _ in range(max(20, count // 15)):
        for code, groups, care in unit_cases(rng):
            corner = lambda: rng.choice([0, 1, 0x7F, 0x80, 0xFF, 0x7FFF, 0x8000, 0xFFFF, 0x7FFFFFFF, 0x80000000,
                                         0xFFFFFFFF, rng.getrandbits(32), rng.getrandbits(32), rng.getrandbits(32)])
            regs = [corner() for _ in range(4)] + [0x1000, 0, 0, 0]
            if rng.random() < 0.7 and code[-1] & 0xF8 == 0xF0:
                regs[2] = rng.randrange(max(1, regs[3]))          # a quotient that fits
            flags = rng.getrandbits(12) & 0x8D5 | 2
            if care == "count":
                n = regs[1] & 31
                care = 0x8D5 if n == 1 else 0x0D5
                if code[-1] >> 3 & 7 > 3 and n:
                    care &= ~0x10
                    if n > (8 if code[0] == 0xD2 else 16 if code[0] == 0x66 else 32):
                        care &= ~1
            uc.mem_write(0x100, code + b"\xf4")
            uc.ctl_flush_tb()
            for r, v in zip(REGS, regs):
                uc.reg_write(r, v)
            uc.reg_write(ux.UC_X86_REG_EFLAGS, flags)
            try:
                uc.emu_start(0x100, 0x1000, count=1)
            except unicorn.UcError:
                pass
            bits = 8 if code[0] == 0xF6 else 16 if code[0] == 0x66 else 32
            high = regs[0] >> 8 if bits == 8 else regs[2]
            m = (1 << bits) - 1
            if len(groups) > 3 and high & m >= regs[3] & m:         # divide error
                want = None
            else:
                want = [uc.reg_read(r) for r in REGS[:4]], uc.reg_read(ux.UC_X86_REG_EFLAGS) & care
            alt = len(groups)
            programs.append(head(16 | rng.choice([0, 64]), rng.getrandbits(31), 0, 1000, regs, flags, [0] * 16)
                            + groups_text([(1, alt + 5, g) for g in groups]) + "E\n")
            info.append((code, groups, regs, flags, care, want))
    bad = errors = 0
    for (code, groups, regs, flags, care, want), lines in zip(info, simulate(programs)):
        last = [int(x, 16) for x in lines[-1][1:]]
        got = last[3:7], unpack(last[2]) & care
        # A division error goes to the other path before it changes a register
        overflow = last[1] == len(groups) + 5
        errors += want is None
        if lines[-2][0] == "hang" or overflow != (want is None) or (want and got != want):
            bad += 1
            if bad < 12:
                print("units: %s %s flags %x: %s, Unicorn %s%s" % (code.hex(), ["%x" % r for r in regs[:4]], flags,
                      (["%x" % x for x in got[0]], "%x" % got[1]),
                      want and (["%x" % x for x in want[0]], "%x" % want[1]), " overflow" if overflow else ""))
    print("units: %d instructions, %d divide errors, %d wrong" % (len(info), errors, bad))
    return bad


# ---- random operations -------------------------------------------------------------------------

def trapped(ops):
    """True if an operation for unit X only needs bytes of two writers, one of them in
    its own group. If an operation that reads flags follows, both wait for ever:
    one for the commit of its group, one for unit X."""
    written = set()
    for op, _ in ops:
        o = Op("%x:0" % op)
        name = lambda r, size: r & 3 if size == 0 and r < 8 else r
        if o.kind == "reg":
            if o.r1 and {name(o.src1, o.dsz), name(o.src2 & 31, o.dsz)} & written:
                return True
            written.add(name(o.dst, o.dsz))
        elif o.kind in ("mem", "limm"):
            written.add(name(o.data, o.dsz) if o.kind == "mem" else o.dst)
            if o.kind == "mem":
                written.add(o.base)
    return False


def random_groups(rng, count):
    """Groups that keep the rules for microcode (US 6,195,744, column "Status Flags"):
    at most one operation that reads flags, none that writes flags before it, at
    most one that cannot be undone, not with a branch, at most one branch. Two
    more follow from the scheduler: none that cannot be undone before one that
    reads flags, and see `trapped`."""
    groups = []
    r = lambda: rng.choice([rng.randrange(8), rng.randrange(8), rng.randrange(8, 24), T0])
    names = [rng.choice([rng.randrange(8), rng.randrange(8, 24)]) for _ in range(5)]
    near = lambda: rng.choice(names) if rng.random() < 0.6 else r()
    while len(groups) < count:
        ops, special, reads, branch, alt = [], False, False, False, 0
        for _ in range(rng.randrange(1, 5)):
            size = rng.choice([1, 2, 4, 4, 4])
            stat = rng.choice([None, None, 7, 7, 6, 8, 5, 15])
            wrote = any(o[0] >> 36 == 0 and o[0] >> 9 & 1 for o in ops)
            k = rng.random()
            fits = lambda n: n if size > 1 or n == T0 or n < 20 else n - 4
            src = {"src2": near()} if rng.random() < 0.7 else {"imm": rng.choice([rng.randrange(-128, 128), rng.getrandbits(32)])}
            if k < 0.42:
                typ = rng.choice([ADD, OR, AND, SUB, XOR])
                ops.append(reg(typ, near(), near(), size=size, stat=stat, x=size == 1 or rng.random() < 0.2, **src))
            elif k < 0.55:
                typ = rng.choice([SLL, SRL, SRA, RLD, RRD])
                # Only distances of 1 give a defined overflow flag
                n = rng.choice([1, rng.randrange(32), None])
                stat = rng.choice([None, (1 if typ in (RLD, RRD) else 3) | (4 if n == 1 else 0)])
                ops.append(reg(typ, near(), near(), size=size, stat=stat, x=True,
                               **({"src2": near()} if n is None else {"imm": n})))
            elif k < 0.63 and not reads and not wrote and not special and not trapped(ops):
                reads = True
                typ = rng.choice([ADC, SBB, SLC, SRC, RDFLGS, MOVCC, MOVCC | 1, DAA])
                if typ in (ADC, SBB, SLC, SRC):
                    ops.append(reg(typ, near(), near(), near(), size=size, stat=rng.choice([None, 1, 5 if typ in (ADC, SBB) else 1]), x=True))
                elif typ == DAA:
                    ops.append(reg(typ, near(), near(), T0, size=2, stat=3, x=True))
                else:
                    ops.append(reg(typ, near(), near(), near(), size=size, x=True,
                                   ext=rng.choice([0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15])))
            elif k < 0.68:
                ops.append(reg(rng.choice([SEXT, ZEXT]), near(), T0, near(), size=rng.choice([2, 4]), ext=rng.randrange(2)))
            elif k < 0.72:
                ops.append(reg(BSWAP, near(), T0, near()))
            elif k < 0.76 and not special and not branch:
                special = True
                if rng.random() < 0.5:
                    ops.append(reg(WRSR, T0, T0, near(), ext=rng.randrange(16), x=True))
                elif not reads:
                    ops.append(reg(WRSR, T0, T0, near(), stat=rng.randrange(1, 8), x=True))
            elif k < 0.82:
                ops.append(limm(rng.randrange(16), rng.getrandbits(32)))
            elif k < 0.90:
                typ = rng.choice([0, 0, 2, 15] if size > 1 else [0, 2])
                ops.append(mem(typ, near(), T0, rng.choice([T0, 1]) if typ == 15 else T0, rng.randrange(4),
                               0x2000 + rng.randrange(24), size))
            elif k < 0.97:
                ops.append(mem(8, near(), T0, T0, 0, 0x2000 + rng.randrange(24), size))
            elif not branch and not special:
                branch = True
                alt = len(groups) + rng.randrange(1, 5)
                ops.append(brcond(rng.choice([c for c in range(32) if c >> 1 not in (5,)])))
        if rng.random() < 0.02 and not branch and not special:
            alt = len(groups) + rng.randrange(1, 5)
            ops = ops[:3] + [reg(WRIP, T0, T0, imm=128 + alt, x=True)]
        groups.append((1, alt, ops))
    return groups


def test_ops(rng, count):
    programs, info = [], []
    for _ in range(count):
        groups = random_groups(rng, 30)
        stop = rng.randrange(2)
        # WRIP needs a large immediate: group addresses are offset by 128
        regs = [rng.getrandbits(32) for _ in range(24)]
        flags = rng.getrandbits(12) & 0x8D5 | rng.choice([0, risc86.EZF, risc86.ECF])
        groups = [(0, 0, [])] * 0 + groups
        lead = [(1, 128, [brcond(1)])] + [(1, 0, [])] * 127       # jump to group 128
        shifted = lead + [(e, a + 128, o) for e, a, o in groups] + [(1, 0, [])] * 6
        programs.append(head(16 | stop << 7 | rng.choice([0, 0, 64]), rng.getrandbits(31), 0, 200, regs, flags, [0] * 16)
                        + groups_text(shifted) + "E\n")
        info.append((shifted, regs, flags, stop))
    bad = done = clocks = wrongway = 0
    kinds = set()
    for (groups, regs, flags, stop), lines in zip(info, simulate(programs)):
        m = Machine(regs[:8], flags, regs[8:14], [0] * 16, lambda a: FILL[a])
        m.r = list(regs)
        m.stop = stop
        at, where, message, special, writes = 0, 0, None, [], {}
        commits = [w for w in lines if w[0] == "c"]
        for w in commits:
            if int(w[2], 16) != at:
                message = "group %s, expected %d" % (w[2], at)
                break
            emc, alt, ops = groups[at]
            where = at
            at += 1
            done += 1
            m.ip = None
            for op, val in ops:
                o = Op("%x:%x" % (op, val))
                m.branch = None
                m.step(o)
                kinds.add((o.kind, getattr(o, "type", 0)))
                if o.kind == "spec" and m.branch is None:
                    message = "undefined condition"
                elif m.branch is False:
                    at = alt
                    wrongway += 1
                    break
            if m.ip is not None:
                at = m.ip
            f = unpack(int(w[3], 16)) ^ m.flags
            if [int(x, 16) for x in w[4:]] != m.r[:8] or f & ~m.undefined & (0x8D5 | risc86.EZF | risc86.ECF):
                message = "group %s: %s, expected %s, flags differ by %x" % (w[2], w[4:], ["%x" % x for x in m.r[:8]], f)
                break
            if m.undefined:                                   # go on with the flags of the RTL
                m.flags = m.flags & ~m.undefined | unpack(int(w[3], 16)) & m.undefined
                m.undefined = 0
        for w in lines:
            if w[0] == "w":
                a, n, v = (int(x, 16) for x in w[1:])
                writes.update({a + i: v >> 8 * i & 0xFF for i in range(n)})
            elif w[0] == "s":
                special.append((int(w[1], 16), int(w[2], 16)))
            elif w[0] == "hang":
                message = "hang"
        last = [int(x, 16) for x in lines[-1][1:]]
        clocks += last[0]
        if not message:
            if at != len(groups):
                message = "ended at %d" % at
            elif last[3:18] + last[19:] != m.r[:15] + m.r[16:]:
                message = "scratch registers"
            elif writes != m.mem:
                message = "stores"
            elif special != m.special:
                message = "special registers"
        if message:
            bad += 1
            if bad < 8:
                print("ops: %s; %s" % (message, ["%x:%x" % o for o in groups[where][2]]))
    print("ops: %d programs, %d groups in %d clocks, %d kinds of operations, %d wrong predictions, %d wrong" % (
        count, done, clocks, len(kinds), wrongway, bad))
    return bad


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    parts = sys.argv[4:] or ["timing", "stream", "units", "ops"]
    wrong = sum(globals()["test_" + p](random.Random(seed), count) for p in parts)
    print("FAIL" if wrong else "PASS")
    sys.exit(bool(wrong))


if __name__ == "__main__":
    main()
