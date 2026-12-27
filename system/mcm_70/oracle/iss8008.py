#!/usr/bin/env python3
"""Independent Intel 8008 instruction-set model used as a differential oracle.

Written from the Intel MCS-8 User Manual (November 1973) description of the
instruction set, not from the RTL: a Python implementation of the 8008's
registers, flags, address ring and instruction families. It executes one
instruction at a time against a flat 16 KiB memory and an I/O callback, so a
SystemVerilog bench can compare PC, registers, flags and memory after every
instruction.

The MCM/70-specific I/O (ports 0-3, 8-11, 31) is not modelled here; the
oracle's I/O callback records the transfer and returns 0, which is enough to
compare the CPU's own state.
"""

RING = 8
MASK = 0x3FFF


class Intel8008:
    def __init__(self, memory=None):
        self.mem = memory if memory is not None else bytearray(0x4000)
        self.writes = []            # (address, value) of every memory store
        self.io_log = []            # (port, direction, value) of every I/O transfer
        self.a = 0
        self.regs = [0] * 8          # B C D E H L (index 0-5), A and ring elsewhere
        self.ring = [0] * RING       # address ring; the PC is ring[sp]
        self.sp = 0
        self.carry = self.zero = self.sign = self.parity = 0
        self.halted = False
        self.opcode = 0

    # --- helpers -------------------------------------------------------
    @property
    def pc(self):
        return self.ring[self.sp]

    @pc.setter
    def pc(self, value):
        self.ring[self.sp] = value & MASK

    def r(self, index):
        if index == 0:
            return self.a
        return self.regs[index - 1]

    def wr(self, index, value):
        value &= 0xFF
        if index == 0:
            self.a = value
        else:
            self.regs[index - 1] = value

    def fetch(self):
        b = self.mem[self.pc]
        self.pc = self.pc + 1
        return b

    @staticmethod
    def szp(value):
        value &= 0xFF
        parity = 1
        for bit in range(8):
            parity ^= (value >> bit) & 1
        return (1 if value == 0 else 0), (value >> 7) & 1, parity

    def flags(self, value, carry=None, update_carry=True):
        z, s, p = self.szp(value)
        self.zero, self.sign, self.parity = z, s, p
        if update_carry:
            self.carry = carry

    def hl(self):
        return ((self.regs[4] & 0x3F) << 8) | self.regs[5]

    def condition(self, cc):
        return [not self.carry, not self.zero, not self.sign, not self.parity,
                self.carry, self.zero, self.sign, self.parity][cc]

    # --- one instruction ------------------------------------------------
    def step(self, io=None):
        if self.halted:
            return None
        self.opcode = op = self.fetch()
        if op in (0x00, 0x01, 0x0F, 0x10, 0x11, 0x12, 0x13,
                  0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A):
            self.halted = True
            return op
        hi = op >> 6
        if hi == 0:
            self.group0(op)
        elif hi == 1:
            self.group1(op, io)
        elif hi == 2:
            self.group2(op)
        else:
            self.group3(op)
        return op

    def group0(self, op):
        # Group 00 is encoded as 00 RRR YYY: the low three bits select the
        # instruction class, bits 5:3 are the register or condition.
        kind = op & 7
        reg = (op >> 3) & 7
        if kind == 0:            # INr
            value = (self.r(reg) + 1) & 0xFF
            self.wr(reg, value)
            z, s, p = self.szp(value)
            self.zero, self.sign, self.parity = z, s, p
        elif kind == 1:          # DCr
            value = (self.r(reg) - 1) & 0xFF
            self.wr(reg, value)
            z, s, p = self.szp(value)
            self.zero, self.sign, self.parity = z, s, p
        elif kind == 2:          # rotates
            if reg == 0:
                self.carry = (self.a >> 7) & 1
                self.a = ((self.a << 1) | self.carry) & 0xFF
            elif reg == 1:
                self.carry = self.a & 1
                self.a = ((self.a >> 1) | (self.carry << 7)) & 0xFF
            elif reg == 2:
                old = self.carry
                self.carry = (self.a >> 7) & 1
                self.a = ((self.a << 1) | old) & 0xFF
            elif reg == 3:
                old = self.carry
                self.carry = self.a & 1
                self.a = ((self.a >> 1) | (old << 7)) & 0xFF
        elif kind == 3:          # RTc / RFc: 00 FFF 011, bit 5 = true/false
            flag = [self.carry, self.zero, self.sign, self.parity][reg & 3]
            if flag if (op & 0x20) else not flag:
                self.sp = (self.sp - 1) % RING
        elif kind == 4:          # ALU immediate
            self.alu(reg, self.fetch())
        elif kind == 5:          # RST
            self.sp = (self.sp + 1) % RING
            self.ring[self.sp] = op & 0x38
        elif kind == 6:          # LrI / LMI
            imm = self.fetch()
            if reg == 7:
                self.mem[self.hl()] = imm
                self.writes.append((self.hl(), imm))
            else:
                self.wr(reg, imm)
        else:                    # RET (00 XXX 111)
            self.sp = (self.sp - 1) % RING

    def group1(self, op, io):
        kind = op & 7
        if kind == 0 or kind == 2:      # JMP/CAL conditional
            lo = self.fetch()
            hi = self.fetch()
            cc = (op >> 3) & 7
            target = ((hi << 8) | lo) & MASK
            if self.condition(cc):
                if kind == 2:
                    self.sp = (self.sp + 1) % RING
                self.ring[self.sp] = target
        elif kind == 4:                # JMP
            lo = self.fetch()
            hi = self.fetch()
            self.ring[self.sp] = ((hi << 8) | lo) & MASK
        elif kind == 6:                # CAL
            lo = self.fetch()
            hi = self.fetch()
            self.sp = (self.sp + 1) % RING
            self.ring[self.sp] = ((hi << 8) | lo) & MASK
        else:                          # INP / OUT
            port = (op >> 1) & 0x1F      # INP 0-7 and OUT 8-31
            if (op & 0x30) == 0:
                value = io(port, self.a) if io else 0
                self.io_log.append((port, 'in', value & 0xFF))
                self.a = value & 0xFF
            else:
                self.io_log.append((port, 'out', self.a))
                if io:
                    io(port, self.a)

    def group2(self, op):
        kind = (op >> 3) & 7
        reg = op & 7
        value = self.mem[self.hl()] if reg == 7 else self.r(reg)
        self.alu(kind, value)

    def alu(self, kind, value):
        a = self.a
        if kind == 0:
            result = a + value
            self.flags(result, 1 if result > 0xFF else 0)
            self.a = result & 0xFF
        elif kind == 1:
            result = a + value + self.carry
            self.flags(result, 1 if result > 0xFF else 0)
            self.a = result & 0xFF
        elif kind == 2:
            result = a - value
            self.flags(result, 1 if result < 0 else 0)
            self.a = result & 0xFF
        elif kind == 3:
            result = a - value - self.carry
            self.flags(result, 1 if result < 0 else 0)
            self.a = result & 0xFF
        elif kind == 4:
            self.a = a & value
            self.flags(self.a, 0)
        elif kind == 5:
            self.a = a ^ value
            self.flags(self.a, 0)
        elif kind == 6:
            self.a = a | value
            self.flags(self.a, 0)
        else:
            self.flags(a - value, 1 if a < value else 0)

    def group3(self, op):
        dest = (op >> 3) & 7
        src = op & 7
        if dest == 7 and src == 7:
            self.halted = True
            return
        value = self.mem[self.hl()] if src == 7 else self.r(src)
        if dest == 7:
            self.mem[self.hl()] = value
            self.writes.append((self.hl(), value))
        else:
            self.wr(dest, value)
