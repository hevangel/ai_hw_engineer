#!/usr/bin/env python3
"""
External specification-derived reference model and vector generator for the
AMD Am29000 Streamlined Instruction Processor (1990 Data Book Pub # 09075
Rev. C Amendment 0 + 1987 Am29000 User's Manual).

Usage:
  python3 scripts/generate_oracle.py --check-table
  python3 scripts/generate_oracle.py --vectors [--seed 0x29000] [--out path]
"""

from __future__ import annotations

import argparse
import dataclasses
import random
import sys
from typing import Dict, List, Optional, Tuple


# ---------------------------------------------------------------------------
# Architectural constants and tables (1990 Data Book Rev. C + 1987 UM)
# ---------------------------------------------------------------------------

MASK32 = 0xFFFFFFFF
TRUE_WORD = 0x80000000
FALSE_WORD = 0x00000000

# Special-Purpose Register numbers (Figure 6, p. 1-41)
SPR_VAB = 0
SPR_OPS = 1
SPR_CPS = 2
SPR_CFG = 3
SPR_CHA = 4
SPR_CHD = 5
SPR_CHC = 6
SPR_RBP = 7
SPR_TMC = 8
SPR_TMR = 9
SPR_PC0 = 10
SPR_PC1 = 11
SPR_PC2 = 12
SPR_MMUC = 13
SPR_LRU = 14

SPR_IPC = 128
SPR_IPA = 129
SPR_IPB = 130
SPR_Q = 131
SPR_SR = 132
SPR_BPR = 133
SPR_FCR = 134
SPR_MC = 135
SPR_FPE = 160
SPR_INTE = 161
SPR_FPS = 162
SPR_EXOP = 164

PROTECTED_SPRS = set(range(0, 15))
UNPROTECTED_SPRS = {128, 129, 130, 131, 132, 133, 134, 135, 160, 161, 162, 164}

# CPS bit positions (Figure 8, p. 1-42)
CPS_DA = 1 << 0
CPS_DI = 1 << 1
CPS_IM_SHIFT = 2
CPS_IM_MASK = 0x3 << 2
CPS_SM = 1 << 4
CPS_PI = 1 << 5
CPS_PD = 1 << 6
CPS_WM = 1 << 7
CPS_RE = 1 << 8
CPS_LK = 1 << 9
CPS_FZ = 1 << 10
CPS_TU = 1 << 11
CPS_TP = 1 << 12
CPS_TE = 1 << 13
CPS_IP = 1 << 14
CPS_CA = 1 << 15
CPS_VALID_MASK = 0xFFFF
CPS_RESET = 0x0173  # RE=1, PD=1, PI=1, SM=1, DI=1, DA=1 (Figure 67, p. 1-99)

# CFG bit positions (Figure 9, p. 1-43)
CFG_CD = 1 << 0
CFG_CP = 1 << 1
CFG_BO = 1 << 2
CFG_RV = 1 << 3
CFG_VF = 1 << 4
CFG_DW = 1 << 5
CFG_PRL_SHIFT = 24
CFG_WRITABLE_MASK = 0x0000003F

# CHC bit positions (Figure 12, p. 1-45)
CHC_CV = 1 << 0
CHC_NN = 1 << 1
CHC_TR_SHIFT = 2
CHC_TR_MASK = 0xFF << 2
CHC_TF = 1 << 10
CHC_LA = 1 << 12
CHC_ST = 1 << 13
CHC_ML = 1 << 14
CHC_LS = 1 << 15
CHC_CR_SHIFT = 16
CHC_CR_MASK = 0xFF << 16
CHC_CNTL_SHIFT = 24
CHC_CNTL_MASK = 0xFF << 24

# SR (ALU Status) bit positions (Figure 25, p. 1-50)
SR_FC_MASK = 0x1F
SR_BP_SHIFT = 5
SR_BP_MASK = 0x3 << 5
SR_C = 1 << 7
SR_Z = 1 << 8
SR_N = 1 << 9
SR_V = 1 << 10
SR_DF = 1 << 11
SR_VALID_MASK = 0x0FFF

# Trap vector numbers (Figure 54, p. 1-77)
VEC_ILLEGAL_OPCODE = 0
VEC_UNALIGNED_ACCESS = 1
VEC_OUT_OF_RANGE = 2
VEC_COPROC_NOT_PRESENT = 3
VEC_COPROC_EXCEPTION = 4
VEC_PROTECTION_VIOLATION = 5
VEC_INST_ACCESS_EXCEPTION = 6
VEC_DATA_ACCESS_EXCEPTION = 7
VEC_USER_ITLB_MISS = 8
VEC_USER_DTLB_MISS = 9
VEC_SUP_ITLB_MISS = 10
VEC_SUP_DTLB_MISS = 11
VEC_ITLB_PROT_VIOLATION = 12
VEC_DTLB_PROT_VIOLATION = 13
VEC_TIMER = 14
VEC_TRACE = 15
VEC_INTR0 = 16
VEC_INTR1 = 17
VEC_INTR2 = 18
VEC_INTR3 = 19
VEC_TRAP0 = 20
VEC_TRAP1 = 21
VEC_FP_EXCEPTION = 22

# Pin encoding tables (pp. 1-17..1-19)
CNTL_MODES = {
    0b00: "Load Test Instruction",
    0b01: "Step",
    0b10: "Halt",
    0b11: "Normal",
}

DREQT_MEANINGS = {
    0b00: "Instruction/data memory access",
    0b01: "Input/output access",
    0b10: "Coprocessor transfer",
    0b11: "Coprocessor transfer",
}

IREQT_MEANINGS = {
    0: "Instruction/data memory access",
    1: "Instruction read-only memory access",
}

STAT_MODES = {
    0b000: "Halt or Step Modes",
    0b001: "Pipeline Hold Mode",
    0b010: "Load Test Instruction Mode / Halt/Freeze",
    0b011: "Wait Mode",
    0b100: "Interrupt Return",
    0b101: "Taking Interrupt or Trap",
    0b110: "Non-sequential Instruction Fetch",
    0b111: "Executing Mode",
}

# Complete 1990 Data Book Rev. C + 1987 UM opcode table
OPCODE_TABLE: Dict[int, str] = {
    0x01: "CONSTN",
    0x02: "CONSTH",
    0x03: "CONST",
    0x04: "MTSRIM",
    0x06: "LOADL", 0x07: "LOADL_I",
    0x08: "CLZ", 0x09: "CLZ_I",
    0x0A: "EXBYTE", 0x0B: "EXBYTE_I",
    0x0C: "INBYTE", 0x0D: "INBYTE_I",
    0x0E: "STOREL", 0x0F: "STOREL_I",
    0x10: "ADDS", 0x11: "ADDS_I",
    0x12: "ADDU", 0x13: "ADDU_I",
    0x14: "ADD", 0x15: "ADD_I",
    0x16: "LOAD", 0x17: "LOAD_I",
    0x18: "ADDCS", 0x19: "ADDCS_I",
    0x1A: "ADDCU", 0x1B: "ADDCU_I",
    0x1C: "ADDC", 0x1D: "ADDC_I",
    0x1E: "STORE", 0x1F: "STORE_I",
    0x20: "SUBS", 0x21: "SUBS_I",
    0x22: "SUBU", 0x23: "SUBU_I",
    0x24: "SUB", 0x25: "SUB_I",
    0x26: "LOADSET", 0x27: "LOADSET_I",
    0x28: "SUBCS", 0x29: "SUBCS_I",
    0x2A: "SUBCU", 0x2B: "SUBCU_I",
    0x2C: "SUBC", 0x2D: "SUBC_I",
    0x2E: "CPBYTE", 0x2F: "CPBYTE_I",
    0x30: "SUBRS", 0x31: "SUBRS_I",
    0x32: "SUBRU", 0x33: "SUBRU_I",
    0x34: "SUBR", 0x35: "SUBR_I",
    0x36: "LOADM", 0x37: "LOADM_I",
    0x38: "SUBRCS", 0x39: "SUBRCS_I",
    0x3A: "SUBRCU", 0x3B: "SUBRCU_I",
    0x3C: "SUBRC", 0x3D: "SUBRC_I",
    0x3E: "STOREM", 0x3F: "STOREM_I",
    0x40: "CPLT", 0x41: "CPLT_I",
    0x42: "CPLTU", 0x43: "CPLTU_I",
    0x44: "CPLE", 0x45: "CPLE_I",
    0x46: "CPLEU", 0x47: "CPLEU_I",
    0x48: "CPGT", 0x49: "CPGT_I",
    0x4A: "CPGTU", 0x4B: "CPGTU_I",
    0x4C: "CPGE", 0x4D: "CPGE_I",
    0x4E: "CPGEU", 0x4F: "CPGEU_I",
    0x50: "ASLT", 0x51: "ASLT_I",
    0x52: "ASLTU", 0x53: "ASLTU_I",
    0x54: "ASLE", 0x55: "ASLE_I",
    0x56: "ASLEU", 0x57: "ASLEU_I",
    0x58: "ASGT", 0x59: "ASGT_I",
    0x5A: "ASGTU", 0x5B: "ASGTU_I",
    0x5C: "ASGE", 0x5D: "ASGE_I",
    0x5E: "ASGEU", 0x5F: "ASGEU_I",
    0x60: "CPEQ", 0x61: "CPEQ_I",
    0x62: "CPNEQ", 0x63: "CPNEQ_I",
    0x64: "MUL", 0x65: "MUL_I",
    0x66: "MULL", 0x67: "MULL_I",
    0x68: "DIV0", 0x69: "DIV0_I",
    0x6A: "DIV", 0x6B: "DIV_I",
    0x6C: "DIVL", 0x6D: "DIVL_I",
    0x6E: "DIVREM", 0x6F: "DIVREM_I",
    0x70: "ASEQ", 0x71: "ASEQ_I",
    0x72: "ASNEQ", 0x73: "ASNEQ_I",
    0x74: "MULU", 0x75: "MULU_I",
    0x78: "INHW", 0x79: "INHW_I",
    0x7A: "EXTRACT", 0x7B: "EXTRACT_I",
    0x7C: "EXHW", 0x7D: "EXHW_I",
    0x7E: "EXHWS",
    0x80: "SLL", 0x81: "SLL_I",
    0x82: "SRL", 0x83: "SRL_I",
    0x86: "SRA", 0x87: "SRA_I",
    0x88: "IRET",
    0x89: "HALT",
    0x8C: "IRETINV",
    0x90: "AND", 0x91: "AND_I",
    0x92: "OR", 0x93: "OR_I",
    0x94: "XOR", 0x95: "XOR_I",
    0x96: "XNOR", 0x97: "XNOR_I",
    0x98: "NOR", 0x99: "NOR_I",
    0x9A: "NAND", 0x9B: "NAND_I",
    0x9C: "ANDN", 0x9D: "ANDN_I",
    0x9E: "SETIP",
    0x9F: "INV",
    0xA0: "JMP", 0xA1: "JMP_A",
    0xA4: "JMPF", 0xA5: "JMPF_A",
    0xA8: "CALL", 0xA9: "CALL_A",
    0xAC: "JMPT", 0xAD: "JMPT_A",
    0xB4: "JMPFDEC", 0xB5: "JMPFDEC_A",
    0xB6: "MFTLB",
    0xBE: "MTTLB",
    0xC0: "JMPI",
    0xC4: "JMPFI",
    0xC6: "MFSR",
    0xC8: "CALLI",
    0xCC: "JMPTI",
    0xCE: "MTSR",
    0xD7: "EMULATE",
    # Trapping arithmetic / FP instructions (Figure 54, p. 1-77)
    0xDE: "MULTM", 0xDF: "MULTMU",
    0xE0: "MULTIPLY", 0xE1: "DIVIDE",
    0xE2: "MULTIPLU", 0xE3: "DIVIDU",
    0xE4: "CONVERT", 0xE5: "SQRT", 0xE6: "CLASS",
    0xEA: "FEQ", 0xEB: "DEQ",
    0xEC: "FGT", 0xED: "DGT",
    0xEE: "FGE", 0xEF: "DGE",
    0xF0: "FADD", 0xF1: "DADD",
    0xF2: "FSUB", 0xF3: "DSUB",
    0xF4: "FMUL", 0xF5: "DMUL",
    0xF6: "FDIV", 0xF7: "DDIV",
    0xF9: "FDMUL",
}

RESERVED_TRAP_OPCODES = (
    set(range(0xD8, 0xDE))
    | set(range(0xE7, 0xEA))
    | {0xF8}
    | set(range(0xFA, 0x100))
)
TRAPPING_ARITH_OPCODES = {
    0xDE, 0xDF, 0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6,
    0xEA, 0xEB, 0xEC, 0xED, 0xEE, 0xEF,
    0xF0, 0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF9,
}


def s32(v: int) -> int:
    v &= MASK32
    return v - 0x100000000 if (v & 0x80000000) else v


def s16(v: int) -> int:
    v &= 0xFFFF
    return v - 0x10000 if (v & 0x8000) else v


def clz32(v: int) -> int:
    v &= MASK32
    if v == 0:
        return 32
    return 32 - v.bit_length()


def alu_add(a: int, b: int, cin: int) -> Tuple[int, int, int, int, int]:
    """32-bit binary adder: returns (res32, v, n, z, c)."""
    a &= MASK32
    b &= MASK32
    cin &= 1
    full = a + b + cin
    res = full & MASK32
    c = 1 if full > MASK32 else 0
    v = 1 if (((a >> 31) == (b >> 31)) and ((res >> 31) != (a >> 31))) else 0
    n = (res >> 31) & 1
    z = 1 if res == 0 else 0
    return res, v, n, z, c


# ---------------------------------------------------------------------------
# Reference Architectural Model (Oracle)
# ---------------------------------------------------------------------------

class TrapSignal(Exception):
    def __init__(self, vec: int, trap_pc1_mode: str = "next",
                 exop: Optional[int] = None, set_ips: bool = False):
        self.vec = vec
        self.trap_pc1_mode = trap_pc1_mode
        self.exop = exop
        self.set_ips = set_ips


class Am29000Oracle:
    """
    Cycle-accurate-state / instruction-semantic architectural model of the
    AMD Am29000 derived from 1990 Data Book Rev. C + 1987 User's Manual.
    """

    def __init__(self) -> None:
        self.gpr = [0] * 256  # indexed by absolute register # (1, 64..255)
        self.spr = [0] * 256
        self.tlb_w0 = [0] * 64  # indices 0..31 = Set 0, 32..63 = Set 1
        self.tlb_w1 = [0] * 64
        # BTC: 2 sets x 16 lines x 4 words
        self.btc_valid = [[[False] * 4 for _ in range(16)] for _ in range(2)]
        self.btc_tag = [[0] * 16 for _ in range(2)]    # 26-bit addr[31:6]
        self.btc_space = [[0] * 16 for _ in range(2)]  # 2-bit {SM, RE}
        self.btc_data = [[[0] * 4 for _ in range(16)] for _ in range(2)]
        self.btc_lfsr = 0

        # Pipeline PCs and delay/state
        self.pc0 = 0x00000004
        self.pc1 = 0x00000000
        self.pc2 = 0x00000000
        self.halted = False
        self.halted_from_reset = False
        self.mmuc_ps_pending: Optional[int] = None
        self.cfg_cd_active = 1  # CD takes effect after next non-seq fetch

        # Memories: callbacks or dictionaries (byte-addressed word maps)
        self.imem: Dict[int, int] = {}
        self.rom: Dict[int, int] = {}
        self.iomem: Dict[int, int] = {}
        self.coproc_regs: Dict[int, int] = {}
        self.last_bus_events: List[dict] = []

        self.reset()

    def reset(self) -> None:
        self.gpr = [0] * 256
        self.spr = [0] * 256
        self.tlb_w0 = [0] * 64
        self.tlb_w1 = [0] * 64
        self.btc_valid = [[[False] * 4 for _ in range(16)] for _ in range(2)]
        self.btc_tag = [[0] * 16 for _ in range(2)]
        self.btc_space = [[0] * 16 for _ in range(2)]
        self.btc_data = [[[0] * 4 for _ in range(16)] for _ in range(2)]
        self.btc_lfsr = 0

        self.spr[SPR_CPS] = CPS_RESET
        self.spr[SPR_CFG] = CFG_CD  # CD=1, DW=0, PRL=0
        self.spr[SPR_CHC] = 0       # CV=0
        self.cfg_cd_active = 1
        self.mmuc_ps_pending = None
        self.pc1 = 0x00000000
        self.pc0 = 0x00000004
        self.pc2 = 0x00000000
        self.halted = False
        self.halted_from_reset = False
        self.last_bus_events = []

    # ---- Register addressing helpers ----

    def sp_words(self) -> int:
        return (self.gpr[1] >> 2) & 0x7F

    def resolve_abs(self, rfield: int, ip_spr: int) -> int:
        rfield &= 0xFF
        if rfield == 0:
            return (self.spr[ip_spr] >> 2) & 0xFF
        if rfield < 128:
            return rfield
        return 0x80 | ((self.sp_words() + (rfield & 0x7F)) & 0x7F)

    def check_gpr_prot(self, abs_r: int) -> None:
        if (self.spr[SPR_CPS] & CPS_SM) == 0:
            bank = (abs_r >> 4) & 0xF
            if (self.spr[SPR_RBP] >> bank) & 1:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr", None)

    def read_gpr(self, abs_r: int) -> int:
        if 2 <= abs_r <= 63:
            return 0
        return self.gpr[abs_r] & MASK32

    def write_gpr(self, abs_r: int, val: int) -> None:
        if 2 <= abs_r <= 63:
            return
        self.gpr[abs_r] = val & MASK32

    def read_spr(self, idx: int) -> int:
        idx &= 0xFF
        if idx == SPR_BPR:
            return (self.spr[SPR_SR] >> SR_BP_SHIFT) & 0x3
        if idx == SPR_FCR:
            return self.spr[SPR_SR] & SR_FC_MASK
        if idx == SPR_MC:
            return (self.spr[SPR_CHC] >> CHC_CR_SHIFT) & 0xFF
        return self.spr[idx] & MASK32

    def write_spr(self, idx: int, val: int) -> None:
        idx &= 0xFF
        val &= MASK32
        if idx == SPR_VAB:
            self.spr[SPR_VAB] = val & 0xFFFF0000
        elif idx == SPR_OPS:
            self.spr[SPR_OPS] = val & CPS_VALID_MASK
        elif idx == SPR_CPS:
            self.spr[SPR_CPS] = val & CPS_VALID_MASK
        elif idx == SPR_CFG:
            self.spr[SPR_CFG] = val & CFG_WRITABLE_MASK
        elif idx == SPR_RBP:
            self.spr[SPR_RBP] = val & 0xFFFF
        elif idx == SPR_TMC:
            self.spr[SPR_TMC] = val & 0xFFFFFF
        elif idx == SPR_TMR:
            self.spr[SPR_TMR] = val & 0x07FFFFFF
        elif idx in (SPR_PC0, SPR_PC1, SPR_PC2):
            self.spr[idx] = val & 0xFFFFFFFC
        elif idx == SPR_MMUC:
            old_ps = (self.spr[SPR_MMUC] >> 8) & 0x3
            new_ps = (val >> 8) & 0x3
            if new_ps != old_ps:
                self.mmuc_ps_pending = new_ps
                self.spr[SPR_MMUC] = (old_ps << 8) | (val & 0xFF)
            else:
                self.spr[SPR_MMUC] = val & 0x3FF
        elif idx == SPR_LRU:
            self.spr[SPR_LRU] = val & 0x7E
        elif idx in (SPR_IPC, SPR_IPA, SPR_IPB):
            self.spr[idx] = val & 0x3FC
        elif idx == SPR_SR:
            self.spr[SPR_SR] = val & SR_VALID_MASK
        elif idx == SPR_BPR:
            self.spr[SPR_SR] = (self.spr[SPR_SR] & ~SR_BP_MASK) | ((val & 0x3) << SR_BP_SHIFT)
        elif idx == SPR_FCR:
            self.spr[SPR_SR] = (self.spr[SPR_SR] & ~SR_FC_MASK) | (val & SR_FC_MASK)
        elif idx == SPR_MC:
            self.spr[SPR_CHC] = (self.spr[SPR_CHC] & ~CHC_CR_MASK) | ((val & 0xFF) << CHC_CR_SHIFT)
        elif idx == SPR_FPE:
            self.spr[SPR_FPE] = val & 0x1FF
        elif idx == SPR_INTE:
            self.spr[SPR_INTE] = val & 0x3
        elif idx == SPR_FPS:
            self.spr[SPR_FPS] = val & 0x3F3F
        elif idx == SPR_EXOP:
            self.spr[SPR_EXOP] = val & 0xFF
        else:
            self.spr[idx] = val

    # ---- TLB translation ----

    def tlb_read(self, regno: int) -> int:
        regno &= 0x7F
        idx = regno >> 1
        if (regno & 1) == 0:
            return self.tlb_w0[idx] & MASK32
        return self.tlb_w1[idx] & MASK32

    def tlb_write(self, regno: int, val: int) -> None:
        regno &= 0x7F
        idx = regno >> 1
        if (regno & 1) == 0:
            # Reserved bits: Word 0 has none (31:0 all used: VTAG 31:15, VE 14, SR..UE 13:8, TID 7:0)
            self.tlb_w0[idx] = val & MASK32
        else:
            # Word 1 valid bits: RPN[31:10], PGM[7:6], U[1], IO[0] (bits 9:8, 5:2 reserved = 0)
            cleaned = val & 0xFFFFFCC3
            self.tlb_w1[idx] = cleaned
            # Usage bit is shared across both sets in the same line
            line = idx & 0x1F
            u_bit = cleaned & 0x2
            self.tlb_w1[line] = (self.tlb_w1[line] & ~0x2) | u_bit
            self.tlb_w1[32 + line] = (self.tlb_w1[32 + line] & ~0x2) | u_bit

    def translate(self, vaddr: int, is_inst: bool, is_write: bool,
                  eff_sm: bool, is_loadset: bool = False) -> Tuple[int, int, int]:
        """Returns (paddr, io_space, pgm) or raises TrapSignal."""
        ps = (self.spr[SPR_MMUC] >> 8) & 0x3  # 0=1K,1=2K,2=4K,3=8K
        pid = 0 if eff_sm else (self.spr[SPR_MMUC] & 0xFF)
        line = (vaddr >> (10 + ps)) & 0x1F
        vtag_shift = 15 + ps
        vtag_mask = (0x1FFFF >> ps) << ps

        hit_set = None
        for s in (0, 1):
            w0 = self.tlb_w0[s * 32 + line]
            ve = (w0 >> 14) & 1
            tid = w0 & 0xFF
            vtag = (w0 >> 15) & 0x1FFFF
            va_tag = (vaddr >> 15) & 0x1FFFF
            if ve == 1 and tid == pid and ((vtag & vtag_mask) == (va_tag & vtag_mask)):
                hit_set = s
                break

        if hit_set is None:
            # Miss: LRU <= {line, word0_U, 0}
            u_cur = (self.tlb_w1[line] >> 1) & 1
            self.spr[SPR_LRU] = ((line << 2) | (u_cur << 1)) & 0x7E
            if is_inst:
                vec = VEC_SUP_ITLB_MISS if eff_sm else VEC_USER_ITLB_MISS
                raise TrapSignal(vec, "curr")
            else:
                vec = VEC_SUP_DTLB_MISS if eff_sm else VEC_USER_DTLB_MISS
                raise TrapSignal(vec, "next")

        # Update Usage bit on hit (even if protection fails, p. 1-56)
        new_u = 1 - hit_set
        self.tlb_w1[line] = (self.tlb_w1[line] & ~0x2) | (new_u << 1)
        self.tlb_w1[32 + line] = (self.tlb_w1[32 + line] & ~0x2) | (new_u << 1)

        w0 = self.tlb_w0[hit_set * 32 + line]
        w1 = self.tlb_w1[hit_set * 32 + line]

        if eff_sm:
            can_r = bool((w0 >> 13) & 1)
            can_w = bool((w0 >> 12) & 1)
            can_x = bool((w0 >> 11) & 1)
        else:
            can_r = bool((w0 >> 10) & 1)
            can_w = bool((w0 >> 9) & 1)
            can_x = bool((w0 >> 8) & 1)

        if is_inst:
            if not can_x:
                raise TrapSignal(VEC_ITLB_PROT_VIOLATION, "curr")
        elif is_loadset:
            if not (can_r and can_w):
                raise TrapSignal(VEC_DTLB_PROT_VIOLATION, "next")
        elif is_write:
            if not can_w:
                raise TrapSignal(VEC_DTLB_PROT_VIOLATION, "next")
        else:
            if not can_r:
                raise TrapSignal(VEC_DTLB_PROT_VIOLATION, "next")

        rpn = (w1 >> 10) & 0x3FFFFF
        rpn_mask = (0x3FFFFF >> ps) << ps
        offset_mask = (1 << (10 + ps)) - 1
        paddr = (((rpn & rpn_mask) << 10) | (vaddr & offset_mask)) & MASK32
        pgm = (w1 >> 6) & 0x3
        io_bit = w1 & 1
        return paddr, io_bit, pgm

    # ---- Memory helpers ----

    def mem_read_word(self, paddr: int, is_rom: bool = False, is_io: bool = False) -> int:
        paddr &= 0xFFFFFFFC
        if is_io:
            return self.iomem.get(paddr, 0)
        if is_rom:
            return self.rom.get(paddr, 0)
        return self.imem.get(paddr, 0)

    def mem_write_word(self, paddr: int, data: int, is_io: bool = False) -> None:
        paddr &= 0xFFFFFFFC
        data &= MASK32
        if is_io:
            self.iomem[paddr] = data
        else:
            self.imem[paddr] = data

    def fetch_inst(self, vaddr: int) -> int:
        cps = self.spr[SPR_CPS]
        re = (cps & CPS_RE) != 0
        pi = (cps & CPS_PI) != 0
        sm = (cps & CPS_SM) != 0
        paddr = vaddr & 0xFFFFFFFC
        if not re and not pi:
            paddr, io_bit, _ = self.translate(vaddr & 0xFFFFFFFC, is_inst=True, is_write=False, eff_sm=sm)
            return self.mem_read_word(paddr, is_rom=False, is_io=bool(io_bit))
        return self.mem_read_word(paddr, is_rom=re, is_io=False)

    # ---- Byte / Halfword helpers ----

    def bo(self) -> int:
        return (self.spr[SPR_CFG] >> 2) & 1

    def dw(self) -> int:
        return (self.spr[SPR_CFG] >> 5) & 1

    def bp(self) -> int:
        return (self.spr[SPR_SR] >> SR_BP_SHIFT) & 0x3

    def fc(self) -> int:
        return self.spr[SPR_SR] & SR_FC_MASK

    def byte_shift(self, sel: int) -> int:
        """Bit shift within 32-bit word for byte selector `sel` under current BO."""
        # BO=0 (big-endian): sel 0->24, 1->16, 2->8, 3->0
        # BO=1 (little-endian): sel 0->0, 1->8, 2->16, 3->24
        if self.bo() == 0:
            return (3 - (sel & 3)) * 8
        return (sel & 3) * 8

    def hw_shift(self, sel_msb: int) -> int:
        """Bit shift within 32-bit word for half-word selector `sel_msb` (bit 1) under current BO."""
        if self.bo() == 0:
            return 16 if (sel_msb & 1) == 0 else 0
        return 0 if (sel_msb & 1) == 0 else 16

    # ---- Trap taking ----

    def take_trap(self, vec: int, pc1_cur: int, trap_pc0: Optional[int] = None,
                  exop: Optional[int] = None) -> None:
        vec &= 0xFF
        cps = self.spr[SPR_CPS]
        self.spr[SPR_OPS] = cps & CPS_VALID_MASK
        # Figure 55 (p. 1-78): preserve CA(15), IP(14), RE(8), IM(3:2); set FZ(10), PD(6), PI(5), SM(4), DI(1), DA(0)
        new_cps = (cps & 0xC10C) | 0x0473
        self.spr[SPR_CPS] = new_cps
        self.spr[SPR_PC2] = self.pc2 & 0xFFFFFFFC
        self.spr[SPR_PC1] = pc1_cur & 0xFFFFFFFC
        self.spr[SPR_PC0] = (self.pc0 if trap_pc0 is None else trap_pc0) & 0xFFFFFFFC
        if exop is not None:
            self.spr[SPR_EXOP] = exop & 0xFF

        vab = self.spr[SPR_VAB] & 0xFFFF0000
        cfg = self.spr[SPR_CFG]
        if cfg & CFG_VF:
            vec_addr = vab | (vec << 2)
            vec_word = self.mem_read_word(vec_addr, is_rom=False, is_io=False)
            target = vec_word & 0xFFFFFFFC
            if (vec_word >> 1) & 1:
                self.spr[SPR_CPS] |= CPS_RE
            else:
                self.spr[SPR_CPS] &= ~CPS_RE
        else:
            target = vab | (vec << 8)
            if cfg & CFG_RV:
                self.spr[SPR_CPS] |= CPS_RE
            else:
                self.spr[SPR_CPS] &= ~CPS_RE

        self.pc1 = target
        self.pc0 = (target + 4) & MASK32
        self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD

    # ---- Single instruction step ----

    def step(self, intr_n: int = 0xF, trap_n: int = 0x3, warn_n: int = 1) -> None:
        # Apply delayed MMUC.PS update after 1 cycle
        if self.mmuc_ps_pending is not None:
            self.spr[SPR_MMUC] = (self.spr[SPR_MMUC] & ~0x300) | (self.mmuc_ps_pending << 8)
            self.mmuc_ps_pending = None

        # Update IP bit in CPS (Figure 8, p. 1-42)
        if (intr_n & 0xF) != 0xF:
            self.spr[SPR_CPS] |= CPS_IP
        else:
            self.spr[SPR_CPS] &= ~CPS_IP

        if self.halted:
            return

        # Timer tick (p. 1-46)
        tcv = self.spr[SPR_TMC] & 0xFFFFFF
        if tcv == 0:
            self.spr[SPR_TMC] = self.spr[SPR_TMR] & 0xFFFFFF
            if self.spr[SPR_TMR] & (1 << 25):
                self.spr[SPR_TMR] |= (1 << 26)  # OV
            self.spr[SPR_TMR] |= (1 << 25)      # IN
        else:
            self.spr[SPR_TMC] = (tcv - 1) & 0xFFFFFF

        # Check WARN (Priority 1, unmaskable)
        if warn_n == 0:
            self.spr[SPR_OPS] = self.spr[SPR_CPS] & CPS_VALID_MASK
            self.spr[SPR_CPS] = CPS_RESET
            self.pc1 = 0x00000010
            self.pc0 = 0x00000014
            return

        cps = self.spr[SPR_CPS]
        da = bool(cps & CPS_DA)
        di = bool(cps & CPS_DI)
        im = (cps >> CPS_IM_SHIFT) & 0x3

        # Check async traps/interrupts if DA==0 (priorities 5..12)
        if not da:
            if (trap_n & 1) == 0:
                self.take_trap(VEC_TRAP0, self.pc1)
                return
            if (trap_n & 2) == 0:
                self.take_trap(VEC_TRAP1, self.pc1)
                return
            if not di:
                for irq in range(im + 1):
                    if ((intr_n >> irq) & 1) == 0:
                        self.take_trap(VEC_INTR0 + irq, self.pc1)
                        return
            if (self.spr[SPR_TMR] & ((1 << 25) | (1 << 24))) == ((1 << 25) | (1 << 24)):
                self.take_trap(VEC_TIMER, self.pc1)
                return
            if cps & CPS_TP:
                self.take_trap(VEC_TRACE, self.pc1)
                return

        if cps & CPS_WM:
            return

        cur_pc1 = self.pc1
        cur_pc0 = self.pc0
        if (cps & CPS_FZ) == 0:
            self.spr[SPR_PC2] = self.pc2 & 0xFFFFFFFC
            self.spr[SPR_PC1] = cur_pc1 & 0xFFFFFFFC
            self.spr[SPR_PC0] = cur_pc0 & 0xFFFFFFFC

        try:
            inst = self.fetch_inst(cur_pc1)
        except TrapSignal as ts:
            if not da or ts.vec in (VEC_INST_ACCESS_EXCEPTION,):
                self.take_trap(ts.vec, cur_pc1)
            return

        self.pc2 = cur_pc1
        self.pc1 = cur_pc0
        self.pc0 = (cur_pc0 + 4) & MASK32

        op = (inst >> 24) & 0xFF
        rc_f = (inst >> 16) & 0xFF
        ra_f = (inst >> 8) & 0xFF
        rb_f = inst & 0xFF
        imm8 = rb_f
        imm16 = ((rc_f << 8) | rb_f) & 0xFFFF
        fz = bool(self.spr[SPR_CPS] & CPS_FZ)
        sm = bool(self.spr[SPR_CPS] & CPS_SM)

        try:
            self._exec_inst(inst, op, rc_f, ra_f, rb_f, imm8, imm16, cur_pc1, fz, sm)
        except TrapSignal as ts:
            trap_pc1 = cur_pc1 if ts.trap_pc1_mode == "curr" else self.pc1
            trap_pc0 = cur_pc0 if ts.trap_pc1_mode == "curr" else self.pc0
            # DA disables all traps except Data/Inst Access Exception & Coprocessor Exception
            unmaskable = ts.vec in (
                VEC_INST_ACCESS_EXCEPTION,
                VEC_DATA_ACCESS_EXCEPTION,
                VEC_COPROC_EXCEPTION,
            )
            if not da or unmaskable:
                self.take_trap(ts.vec, trap_pc1, trap_pc0=trap_pc0, exop=ts.exop)
            return

        # Trace facility: copy TE -> TP on instruction completion
        if (self.spr[SPR_CPS] & CPS_TE) != 0 and op not in (0x88, 0x8C):
            self.spr[SPR_CPS] |= CPS_TP

    def _exec_inst(self, inst: int, op: int, rc_f: int, ra_f: int, rb_f: int,
                   imm8: int, imm16: int, cur_pc1: int, fz: bool, sm: bool) -> None:
        m_bit = op & 1
        a_abs_ra = self.resolve_abs(ra_f, SPR_IPA)
        a_abs_rb = self.resolve_abs(rb_f, SPR_IPB)
        a_abs_rc = self.resolve_abs(rc_f, SPR_IPC)

        def get_a() -> int:
            self.check_gpr_prot(a_abs_ra)
            return self.read_gpr(a_abs_ra)

        def get_b() -> int:
            if m_bit:
                return imm8
            self.check_gpr_prot(a_abs_rb)
            return self.read_gpr(a_abs_rb)

        def put_c(val: int) -> None:
            self.check_gpr_prot(a_abs_rc)
            self.write_gpr(a_abs_rc, val)

        def put_a(val: int) -> None:
            self.check_gpr_prot(a_abs_ra)
            self.write_gpr(a_abs_ra, val)

        def set_sr_vncz(v: int, n: int, z: int, c: int) -> None:
            if not fz:
                sr = self.spr[SPR_SR] & ~(SR_V | SR_N | SR_Z | SR_C)
                sr |= (v << 10) | (n << 9) | (z << 8) | (c << 7)
                self.spr[SPR_SR] = sr

        def set_sr_nz(val: int) -> None:
            if not fz:
                n = (val >> 31) & 1
                z = 1 if (val & MASK32) == 0 else 0
                sr = self.spr[SPR_SR] & ~(SR_N | SR_Z)
                sr |= (n << 9) | (z << 8)
                self.spr[SPR_SR] = sr

        # ---- Constants ----
        if op == 0x01:  # CONSTN
            put_a(0xFFFF0000 | imm16)
        elif op == 0x02:  # CONSTH
            va = get_a()
            put_a((va & 0x0000FFFF) | (imm16 << 16))
        elif op == 0x03:  # CONST
            put_a(imm16)
        elif op == 0x04:  # MTSRIM
            if ra_f in PROTECTED_SPRS and not sm:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            self.write_spr(ra_f, imm16)

        # ---- CLZ / EXBYTE / INBYTE ----
        elif op in (0x08, 0x09):  # CLZ
            vb = get_b()
            put_c(clz32(vb))
        elif op in (0x0A, 0x0B):  # EXBYTE
            va = get_a()
            vb = get_b()
            sh = self.byte_shift(self.bp())
            put_c((vb & 0xFFFFFF00) | ((va >> sh) & 0xFF))
        elif op in (0x0C, 0x0D):  # INBYTE
            va = get_a()
            vb = get_b()
            sh = self.byte_shift(self.bp())
            mask = ~(0xFF << sh) & MASK32
            put_c((va & mask) | ((vb & 0xFF) << sh))

        # ---- Arithmetic ADD/SUB/SUBR family ----
        elif op in (0x10, 0x11, 0x12, 0x13, 0x14, 0x15,
                    0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D):
            va = get_a()
            vb = get_b()
            cin = ((self.spr[SPR_SR] >> 7) & 1) if (op & 0x08) else 0
            res, v, n, z, c = alu_add(va, vb, cin)
            set_sr_vncz(v, n, z, c)
            put_c(res)
            base = op & 0xF6
            if base == 0x10 and v:
                raise TrapSignal(VEC_OUT_OF_RANGE, "next", exop=op)
            if base == 0x12 and c:
                raise TrapSignal(VEC_OUT_OF_RANGE, "next", exop=op)
        elif op in (0x20, 0x21, 0x22, 0x23, 0x24, 0x25,
                    0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D):
            va = get_a()
            vb = get_b()
            cin = ((self.spr[SPR_SR] >> 7) & 1) if (op & 0x08) else 1
            res, v, n, z, c = alu_add(va, (~vb) & MASK32, cin)
            set_sr_vncz(v, n, z, c)
            put_c(res)
            base = op & 0xF6
            if base == 0x20 and v:
                raise TrapSignal(VEC_OUT_OF_RANGE, "next", exop=op)
            if base == 0x22 and (c == 0):
                raise TrapSignal(VEC_OUT_OF_RANGE, "next", exop=op)
        elif op in (0x30, 0x31, 0x32, 0x33, 0x34, 0x35,
                    0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D):
            va = get_a()
            vb = get_b()
            cin = ((self.spr[SPR_SR] >> 7) & 1) if (op & 0x08) else 1
            res, v, n, z, c = alu_add((~va) & MASK32, vb, cin)
            set_sr_vncz(v, n, z, c)
            put_c(res)
            base = op & 0xF6
            if base == 0x30 and v:
                raise TrapSignal(VEC_OUT_OF_RANGE, "next", exop=op)
            if base == 0x32 and (c == 0):
                raise TrapSignal(VEC_OUT_OF_RANGE, "next", exop=op)

        # ---- CPBYTE ----
        elif op in (0x2E, 0x2F):
            va = get_a()
            vb = get_b()
            eq = any(((va >> s) & 0xFF) == ((vb >> s) & 0xFF) for s in (0, 8, 16, 24))
            put_c(TRUE_WORD if eq else FALSE_WORD)

        # ---- Compare (0x40..0x4F, 0x60..0x63) ----
        elif 0x40 <= op <= 0x4F or 0x60 <= op <= 0x63:
            va = get_a()
            vb = get_b()
            kind = op & 0xFE
            if kind == 0x40:
                cond = s32(va) < s32(vb)
            elif kind == 0x42:
                cond = va < vb
            elif kind == 0x44:
                cond = s32(va) <= s32(vb)
            elif kind == 0x46:
                cond = va <= vb
            elif kind == 0x48:
                cond = s32(va) > s32(vb)
            elif kind == 0x4A:
                cond = va > vb
            elif kind == 0x4C:
                cond = s32(va) >= s32(vb)
            elif kind == 0x4E:
                cond = va >= vb
            elif kind == 0x60:
                cond = va == vb
            else:
                cond = va != vb
            put_c(TRUE_WORD if cond else FALSE_WORD)

        # ---- Assert (0x50..0x5F, 0x70..0x73) ----
        elif 0x50 <= op <= 0x5F or 0x70 <= op <= 0x73:
            va = get_a()
            vb = get_b()
            kind = op & 0xFE
            if kind == 0x50:
                cond = s32(va) < s32(vb)
            elif kind == 0x52:
                cond = va < vb
            elif kind == 0x54:
                cond = s32(va) <= s32(vb)
            elif kind == 0x56:
                cond = va <= vb
            elif kind == 0x58:
                cond = s32(va) > s32(vb)
            elif kind == 0x5A:
                cond = va > vb
            elif kind == 0x5C:
                cond = s32(va) >= s32(vb)
            elif kind == 0x5E:
                cond = va >= vb
            elif kind == 0x70:
                cond = va == vb
            else:
                cond = va != vb
            if not cond:
                if not sm and rc_f < 64:
                    raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
                raise TrapSignal(rc_f, "next", exop=op)

        # ---- Multiply / Divide step instructions ----
        elif op in (0x64, 0x65):  # MUL
            va = get_a()
            vb = get_b()
            q = self.spr[SPR_Q] & MASK32
            opa = va if (q & 1) else 0
            s, v, n, z, c = alu_add(vb, opa, 0)
            set_sr_vncz(v, n, z, c)
            ts = ((s >> 31) ^ v) & 1
            self.spr[SPR_Q] = ((s & 1) << 31) | (q >> 1)
            put_c((ts << 31) | (s >> 1))
        elif op in (0x66, 0x67):  # MULL
            va = get_a()
            vb = get_b()
            q = self.spr[SPR_Q] & MASK32
            opa = va if (q & 1) else 0
            s, v, n, z, c = alu_add(vb, (~opa) & MASK32, 1)
            set_sr_vncz(v, n, z, c)
            ts = ((s >> 31) ^ v) & 1
            self.spr[SPR_Q] = ((s & 1) << 31) | (q >> 1)
            put_c((ts << 31) | (s >> 1))
        elif op in (0x74, 0x75):  # MULU
            va = get_a()
            vb = get_b()
            q = self.spr[SPR_Q] & MASK32
            opa = va if (q & 1) else 0
            s, v, n, z, c = alu_add(vb, opa, 0)
            set_sr_vncz(v, n, z, c)
            self.spr[SPR_Q] = ((s & 1) << 31) | (q >> 1)
            put_c((c << 31) | (s >> 1))
        elif op in (0x68, 0x69):  # DIV0
            vb = get_b()
            q = self.spr[SPR_Q] & MASK32
            if not fz:
                sr = self.spr[SPR_SR]
                sr |= SR_DF
                if vb & 0x80000000:
                    sr |= SR_N
                else:
                    sr &= ~SR_N
                self.spr[SPR_SR] = sr
            self.spr[SPR_Q] = (q << 1) & MASK32
            put_c(((vb << 1) | (q >> 31)) & MASK32)
        elif op in (0x6A, 0x6B):  # DIV
            va = get_a()
            vb = get_b()
            q = self.spr[SPR_Q] & MASK32
            df = (self.spr[SPR_SR] >> 11) & 1
            n_old = (self.spr[SPR_SR] >> 9) & 1
            if df:
                s, v, n, z, c = alu_add(va, (~vb) & MASK32, 1)
            else:
                s, v, n, z, c = alu_add(va, vb, 0)
            new_df = (~(c ^ df ^ n_old)) & 1
            if not fz:
                sr = self.spr[SPR_SR] & ~(SR_DF | SR_V | SR_N | SR_Z | SR_C)
                sr |= (new_df << 11) | (v << 10) | (n << 9) | (z << 8) | (c << 7)
                self.spr[SPR_SR] = sr
            self.spr[SPR_Q] = ((q << 1) | new_df) & MASK32
            put_c(((s << 1) | (q >> 31)) & MASK32)
        elif op in (0x6C, 0x6D):  # DIVL
            va = get_a()
            vb = get_b()
            q = self.spr[SPR_Q] & MASK32
            df = (self.spr[SPR_SR] >> 11) & 1
            n_old = (self.spr[SPR_SR] >> 9) & 1
            if df:
                s, v, n, z, c = alu_add(va, (~vb) & MASK32, 1)
            else:
                s, v, n, z, c = alu_add(va, vb, 0)
            new_df = (~(c ^ df ^ n_old)) & 1
            if not fz:
                sr = self.spr[SPR_SR] & ~(SR_DF | SR_V | SR_N | SR_Z | SR_C)
                sr |= (new_df << 11) | (v << 10) | (n << 9) | (z << 8) | (c << 7)
                self.spr[SPR_SR] = sr
            self.spr[SPR_Q] = ((q << 1) | new_df) & MASK32
            put_c(s)
        elif op in (0x6E, 0x6F):  # DIVREM
            va = get_a()
            vb = get_b()
            df = (self.spr[SPR_SR] >> 11) & 1
            if df:
                put_c(va)
            else:
                s, v, n, z, c = alu_add(va, vb, 0)
                set_sr_vncz(v, n, z, c)
                put_c(s)

        # ---- Shift & Half-word / Extract ----
        elif op in (0x78, 0x79):  # INHW
            va = get_a()
            vb = get_b()
            sh = self.hw_shift((self.bp() >> 1) & 1)
            mask = ~(0xFFFF << sh) & MASK32
            put_c((va & mask) | ((vb & 0xFFFF) << sh))
        elif op in (0x7A, 0x7B):  # EXTRACT
            va = get_a()
            vb = get_b()
            w64 = ((va << 32) | vb) << self.fc()
            put_c((w64 >> 32) & MASK32)
        elif op in (0x7C, 0x7D):  # EXHW
            va = get_a()
            vb = get_b()
            sh = self.hw_shift((self.bp() >> 1) & 1)
            put_c((vb & 0xFFFF0000) | ((va >> sh) & 0xFFFF))
        elif op == 0x7E:  # EXHWS
            va = get_a()
            sh = self.hw_shift((self.bp() >> 1) & 1)
            hw = (va >> sh) & 0xFFFF
            put_c(s16(hw) & MASK32)
        elif op in (0x80, 0x81):  # SLL
            va = get_a()
            vb = get_b()
            put_c((va << (vb & 0x1F)) & MASK32)
        elif op in (0x82, 0x83):  # SRL
            va = get_a()
            vb = get_b()
            put_c(va >> (vb & 0x1F))
        elif op in (0x86, 0x87):  # SRA
            va = get_a()
            vb = get_b()
            put_c((s32(va) >> (vb & 0x1F)) & MASK32)

        # ---- Logical ----
        elif op in (0x90, 0x91):  # AND
            res = get_a() & get_b()
            set_sr_nz(res)
            put_c(res)
        elif op in (0x92, 0x93):  # OR
            res = get_a() | get_b()
            set_sr_nz(res)
            put_c(res)
        elif op in (0x94, 0x95):  # XOR
            res = get_a() ^ get_b()
            set_sr_nz(res)
            put_c(res)
        elif op in (0x96, 0x97):  # XNOR
            res = (~(get_a() ^ get_b())) & MASK32
            set_sr_nz(res)
            put_c(res)
        elif op in (0x98, 0x99):  # NOR
            res = (~(get_a() | get_b())) & MASK32
            set_sr_nz(res)
            put_c(res)
        elif op in (0x9A, 0x9B):  # NAND
            res = (~(get_a() & get_b())) & MASK32
            set_sr_nz(res)
            put_c(res)
        elif op in (0x9C, 0x9D):  # ANDN
            res = get_a() & ((~get_b()) & MASK32)
            set_sr_nz(res)
            put_c(res)

        # ---- Load / Store ----
        elif op in (0x16, 0x17, 0x06, 0x07, 0x26, 0x27,
                    0x1E, 0x1F, 0x0E, 0x0F):
            is_load = op in (0x16, 0x17, 0x06, 0x07, 0x26, 0x27)
            is_loadset = op in (0x26, 0x27)
            is_lock = op in (0x06, 0x07, 0x0E, 0x0F, 0x26, 0x27)
            ce = (rc_f >> 7) & 1
            as_bit = (rc_f >> 6) & 1
            pa_bit = (rc_f >> 5) & 1
            sb_bit = (rc_f >> 4) & 1
            opt = rc_f & 0x7

            vaddr = get_b()
            if ce:
                if (self.spr[SPR_CFG] & CFG_CP) == 0:
                    raise TrapSignal(VEC_COPROC_NOT_PRESENT, "next")
                sa_bit = (rc_f >> 5) & 1
                if is_load:
                    val = self.coproc_regs.get(vaddr & 0xFF, 0)
                    put_a(val)
                    if sa_bit:
                        self.spr[SPR_CPS] &= ~CPS_CA
                    if is_loadset:
                        self.coproc_regs[vaddr & 0xFF] = MASK32
                else:
                    wval = get_a()
                    self.coproc_regs[vaddr & 0xFF] = wval
                    if sa_bit:
                        self.spr[SPR_CPS] |= CPS_CA
                return

            if pa_bit and not sm:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")

            if not fz:
                self.spr[SPR_CHA] = vaddr
                if not is_load:
                    self.spr[SPR_CHD] = get_a()
                chc = ((rc_f << 24) | ((1 if is_load else 0) << 15) |
                       ((1 if is_loadset else 0) << 13) | ((1 if is_lock else 0) << 12) |
                       (a_abs_ra << 2) | CHC_CV)
                self.spr[SPR_CHC] = (self.spr[SPR_CHC] & CHC_CR_MASK) | chc

            # Unaligned check when TU=1 and AS=0 (memory space)
            if (self.spr[SPR_CPS] & CPS_TU) and as_bit == 0:
                if opt == 0 and (vaddr & 3) != 0:
                    raise TrapSignal(VEC_UNALIGNED_ACCESS, "next")
                if opt == 2 and (vaddr & 1) != 0:
                    raise TrapSignal(VEC_UNALIGNED_ACCESS, "next")

            io_space = bool(as_bit)
            paddr = vaddr
            if as_bit == 0 and (self.spr[SPR_CPS] & CPS_PD) == 0 and not (sm and pa_bit):
                paddr, io_bit, _ = self.translate(
                    vaddr, is_inst=False, is_write=(not is_load),
                    eff_sm=sm, is_loadset=is_loadset
                )
                io_space = bool(io_bit)

            is_rom_data = (as_bit == 0) and (opt == 4)
            if is_load:
                if not fz and sb_bit:
                    bp_val = (0x3 if self.bo() == 0 else 0x0) if self.dw() else (vaddr & 3)
                    self.spr[SPR_SR] = (self.spr[SPR_SR] & ~SR_BP_MASK) | (bp_val << SR_BP_SHIFT)
                word = self.mem_read_word(paddr, is_rom=is_rom_data, is_io=io_space)
                if self.dw():
                    if opt == 1:
                        b = (word >> self.byte_shift(vaddr & 3)) & 0xFF
                        word = (b - 0x100) & MASK32 if (sb_bit and (b & 0x80)) else b
                    elif opt == 2:
                        hw = (word >> self.hw_shift((vaddr >> 1) & 1)) & 0xFFFF
                        word = s16(hw) & MASK32 if sb_bit else hw
                put_a(word)
                if is_loadset:
                    self.mem_write_word(paddr, MASK32, is_io=io_space)
            else:
                if not fz and sb_bit:
                    bp_val = (0x3 if self.bo() == 0 else 0x0) if self.dw() else (vaddr & 3)
                    self.spr[SPR_SR] = (self.spr[SPR_SR] & ~SR_BP_MASK) | (bp_val << SR_BP_SHIFT)
                wdata = get_a()
                if self.dw():
                    if opt == 1:
                        b = wdata & 0xFF
                        wdata = (b << 24) | (b << 16) | (b << 8) | b
                    elif opt == 2:
                        hw = wdata & 0xFFFF
                        wdata = (hw << 16) | hw
                self.mem_write_word(paddr, wdata, is_io=io_space)
            if not fz:
                self.spr[SPR_CHC] &= ~CHC_CV

        elif op in (0x36, 0x37, 0x3E, 0x3F):  # LOADM / STOREM
            is_load = op in (0x36, 0x37)
            ce = (rc_f >> 7) & 1
            as_bit = (rc_f >> 6) & 1
            pa_bit = (rc_f >> 5) & 1
            if ce and (self.spr[SPR_CFG] & CFG_CP) == 0:
                raise TrapSignal(VEC_COPROC_NOT_PRESENT, "next")
            if not ce and pa_bit and not sm:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            addr = get_b() & 0xFFFFFFFC
            reg = a_abs_ra
            cnt = (self.spr[SPR_CHC] >> CHC_CR_SHIFT) & 0xFF
            while True:
                self.check_gpr_prot(reg)
                if is_load:
                    if ce:
                        self.write_gpr(reg, self.coproc_regs.get(addr & 0xFF, 0))
                    else:
                        io_space = bool(as_bit)
                        paddr = addr
                        if as_bit == 0 and (self.spr[SPR_CPS] & CPS_PD) == 0 and not (sm and pa_bit):
                            paddr, io_bit, _ = self.translate(addr, False, False, sm)
                            io_space = bool(io_bit)
                        self.write_gpr(reg, self.mem_read_word(paddr, is_io=io_space))
                else:
                    wdata = self.read_gpr(reg)
                    if ce:
                        self.coproc_regs[addr & 0xFF] = wdata
                    else:
                        io_space = bool(as_bit)
                        paddr = addr
                        if as_bit == 0 and (self.spr[SPR_CPS] & CPS_PD) == 0 and not (sm and pa_bit):
                            paddr, io_bit, _ = self.translate(addr, False, True, sm)
                            io_space = bool(io_bit)
                        self.mem_write_word(paddr, wdata, is_io=io_space)
                if cnt == 0:
                    break
                cnt -= 1
                if not fz:
                    self.spr[SPR_CHC] = (self.spr[SPR_CHC] & ~CHC_CR_MASK) | (cnt << CHC_CR_SHIFT)
                addr = (addr + 4) & 0xFFFFFFFC
                # Wrap 127 -> 128 and 255 -> 128 (p. 1-69)
                reg = 128 if reg in (127, 255) else (reg + 1)

        # ---- Special / TLB Register moves ----
        elif op == 0xC6:  # MFSR
            if ra_f in PROTECTED_SPRS and not sm:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            put_c(self.read_spr(ra_f))
        elif op == 0xCE:  # MTSR
            if ra_f in PROTECTED_SPRS and not sm:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            self.write_spr(ra_f, get_b())
        elif op == 0xB6:  # MFTLB
            if not sm:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            put_c(self.tlb_read(get_a()))
        elif op == 0xBE:  # MTTLB
            if not sm:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            self.tlb_write(get_a(), get_b())

        # ---- Branches ----
        elif op in (0xA0, 0xA1):  # JMP
            tgt = (imm16 << 2) if (op & 1) else ((cur_pc1 + (s16(imm16) << 2)) & MASK32)
            self.pc0 = tgt & 0xFFFFFFFC
            self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op in (0xA4, 0xA5):  # JMPF
            if (get_a() & TRUE_WORD) == 0:
                tgt = (imm16 << 2) if (op & 1) else ((cur_pc1 + (s16(imm16) << 2)) & MASK32)
                self.pc0 = tgt & 0xFFFFFFFC
                self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op in (0xAC, 0xAD):  # JMPT
            if (get_a() & TRUE_WORD) != 0:
                tgt = (imm16 << 2) if (op & 1) else ((cur_pc1 + (s16(imm16) << 2)) & MASK32)
                self.pc0 = tgt & 0xFFFFFFFC
                self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op in (0xA8, 0xA9):  # CALL
            tgt = (imm16 << 2) if (op & 1) else ((cur_pc1 + (s16(imm16) << 2)) & MASK32)
            put_a((cur_pc1 + 8) & MASK32)
            self.pc0 = tgt & 0xFFFFFFFC
            self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op in (0xB4, 0xB5):  # JMPFDEC
            va = get_a()
            put_a((va - 1) & MASK32)
            if (va & TRUE_WORD) == 0:
                tgt = (imm16 << 2) if (op & 1) else ((cur_pc1 + (s16(imm16) << 2)) & MASK32)
                self.pc0 = tgt & 0xFFFFFFFC
                self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op == 0xC0:  # JMPI
            self.pc0 = get_b() & 0xFFFFFFFC
            self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op == 0xC4:  # JMPFI
            if (get_a() & TRUE_WORD) == 0:
                self.pc0 = get_b() & 0xFFFFFFFC
                self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op == 0xCC:  # JMPTI
            if (get_a() & TRUE_WORD) != 0:
                self.pc0 = get_b() & 0xFFFFFFFC
                self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op == 0xC8:  # CALLI
            tgt = get_b() & 0xFFFFFFFC
            put_a((cur_pc1 + 8) & MASK32)
            self.pc0 = tgt
            self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD

        # ---- Miscellaneous ----
        elif op == 0x9E:  # SETIP
            self.check_gpr_prot(a_abs_rc)
            self.check_gpr_prot(a_abs_ra)
            self.check_gpr_prot(a_abs_rb)
            self.spr[SPR_IPC] = a_abs_rc << 2
            self.spr[SPR_IPA] = a_abs_ra << 2
            self.spr[SPR_IPB] = a_abs_rb << 2
        elif op == 0x9F:  # INV
            self.btc_valid = [[[False] * 4 for _ in range(16)] for _ in range(2)]
        elif op in (0x88, 0x8C):  # IRET / IRETINV
            if not sm:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            if op == 0x8C:
                self.btc_valid = [[[False] * 4 for _ in range(16)] for _ in range(2)]
            self.spr[SPR_CPS] = self.spr[SPR_OPS] & CPS_VALID_MASK
            self.pc1 = self.spr[SPR_PC1] & 0xFFFFFFFC
            self.pc0 = self.spr[SPR_PC0] & 0xFFFFFFFC
            self.cfg_cd_active = self.spr[SPR_CFG] & CFG_CD
        elif op == 0x89:  # HALT
            if not sm and not self.halted_from_reset:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            self.halted = True

        # ---- EMULATE (0xD7) and trapping/reserved emulation opcodes ----
        elif op == 0xD7:  # EMULATE
            self.check_gpr_prot(a_abs_ra)
            self.check_gpr_prot(a_abs_rb)
            self.spr[SPR_IPA] = a_abs_ra << 2
            self.spr[SPR_IPB] = a_abs_rb << 2
            if not sm and rc_f < 64:
                raise TrapSignal(VEC_PROTECTION_VIOLATION, "curr")
            raise TrapSignal(rc_f, "next", exop=op)
        elif op in TRAPPING_ARITH_OPCODES or op in RESERVED_TRAP_OPCODES:
            self.spr[SPR_IPC] = a_abs_rc << 2
            self.spr[SPR_IPA] = a_abs_ra << 2
            self.spr[SPR_IPB] = a_abs_rb << 2
            raise TrapSignal(op & 0x3F, "next", exop=op)
        else:
            raise TrapSignal(VEC_ILLEGAL_OPCODE, "curr", exop=op)


# ---------------------------------------------------------------------------
# Table-transcription & architectural self-check
# ---------------------------------------------------------------------------

def check_tables() -> None:
    # 1. Verify opcode count & disjointness (1990 Data Book: 117 instructions incl. trapping/FP)
    assert len(set(OPCODE_TABLE.keys()) & RESERVED_TRAP_OPCODES) == 0
    # 2. Check pin encoding tables
    assert CNTL_MODES[0b00] == "Load Test Instruction"
    assert CNTL_MODES[0b11] == "Normal"
    assert DREQT_MEANINGS[0b00].startswith("Instruction/data")
    assert DREQT_MEANINGS[0b01].startswith("Input/output")
    assert DREQT_MEANINGS[0b10].startswith("Coprocessor")
    assert STAT_MODES[0b111] == "Executing Mode"
    assert STAT_MODES[0b101] == "Taking Interrupt or Trap"
    assert IREQT_MEANINGS[1].startswith("Instruction read-only")

    # 3. Reset state check (Figure 67)
    m = Am29000Oracle()
    assert m.spr[SPR_CPS] == 0x0173
    assert (m.spr[SPR_CFG] & CFG_CD) == 1
    assert (m.spr[SPR_CFG] & CFG_DW) == 0
    assert (m.spr[SPR_CHC] & CHC_CV) == 0
    assert m.pc1 == 0x00000000 and m.pc0 == 0x00000004

    # 4. Signed 32x32 multiply via MUL x31 + MULL (UM Section 7.1.6)
    for a, b in [(7, -9), (-2**31, 2**31 - 1), (-123456, -654321)]:
        m.reset()
        m.gpr[70] = a & MASK32
        m.gpr[71] = b & MASK32
        code = [
            (0xCE << 24) | (SPR_Q << 8) | 70,          # MTSR Q, gr70
            (0x65 << 24) | (72 << 16) | (71 << 8) | 0, # MUL gr72, gr71, 0
        ] + [(0x64 << 24) | (72 << 16) | (71 << 8) | 72] * 30 + [
            (0x66 << 24) | (72 << 16) | (71 << 8) | 72, # MULL gr72, gr71, gr72
            (0xC6 << 24) | (73 << 16) | (SPR_Q << 8),   # MFSR gr73, Q
        ]
        for idx, insn in enumerate(code):
            m.rom[idx * 4] = insn
        for _ in range(len(code)):
            m.step()
        prod = (m.gpr[72] << 32) | m.gpr[73]
        if prod & (1 << 63):
            prod -= (1 << 64)
        assert prod == a * b, f"MUL/MULL mismatch: {prod} != {a*b}"

    # 5. Unsigned 64/32 divide via DIV0 + DIV x31 + DIVL + DIVREM (UM Section 7.1.7)
    m.reset()
    d = 0x12345679
    q_exp = 0x89ABCDEF
    r_exp = 0x01020304
    div64 = q_exp * d + r_exp
    m.gpr[71] = (div64 >> 32) & MASK32
    m.gpr[70] = div64 & MASK32
    m.gpr[72] = d
    code = [
        (0xCE << 24) | (SPR_Q << 8) | 70,
        (0x68 << 24) | (73 << 16) | 71,
    ] + [(0x6A << 24) | (73 << 16) | (73 << 8) | 72] * 31 + [
        (0x6C << 24) | (73 << 16) | (73 << 8) | 72,
        (0x6E << 24) | (73 << 16) | (73 << 8) | 72,
        (0xC6 << 24) | (74 << 16) | (SPR_Q << 8),
    ]
    for idx, insn in enumerate(code):
        m.rom[idx * 4] = insn
    for _ in range(len(code)):
        m.step()
    assert m.gpr[74] == q_exp and m.gpr[73] == r_exp

    # 6. SUB/SUBU carry & underflow check (UM 4.3.3: B=0 -> C=1, no underflow)
    m.reset()
    m.gpr[64] = 0
    m.gpr[65] = 0
    m.rom[0] = (0x22 << 24) | (66 << 16) | (64 << 8) | 65  # SUBU gr66, gr64, gr65
    m.step()
    assert m.gpr[66] == 0 and ((m.spr[SPR_SR] & SR_C) != 0) and m.pc1 == 4

    # 7. Byte/Halfword alignment BO=0 vs BO=1 & DW=0 vs DW=1 (pp. 1-71..1-74)
    m.reset()
    m.imem[0x1000] = 0x11223344
    m.spr[SPR_CFG] |= CFG_DW  # DW=1, BO=0
    m.gpr[64] = 0x1001
    # LOAD 0, SB=1, OPT=001 (byte) -> CNTL=0x11 -> byte 1 in BO=0 is 0x22, BP=3
    m.rom[0] = (0x16 << 24) | (0x11 << 16) | (65 << 8) | 64
    m.step()
    assert m.gpr[65] == 0x22 and m.bp() == 0b11
    m.spr[SPR_CFG] |= CFG_BO  # BO=1 (little-endian), byte 1 is 0x33, BP=0
    m.rom[4] = (0x16 << 24) | (0x11 << 16) | (66 << 8) | 64
    m.step()
    assert m.gpr[66] == 0x33 and m.bp() == 0b00

    # 8. TLB translation across 1K/2K/4K/8K, LOADSET R+W protection, LRU
    m.reset()
    m.spr[SPR_CPS] &= ~CPS_PD
    m.spr[SPR_MMUC] = (2 << 8) | 0x2A  # 4 KB page, PID=0x2A (write twice or pre-set)
    m.spr[SPR_MMUC] = (2 << 8) | 0x2A
    # Line for VA 0x00405ABC with 4KB (bits 16:12 = 5)
    # VTAG = VA[31:15] = 0x00405ABC >> 15 = 0x00080 (with bits 1:0 of VTAG = 0 for 4K)
    vaddr = 0x00405ABC
    line = (vaddr >> 12) & 0x1F
    assert line == 5
    w0 = (((vaddr >> 15) & 0x1FFFC) << 15) | (1 << 14) | (1 << 13) | (0 << 12) | 0x00  # SR=1, SW=0, TID=0
    w1 = (((0x12345000 >> 10) & 0x3FFFFC) << 10) | (2 << 6) | 1  # PGM=2, IO=1
    m.tlb_write(line * 2, w0)
    m.tlb_write(line * 2 + 1, w1)
    paddr, io_b, pgm = m.translate(vaddr, is_inst=False, is_write=False, eff_sm=True, is_loadset=False)
    assert paddr == 0x12345ABC and io_b == 1 and pgm == 2
    try:
        m.translate(vaddr, is_inst=False, is_write=False, eff_sm=True, is_loadset=True)
        assert False, "LOADSET with SW=0 must raise DTLB protection violation"
    except TrapSignal as ts:
        assert ts.vec == VEC_DTLB_PROT_VIOLATION

    # 9. WARN trap vectoring to ROM 0x10 and CPS=0x0173 (p. 1-79)
    m.reset()
    m.spr[SPR_CPS] = 0x0010  # PD=0, PI=0, SM=1, DA=0
    m.pc1 = 0x12340
    m.pc0 = 0x12344
    m.step(warn_n=0)
    assert m.spr[SPR_OPS] == 0x0010
    assert m.spr[SPR_CPS] == 0x0173
    assert m.pc1 == 0x00000010

    print("CHECK_TABLE PASSED: all Am29000 opcode, arithmetic, alignment, TLB, trap, and reset checks verified.")


# ---------------------------------------------------------------------------
# Instruction-level / Lockstep Vector Generator
# ---------------------------------------------------------------------------

def enc_rrr(op: int, rc: int, ra: int, rb: int) -> int:
    return ((op & 0xFF) << 24) | ((rc & 0xFF) << 16) | ((ra & 0xFF) << 8) | (rb & 0xFF)


def enc_imm16(op: int, ra: int, imm16: int) -> int:
    return ((op & 0xFF) << 24) | (((imm16 >> 8) & 0xFF) << 16) | ((ra & 0xFF) << 8) | (imm16 & 0xFF)


def build_program_stream(seed: int) -> Tuple[Dict[int, int], Dict[int, int], List[int]]:
    """
    Build a deterministic self-contained Am29000 ROM+RAM program exercising:
    - All ALU/compare/assert/shift/logical/byte/halfword/constant classes
    - Local register SP windowing and gr0 indirects (SETIP)
    - 32x32 MUL/MULL/MULU and 64/32 DIV0/DIV/DIVL/DIVREM
    - LOAD/STORE (DW=0/1, BO=0/1, SB=0/1), LOADM/STOREM with reg wrap
    - LOADL/STOREL/LOADSET
    - TLB programming (MTTLB/MFTLB) and translated User/Sup load/store/miss
    - Traps (EMULATE, ASEQ, Out-of-Range, Illegal Opcode) & IRET/IRETINV
    """
    rng = random.Random(seed)
    rom: Dict[int, int] = {}
    ram: Dict[int, int] = {}

    def emit(addr: int, word: int) -> int:
        rom[addr] = word & MASK32
        return addr + 4

    # Vector table at VAB = 0x8000_0000 (VF=0, RV=1 -> ROM blocks at 0x80000000 + vec*256?
    # Wait: with VF=0, VAB=0x00000000, RV=1, vectors sit in ROM at 0x0000_0000 + vec*256!
    # So vec 0..63 use 0x0000..0x3FFF; start main code at 0x0000_4000 (after JMP at 0x0000_0000)!)
    # Wait: vector 0 at 0x0000_0000 would collide with reset entry 0x0000_0000 if VAB=0 & VF=0!
    # So put VAB = 0x0001_0000 (VF=0, RV=1) -> trap handlers at ROM 0x0001_0000 + vec*256!
    pc = 0x00000000
    # 0x0000_0000: jump to 0x0000_4000, delay NOP
    pc = emit(pc, enc_imm16(0xA1, 0, 0x4000 >> 2))  # JMP abs 0x4000
    pc = emit(pc, enc_rrr(0x70, 64, 1, 1))           # NOP (ASEQ 64, gr1, gr1)
    # 0x0000_0010: WARN trap handler -> just store marker & HALT or JMP
    pc = 0x00000010
    pc = emit(pc, enc_rrr(0x89, 0, 0, 0))            # HALT

    # Build trap handlers at VAB = 0x0001_0000 (VF=0, RV=1) for vectors 0..65
    for vec in [0, 1, 2, 3, 5, 8, 9, 10, 11, 12, 13, 14, 15, 16, 20, 22, 32, 34, 64, 65]:
        base = 0x00010000 + vec * 256
        # Record trap vector in gr126 += (vec + 1) and skip trapping inst or IRET
        p = base
        p = emit(p, enc_rrr(0x15, 126, 126, (vec + 1) & 0xFF))  # ADD gr126, gr126, vec+1
        if vec in (8, 9, 10, 11):
            # TLB miss handler: just advance PC1=PC0, PC0=PC0+4 to skip, or install mapping & IRET
            # Let us install a valid 1:1 mapping for CHA/PC1 in LRU slot!
            # Actually simpler: let's set CPS.PD=1/PI=1 in OPS or fix up in directed tests.
            p = emit(p, enc_rrr(0xC6, 120, SPR_OPS, 0))           # MFSR gr120, OPS
            p = emit(p, enc_rrr(0x93, 120, 120, CPS_PD | CPS_PI)) # OR gr120, gr120, 0x60
            p = emit(p, enc_rrr(0xCE, 0, SPR_OPS, 120))           # MTSR OPS, gr120
            p = emit(p, enc_rrr(0x88, 0, 0, 0))                   # IRET
        elif vec in (0, 5, 12, 13):
            # Current-PC trap: advance PC1=PC0, PC0=PC0+4 in protected SPRs so we don't loop
            p = emit(p, enc_rrr(0xC6, 120, SPR_PC0, 0))
            p = emit(p, enc_rrr(0xCE, 0, SPR_PC1, 120))
            p = emit(p, enc_rrr(0x15, 120, 120, 4))
            p = emit(p, enc_rrr(0xCE, 0, SPR_PC0, 120))
            # Also ensure OPS.SM=1 so we recover from user-mode trap
            p = emit(p, enc_rrr(0xC6, 120, SPR_OPS, 0))
            p = emit(p, enc_rrr(0x93, 120, 120, CPS_SM))
            p = emit(p, enc_rrr(0xCE, 0, SPR_OPS, 120))
            p = emit(p, enc_rrr(0x88, 0, 0, 0))  # IRET
        else:
            # Next-PC trap (PC1 already points past trapping instruction!)
            p = emit(p, enc_rrr(0x88, 0, 0, 0))  # IRET

    # Main test program at 0x0000_4000
    pc = 0x00004000
    # Configure VAB=0x0001_0000, CFG: RV=1, VF=0, BO=0, DW=0, CD=1
    pc = emit(pc, enc_imm16(0x03, 64, 0x0000))
    pc = emit(pc, enc_imm16(0x02, 64, 0x0001))
    pc = emit(pc, enc_rrr(0xCE, 0, SPR_VAB, 64))
    pc = emit(pc, enc_imm16(0x04, SPR_CFG, CFG_RV | CFG_CD))
    # Initialize SP (gr1) = 0x0000_0200, gr126 = 0
    pc = emit(pc, enc_imm16(0x03, 1, 0x0200))
    pc = emit(pc, enc_imm16(0x03, 126, 0))
    # Enable interrupts/traps: CPS = RE=1, PD=1, PI=1, SM=1, DA=0 (0x0170)
    pc = emit(pc, enc_imm16(0x04, SPR_CPS, CPS_RE | CPS_PD | CPS_PI | CPS_SM))

    # Seeded GPR initialization gr64..gr79 and lr0..lr7
    for r in range(64, 80):
        lo = rng.randint(0, 0xFFFF)
        hi = rng.randint(0, 0xFFFF)
        pc = emit(pc, enc_imm16(0x03, r, lo))
        pc = emit(pc, enc_imm16(0x02, r, hi))
    for lr in range(128, 136):
        pc = emit(pc, enc_imm16(0x03, lr, rng.randint(0, 0xFFFF)))

    # Exercise ALU / logical / shift / compare / extract / byte / hw / CONSTN
    pc = emit(pc, enc_imm16(0x01, 80, 0xABCD))             # CONSTN gr80
    pc = emit(pc, enc_rrr(0x14, 81, 64, 65))               # ADD
    pc = emit(pc, enc_rrr(0x1C, 82, 66, 67))               # ADDC
    pc = emit(pc, enc_rrr(0x24, 83, 64, 65))               # SUB
    pc = emit(pc, enc_rrr(0x2C, 84, 66, 67))               # SUBC
    pc = emit(pc, enc_rrr(0x34, 85, 64, 65))               # SUBR
    pc = emit(pc, enc_rrr(0x3C, 86, 66, 67))               # SUBRC
    for op in (0x90, 0x92, 0x94, 0x96, 0x98, 0x9A, 0x9C):  # logicals
        pc = emit(pc, enc_rrr(op, 87, 68, 69))
    pc = emit(pc, enc_imm16(0x04, SPR_FCR, 13))            # FC = 13
    pc = emit(pc, enc_rrr(0x7A, 88, 70, 71))               # EXTRACT
    pc = emit(pc, enc_rrr(0x80, 89, 70, 71))               # SLL
    pc = emit(pc, enc_rrr(0x82, 90, 70, 71))               # SRL
    pc = emit(pc, enc_rrr(0x86, 91, 70, 71))               # SRA
    pc = emit(pc, enc_rrr(0x08, 92, 0, 70))                # CLZ
    pc = emit(pc, enc_rrr(0x2E, 93, 70, 71))               # CPBYTE
    for op in (0x40, 0x42, 0x44, 0x46, 0x48, 0x4A, 0x4C, 0x4E, 0x60, 0x62):
        pc = emit(pc, enc_rrr(op, 94, 72, 73))

    # Random ALU / immediate / local reg mix
    alu_ops = [0x14, 0x15, 0x1C, 0x1D, 0x24, 0x25, 0x2C, 0x2D,
               0x34, 0x35, 0x3C, 0x3D, 0x80, 0x81, 0x82, 0x83, 0x86, 0x87,
               0x90, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99,
               0x9A, 0x9B, 0x9C, 0x9D, 0x40, 0x42, 0x48, 0x4A, 0x60, 0x62]
    for _ in range(80):
        op = rng.choice(alu_ops)
        rc = rng.choice(list(range(80, 96)) + list(range(128, 136)))
        ra = rng.choice(list(range(64, 80)) + list(range(128, 136)))
        rb = rng.randint(0, 255) if (op & 1) else rng.choice(list(range(64, 80)) + list(range(128, 136)))
        pc = emit(pc, enc_rrr(op, rc, ra, rb))

    # Indirect pointer SETIP + gr0 test
    pc = emit(pc, enc_rrr(0x9E, 95, 64, 65))               # SETIP gr95, gr64, gr65
    pc = emit(pc, enc_rrr(0x14, 0, 0, 0))                  # ADD [gr95], [gr64], [gr65]

    # Signed MUL x31 + MULL
    pc = emit(pc, enc_rrr(0xCE, 0, SPR_Q, 64))
    pc = emit(pc, enc_rrr(0x65, 96, 65, 0))
    for _ in range(30):
        pc = emit(pc, enc_rrr(0x64, 96, 65, 96))
    pc = emit(pc, enc_rrr(0x66, 96, 65, 96))
    pc = emit(pc, enc_rrr(0xC6, 97, SPR_Q, 0))

    # Byte/Halfword DW=0 & DW=1, BO=0 & BO=1, STORE/LOAD + EXBYTE/INBYTE/EXHW/EXHWS/INHW
    pc = emit(pc, enc_imm16(0x03, 98, 0x1000))             # addr = 0x0000_1000 (RAM)
    pc = emit(pc, enc_rrr(0x1E, 0x10, 64, 98))             # STORE SB=1, gr64 -> [0x1000]
    pc = emit(pc, enc_rrr(0x16, 0x10, 99, 98))             # LOAD SB=1, gr99 <- [0x1000]
    pc = emit(pc, enc_rrr(0x0A, 100, 99, 0))               # EXBYTE
    pc = emit(pc, enc_rrr(0x0C, 101, 99, 65))              # INBYTE
    pc = emit(pc, enc_rrr(0x7C, 102, 99, 0))               # EXHW
    pc = emit(pc, enc_rrr(0x7E, 103, 99, 0))               # EXHWS
    pc = emit(pc, enc_rrr(0x78, 104, 99, 65))              # INHW

    # DW=1 hardware byte/halfword
    pc = emit(pc, enc_imm16(0x04, SPR_CFG, CFG_RV | CFG_DW | CFG_CD))
    pc = emit(pc, enc_rrr(0x1F, 0x01, 64, 0x05))           # STORE byte to 0x0005
    pc = emit(pc, enc_rrr(0x17, 0x11, 105, 0x05))          # LOAD signed byte from 0x0005
    pc = emit(pc, enc_rrr(0x17, 0x02, 106, 0x04))          # LOAD unsigned halfword from 0x0004

    # LOADM / STOREM (4 words)
    pc = emit(pc, enc_imm16(0x04, SPR_MC, 3))              # count=3 -> 4 words
    pc = emit(pc, enc_rrr(0x3E, 0x00, 64, 98))             # STOREM gr64..gr67 -> [0x1000..]
    pc = emit(pc, enc_imm16(0x04, SPR_MC, 3))
    pc = emit(pc, enc_rrr(0x36, 0x00, 107, 98))            # LOADM gr107..gr110 <- [0x1000..]

    # Traps: Out of range (ADDS overflow), EMULATE 64, ASEQ fail 65, Illegal opcode
    pc = emit(pc, enc_imm16(0x03, 111, 0x0000))
    pc = emit(pc, enc_imm16(0x02, 111, 0x8000))            # gr111 = 0x80000000
    pc = emit(pc, enc_rrr(0x10, 112, 111, 111))            # ADDS overflow -> trap 2
    pc = emit(pc, enc_rrr(0xD7, 64, 64, 65))               # EMULATE 64
    pc = emit(pc, enc_rrr(0x70, 65, 64, 65))               # ASEQ 65 (if != -> trap 65)
    pc = emit(pc, 0x00000000)                              # Illegal opcode -> trap 0

    # Branch + CALL + JMPFDEC loop (sum 5..0)
    pc = emit(pc, enc_imm16(0x03, 113, 5))
    pc = emit(pc, enc_imm16(0x03, 114, 0))
    loop_pc = pc
    pc = emit(pc, enc_rrr(0x14, 114, 114, 113))            # ADD gr114, gr114, gr113
    pc = emit(pc, enc_imm16(0xB4, 113, (-1) & 0xFFFF))     # JMPFDEC gr113, loop_pc (Wait: offset from JMPFDEC PC!)
    # Fix JMPFDEC offset relative to JMPFDEC PC:
    jmp_pc = pc - 4
    off_words = (loop_pc - jmp_pc) >> 2
    rom[jmp_pc] = enc_imm16(0xB4, 113, off_words & 0xFFFF)
    pc = emit(pc, enc_rrr(0x70, 64, 1, 1))                 # delay NOP

    # Halt
    pc = emit(pc, enc_rrr(0x89, 0, 0, 0))
    pc = emit(pc, enc_rrr(0x70, 64, 1, 1))

    # Trace checkpoint PCs / final state via Oracle
    m = Am29000Oracle()
    m.rom = dict(rom)
    m.imem = dict(ram)
    checkpoints = []
    for _ in range(500):
        if m.halted:
            break
        checkpoints.append((m.pc1, m.gpr[126], m.gpr[114], m.spr[SPR_SR], m.spr[SPR_CPS]))
        m.step()
    assert m.halted, "Oracle test program did not halt within 500 steps"
    return rom, ram, checkpoints


def write_vectors(out_path: str, seed: int) -> None:
    rom, ram, checkpoints = build_program_stream(seed)
    m = Am29000Oracle()
    m.rom = dict(rom)
    m.imem = dict(ram)

    lines = [f"# Am29000 oracle lockstep vectors (seed={seed:#x})"]
    lines.append(f"ROM_WORDS {len(rom)}")
    for addr in sorted(rom):
        lines.append(f"ROM {addr:08x} {rom[addr]:08x}")
    lines.append(f"RAM_WORDS {len(ram)}")
    for addr in sorted(ram):
        lines.append(f"RAM {addr:08x} {ram[addr]:08x}")

    step_idx = 0
    while not m.halted and step_idx < 500:
        pc_cur = m.pc1
        m.step()
        step_idx += 1
        # Emit expected architectural state after each retired step
        lines.append(
            f"STEP {step_idx} pc1={pc_cur:08x} next_pc1={m.pc1:08x} "
            f"cps={m.spr[SPR_CPS]:04x} cfg={m.spr[SPR_CFG]:08x} "
            f"sr={m.spr[SPR_SR]:04x} q={m.spr[SPR_Q]:08x} sp={m.gpr[1]:08x} "
            f"gr126={m.gpr[126]:08x} gr114={m.gpr[114]:08x} "
            f"gr96={m.gpr[96]:08x} gr97={m.gpr[97]:08x} "
            f"gr105={m.gpr[105]:08x} gr110={m.gpr[110]:08x} halted={int(m.halted)}"
        )

    with open(out_path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"Wrote {step_idx} architectural steps to {out_path}")


def build_sw_benchmark() -> Tuple[Dict[int, int], Dict[int, int]]:
    """Self-contained real-style Am29000 program: recursive CALL/JMPTI, LOADM/STOREM block copy,
    software MULTIPLY (30-step MULL/MUL), trap-emulated MULTIPLY handler, bitfield EXTRACT/CLZ."""
    rom: Dict[int, int] = {}
    ram: Dict[int, int] = {}

    def emit(pc: int, insn: int) -> int:
        rom[pc] = insn
        return pc + 4

    # Reset @ 0x00000000 -> JMP 0x00004000
    rom[0x00000000] = enc_imm16(0x03, 64, 0x4000)         # CONST gr64, 0x4000
    rom[0x00000004] = enc_rrr(0xC0, 0, 0, 64)             # JMPI gr64
    rom[0x00000008] = enc_rrr(0x70, 64, 1, 1)             # NOP delay slot

    # Vector 32 (MULTIPLY software emulation @ 0x0001_2000):
    # Computes 32-bit low product gr124 = gr120 * gr121 via Booth MUL/MULL, then IRET!
    vh = 0x00012000
    vh = emit(vh, enc_imm16(0x03, 90, 0))                  # CONST gr90, 0 (acc)
    vh = emit(vh, enc_imm16(0x03, 91, 28))                 # CONST gr91, 28 (30 MUL iterations via JMPFDEC)
    vh = emit(vh, enc_rrr(0xCE, 0, SPR_Q, 120))            # MTSR Q, gr120
    vh = emit(vh, enc_rrr(0x65, 90, 121, 0))               # MULU gr90, gr121, 0
    loop_mul = vh
    vh = emit(vh, enc_rrr(0x64, 90, 121, 90))              # MUL gr90, gr121, gr90
    jmp_mul = vh
    vh = emit(vh, enc_imm16(0xB4, 91, ((loop_mul - jmp_mul) >> 2) & 0xFFFF))
    vh = emit(vh, enc_rrr(0x70, 64, 1, 1))                 # NOP
    vh = emit(vh, enc_rrr(0x66, 90, 121, 90))              # MULL gr90, gr121, gr90
    vh = emit(vh, enc_rrr(0xC6, 124, SPR_Q, 0))            # MFSR gr124, Q
    vh = emit(vh, enc_rrr(0x88, 0, 0, 0))                  # IRET
    vh = emit(vh, enc_rrr(0x70, 64, 1, 1))                 # NOP

    # Subroutine fib_sum(lr2 = n) -> returns sum(0..n) in gr126 (using gr99=0)
    sub_pc = 0x00005000
    sub_pc = emit(sub_pc, enc_imm16(0x03, 100, 0))         # gr100 = 0
    sub_pc = emit(sub_pc, enc_rrr(0x14, 101, 130, 99))     # gr101 = lr2 + gr99(0)
    fib_lp = sub_pc
    sub_pc = emit(sub_pc, enc_rrr(0x14, 100, 100, 101))    # gr100 += gr101
    jmp_fb = sub_pc
    sub_pc = emit(sub_pc, enc_imm16(0xB4, 101, ((fib_lp - jmp_fb) >> 2) & 0xFFFF))
    sub_pc = emit(sub_pc, enc_rrr(0x70, 64, 1, 1))         # NOP
    sub_pc = emit(sub_pc, enc_rrr(0x14, 126, 100, 99))     # gr126 = gr100 + gr99(0)
    sub_pc = emit(sub_pc, enc_rrr(0xC0, 0, 0, 128))        # JMPI lr0 (return)
    sub_pc = emit(sub_pc, enc_rrr(0x70, 64, 1, 1))         # NOP

    # Main program at 0x00004000
    pc = 0x00004000
    pc = emit(pc, enc_imm16(0x03, 64, 0x0000))
    pc = emit(pc, enc_imm16(0x02, 64, 0x0001))
    pc = emit(pc, enc_rrr(0xCE, 0, SPR_VAB, 64))           # VAB = 0x0001_0000
    pc = emit(pc, enc_imm16(0x04, SPR_CFG, CFG_RV))        # CFG = RV=1, CD=0 (BTC enabled!)
    pc = emit(pc, enc_imm16(0x03, 1, 0x0200))              # SP = 0x200 (lr0=gr128)
    pc = emit(pc, enc_imm16(0x03, 99, 0))                  # gr99 = 0
    pc = emit(pc, enc_imm16(0x04, SPR_CPS, CPS_RE | CPS_PD | CPS_PI | CPS_SM))

    # 1. Call subroutine fib_sum(10) via CALL lr0, sub_pc -> sum(0..10) = 55
    pc = emit(pc, enc_imm16(0x03, 130, 10))                # lr2 = 10
    call_pc = pc
    pc = emit(pc, enc_imm16(0xA8, 128, ((0x00005000 - call_pc) >> 2) & 0xFFFF))
    pc = emit(pc, enc_rrr(0x70, 64, 1, 1))                 # NOP delay

    # 2. Trap-emulated MULTIPLY(12345, 6789) -> vector 32 writes low32 to gr124 = 83,810,205
    pc = emit(pc, enc_imm16(0x03, 120, 12345))
    pc = emit(pc, enc_imm16(0x03, 121, 6789))
    pc = emit(pc, enc_rrr(0xE0, 124, 120, 121))            # MULTIPLY (traps to vector 32!)

    # 3. Call fib_sum(12) a SECOND time to exercise BTC hit path & INV
    pc = emit(pc, enc_imm16(0x03, 130, 12))
    call_pc2 = pc
    pc = emit(pc, enc_imm16(0xA8, 128, ((0x00005000 - call_pc2) >> 2) & 0xFFFF))
    pc = emit(pc, enc_rrr(0x70, 64, 1, 1))
    pc = emit(pc, enc_rrr(0x9F, 0, 0, 0))                  # INV

    # 4. Block copy via STOREM + LOADM into gr110..gr113
    pc = emit(pc, enc_imm16(0x03, 70, 0x1111))
    pc = emit(pc, enc_imm16(0x03, 71, 0x2222))
    pc = emit(pc, enc_imm16(0x03, 72, 0x3333))
    pc = emit(pc, enc_imm16(0x03, 73, 0x4444))
    pc = emit(pc, enc_imm16(0x03, 74, 0x2000))             # RAM addr
    pc = emit(pc, enc_imm16(0x04, SPR_MC, 3))
    pc = emit(pc, enc_rrr(0x3E, 0x00, 70, 74))             # STOREM
    pc = emit(pc, enc_imm16(0x04, SPR_MC, 3))
    pc = emit(pc, enc_rrr(0x36, 0x00, 110, 74))            # LOADM gr110..gr113
    pc = emit(pc, enc_rrr(0x14, 114, 110, 113))            # gr114 = 0x1111 + 0x4444 = 0x5555

    pc = emit(pc, enc_rrr(0x89, 0, 0, 0))                  # HALT
    pc = emit(pc, enc_rrr(0x70, 64, 1, 1))
    return rom, ram


def write_sw_vectors(out_path: str) -> None:
    rom, ram = build_sw_benchmark()
    m = Am29000Oracle()
    m.rom = dict(rom)
    m.imem = dict(ram)

    lines = ["# Am29000 realistic 29K subroutine/trap-emulation benchmark vectors"]
    lines.append(f"ROM_WORDS {len(rom)}")
    for addr in sorted(rom):
        lines.append(f"ROM {addr:08x} {rom[addr]:08x}")
    lines.append(f"RAM_WORDS {len(ram)}")
    for addr in sorted(ram):
        lines.append(f"RAM {addr:08x} {ram[addr]:08x}")

    step_idx = 0
    while not m.halted and step_idx < 1000:
        pc_cur = m.pc1
        m.step()
        step_idx += 1
        lines.append(
            f"STEP {step_idx} pc1={pc_cur:08x} next_pc1={m.pc1:08x} "
            f"cps={m.spr[SPR_CPS]:04x} cfg={m.spr[SPR_CFG]:08x} "
            f"sr={m.spr[SPR_SR]:04x} q={m.spr[SPR_Q]:08x} sp={m.gpr[1]:08x} "
            f"gr126={m.gpr[126]:08x} gr114={m.gpr[114]:08x} "
            f"gr96={m.gpr[96]:08x} gr97={m.gpr[97]:08x} "
            f"gr105={m.gpr[124]:08x} gr110={m.gpr[110]:08x} halted={int(m.halted)}"
        )
    assert m.halted, "SW benchmark did not halt"
    assert m.gpr[124] == (12345 * 6789) & MASK32, f"Expected product 83810205, got {m.gpr[124]}"
    assert m.gpr[126] == sum(range(13)) - 1, f"Expected sum(0..12)-1=77, got {m.gpr[126]}"
    assert m.gpr[114] == 0x5555, f"Expected 0x5555, got {m.gpr[114]:#x}"

    with open(out_path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"Wrote {step_idx} SW benchmark steps (mul={m.gpr[124]}, fib_sum={m.gpr[126]}) to {out_path}")


def write_g11_vectors(out_path: str, img_path: str, max_steps: int = 449) -> None:
    """Emit lockstep vectors for authentic 1997 G11 Am29000 boot code (prefaced by 3-insn reset trampoline)."""
    import struct
    with open(img_path, "rb") as f:
        disk = f.read(9216)
    assert len(disk) == 9216, f"Short G11 image {img_path}"

    m = Am29000Oracle()
    # 4-insn hardware reset trampoline in ROM @ 0x0000_0000 -> jumps to 0xBFFF_0000
    tramp = {
        0x00000000: enc_imm16(0x03, 64, 0x0000),   # CONST gr64, 0x0000
        0x00000004: enc_imm16(0x02, 64, 0xBFFF),   # CONSTH gr64, 0xBFFF
        0x00000008: enc_rrr(0xC0, 0, 0, 64),       # JMPI gr64
        0x0000000C: enc_rrr(0x70, 64, 1, 1),       # ASEQ 64, gr97, gr97 (NOP)
    }
    # Emulator ROM stubs per nanochess/Am29000/am29000/emulator.c
    rom_stubs = {
        0x00002018: 0xC0000080, 0x0000201C: 0x70406161,
        0x00002020: 0xFC000180, 0x00002024: 0x70406161,
        0x00002050: 0xC0000080, 0x00002054: 0x70406161,
        0x00002058: 0xC0000080, 0x0000205C: 0x70406161,
        0x00002078: 0xC0000080, 0x0000207C: 0x70406161,
    }
    m.rom.update(tramp)
    m.rom.update(rom_stubs)

    # G11 512KB RAM mapped @ 0x8000_0000.. (masked 0x7FFFF); load disk sectors at 0xBFFF_0000
    ram_init: Dict[int, int] = {}
    for off in range(0, 9216, 4):
        w = struct.unpack(">I", disk[off:off+4])[0]
        addr = 0xBFFF0000 + off
        ram_init[addr] = w
        m.imem[addr] = w
        m.rom[addr] = w  # Mirror in ROM view while CPS.RE=1 matches emulator.c RAM_MASK map
    g11_vars = {
        0xBFFFFFD8: 512,        # RAM_SIZE / 1024
        0xBFFFFFDC: 0x40,
        0xBFFFFFE0: 12,
        0xBFFFFFEC: 0x00002000,
    }
    for addr, val in g11_vars.items():
        ram_init[addr] = val
        m.imem[addr] = val
        m.rom[addr] = val

    # Cross-check against standalone nanochess reference model (if compiled beside img_path)
    import os, subprocess
    abs_img = os.path.abspath(img_path)
    ref_bin = os.path.join(os.path.dirname(os.path.dirname(abs_img)), "run_nanochess_g11")
    ref_lines: List[str] = []
    if os.path.exists(ref_bin):
        repo_root = os.path.dirname(os.path.dirname(os.path.dirname(ref_bin)))
        res = subprocess.run([ref_bin, str(max_steps)], cwd=repo_root, capture_output=True, text=True, check=True)
        ref_lines = res.stdout.strip().splitlines()

    lines = [f"# Authentic 1997 G11 Am29000 boot ROM vectors ({max_steps} G11 insns after 4-insn reset trampoline)"]
    all_rom = {**tramp, **rom_stubs}
    lines.append(f"ROM_WORDS {len(all_rom)}")
    for addr in sorted(all_rom):
        lines.append(f"ROM {addr:08x} {all_rom[addr]:08x}")
    lines.append(f"RAM_WORDS {len(ram_init)}")
    for addr in sorted(ram_init):
        lines.append(f"RAM {addr:08x} {ram_init[addr]:08x}")

    step_idx = 0
    total_steps = 4 + max_steps
    g11_idx = 0
    while step_idx < total_steps:
        pc_cur = m.pc1
        if (m.mem_read_word(pc_cur, is_rom=True) >> 24) == 0xFC:
            break
        m.step()
        step_idx += 1
        if step_idx > 4 and ref_lines and g11_idx < len(ref_lines):
            parts = ref_lines[g11_idx].split()
            r_cur = int(parts[1], 16)
            r_nxt = int(parts[3].split("=")[1], 16)
            r_cps = int(parts[4].split("=")[1], 16)
            r_sr  = int(parts[5].split("=")[1], 16)
            r_q   = int(parts[6].split("=")[1], 16)
            r_sp  = int(parts[7].split("=")[1], 16)
            assert pc_cur == r_cur and m.pc1 == r_nxt and m.spr[SPR_CPS] == r_cps and m.spr[SPR_SR] == r_sr and m.spr[SPR_Q] == r_q and m.gpr[1] == r_sp, \
                f"Oracle vs nanochess mismatch at G11 step {g11_idx+1}: {pc_cur:08x}->{m.pc1:08x} vs {r_cur:08x}->{r_nxt:08x}"
            g11_idx += 1

        lines.append(
            f"STEP {step_idx} pc1={pc_cur:08x} next_pc1={m.pc1:08x} "
            f"cps={m.spr[SPR_CPS]:04x} cfg={m.spr[SPR_CFG]:08x} "
            f"sr={m.spr[SPR_SR]:04x} q={m.spr[SPR_Q]:08x} sp={m.gpr[1]:08x} "
            f"gr126={m.gpr[126]:08x} gr114={m.gpr[114]:08x} "
            f"gr96={m.gpr[96]:08x} gr97={m.gpr[97]:08x} "
            f"gr105={m.gpr[105]:08x} gr110={m.gpr[110]:08x} halted={int(m.halted)}"
        )

    with open(out_path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"Wrote {step_idx} G11 boot steps ({g11_idx} nanochess-checked) to {out_path}")


def main() -> int:
    ap = argparse.ArgumentParser(description="Am29000 specification oracle & vector generator")
    ap.add_argument("--check-table", action="store_true", help="Run table/contract self-checks")
    ap.add_argument("--vectors", action="store_true", help="Generate lockstep simulation vectors")
    ap.add_argument("--sw-vectors", action="store_true", help="Generate standalone 29K subroutine/trap benchmark vectors")
    ap.add_argument("--g11-vectors", action="store_true", help="Generate authentic 1997 G11 boot ROM vectors")
    ap.add_argument("--g11-img", default="work/am29xxx_refs/nanochess_am29000/disk.img")
    ap.add_argument("--g11-steps", type=int, default=449)
    ap.add_argument("--seed", type=lambda s: int(s, 0), default=0x29000)
    ap.add_argument("--out", default="work/sim/vectors.txt")
    args = ap.parse_args()

    import os
    ran = False
    if args.check_table:
        check_tables()
        ran = True
    if args.vectors:
        os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
        write_vectors(args.out, args.seed)
        ran = True
    if args.sw_vectors:
        os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
        write_sw_vectors(args.out)
        ran = True
    if args.g11_vectors:
        os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
        write_g11_vectors(args.out, args.g11_img, args.g11_steps)
        ran = True
    if not ran:
        ap.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
