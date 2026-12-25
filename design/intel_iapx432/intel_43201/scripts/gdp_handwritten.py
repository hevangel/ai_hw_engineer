"""Hand-written programs with answers that Python computes on its own, not with the GDP model.

Each entry of ALL makes (image, start, instructions, steps, answers); answers are (address, size,
value) in the final memory. Operand order as in 171860-004: SUB is operand 2 - operand 1.
"""
import math
import struct
import zlib

import gdp_encoder as enc
import gdp_image as img
from gdp_programs import BY_NAME, Tee

S = "s"                                                # operand on the operand stack
S1, S2 = "s1", "s2"                                    # the same, top element and the one below
REAL = 1 << 12                                         # context status: precision of a real


def at(offset):
    return (0, img.DATA_SELECTOR, offset, None, None), enc.scalar(img.DATA_SELECTOR, offset)


def element(table, index):
    """table(index), with the index in memory."""
    place = img.DATA_SELECTOR, index
    return (2, img.DATA_SELECTOR, table, None, place), \
        [(2, 2), (2, 2), (1, 1), (img.DATA_SELECTOR, 8), (table, 16), (0, 2), (1, 1), (1, 1), (place[0], 8), (index, 16)]


class Assembler:
    def __init__(self):
        self.items, self.labels, self.data = [], {}, []

    def label(self, name):
        self.labels[name] = len(self.items)

    def __call__(self, name, *operands, to=None):
        self.items.append((name, operands, to))

    def put(self, offset, values, size):
        self.data += [(offset + k * size, v, size) for k, v in enumerate(values)]

    @staticmethod
    def format(order, operands):
        """The format with the fewest data references that fits."""
        best = None
        for fmt, places in enc.FORMATS[order].items():
            refs, ok = {}, True
            stack = [p for p in places if isinstance(p, str)]
            if "s2" in stack and places.index("s2") < places.index("s1") and operands[0] != S2:
                continue                               # operand 1 is on top here
            for p, o in zip(places, operands):
                if isinstance(p, str) or isinstance(o, str):
                    ok &= p == o or isinstance(p, str) and o == S
                else:
                    ok &= refs.setdefault(p, o) == o
            if ok and (best is None or len(refs) < len(best[1])):
                best = fmt, [refs[p] for p in sorted(refs)]
        return best

    def assemble(self, start=64):
        targets, out = {}, {}
        for _ in range(2):                             # lengths do not depend on the targets
            here, places = start, []
            for name, operands, to in self.items:
                row = BY_NAME[name]
                fmt, refs = self.format(row["order"], operands) if operands else ("", [])
                branch = (1, targets.get(to, 0)) if to else None
                bits, length = enc.encode(row, fmt, [r[1] for r in refs], branch and enc.branch_reference(*branch))
                out[here] = {"name": name, "row": row, "fmt": fmt, "refs": [r[0] for r in refs], "branch": branch,
                             "bits": bits, "length": length}
                places.append(here)
                here += length
            places.append(here)
            targets = {n: places[k] for n, k in self.labels.items()}
            out = {a: i for a, i in out.items() if a in places}
        self.targets = targets
        image = img.Image(size=0x10000)
        image.__class__ = Tee
        code = sum(i["bits"] << a for a, i in out.items())
        size = (here + 7) // 8
        image.put(img.Image.entry("CODE"), img.descriptor(img.CODE, size + 8, 0, 3, 1), 16)
        assert size + 8 <= 0x1000
        image.put(img.CODE + 8, code >> 64, size - 8)
        for offset, value, n in self.data:
            image.put(img.DATA + offset, value & (1 << 8 * n) - 1, n)
        image.code_size = size + 8
        return image, out


# Places in the object DATA
I, J, N, ONE, X, Y, Z, RETURN, TABLE, OUT = (at(k) for k in (0, 2, 4, 6, 8, 12, 16, 20, 0x100, 0x200))
FLAG = at(24)


def finish(a, answers, stop=False):
    a.label("end")
    if not stop:
        a("MOV_SO", ONE, at(0x3F0))                    # the last instruction leaves a mark
        a.put(0x3F0, [0], 2)
        answers = [*answers, (img.DATA + 0x3F0, 2, 1)]
    a.put(6, [1], 2)
    image, out = a.assemble()
    return image, 64, out, a.targets["end"], answers


def total():
    """Sum of an array, with an index and a conditional branch."""
    a, values = Assembler(), [k * k * 7 + 3 for k in range(24)]
    a.put(0x100, values, 2)
    a.put(4, [len(values)], 2)
    a("ZRO_SO", I)
    a("ZRO_SO", at(8))
    a.label("loop")
    a("ADD_SO", element(0x100, 0), at(8), at(8))
    a("INC_SO", I, I)
    a("LSS_SO", I, N, S)
    a("BR_T", S, to="loop")
    return finish(a, [(img.DATA + 8, 2, sum(values)), (img.DATA, 2, len(values))])


def sort():
    """Bubble sort of signed numbers."""
    a, values = Assembler(), [300, -5, 17, -32768, 32767, 0, -5, 1, 2, -300]
    a.put(0x100, values, 2)
    a.put(4, [len(values) - 1], 2)
    a.label("again")
    a("ZRO_C", FLAG)
    a("ZRO_SO", I)
    a.label("loop")
    a("LEQ_SI", element(0x100, 0), element(0x102, 0), S)
    a("BR_T", S, to="ordered")
    a("MOV_SI", element(0x100, 0), S)
    a("MOV_SI", element(0x102, 0), element(0x100, 0))
    a("MOV_SI", S, element(0x102, 0))
    a("ONE_C", FLAG)
    a.label("ordered")
    a("INC_SO", I, I)
    a("EQL_SO", I, N, S)
    a("BR_F", S, to="loop")
    a("BR_T", FLAG, to="again")
    return finish(a, [(img.DATA + 0x100 + 2 * k, 2, v & 0xFFFF) for k, v in enumerate(sorted(values))])


def fibonacci():
    """Runs until an ordinal overflows; the fault leaves the last numbers in place."""
    a = Assembler()
    a.put(8, [0, 1], 4)
    a.label("loop")
    a("ADD_O", X, Y, S)
    a("MOV_O", Y, X)
    a("MOV_O", S, Y)
    a("BR", to="loop")
    x, y = 0, 1
    while x + y < 1 << 32:
        x, y = y, x + y
    return finish(a, [(img.DATA + 8, 4, x), (img.DATA + 12, 4, y)], stop=True)


def divisor():
    """Greatest common divisor as a subroutine that returns by an indirect branch."""
    a, pairs = Assembler(), [(1071, 462), (4294967295, 65535), (17, 4000000007)]
    a.put(0x40, [v for p in pairs for v in p], 4)
    for k in range(len(pairs)):
        a("MOV_O", at(0x40 + 8 * k), X)
        a("MOV_O", at(0x44 + 8 * k), Y)
        a("MOV_SO", at(0x80 + 2 * k), RETURN)
        a("BR", to="gcd")
        a.label(f"back{k}")
        a("MOV_O", X, at(0x200 + 4 * k))
    a("BR", to="end")
    a.label("gcd")
    a("EQZ_O", Y, S)
    a("BR_T", S, to="done")
    a("REM_O", Y, X, S)                                # X rem Y
    a("MOV_O", Y, X)
    a("MOV_O", S, Y)
    a("BR", to="gcd")
    a.label("done")
    a("BR_INDIRECT", RETURN)
    image, start, out, end, answers = finish(a, [(img.DATA + 0x200 + 4 * k, 4, math.gcd(*p))
                                                 for k, p in enumerate(pairs)])
    for k in range(len(pairs)):
        image.put(img.DATA + 0x80 + 2 * k, a.targets[f"back{k}"], 2)
    return image, start, out, end, answers


def expression():
    """((a + b) * (c - d)) / e with every value on the operand stack."""
    a, (p, q, r, s, t) = Assembler(), (-1234, 5000, 77, 1000, -13)
    a.put(0x40, [p, q, r, s, t], 4)
    for k in (4, 3, 2, 1, 0):
        a("MOV_I", at(0x40 + 4 * k), S)
    a("ADD_I", S, S, S)                                # a + b on top of c, d, e
    a("MOV_I", S, X)
    a("MOV_I", S, Y)                                   # c
    a("SUB_I", S, Y, S)                                # c - d
    a("MUL_I", S, X, S)
    a("MOV_I", S, Z)
    a("DIV_I", S, Z, S)                                # Z / e
    a("MOV_I", S, at(0x200))
    value = (p + q) * (r - s)
    return finish(a, [(img.DATA + 0x200, 4, int(value / t) & 0xFFFFFFFF)])


def checksum():
    """CRC-32 of a text, one bit at a time, against zlib."""
    a, text = Assembler(), b"iAPX 432"
    a.put(0x100, text, 1)
    a.put(8, [0xFFFFFFFF], 4)
    a.put(4, [len(text)], 2)
    a.put(0x60, [0xEDB88320, 0xFFFFFFFF], 4)
    a.put(0x70, [0x1E01, 8], 2)                        # field: 31 bits from bit 1
    a("ZRO_SO", I)
    a.label("byte")
    a("CVT_C_I", element(0x100, 0), S)
    a("CVT_I_O", S, S)
    a("XOR_O", S, X, X)
    a("ZRO_SO", J)
    a.label("bit")
    a("MOV_O", X, Z)
    a("EXT_O", at(0x70), X, X)
    a("BR_F", at(16), to="even")                       # bit 0 of Z
    a("XOR_O", at(0x60), X, X)
    a.label("even")
    a("INC_SO", J, J)
    a("LSS_SO", J, at(0x72), S)
    a("BR_T", S, to="bit")
    a("INC_SO", I, I)
    a("EQL_SO", I, N, S)
    a("BR_F", S, to="byte")
    a("NOT_O", X, at(0x200))
    return finish(a, [(img.DATA + 0x200, 4, zlib.crc32(text))])


def bits(value):
    return int.from_bytes(struct.pack("<d", value), "little")


def remainder():
    """The true remainder: the loop of 171860-004 p.8-18, against C's fmod."""
    a, pairs = Assembler(), [(2102.5, 51.0), (-1e300, 7.3), (5e-324 * 2 ** 60, 3e-300), (1.7e308, -2.5e-290), (6.0, 1.5)]
    a.put(0x100, [bits(v) for p in pairs for v in p], 8)
    divisor, partial = at(0x40), at(0x50)
    for k in range(len(pairs)):
        a("CVT_R_TR", at(0x100 + 16 * k), partial)
        a("CVT_R_TR", at(0x108 + 16 * k), divisor)
        a.label(f"loop{k}")
        a("ABS_TR", partial, S)
        a("ABS_TR", divisor, S)
        a("LSS_TR", S2, S1, S)
        a("BR_T", S, to=f"done{k}")
        a("REM_TR", divisor, partial, partial)
        a("BR", to=f"loop{k}")
        a.label(f"done{k}")
        a("CVT_TR_R", partial, at(0x200 + 8 * k))
    return finish(a, [(img.DATA + 0x200 + 8 * k, 8, bits(math.fmod(*p))) for k, p in enumerate(pairs)])


def statistics():
    """Mean and standard deviation. With real precision each step gives what a C double gives."""
    a, values = Assembler(), [3.25, -17.1, 1e3, 0.1, 2 / 3, 1e-9, 42.0]
    a.put(0x100, [bits(v) for v in values], 8)
    a.put(4, [len(values)], 2)
    a.put(0x60, [len(values)], 4)
    total, mean, count = at(0x40), at(0x50), at(0x70)
    a("CVT_O_TR", at(0x60), count)
    a("ZRO_TR", total)
    a("ZRO_SO", I)
    a.label("sum")
    a("ADD_R_TR", element(0x100, 0), total, total)
    a("INC_SO", I, I)
    a("LSS_SO", I, N, S)
    a("BR_T", S, to="sum")
    a("DIV_TR", count, total, mean)
    a("CVT_TR_R", mean, at(0x200))
    a("ZRO_TR", total)
    a("ZRO_SO", I)
    a.label("squares")
    a("SUB_TR_R", mean, element(0x100, 0), S)          # value - mean
    a("SAV_TR", at(0x80))
    a("MUL_TR", S, at(0x80), S)
    a("ADD_TR", S, total, total)
    a("INC_SO", I, I)
    a("LSS_SO", I, N, S)
    a("BR_T", S, to="squares")
    a("DIV_TR", count, total, S)
    a("SQT_TR", S, S)
    a("CVT_TR_R", S, at(0x208))
    middle = 0.0
    for v in values:
        middle += v
    middle /= len(values)
    squares = 0.0
    for v in values:
        squares += (v - middle) * (v - middle)
    image, *rest = finish(a, [(img.DATA + 0x200, 8, bits(middle)),
                              (img.DATA + 0x208, 8, bits(math.sqrt(squares / len(values))))])
    image.put(img.CONTEXT, REAL, 2)
    return image, *rest


ALL = [total, sort, fibonacci, divisor, expression, checksum, remainder, statistics]
