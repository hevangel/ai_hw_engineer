"""Microcode for events between instructions, debug registers, system management mode, CPUID and the
model-specific registers. See the specification, "Events, debugging and system management mode"."""
from asm import *

IO, CYCLE, ACK = 0x10000000, 0x20000000, 0x30000000     # in segment MS
HALTED, SMM, TF_ON, IO_ON = 9, 8, 11, 12        # bits of SR_EVT; 0 to 7: events; 10: the level of STPCLK#
KINDS = ("trap", "flush", "smi", "init", "nmi", "intr", "stpclk", "code_bp")
# Numbers for IDX
WHCR, TR12, MCAR, MCTR, SMBASE, IOT, IO_EIP, FOR_DR6 = 0x10, 0x11, 0x12, 0x14, 0x15, 0x16, 0x17, 0x18
MODEL, EFER, STAR_LO, STAR_HI = 0x19, 0x1A, 0x1B, 0x1C
# MODEL: bit 0 Model 7 or later, bit 2 Model 8/[F:8]. SIGNATURE: EAX of function 1; FEATURES: EDX of function 80000001h
SIGNATURE, FEATURES, NAME, UWCCR, PSOR, PFIR, PAGE, CR4_BAD = 0x1E, 0x1F, 0xA0, 0xB0, 0xB2, 0xB3, 0xB4, 0xB5
NEW_TASK = 0x30000                              # T14: no error code, RF not set. No software interrupt


def const(value):
    return ("i", value)


def build(r, privileged):
    count = [0]

    def equal(a, value, label):
        r.sub(T0, a, value, 4, E)
        r.br(ZERO, label)

    def bit(reg, n, label, on=True, tmp=T5):
        r.reg(SRL, tmp, reg, const(n), 4)
        r.and_(T0, tmp, const(1), 4, E)
        r.br(ZERO ^ on, label)

    def nonzero(reg, label):
        r.and_(T0, reg, reg, 4, E)
        r.br(ZERO ^ 1, label)

    def indexed(reg, number):
        r.k(T5, number)
        r.wrsr(IDX, T5)
        r.rdsr(reg, DATA)

    def write(number, reg):
        r.k(T5, number)
        r.wrsr(IDX, T5)
        r.wrsr(DATA, reg)

    def done(number):
        """Tell k6_events"""
        if number < 7:
            r.wrsr(EVT, const(1 << number))
        else:
            r.k(T5, 1 << number)
            r.wrsr(EVT, T5)

    def cycle(address, risk=False):
        """A special cycle; it is over when this ends"""
        r.li(T3, CYCLE)
        r.st(T0, MS, T3, address, sz=1, risk=risk)
        r.wrsr(SYNC, T0)

    def back():
        """No event routine is an instruction"""
        r.wrip(T7, 4)
        r.end(again=True)

    def debug_registers(reg):
        """DR6 gets the bits in reg, and GD is cleared"""
        indexed(T9, 6)
        r.or_(T9, T9, reg, 4)
        r.wrsr(DATA, T9)
        indexed(T9, 7)
        r.k(T5, ~0x2000)
        r.and_(T9, T9, T5, 4)
        r.wrsr(DATA, T9)

    # ---- Interrupts ------------------------------------------------------------------------------
    r.label("evt_intr")
    r.li(T4, ACK | 1 << 27)
    r.k(T3, 0)
    r.ld(T0, MS, T4, 4, sz=1)
    r.li(T4, ACK)
    r.ld(T3, MS, T4, 0, sz=1)
    r.jmp("deliver")
    r.label("evt_nmi")
    done(EV_NMI)
    r.k(T3, 2)
    r.jmp("deliver")
    r.label("evt_trap")
    indexed(T8, FOR_DR6)
    debug_registers(T8)
    done(EV_TRAP)
    r.k(T3, 1)
    r.label("deliver")                                              # vector T3, return address T7
    r.handler("double", alternate=True)
    r.rdsr(T8, CR0)
    r.and_(T0, T8, const(1), 4, E)
    r.li(T4, NEW_TASK)
    r.mov(T14, T4, 4)
    r.br(ZERO ^ 1, "interrupt_pm")
    r.jmp("interrupt_real")
    r.label("evt_code_bp")
    indexed(T8, FOR_DR6)
    debug_registers(T8)
    r.fault(1)                                                      # of the next instruction

    # ---- Pins ------------------------------------------------------------------------------------
    r.label("evt_flush")
    done(EV_FLUSH)
    r.wrsr(SYNC, T0)
    r.wrsr(CACHE, const(1))
    r.wrsr(SYNC, T0)
    cycle(4)
    r.rdsr(T8, EVT)
    bit(T8, HALTED, "halt_cycle")
    back()
    r.label("evt_stpclk")
    done(EV_STILL)
    r.wrsr(SYNC, T0)
    cycle(0x12)
    r.k(T5, 1 << EV_WAIT | 1 << EV_STILL)                           # in stop grant
    r.wrsr(EVT, T5)
    r.label("granted")
    r.rdsr(T8, EVT)
    r.k(T5, 1 << 10)
    r.and_(T0, T8, T5, 4, E)
    r.br(ZERO ^ 1, "granted", likely=True)
    done(EV_RAN)
    back()
    r.label("evt_init")
    r.wrsr(SYNC, T0)
    done(EV_INIT)
    r.jmp("reset")

    r.routine(0xF4)                                                 # HLT
    privileged()
    r.label("halt_cycle")
    done(EV_STILL)
    r.wrsr(SYNC, T0)
    cycle(2)
    done(EV_HALT)
    done(EV_WAIT)
    r.k(T4, 1 << TF_ON | 0x7F & ~(1 << KINDS.index("stpclk")))      # ASSUMPTION A70
    r.label("halt")
    r.rdsr(T8, EVT)
    r.and_(T0, T8, T4, 4, E)
    r.br(ZERO, "halt", likely=True)
    r.wrip(T7, 4)
    r.end()

    r.label("shutdown")                                             # T7: the instruction that could not go on
    cycle(0)
    done(EV_ENTER)
    r.k(T4, sum(1 << KINDS.index(k) for k in ("nmi", "init", "smi")))
    r.label("shut")
    r.rdsr(T8, EVT)
    r.and_(T0, T8, T4, 4, E)
    r.br(ZERO, "shut", likely=True)
    back()

    # ---- Debug registers -------------------------------------------------------------------------
    for op, load in ((0x21, 0), (0x23, 1)):
        for n in range(8):
            r.routine(op, 1, ext=n)
            privileged()
            if n in (4, 5):
                r.rdsr(T8, CR4)
                bit(T8, 3, "invalid")
            indexed(T8, 7)
            bit(T8, 13, "debug_access")
            if load:
                r.wrsr(SYNC, T0)
                write(n, RM)                                    # k6_sys has DR6 and DR7 also at 4 and 5
                r.wrip(T7, 4)
            else:
                indexed(T8, n)
                r.mov(RM, T8, 4)
            r.end()
    r.label("debug_access")
    r.k(T8, 0x2000)
    debug_registers(T8)
    r.fault(1)

    # ---- CPUID, model-specific registers ---------------------------------------------------------
    r.routine(0xA2, 1)
    r.mov(T8, AX, 4)
    r.wrsr(SYNC, T0)
    # What depends on the model comes from k6_sys
    table = {0: (1, 0x68747541, 0x444D4163, 0x69746E65), 1: (0, 0, 0, 0),
             0x80000000: (0x80000005, 0, 0, 0), 0x80000001: (0, 0, 0, 0),
             0x80000002: NAME, 0x80000003: NAME + 4, 0x80000004: NAME + 8,
             0x80000005: (0, 0x02800140, 0x20020220, 0x20020220)}
    for n in table:
        r.li(T3, n)
        equal(T8, T3, "cpuid_%x" % n)
    r.jmp("cpuid_0none")
    for n, values in [("0none", (0, 0, 0, 0))] + list(table.items()):   # ASSUMPTION A77
        r.label("cpuid_%s" % (n if isinstance(n, str) else "%x" % n))
        for i, reg in enumerate((AX, BX, CX, DX)):
            if isinstance(values, int):
                indexed(reg, values + i)
            else:
                r.li(reg, values[i])
        if n in (1, 0x80000001):
            indexed(AX, SIGNATURE)
            indexed(DX, FEATURES)
            if n == 1:                                              # without the bits of the extended function
                r.li(T3, ~0x80000C00)
                r.and_(DX, DX, T3, 4)
            else:
                r.k(T3, 0x100)
                r.add(AX, AX, T3, 4)
        r.wrip(T7, 4)
        r.end()
    r.routine(0x31, 1)
    r.rdsr(T8, CR4)
    bit(T8, 2, "tsc_level")
    r.label("tsc")
    r.rdsr(T9, TSCL)
    r.rdsr(T10, TSCH)                                               # as it was a moment before
    r.jmp("edx_eax")
    r.label("tsc_level")
    privileged()
    r.jmp("tsc")
    r.label("edx_eax")
    r.mov(AX, T9, 4)
    r.mov(DX, T10, 4)
    r.end()
    numbers = {0x00: "mcar", 0x01: "mctr", 0x0E: "tr12", 0x10: "tsc", 0xC0000080: "efer", 0xC0000081: "star",
               0xC0000082: "whcr", 0xC0000085: "uwccr", 0xC0000087: "psor", 0xC0000088: "pfir"}
    for op, name in ((0x32, "rd"), (0x30, "wr")):
        r.routine(op, 1)
        privileged()
        r.k(T10, 0)
        for n, what in numbers.items():
            r.li(T3, n)
            equal(CX, T3, name + what)
        r.jmp("gp")
    for what, n in (("mctr", MCTR), ("tr12", TR12), ("whcr", WHCR)):
        r.label("rd" + what)
        indexed(T9, n)
        r.jmp("edx_eax")
        r.label("wr" + what)
        r.wrsr(SYNC, T0)
        write(n, AX)
        r.wrip(T7, 4)
        r.end()
    # EFER and STAR: Model 7 and later
    def model7():
        indexed(T8, MODEL)
        bit(T8, 0, "gp", on=False)

    # Model 8/[F:8] of the K6-2
    def model8f():
        indexed(T8, MODEL)
        bit(T8, 2, "gp", on=False)

    r.label("rdefer")
    model7()
    indexed(T9, EFER)
    r.jmp("edx_eax")
    r.label("wrefer")
    model7()
    bit(T8, 2, "wrefer_any", on=False)
    # Reserved bits must be 0 (DS2 table 13)
    r.reg(SRL, T3, AX, const(4), 4)
    r.or_(T3, T3, DX, 4)
    nonzero(T3, "gp")
    r.label("wrefer_any")
    r.wrsr(SYNC, T0)
    write(EFER, AX)
    r.wrip(T7, 4)
    r.end()
    r.label("rdstar")
    model7()
    indexed(T9, STAR_LO)
    indexed(T10, STAR_HI)
    r.jmp("edx_eax")
    r.label("wrstar")
    model7()
    r.wrsr(SYNC, T0)
    write(STAR_LO, AX)
    write(STAR_HI, DX)
    r.wrip(T7, 4)
    r.end()

    r.label("rduwccr")
    model8f()
    indexed(T9, UWCCR)
    indexed(T10, UWCCR + 1)
    r.jmp("edx_eax")
    r.label("wruwccr")
    model8f()
    r.wrsr(SYNC, T0)                                                # the write merge buffer is empty then
    write(UWCCR, AX)
    write(UWCCR + 1, DX)
    r.wrip(T7, 4)
    r.end()
    r.label("rdpsor")
    model8f()
    indexed(T9, PSOR)
    r.jmp("edx_eax")
    r.label("wrpsor")                                               # ASSUMPTION A214 of the K6-2
    r.jmp("gp")
    r.label("rdpfir")
    model8f()
    indexed(T9, PFIR)
    r.jmp("edx_eax")
    r.label("wrpfir")
    model8f()
    r.wrsr(SYNC, T0)
    r.li(T3, 0xFFFFF000)
    r.and_(T4, AX, T3, 4)
    r.xlt(T9, LS, T4)
    r.li(T3, 0xFFFFF001)
    r.and_(T8, AX, T3, 4)
    bit(T9, 0, "pfir_page")
    r.k(T3, 0x100)                                                  # PF: not present
    r.or_(T8, T8, T3, 4)
    r.jmp("pfir_end")
    r.label("pfir_page")
    r.and_(T9, T9, const(-2), 4)
    r.and_(T3, AX, const(1), 4)
    r.or_(T9, T9, T3, 4)
    write(PAGE, T9)                                                 # the caches lose the page
    r.wrsr(SYNC, T0)
    r.label("pfir_end")
    write(PFIR, T8)
    r.wrip(T7, 4)
    r.end()

    # ---- SYSCALL and SYSRET ------------------------------------------------------------------------
    def flat(n, high):
        r.li(T3, 0x0000FFFF)
        r.li(T4, high)
        r.reg(WRDL, T0, T0, T3, 4, ext=n)
        r.reg(WRDH, T0, T0, T4, 4, ext=n)

    for op, ret in ((0x05, False), (0x07, True)):
        r.routine(op, 1)
        indexed(T8, EFER)
        bit(T8, 0, "invalid", on=False)
        if ret:
            privileged()
        indexed(T10, STAR_HI)                                       # the selectors
        if ret:
            r.reg(SRL, T10, T10, const(16), 4)
            r.or_(T10, T10, const(3), 4)                            # ASSUMPTION A114
            r.mov(T9, CX, 4)
        else:
            indexed(T9, STAR_LO)
            r.mov(CX, T7, 4)
        r.add(T11, T10, const(8), 4)
        flat(CS, 0x00CFFB00 if ret else 0x00CF9B00)
        if not ret:
            flat(SS, 0x00CF9300)
        r.rdsr(T8, EFL)
        if ret:
            r.li(T5, 1 << 9)
            r.or_(T8, T8, T5, 4)
        else:
            r.li(T5, ~(1 << 9 | 1 << 17))                           # IF, VM
            r.and_(T8, T8, T5, 4)
        r.wrsr(EFL, T8)
        r.k(T3, 3 if ret else 0)
        r.wrsr(CPL, T3)
        r.wrsr(CS, T10)
        r.wrsr(SS, T11)
        r.wrip(T9, 4)
        r.end()

    r.label("rdmcar")
    indexed(T9, MCAR)
    indexed(T10, MCAR + 1)
    r.jmp("edx_eax")
    r.label("wrmcar")
    write(MCAR, AX)
    write(MCAR + 1, DX)
    r.end()
    r.label("rdtsc")
    r.jmp("tsc")
    r.label("wrtsc")
    r.wrsr(TSCL, AX)
    r.wrsr(TSCH, DX)
    r.end()

    # ---- System management mode ------------------------------------------------------------------
    regs = ((DI, 0xEC), (SI, 0xE8), (BP, 0xE4), (SP, 0xE0), (BX, 0xDC), (DX, 0xD8), (CX, 0xD4), (AX, 0xD0))
    selectors = ((TSS, 0xC4), (TS, 0xC0), (GS, 0xBC), (FS, 0xB8), (DS, 0xB4), (SS, 0xB0), (CS, 0xAC), (ES, 0xA8))
    tables = ((IDTB, 0x90), (IDTL, 0x8C), (GDTB, 0x88), (GDTL, 0x84))
    caches = ((TSS, 0x80), (GS, 0x68), (FS, 0x5C), (DS, 0x50), (SS, 0x44), (CS, 0x38), (ES, 0x2C))    # attributes; base 4, limit 8 below
    indexes = ((0x81, 0x70), (0x80, 0x6C))                          # descriptor of the LDT

    def at(offset):
        """T1 = base + FF00h, T2 = base + FFC0h"""
        return (T1, offset) if offset < 0x80 else (T2, offset - 0xC0)

    def save(reg, offset):
        base, disp = at(offset)
        r.st(reg, LS, base, disp, sz=4)

    def load(reg, offset, sz=4):
        base, disp = at(offset)
        r.ld(reg, LS, base, disp, sz=sz)

    def pointers():
        indexed(T6, SMBASE)
        r.li(T5, 0xFF00)
        r.add(T1, T6, T5, 4)
        r.add(T2, T1, const(0x60), 4)
        r.add(T2, T2, const(0x60), 4)

    r.label("evt_smi")
    done(EV_STILL)
    r.wrsr(SYNC, T0)
    r.rdsr(T14, EVT)
    done(EV_SMI)                                                    # SMIACT#
    r.rdsr(T13, CR0)
    r.li(T5, 0x7FFFFFFF)
    r.and_(T8, T13, T5, 4)
    r.wrsr(CR0, T8)                                                 # what follows are physical addresses
    pointers()
    save(T13, 0xFC)
    r.rdsr(T8, CR3)
    save(T8, 0xF8)
    r.rdsr(T8, EFL)
    r.reg(RDFLGS, T9, sz=4)
    r.or_(T8, T8, T9, 4)
    save(T8, 0xF4)
    save(T7, 0xF0)
    for reg, offset in regs:
        save(reg, offset)
    for n, offset in ((6, 0xCC), (7, 0xC8)) + indexes:
        indexed(T8, n)
        save(T8, offset)
    for n, offset in selectors + tables + ((CR2, 0x14), (CR4, 0x10)):
        r.rdsr(T8, n)
        save(T8, offset)
    for n, offset in caches:
        for group, o in ((0x60, 0), (0x20, 4), (0x70, 8)):
            indexed(T8, group + n)
            save(T8, offset - o)
    r.reg(SRL, T8, T14, const(HALTED), 4)
    r.and_(T8, T8, const(1), 4)
    r.reg(SLL, T8, T8, const(16), 4)
    save(T8, 0x00)                                                  # both restart slots
    r.li(T4, 0x00030002)
    r.mov(T8, T4, 4)
    r.st(T8, LS, T1, -4, sz=4)
    r.st(T6, LS, T1, -8, sz=4)
    r.k(T8, 0)
    bit(T14, IO_ON, "smi_io", on=True)
    r.jmp("smi_entered")
    r.label("smi_io")                                               # registers as they were before the last I/O instruction
    indexed(T12, IO_EIP)
    save(T12, 0x9C)
    indexed(T12, IOT)
    r.mov(T9, SI, 4)
    r.mov(T10, DI, 4)
    r.mov(T11, CX, 4)
    bit(T12, 2, "smi_single", on=False)
    r.reg(SRL, T8, T12, const(4), 4)
    r.and_(T8, T8, const(7), 4)                                     # bytes
    r.rdsr(T13, EFL)
    r.sub(T3, T0, T8, 4)
    r.reg(SRL, T13, T13, const(10), 4)
    r.and_(T0, T13, const(1), 4, E)
    r.movcc(ZERO, T8, T3, T8, 4)
    for sz in (2, 4):
        r.label("smi_size%d" % sz)
        if sz == 2:
            bit(T12, 8, "smi_size4")
        out = "smi_out%d" % sz
        bit(T12, 0, out, on=False)
        r.sub(T10, T10, T8, sz)
        r.jmp("smi_rep%d" % sz)
        r.label(out)
        r.sub(T9, T9, T8, sz)
        r.label("smi_rep%d" % sz)
        bit(T12, 3, "smi_single", on=False)
        r.add(T11, T11, const(1), sz)
        r.jmp("smi_single")
    r.label("smi_single")
    save(T9, 0x0C)
    save(T11, 0x08)
    save(T10, 0x04)
    r.li(T5, 0xFFFF000F)
    r.and_(T8, T12, T5, 4)
    r.label("smi_entered")
    save(T8, 0xA4)
    r.wrsr(SYNC, T0)
    done(EV_ENV)
    r.li(T7, 0x8000)
    back()

    r.routine(0xAA, 1)                                              # RSM
    r.rdsr(T8, EVT)
    bit(T8, SMM, "invalid", on=False)
    done(EV_STILL)
    r.wrsr(SYNC, T0)
    r.rdsr(T8, CR0)
    r.li(T5, 0x7FFFFFFF)
    r.and_(T8, T8, T5, 4)
    r.wrsr(CR0, T8)
    pointers()
    r.ld(T6, LS, T1, -8, sz=4)
    r.k(T5, 0x7FFF)
    r.and_(T0, T6, T5, 4, E)
    r.br(ZERO ^ 1, "shutdown")
    load(T9, 0x10)
    indexed(T8, CR4_BAD)
    r.and_(T0, T9, T8, 4, E)
    r.br(ZERO ^ 1, "shutdown")
    load(T13, 0xFC)
    r.call("cr0_bad")
    nonzero(T10, "shutdown")
    r.wrsr(CR4, T9)
    load(T7, 0xF0)
    for reg, offset in regs:
        load(reg, offset)
    load(T8, 0xF8)
    r.wrsr(CR3, T8)
    load(T8, 0x14)
    r.wrsr(CR2, T8)
    for n, offset in ((6, 0xCC), (7, 0xC8)):
        load(T8, offset)
        write(n, T8)
    for n, offset in selectors + tables:
        load(T8, offset)
        r.wrsr(n, T8)
    for n, offset in caches:
        for group, o in ((0x60, 0), (0x20, 4), (0x70, 8)):
            load(T8, offset - o)
            write(group + n, T8)
    load(T8, 0x6C)
    r.reg(WRDL, T0, T0, T8, 4, ext=TS)
    load(T8, 0x70)
    r.reg(WRDH, T0, T0, T8, 4, ext=TS)
    load(T8, 0x44)                                                  # ASSUMPTION A73
    r.reg(SRL, T8, T8, const(5), 4)
    r.and_(T8, T8, const(3), 4)
    r.wrsr(CPL, T8)
    load(T8, 0xF4)
    r.wrflg(T8, ALL)
    r.wrsr(EFL, T8)
    r.k(T12, 1 << EV_RSM)
    r.k(T14, 0)
    r.k(T9, 0)
    r.ld(T14, LS, T1, 2, sz=2)
    r.ld(T9, LS, T1, 0, sz=2)
    load(T8, 0xA4)
    bit(T8, 1, "rsm_out", on=False)                                 # ASSUMPTION A74
    r.k(T5, 0xFF)
    r.sub(T0, T9, T5, 4, E)
    r.br(ZERO ^ 1, "rsm_out")
    load(T7, 0x9C)
    load(SI, 0x0C)
    load(CX, 0x08)
    load(DI, 0x04)
    r.k(T12, 1 << EV_RSM | 1 << EV_DROP)
    r.label("rsm_out")
    write(SMBASE, T6)
    r.wrsr(SYNC, T0)
    r.wrsr(EVT, T12)
    r.wrsr(CR0, T13)
    bit(T14, 0, "halt_cycle")
    r.wrip(T7, 4)
    r.end()

    r.label("cr0_bad")                                              # T13 as CR0: PG without PE, or NW without CD: T10 is not 0
    r.li(T3, 0x80000001)
    r.and_(T10, T13, T3, 4)
    r.sub(T10, T10, T3, 4)                                          # only PG: -1
    r.reg(SRL, T5, T13, const(29), 4)
    r.and_(T5, T5, const(3), 4)
    r.sub(T5, T5, const(1), 4, E)                                   # only NW
    r.k(T8, 1)
    r.movcc(ZERO, T8, T0, T8, 4)
    r.xor(T10, T10, const(-1), 4, E)
    r.k(T10, 1)
    r.movcc(ZERO, T10, T0, T10, 4)
    r.or_(T10, T10, T8, 4)
    r.ret()
