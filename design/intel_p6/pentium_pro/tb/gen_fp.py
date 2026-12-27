#!/usr/bin/env python3
"""A 32-bit program of x87 and integer instructions, for lockstep.cpp.

usage: gen_fp.py SEED OUTPUT
Loads, arithmetic, compares, stores and FXCH, with branches that depend on the
results, so that mispredictions cancel x87 work. The stack never overflows or
underflows, which Unicorn does not notice. lockstep.cpp compares integer
registers after every instruction, the x87 registers after FNSTSW and at the
end, and memory at the end. Layout as in gen_p6.py; bit 7 of FFECh marks it.
"""
import random
import struct
import sys

seed, out = int(sys.argv[1]), sys.argv[2]
rng = random.Random(seed)
ORG, DATA, OUT = 0x10000, 0x40000, 0x42000
code = bytearray()
depth = 0                                         # x87 registers in use: ST0 to ST(depth-1)


def emit(*b):
    for x in b:
        code.extend(x if isinstance(x, (bytes, bytearray)) else bytes([x]))


def mem(opcode, reg, addr):
    emit(opcode, 0x05 | reg << 3, struct.pack("<I", addr))


def src(size):
    """An operand in the data window, or one that an earlier store has written"""
    base = DATA if rng.random() < .7 else OUT
    return base + size * rng.randrange(0x100)


def dst(size):
    return OUT + size * rng.randrange(0x100)


def sti():
    return rng.randrange(depth)


def push():
    global depth
    k = rng.randrange(8)
    if k == 0 and depth:
        emit(0xd9, 0xc0 + sti())                  # FLD ST(i)
    elif k == 1:
        emit(0xd9, rng.choice([0xe8, 0xee]))      # FLD1, FLDZ
    elif k in (2, 3):
        mem(0xd9, 0, src(4))
    elif k in (4, 5):
        mem(0xdd, 0, src(8))
    elif k == 6:
        mem(0xdb, 0, src(4))                      # FILD m32
    else:
        op, reg, n = rng.choice([(0xdf, 0, 2), (0xdf, 5, 8)])
        mem(op, reg, src(n))
    depth += 1


def pop():
    global depth
    k = rng.randrange(6)
    if k == 0:
        mem(0xd9, 3, dst(4))                      # FSTP m32
    elif k == 1:
        mem(0xdd, 3, dst(8))
    elif k == 2:
        mem(0xdb, 3, dst(4))                      # FISTP m32
    elif k == 3:
        op, reg, n = rng.choice([(0xdf, 3, 2), (0xdf, 7, 8)])
        mem(op, reg, dst(n))
    elif k == 4:
        emit(0xdd, 0xd8 + sti())                  # FSTP ST(i)
    elif depth > 1:
        emit(0xde, rng.choice([0xc0, 0xc8, 0xe0, 0xe8, 0xf0, 0xf8]) + rng.randrange(1, depth))
    else:
        mem(0xd9, 3, dst(4))
    depth -= 1


def work():
    """Leaves the depth as it is"""
    k = rng.randrange(12)
    if k in (0, 1, 2):                            # ST0 op ST(i), ST(i) op ST0
        emit(rng.choice([0xd8, 0xdc]), rng.choice([0xc0, 0xc8, 0xe0, 0xe8, 0xf0, 0xf8]) + sti())
    elif k == 3:                                  # with memory
        op, n = rng.choice([(0xd8, 4), (0xdc, 8)])
        mem(op, rng.choice([0, 1, 4, 5, 6, 7]), src(n))
    elif k == 4:
        emit(0xd9, rng.choice([0xe0, 0xe1, 0xfa, 0xfc, 0xd0]))
    elif k in (5, 6):
        emit(0xd9, 0xc8 + sti())                  # FXCH
    elif k == 7:                                  # store without popping
        op, reg, n = rng.choice([(0xd9, 2, 4), (0xdd, 2, 8), (0xdb, 2, 4), (0xdf, 2, 2)])
        mem(op, reg, dst(n))
    elif k == 8:
        emit(0xdd, 0xd0 + sti())                  # FST ST(i)
    elif k in (9, 10):
        compare()
    elif rng.random() < .5:                       # precision and rounding
        a = dst(2)
        emit(b"\x66\xc7\x05", struct.pack("<IH", a, 0x37f & ~0x300 | rng.choice([0, 2, 3]) << 8 | rng.randrange(4) << 10))
        mem(0xd9, 5, a)                           # FLDCW
    else:
        mem(0xd9, 7, dst(2))                      # FNSTCW


def compare():
    k = rng.randrange(4)
    if k == 0:
        emit(0xd8, 0xd0 + sti())                  # FCOM
    elif k == 1:
        emit(0xdd, 0xe0 + sti())                  # FUCOM
    elif k == 2:
        op, n = rng.choice([(0xd8, 4), (0xdc, 8)])
        mem(op, 2, src(n))
    else:
        emit(0xd8, 0xd0 + sti())
    emit(0xdf, 0xe0, 0x01, 0xc3)                  # FNSTSW AX; ADD EBX, EAX


def compare_and_pop():
    global depth
    n = 2 if depth >= 2 and rng.random() < .4 else 1
    if n == 2:
        emit(rng.choice([b"\xde\xd9", b"\xda\xe9"]))      # FCOMPP, FUCOMPP
    else:
        emit(rng.choice([0xd8, 0xdd]), 0)
        code[-1] = (0xd8 if code[-2] == 0xd8 else 0xe8) + sti()
    depth -= n
    emit(0xdf, 0xe0, 0x01, 0xc3)


def step():
    if depth == 0 or (depth < 8 and rng.random() < .25):
        push()
    elif rng.random() < .2:
        if rng.random() < .25:
            compare_and_pop()
        else:
            pop()
    else:
        work()
    if rng.random() < .3:
        emit(rng.choice([b"\x41", b"\x01\xca", b"\x31\xd1", b"\x0f\xaf\xd1", b"\x29\xcb", b"\xc1\xc2\x05"]))


def balanced(n):
    """n steps that leave the depth unchanged"""
    global depth
    start = depth
    for _ in range(n):
        step()
    while depth > start:
        pop()
    while depth < start:
        push()


emit(b"\xdb\xe3")                                 # FNINIT
for r in (0, 1, 2, 3, 6, 7):
    emit(0xb8 + r, struct.pack("<I", rng.getrandbits(32)))
for _ in range(rng.randrange(20, 60)):
    k = rng.randrange(10)
    if k == 0:                                    # a branch on data: often mispredicted
        emit(0xf7, 0xc3, struct.pack("<I", 1 << rng.choice([8, 10, 14, 0, 3])))   # TEST EBX, bit
        emit(0x0f, rng.choice([0x84, 0x85]), b"\0\0\0\0")
        at = len(code)
        balanced(rng.randrange(1, 8))
        code[at - 4:at] = struct.pack("<I", len(code) - at)
    elif k == 1:                                  # a loop
        emit(0xbd, struct.pack("<I", rng.randrange(2, 9)))   # MOV EBP, n
        top = len(code)
        balanced(rng.randrange(1, 6))
        emit(0x4d, 0x0f, 0x85, struct.pack("<i", top - len(code) - 7))    # DEC EBP; JNZ top
    elif k == 2 and rng.random() < .4:            # FNINIT with values on the stack
        emit(rng.choice([b"\xdb\xe3", b"\xdb\xe2"]))
        if code[-1] == 0xe3:
            depth = 0
    else:
        step()
emit(0xdf, 0xe0, 0xf4)                            # FNSTSW AX; HLT
assert len(code) < 0x8000

image = bytearray(0x90000)
image[ORG:ORG + len(code)] = code
specials32 = [0, 0x80000000, 0x3f800000, 0xbf800000, 0x7f800000, 0xff800000, 0x7fc00000, 0x00000001, 0x7f7fffff, 0x4f000000]
data = bytearray()
while len(data) < 0x800:
    k = rng.randrange(5)
    if k == 0:
        data += struct.pack("<I", rng.choice(specials32))
    elif k == 1:
        data += struct.pack("<f", rng.uniform(-1000, 1000))
    elif k == 2:
        data += struct.pack("<d", rng.choice([rng.uniform(-1e6, 1e6), rng.uniform(-1, 1), 1e300, -1e-300, 2.5]))
    elif k == 3:
        data += struct.pack("<i", rng.randrange(-100000, 100000))
    else:
        data += struct.pack("<I", rng.getrandbits(32))
data = data[:0x800]
# Unicorn does not quiet a signaling NaN on load as the processor does (tb_fpx checks that): only quiet ones
for i in range(0, 0x800, 4):
    v = struct.unpack_from("<I", data, i)[0]
    if v & 0x7f800000 == 0x7f800000 and v & 0x7fffff:
        struct.pack_into("<I", data, i, v | 0x400000)
for i in range(0, 0x800, 8):
    v = struct.unpack_from("<Q", data, i)[0]
    if v >> 52 & 0x7ff == 0x7ff and v & (1 << 52) - 1:
        struct.pack_into("<Q", data, i, v | 1 << 51)
image[DATA:DATA + 0x800] = data
image[0xffe0:0xfff0] = struct.pack("<IIII", ORG, 32, 0, 128)
open(out, "wb").write(image)
