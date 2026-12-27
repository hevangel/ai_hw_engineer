#!/usr/bin/env python3
"""Independent SPARC V7 (Fujitsu MB86900) ISA reference oracle.

Derived directly from The SPARC Architecture Manual, Version 7 (1987) / Version 8 (1992).
"""

MASK32 = 0xFFFFFFFF


def sext(val: int, bits: int) -> int:
    sign = 1 << (bits - 1)
    val &= (1 << bits) - 1
    return (val ^ sign) - sign


def u32(val: int) -> int:
    return val & MASK32


def s32(val: int) -> int:
    val &= MASK32
    return val - 0x100000000 if (val & 0x80000000) else val


class SparcV7Oracle:
    def __init__(self, nwindows: int = 7, mem_size: int = 65536):
        self.nwindows = nwindows
        self.mem = bytearray(mem_size)
        self.asi_log = []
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
        self.regs = [0] * (8 + self.nwindows * 16)
        self.trace = []

    def load_words(self, base_addr: int, words):
        for i, w in enumerate(words):
            self._write_u32(base_addr + i * 4, w)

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
            (0 << 28)  # impl = Fujitsu
            | (0 << 24)  # ver = MB86900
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

    def _read_u8(self, addr: int) -> int:
        return self.mem[addr % len(self.mem)]

    def _write_u8(self, addr: int, val: int):
        self.mem[addr % len(self.mem)] = val & 0xFF

    def _read_u16(self, addr: int) -> int:
        return (self._read_u8(addr) << 8) | self._read_u8(addr + 1)

    def _write_u16(self, addr: int, val: int):
        self._write_u8(addr, (val >> 8) & 0xFF)
        self._write_u8(addr + 1, val & 0xFF)

    def _read_u32(self, addr: int) -> int:
        return (
            (self._read_u8(addr) << 24)
            | (self._read_u8(addr + 1) << 16)
            | (self._read_u8(addr + 2) << 8)
            | self._read_u8(addr + 3)
        )

    def _write_u32(self, addr: int, val: int):
        self._write_u8(addr, (val >> 24) & 0xFF)
        self._write_u8(addr + 1, (val >> 16) & 0xFF)
        self._write_u8(addr + 2, (val >> 8) & 0xFF)
        self._write_u8(addr + 3, val & 0xFF)

    def _eval_icc(self, cond: int) -> bool:
        n = (self.icc >> 3) & 1
        z = (self.icc >> 2) & 1
        v = (self.icc >> 1) & 1
        c = self.icc & 1
        table = {
            0: False,               # BN
            1: bool(z),             # BE
            2: bool(z or (n ^ v)),  # BLE
            3: bool(n ^ v),         # BL
            4: bool(c or z),        # BLEU
            5: bool(c),             # BCS
            6: bool(n),             # BNEG
            7: bool(v),             # BVS
            8: True,                # BA
            9: not z,               # BNE
            10: not (z or (n ^ v)), # BG
            11: not (n ^ v),        # BGE
            12: not (c or z),       # BGU
            13: not c,              # BCC
            14: not n,              # BPOS
            15: not v,              # BVC
        }
        return table[cond]

    def _take_trap(self, tt: int, cur_pc: int, inst: int):
        self.trace.append((cur_pc, inst, 1, tt & 0xFF))
        if not self.et:
            self.error_mode = True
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
            self.trace.append((cur_pc, inst, 0, 0))
            self.wreg(15, cur_pc)
            self.pc = self.npc
            self.npc = u32(cur_pc + (disp30 << 2))
            return

        if op == 0:  # Format 2
            if op2 == 4:  # SETHI
                self.trace.append((cur_pc, inst, 0, 0))
                self.wreg(rd, (imm22 << 10) & MASK32)
                self.pc = self.npc
                self.npc = u32(self.npc + 4)
                return
            if op2 == 2:  # Bicc
                self.trace.append((cur_pc, inst, 0, 0))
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

            def finish(res, new_icc=None):
                self.trace.append((cur_pc, inst, 0, 0))
                self.wreg(rd, res)
                if new_icc is not None:
                    self.icc = new_icc
                self.pc = self.npc
                self.npc = u32(self.npc + 4)

            if op3 in (0x00, 0x10, 0x08, 0x18):  # ADD/ADDcc/ADDX/ADDXcc
                carry = c_in if op3 in (0x08, 0x18) else 0
                total = op1 + op2_val + carry
                res = u32(total)
                ovf = int(((op1 ^ ~op2_val) & (op1 ^ res) & 0x80000000) != 0)
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | (ovf << 1) | int(total > MASK32)
                finish(res, icc_new if op3 in (0x10, 0x18) else None)
                return
            if op3 in (0x04, 0x14, 0x0C, 0x1C):  # SUB/SUBcc/SUBX/SUBXcc
                borrow = c_in if op3 in (0x0C, 0x1C) else 0
                total = op1 - op2_val - borrow
                res = u32(total)
                ovf = int(((op1 ^ op2_val) & (op1 ^ res) & 0x80000000) != 0)
                icc_new = ((res >> 31) << 3) | (int(res == 0) << 2) | (ovf << 1) | int(total < 0)
                finish(res, icc_new if op3 in (0x14, 0x1C) else None)
                return
            if op3 in (0x01, 0x11):  # AND/ANDcc
                res = op1 & op2_val
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x11 else None)
                return
            if op3 in (0x05, 0x15):  # ANDN/ANDNcc
                res = op1 & u32(~op2_val)
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x15 else None)
                return
            if op3 in (0x02, 0x12):  # OR/ORcc
                res = op1 | op2_val
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x12 else None)
                return
            if op3 in (0x06, 0x16):  # ORN/ORNcc
                res = op1 | u32(~op2_val)
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x16 else None)
                return
            if op3 in (0x03, 0x13):  # XOR/XORcc
                res = op1 ^ op2_val
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x13 else None)
                return
            if op3 in (0x07, 0x17):  # XNOR/XNORcc
                res = u32(~(op1 ^ op2_val))
                finish(res, (((res >> 31) << 3) | (int(res == 0) << 2)) if op3 == 0x17 else None)
                return
            if op3 in (0x20, 0x22):  # TADDcc / TADDccTV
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
            if op3 in (0x21, 0x23):  # TSUBcc / TSUBccTV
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
            if op3 == 0x25:  # SLL
                finish(u32(op1 << (op2_val & 0x1F)))
                return
            if op3 == 0x26:  # SRL
                finish(op1 >> (op2_val & 0x1F))
                return
            if op3 == 0x27:  # SRA
                finish(u32(s32(op1) >> (op2_val & 0x1F)))
                return
            if op3 == 0x28:  # RDY
                finish(self.y)
                return
            if op3 == 0x30:  # WRY
                self.trace.append((cur_pc, inst, 0, 0))
                self.y = op1 ^ op2_val
                self.pc = self.npc
                self.npc = u32(self.npc + 4)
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
                    self.trace.append((cur_pc, inst, 0, 0))
                    self.icc = (val >> 20) & 0xF
                    self.ec = (val >> 13) & 1
                    self.ef = (val >> 12) & 1
                    self.pil = (val >> 8) & 0xF
                    self.s = (val >> 7) & 1
                    self.ps = (val >> 6) & 1
                    self.et = (val >> 5) & 1
                    self.cwp = val & 0x1F
                    self.pc = self.npc
                    self.npc = u32(self.npc + 4)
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
                    self.trace.append((cur_pc, inst, 0, 0))
                    self.wim = (op1 ^ op2_val) & ((1 << self.nwindows) - 1)
                    self.pc = self.npc
                    self.npc = u32(self.npc + 4)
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
                    self.trace.append((cur_pc, inst, 0, 0))
                    self.tba = ((op1 ^ op2_val) >> 12) & 0xFFFFF
                    self.pc = self.npc
                    self.npc = u32(self.npc + 4)
                return
            if op3 == 0x3C:  # SAVE
                new_cwp = (self.cwp - 1) % self.nwindows
                if (self.wim >> new_cwp) & 1:
                    self._take_trap(0x05, cur_pc, inst)
                else:
                    self.trace.append((cur_pc, inst, 0, 0))
                    res = eff
                    self.cwp = new_cwp
                    self.wreg(rd, res)
                    self.pc = self.npc
                    self.npc = u32(self.npc + 4)
                return
            if op3 == 0x3D:  # RESTORE
                new_cwp = (self.cwp + 1) % self.nwindows
                if (self.wim >> new_cwp) & 1:
                    self._take_trap(0x06, cur_pc, inst)
                else:
                    self.trace.append((cur_pc, inst, 0, 0))
                    res = eff
                    self.cwp = new_cwp
                    self.wreg(rd, res)
                    self.pc = self.npc
                    self.npc = u32(self.npc + 4)
                return
            if op3 == 0x38:  # JMPL
                if eff & 3:
                    self._take_trap(0x07, cur_pc, inst)
                else:
                    self.trace.append((cur_pc, inst, 0, 0))
                    self.wreg(rd, cur_pc)
                    self.pc = self.npc
                    self.npc = eff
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
                    self.trace.append((cur_pc, inst, 0, 0))
                    self.cwp = new_cwp
                    self.s = self.ps
                    self.et = 1
                    self.pc = self.npc
                    self.npc = eff
                return
            if op3 == 0x3A:  # Ticc
                if self._eval_icc(cond):
                    tnum = (op1 + (inst & 0x7F if i_bit else self.rreg(rs2))) & 0x7F
                    self._take_trap(0x80 | tnum, cur_pc, inst)
                else:
                    self.trace.append((cur_pc, inst, 0, 0))
                    self.pc = self.npc
                    self.npc = u32(self.npc + 4)
                return
            if op3 == 0x3B:  # IFLUSH
                self.trace.append((cur_pc, inst, 0, 0))
                self.pc = self.npc
                self.npc = u32(self.npc + 4)
                return
            if op3 in (0x34, 0x35):
                self._take_trap(0x04, cur_pc, inst)
                return
            if op3 in (0x36, 0x37):
                self._take_trap(0x24, cur_pc, inst)
                return
            self._take_trap(0x02, cur_pc, inst)
            return

        if op == 3:  # Load / Store
            is_alt = bool(op3 & 0x10)
            if is_alt and i_bit:
                self._take_trap(0x02, cur_pc, inst)
                return
            if is_alt and not self.s:
                self._take_trap(0x03, cur_pc, inst)
                return
            base_op = op3 & 0x0F if (op3 < 0x20) else op3
            if op3 >= 0x20 and op3 <= 0x27:
                self._take_trap(0x04, cur_pc, inst)
                return
            if op3 >= 0x30 and op3 <= 0x37:
                self._take_trap(0x24, cur_pc, inst)
                return
            if is_alt:
                self.asi_log.append((cur_pc, asi, eff))

            if base_op == 0x00:  # LD
                if eff & 3:
                    self._take_trap(0x07, cur_pc, inst); return
                self.wreg(rd, self._read_u32(eff))
            elif base_op == 0x01:  # LDUB
                self.wreg(rd, self._read_u8(eff))
            elif base_op == 0x09:  # LDSB
                self.wreg(rd, u32(sext(self._read_u8(eff), 8)))
            elif base_op == 0x02:  # LDUH
                if eff & 1:
                    self._take_trap(0x07, cur_pc, inst); return
                self.wreg(rd, self._read_u16(eff))
            elif base_op == 0x0A:  # LDSH
                if eff & 1:
                    self._take_trap(0x07, cur_pc, inst); return
                self.wreg(rd, u32(sext(self._read_u16(eff), 16)))
            elif base_op == 0x03:  # LDD
                if rd & 1:
                    self._take_trap(0x02, cur_pc, inst); return
                if eff & 7:
                    self._take_trap(0x07, cur_pc, inst); return
                self.wreg(rd, self._read_u32(eff))
                self.wreg(rd | 1, self._read_u32(eff + 4))
            elif base_op == 0x04:  # ST
                if eff & 3:
                    self._take_trap(0x07, cur_pc, inst); return
                self._write_u32(eff, self.rreg(rd))
            elif base_op == 0x05:  # STB
                self._write_u8(eff, self.rreg(rd))
            elif base_op == 0x06:  # STH
                if eff & 1:
                    self._take_trap(0x07, cur_pc, inst); return
                self._write_u16(eff, self.rreg(rd))
            elif base_op == 0x07:  # STD
                if rd & 1:
                    self._take_trap(0x02, cur_pc, inst); return
                if eff & 7:
                    self._take_trap(0x07, cur_pc, inst); return
                self._write_u32(eff, self.rreg(rd))
                self._write_u32(eff + 4, self.rreg(rd | 1))
            elif base_op == 0x0D:  # LDSTUB
                old = self._read_u8(eff)
                self._write_u8(eff, 0xFF)
                self.wreg(rd, old)
            elif base_op == 0x0F:  # SWAP
                if eff & 3:
                    self._take_trap(0x07, cur_pc, inst); return
                old = self._read_u32(eff)
                self._write_u32(eff, self.rreg(rd))
                self.wreg(rd, old)
            else:
                self._take_trap(0x02, cur_pc, inst); return

            self.trace.append((cur_pc, inst, 0, 0))
            self.pc = self.npc
            self.npc = u32(self.npc + 4)
