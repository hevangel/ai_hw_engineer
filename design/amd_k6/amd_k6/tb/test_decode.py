#!/usr/bin/env python3
"""Tests of the predecoder and the instruction decoder.

usage: test_decode.py SIMULATOR SEED COUNT [part ...]     parts: table length stream rules vector
Environment: GEN=1 or 2 for a bench with the decoders of the K6-2
"""
import os
import random
import subprocess
import sys

import capstone
import unicorn
from unicorn import x86_const as ux

from risc86 import Machine, Op

HERE = os.path.dirname(os.path.abspath(__file__))
SIM = sys.argv[1]
M8 = os.environ.get("GEN", "0") != "0"
TABLE = os.path.join(HERE, "..", "..", "amd_k6_2", "tb", "decode_table.txt") if M8 else os.path.join(HERE, "decode_table.txt")
FIELDS = "valid vector branch call used ilen0 second count exc".split()
PREFIXES = {0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0x66, 0x67, 0xF0, 0xF2, 0xF3}


class Clock:
    def __init__(self, line):
        w = line.split()
        for name, v in zip(FIELDS, w):
            setattr(self, name, int(v))
        self.ipc, self.br_seq, self.br_target = (int(x, 16) for x in w[9:12])
        self.ops = [Op(x) for x in w[12:]]


def simulate(programs):
    """programs: (flags, eip, seed, offset, bytes); returns a list of clocks for each."""
    text = "".join("%d %x %d %d %s\n" % (f, e, s, o, bytes(b).hex()) for f, e, s, o, b in programs)
    out = subprocess.run([SIM], input=text, capture_output=True, text=True, check=True).stdout
    result = [[]]
    for line in out.splitlines():
        if line == ".":
            result.append([])
        else:
            result[-1].append(Clock(line))
    assert not result.pop() and len(result) == len(programs), "simulator output"
    return result


# 3DNow! operations by their last byte
NOW = [0xBF, 0x1D, 0xAE, 0x9E, 0xB0, 0x90, 0xA0, 0xA4, 0x94, 0xB4, 0x96, 0xA6, 0xB6, 0xA7, 0x97, 0x9A, 0xAA, 0x0D, 0xB7]


def modrm_tail(rng, m, a32, small=False):
    """SIB and displacement bytes for a mod r/m byte."""
    mod, rm, out = m >> 6, m & 7, b""
    if mod == 3:
        return out
    if a32:
        if rm == 4:
            sib = rng.randrange(256)
            out = bytes([sib])
            rm = 5 if sib & 7 == 5 and mod == 0 else 4
        n = 4 if mod == 2 or (mod == 0 and rm == 5) else mod
    else:
        n = 2 if mod == 2 or (mod == 0 and rm == 6) else mod
    if n == 4:
        return out + (rng.randrange(0x100000, 0x200000) if small else rng.getrandbits(32)).to_bytes(4, "little")
    return out + rng.randbytes(n)


def row_bytes(rng, codes, pattern, name):
    """An instruction of a table row for 32-bit code."""
    code = [int(c, 16) for c in codes.split()]
    if code[:2] == [0x0F, 0x0F]:                # 3DNow!: the last byte names the operation
        m = rng.randrange(0xC0, 0x100) if pattern[:2] == "11" else rng.randrange(0xC0)
        return b"\x0f\x0f" + bytes([m]) + modrm_tail(rng, m, True) + bytes([code[2]]) + rng.randbytes(8), m
    if pattern == "-" and name.startswith("BOUND"):
        pattern = "mm-xxx-xxx"
    if pattern in ("-", "xx-xxx-xxx") and not name.startswith("BOUND"):
        return bytes(code) + rng.randbytes(12), None
    if pattern[0] == "x":
        pattern = "mm" + pattern[2:]
    mod, reg, rm = pattern.split("-")
    m = (3 if mod == "11" else rng.randrange(3)) << 6
    m |= (rng.randrange(8) if reg == "xxx" else int(reg, 2)) << 3
    m |= rng.randrange(8) if rm == "xxx" else int(rm, 2)
    return bytes(code) + bytes([m]) + modrm_tail(rng, m, True) + rng.randbytes(8), m


# Rows whose printed operations the design does not follow (specification C6 to C10)
def expected(name, codes, modrm, kind, ops):
    base = name.split()[0]
    if base == "LEA":
        return kind, ["lea"]
    if name.startswith("CMP mreg16/32, imm8"):
        return kind, ["alu"]
    if base == "FLDENV":
        return "vector", []
    if base in ("FIST", "FISTP"):
        return kind, ["float", "fstore"]
    if base in ("FLD", "FLD1") and "mem" not in name or name == "FST ST(i)":
        return kind, ["float"]
    if codes == "AC":
        return kind, ["load", "alux"]           # LODSB: "alu" in the data sheet of the K6-2
    if codes == "D9 F7":
        return kind, ["float"]                  # FINCSTP: printed without an operation in the K6-2 data sheet
    if base in ("SAR", "SHL/SAL", "SHR", "ADC", "SBB"):
        ops = ["alux" if o == "alu" else o for o in ops]
    if codes == "90":
        ops = []
    return kind, ops


def names(ops):
    return [n for n in (o.name() for o in ops) if n != "nop"]


def test_table(rng, count):
    rows = [line.rstrip("\n").split(" | ") for line in open(TABLE)
            if not line.startswith("#")]
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32)
    programs, info, kinds = [], [], {}
    for codes, pattern, kind, ops, name in rows:
        for _ in range(max(4, count // 100)):
            b, m = row_bytes(rng, codes, pattern, name)
            if name.startswith("CMPXCH8B EDX") or name.startswith("MOV mreg16, seg") and m >> 3 & 7 > 5:
                continue                        # invalid
            ins = next(md.disasm(b, 0x1000), None)
            size = ins.size if ins else None
            # Offsets that let the predecoder see the whole instruction
            programs.append((3, 0x1000, 1, rng.randrange(0, 20), b))
            info.append((codes, m, kind, ops.split() if ops != "-" else [], name, size, b))
    bad = 0
    for (codes, m, kind, ops, name, size, b), clocks in zip(info, simulate(programs)):
        c = clocks[0]
        want, ops = expected(name, codes, m, kind, ops)
        sib = m is not None and m >> 6 != 3 and m & 7 == 4
        # Not predecodable: long, or vector for MMX and x87
        two = b[0] == 0x0F
        hidden = m is not None and m >> 6 == 0 and (m & 7 == 6 or (sib and two))
        first = codes.split()[0][0] == "D" and codes[:2] >= "D8" or (two and "m" in "".join(ops) and "alu" not in "".join(ops))
        if want == "short" and (hidden or (size or 0) > 7):
            want = "vector" if first and b[1] != 0x0F else "long"
        got = "vector" if c.vector else None
        shown = names(c.ops)
        ok = c.exc == 0 and bool(c.vector) == (want == "vector") and (size is None or c.ilen0 == size)
        if want != "vector" and ok:
            # A second instruction may have been decoded with it
            own = [o for i, o in enumerate(c.ops) if not c.second >> i & 1]
            shown = [n for n in names(own)]
            if "limm" not in ops:
                shown = [n for n in shown if n != "limm"]
            ok = sorted(shown) == sorted(ops)
            if len(ops) == 3 and ops[0] == "load" and ops[1][:3] == "alu" and ops[2] == "store":
                ok &= own[0].type == 2          # the load also checks for write access
            if want == "long":
                ok &= c.count == 1
        if c.count == 2 and want != "short":
            ok = False
        if not ok:
            bad += 1
            if bad < 15:
                print("table:", name, b.hex(), "want", want, ops, size, "got", got, shown, c.ilen0, c.exc)
        kinds[want] = kinds.get(want, 0) + 1
    print("table: %d encodings of %d rows, %d wrong; %s" % (len(info), len(rows), bad, kinds))
    return bad


def test_length(rng, count):
    """Length of every opcode in all four size combinations, against Capstone."""
    md = {}
    for d in (0, 1):
        md[d] = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32 if d else capstone.CS_MODE_16)
    programs, sizes = [], []
    for two in (0, 1):
        for op in range(256):
            if not two and (op in PREFIXES or op == 0x0F):
                continue
            for _ in range(max(8, count // 40) if op != 0x0F or not two else count if M8 else 0):
                d = rng.randrange(2)
                pre = [p for p in (0x66, 0x67) if rng.random() < 0.3]
                b = bytes(pre) + (b"\x0f" if two else b"") + bytes([op]) + rng.randbytes(14)
                if two and op == 0x0F:
                    m = rng.randrange(256)
                    b = bytes(pre) + b"\x0f\x0f" + bytes([m]) + modrm_tail(rng, m, bool(d) ^ (0x67 in pre)) + bytes([rng.choice(NOW)])
                ins = next(md[d].disasm(b, 0x1000), None)
                # Newer instructions share opcodes with nothing in the K6; VEX and EVEX with these
                if not ins or ins.mnemonic.startswith("v") and ins.mnemonic not in ("verr", "verw"):
                    continue
                if two and M8 and op in (0x0E, 0x0F) or two and M8 and op == 0x0D and b[len(pre) + 2] < 0xC0:
                    pass
                elif two and (op in (0x0D, 0x0E, 0x0F, 0x38, 0x3A, 0x78, 0x79, 0x70, 0xA6, 0xA7) or 0x10 <= op < 0x20
                            or 0x24 <= op < 0x40 and op != 0x31 or op in (0xB9, 0xC2, 0xC4, 0xC5, 0xC6, 0xFF)):
                    continue                    # SSE and later, undefined here
                programs.append((d | 2, 0x1000, 1, rng.randrange(0, 64), b[:15]))
                sizes.append((ins, b))
    bad = 0
    for (ins, b), clocks, p in zip(sizes, simulate(programs), programs):
        n = 0
        for c in clocks:
            if c.valid:
                n = c.ilen0                     # with prefixes of earlier clocks
                break
            n += c.used
        if n != ins.size or c.exc:
            bad += 1
            if bad < 15:
                print("length:", b.hex(), "D=%d" % (p[0] & 1), ins.mnemonic, ins.op_str, ins.size, "got", n, c.exc)
    print("length: %d instructions, %d wrong" % (len(sizes), bad))
    return bad


# ---- programs against Unicorn ------------------------------------------------------------------

REGS = [ux.UC_X86_REG_EAX, ux.UC_X86_REG_ECX, ux.UC_X86_REG_EDX, ux.UC_X86_REG_EBX,
        ux.UC_X86_REG_ESP, ux.UC_X86_REG_EBP, ux.UC_X86_REG_ESI, ux.UC_X86_REG_EDI]
SEGS = [ux.UC_X86_REG_ES, ux.UC_X86_REG_CS, ux.UC_X86_REG_SS, ux.UC_X86_REG_DS, ux.UC_X86_REG_FS, ux.UC_X86_REG_GS]
SPACE = 1 << 24


class Reference:
    def __init__(self, d, fill):
        self.d, self.fill, self.writes = d, fill, []
        self.uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_32 if d else unicorn.UC_MODE_16)
        self.uc.mem_map(0, SPACE)
        self.uc.mem_write(0, fill)
        self.uc.hook_add(unicorn.UC_HOOK_MEM_WRITE, lambda uc, a, addr, n, v, u: self.writes.append((addr, n)))

    def start(self, regs, flags, sel, base, code):
        for r, v in zip(REGS, regs):
            self.uc.reg_write(r, v)
        if not self.d:
            for r, v in zip(SEGS, sel):
                self.uc.reg_write(r, v)
        self.uc.reg_write(ux.UC_X86_REG_EFLAGS, flags)
        self.uc.mem_write(base, code)
        self.uc.ctl_flush_tb()
        self.touched = [(base, len(code))]

    def run(self, eip, count):
        self.writes = []
        try:
            self.uc.emu_start(eip, 0xFFFFFFFF, count=count)
        finally:
            self.touched += self.writes         # also when it stops at a bad address

    def restore(self):
        for a, n in self.touched:
            for x in range(a, a + n):
                x &= 0xFFFFFFFF                 # a store may wrap at 4 GB
                if x < SPACE:
                    self.uc.mem_write(x, self.fill[x:x + 1])


PLAIN = [0, 1, 4, 5, 6, 7] if M8 else list(range(8))     # without ADC and SBB, which the K6-2 vectors


def random_instruction(rng, d):
    """An instruction that the decoders handle without ROM."""
    pre = b""
    if rng.random() < 0.15:
        pre += b"\x66"
    if rng.random() < (0.06 if d else 0.25):
        pre += b"\x67"
    if rng.random() < 0.08:
        pre += bytes([rng.choice([0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65])])
    pre = bytes(rng.sample(list(pre), len(pre)))
    a32, d32 = bool(d) ^ (0x67 in pre), bool(d) ^ (0x66 in pre)
    z = lambda: rng.randbytes(4 if d32 else 2)
    m = rng.randrange(256) if rng.random() < 0.6 else rng.randrange(0xC0, 0x100)
    if a32 and m >> 6 != 3 and rng.random() < 0.3:
        m = m & 0xF8 | 4
    group = lambda n, m=m: bytes([m & 0xC7 | n << 3]) + modrm_tail(rng, m, a32, True)
    reg = lambda n: bytes([0xC0 | n << 3 | m & 7])
    tail = bytes([m]) + modrm_tail(rng, m, a32, True)
    k = rng.randrange(26)
    if k < 6:
        op = rng.choice(PLAIN) << 3 | rng.randrange(6)
        body = bytes([op]) + (tail if op & 7 < 4 else rng.randbytes(1) if op & 7 == 4 else z())
    elif k < 9:
        op = rng.choice([0x80, 0x81, 0x83, 0x83])
        body = bytes([op]) + group(rng.choice(PLAIN)) + (z() if op == 0x81 else rng.randbytes(1))
    elif k == 9:
        body = bytes([rng.randrange(0x40, 0x60)])
    elif k == 10:
        body = bytes([rng.randrange(0x50, 0x60)])
    elif k < 14:
        body = bytes([rng.choice([0x88, 0x89, 0x8A, 0x8B])]) + tail
    elif k == 14:
        op = rng.choice([0xC0, 0xC1, 0xD0, 0xD1, 0xD2, 0xD3])
        body = bytes([op]) + reg(rng.choice([4, 5, 7])) + (rng.randbytes(1) if op < 0xD0 else b"")
    elif k == 15:
        body = bytes([0x0F, rng.choice([0xB6, 0xB7, 0xBE, 0xBF])]) + tail
    elif k == 16:
        body = bytes([rng.choice([0x84, 0x85])]) + bytes([m | 0xC0])
    elif k == 17:
        m2 = m if m < 0xC0 else m & 0x3F
        body = b"\x8d" + bytes([m2]) + modrm_tail(rng, m2, a32, True)
    elif k == 18:
        op = rng.randrange(0xB0, 0xC0)
        body = bytes([op]) + (z() if op & 8 else rng.randbytes(1))
    elif k == 19:
        op = rng.choice([0xC6, 0xC7])
        body = bytes([op]) + group(0) + (z() if op & 1 else rng.randbytes(1))
    elif k == 20:
        op = rng.choice([0xF6, 0xF7])
        n = rng.choice([0, 2, 3])
        body = bytes([op]) + (reg(n) if n else group(0) + (z() if op & 1 else rng.randbytes(1)))
    elif k == 21:
        op = rng.choice([0xFE, 0xFF])
        m2 = m if m < 0xC0 else m & 0x3F
        n = rng.choice([0, 1, 6]) if op & 1 else rng.randrange(2)
        body = bytes([op]) + bytes([m2 & 0xC7 | n << 3]) + modrm_tail(rng, m2, a32, True)
    elif k == 22:
        body = bytes([rng.choice([0xA4, 0xA5, 0xAA, 0xAB, 0xAC, 0xAD, 0xC9, 0x90, 0x06, 0x1E]
                                 + list(range(0x91, 0x98)))])
    elif k == 23:
        op = rng.choice([0x68, 0x6A, 0xA8, 0xA9])
        body = bytes([op]) + (z() if op in (0x68, 0xA9) else rng.randbytes(1))
    elif k == 24:
        op = rng.randrange(0xA0, 0xA4)
        body = bytes([op]) + (rng.randrange(SPACE - 8).to_bytes(4, "little") if a32 else rng.randbytes(2))
    else:
        c = rng.randrange(3)
        if c == 0:
            body = b"\x8f" + group(0)
        elif c == 1:
            body = bytes([0x8C, 0xC0 | rng.randrange(6) << 3 | m & 7])
        elif d32:
            body = bytes([0x0F, 0xC8 | m & 7])          # BSWAP of 16 bits is undefined
        else:
            body = b"\x90"
    return pre + body


def last_branch(rng, d):
    pre = b"\x66" if not d and rng.random() < 0.1 else b""
    n = 4 if bool(d) ^ bool(pre) else 2
    far = lambda: rng.randrange(-0x700, 0x700).to_bytes(n, "little", signed=True)
    k = rng.randrange(6)
    if k < 2:
        return pre + bytes([rng.randrange(0x70, 0x80)]) + rng.randbytes(1)
    if k == 2:
        return pre + bytes([0x0F, rng.randrange(0x80, 0x90)]) + far()
    if k == 3:
        return pre + (b"\x67" if rng.random() < 0.3 else b"") + b"\xe2" + rng.randbytes(1)
    return pre + (b"\xe8" + far() if k == 4 else b"\xe9" + far() if rng.random() < 0.5 else b"\xeb" + rng.randbytes(1))


def test_stream(rng, count):
    fill = random.Random(5).randbytes(SPACE)
    refs = [Reference(d, fill) for d in (0, 1)]
    programs, info = [], []
    for _ in range(count):
        d = rng.randrange(2)
        code, starts = b"", []
        while len(code) < 70:
            starts.append(len(code))
            code += random_instruction(rng, d)
        starts.append(len(code))
        code += last_branch(rng, d)
        off = rng.randrange(0, 32)
        eip = 0x4000 + off
        flags = (rng.getrandbits(12) & 0x8D5 | 2) | (0x400 if rng.random() < 0.3 else 0)
        # The simulated stack segment has a B bit like Unicorn's
        programs.append((d | d << 1 | (4 if flags & 0x400 else 0) | rng.choice([0, 0, 8, 128]), eip,
                         rng.getrandbits(31), off, code))
        sel = [0] * 6 if d else [rng.randrange(0x1000, 0x9000) for _ in range(6)]
        regs = [rng.choice([rng.getrandbits(32) & 0x3FFFF, rng.getrandbits(32) & 0x3FFFFF, 0, 1]) for _ in range(8)]
        regs[4] = rng.randrange(0x1000, 0x8000) * 2 if not d else rng.randrange(0x200000, 0x300000)
        info.append((d, code, starts, eip, flags, sel, regs))
    wrong = groups = instrs = pairs = compared = 0
    for (d, code, starts, eip, flags, sel, regs), clocks, prog in zip(info, simulate(programs), programs):
        ref = refs[d]
        base = 0 if d else sel[1] << 4
        real_sel = sel if not d else [ref.uc.reg_read(s) for s in SEGS]
        ref.start(regs, flags, sel, base + eip, code)
        bases = {i: 0 if d else s << 4 for i, s in enumerate(sel)}
        image = {base + eip + i: v for i, v in enumerate(code)}
        m = Machine(regs, flags, real_sel, bases, lambda a: image.get(a, fill[a] if a < SPACE else 0))
        pos, done, message = 0, 0, None
        try:
            for c in clocks:
                if not c.valid:
                    pos += c.used
                    continue
                if c.vector:
                    message = "vector"
                    break
                for o in c.ops:
                    m.step(o)
                if any(a >= SPACE - 8 or base + eip <= a < base + eip + 128 for a in m.mem):
                    raise unicorn.UcError(6)
                filled = [o.name() != "nop" for o in c.ops]
                nop = any(code[starts[i]:starts[i + 1] if i + 1 < len(starts) else None].lstrip(
                    bytes(PREFIXES)) == b"\x90" for i in range(done, min(done + c.count, len(starts))))
                if filled != sorted(filled, reverse=True) and not nop:
                    message = "gap in the group"
                here = done
                pc = (eip + starts[done]) & (0xFFFFFFFF if d else 0xFFFF)
                ref.run(base + pc, c.count)
                pos += c.used
                done += c.count
                groups += 1
                instrs += c.count
                pairs += c.count == 2
                got = [r & 0xFFFFFFFF for r in m.r[:8]]
                want = [ref.uc.reg_read(r) for r in REGS]
                care = 0x8D5 & ~m.undefined
                f = ref.uc.reg_read(ux.UC_X86_REG_EFLAGS)
                if got != want:
                    message = "registers %s, Unicorn %s" % (["%x" % x for x in got], ["%x" % x for x in want])
                elif (f ^ m.flags) & care:
                    message = "flags %x, Unicorn %x, compared %x" % (m.flags, f, care)
                elif c.ipc != pc:
                    message = "address %x" % c.ipc
                elif done < len(starts) and not c.branch and pos - (starts[done]) not in (0, 1):
                    message = "length"
                for a in {x + i for x, n in ref.writes for i in range(n)}:
                    if m.mem.get(a) != ref.uc.mem_read(a, 1)[0]:
                        message = "memory %x" % a
                own = {x + i for x, n in ref.touched[1:] for i in range(n)}
                if set(m.mem) - own:
                    message = "extra store"
                if c.branch and message is None and done == len(starts):
                    now = ref.uc.reg_read(ux.UC_X86_REG_EIP)
                    taken = True if c.call else m.branch
                    if taken is not None:
                        target = c.br_target if taken else c.br_seq
                        if target & (0xFFFFFFFF if d else 0xFFFF) != now & (0xFFFFFFFF if d else 0xFFFF):
                            message = "branch to %x, Unicorn %x" % (target, now)
                    compared += 1
                if message:
                    break
            else:
                if done != len(starts):
                    message = "%d of %d instructions" % (done, len(starts))
        except unicorn.UcError:
            pass                                        # left the test memory
        if message:
            wrong += 1
            if wrong < 10:
                k = min(here if done else 0, len(starts) - 1)
                a, b = starts[k], (starts + [len(code)])[k + 1]
                print("stream: D=%d %s at instruction %d %s (next %s): %s" % (
                    d, code.hex(), k, code[a:b].hex(), code[b:b + 8].hex(), message))
        ref.restore()
    print("stream: %d programs, %d instructions in %d clocks with operations, %d pairs, %d final branches, %d wrong" % (
        count, instrs, groups, pairs, compared, wrong))
    return wrong


# ---- rules of pairing, prefixes and exceptions -------------------------------------------------

def clocks_text(clocks):
    """n: n instructions, v: vector, p: only prefix bytes, x<k>: exception."""
    return " ".join("x%d" % c.exc if c.exc else "v" if c.vector else "%d%s" % (c.count, "+" if c.used > c.ilen0 and c.count == 1 else "")
                    if c.valid else "p" for c in clocks)


def test_rules(rng, count):
    h = bytes.fromhex
    D, S16, ONE, NA, UD, ERR, FAULT, LIMIT = 3, 0, 8, 16, 32, 64, 256, 512
    cases = [
        ("two short", D, 0, "01d8 01cb", "2"),
        ("four short", D, 0, "01d8 01cb 40 41", "2 2"),
        ("single instruction mode", D | ONE, 0, "01d8 01cb", "1 1"),
        ("load and operate twice: four operations", D, 0, "034510 034d14", "2"),
        ("long after short", D, 0, "01d8 014510", "1 1"),
        ("short after long", D, 0, "014510 01d8 01d8", "1 2"),
        ("branch second", D, 0, "39d8 7410", "2"),
        ("branch first", D, 0, "7410 01d8", "1"),
        ("ADC needs the first decoder", D, 0, "01d8 11ca 40", "1 2"),
        ("MMX first", D, 0, "0ffcc1 40", "2"),
        ("MMX second", D, 0, "40 0ffcc1", "1 1"),
        ("x87 first", D, 0, "d8c1 40", "2"),
        ("x87 second", D, 0, "40 d8c1", "1 1"),
        ("EMMS", D, 0, "0f77", "v"),
        ("prefix and instruction", D, 0, "6601d8 40", "1 1"),
        ("prefix in the second decoder", D, 0, "40 6601d8 40", "1+ 2"),
        ("two prefixes", D, 0, "26660305 00002000 40", "p p 1 1"),
        ("two prefixes, 4-byte operand", D, 0, "263603450040", "p p 2"),
        ("prefix and MMX", D, 0, "260f6f4510 40", "p 2"),
        ("0Fh is not a prefix", D, 0, "0fb6c1 0fb6c1", "2"),
        ("[esi] is not predecoded", D, 0, "8b06 40", "1 1"),
        ("[esi+0] is", D, 0, "8b4600 40", "2"),
        ("MMX with [esi]", D, 0, "0f6f06", "v"),
        ("MMX with SIB and no displacement", D, 0, "0f6f0418", "v"),
        ("MOVZX with SIB and no displacement", D, 0, "0fb60418", "1"),
        ("eight bytes", D, 0, "0fb6841800000100 40", "1 1"),
        ("eight bytes, MMX", D, 0, "0f6f841800000100", "v"),
        ("seven bytes", D, 0, "8b841800000100 40", "2"),
        ("mod r/m byte in the next line", D, 31, "01d8 40", "1 1"),
        ("the same one byte earlier", D, 30, "01d8 40", "2"),
        ("SIB byte in the next line", D, 30, "8b0418 40", "1 1"),
        ("the same one byte earlier", D, 29, "8b0418 40", "2"),
        ("x87 in the last byte of a line", D, 31, "d8c1", "v"),
        ("0Fh with mod r/m in the last two bytes", D, 30, "0fb6c1", "1"),
        ("one byte before the end of a line", D, 31, "40 40", "2"),
        ("16-bit code", S16, 0, "01d8 01cb", "2"),
        ("16-bit code, length depends on D", S16, 0, "b83412 40", "1 1"),
        ("the same in the second decoder", S16, 0, "40 b83412 40", "1 1 1"),
        ("16-bit code, disp8", S16, 0, "8b4610 40", "2"),
        ("REP string", D, 0, "f3a4", "p v"),
        ("string", D, 0, "a4", "1"),
        ("REP elsewhere", D, 0, "f301d8", "1"),
        ("LOCK", D, 0, "f0014510", "p v"),
        ("LOCK without memory", D, 0, "f001d8", "p x3"),
        ("LOCK CMP", D, 0, "f0394510", "p x3"),
        ("LOCK XCHG", D, 0, "f0874510", "p v"),
        ("LOCK MOV", D, 0, "f0894510", "p x3"),
        ("LOCK BTS", D, 0, "f00fab4510", "p v"),
        ("LOCK BT", D, 0, "f00fa34510", "p x3"),
        ("15 bytes", D, 0, "26" * 13 + "01d8", "p " * 13 + "1"),
        ("16 bytes", D, 0, "26" * 14 + "01d8", "p " * 14 + "x2"),
        ("15 prefixes", D, 0, "26" * 15 + "40", "p " * 15 + "x2"),
        ("fetch fault behind a whole instruction", D | FAULT, 0, "01d8", "1 x1"),
        ("fetch fault inside an instruction", D | FAULT, 0, "40 0145", "1 x1"),
        ("too long comes before the fetch fault", D | FAULT, 0, "26" * 10 + "81840011111", "p " * 10 + "x2"),
        ("segment ends behind an instruction", D | LIMIT, 0, "01d8", "1 x7"),
        ("segment ends inside an instruction", D | LIMIT, 0, "40 0145", "1 x7"),
        ("segment ends behind a prefix", D | LIMIT, 0, "40 26", "1+ x7"),
        ("too long comes before the end of the segment", D | LIMIT, 0, "26" * 10 + "81840011111", "p " * 10 + "x2"),
        ("the limit comes before the fetch fault", D | LIMIT | FAULT, 0, "01d8", "1 x7"),
        ("x87 not available", D | NA, 0, "40 d8c1", "1 x4"),
        ("MMX not available", D | NA, 0, "0ffcc1", "x4"),
        ("EMMS not available", D | NA, 0, "0f77", "x4"),
        ("MMX with CR0.EM", D | UD | NA, 0, "0ffcc1", "x6"),
        ("x87 with a pending error", D | ERR, 0, "d8c1", "x5"),
        ("MMX with a pending error", D | ERR, 0, "0ffcc1", "x5"),
        ("EMMS with a pending error", D | ERR, 0, "0f77", "x5"),
        ("FNINIT with a pending error", D | ERR, 0, "dbe3", "v"),
        ("FNSTSW with a pending error", D | ERR, 0, "dfe0", "v"),
        ("FNSAVE with a pending error", D | ERR, 0, "dd7510", "v"),
        ("FNSTCW with a pending error", D | ERR, 0, "d97d10", "v"),
        ("FLDCW with a pending error", D | ERR, 0, "d96d10", "x5"),
        ("FSTP with a pending error", D | ERR, 0, "d95d10", "x5"),
        ("LEA with a register", D, 0, "8dc0", "v"),
        ("PSRAQ", D, 0, "0fe3c1", "v"),
    ]
    if M8:                                      # DS2 2.4 and tables 14 to 17
        other = {"ADC needs the first decoder": "1 v", "MMX second": "2",
                 "prefix and MMX": "1 1"}                                     # the second decoder takes it with the prefix
        cases = [(*c[:4], other.get(c[0], c[4])) for c in cases] + [
            ("two MMX", D, 0, "0ffcc1 0ffcc1", "2"),
            ("two multiplications", D, 0, "0fd5c1 0fe5c1", "2"),
            ("two 3DNow!", D, 0, "0f0fc19e 0f0fc2b4", "2"),
            ("two 3DNow! with loads", D, 0, "0f0f45109e 0f0f4a08b4", "2"),
            ("MMX and 3DNow!", D, 0, "0ffcc1 0f0fc2b4 40 0f0fc2b4", "2 2"),
            ("3DNow! and an integer operation", D, 0, "0f0fc2b4 40", "2"),
            ("x87 before MMX", D, 0, "d8c1 0ffcc1", "1 1"),
            ("x87 behind MMX", D, 0, "0ffcc1 d8c1", "1 1"),
            ("x87 behind 3DNow!", D, 0, "0f0fc1b4 d8c1", "1 1"),
            ("ADC with memory", D, 0, "114510", "v"),
            ("SBB with an immediate", D, 0, "83d801", "v"),
            ("ADC in the other group", D, 0, "80d001", "v"),
            ("FEMMS", D, 0, "0f0e", "v"),
            ("PREFETCH", D, 0, "0f0d4510", "v"),
            ("PREFETCHW", D, 0, "0f0d4d10", "v"),
            ("PREFETCH with another field", D, 0, "0f0d7d10", "v"),
            ("PREFETCH with a register", D, 0, "0f0dc0", "v"),
            ("3DNow! with an unknown last byte", D, 0, "0f0fc100", "x6"),
            ("the same in the second decoder", D, 0, "40 0f0fc18a", "1 x6"),
            ("3DNow! with [esi]", D, 0, "0f0f069e 40", "1 1"),
            ("3DNow! with SIB and no displacement", D, 0, "0f0f04189e", "1"),
            ("3DNow! of eight bytes", D, 0, "0f0f80000001009e 40", "1 1"),
            ("LOCK 3DNow!", D, 0, "f00f0fc19e", "p x3"),
            ("LOCK PREFETCH", D, 0, "f00f0d4510", "p x3"),
            ("prefix and 3DNow!", D, 0, "260f0f45109e 40", "1 1"),
            ("operand size and 3DNow!", D, 0, "660f0fc19e 40", "1 1"),
            ("REP and 3DNow!", D, 0, "f30f0fc19e 40", "1 1"),
            ("3DNow! not available", D | NA, 0, "0f0fc19e", "x4"),
            ("3DNow! with CR0.EM", D | UD | NA, 0, "0f0fc19e", "x6"),
            ("3DNow! with a pending error", D | ERR, 0, "0f0fc19e", "x5"),
            ("FEMMS with a pending error", D | ERR, 0, "0f0e", "x5"),
            ("FEMMS with CR0.EM", D | UD, 0, "0f0e", "x6"),
            ("PREFETCH with CR0.EM and TS", D | UD | NA | ERR, 0, "0f0d4510", "v"),
        ]
    else:
        cases += [("3DNow! on the K6", D, 0, "0f0fc19e", "v"), ("FEMMS on the K6", D, 0, "0f0e00", "x6")]
    result = simulate([(f, 0x1000, 1, off, h((text + "0" * (len(text.replace(" ", "")) % 2)).replace(" ", "")))
                       for _, f, off, text, _ in cases])
    bad = 0
    for (name, _, _, text, want), clocks in zip(cases, result):
        got = clocks_text(clocks)
        if got != want.strip():
            bad += 1
            print("rules: %s: %s: %s, expected %s" % (name, text, got, want))
    print("rules: %d cases, %d wrong" % (len(cases), bad))
    return bad


def test_vector(rng, count):
    """What a vectoring decode hands to the microcode in t1, t2, t6 and t7."""
    regs = [0x11111, 0x2222, 0x33333, 0x44444, 0x5000, 0x66666, 0x7777, 0x88888]
    stack = 0xABCD1234
    word = lambda a: (stack >> 8 * (a - 0x5000)) & 0xFF if 0x5000 <= a < 0x5004 else 0
    cases = [                                   # D, DF, bytes, t2, t1, t6, t7 less EIP
        (1, 0, "6B849810000000F6", 0xFFFFFFF6, 0x10, 0x11111 * 1 + 0x44444 * 4 + 0x10, 8),
        (1, 0, "C1642404 05", 5, 4, 0x5004, 5),
        (0, 0, "C1400405", 5, 4, 0xBBBF, 4),            # BX + SI + 4
        (0, 0, "67C1642404 05", 5, 4, 0x5004, 6),
        (1, 0, "9A78563412 0800", 0x12345678, 8, None, 7),
        (0, 0, "9A7856 0800", 0x5678, 8, None, 5),
        (1, 0, "C8341207", 0x1234, 7, None, 4),
        (1, 0, "F3A5", 4, 8, None, 2),
        (1, 1, "F3A5", 0xFFFFFFFC, 0xFFFFFFF8, None, 2),
        (1, 1, "F366AF", 0xFFFFFFFE, 0xFFFFFFFC, None, 3),
        (1, 0, "6E", 1, 2, None, 1),
        (1, 0, "C3", 4, 0, stack, None),
        (1, 0, "C20800", 4, 8, stack, None),
        (0, 0, "C20800", 2, 8, 0x1234, None),
        (1, 0, "CD21", 0x21, 0, None, 2),
        (1, 0, "0FBAE805", 5, None, None, 4),
    ]
    result = simulate([(3 * d | df << 2, 0x1000, 1, 0, bytes.fromhex(b)) for d, df, b, *_ in cases])
    bad = 0
    for (d, df, b, t2, t1, t6, t7), clocks in zip(cases, result):
        m = Machine(regs, 2, [0] * 6, [0] * 16, word)
        c = clocks[-1]
        for o in c.ops:
            m.step(o)
        got = m.r[9], m.r[8], m.r[13] & (0xFFFF if t6 == 0x1234 else 0xFFFFFFFF), m.r[14]
        want = t2, t1, t6, (0x12345678 if t2 == 4 else 0x5678) if t7 is None else 0x1000 + t7
        if not c.vector or c.exc or any(w is not None and w != g for w, g in zip(want, got)):
            bad += 1
            print("vector:", b, [w if w is None else hex(w) for w in want], [hex(g) for g in got])
    print("vector: %d cases, %d wrong" % (len(cases), bad))
    return bad


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    parts = sys.argv[4:] or ["table", "length", "stream", "rules", "vector"]
    wrong = sum(globals()["test_" + p](random.Random(seed), count) for p in parts)
    print("FAIL" if wrong else "PASS")
    sys.exit(bool(wrong))


if __name__ == "__main__":
    main()
