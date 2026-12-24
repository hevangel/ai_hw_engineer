#!/usr/bin/env python3
"""Random integer programs for the lockstep bench.

usage: gen_int.py SEED COUNT 16|32 OUTPUT [--straight]
The image is a 64-Kbyte boot ROM followed by memory from 10000h.
"""
import random
import struct
import sys

seed, count, mode, out = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
straight = "--straight" in sys.argv
rng = random.Random(seed)
BASE = 0x10000
DATA = 0x60000 if mode == 32 else 0x8000            # offset of the data window
SPAN = 0x4000
code = bytearray()
inner = False
W = mode // 8
le = lambda v, n: (v & (1 << 8 * n) - 1).to_bytes(n, "little")
r8 = lambda: rng.choice([0, 1, 2, 3, 0, 1, 2, 3, 4, 5, 6, 7])
ESP, EBP = 4, 5


def gp():
    """A register that is neither the stack nor the data pointer"""
    return rng.choice([0, 1, 2, 3, 6, 7])


def value(n):
    return rng.choice([0, 1, -1, 0x7f, 0x80, 0xff, 0x7fff, 0x8000, 0xffff, 0x7fffffff, 0x80000000, rng.getrandbits(32), rng.getrandbits(8), rng.getrandbits(16)]) & (1 << 8 * n) - 1


def rm_reg(reg, r):
    return bytes([0xc0 | reg << 3 | r])


def rm_mem(reg):
    """ModR/M for a data window operand; EBP points to its middle"""
    if mode == 32:
        k = rng.random()
        if k < 0.35:
            return bytes([0x45 | reg << 3, rng.randrange(256)])
        if k < 0.6:
            return bytes([0x85 | reg << 3]) + le(rng.randrange(-0x1000, 0x1000), 4)
        if k < 0.75:
            return bytes([0x05 | reg << 3]) + le(DATA + rng.randrange(SPAN - 8), 4)
        # [ebp + index*scale + disp8] after masking the index
        i = gp()
        code.extend(bytes([0x81, 0xe0 | i]) + le(rng.choice([0xff, 0x3f, 0x1ff]), 4))
        return bytes([0x44 | reg << 3, rng.randrange(4) << 6 | i << 3 | 5, rng.randrange(256)])
    k = rng.random()
    if k < 0.4:
        return bytes([0x46 | reg << 3, rng.randrange(256)])
    if k < 0.7:
        return bytes([0x86 | reg << 3]) + le(rng.randrange(-0x1000, 0x1000), 2)
    if k < 0.85:
        return bytes([0x06 | reg << 3]) + le(DATA + rng.randrange(SPAN - 8), 2)
    i = rng.choice([6, 7])
    code.extend(bytes([0x81, 0xe0 | i]) + le(0x3ff, 2))
    return bytes([0x42 + i - 6 | reg << 3, rng.randrange(256)])


def pre():
    """Operand size: returns prefix, size in bytes"""
    if rng.random() < 0.25:
        return b"\x66", 6 - W
    return b"", W


def seg_ds(m):
    return m


def ins():
    k = rng.randrange(100)
    p, n = pre()
    if k < 22:                                      # ALU r/m, r and r, r/m
        op, w = rng.randrange(8), rng.randrange(2)
        mem = rng.random() < 0.45
        d = rng.randrange(2) << 1
        reg = r8() if w == 0 else gp()
        m = rm_mem(reg) if mem else None
        if not mem:
            dst = r8() if w == 0 else gp()
            m = rm_reg(reg, dst)
        return (p if w else b"") + bytes([op << 3 | d | w]) + m
    if k < 30:                                      # ALU immediate
        op = rng.randrange(8)
        kind = rng.choice([0x80, 0x81, 0x83])
        size = 1 if kind == 0x80 else n
        mem = rng.random() < 0.4
        m = rm_mem(op) if mem else rm_reg(op, r8() if kind == 0x80 else gp())
        return (p if kind != 0x80 else b"") + bytes([kind]) + m + (le(value(size), size) if kind != 0x83 else bytes([rng.randrange(256)]))
    if k < 34:                                      # accumulator immediate, TEST
        op = rng.choice([o << 3 | 4 for o in range(8)] + [0xa8])
        w = rng.randrange(2)
        return (p if w else b"") + bytes([op | w]) + le(value(n if w else 1), n if w else 1)
    if k < 44:                                      # MOV
        w = rng.randrange(2)
        t = rng.randrange(5)
        reg = r8() if w == 0 else gp()
        if t == 0:
            return (p if w else b"") + bytes([0x88 | w]) + rm_mem(reg)
        if t == 1:
            return (p if w else b"") + bytes([0x8a | w]) + rm_mem(reg)
        if t == 2:
            return (p if w else b"") + bytes([0x88 | rng.randrange(2) << 1 | w]) + rm_reg(reg, r8() if w == 0 else gp())
        if t == 3:
            return (p if w else b"") + bytes([0xb0 | w << 3 | reg]) + le(value(n if w else 1), n if w else 1)
        return (p if w else b"") + bytes([0xc6 | w]) + rm_mem(0) + le(value(n if w else 1), n if w else 1)
    if k < 49:                                      # shifts and rotates
        w = rng.randrange(2)
        op = rng.randrange(8)
        kind = rng.choice([0xc0, 0xd0, 0xd2]) | w
        mem = rng.random() < 0.3
        m = rm_mem(op) if mem else rm_reg(op, r8() if w == 0 else gp())
        return (p if w else b"") + bytes([kind]) + m + (bytes([rng.randrange(40)]) if kind < 0xd0 else b"")
    if k < 53:                                      # INC, DEC, NOT, NEG, TEST
        w = rng.randrange(2)
        t = rng.randrange(3)
        mem = rng.random() < 0.4
        if t == 0 and w:
            return p + bytes([0x40 | rng.randrange(2) << 3 | gp()])
        if t == 1:
            op = rng.choice([0, 2, 3])
            m = rm_mem(op) if mem else rm_reg(op, r8() if w == 0 else gp())
            return (p if w else b"") + bytes([0xf6 | w]) + m + (le(value(n if w else 1), n if w else 1) if op == 0 else b"")
        op = rng.randrange(2)
        m = rm_mem(op) if mem else rm_reg(op, r8() if w == 0 else gp())
        return (p if w else b"") + bytes([0xfe | w]) + m
    if k < 58:                                      # multiplication
        t = rng.randrange(3)
        mem = rng.random() < 0.4
        if t == 0:
            w = rng.randrange(2)
            op = rng.choice([4, 5])
            m = rm_mem(op) if mem else rm_reg(op, r8() if w == 0 else gp())
            return (p if w else b"") + bytes([0xf6 | w]) + m
        reg = gp()
        m = rm_mem(reg) if mem else rm_reg(reg, gp())
        if t == 1:
            return p + b"\x0f\xaf" + m
        s = rng.randrange(2)
        return p + bytes([0x69 | s << 1]) + m + (bytes([rng.randrange(256)]) if s else le(value(n), n))
    if k < 60:                                      # division that cannot overflow
        w = rng.randrange(2)
        op = rng.choice([6, 7])
        r = rng.choice([1, 3, 6, 7]) if w else rng.choice([1, 2, 3, 5, 6, 7])
        if w == 0:
            code.extend(b"\xb4" + bytes([0]) + bytes([0x24, 0x7f]))                # mov ah,0; and al,7f
            code.extend(bytes([0x80, 0xc8 | r, 1]))                                # or r8,1
            return bytes([0xf6]) + rm_reg(op, r)
        code.extend(p + b"\x33\xd2" + p + b"\xd1\xe8" + p + bytes([0x83, 0xc8 | r, 1]))   # xor edx,edx; shr eax,1; or r,1
        return p + bytes([0xf7]) + rm_reg(op, r)
    if k < 64:                                      # MOVZX, MOVSX, SETcc, BSWAP
        t = rng.randrange(4)
        mem = rng.random() < 0.4
        if t < 2:
            b = rng.randrange(2)
            reg = gp()
            m = rm_mem(reg) if mem else rm_reg(reg, gp() if b else r8())
            return p + bytes([0x0f, (0xb6 if t else 0xbe) | b]) + m
        if t == 2:
            c = rng.randrange(16)
            return bytes([0x0f, 0x90 | c]) + (rm_mem(0) if mem else rm_reg(0, r8()))
        return (b"\x66" if mode == 16 else b"") + bytes([0x0f, 0xc8 | gp()])
    if k < 69:                                      # bit operations
        t = rng.randrange(3)
        mem = rng.random() < 0.4
        if t == 0:
            op = rng.randrange(4, 8)
            m = rm_mem(op) if mem else rm_reg(op, gp())
            return p + b"\x0f\xba" + m + bytes([rng.randrange(256)])
        if t == 1:
            reg = gp()
            if mem:                                 # keep the bit offset in the window
                code.extend(p + bytes([0x81, 0xe0 | reg]) + le(0xfff, n))
                m = rm_mem(reg) if mode == 32 and reg not in (6, 7) else bytes([(0x45 if mode == 32 else 0x46) | reg << 3, 0])
                if len(m) > 2 and m[0] & 7 == 4:
                    m = bytes([0x45 | reg << 3, 0])
            else:
                m = rm_reg(reg, gp())
            return p + bytes([0x0f, rng.choice([0xa3, 0xab, 0xb3, 0xbb])]) + m
        reg = gp()
        src = gp()
        code.extend(p + bytes([0x83, 0xc8 | src, 1 << rng.randrange(7)]))          # defined result
        return p + bytes([0x0f, 0xbc | rng.randrange(2)]) + rm_reg(reg, src)
    if k < 71:                                      # SHLD, SHRD
        reg = gp()
        m = rm_mem(reg) if rng.random() < 0.4 else rm_reg(reg, gp())
        c = rng.randrange(1, 8 * n)
        if rng.randrange(2):
            code.extend(bytes([0xb1, c]))
            return p + bytes([0x0f, rng.choice([0xa5, 0xad])]) + m
        return p + bytes([0x0f, rng.choice([0xa4, 0xac])]) + m + bytes([c])
    if k < 79:                                      # stack
        t = rng.randrange(7)
        if t == 0:
            return bytes([0x50 | gp()])
        if t == 1:
            return bytes([0x68]) + le(value(W), W)
        if t == 2:
            return bytes([0x6a, rng.randrange(256)])
        if t == 3:
            return bytes([0xff]) + rm_mem(6)
        if t == 4:
            return bytes([0x58 | gp()])
        if t == 5:
            return b"\x9c"
        code.extend(bytes([0x50 | gp()]))
        return bytes([0x8f]) + rm_mem(0)
    if k < 82:                                      # exchanges
        w = rng.randrange(2)
        t = rng.randrange(4)
        reg = r8() if w == 0 else gp()
        mem = rng.random() < 0.5
        m = rm_mem(reg) if mem else rm_reg(reg, r8() if w == 0 else gp())
        if t == 0:
            return (p if w else b"") + bytes([0x86 | w]) + m
        if t == 1:
            return p + bytes([0x90 | rng.choice([1, 2, 3, 6, 7])])
        return (b"\xf0" if mem and rng.random() < 0.3 else b"") + (p if w else b"") + bytes([0x0f, (0xb0 if t == 2 else 0xc0) | w]) + m
    if k < 86:                                      # single byte operations
        return rng.choice([b"\x98", b"\x99", b"\x66\x98", b"\x66\x99", b"\x9e", b"\x9f", b"\xf5", b"\xf8", b"\xf9", b"\x90", b"\x27", b"\x2f", b"\x37", b"\x3f",
                           b"\xd4\x0a", b"\xd5\x0a", b"\xfc"])
    if k < 88:                                      # LEA
        return p + b"\x8d" + rm_mem(gp())
    if k < 91:                                      # strings
        w = rng.randrange(2)
        op = rng.choice([0xa4, 0xaa, 0xac, 0xa6, 0xae]) | w
        big = b"\x66" if mode == 16 else b""
        for r in (6, 7):
            code.extend(bytes([0xb8 | r]) + le(DATA + 0x400 + rng.randrange(0x1000), W))
        rep = b""
        if rng.random() < 0.6:
            code.extend(bytes([0xb9]) + le(rng.randrange(20), W))
            rep = rng.choice([b"\xf3", b"\xf2"]) if op & 0xfe in (0xa6, 0xae) else b"\xf3"
        return (rng.choice([b"\xfd", b"\xfc", b"\xfc"])) + rep + (p if w else b"") + bytes([op])
    if straight:
        return b"\x90"
    if k < 97:                                      # forward conditional branch over random code
        body = block(rng.randrange(1, 5))
        c = rng.randrange(16)
        if len(body) < 120 and rng.random() < 0.8:
            return bytes([0x70 | c, len(body)]) + body
        return bytes([0x0f, 0x80 | c]) + le(len(body), W) + body
    if k < 98:                                      # counted loop
        body = block(2, loop=True)
        n0 = rng.randrange(1, 9)
        head = bytes([0xc7, 0x05 if mode == 32 else 0x06]) + le(DATA + SPAN + 16, W) + le(n0, W)
        tail = bytes([0xff, 0x0d if mode == 32 else 0x0e]) + le(DATA + SPAN + 16, W)
        d = -(len(body) + len(tail) + 2)
        if d >= -128:
            return head + body + tail + bytes([0x75, d & 0xff])
        return head + body + tail + b"\x0f\x85" + le(d - (W + 0), W)
    # call and return
    body = block(2, loop=True)
    body = body + b"\xc3"
    return bytes([0xeb, len(body)]) + body + b"\xe8" + le(-(len(body) + 1 + W), W) if len(body) < 127 else b"\x90"


def block(n, loop=False):
    global code, inner
    save, code = code, bytearray()
    outer, inner = inner, inner or loop
    loop = inner                                    # also for branches inside a loop
    for _ in range(n):
        for _ in range(50):
            mark = len(code)
            i = ins()
            # no nested loops, keep the stack balanced inside loops
            if loop and (i[:1] in (b"\xc7", b"\xeb", b"\x68", b"\x6a", b"\x9c") and mode or i[0] & 0xf0 == 0x50 or i[0] in (0xff, 0x8f, 0x74, 0x75)):
                del code[mark:]
                continue
            code.extend(i)
            break
    body, code = bytes(code), save
    inner = outer
    return body


for i in range(count):
    if i % 24 == 0:                                 # reset the pointers
        if mode == 32:
            code.extend(b"\xbc" + le(DATA - 0x1000, 4) + b"\xbd" + le(DATA + SPAN // 2, 4))
        else:
            code.extend(b"\xbc" + le(DATA - 0x1000, 2) + b"\xbd" + le(DATA + SPAN // 2, 2))
    i = ins()
    code.extend(i)
code.extend(b"\x0f\x09\xf4")

image = bytearray(0x80000 + 0x10000)
image[0x10000:0x10000 + len(code)] = code
assert len(code) < (0x40000 if mode == 32 else 0x6000), len(code)
d0 = DATA if mode == 32 else BASE + DATA
image[d0 - 0x2000:d0 + SPAN + 64] = rng.randbytes(SPAN + 64 + 0x2000)
gdt = 0x10000 - 0x400
rom = bytearray(65536)
if mode == 32:
    # LGDT needs RAM contents: the boot code copies the table from the ROM
    table = struct.pack("<QQQ", 0, 0x00cf9b000000ffff, 0x00cf93000000ffff)
    rom[0x100:0x118] = table
    rom[0x120:0x126] = struct.pack("<HI", 0x3ff, gdt)
    boot = bytes.fromhex("fa fc 2e 0f 01 16 20 01 b8 c0 0f 8e c0 31 ff be 00 01 b9 0c 00 f3 2e a5")
    boot += bytes.fromhex("0f 20 c0 66 25 fe ff ff 9f 66 83 c8 01 0f 22 c0")
    boot += bytes.fromhex("66 ea") + le(0x10000, 4) + le(8, 2)
    # segments are loaded by the first instructions of the program
    setup = bytes.fromhex("66 b8 10 00 8e d8 8e c0 8e d0 8e e0 8e e8") + b"\xbc" + le(DATA - 0x1000, 4) + bytes.fromhex("31 c0 31 db 31 c9 31 d2 31 f6 31 ff 0f 20 c0 0f 22 c0")
    image[0xfc00:0xfc18] = table
    start = 0x10000 + len(setup)
    image[0x10000 + len(setup):0x10000 + len(setup) + len(code)] = code
    image[0x10000:0x10000 + len(setup)] = setup
else:
    boot = bytes.fromhex("fa fc 0f 20 c0 66 25 fe ff ff 9f 0f 22 c0 b8 00 10 8e d8 8e c0 8e d0 8e e0 8e e8 bc") + le(DATA - 0x1000, 2) + b"\x66\x31\xc0\x66\x31\xdb\x66\x31\xc9\x66\x31\xd2\x66\x31\xf6\x66\x31\xff\xea" + le(0, 2) + le(0x1000, 2)
    start = 0x10000
rom[0:len(boot)] = boot
rom[0xfff0:0xfff5] = b"\xea\x00\x00\x00\xf0"
# Where the comparison starts, and the mode, for the bench
rom[0xffe0:0xffe8] = struct.pack("<II", start, mode)
image[:0x10000] = rom
open(out, "wb").write(image)
