"""Hand-written programs with answers that Python computes on its own, not with the GDP model.

Each entry of ALL makes (image, start, instructions, end, answers): instructions by (base of the
instruction object, bit), end is the place of the last one, answers are (address, size, value) in
the final memory. Operand order as in 171860-004: SUB is operand 2 - operand 1.
"""
import math
import struct
import zlib

import gdp_encoder as enc
import gdp_image as img
from gdp_programs import BY_NAME, CLOSED, FAULT, OTHER, PLACES, PROCESS_SLOT, TRACE, Tee

S = "s"                                                # operand on the operand stack
S1, S2 = "s1", "s2"                                    # the same, top element and the one below
REAL = 1 << 12                                         # context status: precision of a real


def place(selector, offset):
    return (0, selector, offset, None, None), enc.scalar(selector, offset)


def at(offset):
    return place(img.DATA_SELECTOR, offset)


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

    def encode(self, start=64):
        """Instructions by address, all of them as one number, and its length in bytes."""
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
        return out, sum(i["bits"] << a for a, i in out.items()), (here + 7) // 8

    def assemble(self):
        out, code, size = self.encode()
        image = img.Image(size=0x10000)
        image.__class__ = Tee
        image.put(img.Image.entry("CODE"), img.descriptor(img.CODE, size + 8, 0, 3, 1), 16)
        assert size + 8 <= 0x1000
        image.put(img.CODE + 8, code >> 64, size - 8)
        for offset, value, n in self.data:
            image.put(img.DATA + offset, value & (1 << 8 * n) - 1, n)
        return image, {(img.CODE, a): i for a, i in out.items()}

    def attach(self, image, instructions, which, index, rights):
        """Another instruction object, with this index in the domain."""
        out, code, size = self.encode()
        segment = {FAULT: 7, TRACE: 12, OTHER: 13}[which]
        assert size <= 0x400
        image.put(img.OBJECTS + 16 * segment, img.descriptor(PLACES[which], size, 0, 3, 1), 16)
        image.put(PLACES[which] + 8, code >> 64, size - 8)
        image.slot(img.OBJECT["DOMAIN"][1], index, img.ad(img.TABLE, segment, rights))
        instructions.update({(PLACES[which], a): i for a, i in out.items()})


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
    return image, 64, out, (img.CODE, a.targets["end"]), answers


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


def area(offset):
    """Of the process: the context fault data area from byte 48 on [p.12-5]."""
    return place(PROCESS_SLOT << 2, offset)


CODE_, LINK, EVENTS = place(0, 12), place(0, 8), at(26)          # trace area of the context [p.12-35]
OPEN = img.RIGHTS


def saturate():
    """A sum whose fault handler puts the largest ordinal in place of each overflow and goes on."""
    a, values = Assembler(), [0x90000000, 0x60000000, 0x20000000, 0xFFFFFFFF, 0, 1]
    a.put(0x100, values, 4)
    a.put(4, [len(values)], 2)
    a.put(0x60, [0xFFFFFFFF], 4)
    a("ZRO_SO", I)
    a("ZRO_SO", EVENTS)
    a("ZRO_O", X)
    a.label("loop")
    a("ADD_O", element(0x100, 0), X, X)
    a.label("after")
    a("INC_SO", I, I)
    a("LSS_SO", I, N, S)
    a("BR_T", S, to="loop")
    x, last = 0, []
    for v in values:
        if x + v > 0xFFFFFFFF:
            last = [v, x]
        x = min(x + v, 0xFFFFFFFF)
    faults, data = 3, img.DATA + 0x200                 # 0x20000000, 0xFFFFFFFF and 1 do not fit
    h = Assembler()
    h("MOV_O", at(0x60), X)
    h("INC_SO", EVENTS, EVENTS)
    for k, offset in enumerate((48, 52, 56, 64, 68, 76, 86)):
        h("MOV_O", area(offset), at(0x200 + 4 * k))
    h("BR_ISEG_WO_TRACE", area(48))
    image, start, out, end, answers = finish(a, [(img.DATA + 8, 4, x), (img.DATA + 26, 2, faults)])
    image.slot(img.CONTEXT, PROCESS_SLOT, image.ad("PROCESS"))
    h.attach(image, out, FAULT, 0, CLOSED)
    answers += [(data, 2, img.CODE_DAI), (data + 2, 2, a.targets["after"]), (data + 4, 2, a.targets["loop"]),
                (data + 6, 2, img.STACK), (data + 8, 2, img.STACK), (data + 10, 2, 1),     # result to memory
                (data + 12, 2, ADD_ORDINAL), (data + 14, 2, 1),                            # Overflow
                (data + 16, 4, 0), (data + 20, 4, last[0]), (data + 24, 4, last[0]),
                # Context Faulted; back in an object with the trace right, so trace enable too [p.9-41]
                (img.PROCESS + 20, 2, 1 << 2 | 1 << 6)]
    return image, start, out, end, answers


ADD_ORDINAL = 74                                       # Operator ID# of ADD ORDINAL [p.10-3]


def recorder():
    """A trace routine that keeps the place and the code of each event."""
    t = Assembler()
    t("MOV_O", LINK, element(0x100, 26))
    t("MOV_SO", CODE_, element(0x200, 26))
    t("INC_SO", EVENTS, EVENTS)
    t("BR_ISEG_WO_TRACE", LINK)
    return t


def events(expected):
    return [(img.DATA + 26, 2, len(expected))] + \
        [(img.DATA + 0x100 + 4 * k, 4, dai | bit << 16) for k, (dai, bit, _) in enumerate(expected)] + \
        [(img.DATA + 0x200 + 2 * k, 2, code) for k, (*_, code) in enumerate(expected)]


def full_trace():
    """Every instruction of a loop, in the order in which it executes."""
    a = Assembler()
    a.put(4, [3], 2)
    a.label("first")
    a("ZRO_SO", I)
    a.label("loop")
    a("INC_SO", I, I)
    a.label("test")
    a("LSS_SO", I, N, S)
    a.label("branch")
    a("BR_T", S, to="loop")
    image, start, out, end, answers = finish(a, [(img.DATA, 2, 3)])
    path = ["first"] + ["loop", "test", "branch"] * 3 + ["end"]
    answers += events([(img.CODE_DAI, a.targets[n], 1) for n in path])
    recorder().attach(image, out, TRACE, 1, CLOSED)
    image.put(img.PROCESS + 20, 3 << 4 | 1 << 6, 2)
    return image, start, out, end, answers


def flow_trace():
    """A subroutine in another instruction object, flow mode and a breakpoint."""
    a, values = Assembler(), [12, 1000, 65535]
    a.put(0x80, values, 4)
    a.put(0x60, [3 << 2 | 64 << 16], 4)                # index 3 of the domain, bit 64
    for k in range(len(values)):
        a("MOV_O", at(0x80 + 4 * k), Y)
        a("BR_ISEG_LINK", at(0x60), RETURN if k != 1 else S)
        a.label(f"back{k}")
        if k == 1:
            a("MOV_O", S, at(0x90))                    # the link of the second call
        a("MOV_O", X, at(0x300 + 4 * k))
    s = Assembler()                                    # X := Y squared; returns after RETURN, or the stack
    s("MOV_O", Y, X)
    s("BREAKPOINT")
    s.label("square")
    s("MUL_O", X, X, X)
    s("EQL_O", Y, at(0x84), S)
    s("BR_T", S, to="stack")
    s("BR_ISEG", RETURN)
    s.label("stack")
    s("SAV_O", at(0x94))
    s("BR_ISEG", at(0x94))
    image, start, out, end, answers = finish(a, [(img.DATA + 0x300 + 4 * k, 4, v * v) for k, v in enumerate(values)])
    s.attach(image, out, OTHER, 3, OPEN)
    recorder().attach(image, out, TRACE, 1, CLOSED)
    image.slot(img.OBJECT["DOMAIN"][1], 2, image.ad("CODE"))
    back = [a.targets[f"back{k}"] for k in range(len(values))]
    answers += events([e for b in back for e in ((12, 64, 1), (12, s.targets["square"], 5), (img.CODE_DAI, b, 1))])
    answers.append((img.DATA + 0x90, 4, img.CODE_DAI | back[1] << 16))
    image.put(img.PROCESS + 20, 2 << 4 | 1 << 6, 2)
    return image, start, out, end, answers


ALL = [total, sort, fibonacci, divisor, expression, checksum, remainder, statistics, saturate, full_trace, flow_trace]
