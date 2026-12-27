#!/usr/bin/env python3
"""Assemble the PDP-11/20 (KA11) Am29xx microcode control store.

The assembler is the single source of truth for the control-word layout. It
writes three files next to the output path:

    pdp11_uc.sv     the control-word struct, the control-store ROM and the
                    instruction mapping PROMs
    pdp11_defs.svh  localparams for every enumerated field value
    pdp11_uc.lst    a listing

Usage:
    python3 scripts/ucasm.py src/microcode/pdp11_uc.uc src/microcode/pdp11_uc.sv

Input format:
    ; comment
    @org 0x100                place the next words at this microaddress
    @op 0o0050 CLR            instruction bits 15-6 = 0050 dispatch to CLR
    @op 0o0100-0o0177 MOV     a range (the OP map has 1024 entries)
    @sub 0o000-0o007 X        the SUB map: instructions 000000-000077 and
                              000200-000277, written as bits 7-0
    @srcmode 3 SM3            the SRC map: source mode (bits 11-9)
    @dstmode 3 DM3            the DST map: destination mode (bits 5-3)
    @macro NAME a b           define a macro with parameters $a $b ...
    @endm
    %NAME x y                 expand a macro (one or more words)
    LABEL: field=value, flag, ...

Numbers are decimal, 0o octal, 0x hex or 0b binary.
"""
from __future__ import annotations

import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

# ---------------------------------------------------------------------------
# Field layout: (name, width). Order is the packed-struct order, MSB first.
# ---------------------------------------------------------------------------
FIELDS = [
    ("next", 10),
    ("seq", 4),
    ("cc", 6),
    ("cc_inv", 1),
    ("disp", 3),
    ("dest", 3),
    ("fn", 3),
    ("src", 3),
    ("csrc", 2),
    ("asel", 2),
    ("a", 4),
    ("bsel", 2),
    ("b", 4),
    ("cn", 3),
    ("d", 4),
    ("fill", 3),
    ("bm", 2),
    ("ma", 1),
    ("mem", 2),
    ("ccop", 5),
    ("ccw", 1),
    ("ir_load", 1),
    ("misc", 5),
    ("shcap", 1),
    ("trace", 1),
    ("cnt", 1),
    ("space", 2),
    ("imm", 16),
]

WIDTH = sum(width for _, width in FIELDS)
STORE = 1024

SEQ = {
    "JZ": 0, "CJS": 1, "JMAP": 2, "CJP": 3,
    "PUSH": 4, "JSRP": 5, "CJV": 6, "JRP": 7,
    "RFCT": 8, "RPCT": 9, "CRTN": 10, "CJPP": 11,
    "LDCT": 12, "LOOP": 13, "CONT": 14, "TWB": 15,
}

# Microcode branch conditions.
CC = {
    "FALSE": 0, "TRUE": 1, "SERVICE": 2, "SRCREG": 3, "DSTREG": 4, "SDSD": 5,
    "BRANCH": 6, "DMODE2": 7, "DREG6": 8, "RUN": 9, "START": 10, "INIT": 11,
    "BYTE": 12, "Y_ZERO": 13, "HALTREQ": 14, "TRAPPEND": 15, "DREG7": 16,
    "KERNEL": 17, "MMU": 18, "RED": 19,
    "CARRY": 20, "YNEG": 21, "EIS": 22, "FIS": 23, "IR4": 24, "IR3": 25,
}

FN = {"ADD": 0, "SUBR": 1, "SUBS": 2, "OR": 3, "AND": 4, "NOTRS": 5, "XOR": 6, "XNOR": 7}
SRC = {"AQ": 0, "AB": 1, "ZQ": 2, "ZB": 3, "ZA": 4, "DA": 5, "DQ": 6, "DZ": 7}
# Slice registers: R0-R7 are the PDP-11 general registers (R6 = SP,
# R7 = PC); the rest are microcode temporaries.
REG = {**{f"R{i}": i for i in range(8)}, "SP": 6, "PC": 7,
       "SRC": 8, "DST": 9, "T0": 10, "T1": 11, "T2": 12, "T3": 13, "T4": 14, "T5": 15}
DEST = {"QREG": 0, "NOP": 1, "RAMA": 2, "RAMF": 3, "RAMQD": 4, "RAMD": 5,
        "RAMQU": 6, "RAMU": 7}
# A/B address select: the microword field, or a register field of the IR.
RSEL = {"UC": 0, "IRS": 1, "IRD": 2, "IRS1": 3}
# Conditional ALU source (EIS steps): AB when the bit is 1, ZB when 0 (the
# bit drives the Am2901 source field, as in AMD's multiply and divide).
CSRC = {"NONE": 0, "Q0": 1, "QB": 2}

# D-bus sources.
D = {
    "ZERO": 0, "IMM": 1, "MEM": 2, "MEMX": 3, "PSW": 4, "STEP": 5, "VEC": 6,
    "IRBR": 7, "YSXB": 8, "YSWAB": 9, "MAR": 10, "START": 11, "YLO": 12,
    "IRX": 13, "NSXT": 14, "YSXW": 15,
}
CN = {"ZERO": 0, "ONE": 1, "C": 2, "NOTC": 3, "QB": 4, "CY": 5, "NSTK": 6}
# Shift fill: for a down shift it enters the top of the active byte or
# word, for an up shift bit 0.
FILL = {"ZERO": 0, "C": 1, "SIGN": 2, "ONE": 3, "NXV": 4, "QB": 5, "SHC": 6}
# Byte mode for flags, shifts, memory data and the autoincrement step.
BM = {"WORD": 0, "IR": 1, "BYTE": 2}
MEM = {"NONE": 0, "WRX": 1, "WRW": 2}
# Condition-code computation (into the pending codes; ccw commits them).
CCOP = {
    "NONE": 0, "NZ0": 1, "NZ00": 2, "NZ01": 3, "ADD": 4, "SUB": 5, "NZV": 6,
    "SHIFT": 7, "SWAB": 8, "SCC": 9, "PSW": 10, "TRAPPSW": 11, "RTI": 12,
    "SXT": 13, "ZAND": 14, "MULC": 15, "ASH": 16, "ASHC": 17, "NV1": 18, "IMM": 19,
}
MISC = {
    "NONE": 0, "TBIT": 1, "TRAPIR": 2, "ILL": 3, "PRV": 4, "TRAPACK": 5,
    "INTACK": 6, "YELS": 7, "YELD": 8, "YEL": 9, "YELTRAP": 10, "HALT": 11,
    "RESET": 12, "STARTED": 13, "INITDONE": 14, "CLRHALT": 15, "RTIT": 16,
    "SETQB": 17, "VACC": 18, "VCLR": 19, "SETCY": 20, "STKY": 21, "FPE": 22,
}
# Address space of the word's memory reference and of R6 (KT11-D): the
# current mode, the previous mode (MFPI/MTPI), or kernel (trap vectors).
SPACE = {"CUR": 0, "PREV": 1, "KERN": 2}
DISP = {"UC": 0, "OP": 1, "SUB": 2, "SRC": 3, "DST": 4, "CNT": 5}

ENUMS = {
    "seq": SEQ, "cc": CC, "fn": FN, "src": SRC, "a": REG, "b": REG, "dest": DEST,
    "asel": RSEL, "bsel": RSEL, "d": D, "cn": CN, "fill": FILL, "bm": BM,
    "mem": MEM, "ccop": CCOP, "misc": MISC, "disp": DISP, "space": SPACE, "csrc": CSRC,
}
# Prefixes for the generated localparams.
PREFIX = {
    "seq": "SEQ", "cc": "CC", "fn": "FN", "src": "SRC", "a": "REG", "dest": "DEST",
    "asel": "RS", "d": "D", "cn": "CN", "fill": "FILL", "bm": "BM", "mem": "MEM",
    "ccop": "CCOP", "misc": "MISC", "disp": "DISP", "space": "SPACE", "csrc": "CSRC",
}


@dataclass
class Word:
    address: int
    label: str
    text: str
    values: dict[str, int] = field(default_factory=dict)

    def bits(self) -> int:
        out = 0
        for name, width in FIELDS:
            value = self.values.get(name, 0)
            if value < 0 or value >= (1 << width):
                raise ValueError(
                    f"address 0x{self.address:03x}: field {name}={value} "
                    f"does not fit {width} bits ({self.text!r})")
            out = (out << width) | value
        return out


def parse_number(text: str) -> int:
    text = text.strip().lower()
    neg = text.startswith("-")
    if neg:
        text = text[1:]
    if text.startswith("0o"):
        value = int(text, 8)
    elif text.startswith("0x"):
        value = int(text, 16)
    elif text.startswith("0b"):
        value = int(text, 2)
    else:
        value = int(text, 10)
    return -value if neg else value


def split_tokens(line: str) -> list[str]:
    line = line.split(";", 1)[0].strip()
    if not line:
        return []
    return [tok.strip() for tok in re.split(r"[,\s]+", line) if tok.strip()]


def expand_macros(source: str) -> list[tuple[int, str]]:
    """Return (source line number, text) after macro expansion."""
    macros: dict[str, tuple[list[str], list[str]]] = {}
    out: list[tuple[int, str]] = []
    lines = source.splitlines()
    i = 0
    counter = 0
    while i < len(lines):
        line = lines[i].split(";", 1)[0].rstrip()
        stripped = line.strip()
        if stripped.startswith("@macro"):
            parts = stripped.split()
            name, params = parts[1], parts[2:]
            body = []
            i += 1
            while not lines[i].strip().startswith("@endm"):
                body.append(lines[i].split(";", 1)[0].rstrip())
                i += 1
            macros[name] = (params, body)
            i += 1
            continue
        match = re.match(r"^(\s*(?:[A-Za-z_][\w.]*:)?\s*)%(\w+)\s*(.*)$", line)
        if match:
            prefix, name, rest = match.groups()
            if name not in macros:
                raise ValueError(f"line {i + 1}: unknown macro {name}")
            params, body = macros[name]
            args = [a for a in re.split(r"[\s,]+", rest.strip()) if a]
            if len(args) != len(params):
                raise ValueError(f"line {i + 1}: macro {name} takes {len(params)} arguments")
            counter += 1
            first = True
            for bline in body:
                text = bline
                for p, a in zip(params, args):
                    text = text.replace(f"${p}", a)
                text = text.replace("$@", f"M{counter}")
                if first and prefix.strip():
                    text = prefix.strip() + " " + text.strip()
                    first = False
                elif text.strip():
                    first = False
                out.append((i + 1, text))
            i += 1
            continue
        out.append((i + 1, line))
        i += 1
    return out


def assemble(source: str):
    address = 0
    labels: dict[str, int] = {}
    words: list[Word] = []
    maps: list = []
    pending: list[str] = []

    def flush(at: int) -> None:
        for name in pending:
            if name in labels:
                raise ValueError(f"duplicate label {name}")
            labels[name] = at
        pending.clear()

    for lineno, raw in expand_macros(source):
        line = raw.strip()
        if not line:
            continue
        if line.startswith("@"):
            directive, _, rest = line.partition(" ")
            if directive == "@org":
                flush(address)
                address = parse_number(rest)
            elif directive in ("@op", "@sub", "@srcmode", "@dstmode"):
                ops, target = rest.split()
                lo, _, hi = ops.partition("-")
                maps.append((directive[1:], parse_number(lo), parse_number(hi or lo),
                             target, lineno))
            else:
                raise ValueError(f"line {lineno}: unknown directive {directive}")
            continue
        label = ""
        head = line.split("=", 1)[0]
        if ":" in head:
            label, _, line = line.partition(":")
            label = label.strip()
            line = line.strip()
        if label:
            pending.append(label)
        if line:
            flush(address)
            words.append(Word(address, label, line))
            address += 1
    flush(address)
    if address > STORE:
        raise ValueError(f"microcode too large: {address}")
    seen = {}
    for word in words:
        if word.address in seen:
            raise ValueError(f"address 0x{word.address:03x} used twice "
                             f"({seen[word.address]!r} and {word.text!r})")
        seen[word.address] = word.text

    for word in words:
        values: dict[str, int] = {}
        for token in split_tokens(word.text):
            key, _, value = token.partition("=")
            key = key.strip().lower()
            value = value.strip() or "1"
            # Shorthands: ret, goto=L, call=L, callmap=SRC|DST.
            if key == "ret":
                values["seq"], values["cc"] = SEQ["CRTN"], CC["TRUE"]
                continue
            if key in ("goto", "call"):
                values["seq"] = SEQ["CJP"] if key == "goto" else SEQ["CJS"]
                values["cc"] = CC["TRUE"]
                key = "next"
            if key == "callmap":
                values["seq"], values["cc"] = SEQ["CJS"], CC["TRUE"]
                values["disp"] = DISP[value.upper()]
                continue
            if key == "next":
                if value[0].isdigit():
                    values["next"] = parse_number(value)
                elif value in labels:
                    values["next"] = labels[value]
                else:
                    raise ValueError(f"0x{word.address:03x}: unknown label {value}")
            elif key in ENUMS:
                table = ENUMS[key]
                if value.upper() not in table:
                    raise ValueError(f"0x{word.address:03x}: {key}={value} unknown")
                values[key] = table[value.upper()]
            elif key == "imm":
                values["imm"] = parse_number(value) & 0o177777
            elif key in dict(FIELDS):
                values[key] = parse_number(value)
            elif key == "nop":
                pass
            else:
                raise ValueError(f"0x{word.address:03x}: unknown token {token!r}")
        values.setdefault("seq", SEQ["CONT"])
        values.setdefault("dest", DEST["NOP"])
        values.setdefault("src", SRC["DZ"])
        values.setdefault("cc", CC["FALSE"] if values["seq"] != SEQ["JMAP"] else CC["FALSE"])
        word.values = values

    maps_out = {}
    sizes = {"op": 1024, "sub": 128, "srcmode": 8, "dstmode": 8}
    for kind, size in sizes.items():
        table = [None] * size
        for k, lo, hi, target, lineno in maps:
            if k != kind:
                continue
            if target not in labels:
                raise ValueError(f"line {lineno}: unknown map target {target}")
            for v in range(lo, hi + 1):
                idx = v
                if kind == "sub":
                    if not (0 <= v <= 0o77 or 0o200 <= v <= 0o277):
                        raise ValueError(f"line {lineno}: @sub {v:o} out of range")
                    idx = ((v >> 7) << 6) | (v & 0o77)
                table[idx] = labels[target]
        if "ILLOP" in labels:
            table = [m if m is not None else labels["ILLOP"] for m in table]
        missing = [f"{i:o}" for i, m in enumerate(table) if m is None]
        if missing:
            raise ValueError(f"unmapped {kind} entries: {' '.join(missing[:20])}")
        maps_out[kind] = table
    return words, labels, maps_out


def emit_sv(words, maps) -> str:
    layout = "\n".join(f"    logic [{w - 1}:0] {n};" for n, w in FIELDS)
    nib = (WIDTH + 3) // 4
    default = Word(0, "", "", {"seq": SEQ["CONT"], "dest": DEST["NOP"], "src": SRC["DZ"]}).bits()
    lines = [
        "`timescale 1ns/1ps",
        "// Generated by scripts/ucasm.py from pdp11_uc.uc. Do not edit by hand.",
        f"// Control word: {WIDTH} bits.",
        "`ifndef PDP11_UC_SV",
        "`define PDP11_UC_SV",
        "",
        "package pdp11_uc_pkg;",
        "  typedef struct packed {",
        layout,
        "  } pdp11_uc_t;",
        "endpackage",
        "",
        "module pdp11_uc (",
        "  input  logic [9:0] addr_i,",
        "  output pdp11_uc_pkg::pdp11_uc_t word_o",
        ");",
        "  logic [" + str(WIDTH - 1) + ":0] w;",
        "  assign word_o = w;",
        "  always_comb begin",
        f"    w = {WIDTH}'h{default:0{nib}x};",
        "    case (addr_i)",
    ]
    for word in sorted(words, key=lambda w: w.address):
        comment = (word.label + " " if word.label else "") + word.text
        lines.append(f"      10'h{word.address:03x}: w = {WIDTH}'h{word.bits():0{nib}x};  // {comment[:90]}")
    lines += [
        "      default: ;",
        "    endcase",
        "  end",
        "endmodule",
        "",
    ]
    docs = {
        "op": ("pdp11_opmap", 10, "instruction bits 15-6"),
        "sub": ("pdp11_submap", 7, "instruction bit 7 and bits 5-0 (000000-000077, 000200-000277)"),
        "srcmode": ("pdp11_srcmap", 3, "source mode, instruction bits 11-9"),
        "dstmode": ("pdp11_dstmap", 3, "destination mode, instruction bits 5-3"),
    }
    for kind, (name, bits, what) in docs.items():
        lines += [
            f"// Mapping PROM: {what} to a microaddress.",
            f"module {name} (",
            f"  input  logic [{bits - 1}:0] i_i,",
            "  output logic [9:0] addr_o",
            ");",
            "  always_comb begin",
            "    case (i_i)",
        ]
        for idx, target in enumerate(maps[kind]):
            lines.append(f"      {bits}'o{idx:o}: addr_o = 10'h{target:03x};")
        lines += [
            "      default: addr_o = 10'h000;",
            "    endcase",
            "  end",
            "endmodule",
            "",
        ]
    lines += ["`endif", ""]
    return "\n".join(lines)


def emit_defs() -> str:
    widths = dict(FIELDS)
    lines = [
        "// Generated by scripts/ucasm.py. Do not edit by hand.",
        "// Enumerated control-field values; included inside module bodies.",
    ]
    done = set()
    for key, table in ENUMS.items():
        prefix = PREFIX.get(key)
        if prefix is None or prefix in done:
            continue
        done.add(prefix)
        width = widths[key]
        for name, value in table.items():
            lines.append(f"  localparam logic [{width - 1}:0] {prefix}_{name} = {width}'d{value};")
    return "\n".join(lines) + "\n"


def emit_listing(words, labels) -> str:
    nib = (WIDTH + 3) // 4
    out = [f"{w.address:03x}  {w.bits():0{nib}x}  {w.label:<14} {w.text}"
           for w in sorted(words, key=lambda w: w.address)]
    return "\n".join(out) + "\n"


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__)
        return 2
    source = Path(argv[1]).read_text(encoding="utf-8")
    try:
        words, labels, maps = assemble(source)
    except ValueError as exc:
        print(f"ucasm: {exc}", file=sys.stderr)
        return 1
    out = Path(argv[2])
    out.write_text(emit_sv(words, maps), encoding="utf-8", newline="\n")
    (out.parent / "pdp11_defs.svh").write_text(emit_defs(), encoding="utf-8", newline="\n")
    out.with_suffix(".lst").write_text(emit_listing(words, labels), encoding="utf-8", newline="\n")
    print(f"assembled {len(words)} microinstructions, {len(labels)} labels, "
          f"{WIDTH} bits/word -> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
