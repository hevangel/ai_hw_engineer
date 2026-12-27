#!/usr/bin/env python3
"""Minimal Intel 8008 assembler for this repository.

The opcode table is parsed from
design/intel_mcs8/intel_8008/spec/opcode_ledger.md (generated from the
Intel MCS-8 User's Manual Nov 1973 instruction set). Only the documented
encodings are used; the `alias` rows are accepted for the same mnemonics
(RET/JMP/CAL/HLT appear under several opcodes; the first documented row is
used).

Supported syntax (Intel manual listings):

    [label:] [mnemonic [operand]] [; comment]

Operands: decimal integers, octal integers with a trailing B (e.g. 12B),
labels. Branch/call targets are 14-bit addresses; immediates are 8-bit.

Directives: ORG <addr>, EQU <val>, DB <byte,byte,...>, END.

Output: a $readmemh-style hex listing of the final memory image.
Also writes a .lst listing with addresses for cross-checking against the
printed listings in the MCS-8 manuals.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

LEDGER = Path(__file__).resolve().parents[3] / "design/intel_mcs8/intel_8008/spec/opcode_ledger.md"


def parse_ledger() -> dict[str, list[tuple[int, str]]]:
    """mnemonic -> list of (opcode, status) rows; table row order."""
    table: dict[str, list[tuple[int, str]]] = {}
    for line in LEDGER.read_text(encoding="utf-8").splitlines():
        m = re.match(r"\|\s*([0-9A-F]{2})\s*\|\s*([0-7]{3})\s*\|\s*(\S+?)\s*\|\s*(\w+)", line)
        if not m:
            continue
        opcode = int(m.group(1), 16)
        mnem = m.group(3).strip()
        status = m.group(4).strip()
        table.setdefault(mnem, []).append((opcode, status))
    return table


ALIASES = {
    # canonical rows to use when multiple encodings exist
    "HLT": "HLT", "RET": "RET", "JMP": "JMP", "CAL": "CAL",
}
REGS = "ABCDEHL"

MNEMONIC_OR_DIRECTIVE = {
    "ORG", "EQU", "DB", "END", "HLT", "RLC", "RFC", "RET", "RFZ", "RRC",
    "RFS", "RFP", "RTC", "RTZ", "RTS", "RTP", "JMP", "JFZ", "JFS", "JFP",
    "JTC", "JTZ", "JTS", "JTP", "CAL", "CFZ", "CFS", "CFP", "CTC", "CTZ",
    "CTS", "CTP", "INC", "INB", "INC", "IND", "INE", "INH", "INL", "INM",
    "DCC", "DCD", "DCE", "DCH", "DCL", "DCM", "DCB", "ADI", "ACI", "SUI",
    "SBI", "NDI", "XRI", "ORI", "CPI", "RST", "INP", "OUT", "NOP", "RAL",
    "RAR",
}
for _a in REGS:
    MNEMONIC_OR_DIRECTIVE.add("L" + _a + "I")
    MNEMONIC_OR_DIRECTIVE.add("L" + _a + "M")
    MNEMONIC_OR_DIRECTIVE.add("LM" + _a)
    for _b in REGS:
        MNEMONIC_OR_DIRECTIVE.add("L" + _a + _b)
for _g in "ACSBXOP":
    for _a in REGS:
        MNEMONIC_OR_DIRECTIVE.add(_g + "R" + _a)
    MNEMONIC_OR_DIRECTIVE.add(_g + "R" + "M")


def size_of(mnem: str, table) -> int:
    op = mnem.upper()
    if op == "RST" or op == "INP" or op == "OUT":
        return 1
    if op in ("JMP", "CAL", "JFZ", "JFS", "JFP", "JTC", "JTZ", "JTS", "JTP",
              "CFZ", "CFS", "CFP", "CTC", "CTZ", "CTS", "CTP"):
        return 3
    if op in ("RET", "RFZ", "RFS", "RFP", "RTC", "RTZ", "RTS", "RTP", "RFC",
              "HLT", "RLC", "RRC", "RAL", "RAR"):  # NOP aliases HLT's size
        return 1
    if op in ("INC",) or (op.startswith("IN") and len(op) == 3 and op[2] in REGS + "M"):
        return 1
    if op.startswith("DC") and len(op) == 3 and op[2] in REGS + "M":
        return 1
    if len(op) == 3 and op[0] == "L" and op[2] in REGS + "M" and op[1] in REGS + "M":
        return 1
    if len(op) == 3 and op[0] == "L" and op[2] == "I" and op[1] in REGS + "M":
        return 2
    if len(op) == 3 and op in REG_ALU:
        return 1
    if op in ("ADI", "ACI", "SUI", "SBI", "NDI", "XRI", "ORI", "CPI"):
        return 2
    raise ValueError(f"unsupported instruction: {mnem}")


REG_ALU = set()
_ALU_REFIX = {"A": "AD", "C": "AC", "S": "SU", "B": "SB", "N": "ND", "X": "XR", "O": "OR", "P": "CP"}
for _g, _pre in _ALU_REFIX.items():
    for _a in REGS:
        REG_ALU.add(_pre + _a)
    REG_ALU.add(_pre + "M")


def canonical(table: dict[str, list[tuple[int, str]]], mnem: str):
    rows = table.get(mnem) or table.get(ALIASES.get(mnem, ""), [])
    if not rows:
        raise KeyError(mnem)
    for op, status in rows:
        if status == "documented":
            return op
    return rows[0][0]


def resolve(ops: dict[str, int], tok: str) -> int:
    tok = tok.strip()
    if tok in ops:
        return ops[tok]
    if tok.endswith("B"):
        return int(tok[:-1], 8)
    if tok.lower().startswith("0x"):
        return int(tok, 16)
    return int(tok, 10)


def encode_line(mnem: str, operand: str | None, ops: dict[str, int], pc: int, table) -> list[int]:
    op = mnem.upper()
    if op == "RST":
        n = resolve(ops, operand) if operand is not None else resolve(ops, op[3:])
        if not 0 <= n <= 7:
            raise ValueError(f"RST out of range: {n}")
        return [0x05 + 0x08 * n]
    if op == "INP":
        n = resolve(ops, operand) if operand is not None else resolve(ops, op[3:])
        if not 0 <= n <= 7:
            raise ValueError(f"INP out of range: {n}")
        return [0x41 + 2 * n]
    if op == "OUT":
        n = resolve(ops, operand) if operand is not None else resolve(ops, op[3:])
        if not 8 <= n <= 31:
            raise ValueError(f"OUT out of range: {n}")
        return [0x51 + 2 * (n - 8)]
    if op in ("JMP", "CAL") or (op in ("JFZ", "JFS", "JFP", "JTC", "JTZ", "JTS", "JTP",
                                       "CFZ", "CFS", "CFP", "CTC", "CTZ", "CTS", "CTP")):
        target = resolve(ops, operand or "")
        if not 0 <= target <= 0x3FFF:
            raise ValueError(f"{op} target out of range: {target}")
        return [canonical(table, op), target & 0xFF, (target >> 8) & 0xFF]
    if op in ("RET", "RFZ", "RFS", "RFP", "RTC", "RTZ", "RTS", "RTP", "RFC"):
        return [canonical(table, op)]
    if op in ("HLT", "RLC", "RRC", "RAL", "RAR", "NOP"):
        if op == "NOP":
            return [0x00]  # HLT does not NOP; use undefined opcode 0x22 instead
        return [canonical(table, op)]
    if op in ("INC",) or (op.startswith("IN") and len(op) == 3 and op[2] in REGS + "M"):
        r = op[2]
        idx = REGS.index(r) if r != "M" else 7
        return [0x10 + idx]
    if op.startswith("DC") and len(op) == 3 and op[2] in REGS + "M":
        r = op[2]
        idx = REGS.index(r) if r != "M" else 7
        return [0x11 + idx]
    if len(op) == 3 and op[0] == "L":
        a, b = op[1], op[2]
        if b in REGS + "M" and a in REGS + "M":
            if b == "M" and a == "M":
                raise ValueError("LMM is not an instruction")
            ai = REGS.index(a) if a != "M" else 7
            bi = REGS.index(b) if b != "M" else 7
            return [0xC0 + 8 * ai + bi]
        if b == "I" and a in REGS + "M":
            ai = REGS.index(a) if a != "M" else 7
            return [0x06 + 8 * ai, resolve(ops, operand or "")]
    if len(op) == 3 and op in REG_ALU:
        ai = REGS.index(op[2]) if op[2] != "M" else 7
        base = {
            "AD": 0x80, "AC": 0x88, "SU": 0x90, "SB": 0x98,
            "ND": 0xA0, "XR": 0xA8, "OR": 0xB0, "CP": 0xB8,
        }[op[:2]]
        return [base + ai]
    if op in ("ADI", "ACI", "SUI", "SBI", "NDI", "XRI", "ORI", "CPI"):
        return [canonical(table, op), resolve(ops, operand or "")]
    raise ValueError(f"unsupported instruction: {mnem} {operand or ''}")


def assemble(source: str, fill: int = 0xFF) -> tuple[dict[int, int], list[str]]:
    table = parse_ledger()
    # strip comments
    lines = []
    for lineno, raw in enumerate(source.splitlines(), 1):
        line = raw.split(";", 1)[0].strip()
        if not line:
            continue
        lines.append((lineno, line))

    # pass 1: labels, org and instruction sizes
    ops: dict[str, int] = {}
    pc = 0
    plan: list[tuple[int, str, str | None]] = []
    for lineno, line in lines:
        label = None
        m = re.match(r"^([A-Za-z_$][A-Za-z0-9_$]*)\s*:\s*(.*)$", line)
        if m:
            label, line = m.group(1), m.group(2).strip()
        else:
            m = re.match(r"^([A-Za-z_$][A-Za-z0-9_$]*)\s+(.*)$", line)
            if m and m.group(1).upper() not in MNEMONIC_OR_DIRECTIVE:
                label, line = m.group(1), m.group(2).strip()
            else:
                m = re.match(r"^([A-Za-z_$][A-Za-z0-9_$]*)$", line)
                if m and m.group(1).upper() not in MNEMONIC_OR_DIRECTIVE:
                    label, line = m.group(1), ""
        if label:
            ops[label] = pc
            if not line:
                continue
        m = re.match(r"^([A-Za-z_$][A-Za-z0-9_$]*)\s+(.*)$", line)
        if m:
            mnem, operand = m.group(1), m.group(2).strip()
        else:
            mnem, operand = line, None
        mnem = mnem.upper()
        if mnem == "ORG":
            pc = resolve(ops, operand or "0")
            continue
        if mnem == "EQU":
            if label is not None:
                ops[label] = resolve(ops, operand or "0")
            continue
        if mnem == "END":
            break
        if mnem == "DB":
            continue
        plan.append((pc, mnem, operand))
        try:
            ins_len = size_of(mnem, table)
        except ValueError as e:
            raise ValueError(f"line {lineno} @ {pc:04x}: {e}") from e
        pc += ins_len

    # pass 2: emit
    image: dict[int, int] = {}
    pc = 0
    listing: list[str] = []
    for lineno, line in lines:
        m = re.match(r"^([A-Za-z_$][A-Za-z0-9_$]*)\s*:\s*(.*)$", line)
        if m:
            line = m.group(2).strip()
            if not line:
                continue
        else:
            m = re.match(r"^([A-Za-z_$][A-Za-z0-9_$]*)\s+(.*)$", line)
            if m and m.group(1).upper() not in MNEMONIC_OR_DIRECTIVE:
                line = m.group(2).strip()
            else:
                m = re.match(r"^([A-Za-z_$][A-Za-z0-9_$]*)$", line)
                if m and m.group(1).upper() not in MNEMONIC_OR_DIRECTIVE:
                    line = ""
        if line == "":
            continue
        m = re.match(r"^([A-Za-z_$][A-Za-z0-9_$]*)\s+(.*)$", line)
        if m:
            mnem, operand = m.group(1), m.group(2).strip()
        else:
            mnem, operand = line, None
        mnem = mnem.upper()
        if mnem == "ORG":
            pc = resolve(ops, operand or "0")
            if len(listing) and not listing[-1].startswith(" "):
                listing.append("")
            continue
        if mnem == "EQU":
            if label is not None:
                ops[label] = resolve(ops, operand or "0")
            continue
        if mnem == "END":
            break
        if mnem == "DB":
            for tok in (operand or "").split(","):
                tok = tok.strip()
                if not tok:
                    continue
                image[pc] = resolve(ops, tok)
                listing.append(f"  {pc:04x}: {image[pc]:02x}   DB {tok}")
                pc += 1
            continue
        try:
            out = encode_line(mnem, operand, ops, pc, table)
        except ValueError as e:
            raise ValueError(f"line {lineno} @ {pc:04x} [{line}]: {e}") from e
        if not out:
            raise ValueError(f"line {lineno} @ {pc:04x}: empty encode for {mnem} {operand or ''}")
        for b in out:
            image[pc] = b
            pc += 1
        listing.append(f"  {pc - len(out):04x}: " + " ".join(f"{b:02x}" for b in out) +
                       f"   {mnem} {operand or ''}".rstrip())
    return image, listing


def main() -> int:
    if len(sys.argv) < 3:
        print("usage: asm8008.py <in.asm> <out.hex> [--fill FF] [--lst out.lst]")
        return 2
    src = Path(sys.argv[1]).read_text(encoding="utf-8")
    fill = 0xFF
    lst_path = None
    args = sys.argv[2:]
    out_hex = Path(args[0])
    for i in range(1, len(args)):
        if args[i] == "--fill":
            fill = int(args[i + 1], 16)
        elif args[i] == "--lst":
            lst_path = Path(args[i + 1])
    image, listing = assemble(src, fill)
    max_addr = max(image) if image else 0
    hex_lines = []
    for a in range(max_addr + 1):
        hex_lines.append(f"{image.get(a, fill):02x}")
    out_hex.write_text("\n".join(hex_lines) + "\n", encoding="utf-8")
    if lst_path:
        lst_path.write_text("\n".join(listing) + "\n", encoding="utf-8")
    print(f"assembled {len(image)} bytes, image {max_addr + 1} bytes, {len(listing)} instructions -> {out_hex}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
