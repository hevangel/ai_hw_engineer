#!/usr/bin/env python3
"""Write instruction objects and their expected decoding for tb_intel_43201_decoder.

gen_decoder_vectors.py DIRECTORY [seed] [instructions per operator and format]

The instructions come from gdp_encoder.py, whose output AdaPX decodes in the same way
(check_adapx.py). Files: objects.bin (8192 bytes each), objects.txt (bytes, instructions)
and records.txt (first bit, length, 1 = object ends inside, 2 = undefined opcode, fields).
"""
import multiprocessing
import os
import random
import sys

import gdp_encoder as enc
import gen_decode_tables as tables

UNDEFINED = [("0000", "0111"), ("0000", "1111"), ("0100", "01111"), ("0100", "10111"), ("0100", "11111"),
             ("1100", "1111"), ("100011", "111")]


def indirect(f):
    """(kind, selector, displacement) of an indirect reference; f is consumed."""
    width, value = f[0][1], f.pop(0)[0]
    if width == 1:
        return 1, 0, 0
    if value == 2:
        f.pop(0)
        return 2, 0, f.pop(0)[0]
    del f[:2]
    return 3, f.pop(0)[0], f.pop(0)[0]


def reference(fields):
    """The 96-bit record of a data reference."""
    f = list(fields)
    mode, sel = f.pop(0)[0], f.pop(0)[0]
    long = f.pop(0)[0] if mode != 3 else 0
    sel_as = sel_disp = direct = 0
    if sel == 3:
        del f[:2]
        sel_as, sel_disp = f.pop(0)[0], f.pop(0)[0]
    elif sel in (0, 2):
        sel_as = f.pop(0)[0]
    if mode in (0, 1) or mode == 2 and long:
        direct = f.pop(0)[0]
    base = indirect(f) if mode in (1, 3) else (0, 0, 0)
    index = indirect(f) if mode in (2, 3) else (0, 0, 0)
    assert not f
    out = 0
    for v, w in ((mode, 2), (sel, 2), (sel_as, 8), (sel_disp, 16), (direct, 16), (base[0], 2), (base[1], 8),
                 (base[2], 16), (index[0], 2), (index[1], 8), (index[2], 16)):
        out = out << w | v
    return out


def longest(rng):
    """Dynamic array element with three general indirect parts, all lengths long: 82 bits."""
    part = [(1, 1), (1, 1), (rng.getrandbits(8), 8), (rng.getrandbits(16), 16)]
    return [(3, 2), (3, 2)] + part + [(0, 2)] + part + [(0, 2)] + part


def instruction(rng, row, fmt, number):
    """(value, length, expected fields)"""
    operands = enc.FORMATS[row["order"]][fmt]
    form = longest if rng.randrange(20) == 0 else enc.random_reference
    refs = [form(rng) for _ in range(enc.references(operands))]
    absolute = target = 0
    branch = None
    if row["branch_ref"]:
        absolute = rng.getrandbits(1)
        target = rng.getrandbits(16 if absolute else 10)
        branch = enc.branch_reference(absolute, target)
        if not absolute and target > 511:
            target |= 0xFC00
    value, length = enc.encode(row, fmt, refs, branch)
    out = number
    for x in (row["bytes"] + [0, 0, 0])[:3]:
        out = out << 3 | tables.SIZE[x]
    for x in (operands + (None, None, None))[:3]:
        out = out << 3 | tables.KIND[x]
    out = ((out << 1 | int(row["branch_ref"])) << 1 | absolute) << 16 | target
    for i in range(3):
        out = out << 96 | (reference(refs[i]) if i < len(refs) else 0)
    return value, length, out


def objects(job):
    """Pack a share of the instructions into objects."""
    seed, share = job
    rng = random.Random(seed)
    rows = enc.load()
    numbers, _ = tables.operator_numbers(rows)
    todo = [(rows[r], f, numbers[rows[r]["class"], rows[r]["opcode"]]) for r, f in share]
    data, sizes, records, at = bytearray(), [], [], 0
    while at < len(todo):
        position = 65536 - rng.randrange(1, 400) if rng.randrange(20) == 0 else rng.randrange(64, 200)
        limit = position + rng.choice([100, 1000, 10000, 65536])
        stream, count, image = 0, 0, 0
        parts, lines = [], []
        while at < len(todo) and position < limit:
            value, length, fields = instruction(rng, *todo[at])
            if position + length > 65536:
                break
            parts.append((value, position))
            lines.append((position, length, 0, fields))
            position += length
            at += 1
        ending = rng.randrange(4)
        start = position
        if ending == 0 and position + 300 < 65536:     # an undefined opcode
            cls, opcode = rng.choice(UNDEFINED)
            row = dict(next(r for r in rows if r["class"] == cls), opcode=opcode)
            value, length, _ = instruction(rng, row, rng.choice(list(enc.FORMATS[row["order"]])), 0)
            parts.append((value, position))
            lines.append((position, length, 2, 0))
            size = min(8192, (position + length + 7) // 8 + rng.randrange(5))
        else:                                          # the object ends inside an instruction
            row, fmt, number = rng.choice(todo)
            value, length, _ = instruction(rng, row, fmt, number)
            low, high = (start + 7) // 8, min(8192, (start + length - 1) // 8)
            size = low if ending == 1 or high < low else rng.randint(low, high)
            if 8 * size > start:
                parts.append((value if high >= low else 0, start))
            lines.append((start, 0, 1, 0))
        buffer = bytearray(rng.getrandbits(8) for _ in range(8))
        for value, p in parts:                         # collect in chunks: big integers are slow
            image |= value << p - 64 - count
            stream = p - 64 - count + value.bit_length()
            while stream >= 4096:
                buffer += (image & (1 << 2048) - 1).to_bytes(256, "little")
                image >>= 2048
                count += 2048
                stream -= 2048
        buffer += image.to_bytes((image.bit_length() + 7) // 8, "little")
        buffer = (buffer + bytes(8192))[:size]
        data += buffer + bytes(rng.getrandbits(8) for _ in range(16)) + bytes(8176 - size) if size <= 8176 \
            else buffer + bytes(8192 - size)
        sizes.append(f"{size} {len(lines)}")
        records += [f"{p} {n} {kind} {fields:083x}" for p, n, kind, fields in lines]
    return bytes(data), sizes, records


def main():
    out = sys.argv[1]
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 432
    each = int(sys.argv[3]) if len(sys.argv) > 3 else 40
    jobs = [(r, f) for r, row in enumerate(enc.load()) for f in enc.FORMATS[row["order"]]] * each
    random.Random(seed).shuffle(jobs)
    with multiprocessing.Pool(4) as pool:
        parts = pool.map(objects, [(seed * 4 + i, jobs[i::4]) for i in range(4)])
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, "objects.bin"), "wb") as f:
        f.write(b"".join(p[0] for p in parts))
    for name, k in (("objects.txt", 1), ("records.txt", 2)):
        with open(os.path.join(out, name), "w") as f:
            f.write("\n".join(line for p in parts for line in p[k]) + "\n")
    print(f"{sum(len(p[1]) for p in parts)} objects, {len(jobs)} complete instructions")


if __name__ == "__main__":
    main()
