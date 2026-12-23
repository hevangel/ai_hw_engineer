"""x87 instruction forms and random operands for the p5_fpu vectors."""
import struct

# FCMOV/FCOMI (CPU-model dependent) and FNSTSW AX are excluded at this
# level. Transcendental results go through tb/x87_model.py (correctly
# rounded libm), as in the oracle.
TRANS = set()
TRANSCENDENTAL = {(0x0e, r) for r in (0, 1, 2, 3)} | {(0x0f, r) for r in (1, 3, 6, 7)}


def reg_forms():
    forms = []
    for op in range(64):
        for rm in range(8):
            if (op, rm) in TRANS:
                continue
            if op in (0x0a,) and rm != 0:
                continue
            if op == 0x0c and rm in (2, 3, 6, 7):
                continue
            if op == 0x0d and rm == 7:
                continue
            if op in (0x15, 0x33) and rm != 1:
                continue
            if op == 0x1c and rm > 4:
                continue
            if op in (0x14, 0x16, 0x17, 0x1f, 0x2e, 0x2f, 0x3f, 0x3c,
                      0x10, 0x11, 0x12, 0x13, 0x18, 0x19, 0x1a, 0x1b, 0x1d, 0x1e, 0x3d, 0x3e):
                continue
            forms.append((op, rm))
    return forms


# Memory forms: op -> (load bytes, store bytes)
MEM = {}
for op in range(64):
    if not op & 8:
        MEM[op] = ([4, 4, 8, 2][op >> 4], 0)
for op, sz in ((0x08, 4), (0x18, 4), (0x28, 8), (0x38, 2), (0x1d, 10), (0x3c, 10), (0x3d, 8), (0x0d, 2)):
    MEM[op] = (sz, 0)
for op, sz in ((0x0a, 4), (0x0b, 4), (0x1a, 4), (0x1b, 4), (0x2a, 8), (0x2b, 8), (0x3a, 2), (0x3b, 2),
               (0x1f, 10), (0x3e, 10), (0x3f, 8), (0x0f, 2), (0x2f, 2), (0x19, 4), (0x29, 8),
               (0x39, 2)):
    MEM[op] = (0, sz)


def x80(sign, exp, mant):
    return (sign << 79) | (exp << 64) | mant


def rand_x80(rng):
    k = rng.randrange(20)
    s = rng.getrandbits(1)
    m = rng.getrandbits(64) | (1 << 63)
    if k == 0:
        return x80(s, 0, 0)
    if k == 1:
        return x80(s, 0x7fff, 1 << 63)
    if k == 2:
        return x80(s, 0x7fff, (3 << 62) | rng.getrandbits(62))                  # QNaN
    if k == 3:
        return x80(s, 0x7fff, (1 << 63) | (rng.getrandbits(62) or 1))            # SNaN
    if k == 4:
        return x80(s, 0, rng.getrandbits(63))                                    # denormal
    if k == 5:
        return x80(s, rng.randrange(1, 0x7fff), rng.getrandbits(63))             # unnormal
    if k == 6:
        e = rng.choice([0x3fff + rng.randrange(0, 64), 0x3ffe, 0x3fff])
        return x80(s, e, m & ~((1 << rng.randrange(0, 64)) - 1))                 # integer-ish
    if k == 7:
        return x80(s, rng.choice([1, 2, 0x7ffe, 0x7ffd, 0x3c01, 0x3f81, 0x43fe, 0x407e]), m)
    if k in (9, 10, 11):
        # moderate magnitudes for the transcendental forms
        return x80(s, 0x3fff + rng.randrange(-12, 12), m)
    if k == 8:
        # near a single or double rounding boundary
        low = rng.choice([0x7ff, 0x400, 0x3ff, 0x401, 0xff_ffff_ffff, 0x80_0000_0000, 0x7f_ffff_ffff])
        return x80(s, 0x3fff + rng.randrange(-40, 40), (m & ~0xff_ffff_ffff) | low)
    return x80(s, 0x3fff + rng.randrange(-70, 70), m)


def rand_mem(rng, n):
    k = rng.randrange(8)
    if n == 4:
        if k == 0:
            return rng.choice([0, 0x80000000, 0x7f800000, 0xff800000, 0x7fc00000, 0x7f800001,
                               rng.getrandbits(23), 0x80000000 | rng.getrandbits(23)])
        if k == 1:
            return struct.unpack("<I", struct.pack("<f", float(rng.randrange(-1000, 1000))))[0]
        return rng.getrandbits(32)
    if n == 8:
        if k == 0:
            return rng.choice([0, 1 << 63, 0x7ff0000000000000, 0x7ff8000000000000, 0x7ff0000000000001,
                               rng.getrandbits(52), (1 << 63) | rng.getrandbits(52)])
        if k == 1:
            return struct.unpack("<Q", struct.pack("<d", rng.randrange(-10 ** 6, 10 ** 6) / 8))[0]
        return rng.getrandbits(64)
    if n == 2:
        return rng.getrandbits(16)
    if n == 10:
        if k < 3:   # packed BCD
            v = 0
            for i in range(9):
                v |= (rng.randrange(10) | rng.randrange(10) << 4) << (8 * i)
            return v | (rng.getrandbits(1) << 79)
        return rand_x80(rng)
    raise ValueError(n)


def env_image(cw, sw, tag, regs):
    img = struct.pack("<IIIIIII", cw, sw, tag, 0, 0, 0, 0)
    for r in regs:
        img += r.to_bytes(10, "little")
    return img
