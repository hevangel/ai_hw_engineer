#!/usr/bin/env python3
"""A 16-bit real-mode program that loads segment registers and transfers far.

usage: gen_real.py SEED OUTPUT
Segment loads and stores in every form, stack changes, and far jumps, calls and
returns through several code segments that overlap the same bytes. lockstep.cpp
compares every instruction with Unicorn. Layout as in gen_p6.py, 16 bits.
"""
import random
import struct
import sys

seed, out = int(sys.argv[1]), sys.argv[2]
rng = random.Random(seed)
CS = 0x1000                                       # the program at 10000h
DATA = 0x8000                                     # offsets in the data segments
code = bytearray()
SELS = [0x1000, 0x1010, 0x1020, 0x1030, 0x1040, 0x2000, 0x2abc, 0x3000]
SREG = {"es": 0, "cs": 1, "ss": 2, "ds": 3, "fs": 4, "gs": 5}
PUSH = {"es": b"\x06", "cs": b"\x0e", "ss": b"\x16", "ds": b"\x1e", "fs": b"\x0f\xa0", "gs": b"\x0f\xa8"}
POP = {"es": b"\x07", "ss": b"\x17", "ds": b"\x1f", "fs": b"\x0f\xa1", "gs": b"\x0f\xa9"}
PREFIX = {"es": b"\x26", "cs": b"\x2e", "ss": b"\x36", "ds": b"", "fs": b"\x64", "gs": b"\x65"}
LXS = {"es": b"\xc4", "ds": b"\xc5", "ss": b"\x0f\xb2", "fs": b"\x0f\xb4", "gs": b"\x0f\xb5"}
w = lambda v: struct.pack("<H", v & 0xffff)


def emit(b):
    code.extend(b)


def mov_r(r, v):                                  # MOV r16, imm
    emit(bytes([0xb8 | r]) + w(v))


def data():
    return DATA + 2 * rng.randrange(0x200)


def load():
    s, v = rng.choice(["es", "ds", "fs", "gs", "es", "ds"]), rng.choice(SELS)
    how = rng.randrange(4)
    if how == 0:                                  # from a register
        r = rng.choice([0, 1, 2, 3])
        mov_r(r, v)
        emit(bytes([0x8e, 0xc0 | SREG[s] << 3 | r]))
    elif how == 1:                                # from memory
        m = data()
        emit(b"\xc7\x06" + w(m) + w(v))
        emit(bytes([0x8e, 0x06 | SREG[s] << 3]) + w(m))
    elif how == 2:                                # popped, with 16 or 32 bits
        if rng.random() < .5:
            emit(b"\x68" + w(v))
            emit(POP[s])
        else:
            emit(b"\x66\x68" + struct.pack("<I", v | rng.getrandbits(16) << 16))
            emit(b"\x66" + POP[s])
    else:                                         # a far pointer, with 16 or 32 bits
        m = data() & ~7
        wide = rng.random() < .5
        emit(b"\xc7\x06" + w(m) + w(rng.getrandbits(16)) + b"\xc7\x06" + w(m + 2) + w(rng.getrandbits(16) if wide else v))
        if wide:
            emit(b"\xc7\x06" + w(m + 4) + w(v))
        emit((b"\x66" if wide else b"") + LXS[s] + bytes([0x06 | rng.choice([1, 2, 3, 6, 7]) << 3]) + w(m))


def use():
    s = rng.choice(["es", "ds", "ss", "fs", "gs"])
    r = rng.choice([0, 1, 2, 3, 6, 7])
    op = rng.choice([0x89, 0x8b, 0x01, 0x03])     # MOV and ADD, both ways
    emit(PREFIX[s] + bytes([op, 0x06 | r << 3]) + w(data()))


def store():
    s = rng.choice(list(SREG))
    k = rng.randrange(3)
    if k == 0:
        emit((b"\x66" if rng.random() < .5 else b"") + bytes([0x8c, 0xc0 | SREG[s] << 3 | rng.choice([0, 1, 2, 3, 5, 6, 7])]))
    elif k == 1:
        emit(bytes([0x8c, 0x06 | SREG[s] << 3]) + w(data()))
    else:
        o = b"\x66" if rng.random() < .3 else b""
        emit(o + PUSH[s])
        emit(o + bytes([0x58 | rng.choice([0, 1, 2, 3])]))


def stack():                                      # another stack segment, then back
    v = rng.choice([0x1000, 0x1010, 0x1020])
    mov_r(0, v)
    emit(b"\x8e\xd0" if rng.random() < .5 else b"\x50\x17")   # MOV SS, AX or PUSH AX; POP SS
    emit(bytes([0x50 | rng.choice([1, 2, 3])]) * 2 + bytes([0x58 | rng.choice([1, 2, 3])]) * 2)


def far():
    """A far jump, call or return through another alias of the code"""
    d = rng.choice([1, 2, 0x10, 0x100])           # paragraphs below CS
    other, back = CS - d, 16 * d
    k = rng.randrange(3)
    if k == 0:                                    # JMP far, there and back
        emit(b"\xea" + w(len(code) + 5 + back) + w(other))
        emit(b"\x8c\xc8\x01\xc3")                 # MOV AX, CS; ADD BX, AX
        emit(b"\xea" + w(len(code) + 5) + w(CS))
    elif k == 1:                                  # through memory
        m = data() & ~7
        emit(b"\xc7\x06" + w(m) + b"\0\0" + b"\xc7\x06" + w(m + 2) + w(other))
        at = len(code) - 8                        # the offset stored first
        emit(b"\xff\x2e" + w(m))
        code[at:at + 2] = w(len(code) + back)
        emit(b"\x8c\xc8\x01\xc3" + b"\xea" + w(len(code) + 4 + 5) + w(CS))
    else:                                         # CALL far and RETF, perhaps dropping words
        n = rng.choice([0, 2, 4])
        wide = rng.random() < .4
        o = b"\x66" if wide else b""
        for _ in range(n // 2):
            emit(b"\x50")
        emit(b"\xeb\x00")
        skip = len(code) - 1
        sub = len(code)
        emit(b"\x8c\xc8\x01\xc3" + o + (b"\xca" + w(n) if n else b"\xcb"))
        code[skip] = len(code) - sub
        if wide:
            emit(b"\x66\x9a" + struct.pack("<I", sub + back) + w(other))
        else:
            emit(b"\x9a" + w(sub + back) + w(other))


emit(b"\xfa")
for r in (0, 1, 2, 3, 5, 6, 7):
    mov_r(r, rng.getrandbits(16))
# The stack is 16 bits wide: what is above SP in ESP does not count
emit(b"\x66\xbc" + struct.pack("<I", rng.randrange(1, 64) << 16))
for _ in range(rng.randrange(60, 200)):
    rng.choices([load, use, store, stack, far], [5, 5, 3, 1, 2])[0]()
    if rng.random() < .3:
        emit(rng.choice([b"\x40", b"\x43", b"\x01\xd8", b"\x31\xd1", b"\xf7\xe3"]))
emit(b"\xf4")
assert len(code) < 0x7000

image = bytearray(0x90000)
image[0x10000:0x10000 + len(code)] = code
for base in (0x18000, 0x28000, 0x32ac0 - 0x8000 + 0x8000, 0x38000):
    for i in range(base, base + 0x800):
        image[i] = rng.getrandbits(8)
image[0xffe0:0xffe8] = struct.pack("<II", 0x10000, 16)
open(out, "wb").write(image)
