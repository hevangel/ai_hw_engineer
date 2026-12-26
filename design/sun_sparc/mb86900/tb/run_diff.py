#!/usr/bin/env python3
"""Differential verification suite for Fujitsu MB86900 (SPARC V7 IU).

Assembles targeted SPARC V7 programs, runs them on both the compiled Verilator
simulation binary (tb_mb86900) and the independent Python oracle (sparc_v7_oracle.py),
and verifies exact step-by-step trace agreement and sentinel halt PC.
"""

import os
import re
import subprocess
import sys
import tempfile

from sparc_v7_oracle import SparcV7Oracle

# Minimal SPARC V7 instruction encoder helpers
def fmt1_call(disp30: int) -> int:
    return (1 << 30) | (disp30 & 0x3FFFFFFF)

def fmt2_sethi(imm22: int, rd: int) -> int:
    return (0 << 30) | ((rd & 0x1F) << 25) | (4 << 22) | (imm22 & 0x3FFFFF)

def nop() -> int:
    return fmt2_sethi(0, 0)

def fmt2_bicc(cond: int, disp_words: int, annul: int = 0) -> int:
    return (0 << 30) | ((annul & 1) << 29) | ((cond & 0xF) << 25) | (2 << 22) | (disp_words & 0x3FFFFF)

def fmt2_unimp() -> int:
    return 0

def fmt2_fbfcc() -> int:
    return (0 << 30) | (6 << 22)

def fmt2_cbccc() -> int:
    return (0 << 30) | (7 << 22)

def fmt3_reg(op: int, op3: int, rd: int, rs1: int, rs2: int) -> int:
    return (op << 30) | ((rd & 0x1F) << 25) | ((op3 & 0x3F) << 19) | ((rs1 & 0x1F) << 14) | (rs2 & 0x1F)

def fmt3_imm(op: int, op3: int, rd: int, rs1: int, simm13: int) -> int:
    return (op << 30) | ((rd & 0x1F) << 25) | ((op3 & 0x3F) << 19) | ((rs1 & 0x1F) << 14) | (1 << 13) | (simm13 & 0x1FFF)

def fmt3_asi(op3: int, rd: int, rs1: int, asi: int, rs2: int) -> int:
    return (3 << 30) | ((rd & 0x1F) << 25) | ((op3 & 0x3F) << 19) | ((rs1 & 0x1F) << 14) | ((asi & 0xFF) << 5) | (rs2 & 0x1F)

def ticc_imm(cond: int, rs1: int, imm7: int) -> int:
    return (2 << 30) | (0 << 29) | ((cond & 0xF) << 25) | (0x3A << 19) | ((rs1 & 0x1F) << 14) | (1 << 13) | (imm7 & 0x7F)

def li(rd: int, val: int):
    val &= 0xFFFFFFFF
    hi = (val >> 10) & 0x3FFFFF
    lo = val & 0x3FF
    return [fmt2_sethi(hi, rd), fmt3_imm(2, 0x02, rd, rd, lo)]  # SETHI + OR


# Condition codes
BN, BE, BLE, BL, BLEU, BCS, BNEG, BVS = 0, 1, 2, 3, 4, 5, 6, 7
BA, BNE, BG, BGE, BGU, BCC, BPOS, BVC = 8, 9, 10, 11, 12, 13, 14, 15


def build_programs():
    programs = {}

    # 1. ALU, shifts, tagged add/sub, and TADDccTV trap
    p1 = {}
    code = []
    # Enable traps (PSR = ET=1, S=1 -> 0x20 | 0x80 = 0xA0) and set TBR=0x2000
    code += [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),     # WRPSR 0xA0 (S=1, ET=1, CWP=0)
        fmt2_sethi(0x000008, 1),            # g1 = 0x2000
        fmt3_reg(2, 0x33, 0, 1, 0),         # WRTBR g1
        fmt3_imm(2, 0x32, 0, 0, 0x002),     # WRWIM 0x02 (win 1 invalid)
        nop(),
        # Arithmetic + carry
        fmt3_imm(2, 0x00, 2, 0, 100),       # g2 = 100
        fmt3_imm(2, 0x10, 3, 2, 200),       # ADDcc g3 = 300
        fmt3_imm(2, 0x14, 4, 2, 100),       # SUBcc g4 = 0 (Z=1)
        fmt3_imm(2, 0x14, 5, 2, 150),       # SUBcc g5 = -50 (N=1, C=1)
        fmt3_imm(2, 0x18, 6, 0, 10),        # ADDXcc g6 = 10 + 1 = 11
        fmt3_imm(2, 0x1C, 7, 6, 1),         # SUBXcc g7 = 10
        # Logical
        fmt3_imm(2, 0x01, 8, 2, 0x0F),      # AND
        fmt3_imm(2, 0x05, 9, 2, 0x0F),      # ANDN
        fmt3_imm(2, 0x02, 10, 2, 0x55),     # OR
        fmt3_imm(2, 0x06, 11, 2, 0x55),     # ORN
        fmt3_imm(2, 0x03, 12, 2, 0xFF),     # XOR
        fmt3_imm(2, 0x07, 13, 2, 0xFF),     # XNOR
        # Shifts
        fmt3_imm(2, 0x25, 14, 2, 4),        # SLL
        fmt3_imm(2, 0x26, 15, 5, 2),        # SRL
        fmt3_imm(2, 0x27, 16, 5, 2),        # SRA
        # Tagged add/sub
        fmt3_imm(2, 0x20, 17, 0, 4),        # TADDcc 0+4 -> ok
        fmt3_imm(2, 0x20, 18, 0, 5),        # TADDcc 0+5 -> V=1 (tag err)
        fmt3_imm(2, 0x21, 19, 17, 4),       # TSUBcc 4-4 -> Z=1
        fmt3_imm(2, 0x22, 20, 0, 3),        # TADDccTV -> traps tt=0x0A
    ]
    for i, w in enumerate(code):
        p1[i * 4] = w
    halt_pc_1 = 0x20A0  # trap vector for tt=0x0A
    p1[halt_pc_1] = nop()
    p1[halt_pc_1 + 4] = fmt2_bicc(BA, 0)
    programs["alu_shift_tagged"] = (p1, halt_pc_1, 300, [])

    # 2. Authentic SPARC V7 MULSCC 32x32 multiply routine (47 * 13 = 611)
    p2 = {}
    code2 = [
        fmt3_imm(2, 0x00, 1, 0, 47),        # g1 = multiplicand = 47
        fmt3_imm(2, 0x00, 2, 0, 13),        # g2 = multiplier = 13
        fmt3_reg(2, 0x30, 0, 2, 0),         # WRY g2
        fmt3_imm(2, 0x11, 3, 0, 0),         # ANDcc g3 = 0 (clear N, V, C, Z=1)
        fmt3_imm(2, 0x00, 4, 0, 32),        # g4 = loop count = 32
    ]
    loop_idx = len(code2)
    code2 += [
        fmt3_reg(2, 0x24, 3, 3, 1),         # MULSCC g3, g1, g3
        fmt3_imm(2, 0x14, 4, 4, 1),         # SUBcc g4, 1, g4
        fmt2_bicc(BNE, -2),                 # BNE loop
        nop(),                              # delay slot
        fmt3_reg(2, 0x24, 3, 3, 0),         # final MULSCC g3, g0, g3 (shift LSB into Y)
        fmt3_reg(2, 0x28, 5, 0, 0),         # RDY g5 (low 32 bits = 611)
        # Store result to 0x3000 and 0x3004
        fmt2_sethi(0x00000C, 6),            # g6 = 0x3000
        fmt3_imm(3, 0x04, 3, 6, 0),         # ST g3, [0x3000] (hi = 0)
        fmt3_imm(3, 0x04, 5, 6, 4),         # ST g5, [0x3004] (lo = 611)
    ]
    halt_pc_2 = len(code2) * 4
    code2 += [nop(), fmt2_bicc(BA, 0)]
    for i, w in enumerate(code2):
        p2[i * 4] = w
    programs["mulscc_32x32"] = (p2, halt_pc_2, 800, [(0x3000, 0), (0x3004, 47 * 13)])

    # 3. Register windows SAVE/RESTORE + overflow/underflow trap handlers
    p3 = {}
    code3 = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),     # WRPSR S=1, ET=1, CWP=0
        fmt2_sethi(0x000008, 1),            # TBR = 0x2000
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x32, 0, 0, 0x002),     # WIM = bit 1 (win 1 invalid)
        # Walk 6 SAVEs (0 -> 6 -> 5 -> 4 -> 3 -> 2 -> 1 triggers win_overflow tt=0x05)
        fmt3_imm(2, 0x3C, 0, 0, 0),
        fmt3_imm(2, 0x3C, 0, 0, 0),
        fmt3_imm(2, 0x3C, 0, 0, 0),
        fmt3_imm(2, 0x3C, 0, 0, 0),
        fmt3_imm(2, 0x3C, 0, 0, 0),
        fmt3_imm(2, 0x3C, 0, 0, 0),         # hits WIM[1] -> tt=0x05!
    ]
    for i, w in enumerate(code3):
        p3[i * 4] = w
    # Window overflow handler at 0x2050: clear WIM bit 1, mark sentinel at 0x3000, return via JMPL %l1 + RETT
    ovf_vec = 0x2050
    ovf = [
        fmt3_imm(2, 0x32, 0, 0, 0x000),     # WRWIM 0 (allow save)
        fmt2_sethi(0x00000C, 1),            # g1 = 0x3000
        fmt3_imm(2, 0x00, 2, 0, 0x55),      # g2 = 0x55
        fmt3_imm(3, 0x04, 2, 1, 0),         # ST g2, [0x3000]
        nop(),
    ]
    for i, w in enumerate(ovf):
        p3[ovf_vec + i * 4] = w
    halt_pc_3 = ovf_vec + (len(ovf) - 1) * 4
    programs["windows_overflow"] = (p3, halt_pc_3, 400, [(0x3000, 0x55)])

    # 4. Branches, delay slots, annul bits, CALL, JMPL
    p4 = {}
    code4 = [
        fmt3_imm(2, 0x14, 1, 0, 0),         # SUBcc g1 = 0 -> Z=1
        fmt2_bicc(BE, 4, annul=0),          # BE +4 (taken, executes delay slot, skips idx 4)
        fmt3_imm(2, 0x00, 2, 0, 11),        # delay slot: g2 = 11 (MUST execute)
        nop(),
        fmt3_imm(2, 0x00, 2, 0, 99),        # skipped
        fmt2_bicc(BNE, 3, annul=1),         # BNE,a +3 (not taken, annuls delay slot)
        fmt3_imm(2, 0x00, 3, 0, 77),        # annulled (MUST NOT execute)
        fmt2_bicc(BA, 3, annul=1),          # BA,a +3 (taken, annuls delay slot)
        fmt3_imm(2, 0x00, 4, 0, 88),        # annulled (MUST NOT execute)
        nop(),
        # Store g2, g3, g4
        fmt2_sethi(0x00000C, 5),            # g5 = 0x3000
        fmt3_imm(3, 0x04, 2, 5, 0),         # [0x3000] = 11
        fmt3_imm(3, 0x04, 3, 5, 4),         # [0x3004] = 0
        fmt3_imm(3, 0x04, 4, 5, 8),         # [0x3008] = 0
        # CALL subroutine at +3
        fmt1_call(3),
        nop(),
        nop(),                              # return lands here
    ]
    sub_idx = len(code4)
    # Wait: CALL is at index 14, disp=3 -> target is 17
    code4[14] = fmt1_call(3)
    code4 += [
        fmt3_imm(2, 0x00, 6, 0, 0x42),      # g6 = 0x42
        fmt3_imm(3, 0x04, 6, 5, 12),        # [0x300C] = 0x42
        fmt3_imm(2, 0x38, 0, 15, 8),        # JMPL %o7+8, %g0
        nop(),
    ]
    halt_pc_4 = 16 * 4
    for i, w in enumerate(code4):
        p4[i * 4] = w
    programs["branches_delay_annul"] = (
        p4, halt_pc_4, 400,
        [(0x3000, 11), (0x3004, 0), (0x3008, 0), (0x300C, 0x42)],
    )

    # 5. Loads/stores, endianness, LDD/STD, SWAP, LDSTUB, alternate ASI
    p5 = {}
    code5 = []
    code5 += li(1, 0x12345678)
    code5 += li(2, 0xAABBCCDD)          # wait: rd=2 is even! (rd=2, rd|1=3)
    code5 += li(3, 0x89ABCDEF)
    code5 += [
        fmt2_sethi(0x00000C, 4),        # g4 = 0x3000
        fmt3_imm(3, 0x04, 1, 4, 0),     # ST g1 -> [0x3000]
        fmt3_imm(3, 0x01, 5, 4, 0),     # LDUB g5 = 0x12
        fmt3_imm(3, 0x01, 6, 4, 3),     # LDUB g6 = 0x78
        fmt3_imm(3, 0x09, 7, 4, 1),     # LDSB g7 = 0x34
        fmt3_imm(3, 0x02, 8, 4, 2),     # LDUH g8 = 0x5678
        fmt3_imm(3, 0x05, 6, 4, 5),     # STB g6 -> [0x3005]
        fmt3_imm(3, 0x06, 8, 4, 6),     # STH g8 -> [0x3006]
        fmt3_imm(3, 0x07, 2, 4, 8),     # STD g2/g3 -> [0x3008..0x300F]
        fmt3_imm(3, 0x03, 10, 4, 8),    # LDD g10/g11 <- [0x3008..0x300F]
        fmt3_imm(3, 0x0F, 1, 4, 8),     # SWAP g1 <-> [0x3008]
        fmt3_imm(3, 0x0D, 12, 4, 16),   # LDSTUB g12, [0x3010] -> writes 0xFF
        fmt3_asi(0x14, 1, 4, 0x2F, 0),  # STA g1, [0x3000] asi=0x2F (with rs2=0)
        fmt3_imm(3, 0x04, 10, 4, 20),   # ST g10 -> [0x3014]
        fmt3_imm(3, 0x04, 11, 4, 24),   # ST g11 -> [0x3018]
    ]
    halt_pc_5 = len(code5) * 4
    code5 += [nop(), fmt2_bicc(BA, 0)]
    for i, w in enumerate(code5):
        p5[i * 4] = w
    programs["ldst_asi_atomic"] = (
        p5, halt_pc_5, 400,
        [(0x3008, 0x12345678), (0x300C, 0x89ABCDEF), (0x3010, 0xFF000000),
         (0x3014, 0xAABBCCDD), (0x3018, 0x89ABCDEF)],
    )

    # 6. Traps (Ticc, FP disabled, CP disabled, illegal, align)
    p6 = {}
    code6 = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0), # WRPSR S=1, ET=1
        fmt2_sethi(0x000008, 1),        # TBR = 0x2000
        fmt3_reg(2, 0x33, 0, 1, 0),
        ticc_imm(BA, 0, 0x03),          # TA 3 -> tt = 0x83
    ]
    for i, w in enumerate(code6):
        p6[i * 4] = w
    halt_pc_6 = 0x2830  # TBR(0x2000) | (0x83 << 4)
    p6[halt_pc_6] = nop()
    programs["traps_ticc"] = (p6, halt_pc_6, 200, [])

    # 7. Window underflow (tt=0x06) + RESTORE trap + trap handler
    p7 = {}
    code7 = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),     # WRPSR S=1, ET=1, CWP=0
        fmt2_sethi(0x000008, 1),            # TBR = 0x2000
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x32, 0, 0, 0x002),     # WIM = bit 1 (win 1 invalid)
        fmt3_imm(2, 0x3D, 0, 0, 0),         # RESTORE -> 0+1 = 1 hits WIM[1] -> tt=0x06!
    ]
    for i, w in enumerate(code7):
        p7[i * 4] = w
    halt_pc_7 = 0x2060  # TBR(0x2000) | (0x06 << 4)
    p7[halt_pc_7] = nop()
    programs["windows_underflow"] = (p7, halt_pc_7, 200, [])

    # 8. Trap vector checks: UNIMP (0x02), FBfcc (0x04), CBccc (0x24), misaligned LD (0x07), odd LDD (0x02)
    def make_trap_test(fault_inst, expected_tt):
        p = {}
        c = [
            fmt3_imm(2, 0x31, 0, 0, 0x0A0), # WRPSR S=1, ET=1, CWP=0
            fmt2_sethi(0x000008, 1),        # TBR = 0x2000
            fmt3_reg(2, 0x33, 0, 1, 0),
            fault_inst,
        ]
        for i, w in enumerate(c):
            p[i * 4] = w
        hpc = 0x2000 | (expected_tt << 4)
        p[hpc] = nop()
        return (p, hpc, 200, [])

    programs["trap_unimp"]       = make_trap_test(fmt2_unimp(), 0x02)
    programs["trap_fp_disabled"] = make_trap_test(fmt2_fbfcc(), 0x04)
    programs["trap_cp_disabled"] = make_trap_test(fmt2_cbccc(), 0x24)
    programs["trap_align_ld"]    = make_trap_test(fmt3_imm(3, 0x00, 2, 0, 2), 0x07)  # LD [2]
    programs["trap_odd_ldd"]     = make_trap_test(fmt3_imm(3, 0x03, 3, 0, 0), 0x02)  # LDD %g3, [0]
    programs["trap_bad_wrpsr"]   = make_trap_test(fmt3_imm(2, 0x31, 0, 0, 0x0A7), 0x02)  # CWP=7 >= NWINDOWS

    # 9. Privileged instruction in user mode (S=0 -> tt=0x03)
    p9 = {}
    code9 = [
        fmt2_sethi(0x000008, 1),            # TBR = 0x2000
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x31, 0, 0, 0x020),     # WRPSR S=0, ET=1, CWP=0 (drop to user mode)
        fmt3_reg(2, 0x29, 2, 0, 0),         # RDPSR in user mode -> tt=0x03
    ]
    for i, w in enumerate(code9):
        p9[i * 4] = w
    halt_pc_9 = 0x2030
    p9[halt_pc_9] = nop()
    programs["trap_priv_user"] = (p9, halt_pc_9, 200, [])

    # 10. RETT round-trip from trap handler back to user instruction stream
    p10 = {}
    code10 = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),     # WRPSR S=1, ET=1, CWP=0
        fmt2_sethi(0x000008, 1),            # TBR = 0x2000
        fmt3_reg(2, 0x33, 0, 1, 0),
        ticc_imm(BA, 0, 0x01),              # 0x0C: TA 1 -> tt=0x81 (saves l1=0x0C, l2=0x10)
        fmt3_imm(2, 0x00, 3, 0, 0x7A),      # 0x10: return target after RETT skips trap instr
        nop(),                              # 0x14: halt sentinel
    ]
    for i, w in enumerate(code10):
        p10[i * 4] = w
    # Handler at 0x2810: return to l2, l2+4 (skipping the TA instruction)
    h10 = [
        fmt3_imm(2, 0x38, 0, 18, 0),        # JMPL %l2, %g0
        fmt3_imm(2, 0x39, 0, 18, 4),        # RETT %l2 + 4 (in delay slot of JMPL)
    ]
    for i, w in enumerate(h10):
        p10[0x2810 + i * 4] = w
    programs["trap_rett_roundtrip"] = (p10, 0x0014, 200, [])

    # 11. error_mode on synchronous trap when ET=0 (halt_pc=None signals expect error_mode)
    p11 = {0: fmt2_unimp()}
    programs["error_mode_et0"] = (p11, None, 100, [])

    return programs


def write_hex(path: str, prog: dict, words: int = 16384):
    mem = [0x01000000] * words
    for addr, w in prog.items():
        mem[addr // 4] = w & 0xFFFFFFFF
    with open(path, "w") as f:
        for w in mem:
            f.write(f"{w:08x}\n")


def run_test(sim_bin: str, name: str, prog: dict, halt_pc, max_cycles: int, checks):
    with tempfile.NamedTemporaryFile("w", suffix=".hex", delete=False) as tf:
        hex_path = tf.name
    try:
        write_hex(hex_path, prog)
        cmd = [sim_bin, f"+HEX={hex_path}", f"+MAX_CYCLES={max_cycles}"]
        if halt_pc is not None:
            cmd.append(f"+HALT_PC={halt_pc:x}")
        res = subprocess.run(cmd, capture_output=True, text=True, check=True)
    finally:
        os.unlink(hex_path)

    rtl_trace = []
    rtl_mem = {}
    halted_at = None
    rtl_errmode = False
    for line in res.stdout.splitlines():
        m = re.match(r"RET pc=([0-9a-f]+) inst=([0-9a-f]+) trap=([01]) tt=([0-9a-f]+)", line)
        if m:
            rtl_trace.append((int(m.group(1), 16), int(m.group(2), 16), int(m.group(3)), int(m.group(4), 16)))
        m2 = re.match(r"HALT pc=([0-9a-f]+)", line)
        if m2:
            halted_at = int(m2.group(1), 16)
        if line.startswith("ERRMODE "):
            rtl_errmode = True
        m3 = re.match(r"MEMW addr=([0-9a-f]+) asi=([0-9a-f]+) be=([01]+) data=([0-9a-f]+)", line)
        if m3:
            addr = int(m3.group(1), 16)
            be = m3.group(3)
            data = int(m3.group(4), 16)
            old = rtl_mem.get(addr, 0)
            for idx, b in enumerate(be):
                if b == "1":
                    shift = (3 - idx) * 8
                    old = (old & ~(0xFF << shift)) | (data & (0xFF << shift))
            rtl_mem[addr] = old

    if halt_pc is None:
        if not rtl_errmode:
            raise AssertionError(f"[{name}] RTL did not enter error_mode as expected")
    elif halted_at != halt_pc:
        raise AssertionError(f"[{name}] RTL did not halt at expected PC 0x{halt_pc:08x} (got {halted_at})")

    # Run independent Python oracle
    ora = SparcV7Oracle(nwindows=7)
    for addr, w in prog.items():
        ora._write_u32(addr, w)
    ora_halted = False
    for _ in range(max_cycles):
        if halt_pc is None and ora.error_mode:
            ora_halted = True
            break
        if halt_pc is not None and ora.pc == halt_pc and not ora.annul:
            ora.step()
            ora_halted = True
            break
        ora.step()

    if not ora_halted:
        label = "error_mode" if halt_pc is None else f"0x{halt_pc:08x}"
        raise AssertionError(f"[{name}] Oracle did not reach expected {label}")

    if rtl_trace != ora.trace:
        for i, (r, o) in enumerate(zip(rtl_trace, ora.trace)):
            if r != o:
                raise AssertionError(
                    f"[{name}] Trace mismatch at step {i}: RTL={tuple(hex(x) for x in r)} vs Oracle={tuple(hex(x) for x in o)}"
                )
        raise AssertionError(f"[{name}] Trace length mismatch: RTL={len(rtl_trace)} vs Oracle={len(ora.trace)}")

    for addr, expected in checks:
        got_rtl = rtl_mem.get(addr, 0)
        got_ora = ora._read_u32(addr)
        if got_rtl != expected or got_ora != expected:
            raise AssertionError(
                f"[{name}] Memory mismatch at 0x{addr:08x}: RTL=0x{got_rtl:08x} Oracle=0x{got_ora:08x} Expected=0x{expected:08x}"
            )

    end_desc = "entered error_mode" if halt_pc is None else f"halted at 0x{halt_pc:08x}"
    print(f"PASS {name}: {len(rtl_trace)} retired steps matched oracle, {end_desc}")


def main():
    if len(sys.argv) < 2:
        print("Usage: run_diff.py <verilator_sim_binary>", file=sys.stderr)
        sys.exit(2)
    sim_bin = sys.argv[1]
    programs = build_programs()
    for name, (prog, halt_pc, max_cycles, checks) in programs.items():
        run_test(sim_bin, name, prog, halt_pc, max_cycles, checks)
    print(f"ALL {len(programs)} DIFFERENTIAL SCENARIOS PASSED")


if __name__ == "__main__":
    main()
