#!/usr/bin/env python3
"""Tests of predecode, scan, alignment and early decode.

usage: test_decode.py SIMULATOR SEED COUNT [part ...]     parts: table map integer x87 stream rate rules
"""
import math
import os
import random
import re
import struct
import sys

import capstone
import unicorn
from unicorn import x86_const as ux

from decode_model import ENTRY, HERE, IOP, address, pack_flags, run, run_x87, simulate, x86_flags

SIM = sys.argv[1] if __name__ == "__main__" else None
TABLE = [tuple(line.rstrip("\n").split(" | ")) for line in open(os.path.join(HERE, "decode_table.txt")) if line[0] != "#"]
SEGMENT = {0x26: 0, 0x2E: 1, 0x36: 2, 0x3E: 3, 0x64: 4, 0x65: 5}
PIPES = {"FADD": 1, "FMUL": 2, "FSTORE": 4}
MD = {d: capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32 if d else capstone.CS_MODE_16) for d in (0, 1)}
for _md in MD.values():
    _md.detail = True

# Forms that OPT does not list (assumption A13): opcode, mod r/m, path, mnemonic
EXTRA = [("6C", "-", "INSB"), ("6D", "-", "INSD"), ("6E", "-", "OUTSB"), ("6F", "-", "OUTSD"), ("CC", "-", "INT3"),
         ("CD", "-", "INT imm8"), ("CE", "-", "INTO"), ("CF", "-", "IRET"), ("F4", "-", "HLT"), ("0F AA", "-", "RSM"),
         ("F1", "-", "INT1"), ("0F 20", "11-000-xxx", "MOV reg32, cr"), ("0F 22", "11-011-xxx", "MOV cr, reg32"),
         ("0F 21", "11-111-xxx", "MOV reg32, dr"), ("0F 23", "11-111-xxx", "MOV dr, reg32")]
ROWS = TABLE + [(c, m, "vector", "-", "-", n) for c, m, n in EXTRA]
# Tables 22 and 25: not in Model 1 (specification 4)
ROWS = [r for r in ROWS if not r[5].startswith(("FXSAVE", "FXRSTOR"))]


def tail(rng, m, a32, sib=None):
    """What follows a mod r/m byte."""
    mod, rm, out = m >> 6, m & 7, b""
    if mod == 3:
        return out
    if a32:
        if rm == 4:
            sib = rng.randrange(256) if sib is None else sib
            out = bytes([sib])
            rm = 5 if sib & 7 == 5 else 4
        n = 4 if mod == 2 or (mod == 0 and rm == 5) else mod
    else:
        n = 2 if mod == 2 or (mod == 0 and rm == 6) else mod
    return out + rng.randbytes(n)


def constant(name, code, d32, a32):
    """Bytes of the constant by the mnemonic."""
    z = 4 if d32 else 2
    if 0xA0 <= code[0] <= 0xA3:
        return 4 if a32 else 2
    if name == "ENTER":
        return 3
    if "full pointer" in name or "disp32/48" in name:
        return z + 2
    if "imm16/32" in name or "disp16/32" in name or name.startswith("CALL near imm"):
        return z
    if re.search(r"RET \w+ imm16", name):
        return 2
    return 1 if re.search(r"imm8|disp8", name) else 0


def make(rng, row, d32, a32, pfx=b"", m=None):
    """An instruction of a row; d32 and a32 are the sizes with the prefixes already counted. Returns bytes, mod r/m."""
    codes, pattern, _, _, _, name = row
    code = [int(c, 16) for c in codes.split()]
    if pattern == "-" and code[0] not in (0x0F,) and not name.startswith("BOUND"):
        return pfx + bytes(code) + rng.randbytes(constant(name, code, d32, a32)), None
    if pattern == "-":                          # rows without a pattern whose mnemonic has operands
        if re.match(r"L[FG]S|MOVNTQ|PINSRW \w+, mem|PSHUFW \w+, mem", name):
            pattern = "mm-xxx-xxx"
        elif re.match(r"MASKMOVQ|PEXTRW|PINSRW|PSHUFW|PMOVMSKB", name):
            pattern = "11-xxx-xxx"
        elif name == "SFENCE":
            pattern = "11-111-000"
        else:
            return pfx + bytes(code) + rng.randbytes(constant(name, code, d32, a32)), None
    mod, reg, rm = pattern.split("-")
    if m is None:
        m = (3 if mod == "11" else rng.randrange(3)) << 6
        m |= (rng.randrange(8) if reg == "xxx" else int(reg, 2)) << 3
        m |= rng.randrange(8) if rm == "xxx" else int(rm, 2)
    if name.startswith("MOV segment reg"):      # not CS, 6, 7
        m = m & 0xC7 | rng.choice([0, 2, 3, 4, 5]) << 3
    if ", segment reg" in name:
        m = m & 0xC7 | rng.randrange(6) << 3
    if name.startswith("CMPXCHG8B"):
        m = m & 0xC7 | 8
    if code[:2] == [0x0F, 0x0F]:
        return pfx + b"\x0f\x0f" + bytes([m]) + tail(rng, m, a32) + bytes([code[2]]), m
    return pfx + bytes(code) + bytes([m]) + tail(rng, m, a32) + rng.randbytes(constant(name, code, d32, a32)), m


def path_of(row, d32, name=None):
    if row[5].startswith("LEA "):
        return "direct" if d32 else "vector"
    return row[2]


def random_insn(rng, d, kinds=None):
    """Bytes, row, sizes. Prefixes that change nothing are among them."""
    while True:
        row = rng.choice(ROWS)
        if kinds and row[2] not in kinds:
            continue
        pfx = b""
        if rng.random() < 0.3:
            pfx = bytes(rng.choice([0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0x66, 0x67, 0xF2, 0xF3])
                        for _ in range(rng.choice([1, 1, 1, 2, 3])))
        d32, a32 = d ^ (0x66 in pfx), d ^ (0x67 in pfx)
        b, m = make(rng, row, d32, a32, pfx)
        if len(b) > 15 or (kinds and path_of(row, d32) not in kinds):
            continue
        return b, row, d32, a32, m


# ---------------------------------------------------------------- table

# Entry points that are not the first word of the mnemonic
def entry_name(name, code, m):
    word = re.split(r"[ /]", name)[0]
    mem = m is not None and m >> 6 != 3
    special = [
        (r"CALL full", "CALLF"), (r"CALL near imm", "CALLN"), (r"CALL near m", "CALLR"), (r"CALL mem16", "CALLFM"),
        (r"JMP far mem", "JMPFM"), (r"JMP far", "JMPF"), (r"RET near imm", "RETNI"), (r"RET near", "RETN"),
        (r"RET far imm", "RETFI"), (r"RET far", "RETF"), (r"L[DEFGS]S ", "LFP"), (r"LEA ", "LEA16"), (r"JCXZ", "JCXZ"),
        (r"BT[SRC] .*imm8", word + "I"), (r"MOV segment", "MOVTSR"), (r"MOV .*segment", "MOVFSR"),
        (r"MOV .*, cr", "MOVFCR"), (r"MOV cr", "MOVTCR"), (r"MOV .*, dr", "MOVFDR"), (r"MOV dr", "MOVTDR"),
        (r"MOVD mmreg", "MOVDT"), (r"MOVD reg", "MOVDF"), (r"POP [EDSFG]S$", "POPS"), (r"POP m", "POPM"),
        (r"POP ", "POPR"), (r"PUSH [EDCSFG]S$", "PUSHS"), (r"PUSH m", "PUSHM"), (r"XCHG EAX", "XCHGA"),
        (r"IN \w+, DX", "INDX"), (r"OUT DX", "OUTDX"), (r"IMUL reg.*imm", "IMUL3"), (r"IMUL reg", "IMUL2"),
        (r"(CMPS|LODS|MOVS|SCAS|STOS|INS|OUTS)[BWD]", word[:-1]), (r"FCMOV", "FCMOV"), (r"FCOMI", "FCOMI"),
        (r"FUCOMI", "FUCOMI"), (r"FI(ADD|MUL|COM|SUB|DIV)", "FIARITH"), (r"FLD \[mem80", "FLD80"),
        (r"FSTP \[mem80", "FSTP80"), (r"FSTSW AX", "FSTSWA"), (r"FSTSW", "FSTSWM"), (r"SYS", word)]
    for pattern, entry in special:
        if re.match(pattern, name):
            return entry, mem
    return {"POPAD": "POPA", "LOOPZ": "LOOPE"}.get(word, word), mem


def test_table(rng, count):
    """Each row of OPT appendix F: path, pipes, length, entry point."""
    programs, info = [], []
    for row in ROWS:
        for k in range(max(6, count // 100)):
            d = rng.randrange(2)
            pfx = b"" if k == 0 else bytes(rng.choice(list(SEGMENT) + [0x66, 0x67, 0xF2, 0xF3]) for _ in range(rng.randrange(3)))
            d32, a32 = d ^ (0x66 in pfx), d ^ (0x67 in pfx)
            b, m = make(rng, row, d32, a32, pfx)
            if len(b) > 15:
                continue
            programs.append((d | rng.randrange(2) << 1, 0x100, 1, rng.randrange(64), 1, {}, b + rng.randbytes(8)))
            info.append((row, b, m, d, d32, pfx))
    used = {}
    for (row, b, m, d, d32, pfx), (lines, redos) in zip(info, simulate(SIM, programs)):
        assert redos == 0, "predecode bits of %s: %s" % (row[5], b.hex())
        line, p = lines[0], lines[0].places[0]
        name, what = row[5], "%s: %s" % (row[5], b.hex())
        vector = path_of(row, d32) == "vector"
        assert redos == 0 and p.exc == "X_NONE", what
        assert line.vec == vector, "path of " + what
        assert p.len == len(b), "length %d of %s" % (p.len, what)
        ins = next(MD[d].disasm(b, 0x100), None)
        # Capstone lacks some prefixes and all 16-bit forms of others; where it decodes, the length has to be the same
        assert ins is None or ins.size == len(b) or 0x66 in pfx or name.startswith("MOV") and "cr" in name, "Capstone: " + what
        if vector:
            assert len(line.places) == 1, "a vector-path instruction has company: " + what
            entry, mem = entry_name(name, b, m)
            if entry in ("CMPS", "LODS", "MOVS", "SCAS", "STOS", "INS", "OUTS"):
                mem = bool({0xF2, 0xF3} & set(pfx))
            assert ENTRY[line.entry & 255] == entry and line.entry >> 8 == mem, "%s got entry %s, %d" % (
                what, ENTRY[line.entry & 255], line.entry >> 8)
            used.setdefault(entry, set()).add(name)
        else:
            want = 0 if row[3] == "-" else sum(PIPES[x] for x in row[3].split("/"))
            assert (p.pipe if p.fp else 0) == want, "pipes %d of %s" % (p.pipe, what)
            assert p.fp or name.startswith(("PREFETCH", "FWAIT")) or name[0] != "F", what
    print("PASS: table, %d rows, %d instructions, %d of %d entry points" % (len(ROWS), len(info), len(used), len(ENTRY)))
    assert len(used) == len(ENTRY), "entry points without a row: " + " ".join(set(ENTRY) - set(used))


# ---------------------------------------------------------------- map

def test_map(rng, count):
    """Every opcode with every mod r/m byte: what is defined, and its length, against Capstone."""
    programs, info = [], []
    for two in (0, 1):
        for op in range(256):
            if not two and (op in SEGMENT or op in (0x0F, 0x66, 0x67, 0xF0, 0xF2, 0xF3)):
                continue
            for m in range(256):
                b = (b"\x0f" if two else b"") + bytes([op, m]) + (tail(rng, m, True) + rng.randbytes(8))
                if two and op == 0x0F:                  # its last byte is the operation
                    b = b"\x0f\x0f" + bytes([m]) + tail(rng, m, True) + b"\x9e" + rng.randbytes(4)
                programs.append((3, 0x100, 1, rng.randrange(16), 1, {}, b))
                info.append((two, op, m, b))
    defined = {(tuple(r[0].split())[:2] if r[0][:2] == "0F" else (r[0],)) for r in ROWS}
    for (two, op, m, b), (lines, redos) in zip(info, simulate(SIM, programs)):
        assert redos == 0, b.hex()
        p, what = lines[0].places[0], b.hex()
        ins = next(MD[1].disasm(b, 0x100), None)
        code = "%02X" % op
        known = (("0F", code) if two else (code,)) in defined
        # Aliases: assumption A15; the reserved prefetches: A17
        known |= (two, op) == (0, 0x82)
        # Groups in which AMD's table lists some extensions only
        x, reg = m >> 3 & 7, m >> 6 == 3
        rows = [r for r in ROWS if r[0].split()[:2] == (["0F", code] if two else [code]) or (not two and r[0] == code)]
        fits = [r for r in rows if r[1] != "-" and all(c in "xm" or c == d for c, d in
                zip(r[1].replace("-", ""), "%s%s" % ("11" if reg else "mm", format(m & 63, "06b"))))
                and (r[1][0] == "1") == reg]
        listed = known and (not rows or any(r[1] == "-" for r in rows) or bool(fits)) or (two, op) == (0, 0x82)
        if not two and op in (0xF6, 0xF7, 0xC0, 0xC1, 0xD0, 0xD1, 0xD2, 0xD3) or two and op in (0x0D, 0x18):
            listed = not (op == 0x0D and reg)
        if two and op in (0x20, 0x21, 0x22, 0x23):
            listed = op & 1 or x in (0, 2, 3, 4)        # mod is ignored
        if not two and op == 0x8E:
            listed = x < 6 and x != 1
        if not two and op == 0x8C:
            listed = x < 6
        if not two and op == 0xDB and m in (0xE0, 0xE1, 0xE4):
            listed = True                               # FENI, FDISI, FSETPM
        if two and op == 0xC7:
            listed = x == 1 and not reg
        if two and op in (0xB4, 0xB5, 0xE7) or not two and op in (0x62, 0xC4, 0xC5):
            listed = not reg
        if two and op in (0xC5, 0xD7, 0xF7):
            listed = reg
        if two and op == 0xAE:
            listed = m == 0xF8
        if two and op == 0x0D:
            listed = not reg
        assert (p.exc != "X_UD") == listed, "%s is %s" % (what, "defined" if p.exc != "X_UD" else "undefined")
        if listed and ins and not (two and op in (0x0D, 0x18, 0x20, 0x21, 0x22, 0x23)):
            assert p.len == ins.size, "length of %s: %d, Capstone %d" % (what, p.len, ins.size)
        assert ins or not listed or two and op in (0x0D, 0x18, 0x20, 0x21, 0x22, 0x23), "Capstone rejects " + what
    # 3DNow!: the last byte
    good = {int(r[0].split()[2], 16) for r in ROWS if r[0].startswith("0F 0F")} | {0x0C, 0x1C, 0x8A, 0x8E, 0xBB}
    out = simulate(SIM, [(3, 0, 1, 0, 1, {}, b"\x0f\x0f\xc1" + bytes([s])) for s in range(256)])
    assert {s for s in range(256) if out[s][0][0].places[0].exc == "X_NONE"} == good, "3DNow! operations"
    print("PASS: map, %d encodings" % len(info))


# ---------------------------------------------------------------- integer

CODE, UC_FLAGS = 0x5000, 0x8D5


def unicorn_run(d, b, regs, flags, sels, pages):
    """One instruction: registers, flags, EIP, written bytes."""
    uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_32 if d else unicorn.UC_MODE_16)
    cs = 0 if d else 0x500
    base = CODE & ~0xFFF
    uc.mem_map(base, 0x1000)
    for a, data in pages.items():
        if a != base:
            uc.mem_map(a, 0x1000)
        uc.mem_write(a, data)
    uc.mem_write(CODE, b)
    if not d:
        for s, v in zip((ux.UC_X86_REG_ES, ux.UC_X86_REG_SS, ux.UC_X86_REG_DS, ux.UC_X86_REG_FS, ux.UC_X86_REG_GS),
                        (sels[0], *sels[2:])):
            uc.reg_write(s, v)
        uc.reg_write(ux.UC_X86_REG_CS, cs)
    ids = [ux.UC_X86_REG_EAX, ux.UC_X86_REG_ECX, ux.UC_X86_REG_EDX, ux.UC_X86_REG_EBX, ux.UC_X86_REG_ESP,
           ux.UC_X86_REG_EBP, ux.UC_X86_REG_ESI, ux.UC_X86_REG_EDI]
    for i, v in zip(ids, regs):
        uc.reg_write(i, v)
    uc.reg_write(ux.UC_X86_REG_EFLAGS, 2 | flags)
    written = {}

    def hook(_, access, addr, size, value, __):
        for i in range(size):
            written[(addr + i) & 0xFFFFFFFF] = value >> 8 * i & 255
    uc.hook_add(unicorn.UC_HOOK_MEM_WRITE, hook)
    uc.emu_start(CODE, 0xFFFFFFFF, count=1)
    eip = uc.reg_read(ux.UC_X86_REG_EIP)
    return [uc.reg_read(i) for i in ids], uc.reg_read(ux.UC_X86_REG_EFLAGS) & UC_FLAGS, eip, written


def test_integer(rng, count):
    """All direct-path integer instructions: the MacroOp, interpreted, does what Unicorn does."""
    rows = [r for r in ROWS if r[3] == "-" and r[0][:2] not in ("9B", "D8", "D9", "DA", "DB", "DC", "DD", "DE", "DF")
            and path_of(r, True) == "direct" and not r[5].startswith("PREFETCH")]
    rows.append(("82", "11-xxx-xxx", "direct", "-", "1", "ALIAS mreg8, imm8"))
    rows += [("C1", "11-110-xxx", "direct", "-", "1", "ALIAS mreg16/32, imm8"), ("D2", "mm-110-xxx", "direct", "-", "4", "ALIAS mem8, CL")]
    cases = []
    while len(cases) < max(count * 4, 8 * len(rows)):
        row = rows[len(cases) % len(rows)]
        d = rng.randrange(2)
        pfx = bytes(rng.choice([0x66, 0x66, 0x67, 0x67, 0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0xF3])
                    for _ in range(rng.choice([0, 0, 1, 1, 2, 3])))
        if d and {0x64, 0x65} & set(pfx):
            continue                                    # their bases are not set here
        d32, a32 = d ^ (0x66 in pfx), d ^ (0x67 in pfx)
        if row[5].startswith("LEA ") and not d32 or 0xF3 in pfx and row[0][:2] in ("0F", "90"):
            continue                                    # F3 0F B8 and others are later instructions
        b, m = make(rng, row, d32, a32, pfx)
        if len(b) <= 15:
            cases.append((d, b, row, d32))
    result = simulate(SIM, [(3 * d, CODE if d else 0, 1, rng.randrange(32), 1, {}, b) for d, b, _, _ in cases])
    done, ops, branches = 0, set(), [0, 0]
    for (d, b, row, d32), (lines, redos) in zip(cases, result):
        p, what = lines[0].places[0], "%s, %d bit: %s" % (row[5], 32 if d else 16, b.hex())
        assert redos == 0 and p.exc == "X_NONE" and not p.fp and p.len == len(b), what
        ops.add(p.op)
        for _ in range(20):                             # until the operand does not lie on the code
            regs = [rng.choice([rng.getrandbits(32), rng.getrandbits(15), 0, 0x80000000, 0xFFFFFFFF, rng.getrandbits(8)])
                    for _ in range(8)]
            sels = [rng.randrange(0x1000, 0xF000) for _ in range(6)] if not d else [0] * 6
            sels[1] = 0 if d else 0x500
            flags = sum(rng.getrandbits(1) and f for f in (1, 4, 16, 64, 128, 0x800))
            bases = [0] * 6 if d else [s << 4 for s in sels]
            pages = {}
            if p.agu and p.op != "I_LEA":
                ea, linear = address(p, regs, bases)
                if (linear - CODE) % (1 << 32) < 0x40 or (CODE - linear) % (1 << 32) < 0x40:
                    continue
                if not d and ea > 0xFFF0 or ea > 0xFFFFFFF0:
                    continue                            # a word at the end of a segment
                if not d and (linear > 0x100000):
                    continue                            # Unicorn cuts the address at 1 Mbyte in some cases
                for a in {linear & ~0xFFF, (linear + 7) & 0xFFFFF000}:
                    pages[a] = rng.randbytes(4096)
            break
        else:
            continue
        read = lambda a, n: int.from_bytes(bytes(pages[(a + i) & 0xFFFFF000][(a + i) & 0xFFF] for i in range(n)), "little")
        start = CODE if d else 0
        mine = run(p, regs, pack_flags(flags), bases, read, start + len(b), d32)
        try:
            real = unicorn_run(d, b, regs, flags, sels, pages)
        except unicorn.UcError:
            if p.op in ("I_JMP", "I_JCC", "I_JMPR"):
                continue                                # the target is not mapped
            raise AssertionError("Unicorn stops at " + what)
        r, f, wr, eip, undef = mine
        if p.op == "I_BSWAP" and not d32:
            continue                                    # undefined with 66h
        assert r == real[0], "%s: registers\n%s\n%s, Unicorn\n%s" % (what, regs, r, real[0])
        mask = UC_FLAGS & ~x86_flags(undef)
        # What an undefined flag becomes is not compared, but a flag that is not written keeps its value
        have = x86_flags(f) & mask
        assert have == real[1] & mask, "%s: flags %x, Unicorn %x, before %x" % (what, have, real[1] & mask, flags)
        assert wr == real[3], "%s: writes %s, Unicorn %s" % (what, wr, real[3])
        if real[2] != eip and p.op[:3] == "I_J" and d32 != d:
            pass                                        # Unicorn, 16-bit code with a 32-bit target beyond the segment
        else:
            assert eip == real[2], "%s: EIP %x, Unicorn %x" % (what, eip, real[2])
        if p.op == "I_JCC":
            branches[eip != start + len(b)] += 1
        done += 1
    micro = {"I_" + x.upper() for x in re.findall(r"[a-z]+", re.sub(r"//.*", "", open(os.path.join(HERE, "../ucode/k7.uc")).read()))}
    missing = set(IOP) - ops - {"I_NONE", "I_PREF", "I_WAIT", "I_TRPF", "I_TSTA"} - micro       # the last two: checks of protected mode, step 7b
    assert not missing, "operations never seen: %s" % missing
    assert min(branches) > 5
    print("PASS: integer, %d instructions against Unicorn, %d operations" % (done, len(ops)))


# ---------------------------------------------------------------- x87 and MMX

def f80(b):
    man, exp = struct.unpack("<QH", b)
    v = man * 2.0 ** ((exp & 0x7FFF) - 16383 - 63) if man else 0.0
    return -v if exp >> 15 else v


def fpu_unicorn(b, values, data):
    """Loads the values, runs the instruction, saves everything. Returns stack, condition bits, top, the 8 bytes."""
    uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_32)
    uc.mem_map(0x1000, 0x3000)
    code = b"\xdb\xe3"
    for i, v in reversed(list(enumerate(values))):
        uc.mem_write(0x2000 + 8 * i, struct.pack("<d", v if v is not None else 0.0))
        code += b"\xdd\x05" + struct.pack("<I", 0x2000 + 8 * i)
    for i, v in enumerate(values):
        if v is None:
            code += bytes([0xDD, 0xC0 + i])             # FFREE
    uc.mem_write(0x2100, data)
    code += b + b"\xdd\x35" + struct.pack("<I", 0x2200)
    uc.mem_write(0x1000, code)
    uc.emu_start(0x1000, 0x1000 + len(code))
    env = bytes(uc.mem_read(0x2200, 108))
    sw, tag = struct.unpack("<H", env[4:6])[0], struct.unpack("<H", env[8:10])[0]
    top = sw >> 11 & 7
    st = [None if tag >> 2 * ((top + i) & 7) & 3 == 3 else f80(env[28 + 10 * i:38 + 10 * i]) for i in range(8)]
    return st, sw & 0x4500, top, bytes(uc.mem_read(0x2100, 8))


def test_x87(rng, count):
    """Direct-path x87 instructions: the MacroOp on a stack of numbers against Unicorn. MMX and 3DNow!: the operands."""
    rows = [r for r in ROWS if r[0][:2] in ("D8", "D9", "DA", "DB", "DC", "DD", "DE", "DF") and r[2] == "direct"]
    rows += [("DB", "11-100-000", "direct", "-", "-", "FENI")]
    cases = []
    for k in range(max(count, 6 * len(rows))):
        row = rows[k % len(rows)]
        b, m = make(rng, row, True, True)
        if m >> 6 != 3:                                 # the operand at 2100h
            m = m & 0x38 | 5
            b = bytes([b[0], m]) + struct.pack("<I", 0x2100)
        elif b[0] == 0xD9 and m == 0xC7:                # needs ST(7), which a push must find empty
            continue
        cases.append((row, b, m))
    out = simulate(SIM, [(3, 0, 1, rng.randrange(32), 1, {}, b) for _, b, _ in cases])
    for (row, b, m), (lines, _) in zip(cases, out):
        p, what = lines[0].places[0], "%s: %s" % (row[5], b.hex())
        assert p.exc == "X_NONE" and p.fp and p.fc == 0, what
        push = p.fpush
        values = [float(rng.randrange(1, 60)) * rng.choice([1, 1, 0.5, 4]) for _ in range(8)]
        if push or (m & 7 != 7 and rng.random() < 0.3):
            values[7] = None
        if row[5].startswith(("FCHS", "FABS", "FTST")):
            values[0] *= rng.choice([1, -1])
        if row[5] == "FPREM1" and math.frexp(values[0])[1] < math.frexp(values[1])[1]:
            values[0], values[1] = values[1], values[0] # Unicorn does nothing then; an x86 processor may still subtract
        number = float(rng.randrange(1, 100))
        size = 1 << p.msz
        integer = p.op and row[5].startswith(("FILD", "FIST"))
        pack = (lambda v: int(v).to_bytes(size, "little")) if integer else lambda v: struct.pack({4: "<f", 8: "<d"}[size], v)
        data = pack(number).ljust(8, b"\x5a") if p.ld else b"\x5a" * 8
        st, stored = list(values), [data]

        def store(v):
            stored[0] = pack(v).ljust(8, b"\x5a")
        code = run_x87(p, st, lambda: number, store)
        real = fpu_unicorn(b, values, data)
        close = lambda x, y: x == y or None not in (x, y) and abs(x - y) <= 1e-13 * abs(y)
        assert all(map(close, st, real[0])), "%s: stack\n%s\n%s, Unicorn\n%s" % (what, values, st, real[0])
        if code is not None:
            assert code == real[1], "%s: condition %x, Unicorn %x" % (what, code, real[1])
        assert p.fsw == (code is not None or row[5].startswith("FPREM")), what
        assert stored[0] == real[3], "%s: stored %s, Unicorn %s" % (what, stored[0].hex(), real[3].hex())
        top = (0 + p.fpop - p.fpush + {"FINCSTP": 1, "FDECSTP": -1}.get(row[5], 0) - (0)) & 7
        assert top == real[2], "%s: top %d, Unicorn %d" % (what, top, real[2])
    n = len(cases)
    # MMX: names of registers and sizes against Capstone
    rows = [r for r in ROWS if r[3] != "-" and r[0][:2] == "0F" and r[2] == "direct"]
    rows += [("0F 0F " + s, p, "direct", "FADD", "4", "PX mmreg, mem64") for s in ("0C", "1C", "8A", "8E", "BB")
             for p in ("11-xxx-xxx", "mm-xxx-xxx")]
    cases = [(r, *make(rng, r, True, True)) for r in rows for _ in range(max(8, count // 200))]
    identity = {}
    for (row, b, m), (lines, _) in zip(cases, simulate(SIM, [(3, 0, 1, 0, 1, {}, c[1]) for c in cases])):
        p, what = lines[0].places[0], "%s: %s" % (row[5], b.hex())
        ins = next(MD[1].disasm(b, 0))
        assert p.exc == "X_NONE" and p.fp and p.fc in (1, 2), what
        identity.setdefault((p.fc, p.fop), set()).add(ins.mnemonic)
        have = [["mm%d" % p.fd] if p.fdv else ["mem%d" % (1 << p.msz)] if p.st else [],
                ["mm%d" % p.fb] if p.fbv else ["mem%d" % (1 << p.msz)] if p.ld else [p.imm & 255] if p.bi else []]
        want = [[], []]
        for i, o in enumerate(ins.operands[:2]):
            want[i] = [ins.reg_name(o.reg)] if o.type == capstone.x86.X86_OP_REG else \
                ["mem%d" % o.size] if o.type == capstone.x86.X86_OP_MEM else [o.imm & 255]
        if row[5].startswith("PUNPCKL") and p.ld:
            want[1] = ["mem4"]                          # Capstone gives 8
        assert have == want, "%s: operands %s, Capstone %s %s" % (what, have, ins.mnemonic, ins.op_str)
        single = ins.mnemonic in ("movq", "movd", "movntq", "pshufw", "emms", "femms", "pf2id", "pi2fd", "pf2iw", "pi2fw",
                                  "pfrcp", "pfrsqrt", "pswapd")
        assert p.fav == (not single) and (single or p.fa == p.fd), "%s: left operand" % what
        if ins.mnemonic == "pshufw":
            assert p.imm & 255 == b[-1], what
    assert all(len(v) == 1 for v in identity.values()), "one operation for two: %s" % identity
    print("PASS: x87, %d instructions against Unicorn; MMX and 3DNow!, %d against Capstone, %d operations" % (
        n, len(cases), len(identity)))


# ---------------------------------------------------------------- streams

def test_stream(rng, count):
    """Random sequences: every instruction leaves once, in order, as if alone, whatever the predecode bits and the
    predictions are."""
    programs, info, alone = [], [], {}
    for k in range(count):
        d = rng.randrange(2)
        kinds = rng.choice([None, None, ["direct"]])
        parts = [random_insn(rng, d, kinds) for _ in range(rng.randrange(4, 40))]
        code = [p[0] for p in parts]
        at = [0]
        for b in code:
            at.append(at[-1] + len(b))
        # A tenth has predictions on ends of instructions, or anywhere; those that are wrong must cause a redo
        pred, order, bad = {}, None, False
        mode = rng.choice([0, 0, 32, 32, 64, 96, 128, 160])
        if rng.random() < 0.25:
            for _ in range(rng.randrange(1, 4)):
                i = rng.randrange(len(parts) - 1)
                j = rng.randrange(i + 1, len(parts))
                pred[at[i + 1] - 1 if rng.random() < 0.8 else rng.randrange(at[-1] - 1)] = at[j]
        # Behind the program are NOPs, and the last window may show some
        programs.append((3 * d | mode, 0x100, rng.randrange(1 << 30), rng.randrange(48), 1000, pred, b"".join(code)))
        info.append((d, parts, at, pred, mode))
        for b in code:
            alone[d, b] = None
    keys = list(alone)
    for key, (lines, _) in zip(keys, simulate(SIM, [(3 * d, 0x100, 1, 0, 1, {}, b) for d, b in keys])):
        alone[key] = lines[0]
    strip = lambda p: tuple(v for k, v in p.key() if k not in ("eip", "taken"))
    total, lines3, again, loops, mixes = 0, 0, 0, 0, set()
    for (d, parts, at, pred, mode), (lines, redos) in zip(info, simulate(SIM, programs)):
        again += redos
        what = "mode %d%s, seed: %s" % (mode, ", predictions" if pred else "", b"".join(p[0] for p in parts).hex())
        i, removed = 0, False
        for line in lines:
            places = line.places
            mixes.add((line.vec, len(places)))
            lines3 += len(places) == 3
            for n, p in enumerate(places):
                if i >= len(parts):
                    break
                assert p.eip == 0x100 + at[i], "EIP %x instead of %x, %s" % (p.eip, 0x100 + at[i], what)
                one = alone[d, parts[i][0]]
                assert strip(p) == strip(one.places[0]), "place differs, %s, %s, %s" % (parts[i][0].hex(),
                    set(p.key()) ^ set(one.places[0].key()), what)
                assert line.vec == one.vec and (not line.vec or (n == 0 and len(places) == 1)), what
                if line.vec:
                    assert (line.entry, line.rep, line.opc, line.modrm, line.imm2) == (
                        one.entry, one.rep, one.opc, one.modrm, one.imm2), what
                if p.taken:
                    # The line has the target of its last taken branch; one before it goes to the next place
                    after = [q for q in places[n + 1:] if q.taken]
                    target = (places[n + 1].eip if after else line.target) - 0x100
                    assert re.match("J|CALL|RET|LOOP", parts[i][1][5]), "a prediction on %s, %s" % (parts[i][1][5], what)
                    assert pred.get(at[i + 1] - 1) == target, "prediction, " + what
                    i = at.index(target)
                else:
                    i += 1
                total += 1
            if line.redo and i < len(parts):
                assert line.redo_eip == 0x100 + at[i], "redo at %x, %s" % (line.redo_eip, what)
        # A prediction backwards on a branch is a loop without end. Each line of it was compared above
        loop = len(lines) == 1000 and any(t <= a for a, t in pred.items())
        loops += loop
        assert loop or i >= len(parts), "%d of %d instructions came, %s" % (i, len(parts), what)
        if mode < 64 and not pred:
            assert redos == 0, "redo with good predecode bits, " + what
    assert mixes >= {(0, 1), (0, 2), (0, 3), (1, 1)}, mixes
    assert again > count // 20, "too few redos: %d" % again
    print("PASS: stream, %d programs, %d instructions, %d full lines, %d redos, %d endless loops" %
          (count, total, lines3, again, loops))


# ---------------------------------------------------------------- rate

# Direct-path instructions of 1 to 15 bytes
def sized(n):
    base = {1: "40", 2: "01c3", 3: "8b4304", 4: "8b448304", 5: "b844332211", 6: "8b8344332211", 7: "8b848344332211",
            8: "83bb4433221105", 9: "", 10: "c78344332211aabbccdd", 11: "c7848344332211aabbccdd"}
    base[8] = "83bc834433221105"
    if n in base and base[n]:
        return bytes.fromhex(base[n])
    return bytes([0x3E] * (n - 8)) + bytes.fromhex(base[8]) if n < 12 else bytes([0x3E] * (n - 11)) + bytes.fromhex(base[11])


def test_rate(rng, count):
    """Clocks: five from SCAN to IDEC, three instructions per clock, one line for a vector-path instruction."""
    programs, info = [], []
    for a in range(1, 15):
        for b in range(1, 16 - a):
            for c in range(1, 17 - a - b):
                assert [len(sized(n)) for n in (a, b, c)] == [a, b, c]
                code = b"".join(map(sized, (a, b, c))) * 24
                at = rng.randrange(16)
                programs.append((3, 0, 1, at, 1000, {}, code))
                info.append((a, b, c, 5 + (at + a > 16)))
    worst = []
    for mix, (lines, redos) in zip(info, simulate(SIM, programs)):
        assert redos == 0
        # The first line may be short because the first window is. Then every clock has to bring three
        places = [(l.clock, len(l.places)) for l in lines]
        late = sum(n for _, n in places)
        first = lines[0].clock
        steady = [(c, n) for c, n in places if c - first >= 2 and c < lines[-1].clock - 1]
        if any(n != 3 for _, n in steady) or [c for c, _ in steady] != list(range(steady[0][0], steady[0][0] + len(steady))):
            worst.append((mix, places[:12]))
        assert late >= 72 and first == mix[3], (mix, first)
    assert not worst, "%d mixes below three per clock: %s" % (len(worst), worst[:3])
    # Any order of direct and vector path
    n = 0
    vec, one = bytes.fromhex("0fa2"), sized(2)
    for k in range(3 ** 5):
        pattern = [(k // 3 ** i) % 3 for i in range(5)]
        code = [vec if p == 0 else one for p in pattern]
        lines = simulate(SIM, [(3, 0, 1, 0, 100, {}, b"".join(code))])[0][0] if k % 9 == rng.randrange(9) else None
        if lines is None:
            continue
        want, run_ = [], 0
        for p in pattern:
            if p == 0:
                want, run_ = want + ([run_] if run_ else []) + ["v"], 0
            else:
                run_ += 1
                if run_ == 3:
                    want, run_ = want + [3], 0
        got = ["v" if l.vec else len(l.places) for l in lines]
        assert got[:len(want)] == want, (pattern, want, got)
        n += 1
    print("PASS: rate, %d mixes of lengths at three per clock, %d orders of paths" % (len(info), n))


# ---------------------------------------------------------------- rules

def one(code, flags=3, eip=0x100, at=0):
    lines, redos = simulate(SIM, [(flags, eip, 1, at, 1, {}, code)])[0]
    assert redos == 0
    return lines[0]


def test_rules(rng, count):
    h = bytes.fromhex
    # LOCK
    legal = "01 09 11 19 21 29 31".split()
    for op in range(0x40):
        if op & 7 < 6 and op & 7 != 4 and op & 7 != 5:
            p = one(bytes([0xF0, op, 0x03])).places[0]
            assert (p.exc == "X_NONE") == ("%02x" % (op | 1) in legal and op & 7 < 2), "LOCK %02x" % op
            assert p.exc != "X_NONE" or p.lock
            assert one(bytes([0xF0, op, 0xC3])).places[0].exc == "X_UD"
    for code, good in (("f0fe03", 1), ("f0ff0b", 1), ("f0f613", 1), ("f0f71b", 1), ("f0f603ff", 0), ("f08703", 1), ("f08903", 0),
                       ("f0833b01", 0), ("f0833301", 1), ("f0c02301", 0), ("f00fc103", 1), ("f00fb103", 1), ("f00fc70b", 1),
                       ("f00fab03", 1), ("f00fba2b01", 1), ("f00fba2301", 0), ("f0ff33", 0), ("f090", 0), ("f0d803", 0)):
        assert (one(h(code)).places[0].exc == "X_NONE") == bool(good), code
    # Units that are not there: EM 4, TS 8, MP 16
    for f in range(8):
        em, ts, mp = f & 1, f >> 1 & 1, f >> 2
        for code, want in (("d8c1", em | ts and "X_NM"), ("d9f1", em | ts and "X_NM"), ("9b", ts & mp and "X_NM"),
                           ("0ffcc1", em and "X_UD" or ts and "X_NM"), ("0f0fc19e", em and "X_UD" or ts and "X_NM"),
                           ("0f77", em and "X_UD" or ts and "X_NM"), ("0fd7c1", em and "X_UD" or ts and "X_NM"),
                           ("01c3", 0), ("0f0d03", 0), ("0faef8", 0)):
            line = one(h(code), 3 | f << 2)
            assert line.places[0].exc == (want or "X_NONE"), (code, f, line.places[0].exc)
            assert not (want and line.vec), code
    # PUSH, with every size of stack and operand
    for d in (0, 1):
        for b in (0, 2):
            for pfx in (b"", b"\x66", b"\x2e\x67"):
                p = one(pfx + b"\x53", d | b).places[0]
                n = 4 if d ^ (pfx == b"\x66") else 2
                assert (p.push, p.st, p.seg, p.base, p.a32, 1 << p.msz, p.disp) == (1, 1, 2, 4, b >> 1, n, 2 ** 32 - n)
    # Far pointers and other constants of the vector path
    line = one(h("9a443322118877"))
    assert (line.places[0].imm, line.imm2) == (0x11223344, 0x7788)
    line = one(h("669a44338877"))
    assert (line.places[0].imm, line.imm2) == (0x3344, 0x7788)
    assert one(h("c8443305")).places[0].imm == 0x053344
    assert (one(h("6a80")).places[0].imm, one(h("cd80")).places[0].imm & 255) == (0xFFFFFF80, 0x80)
    # Prefetches
    for code, kind in (("0f1803", 0), ("0f180b", 1), ("0f1813", 2), ("0f181b", 3), ("0f0d03", 4), ("0f0d0b", 5), ("0f0d23", 4)):
        p = one(h(code)).places[0]
        assert (p.op, p.cc, p.agu, p.ld, p.st, p.nop) == ("I_PREF", kind, 1, 0, 0, 0), code
    for code in ("0f1823", "0f18c0"):
        assert one(h(code)).places[0].nop, code
    # Length: 15 bytes are allowed
    for n in range(1, 16):
        for body in ("90", "01c3", "0fa2", "8b8344332211", "c7848344332211aabbccdd"):
            code = b"\x2e" * n + h(body)
            p = one(code + b"\x90" * 8, 3, 0x100, rng.randrange(40)).places[0]
            assert (p.exc, p.len) == (("X_NONE", len(code)) if len(code) <= 15 else ("X_LONG", 15)), (n, body, p.exc, p.len)
    # A prediction in the middle of an instruction, whose target would complete it to the right length
    lines, redos = simulate(SIM, [(3, 0x100, 1, 5, 100, {2: 11}, h("b811223344" + "909090909090" + "01c34040"))])[0]
    assert lines[0].redo and lines[0].redo_eip == 0x100 and not lines[0].places and redos == 1, "prediction inside an instruction"
    assert lines[1].places[0].imm == 0x44332211
    # More taken branches in one line. They catch up while CPUID, vector path, leaves one per clock
    code = h("0fa2") * 16 + h("eb08" + "90" * 8) * 3 + h("4040")
    lines, redos = simulate(SIM, [(3, 0x100, 1, 0, 100, {33: 42, 43: 52, 53: 62}, code)])[0]
    line = next(line for line in lines if line.places[0].eip == 0x120)
    assert redos == 0 and [(p.eip, p.taken) for p in line.places] == [(0x120, 1), (0x12a, 1), (0x134, 1)], "taken branches"
    assert line.target == 0x13e, "target of the last taken branch"
    # No end within 15 bytes: a length of 16 more than the true one must not pass for it
    for at in range(16):
        body = [h("8b448304")] + [h("40")] * 16 + [h("8b448304")] * 4
        lines, redos = simulate(SIM, [(3 | 1024, 0x100, 1, at, 100, {}, b"".join(body))])[0]
        places = [p for line in lines for p in line.places][:len(body)]
        assert redos == 1 and [p.len for p in places] == [len(b) for b in body], "end bits missing, offset %d" % at
    # Wrong bits that make 15 bytes one instruction: too long only with fourteen prefixes in front of the one taken for the opcode
    for first in ("6640", "2e90", "66672e0fa2", "f04003", "40", "660f0d03"):
        for at in range(16):
            code = h(first) + b"\x90" * 24
            lines, redos = simulate(SIM, [(3 | 2048, 0x100, 1, at, 100, {}, code)])[0]
            assert redos == 1 and all(p.exc != "X_LONG" for line in lines for p in line.places), (first, at, redos)
            assert lines[0].redo or lines[0].places, first
    # A fault behind a whole instruction whose end bit is missing is not a fault of this instruction
    for code in ("8b448304", "90", "b844332211", "2e2e0fa2", "d9f1"):
        for at in range(8):
            lines, redos = simulate(SIM, [(3 | 1024 | 256, 0x100, 1, at, 100, {}, h(code))])[0]
            places = [p for line in lines for p in line.places]
            assert redos == 1 and [(p.len, p.exc) for p in places] == [(len(h(code)), "X_NONE"), (0, "X_PAGE")], code
    # A fault behind the last byte: every shorter piece of an instruction needs it, the whole one does not
    n = 0
    for _ in range(count // 4):
        d = rng.randrange(2)
        before = [random_insn(rng, d, ["direct"])[0] for _ in range(rng.randrange(4))]
        b = random_insn(rng, d)[0]
        cut = rng.choice([0, rng.randrange(len(b))])
        kind, name = rng.choice([(256, "X_PAGE"), (512, "X_LIMIT")])
        mode = rng.choice([0, 32, 64, 128])
        code = b"".join(before) + b[:cut]
        lines, _ = simulate(SIM, [(3 * d | kind | mode, 0x100, rng.getrandbits(30), rng.randrange(32), 100, {}, code or b"")])[0] \
            if code else ([], 0)
        if not code:
            continue
        places = [p for line in lines for p in line.places]
        assert [p.len for p in places[:-1]] == [len(x) for x in before], (code.hex(), mode, [p.len for p in places])
        last = places[-1]
        assert (last.exc, last.eip, last.len) == (name, 0x100 + len(code) - cut, cut), (code.hex(), cut, mode, last.exc, last.eip)
        assert all(p.exc not in ("X_PAGE", "X_LIMIT") for p in places[:-1])
        n += 1
    print("PASS: rules, %d fetch faults" % n)


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    parts = sys.argv[4:] or "table map integer x87 stream rate rules".split()
    for part in parts:
        globals()["test_" + part](random.Random("%d %s" % (seed, part)), count)


if __name__ == "__main__":
    main()
