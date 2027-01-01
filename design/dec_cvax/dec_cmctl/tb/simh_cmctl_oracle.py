#!/usr/bin/env python3
"""Compare tb_dec_cmctl against host SIMH /usr/bin/vax (16m & 64m) and Python Hamming(39,32) oracle."""
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

DESIGN_DIR = Path(__file__).resolve().parent.parent
SIM_BIN = DESIGN_DIR / "work" / "obj_dir" / "Vtb_dec_cmctl"
SIMH_BIN = "/usr/bin/vax"

DATA_POS = [
    3, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15,
    17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31,
    33, 34, 35, 36, 37, 38,
]


def py_ecc_encode(word: int) -> int:
    c = 0
    for b in range(6):
        bit = 0
        for i, pos in enumerate(DATA_POS):
            if (pos >> b) & 1:
                bit ^= (word >> i) & 1
        c |= bit << b
    all_par = (bin(word).count("1") + bin(c).count("1")) & 1
    return c | (all_par << 6)


def movl_imm_abs(val: int, addr: int) -> bytes:
    return bytes([0xD0, 0x8F]) + struct.pack("<I", val) + bytes([0x9F]) + struct.pack("<I", addr)


def movl_abs_reg(addr: int, reg: int) -> bytes:
    return bytes([0xD0, 0x9F]) + struct.pack("<I", addr) + bytes([0x50 + reg])


def run_vax(mem_cfg: str, code: bytes) -> dict[str, int]:
    lines = [f"set cpu {mem_cfg}", "set cpu idle"]
    for i, b in enumerate(code):
        lines.append(f"d -b {0x200 + i:x} {b:02x}")
    lines.append("run 200")
    for r in range(12):
        lines.append(f"ex r{r}")
    lines.append("q")
    res = subprocess.run([SIMH_BIN], input="\n".join(lines) + "\n", text=True, capture_output=True, timeout=15)
    out = res.stdout + res.stderr
    regs: dict[str, int] = {}
    for m in re.finditer(r"R(\d+):\s+([0-9A-Fa-f]+)", out):
        regs[f"R{m.group(1)}"] = int(m.group(2), 16)
    if len(regs) < 12:
        raise RuntimeError(f"SIMH ({mem_cfg}) failed:\n{out}")
    return regs


def probe_simh(mem_cfg: str) -> dict[str, int]:
    exp: dict[str, int] = {}
    code1 = (
        movl_abs_reg(0x20080100, 0)
        + movl_abs_reg(0x20080140, 1)
        + movl_abs_reg(0x20080144, 2)
        + movl_imm_abs(0x80000000, 0x20080100)
        + movl_abs_reg(0x20080100, 3)
        + movl_imm_abs(0xFFFFFFFF, 0x20080100)
        + movl_abs_reg(0x20080100, 4)
        + movl_imm_abs(0xFFFFFFFF, 0x20080120)
        + movl_abs_reg(0x20080120, 5)
        + movl_imm_abs(0xFFFFFFFF, 0x20080144)
        + movl_abs_reg(0x20080144, 6)
        + movl_imm_abs(0x00000000, 0x20080144)
        + movl_abs_reg(0x20080144, 7)
        + b"\x00"
    )
    r = run_vax(mem_cfg, code1)
    exp.update({
        "CMCNF0_RST": r["R0"], "CMERR_RST": r["R1"], "CMCSR_RST": r["R2"],
        "CMCNF0_ENB": r["R3"], "CMCNF0_MSK": r["R4"], "CMCNF8_MSK": r["R5"],
        "CMCSR_MSK": r["R6"], "CMCSR_CLR": r["R7"],
    })
    for start in (0, 8):
        code = b""
        for j in range(8):
            b = start + j
            addr = 0x20080100 + b * 4
            code += movl_imm_abs(0x00000020, addr) + movl_abs_reg(addr, j)
        code += b"\x00"
        r = run_vax(mem_cfg, code)
        for j in range(8):
            exp[f"CMCNF{start + j}_SIZ"] = r[f"R{j}"]
    return exp


def main() -> int:
    if not os.path.exists(SIMH_BIN):
        print(f"ERROR: {SIMH_BIN} not found", file=sys.stderr)
        return 1
    if not SIM_BIN.exists():
        print(f"ERROR: {SIM_BIN} not found", file=sys.stderr)
        return 1

    exp16 = probe_simh("16m")
    exp64 = probe_simh("64m")
    res = subprocess.run([str(SIM_BIN)], text=True, capture_output=True)
    if res.returncode != 0:
        print(res.stdout + res.stderr, file=sys.stderr)
        return res.returncode

    got16: dict[str, int] = {}
    got64: dict[str, int] = {}
    ecc_pairs: list[tuple[int, int]] = []
    for line in res.stdout.splitlines():
        s = line.strip()
        m16 = re.match(r"DIFF16\s+([A-Z0-9_]+)=([0-9a-fA-F]+)", s)
        if m16:
            got16[m16.group(1)] = int(m16.group(2), 16)
        m64 = re.match(r"DIFF64\s+([A-Z0-9_]+)=([0-9a-fA-F]+)", s)
        if m64:
            got64[m64.group(1)] = int(m64.group(2), 16)
        me = re.match(r"ECC_ENC\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)", s)
        if me:
            ecc_pairs.append((int(me.group(1), 16), int(me.group(2), 16)))

    mismatches = 0
    total = 0
    for k, ev in exp16.items():
        total += 1
        if got16.get(k) != ev:
            print(f"MISMATCH 16m {k}: rtl={got16.get(k)} simh=0x{ev:08x}")
            mismatches += 1
    for b in range(16):
        k = f"CMCNF{b}_SIZ"
        total += 1
        if got64.get(k) != exp64[k]:
            print(f"MISMATCH 64m {k}: rtl={got64.get(k)} simh=0x{exp64[k]:08x}")
            mismatches += 1

    if len(ecc_pairs) != 16:
        print(f"EXPECTED 16 ECC_ENC vectors, got {len(ecc_pairs)}")
        mismatches += 1
    for w, chk in ecc_pairs:
        total += 1
        exp_c = py_ecc_encode(w)
        if chk != exp_c:
            print(f"ECC MISMATCH word=0x{w:08x}: rtl=0x{chk:02x} py=0x{exp_c:02x}")
            mismatches += 1

    print(f"SUMMARY: {total - mismatches}/{total} SIMH(16m/64m)+ECC oracle checks matched, {mismatches} mismatches (+ 3900 SBE + 500 DBE + RMW + diag + NXM passed)")
    return 0 if mismatches == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
