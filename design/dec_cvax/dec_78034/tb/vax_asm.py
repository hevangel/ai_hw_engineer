#!/usr/bin/env python3
"""Minimal VAX / CVAX 78034 assembler for differential & software tests.

Supports all 21 VAX addressing modes, labels with automatic 8/16/32-bit
branches and PC-relative displacements, F/D/G floating-point encodings
(middle-endian), CVAX hardware string ops (CMPC3/5, LOCC, SKPC, SCANC, SPANC),
CVAX IPRs (CADR=37, MSER=39, SID=62), and core/privileged/system instructions.
"""

from __future__ import annotations

import math
from dataclasses import dataclass

# Registers
R0, R1, R2, R3, R4, R5, R6, R7 = range(8)
R8, R9, R10, R11, AP, FP, SP, PC = range(8, 16)

# IPR numbers
IPR_KSP, IPR_ESP, IPR_SSP, IPR_USP, IPR_ISP = 0, 1, 2, 3, 4
IPR_P0BR, IPR_P0LR, IPR_P1BR, IPR_P1LR = 8, 9, 10, 11
IPR_SBR, IPR_SLR, IPR_PCBB, IPR_SCBB = 12, 13, 16, 17
IPR_IPL, IPR_ASTLVL, IPR_SIRR, IPR_SISR = 18, 19, 20, 21
IPR_ICCS, IPR_CADR, IPR_MSER, IPR_SID = 24, 37, 39, 62
IPR_MAPEN, IPR_TBIA, IPR_TBIS, IPR_TBCHK = 56, 57, 58, 63


def enc_f(x: float) -> int:
    if x == 0.0:
        return 0
    neg = 1 if x < 0 else 0
    m, e = math.frexp(abs(x))
    bexp = e + 128
    im = int(m * (1 << 24) + 0.5)
    if im >= (1 << 24):
        im >>= 1
        bexp += 1
    if bexp <= 0:
        return 0
    frac = im & 0x7FFFFF
    w0 = (neg << 15) | (bexp << 7) | (frac >> 16)
    w1 = frac & 0xFFFF
    return (w1 << 16) | w0


def enc_d(x: float) -> int:
    if x == 0.0:
        return 0
    neg = 1 if x < 0 else 0
    m, e = math.frexp(abs(x))
    bexp = e + 128
    im = int(m * (1 << 56) + 0.5)
    if im >= (1 << 56):
        im >>= 1
        bexp += 1
    if bexp <= 0:
        return 0
    frac = im & ((1 << 55) - 1)
    w0 = (neg << 15) | (bexp << 7) | ((frac >> 48) & 0x7F)
    w1 = (frac >> 32) & 0xFFFF
    w2 = (frac >> 16) & 0xFFFF
    w3 = frac & 0xFFFF
    return (w3 << 48) | (w2 << 32) | (w1 << 16) | w0


def enc_g(x: float) -> int:
    if x == 0.0:
        return 0
    neg = 1 if x < 0 else 0
    m, e = math.frexp(abs(x))
    bexp = e + 1024
    im = int(m * (1 << 53) + 0.5)
    if im >= (1 << 53):
        im >>= 1
        bexp += 1
    if bexp <= 0:
        return 0
    frac = im & ((1 << 52) - 1)
    w0 = (neg << 15) | (bexp << 4) | ((frac >> 48) & 0x0F)
    w1 = (frac >> 32) & 0xFFFF
    w2 = (frac >> 16) & 0xFFFF
    w3 = frac & 0xFFFF
    return (w3 << 48) | (w2 << 32) | (w1 << 16) | w0


def le(val: int, n: int) -> bytes:
    mask = (1 << (8 * n)) - 1
    return (val & mask).to_bytes(n, "little")


@dataclass
class SymDisp:
    label: str
    deferred: bool = False
    mode_size: int = 4  # 1, 2, or 4 bytes


@dataclass
class BrTarget:
    label: str
    size: int  # 1 or 2


def lit(v: int) -> bytes:
    assert 0 <= v <= 63
    return bytes([v])


def imm(v: int, nbytes: int = 4) -> bytes:
    return bytes([0x8F]) + le(v, nbytes)


def imm_f(x: float) -> bytes:
    return bytes([0x8F]) + le(enc_f(x), 4)


def imm_d(x: float) -> bytes:
    return bytes([0x8F]) + le(enc_d(x), 8)


def imm_g(x: float) -> bytes:
    return bytes([0x8F]) + le(enc_g(x), 8)


def abs_addr(addr: int) -> bytes:
    return bytes([0x9F]) + le(addr, 4)


def reg(r: int) -> bytes:
    return bytes([0x50 | r])


def reg_def(r: int) -> bytes:
    return bytes([0x60 | r])


def autodec(r: int) -> bytes:
    return bytes([0x70 | r])


def autoinc(r: int) -> bytes:
    return bytes([0x80 | r])


def autoinc_def(r: int) -> bytes:
    return bytes([0x90 | r])


def bdisp(d: int, r: int) -> bytes:
    return bytes([0xA0 | r]) + le(d, 1)


def bdisp_def(d: int, r: int) -> bytes:
    return bytes([0xB0 | r]) + le(d, 1)


def wdisp(d: int, r: int) -> bytes:
    return bytes([0xC0 | r]) + le(d, 2)


def wdisp_def(d: int, r: int) -> bytes:
    return bytes([0xD0 | r]) + le(d, 2)


def ldisp(d: int, r: int) -> bytes:
    return bytes([0xE0 | r]) + le(d, 4)


def ldisp_def(d: int, r: int) -> bytes:
    return bytes([0xF0 | r]) + le(d, 4)


def indexed(rx: int, base: bytes | SymDisp) -> bytes | tuple:
    if isinstance(base, bytes):
        return bytes([0x40 | rx]) + base
    return ("idx", rx, base)


def rel(label: str, size: int = 4) -> SymDisp:
    return SymDisp(label=label, deferred=False, mode_size=size)


def rel_def(label: str, size: int = 4) -> SymDisp:
    return SymDisp(label=label, deferred=True, mode_size=size)


def br8(label: str) -> BrTarget:
    return BrTarget(label=label, size=1)


def br16(label: str) -> BrTarget:
    return BrTarget(label=label, size=2)


# Opcode table (mnemonic -> opcode bytes)
OPS: dict[str, bytes] = {
    "HALT": b"\x00", "NOP": b"\x01", "REI": b"\x02", "BPT": b"\x03",
    "RET": b"\x04", "RSB": b"\x05", "LDPCTX": b"\x06", "SVPCTX": b"\x07",
    "BSBB": b"\x10", "BRB": b"\x11", "BNEQ": b"\x12", "BEQL": b"\x13",
    "BGTR": b"\x14", "BLEQ": b"\x15", "JSB": b"\x16", "JMP": b"\x17",
    "BGEQ": b"\x18", "BLSS": b"\x19", "BGTRU": b"\x1A", "BLEQU": b"\x1B",
    "BVC": b"\x1C", "BVS": b"\x1D", "BGEQU": b"\x1E", "BLSSU": b"\x1F",
    "BCC": b"\x1E", "BCS": b"\x1F",
    "BSBW": b"\x30", "BRW": b"\x31", "CVTWL": b"\x32", "CVTWB": b"\x33",
    # CVAX hardware string instructions
    "MOVC3": b"\x28", "CMPC3": b"\x29", "SCANC": b"\x2A", "SPANC": b"\x2B",
    "MOVC5": b"\x2C", "CMPC5": b"\x2D", "LOCC": b"\x3A", "SKPC": b"\x3B",
    "INDEX": b"\x0A",
    "INSQUE": b"\x0E", "REMQUE": b"\x0F",
    "PROBER": b"\x0C", "PROBEW": b"\x0D",
    "ADAWI": b"\x58",
    "INSQHI": b"\x5C", "INSQTI": b"\x5D", "REMQHI": b"\x5E", "REMQTI": b"\x5F",
    "ADDF2": b"\x40", "ADDF3": b"\x41", "SUBF2": b"\x42", "SUBF3": b"\x43",
    "MULF2": b"\x44", "MULF3": b"\x45", "DIVF2": b"\x46", "DIVF3": b"\x47",
    "CVTFB": b"\x48", "CVTFW": b"\x49", "CVTFL": b"\x4A", "CVTRFL": b"\x4B",
    "CVTBF": b"\x4C", "CVTWF": b"\x4D", "CVTLF": b"\x4E", "ACBF": b"\x4F",
    "MOVF": b"\x50", "CMPF": b"\x51", "MNEGF": b"\x52", "TSTF": b"\x53",
    "EMODF": b"\x54", "POLYF": b"\x55", "CVTFD": b"\x56",
    "ADDD2": b"\x60", "ADDD3": b"\x61", "SUBD2": b"\x62", "SUBD3": b"\x63",
    "MULD2": b"\x64", "MULD3": b"\x65", "DIVD2": b"\x66", "DIVD3": b"\x67",
    "CVTDB": b"\x68", "CVTDW": b"\x69", "CVTDL": b"\x6A", "CVTRDL": b"\x6B",
    "CVTBD": b"\x6C", "CVTWD": b"\x6D", "CVTLD": b"\x6E", "ACBD": b"\x6F",
    "MOVD": b"\x70", "CMPD": b"\x71", "MNEGD": b"\x72", "TSTD": b"\x73",
    "EMODD": b"\x74", "POLYD": b"\x75", "CVTDF": b"\x76",
    "ASHL": b"\x78", "ASHQ": b"\x79", "EMUL": b"\x7A", "EDIV": b"\x7B",
    "CLRQ": b"\x7C", "MOVQ": b"\x7D", "MOVAQ": b"\x7E", "PUSHAQ": b"\x7F",
    "ADDB2": b"\x80", "ADDB3": b"\x81", "SUBB2": b"\x82", "SUBB3": b"\x83",
    "MULB2": b"\x84", "MULB3": b"\x85", "DIVB2": b"\x86", "DIVB3": b"\x87",
    "BISB2": b"\x88", "BISB3": b"\x89", "BICB2": b"\x8A", "BICB3": b"\x8B",
    "XORB2": b"\x8C", "XORB3": b"\x8D", "MNEGB": b"\x8E", "CASEB": b"\x8F",
    "MOVB": b"\x90", "CMPB": b"\x91", "MCOMB": b"\x92", "BITB": b"\x93",
    "CLRB": b"\x94", "TSTB": b"\x95", "INCB": b"\x96", "DECB": b"\x97",
    "CVTBL": b"\x98", "CVTBW": b"\x99", "MOVZBL": b"\x9A", "MOVZBW": b"\x9B",
    "ROTL": b"\x9C", "ACBB": b"\x9D", "MOVAB": b"\x9E", "PUSHAB": b"\x9F",
    "ADDW2": b"\xA0", "ADDW3": b"\xA1", "SUBW2": b"\xA2", "SUBW3": b"\xA3",
    "MULW2": b"\xA4", "MULW3": b"\xA5", "DIVW2": b"\xA6", "DIVW3": b"\xA7",
    "BISW2": b"\xA8", "BISW3": b"\xA9", "BICW2": b"\xAA", "BICW3": b"\xAB",
    "XORW2": b"\xAC", "XORW3": b"\xAD", "MNEGW": b"\xAE", "CASEW": b"\xAF",
    "MOVW": b"\xB0", "CMPW": b"\xB1", "MCOMW": b"\xB2", "BITW": b"\xB3",
    "CLRW": b"\xB4", "TSTW": b"\xB5", "INCW": b"\xB6", "DECW": b"\xB7",
    "BISPSW": b"\xB8", "BICPSW": b"\xB9", "POPR": b"\xBA", "PUSHR": b"\xBB",
    "CHMK": b"\xBC", "CHME": b"\xBD", "CHMS": b"\xBE", "CHMU": b"\xBF",
    "ADDL2": b"\xC0", "ADDL3": b"\xC1", "SUBL2": b"\xC2", "SUBL3": b"\xC3",
    "MULL2": b"\xC4", "MULL3": b"\xC5", "DIVL2": b"\xC6", "DIVL3": b"\xC7",
    "BISL2": b"\xC8", "BISL3": b"\xC9", "BICL2": b"\xCA", "BICL3": b"\xCB",
    "XORL2": b"\xCC", "XORL3": b"\xCD", "MNEGL": b"\xCE", "CASEL": b"\xCF",
    "MOVL": b"\xD0", "CMPL": b"\xD1", "MCOML": b"\xD2", "BITL": b"\xD3",
    "CLRL": b"\xD4", "TSTL": b"\xD5", "INCL": b"\xD6", "DECL": b"\xD7",
    "ADWC": b"\xD8", "SBWC": b"\xD9", "MTPR": b"\xDA", "MFPR": b"\xDB",
    "MOVPSL": b"\xDC", "PUSHL": b"\xDD", "MOVAL": b"\xDE", "PUSHAL": b"\xDF",
    "BBS": b"\xE0", "BBC": b"\xE1", "BBSS": b"\xE2", "BBCS": b"\xE3",
    "BBSC": b"\xE4", "BBCC": b"\xE5", "BBSSI": b"\xE6", "BBCCI": b"\xE7",
    "BLBS": b"\xE8", "BLBC": b"\xE9", "FFS": b"\xEA", "FFC": b"\xEB",
    "CMPV": b"\xEC", "CMPZV": b"\xED", "EXTV": b"\xEE", "EXTZV": b"\xEF",
    "INSV": b"\xF0", "ACBL": b"\xF1", "AOBLSS": b"\xF2", "AOBLEQ": b"\xF3",
    "SOBGEQ": b"\xF4", "SOBGTR": b"\xF5", "CVTLB": b"\xF6", "CVTLW": b"\xF7",
    "CVTZWL": b"\x3C", "MOVZWL": b"\x3C",
    "CALLG": b"\xFA", "CALLS": b"\xFB", "XFC": b"\xFC",
    # 0xFD G_floating
    "CVTFG": b"\xFD\x99", "CVTGF": b"\xFD\x33",
    "ADDG2": b"\xFD\x40", "ADDG3": b"\xFD\x41", "SUBG2": b"\xFD\x42", "SUBG3": b"\xFD\x43",
    "MULG2": b"\xFD\x44", "MULG3": b"\xFD\x45", "DIVG2": b"\xFD\x46", "DIVG3": b"\xFD\x47",
    "CVTGB": b"\xFD\x48", "CVTGW": b"\xFD\x49", "CVTGL": b"\xFD\x4A", "CVTRGL": b"\xFD\x4B",
    "CVTBG": b"\xFD\x4C", "CVTWG": b"\xFD\x4D", "CVTLG": b"\xFD\x4E", "ACBG": b"\xFD\x4F",
    "MOVG": b"\xFD\x50", "CMPG": b"\xFD\x51", "MNEGG": b"\xFD\x52", "TSTG": b"\xFD\x53",
    "EMODG": b"\xFD\x54", "POLYG": b"\xFD\x55",
    # Emulated opcodes on CVAX 78034 (SCB 0xC8)
    "ADDP4": b"\x20", "ADDH2": b"\xFD\x60",
}


class Asm:
    def __init__(self, base: int = 0x200) -> None:
        self.base = base
        self.buf = bytearray()
        self.labels: dict[str, int] = {}
        self.fixups: list[tuple[int, int, str, int]] = []
        self.case_fixups: list[tuple[int, str, str]] = []

    @property
    def pc(self) -> int:
        return self.base + len(self.buf)

    def label(self, name: str) -> None:
        assert name not in self.labels, f"duplicate label {name}"
        self.labels[name] = self.pc

    def emit_bytes(self, data: bytes) -> None:
        self.buf.extend(data)

    def align(self, n: int) -> None:
        while len(self.buf) % n != 0:
            self.buf.append(0)

    def word(self, v: int) -> None:
        self.buf.extend(le(v, 2))

    def long(self, v: int) -> None:
        self.buf.extend(le(v, 4))

    def quad(self, v: int) -> None:
        self.buf.extend(le(v, 8))

    def case_entry(self, base_label: str, target_label: str) -> None:
        self.case_fixups.append((len(self.buf), base_label, target_label))
        self.buf.extend(b"\x00\x00")

    def op(self, mnem: str, *operands: bytes | SymDisp | BrTarget | tuple) -> int:
        start = self.pc
        self.buf.extend(OPS[mnem])
        for o in operands:
            if isinstance(o, bytes):
                self.buf.extend(o)
            elif isinstance(o, BrTarget):
                off = len(self.buf)
                self.buf.extend(b"\x00" * o.size)
                self.fixups.append((off, o.size, o.label, off + o.size))
            elif isinstance(o, SymDisp):
                self._emit_sym(o)
            elif isinstance(o, tuple) and o[0] == "idx":
                self.buf.append(0x40 | o[1])
                self._emit_sym(o[2])
            else:
                raise TypeError(f"bad operand {o!r}")
        return start

    def _emit_sym(self, s: SymDisp) -> None:
        if s.mode_size == 1:
            mode = 0xBF if s.deferred else 0xAF
        elif s.mode_size == 2:
            mode = 0xDF if s.deferred else 0xCF
        else:
            mode = 0xFF if s.deferred else 0xEF
        self.buf.append(mode)
        off = len(self.buf)
        self.buf.extend(b"\x00" * s.mode_size)
        self.fixups.append((off, s.mode_size, s.label, off + s.mode_size))

    def finalize(self) -> bytes:
        for off, size, label, end_off in self.fixups:
            tgt = self.labels[label]
            disp = tgt - (self.base + end_off)
            if size == 1:
                assert -128 <= disp <= 127, f"br8 overflow to {label}: {disp}"
            elif size == 2:
                assert -32768 <= disp <= 32767, f"br16 overflow to {label}: {disp}"
            self.buf[off:off + size] = le(disp, size)
        for off, base_label, tgt_label in self.case_fixups:
            disp = self.labels[tgt_label] - self.labels[base_label]
            assert -32768 <= disp <= 32767
            self.buf[off:off + 2] = le(disp, 2)
        return bytes(self.buf)
