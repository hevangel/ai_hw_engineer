#!/usr/bin/env python3
"""x87 vectors for tb_fpu.sv with a real Intel processor as the oracle.

QEMU keeps no x87 exception flags but ZE, never faults on the register
stack and computes FPREM and the transcendentals in double precision, so it
cannot check p5_fpu with REF = 0. tb/x87_host.c runs each instruction on the
host instead: FRSTOR, the instruction, FNSAVE.

    test_fpu_hw.py run COUNT SEED OUT      vectors from this machine
    test_fpu_hw.py record COUNT SEED FILE  save this machine's results
    test_fpu_hw.py replay FILE OUT         vectors from a saved file

A saved file holds the seed and only the outputs, so that the check runs on
any machine (tb/x87_hw_vectors.txt.xz).

Differences between the host and the P5 that the vectors leave out:
condition codes the manual calls undefined, and up to TOL units in the last
place in the transcendental results (241430-004 sec. 6.2.10 only bounds the
P5's error to 1 ulp).
"""
import lzma
import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from x87_forms import MEM, TRANSCENDENTAL, env_image, rand_mem, rand_x80, reg_forms, x80  # noqa: E402

TOL = 2
# Not in the Pentium, or undocumented aliases.
SKIP = {0x0b, 0x22, 0x23, 0x29, 0x32, 0x38, 0x39, 0x3a, 0x3b}
FISTTP = {0x19, 0x29, 0x39}
C0, C1, C2, C3 = 0x100, 0x200, 0x400, 0x4000


def forms():
    regs = [f for f in reg_forms() if f[0] not in SKIP and f != (0x1c, 0) and f != (0x1c, 1) and f != (0x1c, 4)]
    regs += [f for f in regs if f[0] in (0x0c, 0x0e, 0x0f)] * 2
    return regs, [op for op in sorted(MEM) if op not in FISTTP]


def draw(rng, regs, mems):
    if rng.randrange(3):
        op, rm = rng.choice(regs)
        mem = False
    else:
        op, rm, mem = rng.choice(mems), 6, True
    modrm = (0 if mem else 0xc0) | ((op & 7) << 3) | rm
    masks = 0x3f if rng.randrange(3) else rng.getrandbits(6)
    cw = 0x0040 | masks | (rng.choice((0, 2, 3, 3)) << 8) | (rng.randrange(4) << 10)
    top = rng.randrange(8)
    sw = (rng.getrandbits(16) & 0x4700) | (rng.getrandbits(7) & 0x7f if rng.randrange(3) == 0 else 0) | (top << 11)
    sw &= ~(~cw & 0x3f)                       # nothing pending
    empty = rng.getrandbits(8) & rng.getrandbits(8) if rng.randrange(3) == 0 else 0
    if op in (0x0d, 0x1d, 0x3c, 0x3d) or (mem and op & 7 == 0 and op & 8) or op == 0x08 or (op, rm) in ((0x0e, 4), (0x0e, 2), (0x0f, 3)):
        if rng.randrange(8):
            empty |= 1 << ((top - 1) & 7)      # room to push
    tag = sum((3 if empty >> i & 1 else 0) << (2 * i) for i in range(8))
    st = [rand_x80(rng) for _ in range(8)]
    k = rng.randrange(4)
    if k == 0 and st[1] >> 64 & 0x7fff not in (0, 0x7fff):      # close operands: cancellation, exact halves
        st[1] = st[0] ^ (rng.getrandbits(1) << 79) ^ rng.choice((0, 1, 2, 1 << 63 - rng.randrange(1, 40)))
    elif k == 1:                                             # near the ends of the exponent range
        for i in range(2):
            st[i] = x80(rng.getrandbits(1), rng.choice((1, 2, 40, 0x7ffe, 0x7ffd, 0x3fff, 0x1fff, 0x2000, 0x5ffe)),
                        1 << 63 | rng.getrandbits(63) & rng.choice((0, -1, -1 << 40)))
    if not mem and (op, rm) in TRANSCENDENTAL and rng.randrange(8):
        s, m = rng.getrandbits(1), 1 << 63 | rng.getrandbits(63)
        e = 0x3fff + rng.randrange(-20, 8) if rng.randrange(4) else 0x3fff + rng.randrange(-70, 62)
        if (op, rm) == (0x0e, 0):                           # F2XM1: -1 to 1
            e = min(e, 0x3ffe)
        if (op, rm) == (0x0f, 1):                           # FYL2XP1: below 1 - sqrt(2)/2
            e = min(e, 0x3ffc)
        if (op, rm) == (0x0e, 1):
            s = 0
            if rng.randrange(4) == 0:                       # powers of two
                m = 1 << 63
        st[0] = x80(s, e, m)
        if (op, rm) in ((0x0f, 0), (0x0e, 5)):
            st[1] = x80(rng.getrandbits(1), min(max(e - rng.randrange(-3, 90), 1), 0x7ffe), 1 << 63 | rng.getrandbits(63))
            if rng.randrange(4) == 0:
                st[0] = x80(s, e, rng.randrange(1, 64) << 58 | 1 << 63)
                st[1] = x80(0, 0x3fff + rng.randrange(-3, 3), rng.randrange(1, 64) << 58 | 1 << 63)
        else:
            st[1] = x80(rng.getrandbits(1), 0x3fff + rng.randrange(-20, 20), 1 << 63 | rng.getrandbits(63))
    if not mem and (op, rm) == (0x0f, 1) and 0x3ffd <= st[0] >> 64 & 0x7fff < 0x7fff:
        st[0] = x80(rng.getrandbits(1), 0x3ffc - rng.randrange(8), 1 << 63 | rng.getrandbits(63))   # undefined beyond
    size = max(MEM[op]) if mem else 0
    load = mem and MEM[op][0]
    mval = rand_mem(rng, load) if load else 0
    if load == 10 and op == 0x3c:                            # packed BCD digits only
        mval = sum(rng.randrange(10) << (4 * i) for i in range(18)) | rng.getrandbits(1) << 79
    if mem and MEM[op][1]:
        mval = 0xa5a5a5a5a5a5a5a5a5a5                        # shows whether the store happened
    if mem and op == 0x0d:
        mval = rng.choice((0x0040, rng.getrandbits(16) & 0xf0c0)) | rng.getrandbits(6) | (rng.choice((0, 2, 3)) << 8) | (rng.randrange(4) << 10)
    return op, rm, mem, modrm, cw, sw, tag, st, mval, size


def undefined(op, rm, mem, st0, sw_in, sw):
    """Status bits not to compare: undefined in the manual."""
    if mem or (op, rm) not in TRANSCENDENTAL:
        cmp = op & 7 in (2, 3) and (not mem or not op & 8) or (op, rm) == (0x0c, 4) or op in (0x2c, 0x2d, 0x15, 0x33)
        if cmp or (op, rm) == (0x0c, 5):
            return 0
        return C0 | C2 | C3
    if (op, rm) in ((0x0f, 0), (0x0e, 5)):                     # FPREM: C0, C1, C3 hold the quotient when C2 = 0
        return C0 | C1 | C3 if sw & (C2 | 1) else 0
    # log2 of a power of two is exact; the host reports PE all the same.
    if (op, rm) == (0x0e, 0) and st0 & (1 << 79) - 1 == 0x3fff << 64 | 1 << 63 or op == 0x0e and rm == 1 and st0 & (1 << 64) - 1 == 1 << 63:
        return C0 | C1 | C2 | C3 | 0x80a0
    # Transcendentals: rounding direction and, near the ends, underflow follow the internal precision.
    return C0 | C3 | (0 if sw & ~sw_in & 0x41 == 0x41 else C1) | (0 if (op, rm) in ((0x0e, 2), (0x0f, 3), (0x0f, 6), (0x0f, 7)) else C2)


def inputs(count, seed):
    rng = random.Random(seed)
    regs, mems = forms()
    return [draw(rng, regs, mems) for _ in range(count)]


def host(vectors):
    data = b"".join(bytes((0xd8 | v[0] >> 3, v[3])) + env_image(v[4] | 0xffff0000, v[5] | 0xffff0000, v[6] | 0xffff0000, v[7]) +
                    v[8].to_bytes(16, "little") for v in vectors)
    with tempfile.TemporaryDirectory() as d:
        exe = f"{d}/x87"
        subprocess.run(["gcc", "-O2", "-o", exe, str(Path(__file__).parent / "x87_host.c")], check=True)
        out = subprocess.run([exe], input=data, stdout=subprocess.PIPE, check=True).stdout
    assert len(out) == 124 * len(vectors), "the host stopped early"
    results = []
    for i in range(len(vectors)):
        r = out[124 * i:124 * i + 124]
        cw, sw, tag = (int.from_bytes(r[j:j + 2], "little") for j in (0, 4, 8))
        st = [int.from_bytes(r[28 + 10 * j:38 + 10 * j], "little") for j in range(8)]
        results.append((cw, sw, tag, st, int.from_bytes(r[108:], "little")))
    return results


def write(vectors, results, path):
    with open(path, "w") as f:
        f.write(f"{len(vectors)}\n")
        for v, (cw, sw, tag, st, after) in zip(vectors, results):
            op, rm, mem, modrm, icw, isw, itag, ist, mval, size = v
            store = MEM[op][1] if mem else 0
            opc = (op >> 3) << 8 | modrm
            fields = [opc, int(mem), mval, icw, isw, itag] + ist + [cw, sw, tag] + st
            nostore = int(bool(store) and after & ((1 << 80) - 1) == mval)
            fields += [store, after & ((1 << 8 * store) - 1) if store else 0, undefined(op, rm, mem, ist[0], isw, sw), nostore,
                       TOL if not mem and (op, rm) in TRANSCENDENTAL - {(0x0f, 0), (0x0e, 5)} else 0]
            f.write(" ".join(f"{x:x}" for x in fields) + "\n")


def main(mode, *args):
    if mode == "replay":
        lines = lzma.open(args[0], "rt").read().split("\n")
        count, seed = map(int, lines[0].split())
        vectors, results = inputs(count, seed), []
        for v, line in zip(vectors, lines[1:]):
            f = [int(t, 16) for t in line.split()]
            st = list(v[7])
            shift = f[4]
            st = [st[(i + shift) & 7] for i in range(8)]
            for i in range(5, len(f), 2):
                st[f[i]] = f[i + 1]
            results.append((f[0], f[1], f[2], st, f[3]))
        write(vectors, results, args[1])
        return
    vectors = inputs(int(args[0]), int(args[1]))
    results = host(vectors)
    if mode == "run":
        write(vectors, results, args[2])
        return
    with lzma.open(args[2], "wt", preset=9) as f:
        f.write(f"{args[0]} {args[1]}\n")
        for v, (cw, sw, tag, st, after) in zip(vectors, results):
            shift = ((sw >> 11) - (v[5] >> 11)) & 7
            moved = [v[7][(i + shift) & 7] for i in range(8)]
            row = [cw, sw, tag, after, shift]
            for i in range(8):
                if st[i] != moved[i]:
                    row += [i, st[i]]
            f.write(" ".join(f"{x:x}" for x in row) + "\n")


if __name__ == "__main__":
    main(*sys.argv[1:])
