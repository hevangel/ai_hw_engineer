"""The simulator of the decode pipeline as a function, and an interpreter of MacroOps.

The interpreter knows the MacroOp (specification 7.4) but no x86 instruction.
"""
import math
import os
import re
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "..", "src")
PLACE = ("eip len exc nop fp op sz ssz dv av bv d a b dh ah bh bi ma mb cc fr fw agu ld st push lock seg basev idxv base idx "
         "scale a32 msz disp imm fc fop pipe fdv fav fbv fd fa fb fpush fpop fsw").split()
LINE = "clock vec entry rep opc modrm imm2 redo redo_eip taken target".split()


def names(file, last):
    """The members of the enumeration that ends with `last`."""
    text = re.sub(r"//.*", "", open(os.path.join(SRC, file)).read())
    return [n.strip() for n in re.search(r"\{([^{}]*)\}\s*%s;" % last, text)[1].split(",")]


IOP = names("k7_pkg.sv", "iop_t")
EXC = names("k7_pkg.sv", "exc_t")
ENTRY = [n[2:] for n in names("k7_mectl.sv", "entry_t")]
X87 = {int(v): k for k, v in re.findall(r"\b(F_\w+) = 8'd(\d+)", open(os.path.join(SRC, "k7_pkg.sv")).read())}


class Rec:
    def __init__(self, fields, words):
        assert len(fields) == len(words), "field list"
        self.__dict__.update(zip(fields, map(int, words)))

    def key(self):
        return tuple(sorted(self.__dict__.items()))


class Line(Rec):
    def __init__(self, text):
        head, *places = text.split(" | ")
        super().__init__(LINE, head.split())
        self.places = [Rec(PLACE, p.split()) for p in places]
        for i, p in enumerate(self.places):
            p.op, p.exc = IOP[p.op], EXC[p.exc]
            p.taken = self.taken >> i & 1


def simulate(sim, programs):
    """programs: (flags, eip, seed, offset, lines, {at: target}, bytes). A list of (lines, redos)."""
    text = "".join("%d %x %d %d %d %d %s %s\n" % (f, e, s, o, n, len(p), " ".join("%d %d" % x for x in p.items()), b.hex())
                   for f, e, s, o, n, p, b in programs)
    out = subprocess.run([sim], input=text, capture_output=True, text=True, check=True).stdout
    result, lines = [], []
    for line in out.splitlines():
        if line[0] == ".":
            if not lines:
                raise AssertionError("no instruction came out of program %d" % len(result))
            result.append((lines, int(line[2:])))
            lines = []
        else:
            lines.append(Line(line))
    assert len(result) == len(programs), "simulator output"
    return result


OF, SF, ZF, AF, PF, CF = 32, 16, 8, 4, 2, 1      # as in flags_t
BIT = {OF: 0x800, SF: 0x80, ZF: 0x40, AF: 0x10, PF: 4, CF: 1}


def x86_flags(f):
    return sum(v for k, v in BIT.items() if f & k)


def pack_flags(e):
    return sum(k for k, v in BIT.items() if e & v)


def condition(cc, f):
    c, z, s, o, p = (bool(f & x) for x in (CF, ZF, SF, OF, PF))
    v = [o, c, z, c or z, s, p, s != o, z or s != o][cc >> 1]
    return v != bool(cc & 1)


def address(m, regs, bases):
    mask = 0xFFFFFFFF if m.a32 else 0xFFFF
    ea = (m.disp + (regs[m.base] if m.basev else 0) + ((regs[m.idx] << m.scale) if m.idxv else 0)) & mask
    return ea, (bases[m.seg] + ea) & 0xFFFFFFFF


def run(m, regs, flags, bases, read, next_eip, d32):
    """Executes an integer MacroOp. Returns registers, flags, writes {address: byte}, EIP, undefined flags."""
    regs, write, eip, undef = list(regs), {}, next_eip, 0
    size = 1 << m.sz
    mask, top = (1 << 8 * size) - 1, 1 << 8 * size - 1
    linear = None
    if m.agu:
        ea, linear = address(m, regs, bases)
    if m.nop or m.op == "I_PREF":
        return regs, flags, write, eip, undef
    old_a = regs[m.a] if m.av else 0xDEADBEEF          # must not be used unless it is read
    a = old_a >> 8 if m.ah else old_a
    b = (regs[m.b] >> 8 if m.bh else regs[m.b]) if m.bv else m.imm if m.bi else 0xBADC0DE5
    if m.ld:
        value = read(linear, 1 << m.msz)
        if m.ma:
            a = value
        if m.mb:
            b = value
    a &= mask
    f_in = flags & m.fr                                 # flags that are not declared read as 0
    carry = f_in & CF
    f, op = 0, m.op[2:]

    def logic(r):
        return (SF if r & top else 0) | (0 if r & mask else ZF) | (0 if bin(r & 0xFF).count("1") & 1 else PF)
    if op in ("ADD", "ADC", "INC", "SUB", "SBB", "CMP", "DEC", "NEG"):
        x, y = a, b & mask
        if op in ("INC", "DEC"):
            y = 1
        if op == "NEG":
            x, y = 0, a
        c = carry if op in ("ADC", "SBB") else 0
        if op in ("ADD", "ADC", "INC"):
            full = x + y + c
            r = full & mask
            f |= OF if ~(x ^ y) & (x ^ r) & top else 0
        else:
            full = x - y - c
            r = full & mask
            f |= OF if (x ^ y) & (x ^ r) & top else 0
        f |= logic(r) | (CF if full != r else 0) | (AF if (x ^ y ^ r) & 16 else 0)
    elif op in ("AND", "OR", "XOR", "TEST"):
        r = {"AND": a & b, "OR": a | b, "XOR": a ^ b, "TEST": a & b}[op] & mask
        f, undef = logic(r), AF
    elif op == "NOT":
        r = ~a & mask
    elif op in ("MOV", "JMPR"):
        r = b & mask
    elif op in ("MOVZX", "MOVSX"):
        w = 16 if m.ssz else 8
        r = b & ((1 << w) - 1)
        if op == "MOVSX" and r >> (w - 1):
            r |= -1 << w
        r &= mask
    elif op == "SIGN":
        r = mask if b & top else 0
    elif op == "BSWAP":
        r = int.from_bytes((b & 0xFFFFFFFF).to_bytes(4, "little"), "big") & mask
    elif op == "BT":
        r, f, undef = 0, a >> (b % (8 * size)) & 1, OF | SF | AF | PF
    elif op == "CMOV":
        r = b & mask if condition(m.cc, f_in) else a
    elif op == "SET":
        r = int(condition(m.cc, f_in))
    elif op in ("CLC", "STC", "CMC"):
        r, f = 0, {"CLC": 0, "STC": CF, "CMC": CF ^ carry}[op]
    elif op == "LEA":
        r = ea & mask
    elif op in ("ROL", "ROR", "RCL", "RCR", "SHL", "SHR", "SAR"):
        n, w = b & 31, 8 * size
        r, c = a, carry
        for _ in range(n):
            hi, lo = r >> (w - 1) & 1, r & 1
            if op == "ROL":
                r, c = (r << 1 | hi) & mask, hi
            elif op == "ROR":
                r, c = r >> 1 | lo << (w - 1), lo
            elif op == "RCL":
                r, c = (r << 1 | c) & mask, hi
            elif op == "RCR":
                r, c = r >> 1 | c << (w - 1), lo
            elif op == "SHL":
                r, c = r << 1 & mask, hi
            elif op == "SHR":
                r, c = r >> 1, lo
            else:
                r, c = r >> 1 | hi << (w - 1), lo
        if n == 0:
            assert m.fw & ~m.fr == 0, "a shift by 0 needs the old flags"
            f = f_in
        else:
            f = c | (logic(r) if op[0] == "S" else 0)
            undef = AF if op[0] == "S" else 0
            if n == 1:
                hi, next_ = r >> (w - 1) & 1, r >> (w - 2) & 1
                o = {"ROL": hi ^ c, "RCL": hi ^ c, "SHL": hi ^ c, "ROR": hi ^ next_, "RCR": hi ^ next_, "SHR": a >> (w - 1),
                     "SAR": 0}[op]
                f |= OF if o else 0
            else:
                undef |= OF
            if n > w and op in ("SHL", "SHR"):
                undef |= CF
    elif op in ("JCC", "JMP"):
        r = 0
        if op == "JMP" or condition(m.cc, f_in):
            eip = (next_eip + m.imm) & 0xFFFFFFFF
    else:
        raise AssertionError("operation %s %s" % (op, vars(m)))
    if op == "JMPR":
        eip = r
    if op[0] == "J" and not (m.sz == 2):
        eip &= 0xFFFF
    flags = flags & ~m.fw | f & m.fw
    if m.st:
        for i in range(1 << m.msz):
            write[(linear + i) & 0xFFFFFFFF] = r >> 8 * i & 255
    if m.push:
        s = 0xFFFFFFFF if m.a32 else 0xFFFF
        regs[4] = regs[4] & ~s | ea & s
    if m.dv:
        old = regs[m.d] if m.sz == 2 else old_a         # the other bits come through A
        assert m.sz == 2 or (m.av and m.a == m.d), "A does not hold the old register"
        shift = 8 if m.dh else 0
        regs[m.d] = old & ~(mask << shift) & 0xFFFFFFFF | r << shift
    return regs, flags, write, eip, undef


def run_x87(m, st, load, store):
    """Executes an x87 MacroOp on a list of eight values from ST(0) on (None: empty). Returns condition bits or None."""
    name, code = X87[m.fop], None
    a = st[m.fa] if m.fav else None
    b = st[m.fb] if m.fbv else None
    if m.ld:
        v = load()
        a, b = (v, b) if m.ma else (a, v)
    r = None
    if name == "F_XCH":
        st[m.fa], st[m.fb] = st[m.fb], st[m.fa]
    elif name in ("F_COM", "F_UCOM", "F_TST"):
        y = 0.0 if name == "F_TST" else b
        code = 0x4000 if a == y else 0x0100 if a < y else 0
        assert m.fsw
    elif name in ("F_FREE", "F_NOP", "F_INC", "F_DEC"):
        pass
    elif name == "F_CONST":
        r = [1.0, math.log2(10), math.log2(math.e), math.pi, math.log10(2), math.log(2), 0.0][m.imm]
    else:
        r = {"F_ADD": lambda: a + b, "F_SUB": lambda: a - b, "F_MUL": lambda: a * b, "F_DIV": lambda: a / b,
             "F_ABS": lambda: abs(b), "F_CHS": lambda: -b, "F_LD": lambda: b, "F_ILD": lambda: b, "F_MOV": lambda: b, "F_ST": lambda: b,
             "F_IST": lambda: float(round(b)), "F_SQRT": lambda: math.sqrt(b), "F_PREM": lambda: math.fmod(a, b),
             "F_PREM1": lambda: math.remainder(a, b)}[name]()
    if m.st:
        store(r)
    if name == "F_FREE":
        st[m.fd] = None
    if name == "F_INC":
        st.append(st.pop(0))
    if name == "F_DEC":
        st.insert(0, st.pop())
    if m.fpush:
        st.insert(0, st.pop())
    if m.fdv and name != "F_XCH":
        st[m.fd] = r
    for _ in range(m.fpop):
        st[0] = None
        st.append(st.pop(0))
    return code
