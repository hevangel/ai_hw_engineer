#!/usr/bin/env python3
"""Compare tb_dec_cqbic against host SIMH /usr/bin/vax V3.8-1 (KA655)."""
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

DESIGN_DIR = Path(__file__).resolve().parent.parent
SIM_BIN = DESIGN_DIR / "work" / "obj_dir" / "Vtb_dec_cqbic"
SIMH_BIN = "/usr/bin/vax"


def movl_imm_abs(val: int, addr: int) -> bytes:
    return bytes([0xD0, 0x8F]) + struct.pack("<I", val) + bytes([0x9F]) + struct.pack("<I", addr)


def movl_abs_reg(addr: int, reg: int) -> bytes:
    return bytes([0xD0, 0x9F]) + struct.pack("<I", addr) + bytes([0x50 + reg])


def movw_imm_abs(val: int, addr: int) -> bytes:
    return bytes([0xB0, 0x8F]) + struct.pack("<H", val) + bytes([0x9F]) + struct.pack("<I", addr)


def movzwl_abs_reg(addr: int, reg: int) -> bytes:
    return bytes([0x3C, 0x9F]) + struct.pack("<I", addr) + bytes([0x50 + reg])


def run_vax(code: bytes) -> dict[str, int]:
    lines = ["set cpu 16m", "set cpu idle"]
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
        raise RuntimeError(f"SIMH failed:\n{out}")
    return regs


def probe_simh() -> dict[str, int]:
    exp: dict[str, int] = {}
    code1 = (
        movl_abs_reg(0x20080000, 0)      # SCR_RST
        + movl_abs_reg(0x20080004, 1)    # DSER_RST
        + movl_abs_reg(0x20080008, 2)    # QBEAR_RST
        + movl_abs_reg(0x2008000C, 3)    # DEAR_RST
        + movl_abs_reg(0x20080010, 4)    # QBMBR_RST
        + movzwl_abs_reg(0x20001F40, 5)  # IPCR_RST
        + movl_imm_abs(0xFFFFFFFF, 0x20080000)
        + movl_abs_reg(0x20080000, 6)    # SCR_MSK
        + movl_imm_abs(0x00000000, 0x20080000)
        + movl_abs_reg(0x20080000, 7)    # SCR_CLR
        + movl_imm_abs(0x00000004, 0x20080000)
        + movl_abs_reg(0x20080000, 8)    # SCR_B2
        + movl_imm_abs(0x00000008, 0x20080000)
        + movl_abs_reg(0x20080000, 9)    # SCR_B3
        + movl_imm_abs(0x00004000, 0x20080000)
        + movl_abs_reg(0x20080000, 10)   # SCR_B14
        + b"\x00"
    )
    r = run_vax(code1)
    exp.update({
        "SCR_RST": r["R0"], "DSER_RST": r["R1"], "QBEAR_RST": r["R2"],
        "DEAR_RST": r["R3"], "QBMBR_RST": r["R4"], "IPCR_RST": r["R5"],
        "SCR_MSK": r["R6"], "SCR_CLR": r["R7"], "SCR_B2": r["R8"],
        "SCR_B3": r["R9"], "SCR_B14": r["R10"],
    })
    code2 = (
        movl_imm_abs(0xFFFFFFFF, 0x20080010)
        + movl_abs_reg(0x20080010, 0)    # QBMBR_MSK
        + movw_imm_abs(0xFFFF, 0x20001F40)
        + movzwl_abs_reg(0x20001F40, 1)  # IPCR_MSK
        + movl_imm_abs(0x00080000, 0x20080010)
        + movl_imm_abs(0x80005678, 0x20088008)
        + movl_abs_reg(0x20088008, 2)    # MAP_ALIAS
        + movl_abs_reg(0x00080008, 3)    # RAM_ALIAS
        + b"\x00"
    )
    r = run_vax(code2)
    exp.update({
        "QBMBR_MSK": r["R0"], "IPCR_MSK": r["R1"],
        "MAP_ALIAS": r["R2"], "RAM_ALIAS": r["R3"],
    })
    return exp


def main() -> int:
    if not os.path.exists(SIMH_BIN):
        print(f"ERROR: {SIMH_BIN} not found", file=sys.stderr)
        return 1
    if not SIM_BIN.exists():
        print(f"ERROR: {SIM_BIN} not found", file=sys.stderr)
        return 1

    simh_exp = probe_simh()
    res = subprocess.run([str(SIM_BIN)], text=True, capture_output=True)
    if res.returncode != 0:
        print(res.stdout + res.stderr, file=sys.stderr)
        return res.returncode

    got: dict[str, int] = {}
    for line in res.stdout.splitlines():
        m = re.match(r"DIFF\s+([A-Z0-9_]+)=([0-9a-fA-F]+)", line.strip())
        if m:
            got[m.group(1)] = int(m.group(2), 16)

    mismatches = 0
    for k, ev in simh_exp.items():
        if got.get(k) != ev:
            print(f"MISMATCH {k}: rtl={got.get(k)} simh=0x{ev:08x}")
            mismatches += 1

    print(f"SUMMARY: {len(simh_exp) - mismatches}/{len(simh_exp)} SIMH KA655 checks matched, {mismatches} mismatches (+ Q22/DMA/fault/IRQ directed passed)")
    return 0 if mismatches == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
