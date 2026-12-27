#!/usr/bin/env python3
"""Independent SPARC V8 + Tsunami SRMMU (TI TMS390S10 / microSPARC) oracle.

Derived from:
  - The SPARC Architecture Manual, Version 8 (1992, incl. Appendix H SRMMU)
  - Linux arch/sparc/include/asm/tsunami.h & arch/sparc/kernel/cpu.c
  - QEMU target/sparc/cpu.c & target/sparc/mmu_helper.c (Table H-6)
"""

MASK32 = 0xFFFFFFFF
MASK64 = 0xFFFFFFFFFFFFFFFF

TSUNAMI_MMU_IMPLVER = 0x41000000
TSUNAMI_CTPR_MASK = 0x007FFFF0
TSUNAMI_CTXR_MASK = 0x0000003F
TSUNAMI_SFSR_MASK = 0x00016FFF
TSUNAMI_TRCR_MASK = 0x0000003F

ASI_M_FLUSH_PROBE = 0x03
ASI_M_MMUREGS = 0x04
ASI_USER_INST = 0x08
ASI_SUPER_INST = 0x09
ASI_USER_DATA = 0x0A
ASI_SUPER_DATA = 0x0B
ASI_M_BYPASS = 0x20
ASI_M_IC_FLCLEAR = 0x36
ASI_M_DC_FLCLEAR = 0x37

# Table H-6 permission matrix (FT: 0=OK, 2=Protection, 3=Privilege)
ACCESS_TABLE = (
    (0, 0, 0, 0, 2, 0, 3, 3),  # AT=0 user load
    (0, 0, 0, 0, 2, 0, 0, 0),  # AT=1 super load
    (2, 2, 0, 0, 0, 2, 3, 3),  # AT=2 user exec
    (2, 2, 0, 0, 0, 2, 0, 0),  # AT=3 super exec
    (2, 0, 2, 0, 2, 2, 3, 3),  # AT=4 user store
    (2, 0, 2, 0, 2, 0, 2, 0),  # AT=5 super store
    (2, 2, 2, 0, 2, 2, 3, 3),  # AT=6 user exec+store
    (2, 2, 2, 0, 2, 2, 2, 0),  # AT=7 super exec+store
)


def sext(val: int, bits: int) -> int:
    sign = 1 << (bits - 1)
    val &= (1 << bits) - 1
    return (val ^ sign) - sign


def u32(val: int) -> int:
    return val & MASK32


def s32(val: int) -> int:
    val &= MASK32
    return val - 0x100000000 if (val & 0x80000000) else val


def s64(val: int) -> int:
    val &= MASK64
    return val - 0x10000000000000000 if (val & 0x8000000000000000) else val


class SparcV8TsunamiOracle:
    def __init__(self, nwindows: int = 7, mem_size: int = 262144):
        self.nwindows = nwindows
        self.mem = bytearray(mem_size)
        self.reset()

    def reset(self):
        self.pc = 0
        self.npc = 4
        self.annul = False
        self.y = 0
        self.icc = 0  # {N, Z, V, C}
        self.ec = 0
        self.ef = 0
        self.pil = 0
        self.s = 1
        self.ps = 0
        self.et = 0
        self.cwp = 0
        self.wim = 0
        self.tba = 0
        self.tbr_tt = 0
        self.error_mode = False
        # Tsunami SRMMU registers
        self.mcr_lo = 0
        self.ctpr = 0
        self.ctxr = 0
        self.sfsr = 0
        self.sfar = 0
        self.trcr = 0
        self.regs = [0] * (8 + self.nwindows * 16)
        self.trace = []

    def _map_reg(self, r: int, cwp: int) -> int:
        if r < 8:
            return r
        if r < 24:
            return 8 + cwp * 16 + (r - 8)
        next_cwp = (cwp + 1) % self.nwindows
        return 8 + next_cwp * 16 + (r - 24)

    def rreg(self, r: int, cwp=None) -> int:
        if r == 0:
            return 0
        return self.regs[self._map_reg(r, self.cwp if cwp is None else cwp)]

    def wreg(self, r: int, val: int, cwp=None):
        if r != 0:
            self.regs[self._map_reg(r, self.cwp if cwp is None else cwp)] = u32(val)

    def psr(self) -> int:
        return (
            (4 << 28)  # impl = TI
            | (1 << 24)  # ver = microSPARC (Tsunami)
            | ((self.icc & 0xF) << 20)
            | ((self.ec & 1) << 13)
            | ((self.ef & 1) << 12)
            | ((self.pil & 0xF) << 8)
            | ((self.s & 1) << 7)
            | ((self.ps & 1) << 6)
            | ((self.et & 1) << 5)
            | (self.cwp & 0x1F)
        )

    def tbr(self) -> int:
        return ((self.tba & 0xFFFFF) << 12) | ((self.tbr_tt & 0xFF) << 4)

    def mcr(self) -> int:
        return TSUNAMI_MMU_IMPLVER | (self.mcr_lo & 0x00FFFFFF)

    def _read_u8(self, paddr: int) -> int:
        return self.mem[paddr % len(self.mem)]

    def _write_u8(self, paddr: int, val: int):
        self.mem[paddr % len(self.mem)] = val & 0xFF

    def _read_u16(self, paddr: int) -> int:
        return (self._read_u8(paddr) << 8) | self._read_u8(paddr + 1)

    def _write_u16(self, paddr: int, val: int):
        self._write_u8(paddr, (val >> 8) & 0xFF)
        self._write_u8(paddr + 1, val & 0xFF)

    def _read_u32(self, paddr: int) -> int:
        return (
            (self._read_u8(paddr) << 24)
            | (self._read_u8(paddr + 1) << 16)
            | (self._read_u8(paddr + 2) << 8)
            | self._read_u8(paddr + 3)
        )

    def _write_u32(self, paddr: int, val: int):
        self._write_u8(paddr, (val >> 24) & 0xFF)
        self._write_u8(paddr + 1, (val >> 16) & 0xFF)
        self._write_u8(paddr + 2, (val >> 8) & 0xFF)
        self._write_u8(paddr + 3, val & 0xFF)

    def _rec(self, cur_pc: int, inst: int, trap: int = 0, tt: int = 0):
        self.trace.append((
            cur_pc, inst, trap, tt & 0xFF,
            self.psr(), self.wim, self.tbr(), self.y,
            self.mcr(), self.sfsr, self.sfar,
        ))

    def _eval_icc(self, cond: int) -> bool:
        n = (self.icc >> 3) & 1
        z = (self.icc >> 2) & 1
        v = (self.icc >> 1) & 1
        c = self.icc & 1
        return (
            False,
            bool(z),
            bool(z or (n ^ v)),
            bool(n ^ v),
            bool(c or z),
            bool(c),
            bool(n),
            bool(v),
            True,
            not z,
            not (z or (n ^ v)),
            not (n ^ v),
            not (c or z),
            not c,
            not n,
            not v,
        )[cond]

    def _take_trap(self, tt: int, cur_pc: int, inst: int):
        if not self.et:
            self.error_mode = True
            self._rec(cur_pc, inst, 1, tt)
            return
        new_cwp = (self.cwp - 1) % self.nwindows
        self.et = 0
        self.ps = self.s
        self.s = 1
        self.cwp = new_cwp
        self.wreg(17, self.pc, cwp=new_cwp)
        self.wreg(18, self.npc, cwp=new_cwp)
        self.tbr_tt = tt & 0xFF
        vec = ((self.tba & 0xFFFFF) << 12) | ((tt & 0xFF) << 4)
        self.pc = vec
        self.npc = u32(vec + 4)
        self.annul = False
        self._rec(cur_pc, inst, 1, tt)

    def _srmmu_translate(self, va: int, is_write: int, is_exec: int, is_super: int):
        """Returns (ok, pa, suppressed_nf). On fault sets SFSR/SFAR."""
        at = (is_write << 2) | (is_exec << 1) | is_super

        def fault(lvl: int, ft: int):
            ow = 1 if self.sfsr != 0 else 0
            self.sfsr = ((lvl << 8) | (at << 5) | (ft << 2) | 2 | ow) & TSUNAMI_SFSR_MASK
            self.sfar = u32(va)
            if (self.mcr_lo & 2) and not is_exec:
                return (False, 0, True)  # NF suppresses data trap
            return (False, 0, False)

        # L0: Context table
        l0_addr = u32((self.ctpr << 4) + (self.ctxr << 2))
        entry = self._read_u32(l0_addr)
        et = entry & 3
        if et == 0:
            return fault(0, 1)
        if et != 1:
            return fault(0, 4)

        # L1: Region (16 MB page if et==2)
        l1_addr = u32(((entry & ~3) << 4) + (((va >> 24) & 0xFF) << 2))
        entry = self._read_u32(l1_addr)
        et = entry & 3
        if et == 0:
            return fault(1, 1)
        if et == 3:
            return fault(1, 4)
        if et == 2:
            ft = ACCESS_TABLE[at][(entry >> 2) & 7]
            if ft:
                return fault(1, ft)
            pa = u32(((entry & 0xFFFFFF00) << 4) | (va & 0x00FFFFFF))
            pte_addr = l1_addr
        else:
            # L2: Segment (256 KB page if et==2)
            l2_addr = u32(((entry & ~3) << 4) + (((va >> 18) & 0x3F) << 2))
            entry = self._read_u32(l2_addr)
            et = entry & 3
            if et == 0:
                return fault(2, 1)
            if et == 3:
                return fault(2, 4)
            if et == 2:
                ft = ACCESS_TABLE[at][(entry >> 2) & 7]
                if ft:
                    return fault(2, ft)
                pa = u32(((entry & 0xFFFFFF00) << 4) | (va & 0x0003FFFF))
                pte_addr = l2_addr
            else:
                # L3: Page (4 KB)
                l3_addr = u32(((entry & ~3) << 4) + (((va >> 12) & 0x3F) << 2))
                entry = self._read_u32(l3_addr)
                et = entry & 3
                if et == 0:
                    return fault(3, 1)
                if et != 2:
                    return fault(3, 4)
                ft = ACCESS_TABLE[at][(entry >> 2) & 7]
                if ft:
                    return fault(3, ft)
                pa = u32(((entry & 0xFFFFFF00) << 4) | (va & 0x00000FFF))
                pte_addr = l3_addr

        # Update R (bit 5) and M (bit 6 on write)
        new_entry = entry | 0x20
        if is_write:
            new_entry |= 0x40
        if new_entry != entry:
            self._write_u32(pte_addr, new_entry)
        return (True, pa, False)

    def _srmmu_probe(self, va: int, ptype: int) -> int:
        va &= 0xFFFFF000
        l0_addr = u32((self.ctpr << 4) + (self.ctxr << 2))
        e = self._read_u32(l0_addr)
        et = e & 3
        if ptype == 3:
            return e if et in (1, 2) else 0
        if et != 1:
            return 0
        l1_addr = u32(((e & ~3) << 4) + (((va >> 24) & 0xFF) << 2))
        e = self._read_u32(l1_addr)
        et = e & 3
        if ptype == 2 or et != 1:
            return e if et in (1, 2) else 0
        l2_addr = u32(((e & ~3) << 4) + (((va >> 18) & 0x3F) << 2))
        e = self._read_u32(l2_addr)
        et = e & 3
        if ptype == 1 or et != 1:
            return e if et in (1, 2) else 0
        l3_addr = u32(((e & ~3) << 4) + (((va >> 12) & 0x3F) << 2))
        e = self._read_u32(l3_addr)
        return e if (e & 3) == 2 else 0

    def step(self, irl: int = 0):
        if self.error_mode:
            return
        if self.et and (irl == 15 or irl > self.pil):
            self._take_trap(0x10 | (irl & 0xF), self.pc, 0)
            return
        if self.annul:
            self.annul = False
            self.pc = self.npc
            self.npc = u32(self.npc + 4)
            return

        cur_pc = self.pc
        if self.mcr_lo & 1:
            ok, pa, _ = self._srmmu_translate(cur_pc, 0, 1, self.s)
            if not ok:
                self._take_trap(0x01, cur_pc, 0)
                return
            inst = self._read_u32(pa)
        else:
            inst = self._read_u32(cur_pc)

        op = (inst >> 30) & 3
        rd = (inst >> 25) & 0x1F
        op2 = (inst >> 22) & 7
        op3 = (inst >> 19) & 0x3F
        rs1 = (inst >> 14) & 0x1F
        i_bit = (inst >> 13) & 1
        rs2 = inst & 0x1F
        a_bit = (inst >> 29) & 1
        cond = (inst >> 25) & 0xF
        imm22 = inst & 0x3FFFFF
        disp30 = inst & 0x3FFFFFFF
        asi = (inst >> 5) & 0xFF
        simm13 = sext(inst & 0x1FFF, 13)

        op1 = self.rreg(rs1)
        op2_val = u32(simm13) if i_bit else self.rreg(rs2)
        eff = u32(op1 + op2_val)

        if op == 1:  # CALL
            self.wreg(15, cur_pc)
            self.pc = self.npc
            self.npc = u32(cur_pc + (disp30 << 2))
            self._rec(cur_pc, inst)
            return

        if op == 0:  # Format 2
            if op2 == 4:  # SETHI
                self.wreg(rd, (imm22 << 10) & MASK32)
                self.pc = self.npc
                self.npc = u32(self.npc + 4)
                self._rec(cur_pc, inst)
                return
            if op2 == 2:  # Bicc
                taken = self._eval_icc(cond)
                disp = sext(imm22, 22) << 2
                if taken:
                    self.pc = self.npc
                    self.npc = u32(cur_pc + disp)
                    self.annul = (cond == 8) and bool(a_bit)
                else:
                    self.pc = self.npc
                    self.npc = u32(self.npc + 4)
                    self.annul = bool(a_bit)
                self._rec(cur_pc, inst)
                return
            if op2 == 6:
                self._take_trap(0x04, cur_pc, inst)
                return
            if op2 == 7:
                self._take_trap(0x24, cur_pc, inst)
                return
            self._take_trap(0x02, cur_pc, inst)
            return

        if op == 2:  # ALU / Control / Special
            c_in = self.icc & 1
            n_in = (self.icc >> 3) & 1
            v_in = (self.icc >> 1) & 1

            def finish(res=None, new_icc=None, write_rd=True):
                if write_rd and res is not None:
                    self.wreg(rd, res)
                if new_icc is not None:
                    self.icc = new_icc
                self.pc = self.npc
                self.npc = u32(self.npc + 4)
                self._rec(cur_pc, inst)

            if op3 in (0x00, 0x10, 0x08, 0x18):
                carry = c_in if op3 in (0x08, 0x18) else 0
                total = op1 + op2_val + carry
                res = u32(total)
                ovf = int(((op1 ^ ~op2_val) & (op1 ^ res) & 0x80000000) != 0)
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | (ovf << 1) | int(total > MASK32)
                finish(res, icc_new if op3 in (0x10, 0x18) else None)
                return
            if op3 in (0x04, 0x14, 0x0C, 0x1C):
                borrow = c_in if op3 in (0x0C, 0x1C) else 0
                total = op1 - op2_val - borrow
                res = u32(total)
                ovf = int(((op1 ^ op2_val) & (op1 ^ res) & 0x80000000) != 0)
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | (ovf << 1) | int(total < 0)
                finish(res, icc_new if op3 in (0x14, 0x1C) else None)
                return
            if op3 in (0x01, 0x11):
                res = op1 & op2_val
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x11 else None)
                return
            if op3 in (0x05, 0x15):
                res = op1 & u32(~op2_val)
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x15 else None)
                return
            if op3 in (0x02, 0x12):
                res = op1 | op2_val
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x12 else None)
                return
            if op3 in (0x06, 0x16):
                res = op1 | u32(~op2_val)
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x16 else None)
                return
            if op3 in (0x03, 0x13):
                res = op1 ^ op2_val
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x13 else None)
                return
            if op3 in (0x07, 0x17):
                res = u32(~(op1 ^ op2_val))
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x17 else None)
                return
            if op3 in (0x0A, 0x1A):  # UMUL / UMULcc
                prod = op1 * op2_val
                res = u32(prod)
                self.y = u32(prod >> 32)
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2)
                finish(res, icc_new if op3 == 0x1A else None)
                return
            if op3 in (0x0B, 0x1B):  # SMUL / SMULcc
                prod = s32(op1) * s32(op2_val)
                res = u32(prod)
                self.y = u32((prod & MASK64) >> 32)
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2)
                finish(res, icc_new if op3 == 0x1B else None)
                return
            if op3 in (0x0E, 0x1E):  # UDIV / UDIVcc
                if op2_val == 0:
                    self._take_trap(0x2A, cur_pc, inst)
                    return
                dvd = (self.y << 32) | op1
                q = dvd // op2_val
                ovf = int(q > MASK32)
                res = MASK32 if ovf else u32(q)
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | (ovf << 1)
                finish(res, icc_new if op3 == 0x1E else None)
                return
            if op3 in (0x0F, 0x1F):  # SDIV / SDIVcc
                dvs = s32(op2_val)
                if dvs == 0:
                    self._take_trap(0x2A, cur_pc, inst)
                    return
                dvd = s64((self.y << 32) | op1)
                # Truncate toward zero (C/SPARC V8 semantics)
                q = int(abs(dvd) // abs(dvs))
                if (dvd < 0) ^ (dvs < 0):
                    q = -q
                if q > 0x7FFFFFFF:
                    res, ovf = 0x7FFFFFFF, 1
                elif q < -0x80000000:
                    res, ovf = 0x80000000, 1
                else:
                    res, ovf = u32(q), 0
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | (ovf << 1)
                finish(res, icc_new if op3 == 0x1F else None)
                return
            if op3 in (0x20, 0x22):
                total = op1 + op2_val
                res = u32(total)
                ovf = int(((op1 ^ ~op2_val) & (op1 ^ res) & 0x80000000) != 0)
                tag_err = int((op1 & 3) != 0 or (op2_val & 3) != 0)
                if op3 == 0x22 and (ovf or tag_err):
                    self._take_trap(0x0A, cur_pc, inst)
                else:
                    icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | ((ovf | tag_err) << 1) | int(total > MASK32)
                    finish(res, icc_new)
                return
            if op3 in (0x21, 0x23):
                total = op1 - op2_val
                res = u32(total)
                ovf = int(((op1 ^ op2_val) & (op1 ^ res) & 0x80000000) != 0)
                tag_err = int((op1 & 3) != 0 or (op2_val & 3) != 0)
                if op3 == 0x23 and (ovf or tag_err):
                    self._take_trap(0x0A, cur_pc, inst)
                else:
                    icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | ((ovf | tag_err) << 1) | int(total < 0)
                    finish(res, icc_new)
                return
            if op3 == 0x24:  # MULSCC
                s1 = ((n_in ^ v_in) << 31) | (op1 >> 1)
                s2 = op2_val if (self.y & 1) else 0
                total = s1 + s2
                res = u32(total)
                ovf = int(((s1 ^ ~s2) & (s1 ^ res) & 0x80000000) != 0)
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | (ovf << 1) | int(total > MASK32)
                self.y = ((op1 & 1) << 31) | (self.y >> 1)
                finish(res, icc_new)
                return
            if op3 == 0x25:
                finish(u32(op1 << (op2_val & 0x1F)))
                return
            if op3 == 0x26:
                finish(op1 >> (op2_val & 0x1F))
                return
            if op3 == 0x27:
                finish(u32(s32(op1) >> (op2_val & 0x1F)))
                return
            if op3 == 0x28:  # RDY / STBAR / RDASR
                if rs1 == 0:
                    finish(self.y)
                elif rs1 == 15:
                    finish(write_rd=False)
                else:
                    self._take_trap(0x02, cur_pc, inst)
                return
            if op3 == 0x30:  # WRY / WRASR
                if rd == 0:
                    self.y = op1 ^ op2_val
                    finish(write_rd=False)
                else:
                    self._take_trap(0x02, cur_pc, inst)
                return
            if op3 == 0x29:  # RDPSR
                if not self.s:
                    self._take_trap(0x03, cur_pc, inst)
                else:
                    finish(self.psr())
                return
            if op3 == 0x31:  # WRPSR
                val = op1 ^ op2_val
                if not self.s:
                    self._take_trap(0x03, cur_pc, inst)
                elif (val & 0x1F) >= self.nwindows:
                    self._take_trap(0x02, cur_pc, inst)
                else:
                    self.icc = (val >> 20) & 0xF
                    self.ec = (val >> 13) & 1
                    self.ef = (val >> 12) & 1
                    self.pil = (val >> 8) & 0xF
                    self.s = (val >> 7) & 1
                    self.ps = (val >> 6) & 1
                    self.et = (val >> 5) & 1
                    self.cwp = val & 0x1F
                    finish(write_rd=False)
                return
            if op3 == 0x2A:  # RDWIM
                if not self.s:
                    self._take_trap(0x03, cur_pc, inst)
                else:
                    finish(self.wim)
                return
            if op3 == 0x32:  # WRWIM
                if not self.s:
                    self._take_trap(0x03, cur_pc, inst)
                else:
                    self.wim = (op1 ^ op2_val) & ((1 << self.nwindows) - 1)
                    finish(write_rd=False)
                return
            if op3 == 0x2B:  # RDTBR
                if not self.s:
                    self._take_trap(0x03, cur_pc, inst)
                else:
                    finish(self.tbr())
                return
            if op3 == 0x33:  # WRTBR
                if not self.s:
                    self._take_trap(0x03, cur_pc, inst)
                else:
                    self.tba = ((op1 ^ op2_val) >> 12) & 0xFFFFF
                    finish(write_rd=False)
                return
            if op3 == 0x3C:  # SAVE
                new_cwp = (self.cwp - 1) % self.nwindows
                if (self.wim >> new_cwp) & 1:
                    self._take_trap(0x05, cur_pc, inst)
                else:
                    self.cwp = new_cwp
                    self.wreg(rd, eff)
                    finish(write_rd=False)
                return
            if op3 == 0x3D:  # RESTORE
                new_cwp = (self.cwp + 1) % self.nwindows
                if (self.wim >> new_cwp) & 1:
                    self._take_trap(0x06, cur_pc, inst)
                else:
                    self.cwp = new_cwp
                    self.wreg(rd, eff)
                    finish(write_rd=False)
                return
            if op3 == 0x38:  # JMPL
                if eff & 3:
                    self._take_trap(0x07, cur_pc, inst)
                else:
                    self.wreg(rd, cur_pc)
                    self.pc = self.npc
                    self.npc = eff
                    self._rec(cur_pc, inst)
                return
            if op3 == 0x39:  # RETT
                new_cwp = (self.cwp + 1) % self.nwindows
                if self.et:
                    self._take_trap(0x03 if not self.s else 0x02, cur_pc, inst)
                elif not self.s:
                    self._take_trap(0x03, cur_pc, inst)
                elif (self.wim >> new_cwp) & 1:
                    self._take_trap(0x06, cur_pc, inst)
                elif eff & 3:
                    self._take_trap(0x07, cur_pc, inst)
                else:
                    self.cwp = new_cwp
                    self.s = self.ps
                    self.et = 1
                    self.pc = self.npc
                    self.npc = eff
                    self._rec(cur_pc, inst)
                return
            if op3 == 0x3A:  # Ticc
                if self._eval_icc(cond):
                    tnum = (op1 + (inst & 0x7F if i_bit else self.rreg(rs2))) & 0x7F
                    self._take_trap(0x80 | tnum, cur_pc, inst)
                else:
                    finish(write_rd=False)
                return
            if op3 == 0x3B:  # FLUSH
                finish(write_rd=False)
                return
            if op3 in (0x34, 0x35):
                self._take_trap(0x04, cur_pc, inst)
                return
            if op3 in (0x36, 0x37):
                self._take_trap(0x24, cur_pc, inst)
                return
            self._take_trap(0x02, cur_pc, inst)
            return

        if op == 3:  # Load / Store / SRMMU ASIs
            if 0x20 <= op3 <= 0x27:
                self._take_trap(0x04, cur_pc, inst)
                return
            if 0x30 <= op3 <= 0x37:
                self._take_trap(0x24, cur_pc, inst)
                return
            is_alt = bool(op3 & 0x10)
            if is_alt and i_bit:
                self._take_trap(0x02, cur_pc, inst)
                return
            if is_alt and not self.s:
                self._take_trap(0x03, cur_pc, inst)
                return

            eff_asi = asi if is_alt else (ASI_SUPER_DATA if self.s else ASI_USER_DATA)

            def done_ldst():
                self.pc = self.npc
                self.npc = u32(self.npc + 4)
                self._rec(cur_pc, inst)

            # ASI 0x04: Tsunami SRMMU registers
            if is_alt and asi == ASI_M_MMUREGS:
                if eff & 3:
                    self._take_trap(0x07, cur_pc, inst)
                    return
                reg = (eff >> 8) & 0x1F
                if op3 == 0x10:  # LDA
                    if reg == 0x00:
                        val = self.mcr()
                    elif reg == 0x01:
                        val = self.ctpr
                    elif reg == 0x02:
                        val = self.ctxr
                    elif reg == 0x03:
                        val = self.sfsr
                        self.sfsr = 0
                    elif reg == 0x04:
                        val = self.sfar
                    elif reg == 0x10:
                        val = self.trcr
                    elif reg == 0x13:
                        val = self.sfsr
                    elif reg == 0x14:
                        val = self.sfar
                    else:
                        val = 0
                    self.wreg(rd, val)
                    done_ldst()
                elif op3 == 0x14:  # STA
                    wval = self.rreg(rd)
                    if reg == 0x00:
                        self.mcr_lo = wval & 0x00FFFFFF
                    elif reg == 0x01:
                        self.ctpr = wval & TSUNAMI_CTPR_MASK
                    elif reg == 0x02:
                        self.ctxr = wval & TSUNAMI_CTXR_MASK
                    elif reg == 0x10:
                        self.trcr = wval & TSUNAMI_TRCR_MASK
                    elif reg == 0x13:
                        self.sfsr = wval & TSUNAMI_SFSR_MASK
                    elif reg == 0x14:
                        self.sfar = wval
                    done_ldst()
                else:
                    self._take_trap(0x02, cur_pc, inst)
                return

            # ASI 0x03: Flush / Probe
            if is_alt and asi == ASI_M_FLUSH_PROBE:
                if eff & 3:
                    self._take_trap(0x07, cur_pc, inst)
                    return
                if op3 == 0x14:  # STA flush
                    done_ldst()
                elif op3 == 0x10:  # LDA probe
                    self.wreg(rd, self._srmmu_probe(eff, (eff >> 8) & 0xF))
                    done_ldst()
                else:
                    self._take_trap(0x02, cur_pc, inst)
                return

            # ASI 0x36 / 0x37: Tsunami cache flash clear
            if is_alt and asi in (ASI_M_IC_FLCLEAR, ASI_M_DC_FLCLEAR):
                if eff & 3:
                    self._take_trap(0x07, cur_pc, inst)
                    return
                if op3 == 0x14:
                    done_ldst()
                else:
                    self._take_trap(0x02, cur_pc, inst)
                return

            base_op = op3 & 0x0F
            if base_op not in (0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x09, 0x0A, 0x0D, 0x0F):
                self._take_trap(0x02, cur_pc, inst)
                return
            if base_op in (0x03, 0x07):
                if rd & 1:
                    self._take_trap(0x02, cur_pc, inst)
                    return
                if eff & 7:
                    self._take_trap(0x07, cur_pc, inst)
                    return
            elif base_op in (0x00, 0x04, 0x0F) and (eff & 3):
                self._take_trap(0x07, cur_pc, inst)
                return
            elif base_op in (0x02, 0x06, 0x0A) and (eff & 1):
                self._take_trap(0x07, cur_pc, inst)
                return

            is_store = base_op in (0x04, 0x05, 0x06, 0x07)
            is_atomic = base_op in (0x0D, 0x0F)
            is_bypass = (eff_asi >> 4) == 0x2
            pa = eff
            if (self.mcr_lo & 1) and not is_bypass and eff_asi in (ASI_USER_INST, ASI_SUPER_INST, ASI_USER_DATA, ASI_SUPER_DATA):
                is_exec = 1 if eff_asi in (ASI_USER_INST, ASI_SUPER_INST) else 0
                is_sup = 1 if eff_asi in (ASI_SUPER_INST, ASI_SUPER_DATA) else 0
                ok, pa, nf_suppress = self._srmmu_translate(eff, 1 if (is_store or is_atomic) else 0, is_exec, is_sup)
                if not ok:
                    if nf_suppress:
                        if not is_store and not is_atomic:
                            self.wreg(rd, 0)
                            if base_op == 0x03:
                                self.wreg(rd | 1, 0)
                        done_ldst()
                        return
                    self._take_trap(0x09, cur_pc, inst)
                    return

            if base_op == 0x00:
                self.wreg(rd, self._read_u32(pa))
            elif base_op == 0x01:
                self.wreg(rd, self._read_u8(pa))
            elif base_op == 0x09:
                self.wreg(rd, u32(sext(self._read_u8(pa), 8)))
            elif base_op == 0x02:
                self.wreg(rd, self._read_u16(pa))
            elif base_op == 0x0A:
                self.wreg(rd, u32(sext(self._read_u16(pa), 16)))
            elif base_op == 0x03:
                self.wreg(rd, self._read_u32(pa))
                self.wreg(rd | 1, self._read_u32(pa + 4))
            elif base_op == 0x04:
                self._write_u32(pa, self.rreg(rd))
            elif base_op == 0x05:
                self._write_u8(pa, self.rreg(rd))
            elif base_op == 0x06:
                self._write_u16(pa, self.rreg(rd))
            elif base_op == 0x07:
                self._write_u32(pa, self.rreg(rd))
                self._write_u32(pa + 4, self.rreg(rd | 1))
            elif base_op == 0x0D:
                old = self._read_u8(pa)
                self._write_u8(pa, 0xFF)
                self.wreg(rd, old)
            elif base_op == 0x0F:
                old = self._read_u32(pa)
                self._write_u32(pa, self.rreg(rd))
                self.wreg(rd, old)
            done_ldst()
