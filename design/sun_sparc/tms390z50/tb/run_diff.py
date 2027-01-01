#!/usr/bin/env python3
"""Differential verification suite for TI TMS390Z50 (SuperSPARC / Viking).

Tests 29 scenarios in lockstep against sparc_v8_viking_oracle.py:
  - 24 core SPARC V8 / SRMMU / IRQ / trap / 8-window scenarios
  - viking_id_and_regs
  - viking_36bit_bypass_and_pte (PA 0x2_0000_0000+, CTXR=0x0042)
  - viking_boot_mode (MCR.BM routes I-fetch to 0xF_F000_0000, data to low RAM)
  - viking_bp_and_action_asis (ASI 0x38 LDDA/STDA/COR, 0x39, 0x49..0x4C)
  - clang_sparcv8_c_workload (8-window Clang SPARC V8 C workload vs host gcc)
"""

import json
import os
import re
import subprocess
import sys
import tempfile

from sparc_v8_viking_oracle import SparcV8VikingOracle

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

    def add_prog(name, mem_map, halt_pc, max_cycles=5000, checks=None, irq_at_ret=None, irq_lvl=0, prom_map=None):
        programs[name] = (mem_map, halt_pc, max_cycles, checks or [], irq_at_ret, irq_lvl, prom_map or {})

    # 1. PSR impl/ver=0x40, MCR=0x01000800, V8 ALU + tagged add/sub
    p1 = {}
    c = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),     # WRPSR S=1, ET=1, CWP=0
        fmt2_sethi(0x000008, 1),            # TBR = 0x2000
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_reg(2, 0x29, 2, 0, 0),         # RDPSR -> g2 (0x400000A0)
        fmt3_asi(0x10, 3, 0, 0x04, 0),      # LDA MCR -> g3 (0x01000800)
        fmt2_sethi(0x000080, 4),            # g4 = 0x20000
        fmt3_imm(3, 0x04, 2, 4, 0),
        fmt3_imm(3, 0x04, 3, 4, 4),
        fmt3_imm(2, 0x00, 5, 0, 100),
        fmt3_imm(2, 0x10, 6, 5, 200),
        fmt3_imm(2, 0x14, 7, 5, 150),
        fmt3_imm(2, 0x18, 8, 0, 10),
        fmt3_imm(2, 0x1C, 9, 8, 1),
        fmt3_imm(2, 0x20, 10, 0, 5),
        fmt3_imm(2, 0x22, 11, 0, 3),        # TADDccTV -> tt=0x0A
    ]
    for i, w in enumerate(c):
        p1[i * 4] = w
    p1[0x20A0] = nop()
    add_prog("psr_id_and_v8_alu", p1, 0x20A0, checks=[(0x20000, 0x400000A0), (0x20004, 0x01000800)])

    # 2. SPARC V8 UMUL/UMULcc/SMUL/SMULcc
    p2 = {}
    c = []
    c += li(1, 0xFFFFFFFF)
    c += li(2, 0x80000000)
    c += li(6, 0x00020000)
    c += [
        fmt3_reg(2, 0x1A, 3, 1, 1),
        fmt3_reg(2, 0x28, 4, 0, 0),
        fmt3_imm(3, 0x04, 3, 6, 0),
        fmt3_imm(3, 0x04, 4, 6, 4),
        fmt3_reg(2, 0x1B, 5, 2, 1),
        fmt3_reg(2, 0x28, 7, 0, 0),
        fmt3_imm(3, 0x04, 5, 6, 8),
        fmt3_imm(3, 0x04, 7, 6, 12),
        fmt3_reg(2, 0x0B, 8, 2, 2),
        fmt3_reg(2, 0x28, 9, 0, 0),
        fmt3_imm(3, 0x04, 8, 6, 16),
        fmt3_imm(3, 0x04, 9, 6, 20),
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

    # 3. SPARC V8 UDIV/UDIVcc/SDIV/SDIVcc
    p3 = {}
    c = []
    c += li(1, 0xFFFFFFFF)
    c += li(2, 0x80000000)
    c += li(6, 0x00020000)
    c += [
        fmt3_reg(2, 0x30, 0, 1, 0),
        fmt3_imm(2, 0x1E, 3, 1, 1),
        fmt3_imm(3, 0x04, 3, 6, 0),
        fmt3_reg(2, 0x30, 0, 2, 0),
        fmt3_reg(2, 0x1F, 4, 0, 1),
        fmt3_imm(3, 0x04, 4, 6, 4),
        fmt3_reg(2, 0x30, 0, 1, 0),
        fmt3_imm(2, 0x1F, 5, 2, 1),
        fmt3_imm(3, 0x04, 5, 6, 8),
        fmt3_imm(2, 0x30, 0, 0, 1),
        fmt3_imm(2, 0x00, 7, 0, 4),
        fmt3_imm(2, 0x0E, 7, 7, 2),
        fmt3_imm(3, 0x04, 7, 6, 12),
    ]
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
        fmt3_imm(2, 0x0E, 2, 0, 0),
    ]
    for i, w in enumerate(c):
        p4[i * 4] = w
    p4[0x22A0] = nop()
    add_prog("v8_div_by_zero", p4, 0x22A0)

    # 5. STBAR, FLUSH, RDY, illegal RDASR
    p5 = {}
    c = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),
        fmt2_sethi(0x000008, 1),
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x30, 0, 0, 0x55),
        stbar(),
        flush_op(),
        fmt3_reg(2, 0x28, 2, 0, 0),
        fmt2_sethi(0x000080, 3),
        fmt3_imm(3, 0x04, 2, 3, 0),
        fmt3_reg(2, 0x28, 2, 16, 0),
    ]
    for i, w in enumerate(c):
        p5[i * 4] = w
    p5[0x2020] = nop()
    add_prog("v8_stbar_flush_rdy", p5, 0x2020, checks=[(0x20000, 0x55)])

    # 6. Legacy MULSCC compatibility (47 * 13 = 611)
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

    # 8. Loads/stores, endianness, LDD/STD, SWAP, LDSTUB, bypass ASI 0x20, cache flash-clear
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
        fmt3_imm(3, 0x07, 2, 4, 8),
        fmt3_imm(3, 0x03, 10, 4, 8),
        fmt3_imm(3, 0x0F, 1, 4, 8),
        fmt3_imm(3, 0x0D, 12, 4, 16),
        fmt3_asi(0x14, 1, 4, 0x20, 0),
        fmt3_asi(0x14, 0, 0, 0x36, 0),
        fmt3_asi(0x14, 0, 0, 0x37, 0),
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

    # 9. Viking SRMMU 3-level 4 KB translation + R/M writeback + probe
    p9 = {
        0x10000: make_ptd(0x10400),
        0x10400: make_ptd(0x10800),
        0x10800: make_ptd(0x10C00),
        0x10C00 + (0 * 4): make_pte(0x00000000, acc=3, ref=1, mod=1),
        0x10C00 + (5 * 4): make_pte(0x00021000, acc=3, ref=0, mod=0),
        0x21000: 0xDEADBEEF,
    }
    c = []
    c += li(1, 0x00001000)
    c += li(2, 0x00000100)
    c += li(3, 0x00000200)
    c += li(4, 0x00000001)
    c += li(5, 0x00005000)
    c += li(6, 0x55AA1234)
    c += li(9, 0x00020000)
    c += [
        fmt3_asi(0x14, 1, 2, 0x04, 0),
        fmt3_asi(0x14, 0, 3, 0x04, 0),
        fmt3_asi(0x14, 4, 0, 0x04, 0),
        fmt3_imm(3, 0x00, 7, 5, 0),
        fmt3_imm(3, 0x04, 6, 5, 4),
        fmt3_asi(0x14, 0, 0, 0x03, 0),
        fmt3_asi(0x10, 8, 5, 0x03, 0),
        fmt3_asi(0x14, 7, 9, 0x20, 0),
        fmt3_imm(2, 0x00, 10, 0, 4),
        fmt3_asi(0x14, 8, 9, 0x20, 10),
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

    # 10. Large pages (L1 16 MB + L2 256 KB)
    p10 = {
        0x10000: make_ptd(0x10400),
        0x10400 + (0 * 4): make_ptd(0x10800),
        0x10400 + (2 * 4): make_large_pte(0x00000000, acc=3, ref=1, mod=1),
        0x10800 + (0 * 4): make_ptd(0x10C00),
        0x10800 + (1 * 4): make_large_pte(0x00000000, acc=3, ref=1, mod=1),
        0x10C00 + (0 * 4): make_pte(0x00000000, acc=3, ref=1, mod=1),
    }
    c = []
    c += li(1, 0x00001000)
    c += li(2, 0x00000100)
    c += li(3, 0x00000001)
    c += li(4, 0x00062000)
    c += li(5, 0x02023000)
    c += li(6, 0x11223344)
    c += li(7, 0x88776655)
    c += [
        fmt3_asi(0x14, 1, 2, 0x04, 0),
        fmt3_asi(0x14, 3, 0, 0x04, 0),
        fmt3_imm(3, 0x04, 6, 4, 0),
        fmt3_imm(3, 0x04, 7, 5, 0),
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p10[i * 4] = w
    add_prog("srmmu_large_pages", p10, hpc, checks=[
        (0x22000, 0x11223344), (0x23000, 0x88776655),
    ])

    # 11. SRMMU fault: protection violation + SFSR clear-on-read
    p11 = {
        0x10000: make_ptd(0x10400),
        0x10400: make_ptd(0x10800),
        0x10800: make_ptd(0x10C00),
        0x10C00 + (0 * 4): make_pte(0x00000000, acc=3, ref=1, mod=1),
        0x10C00 + (2 * 4): make_pte(0x00002000, acc=3, ref=1, mod=1),
        0x10C00 + (6 * 4): make_pte(0x00026000, acc=0, ref=1, mod=1),
        0x10C00 + (7 * 4): 0,
    }
    c = [fmt3_imm(2, 0x31, 0, 0, 0x0A0)]
    c += li(1, 0x00002000)
    c += [fmt3_reg(2, 0x33, 0, 1, 0)]
    c += li(1, 0x00001000)
    c += li(2, 0x00000100)
    c += li(3, 0x00000001)
    c += li(4, 0x00006000)
    c += [
        fmt3_asi(0x14, 1, 2, 0x04, 0),
        fmt3_asi(0x14, 3, 0, 0x04, 0),
        fmt3_imm(3, 0x04, 3, 4, 0),
    ]
    for i, w in enumerate(c):
        p11[i * 4] = w
    h11 = []
    h11 += li(1, 0x00000300)
    h11 += li(2, 0x00020000)
    h11 += [
        fmt3_asi(0x10, 3, 1, 0x04, 0),
        fmt3_asi(0x10, 4, 1, 0x04, 0),
        fmt3_imm(2, 0x00, 5, 0, 4),
        fmt3_asi(0x14, 3, 2, 0x20, 0),
        fmt3_asi(0x14, 4, 2, 0x20, 5),
    ]
    hpc = 0x2090 + len(h11) * 4
    h11 += [nop()]
    for i, w in enumerate(h11):
        p11[0x2090 + i * 4] = w
    add_prog("srmmu_fault_prot_cor", p11, hpc, checks=[
        (0x20000, 0x000003AA), (0x20004, 0),
    ])

    # 12. SRMMU No-Fault mode (MCR.NF=1)
    p12 = {
        0x10000: make_ptd(0x10400),
        0x10400: make_ptd(0x10800),
        0x10800: make_ptd(0x10C00),
        0x10C00 + (0 * 4): make_pte(0x00000000, acc=3, ref=1, mod=1),
        0x10C00 + (7 * 4): 0,
    }
    c = []
    c += li(1, 0x00001000)
    c += li(2, 0x00000100)
    c += li(3, 0x00000003)
    c += li(4, 0x00007000)
    c += li(5, 0x00020000)
    c += li(6, 0x00000300)
    c += [
        fmt3_asi(0x14, 1, 2, 0x04, 0),
        fmt3_asi(0x14, 3, 0, 0x04, 0),
        fmt3_imm(2, 0x00, 7, 0, 0x77),
        fmt3_imm(3, 0x00, 7, 4, 0),
        fmt3_imm(3, 0x04, 7, 4, 0),
        fmt3_asi(0x10, 8, 6, 0x04, 0),
        fmt3_imm(2, 0x00, 9, 0, 4),
        fmt3_asi(0x14, 7, 5, 0x20, 0),
        fmt3_asi(0x14, 8, 5, 0x20, 9),
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p12[i * 4] = w
    add_prog("srmmu_nofault_mode", p12, hpc, checks=[
        (0x20000, 0), (0x20004, 0x000003A7),
    ])

    # 13. External IRQ (level 5)
    p13 = {}
    c = [fmt3_imm(2, 0x31, 0, 0, 0x0A0)]
    c += li(1, 0x00002000)
    c += [
        fmt3_reg(2, 0x33, 0, 1, 0),
        nop(), nop(), nop(), nop(),
        fmt2_sethi(0x000080, 3),
        fmt3_imm(3, 0x04, 4, 3, 0),
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p13[i * 4] = w
    h13 = [
        fmt3_imm(2, 0x00, 4, 0, 0x5A),
        fmt3_imm(2, 0x38, 0, 17, 0),
        fmt3_imm(2, 0x39, 0, 18, 0),
    ]
    for i, w in enumerate(h13):
        p13[0x2150 + i * 4] = w
    add_prog("irq_external_pil", p13, hpc, checks=[(0x20000, 0x5A)], irq_at_ret=5, irq_lvl=5)

    # 14–20. Core trap suite (NWINDOWS=8 -> bad WRPSR uses CWP=8!)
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
        ("trap_bad_wrpsr",   fmt3_imm(2, 0x31, 0, 0, 0x0A8), 0x02), # CWP=8 >= NWINDOWS=8
        ("traps_ticc",       ticc_imm(BA, 0, 0x03), 0x83),
    ]:
        p, thpc = make_trap_test(inst, tt)
        add_prog(nm, p, thpc)

    # 21. Window overflow across 8 windows (WIM=0x02, 7 SAVEs -> CWP wraps 0->7->6->5->4->3->2->1!)
    p_ovf = {}
    c_ovf = [
        fmt3_imm(2, 0x31, 0, 0, 0x0A0),
        fmt2_sethi(0x000008, 1),
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x32, 0, 0, 0x002),
    ] + [fmt3_imm(2, 0x3C, 0, 0, 0)] * 7
    for i, w in enumerate(c_ovf):
        p_ovf[i * 4] = w
    p_ovf[0x2050] = nop()
    add_prog("windows_overflow", p_ovf, 0x2050)

    # 22. Window underflow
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

    # 23. Priv user & 24. error_mode
    p_priv = {}
    c_priv = [
        fmt2_sethi(0x000008, 1),
        fmt3_reg(2, 0x33, 0, 1, 0),
        fmt3_imm(2, 0x31, 0, 0, 0x020),
        fmt3_reg(2, 0x29, 2, 0, 0),
    ]
    for i, w in enumerate(c_priv):
        p_priv[i * 4] = w
    p_priv[0x2030] = nop()
    add_prog("trap_priv_user", p_priv, 0x2030)

    add_prog("error_mode_et0", {0: fmt2_unimp()}, None, max_cycles=100)

    # 25. Viking IDs, masks, diag SFSR/SFAR, COR, DCDR, cache flash-clear
    p25 = {}
    c = []
    c += li(1, 0xFFFFFFFF)
    c += li(2, 0x00020000)
    c += li(3, 0x00000100) # CTPR
    c += li(4, 0x00000200) # CTXR
    c += li(5, 0x00001000) # TRCR
    c += li(6, 0x00001300) # SFSR diag
    c += li(7, 0x00000300) # SFSR COR
    c += li(8, 0x00001400) # SFAR diag
    c += li(9, 0x00000400) # SFAR
    c += [
        fmt3_reg(2, 0x29, 10, 0, 0),         # RDPSR -> 0x40000080
        fmt3_asi(0x10, 11, 0, 0x04, 0),      # MCR -> 0x01000800
        fmt3_asi(0x14, 1, 3, 0x04, 0),       # CTPR = ~0 -> 0xFFFFFFC0
        fmt3_asi(0x10, 12, 3, 0x04, 0),
        fmt3_asi(0x14, 1, 4, 0x04, 0),       # CTXR = ~0 -> 0x0000FFFF
        fmt3_asi(0x10, 13, 4, 0x04, 0),
        fmt3_asi(0x14, 1, 5, 0x04, 0),       # TRCR = ~0 -> 0xFFFFFFFF
        fmt3_asi(0x10, 14, 5, 0x04, 0),
        fmt3_asi(0x14, 1, 6, 0x04, 0),       # SFSR diag = ~0 -> 0xFFFFFFFF
        fmt3_asi(0x10, 15, 7, 0x04, 0),      # SFSR COR -> 0xFFFFFFFF, clears
        fmt3_asi(0x10, 16, 7, 0x04, 0),      # SFSR COR -> 0
        fmt3_asi(0x10, 17, 0, 0x39, 0),      # DCDR -> 0
        fmt3_asi(0x14, 1, 0, 0x39, 0),       # DCDR write ignored
        fmt3_asi(0x14, 0, 0, 0x36, 0),       # I-cache flash clear
        fmt3_asi(0x14, 0, 0, 0x37, 0),       # D-cache flash clear
        fmt3_imm(3, 0x04, 10, 2, 0),
        fmt3_imm(3, 0x04, 11, 2, 4),
        fmt3_imm(3, 0x04, 12, 2, 8),
        fmt3_imm(3, 0x04, 13, 2, 12),
        fmt3_imm(3, 0x04, 14, 2, 16),
        fmt3_imm(3, 0x04, 15, 2, 20),
        fmt3_imm(3, 0x04, 16, 2, 24),
        fmt3_imm(3, 0x04, 17, 2, 28),
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p25[i * 4] = w
    add_prog("viking_id_and_regs", p25, hpc, checks=[
        (0x20000, 0x40000080), (0x20004, 0x01000800),
        (0x20008, 0xFFFFFFC0), (0x2000C, 0x0000FFFF),
        (0x20010, 0xFFFFFFFF), (0x20014, 0xFFFFFFFF),
        (0x20018, 0), (0x2001C, 0),
    ])

    # 26. Viking 36-bit bypass (ASI 0x22 -> PA 0x2_0000_0100) + 3-level high-PA PTE in high context CTXR=0x0042
    ctx = 0x0042
    p26 = {
        0x10000 + ctx * 4: make_ptd(0x10400),
        0x10400 + (0 * 4): make_ptd(0x10800),
        0x10800 + (0 * 4): make_ptd(0x10C00),
        0x10C00 + (0 * 4): make_pte(0x000000000, acc=3, ref=1, mod=1),
        0x10C00 + (8 * 4): make_pte(0x200000000, acc=3, ref=0, mod=0), # VA 0x8000 -> PA 0x2_0000_0000!
    }
    c = []
    c += li(1, 0x00001000)                  # CTPR = 0x10000 >> 4
    c += li(2, 0x00000100)
    c += li(3, 0x00000200)
    c += li(4, ctx)                         # CTXR = 0x0042 (> 6-bit microSPARC limit!)
    c += li(5, 0x00000100)                  # PA offset 0x100
    c += li(6, 0xCAFE5678)
    c += li(7, 0x00008000)                  # VA 0x8000 -> PA 0x2_0000_0000
    c += li(8, 0x1122AABB)
    c += li(9, 0x00000001)                  # MCR.ME = 1
    c += li(10, 0x00020000)
    c += [
        fmt3_asi(0x14, 6, 5, 0x22, 0),      # STA [0x2_0000_0100] = 0xCAFE5678 (ASI 0x22 bypass)
        fmt3_asi(0x14, 1, 2, 0x04, 0),      # CTPR
        fmt3_asi(0x14, 4, 3, 0x04, 0),      # CTXR = 0x0042
        fmt3_asi(0x14, 9, 0, 0x04, 0),      # MCR.ME = 1
        fmt3_imm(3, 0x00, 11, 7, 0x100),    # LD g11 <- VA 0x8100 -> PA 0x2_0000_0100!
        fmt3_imm(3, 0x04, 8, 7, 0x104),     # ST g8  -> VA 0x8104 -> PA 0x2_0000_0104!
        fmt3_asi(0x14, 11, 10, 0x20, 0),    # [0x0_0002_0000] = 0xCAFE5678
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p26[i * 4] = w
    add_prog("viking_36bit_bypass_and_pte", p26, hpc, checks=[
        (0x200000100, 0xCAFE5678), (0x200000104, 0x1122AABB),
        (0x000020000, 0xCAFE5678),
        (0x000010C00 + (8 * 4), make_pte(0x200000000, acc=3, ref=1, mod=1)),
    ])

    # 27. Viking Boot Mode (MCR.BM=1 routes I-fetch to 0xF_F000_0000 | pc[27:0], data stays at 0x0_...)
    p27 = {}
    c_low = [
        fmt2_sethi(0x00000A, 1),            # g1 = 0x2800 (MCR.BM=1 | MCR.MBM=1)
        fmt3_asi(0x14, 1, 0, 0x04, 0),      # enable MCR.BM! Next I-fetch @ 0xF_F000_0008
        nop(),                              # skipped (fetched from PROM instead!)
        nop(),                              # skipped
        nop(),                              # skipped
        nop(),                              # halt_pc = 0x14 (after PROM clears BM!)
    ]
    for i, w in enumerate(c_low):
        p27[i * 4] = w
    prom27 = {
        0x0008: fmt2_sethi(0x32BF84, 2),    # g2 = 0xCAFE1000
        0x000C: fmt3_imm(2, 0x02, 2, 2, 0x234), # g2 = 0xCAFE1234
        0x0010: fmt2_sethi(0x000040, 3),    # g3 = 0x00010000 (low RAM!)
        0x0014: fmt3_imm(3, 0x04, 2, 3, 0), # ST g2 -> PA 0x0_0001_0000 (BM must NOT affect data!)
        0x0018: fmt3_asi(0x14, 0, 0, 0x04, 0), # clear MCR.BM (and MBM) -> back to low RAM @ 0x1C!
    }
    p27[0x001C] = nop()
    # Fix g1 = 0x2800: sethi(0x2800 >> 10 = 10) -> 0x2800! Check: 10 << 10 = 0x2800! Yes!
    # Fix g2 = 0xCAFE1234: li()
    g2_hi, g2_lo = li(2, 0xCAFE1234)
    prom27 = {
        0x0008: g2_hi,
        0x000C: g2_lo,
        0x0010: fmt2_sethi(0x000040, 3),    # g3 = 0x00010000
        0x0014: fmt3_imm(3, 0x04, 2, 3, 0), # ST -> low RAM 0x0_0001_0000
        0x0018: fmt3_asi(0x14, 0, 0, 0x04, 0), # MCR = 0x01000000 (BM=0)
    }
    # Next PC after 0x0018 is 0x001C in low RAM!
    add_prog("viking_boot_mode", p27, 0x001C, checks=[(0x10000, 0xCAFE1234)], prom_map=prom27)

    # 28. Viking breakpoint & action ASIs (0x38 LDDA/STDA + COR, 0x49..0x4C)
    p28 = {}
    c = []
    c += li(2, 0x0000000F)                  # g2 = hi (0xF -> masked to 4 bits)
    c += li(3, 0xF1234568)                  # g3 = lo
    c += li(4, 0x000000FF)                  # g4 = bp_ctl write (masked 0x7F)
    c += li(5, 0x00000100)                  # offset 0x100 (bp_mask)
    c += li(6, 0x00000200)                  # offset 0x200 (bp_ctl)
    c += li(7, 0x00000300)                  # offset 0x300 (bp_stat)
    c += li(8, 0x00003FFF)                  # action write (masked 0x1FFF, MIX=0x1000 set)
    c += li(9, 0x00020000)
    c += [
        fmt3_asi(0x17, 2, 0, 0x38, 0),      # STDA bp_val = 0xF_F123_4568
        fmt3_asi(0x13, 10, 0, 0x38, 0),     # LDDA g10/g11 <- bp_val
        fmt3_asi(0x17, 2, 5, 0x38, 0),      # STDA bp_mask = 0xF_F123_4568
        fmt3_asi(0x14, 4, 6, 0x38, 0),      # STA bp_ctl = 0xFF -> 0x7F
        fmt3_asi(0x10, 12, 6, 0x38, 0),     # LDA g12 <- bp_ctl (0x7F)
        fmt3_asi(0x14, 4, 7, 0x38, 0),      # STA bp_stat = 0xFF -> 0x0F
        fmt3_asi(0x10, 13, 7, 0x38, 0),     # LDA g13 <- bp_stat (0x0F, clears!)
        fmt3_asi(0x10, 14, 7, 0x38, 0),     # LDA g14 <- bp_stat (0)
        fmt3_asi(0x14, 3, 0, 0x49, 0),      # STA bp_ctrv = 0xF1234568
        fmt3_asi(0x10, 15, 0, 0x49, 0),     # LDA g15 <- bp_ctrv
        fmt3_asi(0x14, 8, 0, 0x4A, 0),      # STA bp_ctrc = 0x3FFF -> 0x3
        fmt3_asi(0x10, 16, 0, 0x4A, 0),     # LDA g16 <- bp_ctrc (0x3)
        fmt3_asi(0x14, 8, 0, 0x4B, 0),      # STA bp_ctrs = 0x3FFF -> 0x3
        fmt3_asi(0x10, 17, 0, 0x4B, 0),     # LDA g17 <- bp_ctrs (0x3)
        fmt3_asi(0x14, 8, 0, 0x4C, 0),      # STA bp_action = 0x3FFF -> 0x1FFF
        fmt3_asi(0x10, 18, 0, 0x4C, 0),     # LDA g18 <- bp_action (0x1FFF)
        fmt3_imm(3, 0x04, 10, 9, 0),
        fmt3_imm(3, 0x04, 11, 9, 4),
        fmt3_imm(3, 0x04, 12, 9, 8),
        fmt3_imm(3, 0x04, 13, 9, 12),
        fmt3_imm(3, 0x04, 14, 9, 16),
        fmt3_imm(3, 0x04, 15, 9, 20),
        fmt3_imm(3, 0x04, 16, 9, 24),
        fmt3_imm(3, 0x04, 17, 9, 28),
        fmt3_imm(3, 0x04, 18, 9, 32),
    ]
    hpc = len(c) * 4
    c += [nop()]
    for i, w in enumerate(c):
        p28[i * 4] = w
    add_prog("viking_bp_and_action_asis", p28, hpc, checks=[
        (0x20000, 0x0000000F), (0x20004, 0xF1234568),
        (0x20008, 0x0000007F), (0x2000C, 0x0000000F),
        (0x20010, 0x00000000), (0x20014, 0xF1234568),
        (0x20018, 0x00000003), (0x2001C, 0x00000003),
        (0x20020, 0x00001FFF),
    ])

    return programs


def write_hex(path: str, prog: dict, words: int = 65536):
    mem = [0x01000000] * words
    for addr, w in prog.items():
        mem[addr // 4] = w & 0xFFFFFFFF
    with open(path, "w") as f:
        for w in mem:
            f.write(f"{w:08x}\n")


def run_and_compare(
    sim_bin: str,
    name: str,
    hex_path: str,
    ora_init_words,
    halt_pc,
    max_cycles: int,
    checks,
    irq_at_ret=None,
    irq_lvl=0,
    prom_hex_path=None,
    prom_init_words=None,
):
    cmd = [sim_bin, f"+HEX={hex_path}", f"+MAX_CYCLES={max_cycles}"]
    if prom_hex_path is not None:
        cmd.append(f"+PROM_HEX={prom_hex_path}")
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
    ora = SparcV8VikingOracle(nwindows=8, psr_ver=0, mbus_mode=1, boot_mode_reset=0)
    for addr, w in ora_init_words:
        ora._write_u32(addr, w)
    if prom_init_words:
        for off, w in prom_init_words:
            ora._write_u32(0xFF0000000 + off, w)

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
                f"[{name}] Memory mismatch at 0x{addr:09x}: RTL=0x{got_rtl:08x} Oracle=0x{got_ora:08x} Expected=0x{expected:08x}"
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
    for name, (prog, halt_pc, max_cycles, checks, irq_at_ret, irq_lvl, prom_map) in programs.items():
        with tempfile.NamedTemporaryFile("w", suffix=".hex", delete=False) as tf:
            hex_path = tf.name
        prom_path = None
        try:
            write_hex(hex_path, prog, words=65536)
            if prom_map:
                with tempfile.NamedTemporaryFile("w", suffix=".hex", delete=False) as pf:
                    prom_path = pf.name
                write_hex(prom_path, prom_map, words=4096)
            total_steps += run_and_compare(
                sim_bin,
                name,
                hex_path,
                prog.items(),
                halt_pc,
                max_cycles,
                checks,
                irq_at_ret,
                irq_lvl,
                prom_hex_path=prom_path,
                prom_init_words=prom_map.items() if prom_map else None,
            )
        finally:
            os.unlink(hex_path)
            if prom_path:
                os.unlink(prom_path)

    # Run Clang-compiled SPARC V8 8-window C workload regression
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
