#!/usr/bin/env python3
"""Random programs with every integer instruction the decoders translate.

usage: gen_p6.py SEED COUNT 16|32 OUTPUT [--cover]
Every address form, operand size and prefix may occur. Registers of an
address get their values right before, so that it falls into the data window.
Image: 64 Kbytes at 0 with start address and mode at FFE0h, then the program
segment at 10000h (in 32-bit mode the segments are flat).
"""
import random
import struct
import sys

seed, count, mode, out = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
rng = random.Random(seed * 2 + (mode == 32))
D32 = mode == 32
ORG = 0x10000 if D32 else 0
WIN, SPAN = (0x60000, 0x2000) if D32 else (0xA000, 0x2000)
STACK = 0x70000 if D32 else 0xF000
LOW = 0x4000                                      # window for 16-bit addresses in 32-bit code
code = bytearray()
used = set()
inside = False                                    # in a routine
le = lambda v, n: (v & (1 << 8 * n) - 1).to_bytes(n, "little")
R = rng.random
ESP, EBP = 4, 5


def value(n):
    return rng.choice([0, 1, 0xffffffff, 0x7f, 0x80, 0xff, 0x7fff, 0x8000, 0xffff, 0x7fffffff, 0x80000000, rng.getrandbits(32), rng.getrandbits(8), rng.getrandbits(16)]) & (1 << 8 * n) - 1


def setreg(r, v):
    code.extend((b"" if D32 else b"\x66") + bytes([0xb8 | r]) + le(v, 4))


def address(a32, spread=0):
    """ModR/M (mod and rm), SIB, displacement; and the registers it needs"""
    base = LOW if D32 and not a32 else WIN
    ea = base + 0x200 + rng.randrange(SPAN - 0x400)
    if R() < .5:
        ea &= ~7
    if not a32:
        md, rm = rng.randrange(3), rng.randrange(8)
        regs = [(3, 6), (3, 7), (5, 6), (5, 7), (6,), (7,), (5,), (3,)][rm]
        if md == 0 and rm == 6:
            return bytes([6]), le(ea, 2), []
        d = [0, rng.randrange(-128, 128), rng.randrange(-32768, 32768)][md]
        rest = ea - d
        if len(regs) == 2:
            v = rng.getrandbits(16)
            setreg(regs[0], v | rng.getrandbits(16) << 16)
            rest -= v
        setreg(regs[-1], rest & 0xffff | rng.getrandbits(16) << 16)
        return bytes([md << 6 | rm]), le(d, [0, 1, 2][md]), list(regs)
    md, rm = rng.randrange(3), rng.randrange(8)
    d = [0, rng.randrange(-128, 128), rng.randrange(-0x100000, 0x100000)][md]
    if rm != 4:
        if md == 0 and rm == 5:
            return bytes([5]), le(ea, 4), []
        setreg(rm, ea - d)
        return bytes([md << 6 | rm]), le(d, [0, 1, 4][md]), [rm]
    b, x, s = rng.randrange(8), rng.randrange(8), rng.randrange(4)
    n = [0, 1, 4][md]
    if b == ESP and inside:                       # keep the return address
        return address(a32)
    if b == ESP:                                  # its value is fixed: the stack is the window
        x = ESP
        d = rng.randrange(-0x40, 0x40) if md == 1 else 0 if md == 0 else rng.randrange(-0x100, 0x100)
        return bytes([md << 6 | 4, s << 6 | x << 3 | b]), le(d, n), [ESP]
    if b == 5 and md == 0:
        n = 4
        if x == ESP:
            return bytes([4, s << 6 | x << 3 | b]), le(ea, 4), []
        v = rng.getrandbits(20)
        setreg(x, v)
        return bytes([4, s << 6 | x << 3 | b]), le(ea - (v << s), 4), [x]
    if x == ESP:
        setreg(b, ea - d)
    elif x == b:
        v = rng.randrange(-60, 60) if md == 1 else 0
        if md == 0:
            return address(a32)
        k = 1 + (1 << s)
        if md == 1:
            v = (ea + 100) // k
            if not -128 <= ea - v * k < 128:
                return address(a32)
        else:
            v = rng.getrandbits(18)
        d = ea - v * k
        setreg(b, v)
    else:
        v = rng.getrandbits(32)
        setreg(x, v)
        setreg(b, ea - d - (v << s))
    return bytes([md << 6 | 4, s << 6 | x << 3 | b]), le(d, n), [b, x]


def sizes(w=None):
    """operand prefix and size of the operand, address prefix and size"""
    o32 = R() < .5 if w is None else w
    a32 = D32 if R() < .8 else not D32
    p = [b"\x66"] if o32 != D32 else []
    p += [b"\x67"] if a32 != D32 else []
    if R() < .04:
        p.append(rng.choice([b"\x26", b"\x2e", b"\x36", b"\x3e", b"\x64", b"\x65"]))
    rng.shuffle(p)
    return b"".join(p), 4 if o32 else 2, a32


def gpr(byte=False):
    r = rng.randrange(8)
    return r if byte or r != ESP else rng.choice([0, 1, 2, 3, 5, 6, 7])


def ins(op, reg=None, imm=0, w8=False, mem=None, lockable=False, w=None, regop=None):
    """An instruction with ModR/M. imm: 0, 1 or 'z' bytes; mem: only, never, either"""
    p, n, a32 = sizes(w)
    r = reg if reg is not None else gpr(w8 if regop is None else regop)
    m = R() < .5 if mem is None else mem
    if m:
        rm, d, regs = address(a32)
        if lockable and R() < .3:
            p = b"\xf0" + p
    else:
        rm, d = bytes([0xc0 | gpr(w8)]), b""
    rm = bytes([rm[0] | r << 3]) + rm[1:]
    k = {0: 0, 1: 1, "z": n}[imm]
    code.extend(p + op + rm + d + le(value(4), k))
    used.add((op.hex(), r if reg is not None else "", m))


def one(*b, w=None, imm=0):
    p, n, _ = sizes(w)
    if p and p[0] in (0x67,):
        p = b""
        n = mode // 8
    k = n if imm == "z" else imm
    code.extend(p + bytes(b) + le(value(4), k))
    used.add((bytes(b).hex(), "", False))


def arith():
    w = rng.randrange(2)
    k = rng.randrange(24)
    b = lambda v: bytes([v])
    if k < 5:
        op = rng.randrange(8)
        f = rng.randrange(4)
        if f < 2: ins(b(op << 3 | f << 1 | w), w8=not w, lockable=f == 0 and op != 7)
        elif f == 2: one(op << 3 | 4 | w, imm="z" if w else 1)
        else:
            o = rng.choice([0x80, 0x81, 0x83, 0x82] if not D32 or True else [])
            ins(b(o), reg=op, imm="z" if o == 0x81 else 1, w8=o in (0x80, 0x82))
    elif k == 5: one(rng.choice([0x40, 0x48]) | gpr())
    elif k == 6: ins(b(0xfe | w), reg=rng.randrange(2), w8=not w, lockable=True)
    elif k == 7: ins(b(0xf6 | w), reg=rng.choice([2, 3]), w8=not w, lockable=True)
    elif k == 8: ins(b(0xf6 | w), reg=0, imm="z" if w else 1, w8=not w)
    elif k == 9: ins(b(0xf6 | w), reg=rng.choice([4, 5]), w8=not w)
    elif k == 10: divide()
    elif k == 11: ins(b(rng.choice([0xd0, 0xd2]) | w), reg=rng.randrange(8), w8=not w) if R() < .7 else ins(b(0xc0 | w), reg=rng.randrange(8), imm=1, w8=not w)
    elif k == 12: ins(b(0xc0 | w), reg=rng.randrange(8), imm=1, w8=not w)
    elif k == 13: ins(b"\x0f" + b(rng.choice([0xa4, 0xac])), imm=1)
    elif k == 14: ins(b"\x0f" + b(rng.choice([0xa5, 0xad])))
    elif k == 15: ins(b"\x0f" + b(0x40 | rng.randrange(16)))
    elif k == 16: ins(b"\x0f" + b(0x90 | rng.randrange(16)), reg=0, w8=True)
    elif k == 17: ins(b"\x0f" + b(rng.choice([0xb6, 0xb7, 0xbe, 0xbf])), w8=False) if R() < .5 else ins(b"\x0f" + b(rng.choice([0xb6, 0xbe])), w8=True, regop=False)
    elif k == 18: ins(b"\x0f\xaf") if R() < .4 else ins(b(0x69), imm="z") if R() < .5 else ins(b(0x6b), imm=1)
    elif k == 19: ins(b"\x0f" + b(rng.choice([0xbc, 0xbd]))) if R() < .5 else ins(b"\x0f\xba", reg=rng.randrange(4, 8), imm=1)
    elif k == 20: bittest()
    elif k == 21: one(rng.choice([0x27, 0x2f, 0x37, 0x3f, 0x98, 0x99, 0x9e, 0x9f, 0xf5, 0xf8, 0xf9, 0xfc, 0xfd]))
    elif k == 22:
        if R() < .5: code.extend((b"" if D32 else b"\x66") + b"\x0f" + b(0xc8 | gpr())); used.add(("0fc8", "", False))
        else: one(rng.choice([0xd4, 0xd5]), imm=0); code.append(rng.choice([10, 16, 7, 1, 255]))
    elif R() < .3: ins(b"\x0f\x1f", reg=0)
    else: ins(b(0x84 | w), w8=not w)


def divide():
    """DIV and IDIV whose quotient fits"""
    s = rng.randrange(3)
    neg = rng.randrange(2)
    n = 1 << s
    q, d = value(n), max(1, value(n))
    if neg:
        sg = lambda v: v - (1 << 8 * n) if v >> 8 * n - 1 else v
        q, d = max(sg(q), 1 - (1 << 8 * n - 1)), sg(d) or 1
        r = rng.randrange(abs(d))
        v = q * d + (r if q * d > 0 else -r if q * d < 0 else 0)
        if not -(1 << 8 * n - 1) < v // d if d else 0: v = q * d
    else:
        v = q * d + rng.randrange(d)
    if s == 0:
        setreg(0, v & 0xffff | rng.getrandbits(16) << 16)
    else:
        setreg(0, v & (1 << 8 * n) - 1)
        setreg(2, v >> 8 * n & (1 << 8 * n) - 1)
    r = 3
    setreg(r, d & (1 << 8 * n) - 1)
    p = b"" if s == 0 or (s == 2) == D32 else b"\x66"
    if R() < .5:
        code.extend(p + bytes([0xf6 | (s > 0), 0xc0 | (6 + neg) << 3 | r]))
    else:
        disp = WIN + rng.randrange(SPAN - 8)
        m = bytes([5]) + le(disp, 4) if D32 else bytes([6]) + le(disp, 2)
        code.extend(p + bytes([0x88 | (s > 0), m[0] | r << 3]) + m[1:])
        code.extend(p + bytes([0xf6 | (s > 0), m[0] | (6 + neg) << 3]) + m[1:])
    used.add(("f6" if s == 0 else "f7", 6 + neg, False))


def bittest():
    op = rng.choice([0xa3, 0xab, 0xb3, 0xbb])
    if R() < .4:
        return ins(b"\x0f" + bytes([op]), mem=False)
    # The offset register must not be part of the address
    ea, r = WIN + 0x800 + rng.randrange(SPAN - 0x1000), gpr()
    o32 = R() < .5
    off = rng.randrange(-0x2000, 0x2000)
    setreg(r, off if o32 else off & 0xffff | rng.getrandbits(16) << 16)
    code.extend((b"\x66" if o32 != D32 else b"") + bytes([0x0f, op, (5 if D32 else 6) | r << 3]) + le(ea, 4 if D32 else 2))
    used.add(("0f%02x" % op, "", True))


def move():
    w = rng.randrange(2)
    k = rng.randrange(15)
    b = lambda v: bytes([v])
    if k < 5: ins(b(0x88 | rng.randrange(2) << 1 | w), w8=not w)
    elif k == 5: ins(b(0xc6 | w), reg=0, imm="z" if w else 1, w8=not w)
    elif k == 6: one(0xb8 | gpr(), imm="z") if w else one(0xb0 | rng.randrange(8), imm=1)
    elif k == 7: ins(b(0x86 | w), w8=not w, lockable=True)
    elif k == 8: one(0x90 | gpr())
    elif k == 9: ins(b(0x8d), mem=True)
    elif k == 10:
        a32 = R() < .5
        ea = (WIN if D32 == a32 or not D32 else LOW) + rng.randrange(SPAN - 8)
        code.extend((b"\x67" if a32 != D32 else b"") + (b"\x66" if R() < .3 else b"") + b(0xa0 | rng.randrange(4)) + le(ea, 4 if a32 else 2))
        used.add(("a0", "", True))
    elif k == 11: ins(b"\x0f" + b(0xb0 | w), w8=not w, lockable=True)
    elif k == 12: ins(b"\x0f" + b(0xc0 | w), w8=not w, lockable=True)
    elif k == 13:
        if R() < .5:                              # equal
            ea = WIN + rng.randrange(SPAN - 16)
            m = lambda r, d: bytes([(5 if D32 else 6) | r << 3]) + le(ea + d, 4 if D32 else 2)
            p = b"" if D32 else b"\x66"
            code.extend(p + b"\x8b" + m(0, 0) + p + b"\x8b" + m(2, 4) + b"\x0f\xc7" + m(1, 0))
        else: ins(b"\x0f\xc7", reg=1, mem=True, lockable=True)
        used.add(("0fc7", 1, True))
    else:
        setreg(3, WIN + rng.randrange(SPAN - 0x100))
        code.append(0xd7)
        used.add(("d7", "", True))


def stack():
    k = rng.randrange(13)
    p, n, _ = sizes()
    p = b"\x66" if n != mode // 8 else b""
    r = rng.randrange(8)
    if k == 0: code.extend(p + bytes([0x50 | r])); used.add(("50", r, False)); fix(n)
    elif k == 1:                                  # push and pop, also of ESP
        code.extend(p + bytes([0x50 | r]) + p + bytes([0x58 | r])); used.add(("58", r, False))
    elif k == 2: code.extend(p + bytes([0x50 | gpr()]) + p + bytes([0x58 | gpr()]))
    elif k == 3: code.extend(p + b"\x60" + p + b"\x61"); used.add(("61", "", False))
    elif k == 4: code.extend(p + b"\x68" + le(value(4), n) + p + bytes([0x58 | gpr()])); used.add(("68", "", False))
    elif k == 5: code.extend(p + b"\x6a" + le(value(1), 1) + p + bytes([0x58 | gpr()])); used.add(("6a", "", False))
    elif k == 6: ins(b"\xff", reg=6, w=n == 4); fix(n)
    elif k == 7:
        code.extend(p + bytes([0x50 | gpr()]))
        if R() < .3 and D32:                      # the address uses ESP after the increment
            code.extend(p + bytes([0x8f, 0x44, 0x24, 0xf0]))
            used.add(("8f", "esp", True))
        else:
            ea = WIN + rng.randrange(SPAN - 8)
            code.extend(p + b"\x8f" + (b"\x05" + le(ea, 4) if D32 else b"\x06" + le(ea, 2)) if R() < .6 else p + bytes([0x8f, 0xc0 | gpr()]))
            used.add(("8f", 0, True))
    elif k == 8:
        lv = rng.choice([0, 0, 1, 2, 3, 5, 31, 33])
        size = rng.randrange(64)
        code.extend((b"" if D32 else b"\x66") + bytes([0xbd]) + le(STACK - 0x200 + rng.randrange(64), 4))
        code.extend(p + b"\xc8" + le(size, 2) + bytes([lv]) + (b"\x66" if n != mode // 8 and not D32 else b"" if n == mode // 8 else b""))
        used.add(("c8", min(lv, 3), True))
        reset()
    elif k == 9:
        setreg(EBP, STACK - 0x100 + rng.randrange(0x100))
        code.extend(p + b"\xc9"); used.add(("c9", "", True))
        reset()
    elif k == 10: code.extend(p + bytes([0x54]) + p + bytes([0x58 | gpr()]))
    elif k == 11:
        code.extend(p + b"\x9c" + p + bytes([0x58 | gpr()])); used.add(("9c", "", False))
    else: reset()


def fix(n):
    """Undo a push: LEA leaves the flags"""
    if D32: code.extend(b"\x8d\x64\x24" + le(n, 1))
    else: reset()


def reset():
    setreg(ESP, STACK - 4 * rng.randrange(16) - rng.choice([0, 0, 0, 1, 2]))


def string():
    op = rng.choice([0xa4, 0xa5, 0xa6, 0xa7, 0xaa, 0xab, 0xac, 0xad, 0xae, 0xaf])
    p, n, a32 = sizes()
    w = LOW if D32 and not a32 else WIN
    code.append(0xfc | rng.randrange(2))
    hi = (lambda v: v) if a32 else (lambda v: v | rng.getrandbits(16) << 16)
    s = w + 0x400 + rng.randrange(SPAN - 0x800)
    setreg(6, hi(s))
    setreg(7, hi(s + rng.randrange(-40, 40) if R() < .5 else w + 0x400 + rng.randrange(SPAN - 0x800)))
    if R() < .7:
        setreg(1, hi(rng.choice([0, 1, 2, 3, rng.randrange(40)])))
        if op in (0xa6, 0xa7, 0xae, 0xaf) and R() < .7:   # equal parts
            q = b"\x67" if a32 != D32 else b""
            save = rng.randrange(1, 12)
            code.extend(b"\xfc" + (b"" if a32 or True else b""))
            setreg(1, hi(save)); setreg(0, 0x01010101 * rng.randrange(256))
            code.extend(b"\x57" + q + b"\xf3\xaa" + b"\x5f" if a32 == D32 else b"")
            setreg(6, hi(s)); setreg(7, hi(s)) if R() < .5 else None
            setreg(1, hi(rng.randrange(20)))
        p = bytes([rng.choice([0xf2, 0xf3])]) + p
    code.extend(p + bytes([op]))
    used.add(("%02x" % op, "rep" if 0xf2 in p or 0xf3 in p else "", True))


def simple(n):
    for _ in range(n):
        rng.choice([arith, arith, move])()


def patch8(at):
    code[at] = len(code) - at - 1 & 0xff


def branch():
    k = rng.randrange(12)
    z = mode // 8
    if k < 3:                                     # forward over something, short or near
        c = rng.randrange(16)
        if R() < .5:
            code.extend(bytes([0x70 | c, 0])); at = len(code) - 1
            simple(rng.randrange(1, 3))
            if len(code) - at - 1 < 128: patch8(at)
            used.add(("70", c, False))
        else:
            code.extend(bytes([0x0f, 0x80 | c]) + le(0, z)); at = len(code)
            simple(rng.randrange(1, 4))
            code[at - z:at] = le(len(code) - at, z)
            used.add(("0f80", c, False))
    elif k == 3:                                  # counted loop: DEC, LOOP, LOOPE, LOOPNE
        kind = rng.randrange(4)
        n = rng.randrange(1, 9)
        memory = WIN + SPAN + 0x100
        abs_ = (lambda: b"\x05" + le(memory, 4)) if D32 else (lambda: b"\x06" + le(memory, 2))
        code.extend(b"\xc7" + abs_() + le(n, z))  # the counter is in memory
        top = len(code)
        simple(rng.randrange(1, 4))
        if kind == 0:
            m = abs_()
            code.extend(b"\xff" + bytes([m[0] | 1 << 3]) + m[1:])
            back(b"\x75", top)
        else:
            m = abs_()
            code.extend(b"\x8b" + bytes([m[0] | 1 << 3]) + m[1:] + b"\x49" + b"\x89" + bytes([m[0] | 1 << 3]) + m[1:] + b"\x41")
            code.extend([b"", b"\x39\xc0", b"\x83\xc9\x00"][kind - 1])
            if len(code) + 2 - top > 128 or kind == 0:
                code.extend(b"\x49"); back(b"\x75", top)
            else: back(bytes([[0xe2, 0xe1, 0xe0][kind - 1]]), top)
            used.add((["e2", "e1", "e0"][kind - 1], "", False))
    elif k == 4:                                  # JECXZ and JCXZ
        setreg(1, rng.choice([0, 1, 0x10000]))
        code.extend((b"\x67" if R() < .5 else b"") + b"\xe3\x00"); at = len(code) - 1
        code.extend(bytes([0x40 | gpr()])); patch8(at); used.add(("e3", "", False))
    elif k == 5:                                  # jump with rubbish behind it
        code.extend(b"\xeb\x00"); at = len(code) - 1
        code.extend(rng.randbytes(rng.randrange(20))); patch8(at); used.add(("eb", "", False))
    elif k == 6:
        n = rng.randrange(300)
        code.extend(b"\xe9" + le(n, z) + rng.randbytes(n)); used.add(("e9", "", False))
    elif k < 10 and routines:                     # calls: direct, by register, memory, ESP
        t = rng.choice(overlaps if R() < .5 else routines) + ORG
        q = rng.randrange(4)
        if q < 2: code.extend(b"\xe8" + le(t - (len(code) + ORG + 1 + z), z)); used.add(("e8", "", False))
        elif q == 2:
            r = gpr(); setreg(r, t); code.extend(bytes([0xff, 0xd0 | r])); used.add(("ff", 2, False))
        else:
            memory = WIN + SPAN + 0x120
            m = le(memory, z)
            code.extend(b"\xc7" + bytes([5 if D32 else 6]) + m + le(t, z) + b"\xff" + bytes([0x15 if D32 else 0x16]) + m); used.add(("ff", 2, True))
    elif k == 10:                                 # jump through a register or a table
        r = gpr()
        setreg(r, 0); at = len(code) - 4
        if R() < .5: code.extend(bytes([0xff, 0xe0 | r]) + rng.randbytes(rng.randrange(8))); used.add(("ff", 4, False))
        else:
            m = le(WIN + SPAN + 0x140, z)
            code.extend(b"\x89" + bytes([(5 if D32 else 6) | r << 3]) + m + b"\xff" + bytes([0x25 if D32 else 0x26]) + m); used.add(("ff", 4, True))
        code[at:at + 4] = le(len(code) + ORG, 4)
    else:                                         # stack adjusting return
        n = rng.choice([0, 4, 8])
        code.extend(b"\x68" + le(0, z)); at = len(code)
        code.extend(b"\xc2" + le(n, 2) + rng.randbytes(3))
        code[at - z:at] = le(len(code) + ORG, z)
        fix(-n) if D32 else reset()
        used.add(("c2", "", False))


def back(op, top):
    d = top - len(code) - 2
    if d >= -128: code.extend(op + le(d, 1))
    else: code.extend(b"\x0f" + bytes([op[0] + 0x10]) + le(top - len(code) - 2 - mode // 8, mode // 8))


routines = []
inside = True
code.extend(b"\xe9" + le(0, mode // 8)); first = len(code)
for i in range(6):                                # routines call earlier ones: return stack overflow
    at = len(code)
    simple(rng.randrange(1, 4))
    if routines and i:
        code.extend(b"\xe8" + le(routines[-1] - (len(code) + 1 + mode // 8), mode // 8))
    code.append(0xc3)
    routines.append(at)
# Bytes with two meanings: entered at the second address, a jump ends in the middle
# or at the end of the instruction that starts at the first one. The branch target
# buffer then predicts a jump where there is none, or to the wrong target
overlaps = []
def overlap(body, second):
    code.extend(bytes([0x90]) * rng.randrange(16))
    overlaps.extend([len(code), len(code) + second])
    code.extend(body)
for _ in range(2):
    overlap(b"\xb8\xeb\x05" + (b"\x90\x90\x40\x40\x40\xc3" if D32 else b"\x40\x40\x40\x40\x40\xc3"), 1)
    overlap(b"\xb8\x90\x90\xeb\x03\x40\x40\x40\xc3" if D32 else b"\xb8\xeb\x03\x40\x40\x40\xc3", 3 if D32 else 1)
if not D32:
    overlap(b"\xe9\xeb\x00\xc3" + rng.randbytes(0xea) + b"\xc3", 1)
inside = False
code[first - mode // 8:first] = le(len(code) - first, mode // 8)
for r in range(8):
    setreg(r, value(4))
reset()
LIMIT = 0x4F000 if D32 else 0x9C00
for i in range(count):
    if len(code) > LIMIT: break
    rng.choices([arith, move, stack, string, branch], [8, 5, 2, 1, 4])[0]()
code.extend(b"\xf4")

image = bytearray(0x90000)
for i in range(LOW, LOW + SPAN): image[i] = rng.getrandbits(8)
a = 0x10000 + WIN if not D32 else WIN
for i in range(a, a + SPAN): image[i] = rng.getrandbits(8)
image[0x10000:0x10000 + len(code)] = code
image[0xffe0:0xffe8] = struct.pack("<II", 0x10000, mode)
open(out, "wb").write(image)
if "--cover" in sys.argv:
    print(*sorted("/".join(map(str, u)) for u in used), sep="\n")
