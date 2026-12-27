#!/usr/bin/env python3
"""Minimal two-pass KA10 assembler (a MACRO-10 subset) for the test programs.

Syntax:
    ; comment
    LOC 1000            set the location counter
    START GO            start address of the image (also END GO)
    TAG: MOVE 1,@X(2)   label, then OP AC,@E(X); AC, @ and (X) are optional
    CONO PI,200         I/O instructions name a device (APR PI TTY PTR PTP
                        LPT DTC DTS DP CLK or a number) in place of the AC
    HALT .              JRST 4, (also JRSTF, JEN)
    XWD L,R             data words; a bare expression is a data word too
    EXP A,B,C
    ASCIZ "text"        7-bit characters, five to a word from the left,
                        then a zero character (ASCII: no zero); \\t \\r
                        \\n \\f and \\ooo escapes, no ";" in the text
    POINT S,Y,P         byte pointer, P the position of the byte's
                        rightmost bit (omitted: 36, before bit 0)
    FLT -1.5            KA10 single-precision floating constant
    BLOCK N             reserve N words
    UUO 2 1,@E(X)       an instruction with a numeric opcode
    SYM=EXPR            define a symbol

Numbers are octal; a trailing "." makes one decimal (10. = 012). Terms
combine with + and -; "." is the location counter.

Usage: pdp10asm.py SRC IMAGE
"""
import math
import re
import sys

M36 = (1 << 36) - 1


def build_opcodes():
    op = {}

    def fam(names, base, suffixes):
        for i, n in enumerate(names):
            for j, s in enumerate(suffixes):
                op[n + s] = base + i * len(suffixes) + j

    for i, n in enumerate(["MOVE", "MOVS", "MOVN", "MOVM"]):
        for j, s in enumerate(["", "I", "M", "S"]):
            op[n + s] = 0o200 + 4 * i + j
    fam(["IMUL", "MUL", "IDIV", "DIV"], 0o220, ["", "I", "M", "B"])
    for i, n in enumerate(["ASH", "ROT", "LSH", "JFFO", "ASHC", "ROTC", "LSHC"]):
        op[n] = 0o240 + i
    for i, n in enumerate(["EXCH", "BLT", "AOBJP", "AOBJN", "JRST", "JFCL", "XCT",
                           "", "PUSHJ", "PUSH", "POP", "POPJ", "JSR", "JSP", "JSA",
                           "JRA"]):
        if n:
            op[n] = 0o250 + i
    fam(["ADD", "SUB"], 0o270, ["", "I", "M", "B"])
    conds = ["", "L", "E", "LE", "A", "GE", "N", "G"]
    for base, n in [(0o300, "CAI"), (0o310, "CAM"), (0o320, "JUMP"), (0o330, "SKIP"),
                    (0o340, "AOJ"), (0o350, "AOS"), (0o360, "SOJ"), (0o370, "SOS")]:
        for j, c in enumerate(conds):
            op[n + c] = base + j
    fam(["SETZ", "AND", "ANDCA", "SETM", "ANDCM", "SETA", "XOR", "IOR", "ANDCB", "EQV",
         "SETCA", "ORCA", "SETCM", "ORCM", "ORCB", "SETO"], 0o400, ["", "I", "M", "B"])
    op["OR"] = op["IOR"]
    op["ORI"] = op["IORI"]
    for k, mod in enumerate(["", "Z", "O", "E"]):
        for h, pair in enumerate(["HLL", "HRL"]):
            for j, s in enumerate(["", "I", "M", "S"]):
                op[pair + mod + s] = 0o500 + 0o10 * k + 4 * h + j
        for h, pair in enumerate(["HRR", "HLR"]):
            for j, s in enumerate(["", "I", "M", "S"]):
                op[pair + mod + s] = 0o540 + 0o10 * k + 4 * h + j
    for k, mod in enumerate(["N", "Z", "C", "O"]):
        for g, kind in enumerate(["R", "L", "D", "S"]):
            for j, c in enumerate(["", "E", "A", "N"]):
                op["T" + kind + mod + c] = 0o600 + 0o20 * k + 0o10 * (g // 2) + 2 * j + (g % 2)
    for i, n in enumerate(["UFA", "DFN", "FSC", "IBP", "ILDB", "LDB", "IDPB", "DPB"]):
        op[n] = 0o130 + i
    for i, n in enumerate(["FAD", "FSB", "FMP", "FDV"]):
        for j, s in enumerate(["", "L", "M", "B", "R", "RI", "RM", "RB"]):
            op[n + s] = 0o140 + 0o10 * i + j
    return op


OPS = build_opcodes()
IOS = {"BLKI": 0, "DATAI": 1, "BLKO": 2, "DATAO": 3, "CONO": 4, "CONI": 5,
       "CONSZ": 6, "CONSO": 7}
# Pseudo-instructions: (opcode, AC).
ALIAS = {"HALT": (0o254, 4), "JRSTF": (0o254, 2), "JEN": (0o254, 0o12),
         "JOV": (0o255, 0o10), "JCRY0": (0o255, 4), "JCRY1": (0o255, 2),
         "JCRY": (0o255, 6), "JFOV": (0o255, 1)}
DEVICES = {"APR": 0, "PI": 4, "PTP": 0o100, "PTR": 0o104, "TTY": 0o120, "CTY": 0o120, "LPT": 0o124, "DTC": 0o320, "DTS": 0o324, "DP": 0o250,
           "CLK": 0o70}


def flt(x):
    """KA10 single-precision encoding (normalized, truncated)."""
    if x == 0:
        return 0
    neg = x < 0
    m, e = math.frexp(abs(x))           # abs(x) = m * 2^e, 0.5 <= m < 1
    frac = int(m * (1 << 27))
    w = ((e + 128) << 27) | frac
    if not 0 <= e + 128 <= 255:
        raise ValueError(f"floating constant {x} out of range")
    return (-w) & M36 if neg else w


class Asm:
    def __init__(self):
        self.sym = dict(DEVICES)
        self.loc = 0
        self.start = None
        self.words = {}

    def value(self, text, final):
        text = text.strip()
        if not text:
            return 0
        total, sign, i = 0, 1, 0
        for tok in re.findall(r"[+-]|[^+-]+", text):
            tok = tok.strip()
            if tok == "+":
                continue
            if tok == "-":
                sign = -sign
                continue
            if tok == ".":
                v = self.loc
            elif re.fullmatch(r"\d+\.", tok):
                v = int(tok[:-1], 10)
            elif re.fullmatch(r"[0-7]+", tok):
                v = int(tok, 8)
            elif tok.upper() in self.sym:
                v = self.sym[tok.upper()]
            elif final:
                raise ValueError(f"undefined symbol {tok!r}")
            else:
                v = 0
            total += sign * v
            sign = 1
            i += 1
        return total

    def address(self, text, final):
        """@E(X) -> (I, X, E)."""
        text = text.strip()
        ind = 0
        if text.startswith("@"):
            ind, text = 1, text[1:]
        x = 0
        m = re.fullmatch(r"(.*)\(([^()]*)\)\s*", text)
        if m:
            text, x = m.group(1), self.value(m.group(2), final) & 0o17
        return ind, x, self.value(text, final) & 0o777777

    def instr(self, opc, ac, rest, final):
        ind, x, e = self.address(rest, final)
        return (opc << 27) | ((ac & 0o17) << 23) | (ind << 22) | (x << 18) | e

    def statement(self, stmt, final):
        stmt = stmt.strip()
        if not stmt:
            return []
        m = re.fullmatch(r"([A-Za-z.$%][\w.$%]*)\s*=\s*(.*)", stmt)
        if m:
            self.sym[m.group(1).upper()] = self.value(m.group(2), final)
            return []
        parts = stmt.split(None, 1)
        mnem, rest = parts[0].upper(), parts[1] if len(parts) > 1 else ""
        if mnem == "LOC":
            self.loc = self.value(rest, final)
            return []
        if mnem in ("START", "END"):
            if rest.strip():
                self.start = self.value(rest, final)
            return []
        if mnem == "BLOCK":
            self.loc += self.value(rest, final)
            return []
        if mnem == "XWD":
            l, r = rest.split(",", 1)
            return [((self.value(l, final) & 0o777777) << 18) | (self.value(r, final) & 0o777777)]
        if mnem == "EXP":
            return [self.value(t, final) & M36 for t in rest.split(",")]
        if mnem in ("ASCII", "ASCIZ"):
            m = re.fullmatch(r'\s*"(.*)"\s*', rest)
            if not m:
                raise ValueError("expected a quoted string")
            text = re.sub(r"\\([0-7]{1,3})", lambda g: chr(int(g.group(1), 8)), m.group(1))
            text = text.replace("\\t", "\t").replace("\\r", "\r").replace("\\n", "\n")
            text = text.replace("\\f", "\f")
            codes = [ord(c) & 0o177 for c in text] + ([0] if mnem == "ASCIZ" else [])
            codes += [0] * (-len(codes) % 5)
            out = []
            for i in range(0, len(codes), 5):
                w = 0
                for c in codes[i:i + 5]:
                    w = (w << 7) | c
                out.append(w << 1)
            return out
        if mnem == "FLT":
            return [flt(float(t)) for t in rest.split(",")]
        if mnem == "POINT":
            f = [t.strip() for t in rest.split(",")]
            s = self.value(f[0], final)
            ind, x, e = self.address(f[1] if len(f) > 1 else "", final)
            p = 36 if len(f) < 3 else 35 - self.value(f[2], final)
            return [((p & 0o77) << 30) | ((s & 0o77) << 24) | (ind << 22) | (x << 18) | e]
        if mnem == "UUO":
            num, rest = (rest.split(None, 1) + [""])[:2]
            opc, ac = self.value(num, final), 0
            if "," in rest:
                a, rest = rest.split(",", 1)
                ac = self.value(a, final)
            return [self.instr(opc, ac, rest, final)]
        if mnem in OPS or mnem in ALIAS:
            if mnem in ALIAS:
                opc, ac = ALIAS[mnem]
            else:
                opc, ac = OPS[mnem], 0
            if "," in rest and not rest.strip().startswith("@") and "(" not in rest.split(",")[0]:
                a, rest = rest.split(",", 1)
                ac = self.value(a, final) if a.strip() else ac
            return [self.instr(opc, ac, rest, final)]
        if mnem in IOS:
            d, rest = rest.split(",", 1) if "," in rest else (rest, "")
            dev = self.value(d, final) >> 2
            ind, x, e = self.address(rest, final)
            return [(0o7 << 33) | ((dev & 0o177) << 26) | (IOS[mnem] << 23) | (ind << 22)
                    | (x << 18) | e]
        # A data word, possibly "LH,,RH".
        if ",," in stmt:
            l, r = stmt.split(",,", 1)
            return [((self.value(l, final) & 0o777777) << 18) | (self.value(r, final) & 0o777777)]
        return [self.value(stmt, final) & M36]

    def run(self, lines, final):
        self.loc = 0
        for n, raw in enumerate(lines, 1):
            line = raw.split(";", 1)[0].rstrip()
            while True:
                m = re.match(r"\s*([A-Za-z.$%][\w.$%]*):(.*)", line)
                if not m:
                    break
                name = m.group(1).upper()
                if not final:
                    if name in self.sym and self.sym[name] != self.loc:
                        raise ValueError(f"line {n}: {name} redefined")
                self.sym[name] = self.loc
                line = m.group(2)
            try:
                for w in self.statement(line, final):
                    if final:
                        self.words[self.loc] = w & M36
                    self.loc += 1
            except Exception as exc:
                raise SystemExit(f"line {n}: {raw.strip()}: {exc}")


def main(argv):
    src, out = argv[1], argv[2]
    lines = open(src).read().splitlines()
    a = Asm()
    a.run(lines, False)
    a.run(lines, True)
    with open(out, "w") as f:
        for addr in sorted(a.words):
            f.write(f"{addr:06o} {a.words[addr]:012o}\n")
        f.write(f"start {a.start if a.start is not None else 0:o}\n")


if __name__ == "__main__":
    main(sys.argv)
