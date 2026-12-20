#!/usr/bin/env python3
"""Assemble the PDP-7 Am29xx microcode control store.

The assembler is the single source of truth for the control-word layout: it
emits both the SystemVerilog struct definition and the ROM module, so the RTL
cannot drift from the encoding.

Usage:
    python3 scripts/ucasm.py src/microcode/pdp7_uc.uc src/microcode/pdp7_uc.sv

Input format:
    ; comment
    @org 0x0000          place the next words at this microaddress
    LABEL:               define a label
    LABEL: field=value, flag, ...
    @fill illegal        set the fill word (default: continue with no action)

Numbers are decimal or 0o-prefixed octal (0x hex accepted).
"""
from __future__ import annotations

import re
import sys
from dataclasses import dataclass, field

# ---------------------------------------------------------------------------
# Field layout: (name, width). Order is the packed-struct order, MSB first.
# ---------------------------------------------------------------------------
FIELDS = [
    ("next", 12),
    ("seq", 4),
    ("cc", 6),
    ("cc_inv", 1),
    ("dest", 3),
    ("fn", 3),
    ("src", 3),
    ("a", 3),
    ("b", 3),
    ("cn", 1),
    ("d", 5),
    ("shf", 2),
    ("fill", 3),
    ("ma_sel", 2),
    ("pc_inc", 1),
    ("pc_load", 1),
    ("ir_load", 1),
    ("ea_dir", 1),
    ("ea_ind", 1),
    ("ea_load", 1),
    ("mb_load", 1),
    ("lop", 4),
    ("skp_cap", 1),
    ("skp_do", 1),
    ("skip", 1),
    ("halt", 1),
    ("mem_we", 1),
    ("trace", 1),
    ("seq_disp", 2),
    ("io_strobe", 1),
    ("int_ack", 1),
    ("evt_ack", 1),
    ("sc_op", 2),
    ("sgn_cap", 1),
    ("linit_cap", 1),
    ("t_cap", 1),
    ("cy_cap", 1),
    ("imm", 18),
]

WIDTH = sum(width for _, width in FIELDS)

SEQ = {
    "JZ": 0, "CJS": 1, "JMAP": 2, "CJP": 3,
    "PUSH": 4, "JSRP": 5, "CJV": 6, "JRP": 7,
    "RFCT": 8, "RPCT": 9, "CRTN": 10, "CJPP": 11,
    "LDCT": 12, "LOOP": 13, "CONT": 14, "TWB": 15,
}

# Conditions. Must match src/pdp7_defs.svh.
CC = {
    "FALSE": 0, "TRUE": 1, "IND": 2, "AUTOIDX": 3, "INT": 4, "HALTED": 5,
    "ROT": 6, "Y_ZERO": 7, "Y18": 8, "IO_SKIP": 9, "SC_LAST": 10,
    "SC_GT1": 11, "SC_ZERO": 12, "T": 13, "MQ0": 14, "NORM": 15,
    "SGN": 16, "SGNXLI": 17, "EVT": 18, "CLKT": 19,
    **{f"IR{n}": 32 + n for n in range(18)},
}

FN = {"ADD": 0, "SUBR": 1, "SUBS": 2, "OR": 3, "AND": 4, "NOTRS": 5, "XOR": 6, "XNOR": 7}
SRC = {"AQ": 0, "AB": 1, "ZQ": 2, "ZB": 3, "ZA": 4, "DA": 5, "DQ": 6, "DZ": 7}
REG = {"AC": 0, "MQ": 1, "TMP0": 2, "TMP1": 3, "ZERO": 4}

# D-bus sources. Must match src/pdp7_defs.svh.
D = {
    "ZERO": 0, "ONE": 1, "ONES18": 2, "MB": 3, "MEM": 4, "EA": 5, "EA1": 6,
    "PC": 7, "IR": 8, "SR": 9, "IMM": 10, "JMSW": 11, "DEVDATA": 12,
    "NSC": 13, "SHF": 14, "CAL20": 15, "CY": 16,
}

SHF = {"NONE": 0, "L": 1, "R": 2}
FILL = {"ZERO": 0, "L": 1, "AC0": 2, "MQ17": 3, "LINIT": 4, "NOT_T": 5}
MASEL = {"NONE": 0, "D": 1, "EA": 2, "PC": 3}
LOP = {"NONE": 0, "CLR": 1, "SET": 2, "TGL18": 3, "Y18": 4, "SHF": 5,
       "OVF": 6, "OPRL": 7, "AC17": 8}
SCOP = {"NONE": 0, "LOAD": 1, "DEC": 2}
DISP = {"UC": 0, "OP": 1, "EAE": 2}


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
    if text.startswith("0o"):
        return int(text, 8)
    if text.startswith("0x"):
        return int(text, 16)
    if text.startswith("0b"):
        return int(text, 2)
    return int(text, 10)


def split_tokens(line: str) -> list[str]:
    line = line.split(";", 1)[0].strip()
    if not line:
        return []
    return [tok.strip() for tok in re.split(r"[,\s]+", line) if tok.strip()]


def assemble(source: str) -> tuple[list[Word], dict[str, int], str]:
    address = 0
    labels: dict[str, int] = {}
    words: list[Word] = []
    fill_text = "CONT"
    # First pass: labels and addresses; second pass: encode. Both need the same
    # parse, so keep the raw lines and resolve labels afterwards.
    raw: list[tuple[int, str, str]] = []   # (address, label, text)
    pending_labels: list[tuple[str, int]] = []

    def flush_labels(at: int) -> None:
        for name, _ in pending_labels:
            if name in labels:
                raise ValueError(f"duplicate label {name}")
            labels[name] = at
        pending_labels.clear()

    for lineno, raw_line in enumerate(source.splitlines(), 1):
        line = raw_line.split(";", 1)[0].strip()
        if not line:
            continue
        if line.startswith("@"):
            directive, _, rest = line.partition(" ")
            if directive == "@org":
                flush_labels(address)
                address = parse_number(rest)
            elif directive == "@fill":
                fill_text = rest.strip()
            else:
                raise ValueError(f"line {lineno}: unknown directive {directive}")
            continue
        label = ""
        if line.endswith(":"):
            label = line[:-1].strip()
            line = ""
        elif ":" in line.split("=", 1)[0]:
            head, _, tail = line.partition(":")
            label = head.strip()
            line = tail.strip()
        if label:
            pending_labels.append((label, address))
        if line:
            flush_labels(address)
            raw.append((address, label, line))
            words.append(Word(address, label, line))
            address += 1
        elif pending_labels:
            # A label may sit alone on a line; flush it at the next content.
            pass
    flush_labels(address)
    if address >= 4096:
        raise ValueError(f"microcode too large: {address} words")

    for word in words:
        tokens = split_tokens(word.text)
        values: dict[str, int] = {}
        for token in tokens:
            if "=" not in token:
                key, value = token, "1"
            else:
                key, value = token.split("=", 1)
            key = key.strip().lower()
            value = value.strip()
            enums = {"seq": SEQ, "cc": CC, "fn": FN, "src": SRC, "a": REG, "b": REG,
                     "d": D, "shf": SHF, "fill": FILL, "ma": MASEL, "lop": LOP,
                     "sc": SCOP, "disp": DISP}
            names = {"ma": "ma_sel", "sc": "sc_op", "disp": "seq_disp"}
            if key == "next":
                if value[0].isdigit():
                    values["next"] = parse_number(value)
                else:
                    if value not in labels:
                        raise ValueError(f"0x{word.address:03x}: unknown label {value}")
                    values["next"] = labels[value]
            elif key in enums:
                values[names.get(key, key)] = enums[key][value.upper()]
            elif key in ("dest", "cn", "imm"):
                values[key] = parse_number(value)
            elif key == "nop":
                pass
            elif key in dict(FIELDS):
                values[key] = parse_number(value)
            else:
                raise ValueError(f"0x{word.address:03x}: unknown token {token!r}")
        # Sequential fall-through and no register write unless asked for.
        values.setdefault("seq", SEQ["CONT"])
        values.setdefault("dest", 1)
        values.setdefault("src", SRC["DZ"])
        values.setdefault("cc", CC["FALSE"])
        word.values = values
    fill = {}
    # Fill word: a plain CONT with no side effects.
    fill["seq"] = SEQ.get(fill_text.upper(), 14) if fill_text.upper() in SEQ else 14
    fill_word = Word(0, "@fill", fill_text, fill)
    return words, labels, fill_word


def emit_sv(words: list[Word], fill: Word, size: int) -> str:
    layout = "\n".join(
        f"  logic [{width - 1}:0] {name};" for name, width in FIELDS)
    lines = [
        "`timescale 1ns/1ps",
        "// Generated by scripts/ucasm.py from pdp7_uc.uc. Do not edit by hand.",
        f"// Control word: {WIDTH} bits.",
        "`ifndef PDP7_UC_SV",
        "`define PDP7_UC_SV",
        "",
        "package pdp7_uc_pkg;",
        "  typedef struct packed {",
        layout,
        "  } pdp7_uc_t;",
        "endpackage",
        "",
        "module pdp7_uc (",
        "  input  logic [11:0] addr_i,",
        "  output pdp7_uc_pkg::pdp7_uc_t word_o",
        ");",
        "  always_comb begin",
        f"    word_o = {WIDTH}'h{fill.bits():0{(WIDTH + 3) // 4}x};",
        "    case (addr_i)",
    ]
    for word in sorted(words, key=lambda w: w.address):
        lines.append(
            f"      12'h{word.address:03x}: word_o = {WIDTH}'h{word.bits():0{(WIDTH + 3) // 4}x};"
            f"  // {word.label or ''} {word.text}")
    lines += [
        "      default: ;",
        "    endcase",
        "  end",
        "endmodule",
        "",
        "`endif",
        "",
    ]
    return "\n".join(lines)


def emit_listing(words: list[Word]) -> str:
    lines = []
    for word in sorted(words, key=lambda w: w.address):
        lines.append(f"{word.address:03x}  {word.bits():0{(WIDTH + 3) // 4}x}  "
                     f"{word.label:<16} {word.text}")
    return "\n".join(lines) + "\n"


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__)
        return 2
    with open(argv[1], "r", encoding="utf-8") as handle:
        source = handle.read()
    words, labels, fill = assemble(source)
    text = emit_sv(words, fill, 4096)
    with open(argv[2], "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)
    listing = argv[2].replace(".sv", ".lst")
    with open(listing, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(emit_listing(words))
    used = len(words)
    print(f"assembled {used} microinstructions, {len(labels)} labels, "
          f"{WIDTH} bits/word -> {argv[2]}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
