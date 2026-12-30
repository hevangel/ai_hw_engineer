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
from gdp_programs import AT, BY_NAME, CLOSED, FAULT, OTHER, PLACES, PROCESS_SLOT, SUB1, SUB2, TRACE, Tee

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

    def attach(self, image, instructions, which, index, rights, domain="DOMAIN"):
        """Another instruction object, with this index in the domain."""
        out, code, size = self.encode()
        table, segment = AT[which]
        assert size <= (0x400 if table == img.TABLE else 0x200)
        image.put({img.TABLE: img.OBJECTS, img.SYSTEM_TABLE: img.SYSTEM}[table] + 16 * segment, img.descriptor(PLACES[which], size, 0, 3, 1), 16)
        image.put(PLACES[which] + 8, code >> 64, size - 8)
        image.header(PLACES[which], constants=13 << 2)
        image.slot({**img.OBJECT, **img.SYSTEM_OBJECT}[domain][1], index, img.ad(table, segment, rights))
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


def timed_trace():
    """The full trace of a loop while the service period ends again and again: a trace event that is due goes
    first, then the process goes to the dispatching port and the processor takes it from there again."""
    image, start, out, end, answers = full_trace()
    system(image)
    image.add_processes(__import__("random").Random(1))
    image.fill_dispatching(0)
    image.add_delayed(__import__("random").Random(1), [])
    image.put(img.PROCESS + 20, 3 << 4 | 1 << 6, 2)
    image.put(img.PROCESS + 16, 0xFFFF, 2)             # endless periods
    image.put(img.PROCESS + 18, 2, 2)
    carrier = img.OBJECT["CARRIER"][1]
    image.slot(carrier, 3, 0)
    image.slot(carrier, 4, image.ad("CARRIER"))        # it sends itself
    image.clock = 0
    image.ticks = {k: 2 for k in (2, 6, 11, 17)}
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


# Programs of several contexts and domains. Every instruction object finds the object DATA as its
# local constants, context AP 4.
def data(offset):
    return place(4 << 2, offset)


SELF = 3 << 2                                          # selector of the defining domain
NO_LINK = 4                                            # no static link


def call(domain, index):
    return domain | index << 18


def system(image, domains=("DOMAIN",)):
    """Contexts and objects for calls. The code of these programs has its constants at entry 13."""
    image.add_system()
    image.slot(img.CONTEXT, 4, image.ad("DATA"))
    image.slot(img.CONTEXT, PROCESS_SLOT, image.ad("PROCESS"))
    for name in domains:
        fence = {**img.OBJECT, **img.SYSTEM_OBJECT}[name][1]
        image.slot(fence, 13, image.ad("DATA"))
        image.slot(fence, 14, image.ad("PROCESS"))


def recursion():
    """Factorial of 5, one context for each level: n waits on the operand stack of its context."""
    a, f = Assembler(), Assembler()
    n, result, link, word = data(0x40), data(0x44), data(0x48), data(0x4C)
    a.put(0x40, [5, 0], 4)
    a.put(0x48, [NO_LINK], 2)
    a.put(0x4C, [call(SELF, 3)], 4)
    a("CALL", link, word)
    f("MOV_O", n, S)
    f("DEC_O", n, n)
    f("EQZ_O", n, S)
    f("BR_T", S, to="last")
    f("CALL", link, word)
    f("MUL_O", S, result, result)
    f("RET")
    f.label("last")
    f("MOV_O", S, result)
    f("RET")
    image, start, out, end, answers = finish(a, [(img.DATA + 0x44, 4, math.factorial(5)), (img.DATA + 0x40, 4, 0)])
    system(image)
    f.attach(image, out, OTHER, 3, OPEN)
    answers += [(img.PROCESS + 2, 2, 1), (img.PROCESS - 16, 4, image.context)]              # level and context as before
    return image, start, out, end, answers


def type_manager():
    """A sealed counter. Only the domain that has its type control object can open it: the program
    holds an access descriptor without read and write rights, and faults when it uses it."""
    a, m, h = Assembler(), Assembler(), Assembler()
    counter, sealed, private = 20 << 2, 21 << 2, 14 << 2             # places in both contexts
    a.put(0x40, [NO_LINK, sealed, counter, 0], 2)
    a.put(0x48, [call(22 << 2, 2), 12 << 2 | 3 << 18], 4)          # by descriptor, by entry 12 of its own domain
    a.put(0x50, [12, 9 << 2 | 1, private, 12 << 2, 7], 2)            # selectors of the manager
    a("MOV_SO", place(counter, 0), at(0x90))           # not allowed: the handler counts it
    a("COPY_AD", at(0x44), at(0x42))
    for _ in range(3):
        a("CALL", at(0x42), at(0x48))                  # the static link hands the sealed object over
    a("CALL_THRU_DOMAIN", at(0x42), at(0x4C))
    a("MOV_SO", place(sealed, 0), at(0x90))
    a("EQL_ACCESS", at(0x42), at(0x44), at(0x70))
    for index, steps in ((2, 1), (3, 10)):
        m = Assembler()
        m("COPY_AD", data(0x56), data(0x54))           # static link to a place of its own
        m("AMPLIFY_RIGHTS", data(0x52), data(0x54))
        for _ in range(steps):
            m("ADD_SO", place(private, 4), data(0x58), place(private, 4))
        m("NULL_AD", data(0x54))
        m("RET")
        manager = m if index == 2 else (manager, m)
    h("INC_SO", EVENTS, EVENTS)
    h("MOV_SO", area(66), at(28))
    h("BR_ISEG_WO_TRACE", area(48))
    image, start, out, end, answers = finish(a, [
        (img.DATA + 26, 2, 2), (img.DATA + 28, 2, 0x20C0), (img.DATA + 0x90, 2, 0), (img.DATA + 0x70, 1, 1),
        (img.SYSTEM_OBJECT["TYPED1"][1] + 4, 2, 7 * (3 + 10))])
    system(image, ("DOMAIN", "DOMAIN2"))
    second = img.SYSTEM_OBJECT["DOMAIN2"][1]
    manager[0].attach(image, out, SUB1, 2, OPEN, "DOMAIN2")
    manager[1].attach(image, out, SUB2, 3, OPEN, "DOMAIN2")
    h.attach(image, out, FAULT, 0, CLOSED)
    image.slot(second, 9, image.ad("TCO1"))
    image.slot(img.OBJECT["DOMAIN"][1], 12, image.ad("DOMAIN2", 1 << 18))       # a CALL adds only write rights: B47
    image.slot(img.CONTEXT, 22, image.ad("DOMAIN2", 1 << 18))
    image.slot(img.CONTEXT, 20, image.ad("TYPED1", 1 << 16))
    image.slot(img.CONTEXT, 21, 0)
    # The handler belongs to the first domain; the last descriptor that the manager used is gone.
    answers.append((img.SYSTEM_OBJECT["CONTEXT1"][1] - 4 * 15, 4, 0))
    return image, start, out, end, answers


def refined_domain():
    """Entry 1 of a refined domain is entry 5 of the whole one. Entry 0 is hidden: it is called from
    inside. The caller sees neither."""
    a, outer, inner = Assembler(), Assembler(), Assembler()
    a.put(0x40, [NO_LINK, 9, 0, 0], 2)
    a.put(0x48, [call(22 << 2, 1), call(22 << 2, 16), call(SELF, 0)], 4)
    a("CALL", at(0x40), at(0x48))
    a("CALL", at(0x40), at(0x4C))                      # beyond the refinement: 16 entries
    outer("MUL_SO", data(0x42), data(0x42), S)
    outer("CALL", data(0x40), data(0x50))
    outer("MOV_SO", S, data(0x44))
    outer("RET")
    inner("MOV_O", place(0, 4), data(0x60))            # its own DAI and first IP
    inner("ADD_SO", data(0x42), data(0x42), data(0x46))
    inner("RET")
    h = Assembler()
    h("MOV_SO", area(66), at(28))
    h("BR_ISEG_WO_TRACE", area(48))
    image, start, out, end, answers = finish(a, [
        (img.DATA + 0x44, 2, 81), (img.DATA + 0x46, 2, 18), (img.DATA + 28, 2, 0x0202), (img.DATA + 0x60, 4, 64 << 16)])
    system(image, ("DOMAIN", "DOMAIN3"))
    outer.attach(image, out, SUB1, 5, OPEN, "DOMAIN3")
    inner.attach(image, out, SUB2, 0, OPEN, "DOMAIN3")
    h.attach(image, out, FAULT, 0, CLOSED)
    image.slot(img.CONTEXT, 22, image.ad("DOMAIN3R"))
    answers.append((img.SYSTEM_OBJECT["CONTEXT1"][1] + 4, 2, 5 << 2))                       # DAI in the whole domain
    return image, start, out, end, answers


def raised():
    """A subroutine that refuses its operand returns with a fault, which the handler of the caller
    gets as if the CALL had faulted there; the environment of the caller comes back too."""
    a, s, h = Assembler(), Assembler(), Assembler()
    a.put(0x40, [NO_LINK, 0, 15 << 2, 0], 2)
    a.put(0x48, [call(SELF, 3)], 4)
    a.put(0x80, [16, 0, 25], 2)
    a("ENTER_ENV_2", at(0x44))
    a("ZRO_SO", I)
    a.label("loop")
    a("MOV_SO", element(0x80, 0), at(0x42))
    a("CALL", at(0x40), at(0x48))
    a.label("after")
    a("INC_SO", I, I)
    a("LSS_SO", I, at(4), S)
    a("BR_T", S, to="loop")
    a("INSPECT_AD", at(0x46), at(0x60))                # through environment 2
    s("EQZ_SO", data(0x42), S)
    s("BR_T", S, to="refuse")
    s("ADD_SO", data(0x42), data(8), data(8))
    s("RET")
    s.label("refuse")
    s("RET_FAULT")
    h("INC_SO", EVENTS, EVENTS)
    h("MOV_O", area(64), at(0x64))                     # operator, code
    h("MOV_O", area(48), at(0x68))
    h("BR_ISEG_WO_TRACE", area(48))
    a.put(4, [3], 2)
    a.put(0x46, [5 << 2 | 2], 2)
    image, start, out, end, answers = finish(a, [(img.DATA + 8, 2, 41), (img.DATA + 26, 2, 1), (img.DATA + 0x64, 2, RETURN_AND_FAULT),
                                                 (img.DATA + 0x66, 2, 4), (img.DATA + 0x68, 4, img.CODE_DAI)])
    system(image)
    s.attach(image, out, OTHER, 3, OPEN)
    h.attach(image, out, FAULT, 0, CLOSED)
    image.slot(img.OTHER, 5, image.ad("GLOBALS"))
    answers[4] = (img.DATA + 0x68, 4, img.CODE_DAI | a.targets["after"] << 16)
    answers.append((img.DATA + 0x60, 4, image.ad("GLOBALS")))
    return image, start, out, end, answers


def own_environments():
    """A subroutine starts without the environments that its caller has entered, and the caller gets
    them back: the same access selector is refused in one and works in the other."""
    a, s, h = Assembler(), Assembler(), Assembler()
    a.put(0x40, [NO_LINK, 0, 15 << 2, 5 << 2 | 2], 2)
    a.put(0x48, [call(SELF, 3)], 4)
    a.put(0x60, [7], 4)
    a("ENTER_ENV_2", at(0x44))
    a("CALL", at(0x40), at(0x48))
    a("INSPECT_AD", at(0x46), at(0x64))
    s("INSPECT_AD", data(0x46), data(0x60))
    s("INC_SO", data(0x42), data(0x42))                # goes on here after the fault
    s("RET")
    a.put(0x50, [SELF], 2)
    h("ENTER_ENV_1", data(0x50))                       # the domain has the process at entry 14
    h("MOV_SO", place(14 << 2 | 1, 66), data(28))
    h("BR_ISEG_WO_TRACE", place(14 << 2 | 1, 48))
    image, start, out, end, answers = finish(a, [(img.DATA + 28, 2, 0x0200), (img.DATA + 0x42, 2, 1), (img.DATA + 0x60, 4, 7)])
    system(image)
    s.attach(image, out, OTHER, 3, OPEN)
    h.attach(image, out, FAULT, 0, CLOSED)
    image.slot(img.OTHER, 5, image.ad("GLOBALS"))
    answers.append((img.DATA + 0x64, 4, image.ad("GLOBALS")))
    return image, start, out, end, answers


RETURN_AND_FAULT = 206                                 # Operator ID# of RETURN AND FAULT [p.10-8]


def traced_calls():
    """Flow mode around a CALL and a RETURN, with the codes of the manual [pp.12-35 to 12-37]."""
    a, s = Assembler(), Assembler()
    a.put(0x40, [NO_LINK, 0], 2)
    a.put(0x48, [call(SELF, 3)], 4)
    a("CALL", at(0x40), at(0x48))
    a.label("after")
    a("INC_SO", data(8), data(8))
    s("INC_SO", data(8), data(8))
    s.label("return")
    s("RET")
    t = Assembler()                                    # works in both contexts
    t("MOV_O", LINK, table(0x100))
    t("MOV_SO", CODE_, table(0x200))
    t("INC_SO", data(26), data(26))
    t("BR_ISEG_WO_TRACE", LINK)
    image, start, out, end, answers = finish(a, [(img.DATA + 8, 2, 2)])
    system(image)
    s.attach(image, out, OTHER, 3, OPEN)
    t.attach(image, out, TRACE, 1, CLOSED)
    answers += events([(12, 64, 1), (12, s.targets["return"], 2), (img.CODE_DAI, a.targets["after"], 1)])
    image.put(img.PROCESS + 20, 2 << 4 | 1 << 6, 2)
    return image, start, out, end, answers


def table(offset):
    """table(EVENTS) through the local constants."""
    where = 4 << 2, 26
    return (2, 4 << 2, offset, None, where), \
        [(2, 2), (2, 2), (1, 1), (4 << 2, 8), (offset, 16), (0, 2), (1, 1), (1, 1), (where[0], 8), (26, 16)]


def local_objects():
    """A context that has made local objects gives descriptors and storage back at its RETURN."""
    a, s = Assembler(), Assembler()
    a.put(0x40, [NO_LINK, 9 << 2 | 1, 10 << 2, 11 << 2], 2)
    a.put(0x48, [call(SELF, 3)], 4)
    a("CALL", at(0x40), at(0x48))
    s("COPY_AD", data(0x42), data(0x44))
    s("COPY_AD", data(0x42), data(0x46))
    s("RET")
    first, pso = img.SYSTEM_OBJECT["LOCAL1"], img.SYSTEM_OBJECT["PSO"][1]
    # The storage below LOCAL1 is free again: its access part, 8 bytes of prefix [p.9-3]
    image, start, out, end, answers = finish(a, [
        (pso, 2, 0), (pso + 16, 4, img.STACK_BLOCK[0]), (pso + 20, 4, first[1] - first[3] - 8), (pso + 24, 2, 3),
        (img.SYSTEM, 4, 0x24 | first[0] << 20)])
    system(image)
    s.attach(image, out, OTHER, 3, OPEN)
    image.slot(img.OBJECT["DOMAIN"][1], 9, image.ad("LOCAL2"))
    return image, start, out, end, answers


def locks_and_moves():
    """The operators of locks, blocks, the interconnect and the indivisible ones, with their faults.
    The handler lists the fault codes and goes on behind the faulted instruction."""
    a, h = Assembler(), Assembler()
    interconnect, odd = 22 << 2, 23 << 2
    hidden, fixed = 24 << 2, 25 << 2                     # DATA without read, and without write rights
    words = {}

    def word(name, value, size=2):
        words[name] = at(0x40 + 4 * len(words))
        a.put(0x40 + 4 * (len(words) - 1), [value], size)
        return words[name]
    data_sel = word("data", img.DATA_SELECTOR)
    lock, taken, one = word("lock", 0x380), at(0x382), at(0x384)
    a.put(0x380, [0, 0, 0], 2)
    # Locks: taken, refused after all retries, given back, and given back once too often
    a("LOCK_OBJ", data_sel, lock, taken)
    a("LOCK_OBJ", data_sel, lock, one)
    a("CALL_THRU_DOMAIN", word("link", NO_LINK), word("beyond", 0x3FFF << 2, 4))       # 0202: no domain there, no selector
    a("UNLOCK_OBJ", data_sel, lock)
    a("UNLOCK_OBJ", data_sel, lock)                       # 0209
    a("LOCK_OBJ", word("no write", fixed), lock, one)     # 0206
    # Indivisible operators: the old value is on the stack
    a.put(0x386, [5, 7], 2)
    a.put(0x390, [0x00FF00FF, 3], 4)
    a("INDIV_ADD_SO", at(0x386), at(0x388))
    a("MOV_SO", S, at(0x38A))
    a("INDIV_ADD_O", at(0x390), at(0x394))
    a("MOV_O", S, at(0x398))
    a.put(0x39C, [0x0303, 0x000F, 0xF000], 2)            # field: 4 bits at bit 3
    a("INDIV_INS_SO", at(0x39C), at(0x39E), at(0x3A0))
    a("MOV_SO", S, at(0x3A2))
    a.put(0x3A4, [0x0303], 2)
    a.put(0x3A8, [0x0005, 0x12340000], 4)
    a("INDIV_INS_O", at(0x3A4), at(0x3A8), at(0x3AC))
    a("MOV_O", S, at(0x3B0))
    # Interconnect: the value that was written comes back
    a("MOV_TO_ICT", word("ict", interconnect), word("four", 4), word("value", 0x1234))
    a("MOV_TO_ICT", words["ict"], words["four"], words["value"])
    a("MOV_TO_ICT", words["ict"], words["four"], words["value"])
    a("MOV_FM_ICT", words["ict"], words["four"], at(0x3B4))
    a("MOV_FM_ICT", words["ict"], words["four"], at(0x3B4))
    a("MOV_FM_ICT", words["ict"], words["four"], at(0x3B4))
    a("MOV_TO_ICT", words["ict"], word("odd offset", 3), words["value"])              # 0206
    a("MOV_FM_ICT", words["ict"], words["odd offset"], at(0x3B6))                     # 0206
    a("MOV_TO_ICT", word("odd", odd), words["four"], words["value"])                  # 0205
    a("MOV_FM_ICT", words["odd"], words["four"], at(0x3B6))                           # 0205
    # Block moves: more than 256 bytes, unaligned; the top of a region of more than 2048 bytes
    for k in range(34):
        a.put(0x400 + 8 * k, [0x1111111111111111 * (k % 15 + 1)], 8)
    a.put(0x800, [0xA5A5A5A55A5A5A5A, 0x0123456789ABCDEF], 8)

    def move(name, target, source, count):
        a("BLK_MOV", word(name + " to", target[0] | target[1] << 16, 4),
          word(name + " from", source[0] | source[1] << 16, 4), word(name + " count", count))
    here = img.DATA_SELECTOR
    move("very long", (here, 0x900), (here, 0), 1599)                                 # 200 units
    move("long", (here, 0x602), (here, 0x400), 263)                                   # 33 units
    move("top", (here, 0x100), (here, 0), 2048 + 15)                                  # 2 units, from 2048 on
    move("end", (here, 0xFFF8), (here, 0), 15)                                        # 0001
    move("hidden", (here, 0x600), (hidden, 0), 15)                                    # 20C0
    move("fixed", (fixed, 0x600), (here, 0), 15)                                      # 60E0
    move("short", (here, 0x0FFC), (here, 0), 7)                                       # 6080
    a("RESTRICT_RIGHTS", word("all rights", 0xFFFFFFFF, 4), word("kept", 26 << 2))
    # A full operand stack: no room for the old value
    a.put(0x3C0, [0x410 - 16, -(0x410 - 16) & 0xFFFF], 2)
    a("ADJ_SP", at(0x3C0), at(0x3C4))
    a("INDIV_ADD_SO", at(0x386), at(0x388))                                           # 7880
    a("INDIV_ADD_O", at(0x390), at(0x394))                                            # 7880
    a("INDIV_INS_SO", at(0x39C), at(0x39E), at(0x3A0))                                # 7880
    a("INDIV_INS_O", at(0x3A4), at(0x3A8), at(0x3AC))                                 # 7880
    a("ADJ_SP", at(0x3C2), at(0x3C4))
    h("MOV_SO", area(66), element(0x3D0, 26))             # the codes, in their order
    h("INC_SO", EVENTS, EVENTS)
    h("BR_ISEG_WO_TRACE", area(48))
    faults = [0x0202, 0x0209, 0x0206, 0x0206, 0x0206, 0x0205, 0x0205, 0x0001, 0x20C0, 0x60E0, 0x6080] + [0x7880] * 4
    image, start, out, end, answers = finish(a, [
        (img.DATA + 0x380, 2, 0), (img.DATA + 0x382, 1, 1), (img.DATA + 0x384, 1, 0),
        (img.DATA + 0x388, 2, 12), (img.DATA + 0x38A, 2, 7),
        (img.DATA + 0x394, 4, 0x00FF0102), (img.DATA + 0x398, 4, 3),
        (img.DATA + 0x3A0, 2, 0xF078), (img.DATA + 0x3A2, 2, 0xF000),
        (img.DATA + 0x3AC, 4, 0x12340028), (img.DATA + 0x3B0, 4, 0x12340000),
        (img.DATA + 0x602, 8, 0x1111111111111111), (img.DATA + 0x702, 8, 0x3333333333333333),
        (img.DATA + 0x900, 8, 0xA5A5A5A55A5A5A5A), (img.DATA + 0x908, 8, 0x0123456789ABCDEF),
        (img.DATA + 26, 2, len(faults)), *[(img.DATA + 0x3D0 + 2 * k, 2, code) for k, code in enumerate(faults)]])
    system(image)
    h.attach(image, out, FAULT, 0, CLOSED)
    for slot, name, rights in ((22, "ICT", img.RIGHTS), (23, "ICT_ODD", img.RIGHTS),
                               (24, "DATA", img.RIGHTS & ~(1 << 18)), (25, "DATA", img.RIGHTS & ~(1 << 19)),
                               (26, "DATA", img.RIGHTS & ~(1 << 16))):
        image.slot(img.CONTEXT, slot, image.ad(name, rights))
    answers.append((img.CONTEXT - 4 * 27, 4, image.ad("DATA", img.RIGHTS & ~(1 << 16))))
    return image, start, out, end, answers


def creation():
    """Objects and refinements from the stack and from heaps, used at once, and the faults of the
    four operators. The handler lists the fault codes and goes on behind the faulted instruction."""
    a, h = Assembler(), Assembler()
    words = []

    def word(value, size=2):
        words.append(0x40 + 8 * len(words))
        a.put(words[-1], [value], size)
        return at(words[-1])

    def lengths(data, access=0):
        return word((data - 1 if data else 0) | (data > 0) << 16 | (access // 2 - 1 if access else 0) << 17, 4)

    def extent(offset, length, access_at=0, access=0):
        return word(1 | (access // 2 - 1 if access else 0) << 1 | access_at << 16 | (length - 1) << 32 | offset << 48, 8)
    stack, heap, heap0, tco, create_only = word(0), word(20 << 2), word(21 << 2), 22 << 2, 25 << 2
    new, large, part, inner, typed, spare = (k << 2 for k in (16, 17, 18, 19, 24, 27))
    data, value = img.DATA_SELECTOR, word(0x5AA5)

    a("CREATE_OBJ", stack, word(new), lengths(16, 8))
    a("MOV_SO", value, place(new, 2))
    a("MOV_SO", place(new, 2), at(0x380))
    a("CREATE_OBJ", heap, word(large), lengths(16))
    a("MOV_SO", value, place(large, 0))
    a("MOV_SO", place(large, 0), at(0x382))
    a("CREATE_OBJ", heap, word(spare), lengths(2600))                       # 0208: the block is dirty
    a("CREATE_TYPED_OBJ", heap0, word(tco | spare << 16, 4), lengths(2312))  # 0208: 8 bytes over the limit
    a("MOV_SO", word(0), place(30 << 2, 40))                                # the program clears that bit
    a("CREATE_OBJ", heap, word(spare), lengths(2600))
    a("CREATE_OBJ", heap, word(spare), lengths(3000))                       # 020E
    a("CREATE_OBJ", heap, word(spare), lengths(6200))                       # 020F
    a("CREATE_OBJ", heap0, word(spare), lengths(1000))                      # the next block
    a("CREATE_OBJ", word(data), word(spare), lengths(4))                    # 8049
    a("CREATE_TYPED_OBJ", heap0, word(tco | typed << 16, 4), lengths(8, 4))
    a("CREATE_TYPED_OBJ", stack, word(tco | spare << 16, 4), lengths(0))
    a("CREATE_TYPED_OBJ", stack, word(tco | spare << 16, 4), lengths(2))
    a("CREATE_TYPED_OBJ", stack, word(data | spare << 16, 4), lengths(4))   # 804E
    a("CREATE_TYPED_OBJ", heap, word(tco | spare << 16, 4), lengths(6200))  # 020F
    a("CREATE_TYPED_OBJ", word(26 << 2), word(tco | spare << 16, 4), lengths(4))           # 804B
    a("CREATE_RFN", stack, word(part | data << 16, 4), extent(0x200, 16))
    a("MOV_SO", value, place(part, 4))
    a("MOV_SO", at(0x204), at(0x384))
    a("CREATE_RFN", heap, word(inner | part << 16, 4), extent(4, 4))        # a refinement of it
    a("MOV_SO", place(inner, 0), at(0x386))
    a("CREATE_RFN", stack, word(spare | 29 << 2 << 16, 4), extent(0, 4))    # 0205: a null source
    a("CREATE_RFN", stack, word(spare | part << 16, 4), extent(8, 16))      # 020A
    a("CREATE_RFN", stack, word(spare | data << 16, 4), extent(0, 4, 2, 4))  # 0209
    a("CREATE_TYPED_RFN", word(tco | 21 << 2 << 16 | spare << 32 | 23 << 2 << 48, 8), extent(0, 8, 0, 8))
    a("CREATE_TYPED_RFN", word(tco | spare << 32 | 23 << 2 << 48, 8), extent(4, 8))
    a("CREATE_TYPED_RFN", word(tco | spare << 32 | 23 << 2 << 48, 8), extent(8, 4, 4, 8))
    a("CREATE_TYPED_RFN", word(tco | spare << 32 | data << 48, 8), extent(0, 4))           # 0208: type
    a("CREATE_TYPED_RFN", word(create_only | spare << 32 | 23 << 2 << 48, 8), extent(0, 4))  # 0206
    a("CREATE_TYPED_RFN", word(tco | spare << 32 | 23 << 2 << 48, 8), extent(0, 4, 2, 4))   # 0209
    h("MOV_SO", area(66), element(0x3D0, 26))
    h("INC_SO", EVENTS, EVENTS)
    h("BR_ISEG_WO_TRACE", area(48))
    faults = [0x0208, 0x0208, 0x020E, 0x020F, 0x8049, 0x804E, 0x020F, 0x804B, 0x0205, 0x020A, 0x0209, 0x0208, 0x0206, 0x0209]
    image, start, out, end, answers = finish(a, [
        (img.DATA + 0x380, 2, 0x5AA5), (img.DATA + 0x382, 2, 0x5AA5), (img.DATA + 0x384, 2, 0x5AA5),
        (img.DATA + 0x386, 2, 0x5AA5),
        (img.DATA + 26, 2, len(faults)), *[(img.DATA + 0x3D0 + 2 * k, 2, code) for k, code in enumerate(faults)]])
    system(image)
    h.attach(image, out, FAULT, 0, CLOSED)
    for slot, name in ((20, "SRO"), (21, "SRO0"), (22, "TCO1"), (23, "TYPED1"), (25, "TCO2"), (26, "SRO1"), (30, "HEAP")):
        image.slot(img.CONTEXT, slot, image.ad(name, img.RIGHTS & ~8 if name == "TCO2" else img.RIGHTS))
    return image, start, out, end, answers


def process_mode():
    """SET PROCESS MODE and READ PROCESS CLOCK. The clock holds a value from the image."""
    a, h = Assembler(), Assembler()
    own, weak, data = 13 << 2, 20 << 2, img.DATA_SELECTOR
    a.put(0x40, [own, weak, data, 0x2000, 3], 2)        # the last: bits that stay as they are
    a.put(0x50, [21 << 2], 2)
    word_of_refinement = at(0x50)
    a.put(0x60, [0x1234, 2, 0xFFFE], 2)
    a("MOV_SO", at(0x60), S)                           # in the top-of-stack register
    a("ADJ_SP", at(0x62), at(0x64 + 2))                # it goes to memory before the pointer moves
    a("ADJ_SP", at(0x64), at(0x64 + 2))
    a("MOV_SO", S, at(0x384))
    a("SET_PRCS_MODE", at(0x40), at(0x46))             # an inexact result is a fault from now on
    a("READ_PRCS_CLOCK", at(0x380))
    a("SET_PRCS_MODE", at(0x42), at(0x48))             # 0206: no right to set the mode
    a("SET_PRCS_MODE", at(0x44), at(0x48))             # 8045: not a process
    a("SET_PRCS_MODE", at(0x40), at(0x48))
    a("ENTER_ENV_2", word_of_refinement)               # the level of the base object counts, not its own
    a.put(0x52, [23 << 2, 22 << 2], 2)
    a("RETRIEVE_TYPE_DEF", at(0x52), at(0x54))         # a generic object that only GDPs can use
    h("MOV_SO", area(66), element(0x3D0, 26))
    h("INC_SO", EVENTS, EVENTS)
    h("BR_ISEG_WO_TRACE", area(48))
    faults = [0x0206, 0x8045]
    image, start, out, end, answers = finish(a, [
        (img.DATA + 0x380, 4, 0x12345678), (img.DATA + 0x384, 2, 0x1234),
        (img.DATA + 26, 2, len(faults)), *[(img.DATA + 0x3D0 + 2 * k, 2, code) for k, code in enumerate(faults)]])
    system(image)
    image.put(img.PROCESS + 20, 0x40, 2)                # Trace Enable stays
    answers.append((img.PROCESS + 20, 2, 0x40))
    h.attach(image, out, FAULT, 0, CLOSED)
    image.put(img.PROCESS + 22, 0x12345678, 4)
    image.slot(img.CONTEXT, 21, image.ad("TYPED1R"))
    image.put(img.SYSTEM + 16 * img.REFINEMENT["TYPED1R"][0] + 10, 9, 2)     # the refinement says 9, its base 0
    answers.append((img.PROCESS + 28, 2, 0))           # Entered ENV 2 Level
    image.slot(img.CONTEXT, 23, image.ad("GLOBALS"))
    image.put(img.SYSTEM + 16 * img.SYSTEM_OBJECT["GLOBALS"][0] + 8, 1 << 5, 1)              # processor type GDP
    answers.append((img.CONTEXT - 4 * 23, 4, image.ad("TDO")))
    image.slot(img.CONTEXT, 20, image.ad("PROCESS", img.RIGHTS & ~2))
    return image, start, out, end, answers


def processors():
    """SEND TO PROCESSOR and READ PROCESSOR STATUS: a message that is sent, one that must wait because the last
    one has not been answered, a locked communication object, and one without the right to send."""
    a, h = Assembler(), Assembler()
    own, other, locked, weak = 16 << 2, 17 << 2, 18 << 2, 19 << 2
    a.put(0x40, [other, 9, own, weak, locked], 2)
    a("SEND_PSOR", at(0x46), at(0x42), at(0x380))      # 0206: no right to send
    a("SEND_PSOR", at(0x40), at(0x42), at(0x381))      # sent
    a("SEND_PSOR", at(0x40), at(0x42), at(0x382))      # two responses are still to come
    a("SEND_PSOR", at(0x48), at(0x42), at(0x383))      # locked: after all retries, FALSE
    a("READ_PSOR_STATUS", at(0x384))
    a.put(0x60, [own, img.DATA_SELECTOR, 0xFFF0, 20 << 2, 0, 21 << 2, 0, 23 << 2], 2)
    a("INSPECT_OBJ", at(0x60), at(0x62))               # 6080: the destination is too small
    a("INSPECT_OBJ", at(0x60), at(0x6A))               # 60e0: no right to write it
    a("INSPECT_OBJ", at(0x6E), at(0x62))               # 0205: no object to inspect
    h("MOV_SO", area(66), element(0x3D0, 26))
    h("INC_SO", EVENTS, EVENTS)
    h("BR_ISEG_WO_TRACE", area(48))
    image, start, out, end, answers = finish(a, [
        (img.DATA + 0x381, 1, 1), (img.DATA + 0x382, 1, 0), (img.DATA + 0x383, 1, 0),
        (img.DATA + 26, 2, 4), *[(img.DATA + 0x3D0 + 2 * k, 2, code) for k, code in enumerate((0x0206, 0x6080, 0x60E0, 0x0205))]])
    system(image)
    h.attach(image, out, FAULT, 0, CLOSED)
    free, taken = img.SYSTEM_OBJECT["PCO2"][1], img.OBJECT["PCO"][1]
    for at_, values in ((free, (0, 0, 0, 2, 7)), (taken, (0x0201, 0, 0, 1, 1))):
        for k, value in enumerate(values):
            image.put(at_ + 2 * k, value, 2)
    for slot, value in ((16, image.ad("PCO2")), (17, image.ad("PCO2")), (18, image.ad("PCO")),
                        (19, image.ad("PCO2", img.RIGHTS & ~2))):
        image.slot(img.CONTEXT, slot, value)
    image.slot(img.CONTEXT, 21, image.ad("DATA", img.RIGHTS & ~(1 << 19)))
    image.clock = 0x123
    answers += [(free + 4, 2, 2), (free + 2, 2, 9), (free, 2, 0),
                (img.DATA + 0x384, 4, 0x123 << 16 | image.get(img.PROCESSOR + 2, 2))]
    return image, start, out, end, answers


def ports(mode="wake"):
    """CONDITIONAL SEND and CONDITIONAL RECEIVE: a full port, a blocked sender whose carrier is forwarded
    to a second port, and the faults of the two operators. At the second port a receiver is woken, or the
    sender waits again behind another one, or its message goes between two of other priorities, and a later one behind one of its own."""
    full = mode == "full"
    a, h = Assembler(), Assembler()
    port, port2, weak, message = 16 << 2, 17 << 2, 18 << 2, 19 << 2
    a.put(0x40, [port, message, port2, weak], 2)
    sel, msg, sel2, no_right = at(0x40), at(0x42), at(0x44), at(0x46)
    # The faults first: a RECEIVE puts its message where the handler expects the process
    a("COND_SEND", no_right, msg, at(0x388))           # 0206
    a("COND_RECEIVE", no_right, at(0x388))             # 0206
    a("SEND_PRCS", no_right)                           # 0206: no right to send a process
    a("COND_SEND", sel, msg, at(0x380))                # full: refused
    a("COND_RECEIVE", sel, at(0x381))                  # the blocked sender gets the room and is forwarded
    a("COND_RECEIVE", sel, at(0x382))
    a("COND_RECEIVE", sel, at(0x383))                  # the message of the sender
    a("COND_RECEIVE", sel, at(0x384))                  # empty
    a("COND_SEND", sel, msg, at(0x385))
    a("COND_SEND", sel2, msg, at(0x386))
    a("COND_SEND", sel2, msg, at(0x387))
    h("MOV_SO", area(66), element(0x3D0, 26))
    h("INC_SO", EVENTS, EVENTS)
    h("BR_ISEG_WO_TRACE", area(48))
    faults = [0x0206, 0x0206, 0x0206]
    image, start, out, end, answers = finish(a, [
        *[(img.DATA + 0x380 + k, 1, v) for k, v in enumerate((0, 1, 1, 0, 0, 1, int(mode != "full"), int(mode == "wake")))],
        (img.DATA + 26, 2, len(faults)), *[(img.DATA + 0x3D0 + 2 * k, 2, code) for k, code in enumerate(faults)]])
    system(image)
    h.attach(image, out, FAULT, 0, CLOSED)
    place = {name: img.SYSTEM_OBJECT[name][1] for name in ("PORT", "PORT2", "W0", "W1", "W2", "PCO2")}

    def queue(name, capacity, waiting):
        fence = place[name]
        offsets = [16 + 8 * k for k in range(capacity)]
        image.put(fence + 2, 0, 2)
        image.put(fence + 4, offsets[0] if offsets else 0, 2)
        for k, offset in enumerate(offsets):
            image.put(fence + offset, offsets[k + 1] if k + 1 < capacity else 0, 2)
        image.slot(fence, 0, waiting)
        image.slot(fence, 1, waiting)
    queue("PORT", 1, image.ad("W0"))
    fence = place["PORT"]                              # one message queued, no free entry
    for offset, value in ((4, 0), (6, 16), (8, 16)):
        image.put(fence + offset, value, 2)
    image.slot(fence, 2, image.ad("TDO1"))
    sender = place["W0"]                               # it waits to send, and goes on to PORT2
    for offset, value in ((0, 0x101), (2, 1 | 8)):
        image.put(sender + offset, value, 2)
    for index, value in ((1, image.ad("PORT")), (2, image.ad("PORT2")), (4, image.ad("GLOBALS")),
                         (5, image.ad("OTHER"))):
        image.slot(sender, index, value)
    queue("PORT2", {"wake": 2, "full": 1, "priority": 4, "deadline": 4}[mode], image.ad("W2") if mode == "wake" else 0)
    fence = place["PORT2"]
    if full:                                           # one message, no free entry, and a sender waits
        for offset, value in ((4, 0), (6, 16), (8, 16)):
            image.put(fence + offset, value, 2)
        image.slot(fence, 2, image.ad("TDO1"))
        other = image.ad("W1")
        image.slot(fence, 0, other)
        image.slot(fence, 1, other)
    if mode in ("priority", "deadline"):               # priorities 3 and 0 are queued, 2 arrives, then 0
        for offset, value in ((2, 1 + (mode == "deadline")), (4, 32), (6, 16), (8, 24), (16, 24), (24, 0), (32, 40),
                              (40, 0)):
            image.put(fence + offset, value, 2)
        for offset, priority in ((16, 3), (24, 0)):    # the deadline of the second is relative to the first
            image.put(fence + offset + 2, priority << 16 | (mode == "deadline") * (5 if offset == 16 else 1), 4)
            image.slot(fence, offset // 8, image.ad("TDO1"))
        image.put(place["W0"] + 8, 2 << 16 | 2 * (mode == "deadline"), 4)
        image.clock = 0                                # no time passes
    for offset, value in ((0, 0x101), (2, 0)):         # a processor that waits for a message
        image.put(place["W2"] + offset, value, 2)
    image.slot(place["W2"], 1, image.ad("PORT2"))
    image.slot(place["W2"], 8, image.ad("PCO2"))
    for offset, value in ((6, 1), (8, 2)):
        image.put(place["PCO2"] + offset, value, 2)
    for slot, value in ((16, image.ad("PORT", img.RIGHTS & ~(3 << 18))), (17, image.ad("PORT2", img.RIGHTS & ~(3 << 18))),
                        (18, image.ad("PORT", img.RIGHTS & ~14)), (19, image.ad("DATA"))):
        image.slot(img.CONTEXT, slot, value)
    pair = place["PORT2"]
    answers += {
        "wake": [(place["W2"] - 4 * 7, 4, image.ad("GLOBALS")), (place["PCO2"] + 4, 2, 1)],
        # the sender is behind the other one at the second port
        "full": [(pair - 4, 4, image.ad("W1")), (pair - 8, 4, image.ad("W0")),
                 (place["W1"] - 4, 4, image.ad("W0")), (sender - 4 * 6, 4, image.ad("GLOBALS") | 1 << 16)],
        # the queue: priority 3, then 2 in the free entry at 32, then 1
        "priority": [(pair + 16, 2, 32), (pair + 32, 2, 24), (pair + 24, 2, 40), (pair + 8, 2, 40), (pair + 34, 4, 2 << 16)],
        # priorities 3 and 0 with deadlines 5 and 6; two of priority 2 and deadline 2 go between them
        "deadline": [(pair + 16, 2, 32), (pair + 32, 2, 40), (pair + 40, 2, 24), (pair + 34, 4, 2 << 16 | 0xFFFD), (pair + 26, 2, 6)]}[mode]
    return image, start, out, end, answers


def ports_full():
    return ports("full")


def ports_priority():
    return ports("priority")


def ports_deadline():
    return ports("deadline")


def surrogates():
    """SURROGATE SEND and SURROGATE RECEIVE: a surrogate that is forwarded at once, one without a second
    port, one that waits for a message and is then found by a SEND, and the faults."""
    a, h = Assembler(), Assembler()
    words = []

    def word(value, size=2):
        words.append(0x40 + 4 * len(words))
        a.put(words[-1], [value], size)
        return at(words[-1])

    def carrier(second, surrogate):
        return word(second << 2 | surrogate << 18, 4)
    port, port2, port3 = word(16 << 2), word(17 << 2), word(18 << 2)
    message, sc1, sc2, refined, no_right, not_surrogate, queued, none = 19, 20, 21, 22, 23, 24, 27, 26
    msg = word(message << 2)
    a("SUR_SEND", port, msg, carrier(none, not_surrogate))             # 0205: a process carrier
    a("SUR_SEND", port, msg, carrier(none, no_right))                  # 0205: no Surrogate Rights
    a("SUR_SEND", port, msg, carrier(25, sc1))                      # 0207: no Send Rights at the second
    a("SUR_SEND", port, msg, carrier(17, sc1))                      # sent, and on to PORT2
    a("SUR_SEND", port, msg, carrier(none, sc1))                    # sent, no second port
    a("SUR_SEND", port, msg, carrier(17, sc1))                      # and once more
    a("SUR_RECEIVE", port3, carrier(17, refined))                   # waits at the empty PORT3
    a("SUR_RECEIVE", port3, carrier(17, sc2))                       # 0209: it waits, locked
    a("SUR_RECEIVE", port3, carrier(17, queued))                    # 020C: it names a port
    a("COND_SEND", port3, msg, at(0x380))                           # goes to the surrogate, on to PORT2
    a("SUR_RECEIVE", port2, carrier(none, sc1))                        # takes a message
    a("SUR_RECEIVE", port2, carrier(none, sc1))                        # and the next
    h("MOV_SO", area(66), element(0x3D0, 26))
    h("INC_SO", EVENTS, EVENTS)
    h("BR_ISEG_WO_TRACE", area(48))
    faults = [0x0205, 0x0205, 0x0207, 0x0209, 0x020C]
    image, start, out, end, answers = finish(a, [
        (img.DATA + 0x380, 1, 1), (img.DATA + 26, 2, len(faults)),
        *[(img.DATA + 0x3D0 + 2 * k, 2, code) for k, code in enumerate(faults)]])
    system(image)
    h.attach(image, out, FAULT, 0, CLOSED)
    place = {name: img.SYSTEM_OBJECT[name][1] for name in ("PORT", "PORT2", "PORT3", "SC1", "SC2", "W1", "W2", "PCO2")}
    for name in ("PORT", "PORT2", "PORT3"):                          # empty FIFO ports with four entries
        fence = place[name]
        image.put(fence + 4, 16, 2)
        for k in range(4):
            image.put(fence + 16 + 8 * k, 24 + 8 * k if k < 3 else 0, 2)
    for name, payload in (("SC1", "OTHER"), ("SC2", "GLOBALS")):
        image.put(place[name] + 2, 2, 2)                             # a surrogate carrier
        image.slot(place[name], 4, image.ad(payload))
        image.slot(place[name], 8, image.ad("PCO2"))
    image.put(place["SC2"] + 2, 2 | 12, 2)                           # it has received before
    image.put(place["W2"] + 2, 1, 2)                                 # a process carrier
    image.put(place["W1"] + 2, 2, 2)                                 # a surrogate that names a port
    image.slot(place["W1"], 1, image.ad("PORT"))
    type_rights = img.RIGHTS & ~(3 << 18)
    for slot, value in ((16, image.ad("PORT", type_rights)), (17, image.ad("PORT2", type_rights)),
                        (18, image.ad("PORT3", type_rights)), (25, image.ad("PORT2", type_rights & ~2)),
                        (message, image.ad("DATA")), (sc1, image.ad("SC1")), (sc2, image.ad("SC2")),
                        (refined, image.ad("SC2R")), (no_right, image.ad("SC1", img.RIGHTS & ~2)),
                        (not_surrogate, image.ad("W2")), (queued, image.ad("W1")), (none, 0)):
        image.slot(img.CONTEXT, slot, value)
    answers += [
        # SC1 received the first message that it had carried on to PORT2 before: its second message
        (place["SC1"] - 4 * 7, 4, image.ad("OTHER") | 1 << 16),
        (place["SC2"] - 4 * 7, 4, image.ad("DATA") | 1 << 16),
        (place["PORT"] + 6, 2, 16)]                                  # PORT holds both messages
    return image, start, out, end, answers


def switching(ready=2, away=False):
    """SEND, RECEIVE and SEND PROCESS: the process blocks or sends itself away, the next one is bound and
    runs the other instruction object, and with nothing left to run the processor idles."""
    a, other = Assembler(), Assembler()
    a.put(0x40, [16 << 2, 19 << 2], 2)
    port, msg = at(0x40), at(0x42)
    if away:
        a("SEND_PRCS", port)                           # the first process goes at once
    a("SEND", port, msg)                               # room: goes on
    a("RECEIVE", port)                                 # a message: goes on
    a("INSPECT_AD", at(0x44), at(0x48))                # the Interprocess Message: below
    a.put(0x44, [13 << 2], 2)
    a("RECEIVE", port)                                 # empty: the process waits at the port
    a("INSPECT_AD", at(0x44), at(0x4C))                # it has been woken with a message
    a("RECEIVE", port)
    a("RECEIVE", port)
    a("RECEIVE", port)
    a("RECEIVE", port)                                 # nothing left, and no process: idle
    other("INC_SO", place(4 << 2 | 1, 0x60), data(0x60))  # each process counts itself, through environment 1
    other("SEND", data(0x40), data(0x42))              # the first wakes the waiting process
    other("SEND_PRCS", data(0x40))                     # sends the message of its carrier and goes away
    image, start, out, end, answers = finish(a, [], stop=True)
    end = img.CODE, -1                                 # it stops by idling
    image.add_system()
    image.slot(img.CONTEXT, 4, image.ad("DATA"))
    image.add_processes(__import__("random").Random(1))
    image.fill_dispatching(ready)
    other.attach(image, out, OTHER, 3, OPEN)
    for k in range(2):                                 # without the random cases
        process, carrier, context = (img.READY_OBJECT[f"{c}{k}"][1] for c in "PCX")
        image.put(process + 20, 1, 2)
        image.put(carrier + 2, 1, 2)
        image.slot(carrier, 3, 0)
        image.slot(carrier, 6, 0)
        image.put(carrier + 16, 0, 2)
        image.slot(carrier, 4, img.ad(img.SYSTEM_TABLE, img.READY_OBJECT[f"C{k}"][0]))
        for offset, value in ((2, img.STACK), (4, img.OTHER_DAI), (6, 64)):
            image.put(context + offset, value, 2)
    restarted, context = (img.READY_OBJECT[f"{c}1"][1] for c in "CX")
    for offset, value in ((2, img.STACK), (4, img.OTHER_DAI), (6, 64)):    # the second starts from its
        image.put(restarted + 16 + offset, value, 2)   # fault restart area, not from what its context holds
        image.put(context + offset, 0, 2)
    image.put(restarted + 16, 1, 2)
    fence = img.SYSTEM_OBJECT["PORT"][1]               # the port of the test: empty, four entries
    image.put(fence + 2, 0, 2)
    for offset, value in ((4, 16), (6, 0), (8, 0), (16, 24), (24, 32), (32, 40), (40, 0)):
        image.put(fence + offset, value, 2)
    image.slot(fence, 0, 0)
    image.slot(fence, 1, 0)
    image.slot(img.CONTEXT, 16, image.ad("PORT", img.RIGHTS & ~(3 << 18)))
    image.slot(img.CONTEXT, 19, image.ad("TDO1"))
    for k in range(2):
        image.slot(img.READY_OBJECT[f"X{k}"][1], 16, image.ad("PORT", img.RIGHTS & ~(3 << 18)))
        image.slot(img.READY_OBJECT[f"X{k}"][1], 19, image.ad("TDO2"))
        image.slot(img.READY_OBJECT[f"X{k}"][1], 5,     # environment 1 is the context itself
                   img.ad(img.SYSTEM_TABLE, img.READY_OBJECT[f"X{k}"][0]))
    image.slot(img.OBJECT["CARRIER"][1], 4, image.ad("CARRIER"))
    image.slot(img.OBJECT["CARRIER"][1], 3, 0)
    answers += [(img.DATA + 0x48, 4, image.ad("TDO1")), (img.DATA + 0x60, 2, ready),
                (img.PROCESSOR + 2, 2, 0x101)]        # processor 1, idle
    if ready:
        answers.append((img.DATA + 0x4C, 4, image.ad("TDO2")))
    if ready == 2:
        answers.append((restarted + 16, 2, 0))           # the restart area has been used
    return image, start, out, end, answers


def switching_alone():
    return switching(ready=0)


def scheduling():
    """DELAY PROCESS and the end of service periods: the process is delayed and the processor idles until the
    system clock wakes it, then it uses up two periods of 3 and goes to its scheduling port."""
    a, h = Assembler(), Assembler()
    a.put(0x40, [0, 5], 2)
    a("DELAY_PRCS", at(0x40))                          # 0002: the delay must be positive
    a("DELAY_PRCS", at(0x42))
    a("INC_SO", at(0x60), at(0x60))                    # its period ends in here
    a("INC_SO", at(0x60), at(0x60))                    # and the second one in here
    a("INC_SO", at(0x60), at(0x60))                    # never
    h("MOV_SO", area(66), element(0x3D0, 26))
    h("INC_SO", EVENTS, EVENTS)
    h("BR_ISEG_WO_TRACE", area(48))
    image, start, out, end, _ = finish(a, [], stop=True)
    end = img.CODE, -1                                 # it stops by idling
    system(image)
    h.attach(image, out, FAULT, 0, CLOSED)
    image.add_processes(__import__("random").Random(1))
    image.fill_dispatching(0)
    image.add_delayed(__import__("random").Random(1), [])
    for offset, value in ((16, 1), (18, 3), (22, 0), (24, 0)):     # one more period, of 3
        image.put(img.PROCESS + offset, value, 2)
    carrier = img.OBJECT["CARRIER"][1]
    image.slot(carrier, 3, 0)
    image.slot(carrier, 4, image.ad("CARRIER"))        # it sends itself
    scheduler = img.SYSTEM_OBJECT["PORT2"][1]          # an empty FIFO port with two entries
    for offset, value in ((0, 0), (2, 0), (4, 16), (6, 0), (8, 0), (16, 24), (24, 0)):
        image.put(scheduler + offset, value, 2)
    image.slot(scheduler, 0, 0)
    image.slot(scheduler, 1, 0)
    image.slot(img.PROCESS, 7, image.ad("PORT2"))
    image.clock = 0
    image.ticks = {5: 3, 7: 3}                         # during the two increments that run
    image.wakes = [2, 4]                               # while the processor is idle
    answers = [(img.DATA + 0x60, 2, 2), (img.DATA + 26, 2, 1), (img.DATA + 0x3D0, 2, 2), (img.PROCESS + 16, 2, 0), (img.PROCESS + 22, 4, 6),
               (scheduler + 6, 2, 16), (img.PROCESSOR + 2, 2, 0x101)]
    return image, start, out, end, answers


def rescheduling():
    """DELAY PROCESS in alarm mode: the process is not delayed. Its carrier goes to the port that it names as
    its second one, the dispatching port, and the processor takes it from there again."""
    a = Assembler()
    a.put(0x40, [5], 2)
    a("DELAY_PRCS", at(0x40))
    a("INC_SO", at(0x60), at(0x60))
    image, start, out, end, _ = finish(a, [])
    system(image)
    image.add_processes(__import__("random").Random(1))
    image.fill_dispatching(0)
    image.add_delayed(__import__("random").Random(1), [])
    image.put(img.PROCESSOR + 2, img.pack("processor_status", processor_id=1, processor_state=4, dispatching_mode=1), 2)
    for offset in (16, 18):
        image.put(img.PROCESS + offset, 0xFFFF, 2)
    carrier = img.OBJECT["CARRIER"][1]
    image.slot(carrier, 3, 0)
    image.slot(carrier, 4, image.ad("CARRIER"))        # it sends itself
    answers = [(img.DATA + 0x60, 2, 1), (img.DATA + 0x3F0, 2, 1), (img.PROCESSOR + 2, 2, 0x114)]
    return image, start, out, end, answers


def switching_away():
    """The first process sends itself away and no other is ready."""
    image, start, out, end, _ = switching(ready=0, away=True)
    return image, start, out, end, [(img.PROCESSOR + 2, 2, 0x101)]


CONTEXTS = [switching, switching_alone, switching_away, scheduling, rescheduling, timed_trace, processors, surrogates, ports, ports_full, ports_priority, ports_deadline, process_mode, creation, locks_and_moves, recursion, type_manager, refined_domain, raised, traced_calls, local_objects, own_environments]
ALL = [total, sort, fibonacci, divisor, expression, checksum, remainder, statistics, saturate, full_trace, flow_trace,
       *CONTEXTS]
