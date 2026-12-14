#!/usr/bin/env python3
"""Assemble the PDP-10 (KA10) Am29xx microcode control store.

The assembler is the single source of truth for the control-word layout. It
writes three files next to the output path:

    pdp10_uc.sv     the control-word struct, the control-store ROM and the
                    512-entry opcode mapping PROM
    pdp10_defs.svh  localparams for every enumerated field value
    pdp10_uc.lst    a listing

Usage:
    python3 scripts/ucasm.py src/microcode/pdp10_uc.uc src/microcode/pdp10_uc.sv

Input format:
    ; comment
    @org 0x100                place the next words at this microaddress
    @map 0o200 MOVE           opcode 200 dispatches to label MOVE
    @map 0o001-0o037 LUUO     a range of opcodes
    @macro NAME a b           define a macro with parameters $a $b ...
    @endm
    %NAME x y                 expand a macro (one or more words)
    LABEL:                    define a label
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
    ("next", 12),
    ("seq", 4),
    ("cc", 7),
    ("cc_inv", 1),
    ("disp", 1),
    ("dest", 3),
    ("fn", 3),
    ("src", 3),
    ("a", 4),
    ("b", 4),
    ("cn", 2),
    ("d", 5),
    ("rfill", 3),
    ("qfill", 3),
    ("ma", 3),
    ("pc", 3),
    ("fm", 2),
    ("mem_we", 1),
    ("eaop", 2),
    ("ir_load", 1),
    ("flg", 5),
    ("sc", 4),
    ("f1", 4),
    ("f3", 4),
    ("f2", 4),
    ("alux", 2),
    ("pi", 4),
    ("misc", 4),
    ("io", 3),
    ("trace", 1),
    ("cnt", 2),
    ("rmw", 2),
    ("imm", 18),
]

WIDTH = sum(width for _, width in FIELDS)

SEQ = {
    "JZ": 0, "CJS": 1, "JMAP": 2, "CJP": 3,
    "PUSH": 4, "JSRP": 5, "CJV": 6, "JRP": 7,
    "RFCT": 8, "RPCT": 9, "CRTN": 10, "CJPP": 11,
    "LDCT": 12, "LOOP": 13, "CONT": 14, "TWB": 15,
}

# Conditions. CC_IRn (48 + n) tests bit n of {opcode[8:0], ac[3:0]}:
# IR0-IR3 are the AC field, IR4-IR12 the opcode (IR4 = opcode bit 35-27=0).
CC = {
    "FALSE": 0, "TRUE": 1, "IND": 2, "IDX": 3, "PI_RQ": 4,
    "Y_ZERO": 5, "Y_NEG": 6, "Y_RZERO": 7, "Y_B18": 8, "SKIP": 9,
    "TSKIP": 10, "CY0": 11, "OVR": 12, "SC_ZERO": 13, "F1": 14, "F3": 15,
    "AC_ZERO": 16, "PI_CYCLE": 17, "PC_INH": 18, "PI_HOLD": 19, "PI_OV": 20,
    "IO_BLK": 21, "FPD": 22, "BYF5": 23, "USER": 24, "IO_TRAP": 25,
    "UUO_CYCLE": 26, "Q_LSB": 27, "Q_MSB": 28, "RLSB": 29, "RMSB": 30,
    "PI_RESTORE": 31, "JFCL": 32, "Y_B1": 33, "BP_WRAP": 34, "Y_LZERO": 35,
    "SC_GT70": 36, "Y_ISSIGN": 37, "RUN": 38, "INST_FETCH": 39, "F2": 40,
    "Y_SIGNDIFF": 41, "SC_NEG": 42, "Y_B8": 43, "Y_B9": 44, "Y_MAGZERO": 45,
    "CSKIP": 46, "IOI": 47,
    **{f"IR{n}": 48 + n for n in range(13)},
    "SC_ONE": 61,
    # Floating point (H = high word of the fraction pair, SIMH bit n of its
    # 64-bit AR is H bit n-34): y28 = bit 62, y27 = bit 61, y26 = bit 60.
    "FOVB": 64, "FNORM": 65, "FHALF": 66, "SC_B8": 67, "SC_FXU": 68,
    "SC_FXU6": 69, "Y_B7": 70, "Y_BIT8": 71, "UFA": 72, "FSC": 73,
    "RDIN": 74,
    # The RP10's data channel holds core (CHWAIT); running and not held (RUNGO).
    "CHWAIT": 75, "RUNGO": 76,
}

FN = {"ADD": 0, "SUBR": 1, "SUBS": 2, "OR": 3, "AND": 4, "NOTRS": 5, "XOR": 6, "XNOR": 7}
SRC = {"AQ": 0, "AB": 1, "ZQ": 2, "ZB": 3, "ZA": 4, "DA": 5, "DQ": 6, "DZ": 7}
# Slice registers.
REG = {"AR": 0, "BR": 1, "MB": 2, "T0": 3, "T1": 4, "T2": 5, "T3": 6,
       "T4": 7, "T5": 8, "T6": 9, "T7": 10, "T8": 11, "T9": 12, "T10": 13,
       "T11": 14, "T12": 15}
DEST = {"QREG": 0, "NOP": 1, "RAMA": 2, "RAMF": 3, "RAMQD": 4, "RAMD": 5,
        "RAMQU": 6, "RAMU": 7}

# D-bus sources.
D = {
    "ZERO": 0, "MEM": 1, "FMAC": 2, "FMAC1": 3, "FMX": 4, "IMMR": 5,
    "IMML": 6, "IMMB": 7, "PCW": 8, "PC": 9, "E": 10, "SWAP": 11, "YP": 12,
    "SC": 13, "UUOW": 14, "DEV": 15, "SW": 16, "MASK": 17, "PNEW": 18,
    "IRW": 19, "PC1": 20, "PIW": 21, "ONES": 22, "SIGNX": 23, "SIGN": 24,
    "SCEXP": 25, "SCEXPN": 26, "TEXP": 27, "EXP9": 28, "FRAC": 29, "FMSK": 30,
}

CN = {"ZERO": 0, "ONE": 1, "WRAP": 2, "CYQ": 3}
# Shift fills. For an up shift (dest RAMQU/RAMU) the RAM fill enters bit 35
# (DEC bit 35, the LSB); for a down shift it enters bit 0 (the MSB).
RFILL = {"ZERO": 0, "ONE": 1, "ROT": 2, "QX": 3, "SIGN": 4, "F1": 5, "F3": 6, "CY": 7}
QFILL = {"ZERO": 0, "ONE": 1, "ROT": 2, "RX": 3, "NOTY0": 4, "F1": 5, "Y0": 6, "NF2": 7}
MA = {"NONE": 0, "Y": 1, "PC": 2, "IMM": 3, "E": 4, "YL": 5, "PIVEC": 6, "INC": 7}
PC = {"NONE": 0, "INC": 1, "Y": 2, "E": 3, "INH": 4, "YNOINH": 5, "INCNP": 6, "ENI": 7}
FM = {"NONE": 0, "AC": 1, "AC1": 2, "ACNZ": 3}
EAOP = {"NONE": 0, "CAP": 1, "LOAD": 2, "CAPLOAD": 3}
FLG = {
    "NONE": 0, "ADD": 1, "NEG": 2, "AOS": 3, "OVR": 4, "OVRG": 5, "DCK": 6,
    "CLR_BYTI": 7, "SET_BYTI": 8, "JRST": 9, "JFCL": 10, "CLR_USER_UP": 11,
    "SET_USER": 12, "CLR_BYTI_USER": 13, "FOV": 14, "FXU": 15, "FOVG": 16,
    "FXUG": 17, "CRY1": 18, "DCKG": 19, "FDCKG": 20,
}
SCOP = {"NONE": 0, "Y": 1, "DEC": 2, "IMM": 3, "P": 4, "S": 5, "INC": 6,
        "SHC": 7, "SHCR": 8, "Y8": 9}
FOP = {"NONE": 0, "CLR": 1, "SET": 2, "TGL": 3, "YNEG": 4, "XYNEG": 5, "CY0": 6, "ASHOV": 7,
       "YB9": 8}
ALUX = {"NONE": 0, "MULQ": 1, "DIVQ": 2}
PI = {"NONE": 0, "START": 1, "HOLD_END": 2, "HOLD_OV": 3, "DISMISS": 4,
      "CLR_OVHOLD": 5, "SET_OV": 6, "RESTORE_REQ": 7, "RESTORE": 8, "REVECT": 9}
MISC = {"NONE": 0, "ISTART": 1, "UUO": 2, "SET_BYF5": 3, "CLR_BYF5": 4,
        "BPCAP": 5, "HALT": 6, "PUSHOVF": 7, "NOFETCH": 8, "FETCH": 9,
        "CLR_UUO": 10, "DISP": 11, "RDEND": 12, "ASTOP": 13}
IO = {"NONE": 0, "DATAI": 1, "DATAO": 2, "CONI": 3, "CONO": 4}
CNT = {"NONE": 0, "MEM": 1, "TICK": 2, "MEM2": 3}
# A memory read that SIMH makes with its "modify" argument set (the read of
# a read-modify-write instruction). The console address-condition switches
# class such a read as a write. IR5: only when IR5 (opcode bit 1, the
# memory and both modes of the arithmetic and boolean groups) is set.
RMW = {"NONE": 0, "ONE": 1, "IR5": 2}
DISP = {"UC": 0, "MAP": 1}

ENUMS = {
    "seq": SEQ, "cc": CC, "fn": FN, "src": SRC, "a": REG, "b": REG, "dest": DEST,
    "d": D, "cn": CN, "rfill": RFILL, "qfill": QFILL, "ma": MA, "pc": PC,
    "fm": FM, "eaop": EAOP, "flg": FLG, "sc": SCOP, "f1": FOP, "f3": FOP,
    "pi": PI, "misc": MISC, "io": IO, "cnt": CNT, "disp": DISP, "f2": FOP,
    "alux": ALUX, "rmw": RMW,
}
# Prefixes for the generated localparams.
PREFIX = {
    "seq": "SEQ", "cc": "CC", "fn": "FN", "src": "SRC", "a": "REG", "dest": "DEST",
    "d": "D", "cn": "CN", "rfill": "RF", "qfill": "QF", "ma": "MA", "pc": "PCO",
    "fm": "FMW", "eaop": "EA", "flg": "FLG", "sc": "SC", "f1": "FOP", "pi": "PIO",
    "misc": "MISC", "io": "IOF", "cnt": "CNT", "disp": "DISP", "alux": "ALUX",
    "rmw": "RMW",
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
    maps: list[tuple[int, int, str, int]] = []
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
            elif directive == "@map":
                ops, target = rest.split()
                lo, _, hi = ops.partition("-")
                maps.append((parse_number(lo), parse_number(hi or lo), target, lineno))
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
    if address > 4096:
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
                values["imm"] = parse_number(value) & 0o777777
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

    mapping = [None] * 512
    for lo, hi, target, lineno in maps:
        if target not in labels:
            raise ValueError(f"line {lineno}: unknown map target {target}")
        for op in range(lo, hi + 1):
            mapping[op] = labels[target]
    if "ILLOP" in labels:
        mapping = [m if m is not None else labels["ILLOP"] for m in mapping]
    missing = [f"{i:03o}" for i, m in enumerate(mapping) if m is None]
    if missing:
        raise ValueError(f"unmapped opcodes: {' '.join(missing[:20])}")
    return words, labels, mapping


def emit_sv(words, mapping, labels=None) -> str:
    layout = "\n".join(f"    logic [{w - 1}:0] {n};" for n, w in FIELDS)
    nib = (WIDTH + 3) // 4
    lines = [
        "`timescale 1ns/1ps",
        "// Generated by scripts/ucasm.py from pdp10_uc.uc. Do not edit by hand.",
        f"// Control word: {WIDTH} bits.",
        "`ifndef PDP10_UC_SV",
        "`define PDP10_UC_SV",
        "",
        "package pdp10_uc_pkg;",
        "  typedef struct packed {",
        layout,
        "  } pdp10_uc_t;",
        "  // Control-store address of every label, for glue that forces a jump.",
        *[f"  localparam logic [11:0] UA_{name} = 12'd{at};"
          for name, at in sorted((labels or {}).items(), key=lambda kv: kv[1])],
        "endpackage",
        "",
        "module pdp10_uc (",
        "  input  logic [11:0] addr_i,",
        "  output pdp10_uc_pkg::pdp10_uc_t word_o",
        ");",
        "  logic [" + str(WIDTH - 1) + ":0] w;",
        "  assign word_o = w;",
        "  always_comb begin",
        f"    w = {WIDTH}'h{Word(0, '', '', {'seq': 14, 'dest': 1, 'src': 7}).bits():0{nib}x};",
        "    case (addr_i)",
    ]
    for word in sorted(words, key=lambda w: w.address):
        comment = (word.label + " " if word.label else "") + word.text
        lines.append(f"      12'h{word.address:03x}: w = {WIDTH}'h{word.bits():0{nib}x};  // {comment[:90]}")
    lines += [
        "      default: ;",
        "    endcase",
        "  end",
        "endmodule",
        "",
        "// Opcode mapping PROM: instruction bits 0-8 to a microaddress.",
        "module pdp10_map (",
        "  input  logic [8:0]  op_i,",
        "  output logic [11:0] addr_o",
        ");",
        "  always_comb begin",
        "    case (op_i)",
    ]
    for op, target in enumerate(mapping):
        lines.append(f"      9'o{op:03o}: addr_o = 12'h{target:03x};")
    lines += [
        "      default: addr_o = 12'h000;",
        "    endcase",
        "  end",
        "endmodule",
        "",
        "`endif",
        "",
    ]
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
        width = widths[key if key != "a" else "a"]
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
        words, labels, mapping = assemble(source)
    except ValueError as exc:
        print(f"ucasm: {exc}", file=sys.stderr)
        return 1
    out = Path(argv[2])
    out.write_text(emit_sv(words, mapping, labels), encoding="utf-8", newline="\n")
    (out.parent / "pdp10_defs.svh").write_text(emit_defs(), encoding="utf-8", newline="\n")
    out.with_suffix(".lst").write_text(emit_listing(words, labels), encoding="utf-8", newline="\n")
    print(f"assembled {len(words)} microinstructions, {len(labels)} labels, "
          f"{WIDTH} bits/word -> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
