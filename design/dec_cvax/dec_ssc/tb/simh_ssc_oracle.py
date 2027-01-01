#!/usr/bin/env python3
"""Compare tb_dec_ssc against host SIMH /usr/bin/vax V3.8-1 (KA655)."""
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

DESIGN_DIR = Path(__file__).resolve().parent.parent
SIM_BIN = DESIGN_DIR / "work" / "obj_dir" / "Vtb_dec_ssc"
SIMH_BIN = "/usr/bin/vax"


def run_vax_code(code: bytes) -> dict[str, int]:
    """Assemble/deposit raw VAX bytes at 0x200, execute until HALT, return R0-R11."""
    lines = ["set cpu 16m", "set cpu idle"]
    for i, b in enumerate(code):
        lines.append(f"d -b {0x200 + i:x} {b:02x}")
    lines.append("run 200")
    for r in range(12):
        lines.append(f"ex r{r}")
    lines.append("q")
    script = "\n".join(lines) + "\n"
    res = subprocess.run(
        [SIMH_BIN],
        input=script,
        text=True,
        capture_output=True,
        timeout=15,
    )
    out = res.stdout + res.stderr
    regs: dict[str, int] = {}
    for m in re.finditer(r"R(\d+):\s+([0-9A-Fa-f]+)", out):
        regs[f"R{m.group(1)}"] = int(m.group(2), 16)
    if len(regs) < 12:
        raise RuntimeError(f"SIMH failed to return R0-R11:\n{out}")
    return regs


def movl_imm_abs(val: int, addr: int) -> bytes:
    return bytes([0xD0, 0x8F]) + struct.pack("<I", val) + bytes([0x9F]) + struct.pack("<I", addr)


def movl_abs_reg(addr: int, reg: int) -> bytes:
    return bytes([0xD0, 0x9F]) + struct.pack("<I", addr) + bytes([0x50 + reg])


def mfpr_imm_reg(ipr: int, reg: int) -> bytes:
    return bytes([0xDB, 0x8F]) + struct.pack("<I", ipr) + bytes([0x50 + reg])


def probe_simh() -> dict[str, int]:
    exp: dict[str, int] = {}

    # Batch 1: Reset values
    code = (
        movl_abs_reg(0x20140000, 0)
        + movl_abs_reg(0x20140010, 1)
        + movl_abs_reg(0x20140020, 2)
        + movl_abs_reg(0x20140030, 3)
        + movl_abs_reg(0x20140100, 4)
        + movl_abs_reg(0x2014010C, 5)
        + movl_abs_reg(0x20140110, 6)
        + movl_abs_reg(0x2014011C, 7)
        + movl_abs_reg(0x20140130, 8)
        + movl_abs_reg(0x20140134, 9)
        + movl_abs_reg(0x20140140, 10)
        + movl_abs_reg(0x20140144, 11)
        + b"\x00"
    )
    r = run_vax_code(code)
    exp.update({
        "SSCBR_RST": r["R0"], "SSCCR_RST": r["R1"], "BTO_RST": r["R2"], "LED_RST": r["R3"],
        "TCR0_RST": r["R4"], "TIVR0_RST": r["R5"], "TCR1_RST": r["R6"], "TIVR1_RST": r["R7"],
        "AD0MAT_RST": r["R8"], "AD0MSK_RST": r["R9"], "AD1MAT_RST": r["R10"], "AD1MSK_RST": r["R11"],
    })

    # Batch 2: Console IPR resets + SSCCR BTL W1C + Masks
    code = (
        mfpr_imm_reg(32, 0)  # RXCS
        + mfpr_imm_reg(34, 1)  # TXCS
        + movl_imm_abs(0x00000000, 0x20140010)
        + movl_abs_reg(0x20140010, 2)  # BTL stays 1
        + movl_imm_abs(0xFFFFFFFF, 0x20140010)
        + movl_abs_reg(0x20140010, 3)  # SSCCR_MSK
        + movl_imm_abs(0xFFFFFFFF, 0x20140020)
        + movl_abs_reg(0x20140020, 4)  # BTO_MSK
        + movl_imm_abs(0xFFFFFFFF, 0x20140030)
        + movl_abs_reg(0x20140030, 5)  # LED_MSK
        + movl_imm_abs(0xFFFFFFFF, 0x20140100)
        + movl_abs_reg(0x20140100, 6)  # TCR0_MSK
        + movl_imm_abs(0xFFFFFFFF, 0x2014010C)
        + movl_abs_reg(0x2014010C, 7)  # TIVR0_MSK
        + movl_imm_abs(0xFFFFFFFF, 0x20140110)
        + movl_abs_reg(0x20140110, 8)  # TCR1_MSK
        + movl_imm_abs(0xFFFFFFFF, 0x2014011C)
        + movl_abs_reg(0x2014011C, 9)  # TIVR1_MSK
        + movl_imm_abs(0xFFFFFFFF, 0x20140130)
        + movl_abs_reg(0x20140130, 10)  # AD0MAT_MSK
        + movl_imm_abs(0xFFFFFFFF, 0x20140134)
        + movl_abs_reg(0x20140134, 11)  # AD0MSK_MSK
        + b"\x00"
    )
    r = run_vax_code(code)
    exp.update({
        "RXCS_RST": r["R0"], "TXCS_RST": r["R1"],
        "SSCCR_BTL_KEEP": r["R2"], "SSCCR_MSK": r["R3"],
        "BTO_MSK": r["R4"], "LED_MSK": r["R5"],
        "TCR0_MSK": r["R6"], "TIVR0_MSK": r["R7"],
        "TCR1_MSK": r["R8"], "TIVR1_MSK": r["R9"],
        "AD0MAT_MSK": r["R10"], "AD0MSK_MSK": r["R11"],
    })

    # Batch 3: AD1 masks + SSCBR mask + Timer 0 sequence
    code = (
        movl_imm_abs(0xFFFFFFFF, 0x20140140)
        + movl_abs_reg(0x20140140, 0)
        + movl_imm_abs(0xFFFFFFFF, 0x20140144)
        + movl_abs_reg(0x20140144, 1)
        + movl_imm_abs(0xFFFFFFFF, 0x20140000)
        + movl_abs_reg(0x20140000, 2)  # SIMH reads back SSCBR mask at 20140000
        + b"\x00"
    )
    r = run_vax_code(code)
    exp.update({"AD1MAT_MSK": r["R0"], "AD1MSK_MSK": r["R1"], "SSCBR_MSK": r["R2"]})

    # Batch 4: Timer 0 XFR/SGL/overflow/ERR/W1C
    code = (
        movl_imm_abs(0xFFFFFFFE, 0x20140108)
        + movl_imm_abs(0x00000010, 0x20140100)  # XFR
        + movl_abs_reg(0x20140104, 0)
        + movl_imm_abs(0x00000020, 0x20140100)  # SGL 1
        + movl_abs_reg(0x20140104, 1)
        + movl_abs_reg(0x20140100, 2)
        + movl_imm_abs(0x00000020, 0x20140100)  # SGL 2 (overflow 1)
        + movl_abs_reg(0x20140104, 3)
        + movl_abs_reg(0x20140100, 4)
        + movl_imm_abs(0x00000020, 0x20140100)  # SGL 3
        + movl_imm_abs(0x00000020, 0x20140100)  # SGL 4 (overflow 2 -> ERR)
        + movl_abs_reg(0x20140100, 5)
        + movl_imm_abs(0x80000080, 0x20140100)  # W1C ERR+INT
        + movl_abs_reg(0x20140100, 6)
        + b"\x00"
    )
    r = run_vax_code(code)
    exp.update({
        "T0_TIR_XFR": r["R0"], "T0_TIR_SGL1": r["R1"], "T0_TCR_SGL1": r["R2"],
        "T0_TIR_OVF1": r["R3"], "T0_TCR_OVF1": r["R4"], "T0_TCR_OVF2": r["R5"],
        "T0_TCR_CLR": r["R6"],
    })

    # Batch 5: Timer 0 STP, Timer 1 overflow, NVRAM R/W
    code = (
        movl_imm_abs(0xFFFFFFFF, 0x20140108)
        + movl_imm_abs(0x00000014, 0x20140100)  # XFR+STP
        + movl_imm_abs(0x00000024, 0x20140100)  # SGL+STP
        + movl_abs_reg(0x20140104, 0)
        + movl_abs_reg(0x20140100, 1)
        + movl_imm_abs(0xFFFFFFFE, 0x20140118)
        + movl_imm_abs(0x00000010, 0x20140110)
        + movl_imm_abs(0x00000020, 0x20140110)
        + movl_imm_abs(0x00000020, 0x20140110)
        + movl_abs_reg(0x20140114, 2)
        + movl_abs_reg(0x20140110, 3)
        + movl_imm_abs(0xDEADBEEF, 0x20140400)
        + movl_imm_abs(0x12345678, 0x20140404)
        + movl_imm_abs(0xA5A55A5A, 0x201407FC)
        + movl_abs_reg(0x20140400, 4)
        + movl_abs_reg(0x20140404, 5)
        + movl_abs_reg(0x201407FC, 6)
        + b"\x00"
    )
    r = run_vax_code(code)
    exp.update({
        "T0_STP_TIR": r["R0"], "T0_STP_TCR": r["R1"],
        "T1_TIR_OVF1": r["R2"], "T1_TCR_OVF1": r["R3"],
        "NVR_0": r["R4"], "NVR_4": r["R5"], "NVR_7FC": r["R6"],
    })
    return exp


def main() -> int:
    if not os.path.exists(SIMH_BIN):
        print(f"ERROR: host SIMH binary {SIMH_BIN} not found", file=sys.stderr)
        return 1
    if not SIM_BIN.exists():
        print(f"ERROR: simulation binary {SIM_BIN} not found", file=sys.stderr)
        return 1

    simh_exp = probe_simh()
    sim_res = subprocess.run([str(SIM_BIN)], text=True, capture_output=True)
    if sim_res.returncode != 0:
        print(sim_res.stdout + sim_res.stderr, file=sys.stderr)
        return sim_res.returncode

    got: dict[str, int] = {}
    for line in sim_res.stdout.splitlines():
        m = re.match(r"DIFF\s+([A-Z0-9_]+)=([0-9a-fA-F]+)", line.strip())
        if m:
            got[m.group(1)] = int(m.group(2), 16)

    mismatches = 0
    for key, exp_val in simh_exp.items():
        if key not in got:
            print(f"MISSING in RTL: {key}")
            mismatches += 1
        elif got[key] != exp_val:
            print(f"MISMATCH {key}: rtl=0x{got[key]:08x} simh=0x{exp_val:08x}")
            mismatches += 1

    print(f"SUMMARY: {len(simh_exp) - mismatches}/{len(simh_exp)} SIMH KA655 checks matched, {mismatches} mismatches (+ directed RTL passed)")
    return 0 if mismatches == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
