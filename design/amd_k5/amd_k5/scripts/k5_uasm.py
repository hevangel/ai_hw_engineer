#!/usr/bin/env python3
"""Microcode assembler of the K5: ucode/*.uc -> src/k5_urom.sv, src/k5_uentry.sv.

One line holds one ROP or sequencer operation:

    [label:] op[.size][!|^] dst, a, b [%attribute ...]      ; comment

! writes the microcode's flags, ^ the architectural flags. Sizes: b w d,
v operand size, s stack, a address, o byte or v by opcode bit 0. Memory
operands are SEG:[reg+reg+imm]{w} with w = a, s or t (S_TMP) for the address
width (32 bits without it), or M or M+imm, the memory operand of the instruction.
`.entry` lines give the opcodes that start at the next instruction.
"""
import re
import sys
from pathlib import Path

import k5_fprom

ROOT = Path(__file__).resolve().parent.parent
FIELDS = [("kind", 2), ("unit", 3), ("op", 6), ("sz", 3), ("bz", 3), ("dst", 7), ("a", 7), ("b", 7), ("bi", 1), ("isel", 4),
          ("imm", 32), ("seg", 4), ("aw", 2), ("m", 1), ("fw", 4), ("fr", 4), ("cc", 4), ("last", 1), ("flush", 1), ("ser", 1),
          ("ib", 1), ("atom", 1), ("lock", 2), ("sys", 1), ("hint", 1), ("fpi", 1), ("fpn", 1), ("fst", 3)]
WIDTH = sum(w for _, w in FIELDS)
SIZES = dict(b=0, w=1, d=2, v=3, s=4, a=5, o=6)
ISEL = dict(DISP=1, IMM=2, IMM2=3, OSB=4, DELTA=5, NOSB=6, OPB=7, NEIP=8, TGT=9)
VEC = dict(DE=0, DB=1, NMI=2, BP=3, OF=4, BR=5, UD=6, NM=7, DF=8, TS=10, NP=11, SS=12, GP=13, PF=14, MF=16, AC=17, MC=18)
CC = dict(o=0, no=1, c=2, nc=3, z=4, nz=5, be=6, a=7, s=8, ns=9, p=10, np=11, l=12, ge=13, le=14, g=15)
REGS = {n: i for i, n in enumerate("EAX ECX EDX EBX ESP EBP ESI EDI".split())}
REGS.update({f"T{i}": 8 + i for i in range(16)})
REGS.update(REG=64, RM=65, BASE=66, INDEX=67, OPR=68, AH=69)
# Floating-point pairs: low half code, the high half is one more
PAIRS = {f"FT{i}": 48 + 2 * i for i in range(8)}
PAIRS.update(STI=72, STN=74)
PAIRS.update({f"ST{i}": 80 + 2 * i for i in range(8)})
FMT = dict(b=1, f32=1, f64=2, i32=3, x80=4, i16=5, i64=6, c2c=1, c2s=2)
FST = dict(push=1, pop=2, pop2=3, finit=4, ffree=5, fincstp=6, fdecstp=7)


def numbers():
    """Enumerations and constants of the SystemVerilog packages."""
    n = {}
    for f in ("k5_pkg.sv", "k5_sys_pkg.sv"):
        text = re.sub(r"//.*", "", (ROOT / "src" / f).read_text())
        for name, value in re.findall(r"\b([A-Z]\w*)\s*=\s*((?:\d+'[hdb])?[0-9a-fA-F]+)", text):
            m = re.match(r"\d+'([hdb])(\w+)", value)
            n[name] = int(m[2], dict(h=16, d=10, b=2)[m[1]]) if m else int(value)
    return n


N = numbers()
N.update({"C_" + k: v for k, v in k5_fprom.NAMES.items()})
ALU = {k[2:].lower(): v for k, v in N.items() if k.startswith("A_") and k != "A_CMP"}
ALU0 = {"adc", "sbb", "cmc", "clc", "stc", "lahf", "sahf", "daa", "das", "aaa", "aas", "divh", "divu", "divs", "divr", "rdfl", "wrfl",
        "szp", "arpl", "bitoff"}
ALU1 = {"rol", "ror", "rcl", "rcr", "shl", "shr", "sal", "sar", "bt", "bts", "btr", "btc", "bsf", "bsr", "movsx", "sign", "bswap",
        "shxc", "shld", "shrd"}
G_CF, G_OF, G_SZ, G_U, G_ALL = 1, 2, 4, 8, 7


class Asm:
    def __init__(self):
        self.words, self.labels, self.entries, self.pending = [], {}, [], []

    def error(self, message):
        sys.exit(f"{self.where}: {message}")

    def reg(self, text):
        if text == "-":
            return 127
        if text not in REGS:
            self.error(f"register {text}")
        return REGS[text]

    def imm(self, w, text):
        text = text.lstrip("#")
        if text in ISEL:
            w["isel"] = ISEL[text]
        elif text in N:
            w["imm"] = N[text]
        else:
            w["imm"] = int(text, 0) & 0xffffffff

    def operand_b(self, w, text):
        if text.startswith("#"):
            w["bi"] = 1
            self.imm(w, text)
        else:
            w["b"] = self.reg(text)

    def special(self, w, text):
        name, _, index = text.partition("+")
        w["imm"] = N["SR_" + name]
        if index == "SX":
            w["seg"] = 15
        elif index == "SEG":
            w["seg"] = 14
        elif index:
            w["imm"] += N["S_" + index]

    def memory(self, w, text):
        """SEG:[a+b+imm]{w}, M or M+imm"""
        if re.fullmatch(r"M(\+\d+)?", text):
            w.update(imm=int(text[2:] or 0), m=1, a=REGS["BASE"], b=REGS["INDEX"], isel=ISEL["DISP"], aw=1, seg=14)
            return
        m = re.fullmatch(r"(?:(\w+):)?\[([^\]]*)\](?:\{([ast])\})?", text)
        if not m:
            self.error(f"address {text}")
        w["seg"] = 14 if m[1] in ("SEG", None) else N["S_" + m[1]]
        w["aw"] = {None: 0, "a": 1, "s": 2, "t": 3}[m[3]]
        w["a"] = 127
        for sign, part in re.findall(r"([+-]?)([^+-]+)", m[2]):
            if part in REGS:
                w["a" if w["a"] == 127 else "b"] = REGS[part]
            elif part in ISEL:
                w["isel"] = ISEL[part]
            else:
                w["imm"] = int(sign + part, 0) & 0xffffffff

    def line(self, text):
        text = text.split(";")[0].strip()
        if not text:
            return
        if text.startswith(".entry"):
            self.pending += [e.strip() for e in text[6:].split(",")]
            return
        m = re.match(r"(\w+):\s*(.*)", text)
        if m and not re.match(r"\w+:\[", text):
            if m[1] in self.labels:
                self.error(f"label {m[1]} repeated")
            self.labels[m[1]] = len(self.words)
            self.entries += [(e, m[1]) for e in self.pending]
            self.pending = []
            text = m[2]
            if not text:
                return
        if self.pending:                # code without a label of its own
            name = "op_" + re.sub(r"\W+", "_", self.pending[0])
            self.labels[name] = len(self.words)
            self.entries += [(e, name) for e in self.pending]
            self.pending = []
        text, *attributes = [t.strip() for t in text.split("%")]
        op, _, rest = text.partition(" ")
        args = [a.strip() for a in rest.split(",")] if rest.strip() else []
        w = dict.fromkeys((f for f, _ in FIELDS), 0)
        w.update(dst=127, a=127, b=127, sz=2)
        w["target"] = None
        words = [w]
        flags = ""
        while op[-1] in "!^":
            flags, op = flags + op[-1], op[:-1]
        if op == "fp":
            name, _, args[0] = args[0].partition(" ")
            args[0] = args[0].strip()
            while name[-1] in "!^":
                flags, name = flags + name[-1], name[:-1]
            size = name
        else:
            op, _, size = op.partition(".")
        self.encode(words, w, op, size, flags, args)
        for a in attributes:
            if a in FST:
                words[-1]["fst"] = FST[a]
            elif a == "al8":
                w["cc"] = 9                           # first half of an 8-byte operand, for #AC
            elif a == "flock":
                w["lock"] = 2
            elif a == "lock":
                w["lock"] = 1
            elif a == "hold":
                w["cc"] |= 1                          # keep LOCK# after this store
            elif a == "end":
                words[-1]["last"] = 1
            elif a in ("flush", "ib"):
                words[-1][a] = 1
            elif a in ("ser", "sys", "hint", "atom", "fpi", "fpn"):
                for x in words:
                    x[a] = 1
            elif a in VEC:
                w["cc"] = VEC[a]                      # vector of a table limit violation
            else:
                self.error(f"attribute {a}")
        for x in words:
            x["where"] = self.where
        self.words += words

    def encode(self, words, w, op, size, flags, args):
        if size and op not in ("chk", "fp"):
            if size not in SIZES:
                self.error(f"size {size}")
            w["sz"] = SIZES[size]
        w["bz"] = w["sz"]
        if op in ("sj", "goto", "call"):
            w["kind"] = 2 if op == "call" else 1
            if op == "sj":
                name = args[0].split()[0]
                w["op"] = N["SC_" + name.lstrip("!").upper()] | (32 if name[0] == "!" else 0)
                w["target"] = args[0].split()[1]
            else:
                w["target"] = args[0]
            return
        if op in ("ret", "osz16", "osz32", "sync", "refst", "segx", "cpl"):
            w["kind"] = 3
            w["op"] = ["ret", "osz16", "osz32", "sync", "refst", "segx"].index(op)
            if op == "segx":
                w["imm"] = 8 if args[0] == "op" else N["S_" + args[0]]
            return
        if op[0] == "j" and op[1:] in CC:
            w.update(unit=N["U_BRU"], op=N["B_UCC"], cc=CC[op[1:]], target=args[0])
            grp = {0: G_OF, 1: G_CF, 2: G_SZ, 3: G_CF | G_SZ, 4: G_SZ, 5: G_SZ}.get(w["cc"] >> 1, G_OF | G_SZ)
            w["fr"] = grp if "^" in flags else G_U
            return
        if op == "jmp":
            w.update(unit=N["U_BRU"], op=N["B_JMP"], isel=ISEL["TGT"])
        elif op == "jmpr":
            w.update(unit=N["U_BRU"], op=N["B_JMPR"], a=self.reg(args[0]))
        elif op in ("loope", "loopne"):
            w.update(unit=N["U_BRU"], op=N["B_LOOPCC"], a=self.reg(args[0]), isel=ISEL["TGT"], cc=4 + (op == "loopne"), fr=G_SZ)
        elif op == "rdsr":
            w.update(unit=N["U_BRU"], op=N["B_RDSR"], dst=self.reg(args[0]))
            self.special(w, args[1])
            if len(args) > 2:
                w["a"] = self.reg(args[2])
                w["cc"] = int(args[3])
        elif op == "wrsr":
            w.update(unit=N["U_BRU"], op=N["B_WRSR"])
            self.special(w, args[0])
            if args[1].startswith("#"):
                w["cc"] = 1                           # immediate value in the B field positions
                w["bi"] = 1
                value = int(args[1][1:], 0)
                w["imm"] |= (value & 0xffffff) << 8
                assert value < 1 << 24
            else:
                w["a"] = self.reg(args[1])
        elif op == "chk":
            kind, _, vec = size.partition(".")
            w.update(unit=N["U_BRU"], op=N["B_CHK"], imm=N["K_" + kind] | VEC[vec or "GP"] << 8)
            if args:
                w["a"] = self.reg(args[0])
            if len(args) > 1:
                w["b"] = self.reg(args[1])
        elif op == "fault":
            w.update(unit=N["U_BRU"], op=N["B_FAULT"], imm=VEC[args[0]] << 8, a=self.reg(args[1]) if len(args) > 1 else 127)
        elif op == "act":
            w.update(unit=N["U_BRU"], op=N["B_ACT"], imm=N["AC_" + args[0]], ser=1)
            if len(args) > 1:
                w["dst"] = self.reg(args[1])
            if len(args) > 2:
                w["a"] = self.reg(args[2])
            if len(args) > 3:
                w["b"] = self.reg(args[3])
        elif op in ("ld", "ldm", "lea", "in", "probe"):
            w.update(unit=N["U_LD"], op=N[dict(ld="L_LOAD", ldm="L_LOADM", lea="L_LEA", probe="L_PROBE")[op] if op != "in" else "L_IN"])
            w["cc"] = VEC["GP"]
            if op == "probe" and len(args) == 1:          # a second argument receives the effective address
                self.memory(w, args[0])
            else:
                w["dst"] = self.reg(args[0])
                if op == "in":
                    w["a"] = self.reg(args[1])
                    w["seg"] = N["S_PHYS"]
                else:
                    self.memory(w, args[1])
        elif op in ("st", "out"):
            w.update(unit=N["U_ST"], op=N["L_STORE" if op == "st" else "L_OUT"])
            if op == "st":
                self.memory(w, args[0])
                if w["b"] != 127:
                    self.error("a store has no index register")
            else:
                w.update(a=self.reg(args[0]), seg=N["S_PHYS"])
            w["b"] = self.reg(args[1])
        elif op == "std":
            w.update(unit=N["U_ST"], op=N["L_STD"], b=self.reg(args[0]), seg=14)
        elif op == "fp":
            self.fp(words, w, size, args, flags)
        elif op == "nop":
            w.update(unit=N["U_NONE"])
        elif op in ALU:
            w.update(unit=N["U_ALU0" if op in ALU0 else "U_ALU1" if op in ALU1 else "U_ALU"], op=ALU[op])
            w["dst"] = self.reg(args[0])
            unary_b = ("mov", "movzx", "movsx", "bswap", "sign")
            if op in unary_b:
                src = args[1]
                if "." in src and not src.startswith("#"):
                    src, _, s = src.partition(".")
                    w["bz"] = SIZES[s]
                self.operand_b(w, src)
            else:
                if len(args) > 1:
                    if args[1].startswith("#"):
                        self.error("the A operand is a register")
                    w["a"] = self.reg(args[1])
                if len(args) > 2:
                    self.operand_b(w, args[2])
            if op in ("rcl", "rcr", "adc", "sbb", "cmc", "lahf", "rdfl", "daa", "das", "aaa", "aas") or (op in ALU1 and flags and op not in ("movsx", "sign", "bswap", "bt")):
                w["fr"] = G_U if "!" in flags else G_ALL
            if op == "bitoff":
                w["bz"] = SIZES["v"]
            if op == "carry":
                w["fr"] = G_CF
            if "!" in flags:
                w["fw"] = G_U
            elif "^" in flags:
                w["fw"] = dict(inc=G_OF | G_SZ, dec=G_OF | G_SZ, bt=G_CF, bts=G_CF, btr=G_CF, btc=G_CF, clc=G_CF, stc=G_CF, cmc=G_CF,
                               sahf=G_CF | G_SZ, bsf=G_SZ, bsr=G_SZ, arpl=G_SZ).get(op, G_ALL)
        else:
            self.error(f"operation {op}")

    def half(self, text, high):
        """Low or high half of an FP operand; `Tm:Tn` names two dwords."""
        if text == "-":
            return 127
        if ":" in text:
            return self.reg(text.split(":")[high])
        if text in PAIRS:
            return PAIRS[text] + high
        return self.reg(text)

    def fp(self, words, w, op, args, flags):
        op, _, fmt = op.partition(".")
        fill = w
        main = dict(w)
        words.append(main)
        for i, x in enumerate(words):
            x.update(unit=N["U_FPU"], op=N["F_" + op.upper()] if i else N["F_FILL"], cc=FMT.get(fmt, 0), sz=2, bz=2)
            for name, text in zip(("dst", "a", "b"), args):
                if text.startswith("#"):
                    x["bi"] = 1
                    self.imm(x, text)
                elif i and name == "dst" and text in REGS:
                    x[name] = 127                     # a single register takes the low result only
                else:
                    x[name] = self.half(text, i)
        if "^" in flags:
            main["fw"] = G_ALL

    def pack(self, w):
        if w["target"] is not None:
            if w["target"] not in self.labels:
                sys.exit(f"{w['where']}: unknown label {w['target']}")
            w["imm"] = self.labels[w["target"]]
        value = 0
        for name, width in FIELDS:
            if w[name] >> width:
                sys.exit(f"{w['where']}: field {name} = {w[name]}")
            value = value << width | w[name]
        return value


def entry_case(spec):
    """`[0f] op [/r] [/r.rm] [mem|reg]` -> casez pattern of {tb, op, mem, reg, rm}"""
    parts = spec.split()
    tb = parts[0] == "0f"
    if tb:
        parts = parts[1:]
    op = parts[0]
    bits = f"{int(op, 16):08b}" if re.fullmatch("[0-9a-f]{2}", op) else op.replace("x", "?")
    mem, reg, rm = "?", "???", "???"
    for p in parts[1:]:
        if p in ("mem", "reg"):
            mem = "1" if p == "mem" else "0"
        else:
            r, _, m = p[1:].partition(".")
            reg = f"{int(r):03b}"
            if m and m != "x":
                rm = f"{int(m):03b}"
    return f"{int(tb)}_{bits}_{mem}_{reg}_{rm}"


def misr(sig, v):
    return ((sig << 1 | (sig >> 31 ^ sig >> 21 ^ sig >> 1 ^ sig) & 1) ^ v) & 0xffffffff


def signatures(words, asm):
    """Signatures the self-test expects of the ROM and the entry-point PLA (k5_bist)."""
    rom = 0xffffffff
    for i in range(0, len(words), 4):
        line = sum(w << WIDTH * j for j, w in enumerate(words[i:i + 4]))
        fold = 0
        while line:
            fold ^= line & 0xffffffff
            line >>= 32
        rom = misr(rom, fold)
    table = [asm.labels["ud"]] * 65536
    for spec, label in reversed(asm.entries):
        pat = entry_case(spec).replace("_", "")
        free = [15 - i for i, c in enumerate(pat) if c == "?"]
        base = int(pat.replace("?", "0"), 2)
        for k in range(1 << len(free)):
            table[base | sum((k >> j & 1) << b for j, b in enumerate(free))] = asm.labels[label]
    pla = 0xffffffff
    for v in table:
        pla = misr(pla, v)
    return rom, pla


def main():
    asm = Asm()
    for path in sorted((ROOT / "ucode").glob("*.uc")):
        for i, text in enumerate(path.read_text().split("\n"), 1):
            asm.where = f"{path.name}:{i}"
            asm.line(text)
    words = [asm.pack(w) for w in asm.words]
    n = len(words)
    out = ["// Generated by scripts/k5_uasm.py from ucode/*.uc. Do not edit.",
           "// Four consecutive words per clock, one for each ROP position.",
           "module k5_urom (", "    input  logic [11:0] addr,", f"    output logic [3:0][{WIDTH - 1}:0] w", ");",
           f"    localparam logic [{WIDTH - 1}:0] ROM [{n}] = '{{"]
    where = {v: k for k, v in reversed(list(asm.labels.items()))}
    for i, v in enumerate(words):
        out.append(f"        {WIDTH}'h{v:0{(WIDTH + 3) // 4}x}{',' if i < n - 1 else ' '}  // {i} {where.get(i, '')}".rstrip())
    out += ["    };", "    always_comb for (int i = 0; i < 4; i++)",
            f"        w[i] = addr + 12'(i) < 12'd{n} ? ROM[addr + 12'(i)] : '0;", "endmodule", ""]
    (ROOT / "src/k5_urom.sv").write_text("\n".join(out))
    out = ["// Generated by scripts/k5_uasm.py from the .entry lines of ucode/*.uc. Do not edit.", "module k5_uentry (",
           "    input  logic [15:0] key,        // {0Fh prefix, opcode, memory operand, ModR/M reg, rm}",
           "    output logic [11:0] addr", ");", "    always_comb casez (key)"]
    for spec, label in asm.entries:
        out.append(f"        16'b{entry_case(spec)}: addr = 12'd{asm.labels[label]};  // {label}")
    out += [f"        default: addr = 12'd{asm.labels['ud']};", "    endcase", "endmodule", ""]
    (ROOT / "src/k5_uentry.sv").write_text("\n".join(out))
    out = ["// Generated by scripts/k5_uasm.py. Do not edit.", "package k5_uaddr_pkg;"]
    for name in ("event", "reset", "init", "smi", "assist"):
        out.append(f"    localparam logic [11:0] UE_{name.upper()} = 12'd{asm.labels[name]};")
    rom, pla = signatures(words, asm)
    out += [f"    localparam int UROM_N = {n};", f"    localparam logic [31:0] UROM_SIG = 32'h{rom:08x}, UPLA_SIG = 32'h{pla:08x};",
            "endpackage", ""]
    (ROOT / "src/k5_uaddr_pkg.sv").write_text("\n".join(out))
    print(f"{n} microcode words, {len(asm.entries)} entry patterns, {WIDTH} bits")


if __name__ == "__main__":
    main()
