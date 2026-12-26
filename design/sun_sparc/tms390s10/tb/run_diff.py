#!/usr/bin/env python3
"""Differential verification suite for TI TMS390S10 (microSPARC / Tsunami).

Tests SPARC V8 Integer Unit, iterative hardware MUL/DIV, Tsunami SRMMU
(3-level 4 KB / 256 KB / 16 MB translation, R/M updates, probe, bypass, cache
flash-clear, faults, OW, clear-on-read, NF no-fault mode), external IRQ/PIL,
full trap suite, and the Clang-compiled SPARC V8 C workload in lockstep against
the independent Python oracle (sparc_v8_oracle.py).
"""

import json
import os
import re
import subprocess
import sys
import tempfile

from sparc_v8_oracle import SparcV8TsunamiOracle

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))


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
    return (2 << 30) | ((cond & 0xF) << 25) | (0x3A << 19) | ((rs1 & 0x1F) << 14) | (1 << 13) | (imm7 & 0x7F)


def li(rd: int, val: int):
    val &= 0xFFFFFFFF
    hi = (val >> 10) & 0x3FFFFF
    lo = val & 0x3FF
    return [fmt2_sethi(hi, rd), fmt3_imm(2, 0x02, rd, rd, lo)]


def stbar() -> int:
    return (2 << 30) | (0x28 << 19) | (15 << 14)


def flush_op() -> int:
    return fmt3_imm(2, 0x3B, 0, 0, 0)


BN, BE, BLE, BL, BLEU, BCS, BNEG, BVS = 0, 1, 2, 3, 4, 5, 6, 7
BA, BNE, BG, BGE, BGU, BCC, BPOS, BVC = 8, 9, 10, 11, 12, 13, 14, 15


def make_ptd(phys_table_addr: int) -> int:
    assert (phys_table_addr & 0x3F) == 0
    return ((phys_table_addr >> 4) & 0xFFFFFFFC) | 1


def make_pte(phys_page_addr: int, acc: int = 3, cacheable: int = 1, ref: int = 0, mod: int = 0) -> int:
    assert (phys_page_addr & 0xFFF) == 0
    return (((phys_page_addr >> 4) & 0xFFFFFF00)
            | (cacheable << 7) | (mod << 6) | (ref << 5) | ((acc & 7) << 2) | 2)


def make_large_pte(phys_base_addr: int, acc: int = 3, cacheable: int = 1, ref: int = 0, mod: int = 0) -> int:
    return (((phys_base_addr >> 4) & 0xFFFFFF00)
            | (cacheable << 7) | (mod << 6) | (ref << 5) | ((acc & 7) << 2) | 2)


def build_programs():
    programs = {}

    def add_prog(name, mem_map, halt_pc, max_cycles=5000, checks=None, irq_at_ret=None, irq_lvl=0):
        programs[name] = (mem_map, halt_pc, max_cycles, checks or [], irq_at_ret, irq_lvl)

    # 1. PSR impl/ver=0x41, MCR impl/ver=0x41, V8 ALU + tagged add/sub
    p1 = {}
    c = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),     # WRPSR S=1, ET=1, CWP=0
        fmt2_sethi(0x000008, 1),            # TBR = 0x2000
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_reg(2, 0x29, 2, 0, 0),         # RDPSR -> g2 (0x410000A0)
        fmt3_asi(0x10, 3, 0, 0x04, 0),      # LDA MCR -> g3 (0x41000000)
        fmt2_sethi(0x000080, 4),            # g4 = 0x20000
        fmt3_imm(3, 0x04, 2, 4, 0),         # [0x20000] = PSR
        fmt3_imm(3, 0x04, 3, 4, 4),         # [0x20004] = MCR
        fmt3_imm(2, 0x00, 5, 0, 100),
        fmt3_imm(2, 0x10, 6, 5, 200),       # ADDcc 300
        fmt3_imm(2, 0x14, 7, 5, 150),       # SUBcc -50 (N=1,C=1)
        fmt3_imm(2, 0x18, 8, 0, 10),        # ADDXcc 11
        fmt3_imm(2, 0x1C, 9, 8, 1),         # SUBXcc 10
        fmt3_imm(2, 0x20, 10, 0, 5),        # TADDcc tag err -> V=1
        fmt3_imm(2, 0x22, 11, 0, 3),        # TADDccTV -> tt=0x0A
    ]
    for i, w in enumerate(c):
        p1[i * 4] = w
    p1[0x20A0] = nop()
    add_prog("psr_id_and_v8_alu", p1, 0x20A0, checks=[(0x20000, 0x410000A0), (0x20004, 0x41000000)])

    # 2. SPARC V8 UMUL/UMULcc/SMUL/SMULcc
    p2 = {}
    c = []
    c += li(1, 0xFFFFFFFF)
    c += li(2, 0x80000000)
    c += li(6, 0x00020000)
    c += [
        fmt3_reg(2, 0x1A, 3, 1, 1),         # UMULcc 0xFFFFFFFF*0xFFFFFFFF -> lo=1, Y=0xFFFFFFFE
        fmt3_reg(2, 0x28, 4, 0, 0),         # RDY g4
        fmt3_imm(3, 0x04, 3, 6, 0),         # [0x20000] = 1
        fmt3_imm(3, 0x04, 4, 6, 4),         # [0x20004] = 0xFFFFFFFE
        fmt3_reg(2, 0x1B, 5, 2, 1),         # SMULcc INT32_MIN * -1 -> lo=0x80000000, Y=0, N=1
        fmt3_reg(2, 0x28, 7, 0, 0),
        fmt3_imm(3, 0x04, 5, 6, 8),         # [0x20008] = 0x80000000
        fmt3_imm(3, 0x04, 7, 6, 12),        # [0x2000C] = 0
        fmt3_reg(2, 0x0B, 8, 2, 2),         # SMUL INT32_MIN * INT32_MIN -> lo=0, Y=0x40000000
        fmt3_reg(2, 0x28, 9, 0, 0),
        fmt3_imm(3, 0x04, 8, 6, 16),        # [0x20010] = 0
        fmt3_imm(3, 0x04, 9, 6, 20),        # [0x20014] = 0x40000000
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p2[i * 4] = w
    add_prog("v8_umul_smul", p2, hpc, checks=[
        (0x20000, 1), (0x20004, 0xFFFFFFFE),
        (0x20008, 0x80000000), (0x2000C, 0),
        (0x20010, 0), (0x20014, 0x40000000),
    ])

    # 3. SPARC V8 UDIV/UDIVcc/SDIV/SDIVcc + overflow clamping + Y preserved
    p3 = {}
    c = []
    c += li(1, 0xFFFFFFFF)
    c += li(2, 0x80000000)
    c += li(6, 0x00020000)
    c += [
        # UDIVcc UINT64_MAX / 1 -> clamp 0xFFFFFFFF, V=1, Y preserved
        fmt3_reg(2, 0x30, 0, 1, 0),         # WRY 0xFFFFFFFF
        fmt3_imm(2, 0x1E, 3, 1, 1),         # UDIVcc g3 = 0xFFFFFFFF
        fmt3_imm(3, 0x04, 3, 6, 0),
        # SDIVcc INT64_MIN / -1 -> clamp 0x7FFFFFFF, V=1
        fmt3_reg(2, 0x30, 0, 2, 0),         # WRY 0x80000000
        fmt3_reg(2, 0x1F, 4, 0, 1),         # SDIVcc g4 = 0x7FFFFFFF
        fmt3_imm(3, 0x04, 4, 6, 4),
        # SDIVcc (-2^31) / 1 -> exact 0x80000000, V=0
        fmt3_reg(2, 0x30, 0, 1, 0),         # WRY 0xFFFFFFFF
        fmt3_imm(2, 0x1F, 5, 2, 1),         # SDIVcc g5 = 0x80000000 (no ovf)
        fmt3_imm(3, 0x04, 5, 6, 8),
        # Exact 64-bit UDIV 0x1_0000_0004 / 2 = 0x8000_0002
        fmt3_imm(2, 0x30, 0, 0, 1),         # WRY 1
        fmt3_imm(2, 0x0E, 7, 0, 4),         # g7 = 4
        fmt3_imm(2, 0x0E, 7, 7, 2),         # UDIV (0x1_0000_0004)/2? Wait: g7=4 -> 0x1_0000_0004!
        fmt3_imm(3, 0x04, 7, 6, 12),
    ]
    # Replace the g7 setup cleanly with ADD
    c[-3] = fmt3_imm(2, 0x00, 7, 0, 4)      # ADD g7 = 4
    c[-2] = fmt3_imm(2, 0x0E, 7, 7, 2)      # UDIV 0x1_0000_0004 / 2 = 0x8000_0002
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p3[i * 4] = w
    add_prog("v8_udiv_sdiv", p3, hpc, checks=[
        (0x20000, 0xFFFFFFFF), (0x20004, 0x7FFFFFFF),
        (0x20008, 0x80000000), (0x2000C, 0x80000002),
    ])

    # 4. Divide by zero -> TT_DIV_ZERO (0x2A)
    p4 = {}
    c = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),
        fmt2_sethi(0x000008, 1),
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x0E, 2, 0, 0),         # UDIV by 0 -> tt = 0x2A
    ]
    for i, w in enumerate(c):
        p4[i * 4] = w
    p4[0x22A0] = nop()
    add_prog("v8_div_by_zero", p4, 0x22A0)

    # 5. STBAR, FLUSH, RDY, illegal RDASR/WRASR
    p5 = {}
    c = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),
        fmt2_sethi(0x000008, 1),
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x30, 0, 0, 0x55),      # WRY 0x55
        stbar(),                            # STBAR (must not trap or overwrite regs)
        flush_op(),                         # FLUSH (must not trap)
        fmt3_reg(2, 0x28, 2, 0, 0),         # RDY g2 = 0x55
        fmt2_sethi(0x000080, 3),
        fmt3_imm(3, 0x04, 2, 3, 0),         # [0x20000] = 0x55
        fmt3_reg(2, 0x28, 2, 16, 0),        # RDASR %asr16 -> illegal (tt=0x02)
    ]
    for i, w in enumerate(c):
        p5[i * 4] = w
    p5[0x2020] = nop()
    add_prog("v8_stbar_flush_rdy", p5, 0x2020, checks=[(0x20000, 0x55)])

    # 6. Legacy V7 MULSCC compatibility (47 * 13 = 611)
    p6 = {}
    c = [
        fmt3_imm(2, 0x00, 1, 0, 47),
        fmt3_imm(2, 0x00, 2, 0, 13),
        fmt3_reg(2, 0x30, 0, 2, 0),
        fmt3_imm(2, 0x11, 3, 0, 0),
        fmt3_imm(2, 0x00, 4, 0, 32),
        fmt3_reg(2, 0x24, 3, 3, 1),
        fmt3_imm(2, 0x14, 4, 4, 1),
        fmt2_bicc(BNE, -2),
        nop(),
        fmt3_reg(2, 0x24, 3, 3, 0),
        fmt3_reg(2, 0x28, 5, 0, 0),
        fmt2_sethi(0x000080, 6),
        fmt3_imm(3, 0x04, 3, 6, 0),
        fmt3_imm(3, 0x04, 5, 6, 4),
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p6[i * 4] = w
    add_prog("mulscc_compat", p6, hpc, checks=[(0x20000, 0), (0x20004, 611)])

    # 7. Branches, delay slots, annul bits, CALL, JMPL
    p7 = {}
    c = [
        fmt3_imm(2, 0x14, 1, 0, 0),
        fmt2_bicc(BE, 4, annul=0),
        fmt3_imm(2, 0x00, 2, 0, 11),
        nop(),
        fmt3_imm(2, 0x00, 2, 0, 99),
        fmt2_bicc(BNE, 3, annul=1),
        fmt3_imm(2, 0x00, 3, 0, 77),
        fmt2_bicc(BA, 3, annul=1),
        fmt3_imm(2, 0x00, 4, 0, 88),
        nop(),
        fmt2_sethi(0x000080, 5),
        fmt3_imm(3, 0x04, 2, 5, 0),
        fmt3_imm(3, 0x04, 3, 5, 4),
        fmt3_imm(3, 0x04, 4, 5, 8),
        fmt1_call(3),
        nop(),
        nop(),
        fmt3_imm(2, 0x00, 6, 0, 0x42),
        fmt3_imm(3, 0x04, 6, 5, 12),
        fmt3_imm(2, 0x38, 0, 15, 8),
        nop(),
    ]
    for i, w in enumerate(c):
        p7[i * 4] = w
    add_prog("branches_delay_annul", p7, 16 * 4, checks=[
        (0x20000, 11), (0x20004, 0), (0x20008, 0), (0x2000C, 0x42),
    ])

    # 8. Loads/stores, endianness, LDD/STD, SWAP, LDSTUB, bypass ASI 0x20, cache flash-clear 0x36/0x37
    p8 = {}
    c = []
    c += li(1, 0x12345678)
    c += li(2, 0xAABBCCDD)
    c += li(3, 0x89ABCDEF)
    c += li(4, 0x00020000)
    c += [
        fmt3_imm(3, 0x04, 1, 4, 0),
        fmt3_imm(3, 0x01, 5, 4, 0),
        fmt3_imm(3, 0x01, 6, 4, 3),
        fmt3_imm(3, 0x09, 7, 4, 1),
        fmt3_imm(3, 0x02, 8, 4, 2),
        fmt3_imm(3, 0x05, 6, 4, 5),
        fmt3_imm(3, 0x06, 8, 4, 6),
        fmt3_imm(3, 0x07, 2, 4, 8),         # STD g2/g3 -> 0x20008..F
        fmt3_imm(3, 0x03, 10, 4, 8),        # LDD g10/g11 <- 0x20008..F
        fmt3_imm(3, 0x0F, 1, 4, 8),         # SWAP g1 <-> [0x20008]
        fmt3_imm(3, 0x0D, 12, 4, 16),       # LDSTUB g12, [0x20010]
        fmt3_asi(0x14, 1, 4, 0x20, 0),      # STA g1, [0x20000] ASI_M_BYPASS
        fmt3_asi(0x14, 0, 0, 0x36, 0),      # ASI_M_IC_FLCLEAR
        fmt3_asi(0x14, 0, 0, 0x37, 0),      # ASI_M_DC_FLCLEAR
        fmt3_imm(3, 0x04, 10, 4, 20),
        fmt3_imm(3, 0x04, 11, 4, 24),
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p8[i * 4] = w
    add_prog("ldst_asi_atomic", p8, hpc, checks=[
        (0x20000, 0xAABBCCDD), (0x20008, 0x12345678), (0x2000C, 0x89ABCDEF),
        (0x20010, 0xFF000000), (0x20014, 0xAABBCCDD), (0x20018, 0x89ABCDEF),
    ])

    # 9. Tsunami SRMMU 3-level 4 KB translation + R/M writeback + ASI 0x03 probe
    # CTX table @ 0x10000 (CTPR=0x1000), L1 @ 0x10400, L2 @ 0x10800, L3 @ 0x10C00
    # Identity map 0x00000000..0x00000FFF (code, RWX acc=3) and map VA 0x00005000 -> PA 0x00021000 (acc=3, R=0, M=0)
    p9 = {
        0x10000: make_ptd(0x10400),
        0x10400: make_ptd(0x10800),
        0x10800: make_ptd(0x10C00),
        0x10C00 + (0 * 4): make_pte(0x00000000, acc=3, ref=1, mod=1),
        0x10C00 + (5 * 4): make_pte(0x00021000, acc=3, ref=0, mod=0),
        0x21000: 0xDEADBEEF,
    }
    c = []
    c += li(1, 0x00001000)                  # CTPR = 0x10000 >> 4
    c += li(2, 0x00000100)                  # CTPR reg offset
    c += li(3, 0x00000200)                  # CTXR reg offset
    c += li(4, 0x00000001)                  # MCR.ME = 1
    c += li(5, 0x00005000)                  # mapped VA
    c += li(6, 0x55AA1234)
    c += [
        fmt3_asi(0x14, 1, 2, 0x04, 0),      # STA CTPR
        fmt3_asi(0x14, 0, 3, 0x04, 0),      # STA CTXR = 0
        fmt3_asi(0x14, 4, 0, 0x04, 0),      # STA MCR.ME = 1
        fmt3_imm(3, 0x00, 7, 5, 0),         # LD g7 <- VA 0x5000 (PA 0x21000 = 0xDEADBEEF, sets R=1)
        fmt3_imm(3, 0x04, 6, 5, 4),         # ST g6 -> VA 0x5004 (PA 0x21004, sets M=1)
        fmt3_asi(0x14, 0, 0, 0x03, 0),      # STA flush (no-op)
        fmt3_asi(0x10, 8, 5, 0x03, 0),      # LDA probe entire VA 0x5000 -> updated PTE with R=1, M=1
        fmt3_asi(0x14, 7, 0, 0x20, 0),      # bypass write unused -> write to 0x20000 via reg 9
    ]
    c.pop()
    c += li(9, 0x00020000)
    c += [
        fmt3_asi(0x14, 7, 9, 0x20, 0),      # [0x20000] = 0xDEADBEEF
        fmt3_asi(0x14, 8, 9, 0x20, 4),      # wait: i_bit=0, use rs2
    ]
    c.pop()
    c += [
        fmt3_imm(2, 0x00, 10, 0, 4),
        fmt3_asi(0x14, 8, 9, 0x20, 10),     # [0x20004] = probed PTE
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p9[i * 4] = w
    expected_pte = make_pte(0x00021000, acc=3, ref=1, mod=1)
    add_prog("srmmu_translate_4kb", p9, hpc, checks=[
        (0x21004, 0x55AA1234), (0x20000, 0xDEADBEEF), (0x20004, expected_pte),
        (0x10C00 + 20, expected_pte),
    ])

    # 10. Tsunami SRMMU large pages (L1 16 MB + L2 256 KB)
    # L1[0] -> L2 @ 0x10800 -> L2[0] -> L3 @ 0x10C00 (code page 0), L2[1] -> 256 KB page PA 0x00000000 (VA 0x00040000 -> PA 0x00000000, +0x22000 -> PA 0x00022000)
    # L1[2] (VA 0x02000000) -> 16 MB page PA 0x00000000 (+0x23000 -> PA 0x00023000)
    p10 = {
        0x10000: make_ptd(0x10400),
        0x10400 + (0 * 4): make_ptd(0x10800),
        0x10400 + (2 * 4): make_large_pte(0x00000000, acc=3, ref=1, mod=1),  # 16 MB
        0x10800 + (0 * 4): make_ptd(0x10C00),
        0x10800 + (1 * 4): make_large_pte(0x00000000, acc=3, ref=1, mod=1),  # 256 KB
        0x10C00 + (0 * 4): make_pte(0x00000000, acc=3, ref=1, mod=1),
    }
    c = []
    c += li(1, 0x00001000)
    c += li(2, 0x00000100)
    c += li(3, 0x00000001)
    c += li(4, 0x00062000)                  # L2 256 KB: VA 0x00062000 -> PA 0x00022000
    c += li(5, 0x02023000)                  # L1 16 MB:  VA 0x02023000 -> PA 0x00023000
    c += li(6, 0x11223344)
    c += li(7, 0x88776655)
    c += [
        fmt3_asi(0x14, 1, 2, 0x04, 0),      # CTPR
        fmt3_asi(0x14, 3, 0, 0x04, 0),      # MCR.ME = 1
        fmt3_imm(3, 0x04, 6, 4, 0),         # ST -> PA 0x22000
        fmt3_imm(3, 0x04, 7, 5, 0),         # ST -> PA 0x23000
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p10[i * 4] = w
    add_prog("srmmu_large_pages", p10, hpc, checks=[
        (0x22000, 0x11223344), (0x23000, 0x88776655),
    ])

    # 11. SRMMU fault: protection violation (acc=0 read-only super store -> FT=2),
    #     SFSR OW overwrite, and clear-on-read
    p11 = {
        0x10000: make_ptd(0x10400),
        0x10400: make_ptd(0x10800),
        0x10800: make_ptd(0x10C00),
        0x10C00 + (0 * 4): make_pte(0x00000000, acc=3, ref=1, mod=1),
        0x10C00 + (2 * 4): make_pte(0x00002000, acc=3, ref=1, mod=1), # trap vec page
        0x10C00 + (6 * 4): make_pte(0x00026000, acc=0, ref=1, mod=1), # read-only!
        0x10C00 + (7 * 4): 0,                                         # invalid (FT=1)
    }
    c = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),     # ET=1, S=1
    ]
    c += li(1, 0x00002000)
    c += [fmt3_reg(2, 0x33, 0, 1, 0)]       # TBR = 0x2000
    c += li(1, 0x00001000)
    c += li(2, 0x00000100)
    c += li(3, 0x00000001)
    c += li(4, 0x00006000)                  # RO page
    c += [
        fmt3_asi(0x14, 1, 2, 0x04, 0),
        fmt3_asi(0x14, 3, 0, 0x04, 0),      # MCR.ME=1
        fmt3_imm(3, 0x04, 3, 4, 0),         # ST to RO page -> data_access_ex (0x09)
    ]
    for i, w in enumerate(c):
        p11[i * 4] = w
    # Handler at 0x2090: read SFSR (clears it!), read again (0), save both at PA 0x20000/4 via bypass
    h11 = []
    h11 += li(1, 0x00000300)
    h11 += li(2, 0x00020000)
    h11 += [
        fmt3_asi(0x10, 3, 1, 0x04, 0),      # SFSR (read & clear)
        fmt3_asi(0x10, 4, 1, 0x04, 0),      # SFSR (must be 0 now)
        fmt3_imm(2, 0x00, 5, 0, 4),
        fmt3_asi(0x14, 3, 2, 0x20, 0),
        fmt3_asi(0x14, 4, 2, 0x20, 5),
    ]
    hpc = 0x2090 + len(h11) * 4
    h11 += [nop()]
    for i, w in enumerate(h11):
        p11[0x2090 + i * 4] = w
    # L=3 (0x300), AT=5 super store (0xA0), FT=2 prot (0x08), FAV=1 (0x02), OW=0 -> 0x3AA
    add_prog("srmmu_fault_prot_cor", p11, hpc, checks=[
        (0x20000, 0x000003AA), (0x20004, 0),
    ])

    # 12. SRMMU No-Fault mode (MCR.NF=1): suppresses data trap, latches SFSR/SFAR, OW on 2nd fault, load returns 0
    p12 = {
        0x10000: make_ptd(0x10400),
        0x10400: make_ptd(0x10800),
        0x10800: make_ptd(0x10C00),
        0x10C00 + (0 * 4): make_pte(0x00000000, acc=3, ref=1, mod=1),
        0x10C00 + (7 * 4): 0,               # invalid page (FT=1)
    }
    c = []
    c += li(1, 0x00001000)
    c += li(2, 0x00000100)
    c += li(3, 0x00000003)                  # MCR.ME=1 | MCR.NF=1
    c += li(4, 0x00007000)                  # invalid VA
    c += li(5, 0x00020000)
    c += li(6, 0x00000300)
    c += [
        fmt3_asi(0x14, 1, 2, 0x04, 0),
        fmt3_asi(0x14, 3, 0, 0x04, 0),
        fmt3_imm(2, 0x00, 7, 0, 0x77),      # g7 = 0x77
        fmt3_imm(3, 0x00, 7, 4, 0),         # LD invalid under NF -> g7=0, no trap, SFSR=0x326
        fmt3_imm(3, 0x04, 7, 4, 0),         # ST invalid under NF -> OW=1, SFSR=0x3A7
        fmt3_asi(0x10, 8, 6, 0x04, 0),      # read & clear SFSR -> g8=0x3A7
        fmt3_imm(2, 0x00, 9, 0, 4),
        fmt3_asi(0x14, 7, 5, 0x20, 0),      # [0x20000] = 0
        fmt3_asi(0x14, 8, 5, 0x20, 9),      # [0x20004] = 0x3A7
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p12[i * 4] = w
    add_prog("srmmu_nofault_mode", p12, hpc, checks=[
        (0x20000, 0), (0x20004, 0x000003A7),
    ])

    # 13. External IRQ (level 5) with PIL=0 + handler returning via JMPL %l1; RETT %l2
    p13 = {}
    c = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),     # ET=1, S=1, PIL=0
    ]
    c += li(1, 0x00002000)
    c += [
        fmt3_reg(2, 0x33, 0, 1, 0),         # TBR = 0x2000
        nop(), nop(), nop(), nop(),
        fmt2_sethi(0x000080, 3),
        fmt3_imm(3, 0x04, 4, 3, 0),         # [0x20000] = g4 (set by IRQ handler!)
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p13[i * 4] = w
    # Level 5 vector @ 0x2150
    h13 = [
        fmt3_imm(2, 0x00, 4, 0, 0x5A),      # g4 = 0x5A
        fmt3_imm(2, 0x38, 0, 17, 0),        # JMPL %l1, %g0
        fmt3_imm(2, 0x39, 0, 18, 0),        # RETT %l2
    ]
    for i, w in enumerate(h13):
        p13[0x2150 + i * 4] = w
    add_prog("irq_external_pil", p13, hpc, checks=[(0x20000, 0x5A)], irq_at_ret=5, irq_lvl=5)

    # 14. Windows overflow/underflow + full trap suite
    def make_trap_test(fault_inst, expected_tt):
        p = {}
        tc = [
            fmt3_imm(2, 0x31, 0, 0, 0x0A0),
            fmt2_sethi(0x000008, 1),
            fmt3_reg(2, 0x33, 0, 1, 0),
            fault_inst,
        ]
        for i, w in enumerate(tc):
            p[i * 4] = w
        thpc = 0x2000 | (expected_tt << 4)
        p[thpc] = nop()
        return p, thpc

    for nm, inst, tt in [
        ("trap_unimp",       fmt2_unimp(), 0x02),
        ("trap_fp_disabled", fmt2_fbfcc(), 0x04),
        ("trap_cp_disabled", fmt2_cbccc(), 0x24),
        ("trap_align_ld",    fmt3_imm(3, 0x00, 2, 0, 2), 0x07),
        ("trap_odd_ldd",     fmt3_imm(3, 0x03, 3, 0, 0), 0x02),
        ("trap_bad_wrpsr",   fmt3_imm(2, 0x31, 0, 0, 0x0A7), 0x02),
        ("traps_ticc",       ticc_imm(BA, 0, 0x03), 0x83),
    ]:
        p, thpc = make_trap_test(inst, tt)
        add_prog(nm, p, thpc)

    # Window overflow & underflow
    p_ovf = {}
    c_ovf = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),
        fmt2_sethi(0x000008, 1),
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x32, 0, 0, 0x002),
    ] + [fmt3_imm(2, 0x3C, 0, 0, 0)] * 6
    for i, w in enumerate(c_ovf):
        p_ovf[i * 4] = w
    p_ovf[0x2050] = nop()
    add_prog("windows_overflow", p_ovf, 0x2050)

    p_unf = {}
    c_unf = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),
        fmt2_sethi(0x000008, 1),
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x32, 0, 0, 0x002),
        fmt3_imm(2, 0x3D, 0, 0, 0),
    ]
    for i, w in enumerate(c_unf):
        p_unf[i * 4] = w
    p_unf[0x2060] = nop()
    add_prog("windows_underflow", p_unf, 0x2060)

    # Priv user & error_mode
    p_priv = {}
    c_priv = [
        fmt2_sethi(0x000008, 1),
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x31, 0, 0, 0x020),     # S=0, ET=1
        fmt3_reg(2, 0x29, 2, 0, 0),         # RDPSR -> tt=0x03
    ]
    for i, w in enumerate(c_priv):
        p_priv[i * 4] = w
    p_priv[0x2030] = nop()
    add_prog("trap_priv_user", p_priv, 0x2030)

    add_prog("error_mode_et0", {0: fmt2_unimp()}, None, max_cycles=100)

    return programs


def write_hex(path: str, prog: dict, words: int = 65536):
    mem = [0x01000000] * words
    for addr, w in prog.items():
        mem[addr // 4] = w & 0xFFFFFFFF
    with open(path, "w") as f:
        for w in mem:
            f.write(f"{w:08x}\n")


def run_and_compare(sim_bin: str, name: str, hex_path: str, ora_init_words, halt_pc, max_cycles: int, checks, irq_at_ret=None, irq_lvl=0):
    cmd = [sim_bin, f"+HEX={hex_path}", f"+MAX_CYCLES={max_cycles}"]
    if halt_pc is not None:
        cmd.append(f"+HALT_PC={halt_pc:x}")
    if irq_at_ret is not None:
        cmd.extend([f"+IRQ_AT_RET={irq_at_ret}", f"+IRQ_LVL={irq_lvl}"])
    res = subprocess.run(cmd, capture_output=True, text=True, check=True)

    rtl_trace = []
    rtl_mem = {}
    halted_at = None
    rtl_errmode = False
    for line in res.stdout.splitlines():
        m = re.match(
            r"RET pc=([0-9a-f]+) inst=([0-9a-f]+) trap=([01]) tt=([0-9a-f]+) "
            r"psr=([0-9a-f]+) wim=([0-9a-f]+) tbr=([0-9a-f]+) y=([0-9a-f]+) "
            r"mcr=([0-9a-f]+) sfsr=([0-9a-f]+) sfar=([0-9a-f]+)",
            line,
        )
        if m:
            rtl_trace.append(tuple(int(m.group(i), 16) for i in range(1, 12)))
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
            raise AssertionError(f"[{name}] RTL did not enter error_mode")
    elif halted_at != halt_pc:
        raise AssertionError(f"[{name}] RTL did not halt at 0x{halt_pc:08x} (got {halted_at}, tail={res.stdout[-300:]})")

    # Run independent Python oracle
    ora = SparcV8TsunamiOracle(nwindows=7)
    for addr, w in ora_init_words:
        ora._write_u32(addr, w)
    ora_halted = False
    irq_armed = False
    irq_done = False
    for _ in range(max_cycles):
        if halt_pc is None and ora.error_mode:
            ora_halted = True
            break
        if halt_pc is not None and ora.pc == halt_pc and not ora.annul and not irq_armed:
            ora.step(0)
            ora_halted = True
            break
        ora.step(irq_lvl if irq_armed else 0)
        if ora.trace and ora.trace[-1][2] == 1 and (ora.trace[-1][3] >> 4) == 1:
            irq_armed = False
            irq_done = True
        elif irq_at_ret is not None and not irq_done and len(ora.trace) == irq_at_ret:
            irq_armed = True

    if not ora_halted:
        label = "error_mode" if halt_pc is None else f"0x{halt_pc:08x}"
        raise AssertionError(f"[{name}] Oracle did not reach {label} (pc=0x{ora.pc:08x}, steps={len(ora.trace)})")

    if rtl_trace != ora.trace:
        for i, (r, o) in enumerate(zip(rtl_trace, ora.trace)):
            if r != o:
                raise AssertionError(
                    f"[{name}] Trace mismatch at step {i}:\n"
                    f"  RTL   ={tuple(hex(x) for x in r)}\n"
                    f"  Oracle={tuple(hex(x) for x in o)}"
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
    return len(rtl_trace)


def main():
    if len(sys.argv) < 2:
        print("Usage: run_diff.py <verilator_sim_binary>", file=sys.stderr)
        sys.exit(2)
    sim_bin = sys.argv[1]
    programs = build_programs()
    total_steps = 0
    for name, (prog, halt_pc, max_cycles, checks, irq_at_ret, irq_lvl) in programs.items():
        with tempfile.NamedTemporaryFile("w", suffix=".hex", delete=False) as tf:
            hex_path = tf.name
        try:
            write_hex(hex_path, prog)
            total_steps += run_and_compare(
                sim_bin, name, hex_path, prog.items(), halt_pc, max_cycles, checks, irq_at_ret, irq_lvl
            )
        finally:
            os.unlink(hex_path)

    # Run Clang-compiled SPARC V8 C workload regression
    sw_dir = os.path.join(SCRIPT_DIR, "sw")
    sw_hex = os.path.join(sw_dir, "workload.hex")
    sw_meta = json.load(open(os.path.join(sw_dir, "workload_meta.json")))
    sw_exp = json.load(open(os.path.join(sw_dir, "workload_expected.json")))
    sw_words = [(i * 4, int(line.strip(), 16)) for i, line in enumerate(open(sw_hex)) if line.strip()]
    sw_checks = [(int(k, 16), int(v, 16)) for k, v in sw_exp.items()]
    total_steps += run_and_compare(
        sim_bin,
        "clang_sparcv8_c_workload",
        sw_hex,
        sw_words,
        int(sw_meta["halt_pc"], 16),
        500000,
        sw_checks,
    )

    print(f"ALL {len(programs) + 1} DIFFERENTIAL SCENARIOS PASSED ({total_steps} retired instructions)")


if __name__ == "__main__":
    main()
