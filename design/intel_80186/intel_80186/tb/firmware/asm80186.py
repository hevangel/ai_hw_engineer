#!/usr/bin/env python3
"""Minimal two-pass 8086/80186 assembler used to build the boot firmware.

Only the encodings needed by monitor_80186.py and the peripheral programs are
provided.  Addressing is restricted to registers and [disp16] (DS default) so
that every byte emitted can be audited against the Intel 80186 instruction set
reference (order 210911/270788) by inspection.
"""
import struct

R16 = {n: i for i, n in enumerate('ax cx dx bx sp bp si di'.split())}
R8 = {n: i for i, n in enumerate('al cl dl bl ah ch dh bh'.split())}
SREG = {'es': 0, 'cs': 1, 'ss': 2, 'ds': 3}
CC = {'o': 0, 'no': 1, 'b': 2, 'nb': 3, 'z': 4, 'nz': 5, 'be': 6, 'a': 7,
      's': 8, 'ns': 9, 'p': 10, 'np': 11, 'l': 12, 'ge': 13, 'le': 14, 'g': 15}


class Asm:
    def __init__(self, origin=0):
        self.origin = origin
        self.out = bytearray()
        self.labels = {}
        self.fixups = []  # (offset, label, kind, base)

    @property
    def here(self):
        return self.origin + len(self.out)

    def label(self, name):
        if name in self.labels:
            raise ValueError('duplicate label ' + name)
        self.labels[name] = self.here

    def db(self, *vals):
        for v in vals:
            self.out.append(v & 255)

    def dw(self, *vals):
        for v in vals:
            self.out += struct.pack('<H', v & 0xffff)

    def pad_to(self, address, fill=0xf4):
        if self.here > address:
            raise ValueError('image overruns 0x%x' % address)
        self.out += bytes([fill]) * (address - self.here)

    # ---- data movement ----
    def mov_r16(self, reg, imm):
        self.db(0xb8 + R16[reg]); self._imm16(imm)

    def mov_r8(self, reg, imm):
        self.db(0xb0 + R8[reg], imm)

    def mov_sreg_ax(self, sreg):
        self.db(0x8e, 0xc0 | (SREG[sreg] << 3))

    def mov_ax_sreg(self, sreg):
        self.db(0x8c, 0xc0 | (SREG[sreg] << 3))

    def mov_rr(self, dst, src):  # 16-bit register to register
        self.db(0x89, 0xc0 | (R16[src] << 3) | R16[dst])

    def mov_ax_mem(self, addr):
        self.db(0xa1); self.dw(addr)

    def mov_mem_ax(self, addr):
        self.db(0xa3); self.dw(addr)

    def mov_al_mem(self, addr):
        self.db(0xa0); self.dw(addr)

    def mov_mem_al(self, addr):
        self.db(0xa2); self.dw(addr)

    def mov_mem_imm16(self, addr, imm):
        self.db(0xc7, 0x06); self.dw(addr); self._imm16(imm)

    def mov_mem_imm8(self, addr, imm):
        self.db(0xc6, 0x06); self.dw(addr); self.db(imm)

    def mov_r16_mem(self, reg, addr):
        self.db(0x8b, (R16[reg] << 3) | 0x06); self.dw(addr)

    def mov_mem_r16(self, addr, reg):
        self.db(0x89, (R16[reg] << 3) | 0x06); self.dw(addr)

    def mov_r16_indirect_bx(self, reg):  # reg <- [bx]
        self.db(0x8b, (R16[reg] << 3) | 0x07)

    def mov_indirect_bx_r16(self, reg):  # [bx] <- reg
        self.db(0x89, (R16[reg] << 3) | 0x07)

    def xchg_ax(self, reg):
        self.db(0x90 + R16[reg])

    # ---- stack ----
    def push(self, reg):
        self.db(0x50 + R16[reg])

    def pop(self, reg):
        self.db(0x58 + R16[reg])

    def push_sreg(self, sreg):
        self.db(0x06 | (SREG[sreg] << 3))

    def pop_sreg(self, sreg):
        self.db(0x07 | (SREG[sreg] << 3))

    def push_imm(self, imm):
        self.db(0x68); self._imm16(imm)

    def pusha(self): self.db(0x60)
    def popa(self): self.db(0x61)
    def pushf(self): self.db(0x9c)
    def popf(self): self.db(0x9d)

    # ---- arithmetic ----
    def alu_ax_imm(self, op, imm):  # op: add or adc sbb and sub xor cmp
        base = {'add': 0x05, 'or': 0x0d, 'adc': 0x15, 'sbb': 0x1d,
                'and': 0x25, 'sub': 0x2d, 'xor': 0x35, 'cmp': 0x3d}[op]
        self.db(base); self._imm16(imm)

    def alu_mem_imm(self, op, addr, imm):
        ext = {'add': 0, 'or': 1, 'adc': 2, 'sbb': 3, 'and': 4, 'sub': 5, 'xor': 6, 'cmp': 7}[op]
        self.db(0x81, (ext << 3) | 0x06); self.dw(addr); self._imm16(imm)

    def alu_rr(self, op, dst, src):
        base = {'add': 0x01, 'or': 0x09, 'adc': 0x11, 'sbb': 0x19,
                'and': 0x21, 'sub': 0x29, 'xor': 0x31, 'cmp': 0x39}[op]
        self.db(base, 0xc0 | (R16[src] << 3) | R16[dst])

    def cmp_r16_imm(self, reg, imm):
        self.db(0x81, 0xf8 | R16[reg]); self._imm16(imm)

    def cmp_al_imm(self, imm):
        self.db(0x3c, imm)

    def shl_ax_cl(self):
        self.db(0xd3, 0xe0)

    def stosw(self): self.db(0xab)
    def repe_cmpsw(self): self.db(0xf3, 0xa7)
    def seg_es(self): self.db(0x26)
    def lock(self): self.db(0xf0)

    def xchg_mem_ax(self, addr):
        self.db(0x87, 0x06); self.dw(addr)

    def inc(self, reg): self.db(0x40 + R16[reg])
    def dec(self, reg): self.db(0x48 + R16[reg])

    def shl_ax_imm(self, n):
        self.db(0xc1, 0xe0, n)

    def shr_ax_imm(self, n):
        self.db(0xc1, 0xe8, n)

    def imul_imm(self, dst, src, imm):  # dst <- src * imm16
        self.db(0x69, 0xc0 | (R16[dst] << 3) | R16[src]); self._imm16(imm)

    def enter(self, size, level):
        self.db(0xc8); self.dw(size); self.db(level)

    def leave(self): self.db(0xc9)

    def bound(self, reg, addr):
        self.db(0x62, (R16[reg] << 3) | 0x06); self.dw(addr)

    # ---- I/O ----
    def in_al_dx(self): self.db(0xec)
    def in_ax_dx(self): self.db(0xed)
    def out_dx_al(self): self.db(0xee)
    def out_dx_ax(self): self.db(0xef)

    def out_imm8_al(self, port): self.db(0xe6, port)
    def in_al_imm8(self, port): self.db(0xe4, port)

    def outw(self, port, value):
        """OUT port,value through DX/AX (clobbers AX, DX)."""
        self.mov_r16('dx', port); self.mov_r16('ax', value); self.out_dx_ax()

    def inw(self, port):
        self.mov_r16('dx', port); self.in_ax_dx()

    # ---- string ----
    def rep_movsw(self): self.db(0xf3, 0xa5)
    def rep_movsb(self): self.db(0xf3, 0xa4)
    def rep_stosw(self): self.db(0xf3, 0xab)
    def rep_insb(self): self.db(0xf3, 0x6c)
    def rep_outsb(self): self.db(0xf3, 0x6e)
    def cld(self): self.db(0xfc)

    # ---- flow ----
    def nop(self): self.db(0x90)
    def hlt(self): self.db(0xf4)
    def sti(self): self.db(0xfb)
    def cli(self): self.db(0xfa)
    def iret(self): self.db(0xcf)
    def ret(self): self.db(0xc3)
    def int_(self, n): self.db(0xcd, n)

    def jmp_far(self, seg, off):
        self.db(0xea); self.dw(off); self.dw(seg)

    def jmp(self, label):
        self.db(0xeb); self._rel8(label)

    def jmp_near(self, label):
        self.db(0xe9); self._rel16(label)

    def call(self, label):
        self.db(0xe8); self._rel16(label)

    def jcc(self, cond, label):
        self.db(0x70 + CC[cond]); self._rel8(label)

    def loop(self, label):
        self.db(0xe2); self._rel8(label)

    # ---- fixups ----
    def _imm16(self, v):
        if isinstance(v, str):
            self.fixups.append((len(self.out), v, 'abs16', 0)); self.dw(0)
        else:
            self.dw(v)

    def _rel8(self, label):
        self.fixups.append((len(self.out), label, 'rel8', self.here + 1)); self.db(0)

    def _rel16(self, label):
        self.fixups.append((len(self.out), label, 'rel16', self.here + 2)); self.dw(0)

    def assemble(self):
        for off, label, kind, base in self.fixups:
            target = self.labels[label]
            if kind == 'abs16':
                self.out[off:off+2] = struct.pack('<H', target & 0xffff)
            elif kind == 'rel8':
                d = target - base
                if not -128 <= d <= 127:
                    raise ValueError(f'rel8 out of range to {label}: {d}')
                self.out[off] = d & 255
            else:
                self.out[off:off+2] = struct.pack('<H', (target - base) & 0xffff)
        return bytes(self.out)
