#!/usr/bin/env python3
"""A small two-pass PDP-11 assembler (a MACRO-11 subset) for the 11/20,
with the 11/40's SOB, SXT, XOR, MARK, RTT, MFPI/MTPI and MFPD/MTPD, and
the EIS (MUL, DIV, ASH, ASHC).

Syntax
  label:  OPCODE operands        ; comment
  name = expression              symbol definition
  . = expression                 set the location counter
  .word e, e ...   .byte e, e ...   .blkw n   .blkb n   .even
  .ascii /text/    .asciz /text/
  .end [start]                   start address (default: the first word)

Numbers are octal; a trailing dot makes them decimal (10.). 'c is a
character constant. Expressions use + - * / & ! (or) with left-to-right
evaluation, . is the location counter. Registers: R0-R7, SP, PC, %n.

Operands (MACRO-11): Rn  (Rn)  (Rn)+  -(Rn)  X(Rn)  @Rn  @(Rn)+  @-(Rn)
@X(Rn)  #e  @#e  e (PC relative)  @e (PC relative deferred).

Output: an image of "addr word" octal pairs (byte address, word) plus
"start ADDR", and optionally a listing.

Usage: python3 pdp11asm.py SRC.s OUT.img [OUT.lst]
"""
import re
import sys

DOUBLE = {"MOV": 0o010000, "CMP": 0o020000, "BIT": 0o030000, "BIC": 0o040000,
          "BIS": 0o050000, "ADD": 0o060000, "MOVB": 0o110000, "CMPB": 0o120000,
          "BITB": 0o130000, "BICB": 0o140000, "BISB": 0o150000, "SUB": 0o160000}
SINGLE = {"CLR": 0o005000, "COM": 0o005100, "INC": 0o005200, "DEC": 0o005300,
          "NEG": 0o005400, "ADC": 0o005500, "SBC": 0o005600, "TST": 0o005700,
          "ROR": 0o006000, "ROL": 0o006100, "ASR": 0o006200, "ASL": 0o006300,
          "JMP": 0o000100, "SWAB": 0o000300,
          # KT11-D (11/40): move from/to previous space
          "MFPI": 0o006500, "MTPI": 0o006600, "MFPD": 0o106500, "MTPD": 0o106600,
          # 11/40
          "SXT": 0o006700}
for _k, _v in list(SINGLE.items()):
    if _v in (0o006500, 0o006600, 0o006700):
        continue
    if _v & 0o177000 == 0o005000 or _v & 0o177000 == 0o006000:
        SINGLE[_k + "B"] = _v | 0o100000
BRANCH = {"BR": 0o000400, "BNE": 0o001000, "BEQ": 0o001400, "BGE": 0o002000,
          "BLT": 0o002400, "BGT": 0o003000, "BLE": 0o003400, "BPL": 0o100000,
          "BMI": 0o100400, "BHI": 0o101000, "BLOS": 0o101400, "BVC": 0o102000,
          "BVS": 0o102400, "BCC": 0o103000, "BCS": 0o103400, "BHIS": 0o103000,
          "BLO": 0o103400}
NOOPND = {"HALT": 0o000000, "WAIT": 0o000001, "RTI": 0o000002, "BPT": 0o000003,
          "IOT": 0o000004, "RESET": 0o000005, "RTT": 0o000006, "NOP": 0o000240, "CLC": 0o000241,
          "CLV": 0o000242, "CLZ": 0o000244, "CLN": 0o000250, "CCC": 0o000257,
          "SEC": 0o000261, "SEV": 0o000262, "SEZ": 0o000264, "SEN": 0o000270,
          "SCC": 0o000277}
TRAPS = {"EMT": 0o104000, "TRAP": 0o104400}
REGS = {f"R{i}": i for i in range(8)}
REGS.update({"SP": 6, "PC": 7})


class AsmError(Exception):
    pass


class Assembler:
    def __init__(self):
        self.sym = {}
        self.words = {}
        self.listing = []
        self.start = None
        self.first = None

    # ---------------------------------------------------------- expressions
    def value(self, tok, final):
        tok = tok.strip()
        if tok == ".":
            return self.loc
        if re.fullmatch(r"[0-9]+\$", tok):
            tok = f"{tok}@{self.block}"
        if tok.startswith("'") and len(tok) >= 2:
            return ord(tok[1])
        if re.fullmatch(r"[0-9]+\.", tok):
            return int(tok[:-1])
        if re.fullmatch(r"[0-7]+", tok):
            return int(tok, 8)
        if re.fullmatch(r"[0-9]+", tok):
            raise AsmError(f"digit 8/9 in octal number {tok}")
        key = tok.upper()
        if key in self.sym:
            return self.sym[key]
        if final:
            raise AsmError(f"undefined symbol {tok}")
        return 0

    def expr(self, text, final):
        text = text.strip()
        if not text:
            raise AsmError("missing expression")
        toks = re.findall(r"'.|[0-9]+\$|[A-Za-z_$.][A-Za-z0-9_$.]*|[0-9]+\.?|[-+*/&!()]", text)
        pos = 0

        def term():
            nonlocal pos
            t = toks[pos]
            pos += 1
            if t == "-":
                return -term()
            if t == "+":
                return term()
            if t == "(":
                v = run()
                pos += 1
                return v
            return self.value(t, final)

        def run():
            nonlocal pos
            v = term()
            while pos < len(toks) and toks[pos] != ")":
                op = toks[pos]
                pos += 1
                r = term()
                if op == "+": v += r
                elif op == "-": v -= r
                elif op == "*": v *= r
                elif op == "/": v = int(v / r) if r else 0
                elif op == "&": v &= r
                elif op == "!": v |= r
            return v
        return run() & 0o177777

    # ---------------------------------------------------------- operands
    def reg(self, t):
        t = t.strip().upper()
        if t in REGS:
            return REGS[t]
        if t.startswith("%"):
            return int(t[1:], 8) & 7
        return None

    def operand(self, text, final, after):
        """Return (6-bit mode/reg, extra word or None). after = address of the
        extra word, for PC-relative operands."""
        t = text.strip()
        defer = 0
        if t.startswith("@"):
            defer = 1
            t = t[1:].strip()
        r = self.reg(t)
        if r is not None:
            return (0o10 if defer else 0) | r, None
        m = re.fullmatch(r"\((\s*[%\w]+\s*)\)\+", t)
        if m:
            return (0o30 if defer else 0o20) | self.reg(m.group(1)), None
        m = re.fullmatch(r"-\((\s*[%\w]+\s*)\)", t)
        if m:
            return (0o50 if defer else 0o40) | self.reg(m.group(1)), None
        m = re.fullmatch(r"\((\s*[%\w]+\s*)\)", t)
        if m and self.reg(m.group(1)) is not None:
            if defer:
                return 0o70 | self.reg(m.group(1)), 0
            return 0o10 | self.reg(m.group(1)), None
        if t.startswith("#"):
            return (0o37 if defer else 0o27), self.expr(t[1:], final)
        m = re.fullmatch(r"(.*)\((\s*[%\w]+\s*)\)", t)
        if m and self.reg(m.group(2)) is not None:
            return (0o70 if defer else 0o60) | self.reg(m.group(2)), self.expr(m.group(1), final)
        v = self.expr(t, final)
        return (0o77 if defer else 0o67), (v - (after + 2)) & 0o177777

    @staticmethod
    def split_operands(text):
        out, depth, cur = [], 0, ""
        for ch in text:
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            if ch == "," and depth == 0:
                out.append(cur)
                cur = ""
            else:
                cur += ch
        if cur.strip():
            out.append(cur)
        return [o.strip() for o in out]

    # ---------------------------------------------------------- output
    def emit_word(self, w):
        if self.loc & 1:
            raise AsmError("word at odd address")
        if self.first is None:
            self.first = self.loc
        if self.loc in self.words:
            raise AsmError(f"address {self.loc:o} assembled twice")
        self.words[self.loc] = w & 0o177777
        self.loc += 2

    def emit_byte(self, b):
        a = self.loc & ~1
        w = self.words.get(a, 0)
        if self.loc & 1:
            w = (w & 0o377) | ((b & 0o377) << 8)
        else:
            w = (w & 0o177400) | (b & 0o377)
        self.words[a] = w
        self.loc += 1

    # ---------------------------------------------------------- statements
    def statement(self, line, final):
        code = line.split(";", 1)[0].rstrip()
        while True:
            m = re.match(r"\s*([0-9]+\$|[A-Za-z_$.][A-Za-z0-9_$.]*)\s*:(?!=)", code)
            if not m:
                break
            name = m.group(1).upper()
            if name[0].isdigit():
                name = f"{name}@{self.block}"      # local label, scoped by the last label
            else:
                self.block += 1
            if not final and name in self.sym and self.sym[name] != self.loc:
                raise AsmError(f"label {name} redefined")
            self.sym[name] = self.loc
            code = code[m.end():]
        if not code.strip():
            return
        m = re.match(r"\s*([A-Za-z_$.][A-Za-z0-9_$.]*|\.)\s*=\s*(.*)$", code)
        if m:
            v = self.expr(m.group(2), final)
            if m.group(1) == ".":
                self.loc = v
            else:
                self.sym[m.group(1).upper()] = v
            return
        m = re.match(r"\s*(\S+)\s*(.*)$", code)
        op, rest = m.group(1).upper(), m.group(2).strip()
        if op == ".WORD":
            for e in self.split_operands(rest):
                self.emit_word(self.expr(e, final))
        elif op == ".BYTE":
            for e in self.split_operands(rest):
                self.emit_byte(self.expr(e, final))
        elif op in (".ASCII", ".ASCIZ"):
            d = rest[0]
            text = rest[1:rest.index(d, 1)]
            for ch in text:
                self.emit_byte(ord(ch))
            if op == ".ASCIZ":
                self.emit_byte(0)
        elif op == ".BLKW":
            self.loc += 2 * self.expr(rest, final)
        elif op == ".BLKB":
            self.loc += self.expr(rest, final)
        elif op == ".EVEN":
            self.loc += self.loc & 1
        elif op == ".END":
            if rest:
                self.start = self.expr(rest, final)
        elif op in DOUBLE:
            ops = self.split_operands(rest)
            if len(ops) != 2:
                raise AsmError(f"{op} needs two operands")
            base = self.loc
            s, sx = self.operand(ops[0], final, base + 2)
            d, dx = self.operand(ops[1], final, base + (4 if sx is not None else 2))
            self.emit_word(DOUBLE[op] | (s << 6) | d)
            if sx is not None:
                self.emit_word(sx)
            if dx is not None:
                self.emit_word(dx)
        elif op in SINGLE:
            d, dx = self.operand(rest, final, self.loc + 2)
            self.emit_word(SINGLE[op] | d)
            if dx is not None:
                self.emit_word(dx)
        elif op == "JSR":
            ops = self.split_operands(rest)
            r = self.reg(ops[0])
            d, dx = self.operand(ops[1], final, self.loc + 2)
            self.emit_word(0o004000 | (r << 6) | d)
            if dx is not None:
                self.emit_word(dx)
        elif op == "XOR":
            ops = self.split_operands(rest)
            r = self.reg(ops[0])
            d, dx = self.operand(ops[1], final, self.loc + 2)
            self.emit_word(0o074000 | (r << 6) | d)
            if dx is not None:
                self.emit_word(dx)
        elif op in ("MUL", "DIV", "ASH", "ASHC"):
            # EIS (KE11-E): src,R; the source operand in the low six bits.
            ops = self.split_operands(rest)
            r = self.reg(ops[1])
            d, dx = self.operand(ops[0], final, self.loc + 2)
            base = {"MUL": 0o070000, "DIV": 0o071000, "ASH": 0o072000, "ASHC": 0o073000}[op]
            self.emit_word(base | (r << 6) | d)
            if dx is not None:
                self.emit_word(dx)
        elif op in ("FADD", "FSUB", "FMUL", "FDIV"):
            # FIS (KE11-F): R only.
            r = self.reg(rest.strip())
            self.emit_word(0o075000 | (("FADD", "FSUB", "FMUL", "FDIV").index(op) << 3) | r)
        elif op == "SOB":
            ops = self.split_operands(rest)
            r = self.reg(ops[0])
            off = (self.loc + 2 - self.expr(ops[1], final)) & 0o177777
            if final and (off & 1 or off > 0o176):
                raise AsmError(f"SOB out of range: {rest}")
            self.emit_word(0o077000 | (r << 6) | ((off >> 1) & 0o77))
        elif op == "MARK":
            n = self.expr(rest, final)
            if final and not 0 <= n <= 0o77:
                raise AsmError(f"MARK out of range: {rest}")
            self.emit_word(0o006400 | (n & 0o77))
        elif op == "RTS":
            self.emit_word(0o000200 | self.reg(rest))
        elif op in BRANCH:
            target = self.expr(rest, final)
            off = (target - (self.loc + 2))
            if off >= 0o100000:
                off -= 0o200000
            if final and (off & 1 or not -128 <= (off >> 1) <= 127):
                raise AsmError(f"branch out of range: {rest}")
            self.emit_word(BRANCH[op] | ((off >> 1) & 0o377))
        elif op in NOOPND:
            self.emit_word(NOOPND[op])
        elif op in TRAPS:
            self.emit_word(TRAPS[op] | ((self.expr(rest, final) if rest else 0) & 0o377))
        else:
            raise AsmError(f"unknown opcode {op}")

    def assemble(self, lines):
        for final in (False, True):
            self.loc = 0
            self.block = 0
            self.words = {}
            self.first = None
            for n, line in enumerate(lines, 1):
                before = self.loc
                try:
                    self.statement(line, final)
                except AsmError as e:
                    raise AsmError(f"line {n}: {e}: {line.strip()}") from None
                except (IndexError, ValueError, TypeError) as e:
                    raise AsmError(f"line {n}: syntax ({e}): {line.strip()}") from None
                if final:
                    ws = [self.words.get(a, 0) for a in range(before & ~1, self.loc, 2)]
                    self.listing.append((before, ws, line.rstrip()))
        if self.start is None:
            self.start = self.first if self.first is not None else 0o200


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(2)
    asm = Assembler()
    try:
        asm.assemble(open(sys.argv[1]).read().splitlines())
    except AsmError as e:
        print(f"{sys.argv[1]}: {e}", file=sys.stderr)
        sys.exit(1)
    with open(sys.argv[2], "w") as f:
        for a in sorted(asm.words):
            f.write(f"{a:06o} {asm.words[a]:06o}\n")
        f.write(f"start {asm.start:o}\n")
    if len(sys.argv) > 3:
        with open(sys.argv[3], "w") as f:
            for a, ws, src in asm.listing:
                w = " ".join(f"{x:06o}" for x in ws[:3])
                f.write(f"{a:06o}  {w:<20} {src}\n")


if __name__ == "__main__":
    main()
