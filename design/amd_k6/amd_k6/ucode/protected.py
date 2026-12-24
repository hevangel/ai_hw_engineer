"""Microcode of protected mode: descriptors, gates, levels, exceptions with error codes.

Registers of these routines, from the check of a selector to the end:
  T3 new EIP            T7 EIP to save        T4 stack pointer of the inner or outer level
  T8 selector, T9, T10 its descriptor, T11 the access byte, T12 its DPL, T5 its address in TS
  T6, T1, T2            the new CS: selector and descriptor, while T8 to T10 hold the new SS
  T13 the level that counts                   T14 what the routine keeps to its end
  T15 the selector that an error code names; upper half set: exception 10 instead of 13
One level of calls: a routine that is called here calls nothing.
"""
from asm import *

GP, SS_, NP, TS_ = 0x6D, 0x6C, 0x6B, 0x6A       # vectors; bit 5 error code, bit 6 it is T15
WIDE, TRAP = 23, 20                             # bits of T14: the gate has 32 bits, is a trap gate
# T14 in an interrupt: error code, 16 there is none, 17 RF is not set, 18 contributory, 19 page fault, 31 INT
SOFT = 0x80030000


def const(value):
    return ("i", value)


def build(r, port):
    count = [0]

    def new(name):
        count[0] += 1
        return "%s_%d" % (name, count[0])

    def zero(reg, mask, label):
        r.and_(T0, reg, const(mask), 4, E)
        r.br(ZERO, label)

    def nonzero(reg, mask, label):
        r.and_(T0, reg, const(mask), 4, E)
        r.br(ZERO ^ 1, label)

    def below(a, b, label):
        r.sub(T0, a, b, 4, E)
        r.br(CARRY, label)

    def equal(a, b, label):
        r.sub(T0, a, b, 4, E)
        r.br(ZERO, label)

    def other(a, b, label):
        r.sub(T0, a, b, 4, E)
        r.br(ZERO ^ 1, label)

    def bit(reg, n, label, on=True):
        """Go to label if bit n is on."""
        r.reg(SRL, T5, reg, const(n), 4)
        (nonzero if on else zero)(T5, 1, label)

    def accessed():
        """Set the accessed bit of the descriptor at T5."""
        done = new("accessed")
        r.and_(T0, T11, const(1), 4, E)
        r.br(ZERO ^ 1, done, likely=True)
        r.call("mark")
        r.label(done)

    def read_descriptor():
        r.ld(T9, TS, T5, sz=4)
        r.ld(T10, TS, T5, 4, sz=4)
        r.reg(SRL, T11, T10, const(8), 4)
        r.zext(T11, T11, 0)
        r.reg(SRL, T12, T11, const(5), 4)
        r.and_(T12, T12, const(3), 4)

    def segment(n, low=T9, high=T10):
        r.reg(WRDL, T0, T0, low, 4, ext=n)
        r.reg(WRDH, T0, T0, high, 4, ext=n)

    def check_ip():
        """The new EIP against the limit of the new code segment."""
        segment(HS, T1, T2)
        r.cia(T3, 4, HS)

    def keep_code():
        r.mov(T6, T8, 4)
        r.mov(T1, T9, 4)
        r.mov(T2, T10, 4)

    # ---- What faults -----------------------------------------------------------------------------
    for name, vector in ("gp_sel", GP), ("ss_sel", SS_), ("np_sel", NP):
        r.label(name)
        r.fault(vector)

    # ---- Routines that are called ----------------------------------------------------------------
    r.label("desc")                                                 # selector T8, not null
    r.and_(T15, T8, const(-4), 4)
    r.reg(CHKS, T5, T0, T8, 4, st=E)
    r.br(ZERO, "gp_sel")
    read_descriptor()
    r.ret()
    r.label("mark")
    r.ldstl(T11, TS, T5, 5, sz=1)
    r.or_(T11, T11, const(1), 1)
    r.st(T11, TS, T5, 5, sz=1)
    r.ret()

    r.label("data_desc")                                            # for DS, ES, FS, GS; null gives zeros
    r.and_(T15, T8, const(-4), 4)
    r.k(T9, 0)
    r.k(T10, 0)
    r.reg(CHKS, T5, T0, T8, 4, st=E)
    r.br(ZERO, "data_null")
    read_descriptor()
    zero(T11, 0x10, "gp_sel")
    r.and_(T13, T11, const(10), 4)
    equal(T13, const(8), "gp_sel")                                  # code that cannot be read
    r.and_(T13, T11, const(12), 4)
    equal(T13, const(12), "data_present")                           # conforming code: any level
    r.rdsr(T13, CPL)
    below(T12, T13, "gp_sel")
    r.and_(T13, T8, const(3), 4)
    below(T12, T13, "gp_sel")
    r.label("data_present")
    zero(T11, -128, "np_sel")
    r.ret()
    r.label("data_null")
    r.k(T11, 1)                                                     # nothing to mark
    r.ret()

    r.label("stack_ts")                                             # a stack from the task state segment
    r.k(T12, -65536)
    r.and_(T15, T8, const(-4), 4)
    r.or_(T15, T15, T12, 4)
    r.jmp("stack_check")
    r.label("stack_gp")                                             # SS: selector T8 for level T13
    r.and_(T15, T8, const(-4), 4)
    r.label("stack_check")
    r.reg(CHKS, T5, T0, T8, 4, st=E)
    r.br(ZERO, "gp_sel")
    read_descriptor()
    other(T12, T13, "gp_sel")
    r.and_(T12, T8, const(3), 4)
    other(T12, T13, "gp_sel")
    r.and_(T12, T11, const(0x1A), 4)
    other(T12, const(0x12), "gp_sel")                               # writable data
    zero(T11, -128, "ss_sel")
    r.ret()

    r.label("target")                                               # code by JMP or CALL: may T13 go there?
    r.and_(T0, T11, const(4), 4, E)
    r.br(ZERO ^ 1, "target_conforming")
    other(T12, T13, "gp_sel")
    r.and_(T12, T8, const(3), 4)
    below(T13, T12, "gp_sel")
    r.jmp("target_present")
    r.label("target_conforming")
    below(T13, T12, "gp_sel")
    r.label("target_present")
    zero(T11, -128, "np_sel")
    r.ret()

    r.label("tss_stack")                                            # SS and ESP for level T13 to T8 and T4
    r.k(T5, 0x57)
    r.wrsr(IDX, T5)
    r.rdsr(T8, DATA)
    r.rdsr(T15, TSS)
    r.and_(T15, T15, const(-4), 4)
    r.k(T4, 0)
    r.k(T12, 0)
    zero(T8, 8, "tss_stack16")
    r.reg(SLL, T5, T13, const(3), 4)
    r.ld(T4, TSS, T5, 4, sz=4)
    r.ld(T12, TSS, T5, 8, sz=4)                                     # all eight bytes must be within the limit
    r.zext(T8, T12, 1)
    r.ret()
    r.label("tss_stack16")
    r.reg(SLL, T5, T13, const(2), 4)
    r.ld(T4, TSS, T5, 2, sz=2)
    r.ld(T12, TSS, T5, 4, sz=2)
    r.mov(T8, T12, 4)
    r.ret()

    r.label("stack_top")                                            # a 16-bit stack: 0 counts as 10000h
    r.reg(SRL, T5, T10, const(22), 4)
    r.and_(T0, T5, const(1), 4, E)
    r.br(ZERO, "stack_top16")
    r.ret()
    r.label("stack_top16")
    r.sub(T4, T4, const(1), 4)
    r.zext(T4, T4, 1)
    r.add(T4, T4, const(1), 4)
    r.ret()
    r.label("stack_new")                                            # T4 as the whole new ESP
    r.reg(SRL, T5, T10, const(22), 4)
    r.and_(T0, T5, const(1), 4, E)
    r.mov(T5, SP, 4)
    r.mov(T5, T4, 2)
    r.movcc(ZERO, T4, T4, T5, 4)
    r.ret()

    r.label("iopl")                                                 # may this level change IF, use ports?
    r.rdsr(T8, EFL)
    r.reg(SRL, T8, T8, const(12), 4)
    r.and_(T8, T8, const(3), 4)
    r.rdsr(T9, CPL)
    below(T8, T9, "gp")
    r.ret()

    r.label("image")                                                # the image T14 of EFLAGS; T5: what always counts
    r.rdsr(T12, EFL)
    r.rdsr(T11, CPL)
    r.reg(SRL, T15, T12, const(12), 4)
    r.and_(T15, T15, const(3), 4)
    r.sub(T0, T15, T11, 4, E)
    r.k(T15, 0x200)
    r.movcc(CARRY, T15, T15, T0, 4)
    r.or_(T15, T15, T5, 4)
    r.li(T5, 0x3000)
    r.and_(T0, T11, const(3), 4, E)
    r.movcc(ZERO, T5, T0, T5, 4)
    r.or_(T15, T15, T5, 4)
    r.and_(T5, T14, T15, 4)
    r.xor(T15, T15, const(-1), 4)
    r.and_(T12, T12, T15, 4)
    r.or_(T12, T12, T5, 4)
    r.wrflg(T14, ALL)
    r.ret()

    # ---- The end of every far transfer -----------------------------------------------------------
    r.label("enter_outer")                                          # level T13, and data segments may be lost
    r.k(T12, 0x100)
    r.or_(T12, T12, T13, 4)
    r.wrsr(CPL, T12)
    r.label("enter")                                                # T6, T1, T2, T3 at level T13
    r.and_(T6, T6, const(-4), 4)
    r.or_(T6, T6, T13, 4)
    r.wrsr(CS, T6)
    segment(CS, T1, T2)
    r.wrsr(CPL, T13)
    r.wrip(T3, 4)
    r.end()

    # ---- Segment registers -----------------------------------------------------------------------
    def load(n, before=None):
        """Selector T8 to a segment register; `before`: other registers, when nothing can fault."""
        if n == SS:
            r.rdsr(T13, CPL)
            r.call("stack_gp")
        else:
            r.call("data_desc")
        accessed()
        if before:
            before()
        r.wrsr(n, T8)
        segment(n)
        if n == SS:
            r.wrip(T7, 4)                                           # what is decoded already has the old size
        r.end()

    def pop():
        r.k(T5, 2, 4, scaled=True)
        r.add(SP, SP, T5, S)

    for n in (ES, SS, DS, FS, GS):
        for m in (0, 1):
            r.routine(0x8E, mem=m, ext=n, pm=1)
            if m:
                r.ld(T8, OS, T6, sz=2)
                r.zext(T8, T8, 1)
            else:
                r.zext(T8, RM, 1)
            load(n)
    for op, two, n in ((0x07, 0, ES), (0x17, 0, SS), (0x1F, 0, DS), (0xA1, 1, FS), (0xA9, 1, GS)):
        r.routine(op, two, pm=1)
        r.ld(T8, SS, SP)
        r.zext(T8, T8, 1)
        load(n, pop)
    for op, two, n in ((0xC4, 0, ES), (0xC5, 0, DS), (0xB2, 1, SS), (0xB4, 1, FS), (0xB5, 1, GS)):
        r.routine(op, two, mem=1, pm=1)
        far(r)
        r.zext(T8, T8, 1)
        load(n, lambda: r.mov(RG, T3))

    # ---- JMP and CALL ----------------------------------------------------------------------------
    for op, ext, to in ((0xEA, 5, "jump_pm"), (0x9A, 3, "call_pm")):
        r.routine(op, pm=1)
        r.k(T3, 0)
        r.mov(T3, T2, D)
        r.zext(T8, T1, 1)
        r.jmp(to)
        r.routine(0xFF, mem=1, ext=ext, pm=1)
        r.k(T3, 0)
        far(r)
        r.zext(T8, T8, 1)
        r.jmp(to)

    def gate(kind):
        """A system descriptor instead of code: leaves the target of a call gate in T3 and T8."""
        r.label(kind + "_system")
        r.and_(T5, T8, const(3), 4)
        below(T12, T13, "gp_sel")
        below(T12, T5, "gp_sel")
        r.and_(T5, T11, const(0x17), 4)
        equal(T5, const(4), kind + "_gate")
        equal(T5, const(1), kind + "_task")
        r.and_(T5, T11, const(0x1F), 4)
        other(T5, const(5), "gp_sel")
        zero(T11, -128, "np_sel")
        r.jmp("task")
        r.label(kind + "_task")
        zero(T11, -128, "np_sel")
        r.jmp("task")
        r.label(kind + "_gate")
        zero(T11, -128, "np_sel")
        gate_target()
        r.and_(T14, T10, const(31), 4)                              # parameters
        r.and_(T5, T11, const(8), 4)
        r.reg(SLL, T5, T5, const(WIDE - 3), 4)
        r.or_(T14, T14, T5, 4)
        r.call("desc")

    def gate_target():
        narrow = new("gate16")
        r.reg(SRL, T8, T9, const(16), 4)
        r.zext(T3, T9, 1)
        zero(T11, 8, narrow)
        r.mov(T5, T10, 4)
        r.mov(T5, T3, 2)
        r.mov(T3, T5, 4)
        r.label(narrow)

    def is_code():
        zero(T11, 0x10, "gp_sel")
        zero(T11, 8, "gp_sel")                                      # T5 is still needed

    r.label("jump_pm")
    r.rdsr(T13, CPL)
    r.call("desc")
    zero(T11, 0x10, "jump_system")
    is_code()
    r.label("jump_code")
    r.call("target")
    accessed()
    keep_code()
    check_ip()
    r.jmp("enter")
    gate("jump")
    is_code()
    r.and_(T8, T8, const(-4), 4)                                    # the RPL in a gate does not count
    r.jmp("jump_code")

    r.label("call_pm")
    r.rdsr(T13, CPL)
    r.call("desc")
    zero(T11, 0x10, "call_system")
    is_code()
    r.call("target")
    accessed()
    keep_code()
    check_ip()
    r.k(T5, -2, 4, scaled=True)
    r.lea(T4, SP, 0, T5, asz=S)
    r.rdsr(T12, CS)
    r.st(T12, SS, SP, 0, T5)
    r.st(T7, SS, T4, 0, T5)
    r.lea(T4, T4, 0, T5, asz=S)
    r.mov(SP, T4, S)
    r.jmp("enter")
    gate("call")
    is_code()
    below(T13, T12, "gp_sel")                                       # never to an outer level
    zero(T11, -128, "np_sel")
    accessed()
    r.reg(SRL, T12, T10, const(13), 4)
    r.and_(T12, T12, const(3), 4)
    keep_code()
    nonzero(T11, 4, "call_gate_same")
    equal(T12, T13, "call_gate_same")

    def inner():
        """Level T12: its stack to T8, T9, T10 and T4. HS becomes that stack."""
        r.mov(T13, T12, 4)
        r.call("tss_stack")
        r.call("stack_ts")
        accessed()
        r.call("stack_top")
        check_ip()
        segment(HS)

    def new_stack():
        r.call("stack_new")
        r.wrsr(SS, T8)
        segment(SS)
        r.mov(SP, T4, 4)

    inner()
    bit(T14, WIDE, "call_inner4")
    for d in (2, 4):
        r.label("call_inner%d" % d)
        r.rdsr(T12, SS)
        r.st(T12, HS, T4, -d, sz=d, asz=4)
        r.st(SP, HS, T4, -2 * d, sz=d, asz=4)
        r.and_(T11, T14, const(31), 4)
        r.reg(SLL, T5, T11, const(d // 2), 4)
        r.add(T5, T5, const(2 * d), 4)
        r.sub(T4, T4, T5, 4)                                        # address of the last parameter
        r.and_(T0, T11, T11, 4, E)
        r.br(ZERO, "call_copied%d" % d)
        r.label("call_copy%d" % d)
        r.sub(T11, T11, const(1), 4, E)
        r.mov(T5, T11, 4)
        r.ld(T12, SS, SP, 0, T5, d // 2, sz=d, asz=S)
        r.st(T12, HS, T4, 0, T5, d // 2, sz=d, asz=4)
        r.br(ZERO ^ 1, "call_copy%d" % d, likely=True)
        r.label("call_copied%d" % d)
        r.rdsr(T12, CS)
        r.st(T12, HS, T4, -d, sz=d, asz=4)
        r.st(T7, HS, T4, -2 * d, sz=d, asz=4)
        r.sub(T4, T4, const(2 * d), 4)
        new_stack()
        r.jmp("enter")
    r.label("call_gate_same")
    check_ip()
    r.rdsr(T12, CS)
    bit(T14, WIDE, "call_same4")
    for d in (2, 4):
        r.label("call_same%d" % d)
        r.st(T12, SS, SP, -d, sz=d)
        r.st(T7, SS, SP, -2 * d, sz=d)
        r.add(SP, SP, const(-2 * d), S)
        r.jmp("enter")

    # ---- RETF and IRET ---------------------------------------------------------------------------
    def back(name, iret):
        """T3 and T8 are loaded, T14: image of the flags, or bytes to drop (0 without)"""
        words = 3 if iret else 2

        def flags():
            r.li(T5, 0x254500)
            if iret == 1:
                r.zext(T5, T5, 1)
            r.call("image")

        def drop(reg):
            """Behind the frame"""
            r.k(T5, 2 * words, 4, scaled=True)
            r.add(reg, reg, T5, S)

        r.and_(T15, T8, const(-4), 4)
        r.and_(T13, T8, const(3), 4)
        r.rdsr(T5, CPL)
        r.and_(T0, T15, T15, 4, E)
        r.br(ZERO, "gp_sel")
        below(T13, T5, "gp_sel")
        r.call("desc")
        is_code()
        r.and_(T0, T11, const(4), 4, E)
        r.br(ZERO ^ 1, name + "_conforming")
        other(T12, T13, "gp_sel")
        r.label(name + "_conforming")
        below(T13, T12, "gp_sel")
        zero(T11, -128, "np_sel")
        accessed()
        keep_code()
        r.rdsr(T5, CPL)
        other(T5, T13, name + "_outer")
        check_ip()
        if iret:
            flags()
            r.wrsr(EFL, T12)
        drop(SP)
        if not iret:
            r.add(SP, SP, T14, S)
        r.jmp("enter")
        r.label(name + "_outer")
        r.mov(T4, SP, 4)
        drop(T4)
        if not iret:
            r.add(T4, T4, T14, S)
        r.k(T5, 2, 4, scaled=True)
        r.k(T12, 0)
        r.k(T8, 0)
        r.ld(T12, SS, T4)
        r.ld(T8, SS, T4, 0, T5, sz=2)
        r.mov(T4, T12, 4)
        r.call("stack_gp")
        accessed()
        check_ip()
        if iret:
            flags()
            r.wrsr(EFL, T12)
        else:
            r.add(T4, T4, T14, 4)
        new_stack()
        r.jmp("enter_outer")

    for op in (0xCA, 0xCB):
        r.routine(op, pm=1)
        r.k(T5, 2, 4, scaled=True)
        r.k(T3, 0)
        r.k(T8, 0)
        r.ld(T3, SS, SP)
        r.ld(T8, SS, SP, 0, T5, sz=2)
        if op == 0xCA:
            r.zext(T14, T2, 1)
        else:
            r.k(T14, 0)
        r.jmp("retf")
    r.label("retf")
    back("retf", 0)
    for wide in (0, 1):
        r.routine(0xCF, pm=1, d32=wide)
        d = 4 if wide else 2
        r.rdsr(T8, EFL)
        r.reg(SRL, T8, T8, const(14), 4)
        nonzero(T8, 1, "task")                                      # NT
        r.k(T3, 0)
        r.k(T8, 0)
        r.k(T14, 0)
        r.ld(T3, SS, SP, sz=d)
        r.ld(T8, SS, SP, d, sz=2)
        r.ld(T14, SS, SP, 2 * d, sz=d)
        if wide:
            r.reg(SRL, T11, T14, const(17), 4)
            r.rdsr(T13, CPL)
            r.and_(T11, T11, const(1), 4)
            r.sub(T0, T13, T11, 4, E)                               # VM set, and level 0
            r.br(CARRY, "to_v86")
        back("iret%d" % d, 1 + wide)
    r.label("to_v86")                                               # step 5c
    r.label("task")
    r.jmp("shutdown")

    # ---- Interrupts and exceptions ---------------------------------------------------------------
    r.label("event")                                                # T3: what SR_FID says. Gives T3 the vector, and T14
    r.k(T8, 0)
    r.reg(SRL, T9, T3, const(6), 4)
    r.and_(T0, T9, const(2), 4, E)
    r.br(ZERO ^ 1, "event_page")
    r.li(T4, 0x3C01)
    r.and_(T10, T3, const(31), 4)
    r.reg(SRL, T4, T4, T10, 4)
    r.and_(T14, T4, const(1), 4)                                    # contributory
    r.reg(SLL, T14, T14, const(18), 4)
    r.and_(T0, T9, const(1), 4, E)
    r.br(ZERO, "event_code")
    r.zext(T8, T15, 1)
    r.reg(SRL, T4, T15, const(31), 4)                               # exception 13, with the upper half of T15: 10
    r.k(T5, 3)
    r.and_(T0, T4, const(1), 4, E)
    r.movcc(ZERO, T5, T5, T0, 4)
    r.and_(T9, T3, const(31), 4)
    r.sub(T0, T9, const(13), 4, E)
    r.movcc(ZERO, T5, T0, T5, 4)
    r.sub(T3, T3, T5, 4)
    r.label("event_code")
    r.or_(T14, T14, T8, 4)
    r.and_(T8, T3, const(0x20), 4)
    r.xor(T8, T8, const(0x20), 4)
    r.reg(SLL, T8, T8, const(11), 4)
    r.or_(T14, T14, T8, 4)
    r.and_(T3, T3, const(31), 4)
    r.ret()
    r.label("event_page")
    r.rdsr(T9, FADDR)
    r.reg(SRL, T14, T3, const(8), 4)
    r.li(T4, 0x80000)
    r.or_(T14, T14, T4, 4)
    r.wrsr(CR2, T9)
    r.k(T3, 14)
    r.ret()

    r.label("fault_pm")
    r.call("event")
    r.jmp("interrupt_pm")

    r.label("double_pm")                                            # a fault while T14 was delivered
    r.reg(SRL, T6, T14, const(18), 4)
    r.and_(T6, T6, const(3), 4)                                     # 1 contributory, 2 page fault
    r.call("event")
    r.reg(SRL, T8, T14, const(18), 4)
    r.and_(T8, T8, const(3), 4)
    r.reg(SLL, T8, T8, const(2), 4)
    r.or_(T8, T8, T6, 4)
    # First and second: 1 and 1, 2 and 1, 2 and 2 make a double fault
    r.li(T4, 1 << 5 | 1 << 6 | 1 << 10)
    r.reg(SRL, T4, T4, T8, 4)
    nonzero(T4, 1, "double_fault")
    nonzero(T8, 8, "interrupt_pm")                                  # the code of a page fault has no bit EXT
    r.or_(T14, T14, const(1), 4)
    r.jmp("interrupt_pm")
    r.label("double_fault")
    r.handler("shutdown", alternate=True)
    r.k(T14, 0)
    r.k(T3, 8)

    r.label("interrupt_pm")                                         # vector T3, T7: EIP to save
    r.reg(SLL, T5, T3, const(3), 4)
    r.add(T15, T5, const(2), 4)
    r.rdsr(T4, IDTL)
    r.add(T8, T5, const(7), 4)
    below(T4, T8, "gp_sel")
    r.rdsr(T4, IDTB)
    r.ld(T9, LS, T4, 0, T5, sz=4)
    r.ld(T10, LS, T4, 4, T5, sz=4)
    r.reg(SRL, T11, T10, const(8), 4)
    r.zext(T11, T11, 0)
    r.rdsr(T13, CPL)
    bit(T14, 31, "event_gate", on=False)
    r.reg(SRL, T12, T11, const(5), 4)
    r.and_(T12, T12, const(3), 4)
    below(T12, T13, "gp_sel")
    r.label("event_gate")
    r.and_(T12, T11, const(0x16), 4)
    equal(T12, const(6), "event_gate_ok")
    r.and_(T12, T11, const(0x1F), 4)
    other(T12, const(5), "gp_sel")
    zero(T11, -128, "np_sel")
    r.jmp("task")
    r.label("event_gate_ok")
    zero(T11, -128, "np_sel")
    gate_target()
    r.and_(T5, T11, const(9), 4)
    r.reg(SLL, T5, T5, const(20), 4)
    r.or_(T14, T14, T5, 4)
    r.call("desc")
    is_code()
    below(T13, T12, "gp_sel")
    zero(T11, -128, "np_sel")
    accessed()
    r.reg(SRL, T12, T10, const(13), 4)
    r.and_(T12, T12, const(3), 4)
    keep_code()
    nonzero(T11, 4, "event_same")
    equal(T12, T13, "event_same")

    def saved_flags():
        """The image to T11"""
        r.reg(SRL, T5, T14, const(17), 4)
        r.and_(T5, T5, const(1), 4)
        r.xor(T5, T5, const(1), 4)
        r.reg(SLL, T5, T5, const(16), 4)                            # RF
        r.reg(RDFLGS, T12, sz=4)
        r.rdsr(T11, EFL)
        r.or_(T11, T11, T12, 4)
        r.or_(T11, T11, T5, 4)

    def handler_flags():
        r.rdsr(T11, EFL)
        r.li(T5, ~0x34100 & 0xFFFFFFFF)                             # VM, RF, NT, TF
        r.and_(T11, T11, T5, 4)
        r.reg(SRL, T5, T14, const(TRAP - 9), 4)
        r.k(T12, 0x200)
        r.and_(T5, T5, T12, 4)                                      # IF only through a trap gate
        r.xor(T12, T12, const(-1), 4)
        r.or_(T5, T5, T12, 4)
        r.and_(T11, T11, T5, 4)
        r.wrsr(EFL, T11)

    inner()
    saved_flags()
    bit(T14, WIDE, "event_inner4")
    for d in (2, 4):
        r.label("event_inner%d" % d)
        r.rdsr(T12, SS)
        r.st(T12, HS, T4, -d, sz=d, asz=4)
        r.st(SP, HS, T4, -2 * d, sz=d, asz=4)
        r.st(T11, HS, T4, -3 * d, sz=d, asz=4)
        r.rdsr(T12, CS)
        r.st(T12, HS, T4, -4 * d, sz=d, asz=4)
        r.st(T7, HS, T4, -5 * d, sz=d, asz=4)
        r.sub(T4, T4, const(5 * d), 4)
        bit(T14, 16, "event_entered")
        r.zext(T12, T14, 1)
        r.st(T12, HS, T4, -d, sz=d, asz=4)
        r.sub(T4, T4, const(d), 4)
        r.jmp("event_entered")
    r.label("event_entered")
    handler_flags()
    new_stack()
    r.jmp("enter")
    r.label("event_same")
    check_ip()
    saved_flags()
    r.rdsr(T12, CS)
    bit(T14, WIDE, "event_same4")
    for d in (2, 4):
        r.label("event_same%d" % d)
        r.lea(T4, SP, -3 * d, asz=S)
        r.st(T11, SS, SP, -d, sz=d)
        r.st(T12, SS, SP, -2 * d, sz=d)
        r.st(T7, SS, SP, -3 * d, sz=d)
        bit(T14, 16, "event_on")
        r.zext(T12, T14, 1)
        r.st(T12, SS, T4, -d, sz=d)
        r.sub(T4, T4, const(d), 4)
        r.jmp("event_on")
    r.label("event_on")
    r.mov(SP, T4, S)
    handler_flags()
    r.jmp("enter")

    # ---- Flags and ports -------------------------------------------------------------------------
    for op, on in ((0xFA, 0), (0xFB, 1)):
        r.routine(op, pm=1)
        r.call("iopl")
        r.jmp("sti" if on else "cli")
    r.entry("pushf", 0x9C, pm=1)
    for wide in (0, 1):
        r.routine(0x9D, pm=1, d32=wide)
        r.k(T14, 0)
        r.ld(T14, SS, SP)
        pop()
        r.li(T5, 0x244500)
        if not wide:
            r.zext(T5, T5, 1)
        r.call("image")
        r.wrsr(EFL, T12)
        r.end()

    r.label("port_map")                                             # port T3 & FFFFh, T12: a bit for each byte
    r.rdsr(T8, EFL)
    r.reg(SRL, T8, T8, const(12), 4)
    r.and_(T8, T8, const(3), 4)
    r.rdsr(T9, CPL)
    r.sub(T0, T8, T9, 4, E)
    r.br(CARRY, "port_look")
    r.ret()
    r.label("port_look")
    r.k(T8, 0x57)
    r.wrsr(IDX, T8)
    r.rdsr(T9, DATA)
    r.and_(T9, T9, const(13), 4)
    other(T9, const(9), "gp")                                       # no 32-bit task state segment
    r.k(T8, 0x37)
    r.wrsr(IDX, T8)
    r.rdsr(T10, DATA)
    r.k(T9, 0x67)
    below(T10, T9, "gp")
    r.k(T8, 0)
    r.ld(T8, TSS, T0, 0x66, sz=2)
    r.zext(T5, T3, 1)
    r.and_(T11, T5, const(7), 4)
    r.reg(SRL, T5, T5, const(3), 4)
    r.add(T5, T5, T8, 4)
    r.add(T9, T5, const(1), 4)                                      # always two bytes
    below(T10, T9, "gp")
    r.ld(T8, TSS, T5, 0, sz=2)
    r.reg(SRL, T8, T8, T11, 4)
    r.and_(T0, T8, T12, 4, E)
    r.br(ZERO ^ 1, "gp")
    r.ret()

    def allowed(imm, sz):
        port(imm)
        if sz == 1:
            r.k(T12, 1)
        else:                                                       # 3 or 15
            r.k(T5, 2, 4, scaled=True)
            r.k(T12, 1)
            r.reg(SLL, T12, T12, T5, 4)
            r.sub(T12, T12, const(1), 4)
        r.call("port_map")

    for i in (0, 1):
        for w in (0, 1):
            for base in (0xE4, 0xE6):
                op = base + 8 * i + w
                r.routine(op, pm=1)
                allowed(not i, D if w else 1)
                r.jmp("%02x_pm0" % op)
    for op in (0x6C, 0x6D, 0x6E, 0x6F):
        for rep in (0, 1, 2):
            r.routine(op, rep=rep, pm=1)
            allowed(False, D if op & 1 else 1)
            r.jmp("%02x_rep%d_pm0" % (op, rep))

    # ---- Descriptor instructions -----------------------------------------------------------------
    def selector(m):
        if m:
            r.ld(T8, OS, T6, sz=2)
            r.zext(T8, T8, 1)
        else:
            r.zext(T8, RM, 1)

    for ext, n in ((0, TS), (1, TSS)):                              # SLDT, STR
        r.routine(0x00, 1, mem=0, ext=ext, pm=1)
        r.rdsr(T8, n)
        r.mov(RM, T8)
        r.end()
        r.routine(0x00, 1, mem=1, ext=ext, pm=1)
        r.rdsr(T8, n)
        r.st(T8, OS, T6, sz=2)
        r.end()
    for m in (0, 1):
        r.routine(0x00, 1, mem=m, ext=2, pm=1)                      # LLDT
        r.rdsr(T9, CPL)
        nonzero(T9, 3, "gp")
        selector(m)
        r.jmp("lldt")
        r.routine(0x00, 1, mem=m, ext=3, pm=1)                      # LTR
        r.rdsr(T9, CPL)
        nonzero(T9, 3, "gp")
        selector(m)
        r.jmp("ltr")
        for ext, to in ((4, "verr"), (5, "verw")):
            r.routine(0x00, 1, mem=m, ext=ext, pm=1)
            selector(m)
            r.handler("unverified", alternate=True)
            r.call("probe")
            r.jmp(to)
        for op, to in ((0x02, "lar"), (0x03, "lsl")):
            r.routine(op, 1, mem=m, pm=1)
            selector(m)
            r.handler("unverified", alternate=True)
            r.call("probe")
            r.jmp(to)
        r.routine(0x63, mem=m, pm=1)                                # ARPL
        if m:
            r.ldst(T8, OS, T6, sz=2)
        else:
            r.mov(T8, RM, 2)
        r.and_(T9, T8, const(3), 4)
        r.and_(T10, RG, const(3), 4)
        r.sub(T0, T9, T10, 4, E)
        r.xor(T11, T8, T9, 4)
        r.or_(T11, T11, T10, 4)
        r.movcc(CARRY, T8, T8, T11, 4)
        if m:
            r.st(T8, OS, T6, sz=2)
        r.k(T9, 1)
        r.movcc(CARRY, T9, T0, T9, 4)
        if not m:
            r.mov(RM, T8, 2)
        r.mov(T8, T9, 4)
        r.jmp("set_zf")
    r.label("lldt")
    r.and_(T15, T8, const(-4), 4)
    r.k(T9, 0)
    r.k(T10, 0)
    r.reg(CHKS, T5, T0, T8, 4, st=E)
    r.br(ZERO, "lldt_load")
    nonzero(T8, 4, "gp_sel")
    read_descriptor()
    r.and_(T11, T11, const(0x1F), 4)
    other(T11, const(2), "gp_sel")
    r.reg(SRL, T11, T10, const(15), 4)
    zero(T11, 1, "np_sel")
    r.label("lldt_load")
    r.wrsr(TS, T8)
    segment(TS)
    r.end()
    r.label("ltr")
    r.and_(T15, T8, const(-4), 4)
    r.reg(CHKS, T5, T0, T8, 4, st=E)
    r.br(ZERO, "gp_sel")
    nonzero(T8, 4, "gp_sel")
    read_descriptor()
    r.and_(T12, T11, const(0x17), 4)
    other(T12, const(1), "gp_sel")                                  # 1 or 9: available
    zero(T11, -128, "np_sel")
    r.ldstl(T11, TS, T5, 5, sz=1)
    r.or_(T11, T11, const(2), 1)
    r.st(T11, TS, T5, 5, sz=1)
    r.k(T12, 0x200)
    r.or_(T10, T10, T12, 4)
    r.wrsr(TSS, T8)
    segment(TSS)
    r.end()

    r.label("probe")                                                # LAR, LSL, VERR, VERW: is T8 visible?
    r.reg(CHKS, T5, T0, T8, 4, st=E)
    r.br(ZERO, "invisible")
    read_descriptor()
    r.and_(T13, T11, const(0x1C), 4)
    equal(T13, const(0x1C), "visible")
    r.rdsr(T13, CPL)
    below(T12, T13, "invisible")
    r.and_(T13, T8, const(3), 4)
    below(T12, T13, "invisible")
    r.label("visible")
    r.ret()
    r.label("unverified")                                           # a fault: beyond the limit of the table?
    r.rdsr(T3, FID)
    r.reg(SRL, T3, T3, const(6), 4)
    zero(T3, 1, "fault")
    r.reg(RDFLGS, T10, sz=4)
    r.k(T9, -0x41)
    r.and_(T10, T10, T9, 4)
    r.wrflg(T10, P)
    r.wrip(T7, 4)                                                   # the decoders are at this instruction again; what
    r.end()                                                         # follows this operation would be lost
    r.label("invisible")
    r.k(T8, 0)
    r.label("set_zf")                                               # ZF = T8, the other flags stay
    r.reg(SLL, T8, T8, const(6), 4)
    r.reg(RDFLGS, T10, sz=4)
    r.k(T9, -0x41)
    r.and_(T10, T10, T9, 4)
    r.or_(T10, T10, T8, 4)
    r.wrflg(T10, P)
    r.end()
    r.label("verr")
    zero(T11, 0x10, "invisible")
    r.and_(T12, T11, const(10), 4)
    equal(T12, const(8), "invisible")
    r.jmp("verified")
    r.label("verw")
    r.and_(T12, T11, const(0x1A), 4)
    other(T12, const(0x12), "invisible")
    r.label("verified")
    r.k(T8, 1)
    r.jmp("set_zf")
    for name, types in (("lar", 0x1A3E), ("lsl", 0x0A0E)):
        r.label(name)
        nonzero(T11, 0x10, name + "_ok")
        r.li(T4, types)
        r.and_(T12, T11, const(15), 4)
        r.reg(SRL, T4, T4, T12, 4)
        zero(T4, 1, "invisible")
        r.label(name + "_ok")
        if name == "lar":
            r.li(T4, 0x00F0FF00)
            r.and_(T12, T10, T4, 4)
        else:
            r.li(T4, 0x000F0000)
            r.and_(T12, T10, T4, 4)
            r.zext(T9, T9, 1)
            r.or_(T12, T12, T9, 4)
            r.reg(SLL, T9, T12, const(12), 4)
            r.k(T5, 0xFFF)
            r.or_(T9, T9, T5, 4)
            r.reg(SRL, T5, T10, const(23), 4)
            r.and_(T0, T5, const(1), 4, E)
            r.movcc(ZERO, T12, T9, T12, 4)
        r.mov(RG, T12)
        r.jmp("verified")


def far(r):
    """T3 offset, T8 selector"""
    r.k(T5, 2, 4, scaled=True)
    r.ld(T3, OS, T6)
    r.ld(T8, OS, T6, 0, T5, sz=2, asz=4)                            # the operand does not wrap at 64 Kbytes
