#!/usr/bin/env python3
"""Differential oracle comparing dec_78132 RTL against real SIMH /usr/bin/vax.

Builds VAX machine-code snippets for F/D/G floating-point and integer ops,
executes them in SIMH /usr/bin/vax (capturing SCB 0x14 reserved operand and
SCB 0x28 arithmetic traps), executes the identical vectors in Verilator
tb_dec_78132, and asserts bit-exact agreement on res_lo, res_hi, cc_nzvc,
and trap_code.
"""

from __future__ import annotations

import os
import random
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
FPU_DIR = Path(__file__).resolve().parents[1]
WORK_DIR = FPU_DIR / "work"
DOCKER_IMG = "hevangel/ai-hw-engineer:latest"

# dec_78132_pkg constants
FMT_F, FMT_D, FMT_G = 0, 1, 2
FOP_ADD, FOP_SUB, FOP_MUL, FOP_DIV = 1, 2, 3, 4
FOP_CMP, FOP_TST, FOP_MOV, FOP_MNEG = 5, 6, 7, 8
FOP_CVTIF, FOP_CVTFI, FOP_CVTRFL, FOP_CVTFF = 9, 10, 11, 12
FOP_EMOD, FOP_MULL, FOP_DIVL, FOP_EMUL, FOP_EDIV = 13, 14, 15, 16, 17

FTRAP_NONE, FTRAP_RESOP, FTRAP_FOVF, FTRAP_FDIVZ = 0, 1, 2, 3
FTRAP_FUVF, FTRAP_IOVF, FTRAP_IDIVZ = 4, 5, 6

# VAX middle-endian float encoders (for test generation)
def enc_f(x: float) -> int:
    if x == 0.0:
        return 0
    neg = 1 if x < 0 else 0
    ax = abs(x)
    import math
    m, e = math.frexp(ax)  # ax = m * 2^e, m in [0.5, 1.0)
    bexp = e + 128
    # 24-bit mantissa with biased round
    im = int(m * (1 << 24) + 0.5)
    if im >= (1 << 24):
        im >>= 1
        bexp += 1
    if bexp <= 0:
        return 0
    if bexp > 255:
        bexp = 255
        im = (1 << 24) - 1
    frac = im & 0x7FFFFF
    w0 = (neg << 15) | (bexp << 7) | (frac >> 16)
    w1 = frac & 0xFFFF
    return (w1 << 16) | w0


def enc_d(x: float) -> int:
    if x == 0.0:
        return 0
    neg = 1 if x < 0 else 0
    import math
    m, e = math.frexp(abs(x))
    bexp = e + 128
    im = int(m * (1 << 56) + 0.5)
    if im >= (1 << 56):
        im >>= 1
        bexp += 1
    if bexp <= 0:
        return 0
    if bexp > 255:
        bexp = 255
        im = (1 << 56) - 1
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
    import math
    m, e = math.frexp(abs(x))
    bexp = e + 1024
    im = int(m * (1 << 53) + 0.5)
    if im >= (1 << 53):
        im >>= 1
        bexp += 1
    if bexp <= 0:
        return 0
    if bexp > 2047:
        bexp = 2047
        im = (1 << 53) - 1
    frac = im & ((1 << 52) - 1)
    w0 = (neg << 15) | (bexp << 4) | ((frac >> 48) & 0x0F)
    w1 = (frac >> 32) & 0xFFFF
    w2 = (frac >> 16) & 0xFFFF
    w3 = frac & 0xFFFF
    return (w3 << 48) | (w2 << 32) | (w1 << 16) | w0


def le_bytes(val: int, nbytes: int) -> list[int]:
    return [(val >> (8 * i)) & 0xFF for i in range(nbytes)]


def build_vax_snippet(vec: tuple[int, int, int, int, int, int, int]) -> tuple[list[int], int]:
    """Return (code_bytes_at_0x200, expected_done_pc) with trap handlers at 0x3100/0x3200."""
    op, fmt, a, b, c, fu, iv = vec
    code: list[int] = []

    def emit(*bs: int) -> None:
        code.extend(bs)

    def imm_f(v: int) -> None:
        emit(0x8F, *le_bytes(v & 0xFFFFFFFF, 4))

    def imm_q(v: int) -> None:
        emit(0x8F, *le_bytes(v & 0xFFFFFFFFFFFFFFFF, 8))

    def imm_b(v: int) -> None:
        emit(0x8F, v & 0xFF)

    def imm_w(v: int) -> None:
        emit(0x8F, *le_bytes(v & 0xFFFF, 2))

    def imm_fp(v: int, f: int) -> None:
        if f == FMT_F:
            imm_f(v)
        else:
            imm_q(v)

    # Operand encodings in registers: R2/R3 = res_lo (R2 for F/int, R2:R3 for D/G/EMUL)
    # R4 = res_hi (for EMOD int part or EDIV remainder)
    # We initialize R2..R5 = 0 before running.
    if op in (FOP_ADD, FOP_SUB, FOP_MUL, FOP_DIV):
        base = {FMT_F: 0x40, FMT_D: 0x60, FMT_G: 0x40}[fmt]
        off = {FOP_ADD: 1, FOP_SUB: 3, FOP_MUL: 5, FOP_DIV: 7}[op]
        if fmt == FMT_G:
            emit(0xFD)
        emit(base + off)
        imm_fp(a, fmt)
        imm_fp(b, fmt)
        emit(0x52)  # R2 (or R2:R3)
    elif op == FOP_CMP:
        if fmt == FMT_G:
            emit(0xFD, 0x51)
        elif fmt == FMT_D:
            emit(0x71)
        else:
            emit(0x51)
        imm_fp(a, fmt)
        imm_fp(b, fmt)
    elif op == FOP_TST:
        if fmt == FMT_G:
            emit(0xFD, 0x53)
        elif fmt == FMT_D:
            emit(0x73)
        else:
            emit(0x53)
        imm_fp(a, fmt)
    elif op in (FOP_MOV, FOP_MNEG):
        if fmt == FMT_G:
            emit(0xFD, 0x50 if op == FOP_MOV else 0x52)
        elif fmt == FMT_D:
            emit(0x70 if op == FOP_MOV else 0x72)
        else:
            emit(0x50 if op == FOP_MOV else 0x52)
        imm_fp(a, fmt)
        emit(0x52)
    elif op == FOP_CVTIF:
        sz = c & 3
        if fmt == FMT_G:
            emit(0xFD, 0x4C + sz)  # CVTBG=FD4C, CVTWG=FD4D, CVTLG=FD4E
        elif fmt == FMT_D:
            emit(0x6C + sz)  # CVTBD=6C, CVTWD=6D, CVTLD=6E
        else:
            emit(0x4C + sz)  # CVTBF=4C, CVTWF=4D, CVTLF=4E
        if sz == 0:
            imm_b(a)
        elif sz == 1:
            imm_w(a)
        else:
            imm_f(a)
        emit(0x52)
    elif op == FOP_CVTFI:
        sz = c & 3
        if fmt == FMT_G:
            emit(0xFD, 0x48 + sz)  # CVTGB=FD48, CVTGW=FD49, CVTGL=FD4A
        elif fmt == FMT_D:
            emit(0x68 + sz)  # CVTDB=68, CVTDW=69, CVTDL=6A
        else:
            emit(0x48 + sz)  # CVTFB=48, CVTFW=49, CVTFL=4A
        imm_fp(a, fmt)
        emit(0x52)
    elif op == FOP_CVTRFL:
        if fmt == FMT_G:
            emit(0xFD, 0x4B)
        elif fmt == FMT_D:
            emit(0x6B)
        else:
            emit(0x4B)
        imm_fp(a, fmt)
        emit(0x52)
    elif op == FOP_CVTFF:
        src = c & 3
        if src == FMT_F and fmt == FMT_D:
            emit(0x56)
        elif src == FMT_D and fmt == FMT_F:
            emit(0x76)
        elif src == FMT_F and fmt == FMT_G:
            emit(0xFD, 0x99)
        elif src == FMT_G and fmt == FMT_F:
            emit(0xFD, 0x33)
        else:
            raise ValueError(f"Unsupported CVTFF {src}->{fmt}")
        imm_fp(a, src)
        emit(0x52)
    elif op == FOP_EMOD:
        if fmt == FMT_G:
            emit(0xFD, 0x54)
            imm_q(a)
            imm_w(c)
            imm_q(b)
            emit(0x54, 0x52)  # int -> R4, frac -> R2:R3
        elif fmt == FMT_D:
            emit(0x74)
            imm_q(a)
            imm_b(c)
            imm_q(b)
            emit(0x54, 0x52)
        else:
            emit(0x54)
            imm_f(a)
            imm_b(c)
            imm_f(b)
            emit(0x54, 0x52)
    elif op == FOP_MULL:
        emit(0xC5)  # MULL3
        imm_f(a)
        imm_f(b)
        emit(0x52)
    elif op == FOP_DIVL:
        emit(0xC7)  # DIVL3
        imm_f(a)
        imm_f(b)
        emit(0x52)
    elif op == FOP_EMUL:
        emit(0x7A)  # EMUL
        imm_f(a)
        imm_f(b)
        imm_f(c)
        emit(0x52)
    elif op == FOP_EDIV:
        emit(0x7B)  # EDIV
        imm_f(a)
        imm_q(b)
        emit(0x52, 0x54)  # quo->R2, rem->R4
    else:
        raise ValueError(f"Unknown op {op}")

    # HALT at normal completion
    emit(0x00)
    return code, 0x200 + len(code)


def run_simh_batch(vectors: list[tuple[int, int, int, int, int, int, int]]) -> list[tuple[int, int, int, int]]:
    """Run all vectors inside a single SIMH /usr/bin/vax session for speed."""
    # Place SCB at 0x2000; handler for 0x28 (arith) at 0x3100 = HALT; handler for 0x14 (resop) at 0x3200 = HALT
    # We'll test each snippet at 0x400 + offset? Simpler: reuse 0x200 and use distinct sentinel PCs!
    cmds = [
        "set cpu 16m",
        "dep scbb 2000",
        "dep 2034 3100",
        "dep 2018 3200",
        "dep 3100 00000000",
        "dep 3200 00000000",
    ]
    meta = []
    # To tell which handler ran reliably, use unique handler addresses with HALT:
    # Actually SIMH prints "HALT instruction, PC: XXXXXXXX (HALT)"!
    # Wait earlier dep 2028 3100 jumped to 00000000? Let's put HALT at 0x3100 AND check why earlier jumped to 0!
    # Oh: in MicroVAX/KA655 SIMH, SCB is read from SCBB; let's verify SCBB works by checking PC=3101 or using MTPR!
    # We'll prepend MTPR #0x2000, #17 only once using a tiny setup stub at 0x100:
    # DA 8F 00 20 00 00 11 00  (MTPR #2000, #S_SCBB; HALT)
    cmds.extend([
        "dep -b 100 da", "dep -b 101 8f",
        "dep -b 102 00", "dep -b 103 20", "dep -b 104 00", "dep -b 105 00",
        "dep -b 106 11", "dep -b 107 00",
        "dep pc 100", "dep sp 10000", "dep psl 041f0000", "cont",
    ])
    for idx, vec in enumerate(vectors):
        op, fmt, a, b, c, fu, iv = vec
        code, end_pc = build_vax_snippet(vec)
        meta.append((end_pc, vec))
        # Clear R2..R5 and top of stack [FFF4..FFFC]
        psl = 0x041F0000 | ((1 if fu else 0) << 6) | ((1 if iv else 0) << 5)
        cmds.append("dep r2 0")
        cmds.append("dep r3 0")
        cmds.append("dep r4 0")
        cmds.append("dep fff0 0")
        cmds.append("dep fff4 0")
        cmds.append("dep fff8 0")
        cmds.append("dep fffc 0")
        # Deposit code as longwords (faster and fewer lines than byte deposits)
        padded = code + [0] * ((4 - len(code) % 4) % 4)
        for off in range(0, len(padded), 4):
            w = int.from_bytes(padded[off:off+4], "little")
            cmds.append(f"dep {0x200 + off:x} {w:08x}")
        cmds.append("dep pc 200")
        cmds.append("dep sp 10000")
        cmds.append(f"dep psl {psl:08x}")
        cmds.append("cont")
        cmds.append(f"echo ===VEC {idx}===")
        cmds.append("ex pc")
        cmds.append("ex r2")
        cmds.append("ex r3")
        cmds.append("ex r4")
        cmds.append("ex psl")
        cmds.append("ex fff4")
        cmds.append("ex fffc")

    cmds.append("quit")
    proc = subprocess.run(
        ["/usr/bin/vax"],
        input="\n".join(cmds) + "\n",
        text=True,
        capture_output=True,
        check=True,
    )
    out = proc.stdout
    results: list[tuple[int, int, int, int]] = []
    blocks = out.split("===VEC ")
    if len(blocks) != len(vectors) + 1:
        raise RuntimeError(f"Expected {len(vectors)} SIMH blocks, got {len(blocks)-1}\n{out[:2000]}")

    rx_map = {
        "PC": re.compile(r"\bPC:\s+([0-9A-F]{8})"),
        "R2": re.compile(r"\bR2:\s+([0-9A-F]{8})"),
        "R3": re.compile(r"\bR3:\s+([0-9A-F]{8})"),
        "R4": re.compile(r"\bR4:\s+([0-9A-F]{8})"),
        "PSL": re.compile(r"\bPSL:\s+([0-9A-F]{8})"),
        "FFF4": re.compile(r"\bFFF4:\s+([0-9A-F]{8})"),
        "FFFC": re.compile(r"\bFFFC:\s+([0-9A-F]{8})"),
    }

    for idx, blk in enumerate(blocks[1:]):
        vals = {}
        for k, pat in rx_map.items():
            m = pat.search(blk)
            if not m:
                raise RuntimeError(f"Missing {k} in SIMH block {idx}:\n{blk}")
            vals[k] = int(m.group(1), 16)
        end_pc, vec = meta[idx]
        op, fmt, a, b, c, fu, iv = vec
        pc = vals["PC"]
        r2, r3, r4 = vals["R2"], vals["R3"], vals["R4"]
        psl = vals["PSL"]
        if pc == 0x3201:
            # SCB 0x14 Reserved Operand Fault
            results.append((0, 0, 0, FTRAP_RESOP))
        elif pc == 0x3101:
            code = vals["FFF4"]
            trap_psl = vals["FFFC"]
            # Map VAX arithmetic trap/fault code to dec_78132_pkg trap_code
            if code == 1:
                t = FTRAP_IOVF
                # For trap, architectural result and NZVC were updated before trap!
                res_lo = ((r3 << 32) | r2) if (fmt in (FMT_D, FMT_G) and op not in (FOP_CVTFI, FOP_CVTRFL, FOP_MULL, FOP_DIVL, FOP_EDIV)) or op == FOP_EMUL else r2
                res_hi = r4 if op in (FOP_EMOD, FOP_EDIV) else 0
                results.append((res_lo, res_hi, trap_psl & 0xF, t))
            elif code == 2:
                t = FTRAP_IDIVZ
                results.append((b & (0xFFFFFFFFFFFFFFFF if op == FOP_EDIV else 0xFFFFFFFF), 0, trap_psl & 0xF, t))
            elif code == 8:
                results.append((0, 0, 0, FTRAP_FOVF))
            elif code == 9:
                results.append((0, 0, 0, FTRAP_FDIVZ))
            elif code == 10:
                results.append((0, 0, 0, FTRAP_FUVF))
            else:
                raise RuntimeError(f"Unexpected arith trap code {code} on vec {idx}: {vec}")
        elif pc == end_pc:
            if op in (FOP_CMP, FOP_TST):
                res_lo, res_hi = 0, 0
            elif op == FOP_EMUL:
                res_lo, res_hi = (r3 << 32) | r2, 0
            elif op == FOP_EDIV:
                res_lo, res_hi = r2, r4
            elif op == FOP_EMOD:
                res_lo = ((r3 << 32) | r2) if fmt in (FMT_D, FMT_G) else r2
                res_hi = r4
            elif op in (FOP_CVTFI, FOP_CVTRFL, FOP_MULL, FOP_DIVL):
                res_lo, res_hi = r2, 0
            else:
                res_lo = ((r3 << 32) | r2) if fmt in (FMT_D, FMT_G) else r2
                res_hi = 0
            results.append((res_lo, res_hi, psl & 0xF, FTRAP_NONE))
        else:
            raise RuntimeError(f"Unexpected halt PC={pc:#x} (expected {end_pc:#x}) on vec {idx}: {vec}\n{blk}")

    return results


def build_vectors() -> list[tuple[str, tuple[int, int, int, int, int, int, int]]]:
    vecs: list[tuple[str, tuple[int, int, int, int, int, int, int]]] = []

    def add(name: str, op: int, fmt: int, a: int, b: int = 0, c: int = 0, fu: int = 0, iv: int = 0) -> None:
        vecs.append((name, (op, fmt, a, b, c, fu, iv)))

    # Directed F/D/G arithmetic, compare, test, mov, mneg
    f_vals = [0, enc_f(0.5), enc_f(1.0), enc_f(-1.0), enc_f(3.0), enc_f(-7.25), enc_f(1.5e10), enc_f(1.0 / 3.0), 0x00008000, 0x12340000]
    d_vals = [0, enc_d(0.5), enc_d(1.0), enc_d(-1.0), enc_d(3.141592653589793), enc_d(-1e-12), enc_d(1e20), 0x0000000000008000]
    g_vals = [0, enc_g(0.5), enc_g(1.0), enc_g(-1.0), enc_g(2.718281828459045), enc_g(-1e-100), enc_g(1e100), 0x0000000000008000]

    for fmt, vals, nm in [(FMT_F, f_vals, "F"), (FMT_D, d_vals, "D"), (FMT_G, g_vals, "G")]:
        # Basic + / - / * / /
        add(f"ADD{nm}_1+3", FOP_ADD, fmt, vals[2], vals[4])
        add(f"ADD{nm}_cancel", FOP_ADD, fmt, vals[2], vals[3])
        add(f"ADD{nm}_dirty0", FOP_ADD, fmt, vals[-1], vals[2])
        add(f"ADD{nm}_resop", FOP_ADD, fmt, 0x8000, vals[2])
        add(f"SUB{nm}_3-1", FOP_SUB, fmt, vals[2], vals[4])  # VAX: b - a
        add(f"SUB{nm}_1-3", FOP_SUB, fmt, vals[4], vals[2])
        add(f"MUL{nm}_3*m7", FOP_MUL, fmt, vals[4], vals[5])
        add(f"MUL{nm}_0", FOP_MUL, fmt, 0, vals[4])
        add(f"DIV{nm}_3/1", FOP_DIV, fmt, vals[2], vals[4])
        add(f"DIV{nm}_1/3", FOP_DIV, fmt, vals[4], vals[2])
        add(f"DIV{nm}_by0", FOP_DIV, fmt, 0, vals[2])
        add(f"DIV{nm}_0by0", FOP_DIV, fmt, 0, 0)
        add(f"CMP{nm}_lt", FOP_CMP, fmt, vals[3], vals[2])
        add(f"CMP{nm}_gt", FOP_CMP, fmt, vals[2], vals[3])
        add(f"CMP{nm}_eq", FOP_CMP, fmt, vals[4], vals[4])
        add(f"TST{nm}_neg", FOP_TST, fmt, vals[3])
        add(f"TST{nm}_0", FOP_TST, fmt, 0)
        add(f"TST{nm}_resop", FOP_TST, fmt, 0x8000)
        add(f"MOV{nm}_neg", FOP_MOV, fmt, vals[3])
        add(f"MOV{nm}_dirty0", FOP_MOV, fmt, vals[-1])
        add(f"MNEG{nm}_pos", FOP_MNEG, fmt, vals[4])
        add(f"MNEG{nm}_0", FOP_MNEG, fmt, 0)

    # Overflow & underflow with FU=0 and FU=1
    f_big = enc_f(1e30)
    f_tiny = enc_f(1e-30)
    add("MULF_ovf", FOP_MUL, FMT_F, f_big, f_big)
    add("MULF_uvf_fu0", FOP_MUL, FMT_F, f_tiny, f_tiny, fu=0)
    add("MULF_uvf_fu1", FOP_MUL, FMT_F, f_tiny, f_tiny, fu=1)
    d_big = enc_d(1e30)
    d_tiny = enc_d(1e-30)
    add("MULD_ovf", FOP_MUL, FMT_D, d_big, d_big)
    add("MULD_uvf_fu1", FOP_MUL, FMT_D, d_tiny, d_tiny, fu=1)
    g_big = enc_g(1e200)
    g_tiny = enc_g(1e-200)
    add("MULG_ovf", FOP_MUL, FMT_G, g_big, g_big)
    add("MULG_uvf_fu1", FOP_MUL, FMT_G, g_tiny, g_tiny, fu=1)

    # Rounding tie (half ULP away from zero) checks
    # 1.0 + 2^-24 (exact half ULP for F): 1.0 has w0=0x4080, add 2^-24 (w0=0x3480) -> rounds UP to 0x4081!
    add("ADDF_tie_pos", FOP_ADD, FMT_F, enc_f(1.0), enc_f(2.0 ** -24))
    add("ADDF_tie_neg", FOP_ADD, FMT_F, enc_f(-1.0), enc_f(-(2.0 ** -24)))
    add("ADDD_tie_pos", FOP_ADD, FMT_D, enc_d(1.0), enc_d(2.0 ** -56))
    add("ADDG_tie_pos", FOP_ADD, FMT_G, enc_g(1.0), enc_g(2.0 ** -53))
    # Huge exp diff
    add("ADDF_hugediff", FOP_ADD, FMT_F, enc_f(1.0), enc_f(2.0 ** -30))
    add("SUBF_hugediff", FOP_SUB, FMT_F, enc_f(2.0 ** -30), enc_f(1.0))

    # Conversions
    for fmt, nm in [(FMT_F, "F"), (FMT_D, "D"), (FMT_G, "G")]:
        add(f"CVTB{nm}_m5", FOP_CVTIF, fmt, 0xFB, c=0)
        add(f"CVTW{nm}_32767", FOP_CVTIF, fmt, 32767, c=1)
        add(f"CVTL{nm}_min", FOP_CVTIF, fmt, 0x80000000, c=2)
        add(f"CVTL{nm}_0", FOP_CVTIF, fmt, 0, c=2)

    add("CVTFB_127", FOP_CVTFI, FMT_F, enc_f(127.9), c=0)
    add("CVTFB_ovf", FOP_CVTFI, FMT_F, enc_f(200.5), c=0, iv=0)
    add("CVTFB_ovf_iv", FOP_CVTFI, FMT_F, enc_f(200.5), c=0, iv=1)
    add("CVTFW_neg", FOP_CVTFI, FMT_F, enc_f(-32768.7), c=1)
    add("CVTFL_big1", FOP_CVTFI, FMT_F, 0x12345220, c=2)
    add("CVTFL_big2", FOP_CVTFI, FMT_F, 0x56785980, c=2)
    add("CVTFL_big3", FOP_CVTFI, FMT_F, 0x00005C80, c=2)
    add("CVTRFL_half_pos", FOP_CVTRFL, FMT_F, enc_f(2.5))
    add("CVTRFL_half_neg", FOP_CVTRFL, FMT_F, enc_f(-2.5))
    add("CVTRFL_0_5", FOP_CVTRFL, FMT_F, enc_f(0.5))
    add("CVTRFL_m0_5", FOP_CVTRFL, FMT_F, enc_f(-0.5))
    add("CVTRDL_half_pos", FOP_CVTRFL, FMT_D, enc_d(123.5))
    add("CVTRGL_half_neg", FOP_CVTRFL, FMT_G, enc_g(-999.5))
    add("CVTFD", FOP_CVTFF, FMT_D, enc_f(3.1415927), c=FMT_F)
    add("CVTDF", FOP_CVTFF, FMT_F, enc_d(3.141592653589793), c=FMT_D)
    add("CVTFG", FOP_CVTFF, FMT_G, enc_f(-1.75), c=FMT_F)
    add("CVTGF", FOP_CVTFF, FMT_F, enc_g(1e30), c=FMT_G)
    add("CVTGF_ovf", FOP_CVTFF, FMT_F, enc_g(1e100), c=FMT_G)
    add("CVTGF_uvf", FOP_CVTFF, FMT_F, enc_g(1e-100), c=FMT_G, fu=1)

    # EMODF/D/G
    add("EMODF_basic", FOP_EMOD, FMT_F, enc_f(1.0), enc_f(3.0), c=0x80)
    add("EMODF_neg", FOP_EMOD, FMT_F, enc_f(-2.5), enc_f(1.25), c=0x37)
    add("EMODF_ovf", FOP_EMOD, FMT_F, 0x00005480, enc_f(1.0), c=0)
    add("EMODD_basic", FOP_EMOD, FMT_D, enc_d(3.141592653589793), enc_d(2.0), c=0xAA)
    add("EMODG_basic", FOP_EMOD, FMT_G, enc_g(1.0), enc_g(3.0), c=0x0400)
    add("EMODG_rx_hi", FOP_EMOD, FMT_G, enc_g(1.0), enc_g(3.0), c=0x8000)

    # Integer coprocessor ops
    add("MULL_ok", FOP_MULL, FMT_F, 12345, -678)
    add("MULL_ovf", FOP_MULL, FMT_F, 0x10000, 0x10000, iv=0)
    add("MULL_ovf_iv", FOP_MULL, FMT_F, 0x10000, 0x10000, iv=1)
    add("DIVL_ok", FOP_DIVL, FMT_F, 7, -23)  # VAX: b / a = -23 / 7 = -3
    add("DIVL_min_m1", FOP_DIVL, FMT_F, 0xFFFFFFFF, 0x80000000, iv=0)
    add("DIVL_by0", FOP_DIVL, FMT_F, 0, 42, iv=1)
    add("EMUL_pos", FOP_EMUL, FMT_F, 0x7FFFFFFF, 0x7FFFFFFF, 100)
    add("EMUL_neg", FOP_EMUL, FMT_F, 0x80000000, 3, 0xFFFFFFFF)
    add("EDIV_pos", FOP_EDIV, FMT_F, 7, 100)
    add("EDIV_neg", FOP_EDIV, FMT_F, 7, (-100) & 0xFFFFFFFFFFFFFFFF)
    add("EDIV_neg_div", FOP_EDIV, FMT_F, (-7) & 0xFFFFFFFF, (-100) & 0xFFFFFFFFFFFFFFFF)
    add("EDIV_ovf", FOP_EDIV, FMT_F, 1, 0x0000000100000000, iv=0)
    add("EDIV_by0", FOP_EDIV, FMT_F, 0, 12345, iv=1)

    # 300+ deterministic random vectors
    rng = random.Random(78132)
    def rand_f() -> int:
        exp = rng.randint(100, 160)
        sign = rng.randint(0, 1)
        frac = rng.randint(0, (1 << 23) - 1)
        w0 = (sign << 15) | (exp << 7) | (frac >> 16)
        w1 = frac & 0xFFFF
        return (w1 << 16) | w0

    def rand_d() -> int:
        exp = rng.randint(100, 160)
        sign = rng.randint(0, 1)
        frac = rng.randint(0, (1 << 55) - 1)
        w0 = (sign << 15) | (exp << 7) | ((frac >> 48) & 0x7F)
        return ((frac & 0xFFFF) << 48) | (((frac >> 16) & 0xFFFF) << 32) | (((frac >> 32) & 0xFFFF) << 16) | w0

    def rand_g() -> int:
        exp = rng.randint(990, 1060)
        sign = rng.randint(0, 1)
        frac = rng.randint(0, (1 << 52) - 1)
        w0 = (sign << 15) | (exp << 4) | ((frac >> 48) & 0x0F)
        return ((frac & 0xFFFF) << 48) | (((frac >> 16) & 0xFFFF) << 32) | (((frac >> 32) & 0xFFFF) << 16) | w0

    for i in range(300):
        choice = i % 10
        if choice < 2:
            op = rng.choice([FOP_ADD, FOP_SUB, FOP_MUL, FOP_DIV, FOP_CMP])
            add(f"RND_F_{i}", op, FMT_F, rand_f(), rand_f())
        elif choice < 4:
            op = rng.choice([FOP_ADD, FOP_SUB, FOP_MUL, FOP_DIV, FOP_CMP])
            add(f"RND_D_{i}", op, FMT_D, rand_d(), rand_d())
        elif choice < 6:
            op = rng.choice([FOP_ADD, FOP_SUB, FOP_MUL, FOP_DIV, FOP_CMP])
            add(f"RND_G_{i}", op, FMT_G, rand_g(), rand_g())
        elif choice == 6:
            fmt = rng.choice([FMT_F, FMT_D, FMT_G])
            rf = {FMT_F: rand_f, FMT_D: rand_d, FMT_G: rand_g}[fmt]
            add(f"RND_CVTFI_{i}", rng.choice([FOP_CVTFI, FOP_CVTRFL]), fmt, rf(), c=rng.choice([0, 1, 2]))
        elif choice == 7:
            fmt = rng.choice([FMT_F, FMT_D, FMT_G])
            add(f"RND_CVTIF_{i}", FOP_CVTIF, fmt, rng.getrandbits(32), c=rng.choice([0, 1, 2]))
        elif choice == 8:
            pair = rng.choice([(FMT_F, FMT_D), (FMT_D, FMT_F), (FMT_F, FMT_G), (FMT_G, FMT_F)])
            rf = {FMT_F: rand_f, FMT_D: rand_d, FMT_G: rand_g}[pair[0]]
            add(f"RND_CVTFF_{i}", FOP_CVTFF, pair[1], rf(), c=pair[0])
        else:
            iop = rng.choice([FOP_MULL, FOP_DIVL, FOP_EMUL, FOP_EDIV])
            a = rng.getrandbits(32)
            if iop in (FOP_DIVL, FOP_EDIV) and a == 0:
                a = 1
            b = rng.getrandbits(64 if iop == FOP_EDIV else 32)
            c = rng.getrandbits(32) if iop == FOP_EMUL else 0
            add(f"RND_INT_{i}", iop, FMT_F, a, b, c)

    return vecs


def run_verilator(vectors: list[tuple[int, int, int, int, int, int, int]]) -> list[tuple[int, int, int, int]]:
    WORK_DIR.mkdir(parents=True, exist_ok=True)
    vec_file = WORK_DIR / "fpu_vecs.hex"
    out_file = WORK_DIR / "fpu_resp.hex"
    with vec_file.open("w") as f:
        for op, fmt, a, b, c, fu, iv in vectors:
            f.write(f"{op:x} {fmt:x} {a & 0xFFFFFFFFFFFFFFFF:016x} {b & 0xFFFFFFFFFFFFFFFF:016x} {c & 0xFFFFFFFF:08x} {fu:x} {iv:x}\n")

    srcs = [
        "design/dec_vax/microvax_78132/src/dec_78132_pkg.sv",
        "design/dec_vax/microvax_78132/src/dec_78132_addsub.sv",
        "design/dec_vax/microvax_78132/src/dec_78132_muldiv.sv",
        "design/dec_vax/microvax_78132/src/dec_78132_cvt.sv",
        "design/dec_vax/microvax_78132/src/dec_78132.sv",
        "design/dec_vax/microvax_78132/tb/tb_dec_78132.sv",
    ]
    obj_rel = "design/dec_vax/microvax_78132/work/obj_dir"
    vec_rel = "design/dec_vax/microvax_78132/work/fpu_vecs.hex"
    out_rel = "design/dec_vax/microvax_78132/work/fpu_resp.hex"

    build_and_run = (
        f"verilator --binary -j 0 --top-module tb_dec_78132 -Mdir {obj_rel} "
        + " ".join(srcs)
        + f" && ./{obj_rel}/Vtb_dec_78132 +vec={vec_rel} +out={out_rel}"
    )
    if shutil.which("verilator"):
        subprocess.run(["bash", "-c", build_and_run], cwd=ROOT, check=True)
    else:
        subprocess.run(
            ["docker", "run", "--rm", "-v", f"{ROOT}:/workspace", "-w", "/workspace",
             DOCKER_IMG, "bash", "-c", build_and_run],
            check=True,
        )

    res = []
    for line in out_file.read_text().splitlines():
        if not line.strip():
            continue
        rlo, rhi, cc, tr = line.split()
        res.append((int(rlo, 16), int(rhi, 16), int(cc, 16), int(tr, 16)))
    return res


def main() -> int:
    named = build_vectors()
    names = [n for n, _ in named]
    vecs = [v for _, v in named]
    print(f"Running {len(vecs)} vectors on SIMH /usr/bin/vax ...")
    simh_res = run_simh_batch(vecs)
    print(f"Running {len(vecs)} vectors on Verilator Vtb_dec_78132 ...")
    rtl_res = run_verilator(vecs)

    mismatches = 0
    for idx, (nm, v, s, r) in enumerate(zip(names, vecs, simh_res, rtl_res)):
        if s != r:
            mismatches += 1
            if mismatches <= 25:
                print(
                    f"MISMATCH [{idx}] {nm} vec={tuple(hex(x) for x in v)}\n"
                    f"  SIMH: res_lo={s[0]:016x} res_hi={s[1]:08x} cc={s[2]:04b} trap={s[3]}\n"
                    f"  RTL : res_lo={r[0]:016x} res_hi={r[1]:08x} cc={r[2]:04b} trap={r[3]}"
                )

    print(f"Summary: {len(vecs) - mismatches}/{len(vecs)} exact matches, {mismatches} mismatches")
    return 0 if mismatches == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
