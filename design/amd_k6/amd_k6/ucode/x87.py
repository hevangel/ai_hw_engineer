"""Microcode of the x87 instructions that are not one or two operations of the decoders.

Contract: specification, "Floating-point unit" and assumptions A93 to A95. Nothing may change before the last check of an
address: the unit takes back an operation only as long as its group has not retired. Instructions
that write its registers directly write the control and status word first, because the decoder looks
at them for the next instruction. The scheduler holds younger x87 operations back.
"""
from asm import *

# Numbers for IDX
CW, SW, TW, FIP, FCS, FDP, FDS = range(0x90, 0x97)
ENV = ((T8, CW), (T9, SW), (T10, TW), (T11, FIP), (T12, FCS), (T13, FDP), (T14, FDS))
MASKS = 0x3F


def const(value):
    return ("i", value)


def build(r):
    def write(number, reg):
        r.k(T5, number)
        r.wrsr(IDX, T5)
        r.wrsr(DATA, reg)

    # ---- Loads and stores of 10 bytes ----
    for op, ext, sub in ((0xDB, 5, FI_LD80), (0xDF, 4, FI_BLD)):
        r.routine(op, mem=1, ext=ext)                               # FLD, FBLD
        r.ldf(FI_TMP, F8, OS, T6, ip=True, dp=True)
        r.ldf(sub, F2, OS, T6, 8, ip=True)
        r.end()
    r.routine(0xDB, mem=1, ext=7)                                   # FSTP
    r.cda(OS, T6, 8, sz=2, asz=4)
    r.stf(FS_LO, F8, OS, T6)
    r.stf(FS_HIP, F2, OS, T6, 8)
    r.end()
    r.routine(0xDF, mem=1, ext=6)                                   # FBSTP
    r.cda(OS, T6, 8, sz=2, asz=4)
    r.fp(FI_BST, ip=True, dp=True)
    r.stf(FS_CONV, F8, OS, T6)
    r.stf(FS_CONV, F2, OS, T6, 8)
    r.end()

    # ---- Two results ----
    for rm, sub in ((2, FI_TAN), (4, FI_XTRACT)):
        r.routine(0xD9, mem=0, ext=6, rm=rm)
        r.fp(sub, ip=True)
        r.end()
    r.routine(0xD9, mem=0, ext=7, rm=3)
    r.fp(FI_SINCOS, ip=True)
    r.end()

    # ---- Control ----
    for rm, sub in ((2, FI_CLEX), (3, FI_INIT)):
        r.routine(0xDB, mem=0, ext=4, rm=rm)
        r.fp(sub)
        r.end()
    # FENI, FDISI and FSETPM of the 8087 and 287: nothing happens (A93)
    for rm in (0, 1, 4):
        r.routine(0xDB, mem=0, ext=4, rm=rm)
        r.end()
    r.routine(0xD9, mem=1, ext=5)                                   # FLDCW
    r.ldf(FI_LDCW, F2, OS, T6)
    r.end()
    r.routine(0xD9, mem=1, ext=7)                                   # FNSTCW
    r.rdsr(T8, CACHE)                                               # read: the control word
    r.st(T8, OS, T6, sz=2)
    r.end()
    r.routine(0xDD, mem=1, ext=7)                                   # FNSTSW
    r.rdsr(T8, SYNC)                                                # read: the status word
    r.st(T8, OS, T6, sz=2)
    r.end()
    r.routine(0xDF, mem=0, ext=4, rm=0)
    r.rdsr(T8, SYNC)
    r.mov(AX, T8, 2)
    r.end()

    # ---- Environment ----
    # Protected mode has selectors and offsets, the other modes linear addresses
    r.label("fenv_read")
    for reg, number in ENV:
        r.k(T5, number)
        r.wrsr(IDX, T5)
        r.rdsr(reg, DATA)
    r.ret()

    def store(wide, pm):
        r.call("fenv_read")
        if wide or not pm:
            r.li(T4, 0xFFFF0000)
        if not pm:
            for sel, ofs in ((T12, T11), (T14, T13)):
                r.zext(T5, sel, 1)
                r.reg(SLL, T5, T5, const(4), 4)
                r.add(ofs, ofs, T5, 4)
            r.li(T3, 0xFFFFF000)
            r.reg(SRL, T12, T12, const(16), 4)
            r.reg(SRL, T5, T11, const(4), 4)
            r.and_(T5, T5, T3, 4)
            r.or_(T12, T12, T5, 4)
            r.reg(SRL, T14, T13, const(4), 4)
            r.and_(T14, T14, T3, 4)
        if wide:
            for reg in (T8, T9, T10) + ((T14,) if pm else (T11, T13)):
                r.or_(reg, reg, T4, 4)
        n = 4 if wide else 2
        for i in range(7):
            r.cda(OS, T6, n * i, sz=n, asz=4)
        if saves:
            r.lea(T3, T6, 7 * n, asz=4)
            for i in range(8):
                r.fmem(12, 9, F8, OS, T3, 10 * i)
                r.fmem(12, 9, F2, OS, T3, 10 * i + 8)
        for i, (reg, _) in enumerate(ENV):
            r.st(reg, OS, T6, n * i, sz=n, asz=4, risk=True)

    def load(wide, pm):
        n = 4 if wide else 2
        for i, (reg, _) in enumerate(ENV):
            r.ld(reg, OS, T6, n * i, sz=n, asz=4)
        if saves:
            r.lea(T3, T6, 7 * n, asz=4)
            for i in range(8):
                r.fmem(1, 10, F8, OS, T3, 10 * i)
                r.fmem(1, 10, F2, OS, T3, 10 * i + 8)
        if not wide:
            for reg in (T8, T9, T10, T11, T12, T13, T14):
                r.zext(reg, reg, 1)
        if pm:
            return
        r.li(T4, 0x0FFFF000)
        for sel, ofs in ((T12, T11), (T14, T13)):
            r.zext(ofs, ofs, 1)
            r.and_(T5, sel, T4, 4)
            r.reg(SLL, T5, T5, const(4), 4)
            r.or_(ofs, ofs, T5, 4)
        r.reg(SLL, T12, T12, const(16), 4)
        r.k(T14, 0)

    for saves in (0, 1):
        for wide in (0, 1):
            for pm in (0, 1):
                key = dict(mem=1, d32=wide, pm=pm)
                r.routine(0xDD if saves else 0xD9, ext=6, **key)    # FNSTENV, FNSAVE
                store(wide, pm)
                if saves:
                    r.jmp("fregs_save")
                else:
                    r.jmp("fenv_mask")
                r.routine(0xDD if saves else 0xD9, ext=4, **key)    # FLDENV, FRSTOR
                load(wide, pm)
                r.call("fenv_write")
                if saves:
                    r.jmp("fregs_load")
                else:
                    r.jmp("fenv_loaded")
    r.label("fenv_write")
    for reg, number in ENV:
        write(number, reg)
    r.ret()
    r.label("fenv_mask")
    r.or_(T8, T8, const(MASKS), 4)
    write(CW, T8)
    r.label("fenv_loaded")
    r.end()
    # Each move of the upper part turns the stack by one, so that the top is the same after eight
    r.label("fregs_save")
    for i in range(8):
        r.stf(FS_RAWLO, F8, OS, T3, 10 * i)
        r.stf(FS_RAWHI, F2, OS, T3, 10 * i + 8)
    r.fp(FI_INIT)
    r.end()
    r.label("fregs_load")
    for i in range(8):
        r.ldf(FI_TMP, F8, OS, T3, 10 * i, raw=True)
        r.ldf(FI_RAWLD, F2, OS, T3, 10 * i + 8, raw=True)
    r.end()
