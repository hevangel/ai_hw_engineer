#!/usr/bin/env python3
"""Microcode of the K6.

usage: k6.py ROM ENTRIES      writes the two SystemVerilog files

On entry the decoders have loaded T1 (displacement), T2 (immediate), T6 (address of
the operand in segment OS) and T7 (next EIP). String instructions get their step in
T2 and their own address in T6, RET the return address in T6 and the size of it in T2.
An instruction may write its registers only when it cannot fault any more.
"""
import sys
from asm import *
import events
import protected
import x87

r = Rom()
r.kinds = events.KINDS
SHIFTS = [RLD, RRD, SLC, SRC, SLL, SRL, SLL, SRA]
IO, CYCLE = 0x10000000, 0x20000000              # in segment MS
IF, TF, DF, NT, RF, VM, AC = 0x200, 0x100, 0x400, 0x4000, 0x10000, 0x20000, 0x40000
UD, NM, DF_, GP, SS_ = 6, 7, 0x28, 0x2D, 0x2C   # vectors; bit 5: with an error code


def const(value):
    return ("i", value)


def sizes(op):
    """The byte and the word form of an opcode."""
    return (op, 1), (op + 1, D)


# ---- Reset ---------------------------------------------------------------------------------------
r.label("reset")
r.handler("fault")
for n in (CX, BX, SP, BP, SI, DI):
    r.k(n, 0)
# The signature, and the result of the self-test (0 after INIT)
r.k(T5, 0x1D)
r.wrsr(IDX, T5)
r.rdsr(AX, DATA)
r.k(T5, 0x1E)
r.wrsr(IDX, T5)
r.rdsr(DX, DATA)
r.k(T3, 0xFFF0)
r.wrip(T3, 4)
r.end()

r.label("invalid")
r.fault(UD)
r.label("gp")
r.k(T8, 0)
r.fault(GP)
r.label("divide_error")
r.fault(0)


def privileged():
    r.rdsr(T9, CPL)
    r.and_(T0, T9, const(3), 4, E)
    r.br(ZERO ^ 1, "gp")


# ---- Arithmetic that only microcode does ---------------------------------------------------------
ALU = [ADD, MOV, ADC, SBB, AND, SUB, XOR]
for n, typ in enumerate(ALU):
    for op, sz in sizes(n << 3):                                    # with LOCK
        r.routine(op, mem=1)
        r.ldst(T8, OS, T6, sz=sz)
        r.reg(typ, T8, T8, RG, sz, ALL)
        r.st(T8, OS, T6, sz=sz)
        r.end()
    for op, sz in ((0x80, 1), (0x81, D), (0x83, D), (0x82, 1)):
        r.routine(op, mem=1, ext=n)
        r.ldst(T8, OS, T6, sz=sz)
        r.reg(typ, T8, T8, T2, sz, ALL)
        r.st(T8, OS, T6, sz=sz)
        r.end()
    r.routine(0x82, mem=0, ext=n)
    r.reg(typ, RM, RM, T2, 1, ALL)
    r.end()
r.routine(0x82, mem=1, ext=7)
r.ld(T8, OS, T6, sz=1)
r.sub(T0, T8, T2, 1, ALL)
r.end()
r.routine(0x82, mem=0, ext=7)
r.sub(T0, RM, T2, 1, ALL)
r.end()
for n, typ in enumerate((ADD, SUB)):
    for op, sz in sizes(0xFE):
        r.routine(op, mem=0, ext=n)
        r.reg(typ, RM, RM, const(1), sz, P | O)
        r.end()
        r.routine(op, mem=1, ext=n)
        r.ldst(T8, OS, T6, sz=sz)
        r.reg(typ, T8, T8, const(1), sz, P | O)
        r.st(T8, OS, T6, sz=sz)
        r.end()
for op, sz in sizes(0xF6):
    r.routine(op, mem=1, ext=2)                                     # NOT
    r.ldst(T8, OS, T6, sz=sz)
    r.xor(T8, T8, const(-1), sz)
    r.st(T8, OS, T6, sz=sz)
    r.end()
    r.routine(op, mem=1, ext=3)                                     # NEG
    r.ldst(T8, OS, T6, sz=sz)
    r.sub(T8, T0, T8, sz, ALL)
    r.st(T8, OS, T6, sz=sz)
    r.end()
    r.routine(op, mem=1, ext=1)                                     # TEST
    r.ld(T8, OS, T6, sz=sz)
    r.and_(T0, T8, T2, sz, ALL)
    r.end()
    r.routine(op, mem=0, ext=1)
    r.and_(T0, RM, T2, sz, ALL)
    r.end()
for op, sz in sizes(0x84):                                          # TEST
    r.routine(op, mem=1)
    r.ld(T8, OS, T6, sz=sz)
    r.and_(T0, T8, RG, sz, ALL)
    r.end()
for op, sz in sizes(0x86):                                          # XCHG
    r.routine(op, mem=1)
    r.ldstl(T8, OS, T6, sz=sz)
    r.st(RG, OS, T6, sz=sz)
    r.mov(RG, T8, sz)
    r.end()
    r.routine(op, mem=0)
    r.mov(T8, RM, sz)
    r.mov(RM, RG, sz)
    r.mov(RG, T8, sz)
    r.end()

for op, sz in sizes(0xF6):                                          # MUL, IMUL
    lo, hi = (AX, AH) if sz == 1 else (AX, DX)
    for ext, typ in ((4, MUL1U), (5, MUL1S)):
        for m in (0, 1):
            r.routine(op, mem=m, ext=ext)
            if m:
                r.ld(T8, OS, T6, sz=sz)
            r.reg(typ, T0, AX, T8 if m else RM, sz)
            r.reg(MULEL, lo, sz=sz, st=C | O)
            r.reg(MULEH, hi, sz=sz)
            r.end()
for op, two, src in ((0xAF, 1, None), (0x69, 0, T2), (0x6B, 0, T2)):
    for m in (0, 1):
        r.routine(op, two, mem=m)
        if m:
            r.ld(T8, OS, T6)
        r.reg(MUL1S, T0, T8 if m else RM, src or RG)
        r.reg(MULEL, RG, st=C | O)
        r.end()

for op, sz, wide in ((0xF6, 1, None), (0xF7, 2, 0), (0xF7, 4, 1)):  # DIV, IDIV
    lo, hi = (AX, AH) if sz == 1 else (AX, DX)
    key = {} if wide is None else dict(d32=wide)
    steps = {1: 4, 2: 8, 4: 16}[sz]
    for m in (0, 1):
        r.routine(op, mem=m, ext=6, **key)
        if m:
            r.ld(T10, OS, T6, sz=sz)
        r.reg(WRX, T0, T0, lo, sz)
        r.reg(DIV1, T0, hi, T10 if m else RM, sz, E)
        r.br(CARRY, "divide_error")
        for _ in range(steps):
            r.reg(DIV2, T0, sz=sz)
        r.reg(DIVEQ, lo, sz=sz)
        r.reg(DIVER, hi, sz=sz)
        r.end()

        r.routine(op, mem=m, ext=7, **key)
        if m:
            r.ld(T10, OS, T6, sz=sz)
        else:
            r.mov(T10, RM, sz)
        # Absolute values of dividend and divisor. Only the flags of the microcode change
        sign = lambda reg: r.add(T0, reg, reg, sz, E)               # to CARRY
        r.sub(T1, T0, lo, sz, E)
        r.xor(T2, hi, const(-1), sz)
        r.sub(T3, T0, hi, sz)
        r.movcc(ZERO, T2, T2, T3, sz)
        r.sub(T3, T0, T10, sz)
        r.xor(T11, hi, T10, sz)                                     # sign of the quotient
        sign(hi)
        r.movcc(CARRY, T8, lo, T1, sz)
        r.movcc(CARRY, T9, hi, T2, sz)
        sign(T10)
        r.movcc(CARRY, T10, T10, T3, sz)
        r.reg(WRX, T0, T0, T8, sz)
        r.reg(DIV1, T0, T9, T10, sz, E)
        r.br(CARRY, "divide_error")
        for _ in range(steps):
            r.reg(DIV2, T0, sz=sz)
        r.reg(DIVEQ, T8, sz=sz)
        r.reg(DIVER, T9, sz=sz)
        r.sub(T1, T0, T8, sz)
        sign(T11)
        r.movcc(CARRY, T8, T8, T1, sz)
        r.and_(T0, T8, T8, sz, E)
        ok = "idiv%d%d" % (sz, m)
        r.br(ZERO, ok)
        r.xor(T10, T8, T11, sz)
        sign(T10)
        r.br(CARRY, "divide_error")
        r.label(ok)
        r.sub(T1, T0, T9, sz)
        sign(hi)
        r.movcc(CARRY, T9, T9, T1, sz)
        r.mov(lo, T8, sz)
        r.mov(hi, T9, sz)
        r.end()

# ---- Shifts and bits -----------------------------------------------------------------------------
for op, sz, count in ((0xC0, 1, T2), (0xC1, D, T2), (0xD0, 1, const(1)), (0xD1, D, const(1)), (0xD2, 1, CX), (0xD3, D, CX)):
    for ext, typ in enumerate(SHIFTS):
        st = ALL if ext > 3 else C | O
        r.routine(op, mem=0, ext=ext)
        r.reg(typ, RM, RM, count, sz, st)
        r.end()
        r.routine(op, mem=1, ext=ext)
        r.ldst(T8, OS, T6, sz=sz)
        r.reg(typ, T8, T8, count, sz, st)
        r.st(T8, OS, T6, sz=sz)
        r.end()
for op, typ in ((0xA4, SLD), (0xAC, SRD)):
    for i, count in enumerate((T2, CX)):
        r.routine(op + i, 1, mem=0)
        r.reg(WRX, T0, T0, RG)
        r.reg(typ, RM, RM, count, st=ALL)
        r.end()
        r.routine(op + i, 1, mem=1)
        r.ldst(T8, OS, T6)
        r.reg(WRX, T0, T0, RG)
        r.reg(typ, T8, T8, count, st=ALL)
        r.st(T8, OS, T6)
        r.end()

BITS = {4: None, 5: MOV, 6: AND, 7: XOR}                            # BT, BTS, BTR, BTC
for ext, typ in BITS.items():
    for imm in (0, 1):
        op, key = (0xBA, dict(ext=ext)) if imm else (0x83 + 8 * ext, {})
        count = T2 if imm else RG
        r.routine(op, 1, mem=0, **key)
        r.reg(RRD, T8, RM, count)
        if typ is not None:
            r.k(T9, -2 if typ == AND else 1, D)
            r.reg(RLD, T9, T9, count)
        r.reg(RRD, T0, T8, const(1), st=C)
        if typ is not None:
            r.reg(typ, RM, RM, T9)
        r.end()
        for wide in (None,) if imm else (0, 1):
            k = {} if imm else dict(d32=wide)
            r.routine(op, 1, mem=1, **key, **k)
            if not imm:                                             # the bit may be far from the operand
                if wide:
                    r.reg(SRA, T3, RG, const(5), 4)
                    r.reg(SLL, T3, T3, const(2), 4)
                else:
                    r.sext(T3, RG, 1)
                    r.reg(SRA, T3, T3, const(4), 4)
                    r.reg(SLL, T3, T3, const(1), 4)
                r.lea(T6, T6, 0, T3)
            if typ is None:
                r.ld(T8, OS, T6)
            else:
                r.ldst(T8, OS, T6)
                r.k(T9, -2 if typ == AND else 1, D)
                r.reg(RLD, T9, T9, count)
            r.reg(RRD, T10, T8, count)
            r.reg(RRD, T0, T10, const(1), st=C)
            if typ is not None:
                r.reg(typ, T8, T8, T9)
                r.st(T8, OS, T6)
            r.end()

for op in (0xBC, 0xBD):                                             # BSF, BSR
    for m in (0, 1):
        for wide in (0, 1):
            r.routine(op, 1, mem=m, d32=wide)
            if m:
                r.ld(T8, OS, T6)
            if wide:
                if not m:
                    r.mov(T8, RM)
            else:
                r.zext(T8, T8 if m else RM, 1)
            r.and_(T0, T8, T8, 4, ALL)
            r.and_(T14, T8, T8, 4, E)
            done = "bit_zero%x%d%d" % (op, m, wide)
            r.br(ZERO, done)
            r.k(T9, 0 if op == 0xBC else 31)
            for k in (16, 8, 4, 2, 1):                              # are the k bits at this end all 0?
                up, down = (SRL, SLL) if op == 0xBC else (SLL, SRL)
                r.reg(up, T10, T8, const(k), 4)
                r.reg(ADD if op == 0xBC else SUB, T11, T9, const(k), 4)
                r.reg(down, T0, T8, const(32 - k), 4, E)
                r.movcc(ZERO, T8, T8, T10, 4)
                r.movcc(ZERO, T9, T9, T11, 4)
            r.mov(RG, T9)
            r.label(done)
            r.end()

# ---- Moves, flags, small things ------------------------------------------------------------------
for cc in range(16):
    r.routine(0x90 + cc, 1, mem=0)
    r.k(T8, 1)
    r.movcc(16 + cc, RM, T0, T8, 1)
    r.end()
    r.routine(0x90 + cc, 1, mem=1)
    r.k(T8, 1)
    r.movcc(16 + cc, T9, T0, T8, 1)
    r.st(T9, OS, T6, sz=1)
    r.end()
r.routine(0x98, d32=0)
r.sext(AX, AX, 0, 2)
r.end()
r.routine(0x98, d32=1)
r.sext(AX, AX, 1, 4)
r.end()
for wide in (0, 1):
    r.routine(0x99, d32=wide)
    r.reg(SRA, DX, AX, const(31 if wide else 15), 4 if wide else 2)
    r.end()
for op, typ in ((0x27, DAA), (0x2F, DAS), (0x37, AAA), (0x3F, AAS)):
    r.routine(op)
    r.reg(typ, AX, AX, T0, 2, C | P)
    r.end()
r.routine(0xD4)                                                     # AAM
r.reg(WRX, T0, T0, AX, 1)
r.reg(DIV1, T0, T0, T2, 1, E)
r.br(CARRY, "divide_error")
for _ in range(4):
    r.reg(DIV2, T0, sz=1)
r.reg(DIVEQ, AH, sz=1)
r.reg(DIVER, AX, sz=1, st=P)
r.end()
r.routine(0xD5)                                                     # AAD
r.reg(MUL1U, T0, AH, T2, 1)
r.reg(MULEL, T8, sz=1)
r.zext(T9, AX, 0)
r.add(T8, T8, T9, 1, P)
r.zext(T8, T8, 0)
r.mov(AX, T8, 2)
r.end()
r.routine(0xD6)                                                     # SALC
r.reg(SBB, AX, T0, T0, 1)
r.end()
r.routine(0xD7)                                                     # XLAT
r.zext(T3, AX, 0)
r.ld(AX, OS, BX, 0, T3, sz=1)
r.end()
for op, sz in ((0xB0, 1), (0xB1, D)):                               # CMPXCHG
    r.routine(op, 1, mem=1)
    r.ldst(T8, OS, T6, sz=sz)
    r.sub(T0, AX, T8, sz, ALL)
    r.movcc(XZ, T9, T8, RG, sz)
    r.st(T9, OS, T6, sz=sz)
    r.movcc(XZ, AX, T8, AX, sz)
    r.end()
    r.routine(op, 1, mem=0)
    r.mov(T8, RM, sz)
    r.sub(T0, AX, T8, sz, ALL)
    r.movcc(XZ, T9, T8, RG, sz)
    r.movcc(XZ, T10, T8, AX, sz)
    r.mov(AX, T10, sz)
    r.mov(RM, T9, sz)
    r.end()
    r.routine(op + 0x10, 1, mem=1)                                  # XADD
    r.ldst(T8, OS, T6, sz=sz)
    r.add(T9, T8, RG, sz, ALL)
    r.st(T9, OS, T6, sz=sz)
    r.mov(RG, T8, sz)
    r.end()
    r.routine(op + 0x10, 1, mem=0)
    r.mov(T8, RM, sz)
    r.add(T9, T8, RG, sz, ALL)
    r.mov(RG, T8, sz)
    r.mov(RM, T9, sz)
    r.end()
r.routine(0xC7, 1, mem=1, ext=1)                                    # CMPXCHG8B
r.cdaf(OS, T6, 0, sz=4)                                             # both halves leave the caches first
r.cdaf(OS, T6, 4, sz=4, asz=4)
r.ldst(T8, OS, T6, 0, sz=4)
r.ldst(T9, OS, T6, 4, sz=4, asz=4)
r.xor(T10, T8, AX, 4)
r.xor(T11, T9, DX, 4)
r.or_(T12, T10, T11, 4, E)
r.movcc(ZERO, T10, T8, BX, 4)
r.movcc(ZERO, T11, T9, CX, 4)
r.st(T10, OS, T6, 0, sz=4)
r.st(T11, OS, T6, 4, sz=4, asz=4, risk=True)                               # it was checked above
r.reg(RDFLGS, T10, sz=4)
r.k(T13, -0x41)
r.and_(T10, T10, T13, 4)
r.k(T12, 0x40)
r.movcc(ZERO, T12, T0, T12, 4)
r.or_(T10, T10, T12, 4)
r.movcc(ZERO, AX, T8, AX, 4)
r.movcc(ZERO, DX, T9, DX, 4)
r.wrflg(T10, P)
r.end()
r.routine(0x62, mem=1)                                              # BOUND: signed, without a change of flags
r.li(T3, 0x80000000)
r.ld(T8, OS, T6)
r.k(T5, 2, 4, scaled=True)
r.ld(T9, OS, T6, 0, T5, asz=4)
r.call("bound_signs")
r.sub(T0, T13, T8, 4, E)
r.br(CARRY, "bound_fault")
r.sub(T0, T9, T13, 4, E)
r.br(CARRY, "bound_fault")
r.end()
r.label("bound_fault")
r.fault(5)
r.label("bound_signs")
# T8, T9, RG at the size of the operand, moved to the upper end, with the sign bit turned
r.k(T4, 1)
r.reg(RRD, T5, T4, const(1), D)                                     # the sign bit of the operand
for n, src in ((T8, T8), (T9, T9), (T13, RG)):
    r.k(T14, 0)
    r.xor(T14, src, T5, D)
    r.mov(n, T14, 4)
r.ret()

r.routine(0x9F)                                                     # LAHF
r.reg(RDFLGS, T8, sz=4)
r.mov(AH, T8, 1)
r.end()
r.routine(0x9E)                                                     # SAHF
r.wrflg(AH, C | P, 1)
r.end()
r.routine(0xF5)                                                     # CMC
r.reg(ADC, T8, T0, T0, 4)
r.sub(T0, T8, const(1), 4, C)
r.end()
r.routine(0xF8)
r.sub(T0, T0, T0, 4, C)
r.end()
r.routine(0xF9)
r.sub(T0, T0, const(1), 4, C)
r.end()
for op, bit, on in ((0xFC, DF, 0), (0xFD, DF, 1)):                  # CLD, STD
    r.routine(op)
    r.rdsr(T8, EFL)
    r.li(T3, bit if on else ~bit)
    r.reg(MOV if on else AND, T8, T8, T3, 4)
    r.wrsr(EFL, T8)
    r.end()
for op, on in ((0xFA, 0), (0xFB, 1)):                               # CLI, STI
    r.routine(op, pm=0)
    r.label("sti" if on else "cli")
    r.rdsr(T8, EFL)
    r.li(T3, IF if on else ~IF)
    r.reg(MOV if on else AND, T8, T8, T3, 4)
    r.wrsr(EFLS if on else EFL, T8)
    r.end()
r.routine(0x9B)                                                     # WAIT: the decoders have done it
r.end()                                                             # and MMX without predecode bits
r.routine(0x77, two=1)                                              # EMMS
r.fp(FI_EMMS)
r.end()
r.entry("0f77", 0x0E, two=1)                                        # FEMMS (only the K6-2 decoder lets it through)
r.routine(0x0D, two=1, mem=1)                                       # PREFETCH, PREFETCHW, likewise
r.pre(OS, T6)
r.end()

# ---- Stack ---------------------------------------------------------------------------------------

def push(reg, sz=D, minus=T5):
    """minus: a register that holds the negative size"""
    r.stupd(reg, SS, SP, 0, minus, sz=sz)


r.routine(0xFF, mem=0, ext=6)
r.k(T5, -2, 4, scaled=True)
push(RM)
r.end()
for op, two, n in ((0x0E, 0, CS), (0x16, 0, SS), (0xA0, 1, FS), (0xA8, 1, GS)):
    r.routine(op, two)
    r.rdsr(T8, n)
    r.k(T5, -2, 4, scaled=True)
    push(T8)
    r.end()
for op, two, n in ((0x07, 0, ES), (0x17, 0, SS), (0x1F, 0, DS), (0xA1, 1, FS), (0xA9, 1, GS)):
    r.routine(op, two, pm=0)
    r.ld(T8, SS, SP)
    r.k(T5, 2, 4, scaled=True)
    r.add(SP, SP, T5, S)
    r.reg(WRDR, T0, T0, T8, 2, ext=n)
    if n == SS:
        r.wrsr(EVT, const(1 << EV_SS))
    r.end()
for wide in (0, 1):
    d = 4 if wide else 2
    r.routine(0x60, d32=wide)                                       # PUSHA
    r.cda(SS, SP, -8 * d, sz=d)                                     # the ends: nothing between can fault
    r.cda(SS, SP, -d, sz=d)
    r.lea(T3, SP, -8 * d, asz=S)
    for i, n in enumerate((AX, CX, DX, BX, SP, BP, SI, DI)):
        r.st(n, SS, SP, -d * (i + 1), sz=d, risk=True)
    r.mov(SP, T3, S)
    r.end()
    r.routine(0x61, d32=wide)                                       # POPA
    temps = dict(zip((DI, SI, BP, BX, DX, CX, AX), (T1, T2, T3, T8, T9, T10, T11)))
    for i, n in enumerate((DI, SI, BP, None, BX, DX, CX, AX)):
        if n is not None:
            r.ld(temps[n], SS, SP, i * d, sz=d)
    for n, t in temps.items():
        r.mov(n, t, d)
    r.k(T4, 8 * d)
    r.add(SP, SP, T4, S)
    r.end()
    r.routine(0xC8, d32=wide)                                       # ENTER: T2 bytes, level T1
    r.lea(T4, SP, -d, asz=S)
    r.st(BP, SS, T4, sz=d)
    r.mov(T3, SP, 4)                                                # the frame: with the upper half of ESP
    r.mov(T3, T4, S)
    r.zext(T2, T2, 1)
    r.and_(T1, T1, const(31), 4, E)
    done, more = "enter_done%d" % wide, "enter_level%d" % wide
    r.br(ZERO, done, likely=True)
    r.mov(T5, BP, 4)
    r.sub(T1, T1, const(1), 4, E)
    r.br(ZERO, "enter_frame%d" % wide)
    r.label(more)
    r.lea(T5, T5, -d, asz=S)
    r.lea(T4, T4, -d, asz=S)
    r.ld(T8, SS, T5, sz=d)
    r.st(T8, SS, T4, sz=d)
    r.sub(T1, T1, const(1), 4, E)
    r.br(ZERO ^ 1, more, likely=True)
    r.label("enter_frame%d" % wide)
    r.lea(T4, T4, -d, asz=S)
    r.st(T3, SS, T4, sz=d)
    r.label(done)
    r.sub(T4, T4, T2, 4)
    r.mov(BP, T3, d)
    r.mov(SP, T4, S)
    r.end()

r.routine(0x9C, pm=0)                                               # PUSHF
r.label("pushf")
r.reg(RDFLGS, T8, sz=4)
r.rdsr(T9, EFL)
r.or_(T8, T8, T9, 4)
r.li(T3, 0x00FCFFFF)
r.and_(T8, T8, T3, 4)
r.k(T5, -2, 4, scaled=True)
push(T8)
r.end()


def set_flags(new, mask, old=T9, to=EFL):
    """The system flags in `mask` and all arithmetic flags from `new`."""
    r.li(T3, mask)
    r.li(T4, ~mask)
    r.rdsr(old, EFL)
    r.and_(old, old, T4, 4)
    r.and_(T10, new, T3, 4)
    r.or_(old, old, T10, 4)
    r.wrflg(new, ALL)
    r.wrsr(to, old)


for wide in (0, 1):
    r.routine(0x9D, pm=0, d32=wide)                                 # POPF
    r.ld(T8, SS, SP)
    r.k(T5, 2, 4, scaled=True)
    r.add(SP, SP, T5, S)
    set_flags(T8, 0x247700 if wide else 0x7700)                     # not RF
    r.end()

# ---- Near transfers ------------------------------------------------------------------------------
for op in (0xC2, 0xC3):
    r.routine(op)                                                   # RET: T6 is loaded, T2 its size
    r.add(T2, T2, T1, 4)
    r.cia(T6)
    r.add(SP, SP, T2, S)
    # ASSUMPTION A105: a RET finds by a compare that the return stack was wrong
    r.sub(T0, T6, T7, st=8)                                         # t7: where the decoders have gone on
    r.br(ZERO ^ 1, "ret_wrong%02x" % op)
    r.end()
    r.label("ret_wrong%02x" % op)
    r.wrip(T6)
    r.end()
for m in (0, 1):
    r.routine(0xFF, mem=m, ext=4)                                   # JMP
    if m:
        r.ld(T3, OS, T6)
    else:
        r.mov(T3, RM)
    r.cia(T3)
    r.wrip(T3)
    r.end()
    r.routine(0xFF, mem=m, ext=2)                                   # CALL
    if m:
        r.ld(T3, OS, T6)
    else:
        r.mov(T3, RM)
    r.k(T5, -2, 4, scaled=True)
    r.cia(T3)
    push(T7)
    r.wrip(T3)
    r.end()
for op, cc in ((0xE0, FINISH + 1), (0xE1, FINISH)):                 # LOOPNE, LOOPE
    r.routine(op)
    r.sub(T4, CX, const(1), A, E)
    r.add(T3, T7, T2, 4)
    r.br(cc, "loop_end", likely=True)
    r.jmp("loop_on")
r.label("loop_on")
r.cia(T3)
r.mov(CX, T4, A)
r.wrip(T3)
r.end()
r.label("loop_end")
r.mov(CX, T4, A)
r.end()
r.routine(0xE3)                                                     # JCXZ
r.and_(T0, CX, CX, A, E)
r.add(T3, T7, T2, 4)
r.br(ZERO, "jump_t3")
r.end()
r.label("jump_t3")
r.cia(T3)
r.wrip(T3)
r.end()

# ---- Segments and far transfers of real mode and V86 mode ----------------------------------------
for n in (ES, SS, DS, FS, GS):
    r.routine(0x8E, mem=0, ext=n, pm=0)
    r.reg(WRDR, T0, T0, RM, 2, ext=n)
    if n == SS:
        r.wrsr(EVT, const(1 << EV_SS))
    r.end()
    r.routine(0x8E, mem=1, ext=n, pm=0)
    r.ld(T8, OS, T6, sz=2)
    r.reg(WRDR, T0, T0, T8, 2, ext=n)
    if n == SS:
        r.wrsr(EVT, const(1 << EV_SS))
    r.end()
for n in range(6):
    r.routine(0x8C, mem=1, ext=n)
    r.rdsr(T8, n)
    r.st(T8, OS, T6, sz=2)
    r.end()


def far_pointer():
    """T3 offset, T8 selector"""
    r.k(T5, 2, 4, scaled=True)
    r.ld(T3, OS, T6)
    r.ld(T8, OS, T6, 0, T5, sz=2, asz=4)                            # the operand does not wrap at 64 Kbytes


for op, two, n in ((0xC4, 0, ES), (0xC5, 0, DS), (0xB2, 1, SS), (0xB4, 1, FS), (0xB5, 1, GS)):
    r.routine(op, two, mem=1, pm=0)
    far_pointer()
    r.mov(RG, T3)
    r.reg(WRDR, T0, T0, T8, 2, ext=n)
    r.end()
r.label("far_jump")                                                 # T3, T8
r.cia(T3)
r.reg(WRDR, T0, T0, T8, 2, ext=CS)
r.wrip(T3)
r.end()
r.label("far_call")
r.k(T5, -2, 4, scaled=True)
r.lea(T4, SP, 0, T5, asz=S)
r.rdsr(T9, CS)
r.cia(T3)
r.st(T9, SS, SP, 0, T5)
r.st(T7, SS, T4, 0, T5)
r.lea(T4, T4, 0, T5, asz=S)
r.mov(SP, T4, S)
r.reg(WRDR, T0, T0, T8, 2, ext=CS)
r.wrip(T3)
r.end()
for op, ext, to in ((0xEA, 5, "far_jump"), (0x9A, 3, "far_call")):
    r.routine(op, pm=0)
    r.mov(T3, T2)
    r.mov(T8, T1, 4)
    r.jmp(to)
    r.routine(0xFF, mem=1, ext=ext, pm=0)
    far_pointer()
    r.jmp(to)
for op in (0xCA, 0xCB):
    r.routine(op, pm=0)                                             # RETF
    r.k(T5, 2, 4, scaled=True)
    r.ld(T3, SS, SP)
    r.ld(T8, SS, SP, 0, T5)
    if op == 0xCA:
        r.zext(T2, T2, 1)
    r.lea(T4, SP, 0, T5, 1, asz=S)
    if op == 0xCA:
        r.add(T4, T4, T2, 4)
    r.cia(T3)
    r.mov(SP, T4, S)
    r.reg(WRDR, T0, T0, T8, 2, ext=CS)
    r.wrip(T3)
    r.end()
for wide in (0, 1):
    d = 4 if wide else 2
    r.routine(0xCF, pm=0, d32=wide)                                 # IRET
    r.ld(T5, SS, SP)
    r.ld(T8, SS, SP, d)
    r.ld(T11, SS, SP, 2 * d)
    r.cia(T5)
    r.mov(T12, T5, 4)
    set_flags(T11, 0x257700 if wide else 0x7700, to=EFLI)
    r.add(SP, SP, const(3 * d), S)
    r.reg(WRDR, T0, T0, T8, 2, ext=CS)
    r.wrip(T12)
    r.end()

# ---- Interrupts and exceptions -------------------------------------------------------------------
r.routine(0xCC)
r.k(T3, 3)
r.jmp("interrupt")
r.routine(0xCD)
r.zext(T3, T2, 0)
r.jmp("interrupt")
r.routine(0xF1)
r.k(T3, 1)
r.jmp("interrupt")
r.routine(0xCE)
r.br(XO, "into")
r.end()
r.label("into")
r.k(T3, 4)
r.jmp("interrupt")

r.label("fault")                                                    # where every fault goes
r.handler("double", alternate=True)
r.rdsr(T3, FID)
r.rdsr(T7, FPC)
r.rdsr(T8, CR0)
r.and_(T0, T8, const(1), 4, E)
r.br(ZERO ^ 1, "fault_pm")
r.and_(T3, T3, const(31), 4)
r.jmp("interrupt_real")
r.label("interrupt")                                                # vector T3, return address T7
r.rdsr(T8, CR0)
r.and_(T0, T8, const(1), 4, E)
r.li(T4, protected.SOFT)
r.mov(T14, T4, 4)
r.br(ZERO ^ 1, "interrupt_pm")
r.label("interrupt_real")
r.rdsr(T4, IDTB)
r.rdsr(T8, IDTL)
r.reg(SLL, T3, T3, const(2), 4)
r.add(T9, T3, const(3), 4)
r.sub(T0, T8, T9, 4, E)
r.br(CARRY, "gp")
r.ld(T5, LS, T4, 0, T3, sz=4)
r.reg(RDFLGS, T8, sz=4)
r.rdsr(T9, EFL)
r.or_(T8, T8, T9, 4)
r.rdsr(T10, CS)
r.st(T8, SS, SP, -2, sz=2)
r.st(T10, SS, SP, -4, sz=2)
r.st(T7, SS, SP, -6, sz=2)
r.zext(T3, T5, 1)
r.reg(SRL, T8, T5, const(16), 4)
r.cia(T3, 4)
r.li(T4, ~(IF | TF | RF | AC))
r.and_(T9, T9, T4, 4)
r.add(SP, SP, const(-6), S)
r.wrsr(EFLE, T9)
r.reg(WRDR, T0, T0, T8, 2, ext=CS)
r.wrip(T3, 4)
r.end()

r.label("double")
r.handler("double", alternate=True)
r.rdsr(T3, FID)
r.rdsr(T7, FPC)
r.rdsr(T8, CR0)
r.and_(T0, T8, const(1), 4, E)
r.br(ZERO ^ 1, "double_pm")
r.handler("shutdown", alternate=True)
r.k(T3, 8)
r.jmp("interrupt_real")

# ---- I/O -----------------------------------------------------------------------------------------


def port(imm, info=None):
    """T3: address of the port in MS; T4: what an SMI# at the end of the instruction has to know"""
    r.li(T4, IO)
    r.zext(T3, T2 if imm else DX, not imm)
    r.or_(T3, T3, T4, 4)
    if info is not None:
        r.reg(SLL, T4, T3, const(16), 4)
        r.k(T5, 1 << EV_IO | 2 | info)
        r.or_(T4, T4, T5, 4)


for i in (0, 1):
    for op, sz in sizes(0xE4 + 8 * i):
        r.routine(op, pm=0)
        port(not i, 1 | 16 * (sz == 1))
        r.ld(T8, MS, T3, sz=sz)
        r.mov(AX, T8, sz)
        r.wrsr(EVT, T4)                                             # nothing starts behind it: ASSUMPTION A83
        r.end()
        r.routine(op + 2, pm=0)
        port(not i, 16 * (sz == 1))
        r.st(AX, MS, T3, sz=sz)
        r.wrsr(SYNC, T0)                                            # OUT ends when its cycle has ended
        r.wrsr(EVT, T4)
        r.end()

# ---- String instructions -------------------------------------------------------------------------
# One iteration after the other; CX, SI and DI are right after each. An interrupt ends
# the loop, and the instruction starts again at its address in T6.


def string(op, sz, body, reps, start=None, compare=False, sync=False):
    key = {} if op not in (0x6C, 0x6D, 0x6E, 0x6F) else dict(pm=0)
    if 0 in reps:
        r.routine(op, rep=0, **key)
        if start:
            start(sz, op, 0)
        body(sz)
        if sync:
            r.wrsr(SYNC, T0)
        if start:
            r.wrsr(EVT, T4)
        r.end()
    for rep in (1, 2):
        name = "rep%d_%02x" % (rep, op)
        r.routine(op, rep=rep, **key)
        if start:
            start(sz, op, 8)
        r.and_(T0, CX, CX, A, E)
        r.br(ZERO, "string_done")
        r.label(name)
        body(sz)
        if sync:
            r.wrsr(SYNC, T0)
        if start:
            r.wrsr(EVT, T4)
        r.sub(CX, CX, const(1), A, E)
        if compare:
            # The prefix F3h goes on while they are equal, F2h while they are not
            r.br(AGAIN + (rep == 1), name, likely=True)
            r.br(FINISH + (rep == 1), "string_done", likely=True)
            r.jmp("string_again")
        else:
            r.br(STOPPED - 1, name, likely=True)
            r.br(ZERO, "string_done", likely=True)
            r.jmp("string_again")


r.label("string_done")
r.end()
r.label("string_again")
r.wrip(T6, 4)
r.end(again=True)


def step(reg):
    r.add(reg, reg, T2, A)


def movs(sz):
    r.ld(T8, OS, SI, sz=sz)
    r.st(T8, ES, DI, sz=sz)
    step(SI)
    step(DI)


def stos(sz):
    r.st(AX, ES, DI, sz=sz)
    step(DI)


def lods(sz):
    r.ld(AX, OS, SI, sz=sz)
    step(SI)


def cmps(sz):
    r.ld(T8, OS, SI, sz=sz)
    r.ld(T9, ES, DI, sz=sz)
    r.sub(T0, T8, T9, sz, ALL)
    step(SI)
    step(DI)


def scas(sz):
    r.ld(T9, ES, DI, sz=sz)
    r.sub(T0, AX, T9, sz, ALL)
    step(DI)


def ins(sz):
    r.cda(ES, DI, sz=sz)                                            # before the port is read
    r.ld(T8, MS, T3, sz=sz)
    r.st(T8, ES, DI, sz=sz)
    step(DI)


def outs(sz):
    r.ld(T8, OS, SI, sz=sz)
    r.st(T8, MS, T3, sz=sz)
    step(SI)


def port_dx(sz, op, rep):
    port(False, rep | 4 | (op < 0x6E) | 16 * (sz == 1))


for op, body, reps, start, compare in (
        (0xA4, movs, (), None, False), (0xAA, stos, (), None, False), (0xAC, lods, (), None, False),
        (0xA6, cmps, (0,), None, True), (0xAE, scas, (0,), None, True),
        (0x6C, ins, (0,), port_dx, False), (0x6E, outs, (0,), port_dx, False)):
    for o, sz in sizes(op):
        string(o, sz, body, reps, start, compare, body is outs)

protected.build(r, port, set_flags)
x87.build(r)

# ---- System --------------------------------------------------------------------------------------
events.build(r, privileged)
r.routine(0x06, 1)                                                  # CLTS
privileged()
r.rdsr(T8, CR0)
r.and_(T8, T8, const(-9), 4)
r.wrsr(CR0, T8)
r.end()
for ext, base, limit in ((0, GDTB, GDTL), (1, IDTB, IDTL)):
    r.routine(0x01, 1, mem=1, ext=ext)                              # SGDT, SIDT
    r.rdsr(T8, limit)
    r.rdsr(T9, base)
    r.cda(OS, T6, sz=2)                                             # a fault leaves nothing behind
    r.cda(OS, T6, 2, sz=4, asz=4)
    r.st(T8, OS, T6, sz=2)
    r.st(T9, OS, T6, 2, sz=4, asz=4)
    r.end()
    for wide in (0, 1):
        r.routine(0x01, 1, mem=1, ext=ext + 2, d32=wide)            # LGDT, LIDT
        privileged()
        r.ld(T8, OS, T6, sz=2)
        r.ld(T9, OS, T6, 2, sz=4, asz=4)
        if not wide:
            r.li(T3, 0xFFFFFF)
            r.and_(T9, T9, T3, 4)
        r.wrsr(limit, T8)
        r.wrsr(base, T9)
        r.end()
r.routine(0x01, 1, mem=0, ext=4)                                    # SMSW
r.rdsr(T8, CR0)
r.mov(RM, T8)
r.end()
r.routine(0x01, 1, mem=1, ext=4)
r.rdsr(T8, CR0)
r.st(T8, OS, T6, sz=2)
r.end()
for m in (0, 1):
    r.routine(0x01, 1, mem=m, ext=6)                                # LMSW cannot clear PE
    privileged()
    if m:
        r.ld(T8, OS, T6, sz=2)
    else:
        r.mov(T8, RM, 2)
    r.and_(T8, T8, const(15), 4)
    r.rdsr(T9, CR0)
    r.and_(T9, T9, const(-15), 4)
    r.or_(T8, T8, T9, 4)
    r.jmp("write_cr0")
for n, num in ((0, CR0), (2, CR2), (3, CR3), (4, CR4)):
    r.routine(0x20, 1, ext=n)
    privileged()
    r.rdsr(T8, num)
    r.mov(RM, T8, 4)
    r.end()
r.routine(0x22, 1, ext=0)
privileged()
r.mov(T8, RM, 4)
r.label("write_cr0")
r.li(T3, 0x80000001)                                                # PG without PE, NW without CD
r.and_(T9, T8, T3, 4)
r.reg(RLD, T9, T9, const(1), 4)                                     # PE in bit 1, PG in bit 0
r.sub(T0, T9, const(1), 4, E)
r.br(ZERO, "gp")
r.reg(SRL, T9, T8, const(29), 4)
r.and_(T9, T9, const(3), 4)
r.sub(T0, T9, const(1), 4, E)
r.br(ZERO, "gp")
r.wrsr(SYNC, T0)
r.wrsr(CR0, T8)
r.wrip(T7, 4)
r.end()
for n, num in ((2, CR2), (3, CR3), (4, CR4)):
    r.routine(0x22, 1, ext=n)
    privileged()
    if n == 4:                                                      # DS: VME PVI TSD DE PSE MCE; Model 8/[F:8] PGE
        r.k(T5, events.CR4_BAD)
        r.wrsr(IDX, T5)
        r.rdsr(T9, DATA)
        r.and_(T0, RM, T9, 4, E)
        r.br(ZERO ^ 1, "gp")
    r.wrsr(SYNC, T0)
    r.wrsr(num, RM)
    r.wrip(T7, 4)
    r.end()
r.routine(0x01, 1, mem=1, ext=7)                                    # INVLPG
privileged()
r.wrsr(SYNC, T0)
r.tia(OS, T6)
r.wrip(T7, 4)
r.end()
for op, back in ((0x08, 0), (0x09, 1)):                             # INVD, WBINVD
    r.routine(op, 1)
    privileged()
    r.wrsr(SYNC, T0)
    r.k(T8, back)
    r.wrsr(CACHE, T8)
    r.wrsr(SYNC, T0)
    r.li(T3, CYCLE)
    if back:
        r.st(T0, MS, T3, 3, sz=1)
    r.st(T0, MS, T3, 1, sz=1, risk=True)
    r.wrsr(SYNC, T0)
    r.wrip(T7, 4)
    r.end()

if __name__ == "__main__":
    print("%d groups" % r.write(*sys.argv[1:3]))
