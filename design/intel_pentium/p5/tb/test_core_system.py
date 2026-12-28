"""Directed programs for the system features of p5_core, checked by tb_arch.sv.

    python3 tb/test_core_system.py events|debug|vm|fpu|cache|tlb|apic OUTPUT_DIR

The replay oracle has no pins, SMM, machine checks or breakpoints, so the
expected values come from Intel 241430-004: ch. 12-14 (gates, tasks,
exceptions), 16 (INIT, MSRs), 17 (debugging), 18 (machine check), 19.3 (local APIC), 20 (SMM), 22 (VM86),
25 (instructions) and 26 (performance counters). CR4.VME and CR4.PVI are in
Appendix H, which Intel withheld; those values follow Intel SDM volume 3. The bench pins are I/O ports, see tb_arch.sv.
"""
import sys
from pathlib import Path
from struct import pack

from test_core_arch import Program, asm, descriptor, gate

ROM = 0xf0000
GDT, IDT, STUBS = 0x1000, 0x1800, 0x3000
V = 0x31000
VEC, ERR, EIP, RESUME, ESCAPE, KESP = (V + 4 * i for i in range(6))
FRAME = V + 0x40            # error code, EIP, CS, EFLAGS, ESP, SS, ES, DS, FS, GS; then DS in the handler
LOGN, LOG = V + 0x80, V + 0x84
STEPS = V + 0xf0            # debug traps left before the handler clears TF
STACK, USTACK = 0x2f000, 0x2c000
TSS, TSS2, TSS3 = 0x32000, 0x32200, 0x32400
CODE0, DATA0, CODE3, DATA3, TR0, TR2, TR3, CODE16, LDTS = (8 * i for i in range(1, 10))
G = [bytes(8), descriptor(0, 0xfffff, 0x9b, 0xc0), descriptor(0, 0xfffff, 0x93, 0xc0),
     descriptor(0, 0xfffff, 0xfb, 0xc0), descriptor(0, 0xfffff, 0xf3, 0xc0),
     descriptor(TSS, 0x1ff, 0x89), descriptor(TSS2, 0x1ff, 0x89), descriptor(TSS3, 0x1ff, 0x89),
     descriptor(0, 0xffff, 0x9b, 0x00), descriptor(0, 0, 0x82)]
ERRCODE = (8, 10, 11, 12, 13, 14, 17)
OWN = 0x3a00                # handlers written by a program, copied from ROM


class System(Program):
    """A protected-mode program with exception stubs that log and resume."""

    def __init__(self, gdt=(), idt=None):
        super().__init__(ROM + 0x1000)
        self.rom = bytearray(65536)
        self.gdt = G + list(gdt)
        self.idt = dict(idt or {})
        self.own = Program(OWN)

    def place(self, address, data):
        self.rom[address - ROM:address - ROM + len(data)] = data

    def log(self, name, *values):
        """The log holds exactly these dwords; clear it."""
        self.check_mem(name + ".count", LOGN, len(values))
        for i, v in enumerate(values):
            self.check_mem(f"{name}.{i}", LOG + 4 * i, v)
        self.emit(f"mov dword ptr [{LOGN:#x}], 0")

    def patch(self, at, value):
        self.code[at - self.base:at - self.base + 4] = pack("<I", value)

    def escape(self, body, back_stack=True):
        """Run body (which leaves CPL 0); an exception or INT brings it back here."""
        if back_stack:
            self.emit(f"mov dword ptr [{KESP:#x}], esp")
        self.emit(f"mov dword ptr [{VEC:#x}], 0xffffffff", f"mov dword ptr [{ESCAPE:#x}], 0x11111111")
        hole = self.here - 4
        body()
        self.patch(hole, self.here)

    def raised(self, name, vector, error=0, eip=None):
        self.check_mem(name + ".vector", VEC, vector)
        self.check_mem(name + ".error", ERR, error)
        if eip is not None:
            self.check_mem(name + ".eip", EIP, eip)

    def build(self):
        r = Program(ROM + 0x100, 16)
        r.emit("xor ax, ax", "mov ds, ax", "mov ss, ax", "mov sp, 0x7000", "mov ax, 0xf000", "mov ds, ax",
               "xor ax, ax", "mov es, ax", "cld")
        for source, target, size in ((0xa000, GDT, 0x200), (0xa800, IDT, 0x800), (0xb000, STUBS, 0x1000)):
            r.emit(f"mov si, {source:#x}", f"mov di, {target:#x}", f"mov cx, {size:#x}", b"\xf3\xa4")
        # Reset turns the caches off; these programs run with them on.
        r.emit("lgdt cs:[0x78]", "lidt cs:[0x80]", "mov eax, 0x11", "mov cr0, eax")
        r.emit(bytes.fromhex("66 ea") + pack("<IH", ROM + 0x400, CODE0))
        self.place(ROM + 0x100, r.code)
        self.place(ROM + 0x78, pack("<HI", len(self.gdt) * 8 - 1, GDT))
        self.place(ROM + 0x80, pack("<HI", 0x7ff, IDT))
        # Reset vector: after INIT with the magic in [0x524], continue where the
        # far pointer at 0x510 says; otherwise start from the beginning.
        v = Program(ROM + 0x200, 16)
        v.emit("xor bx, bx", "mov ds, bx", "cmp dword ptr [0x524], 0x494e4954")
        v.emit(b"\x0f\x85" + pack("<h", ROM + 0x100 - (v.here + 4)))
        v.emit("mov dword ptr [0x524], 0", "mov dword ptr [0x518], eax", "mov dword ptr [0x51c], edx",
               "mov eax, cr0", "mov dword ptr [0x520], eax", "lgdt cs:[0x78]", "lidt cs:[0x80]",
               "mov eax, 0x11", "mov cr0, eax", b"\x66\xff\x2e\x10\x05")            # JMP FAR m16:32 [0x510]
        self.place(ROM + 0x200, v.code)
        self.place(ROM + 0xfff0, bytes.fromhex("ea 00 02 00 f0"))
        self.place(ROM + 0xa000, b"".join(self.gdt))
        self.stubs()
        entry = Program(ROM + 0x400)
        entry.emit(f"mov eax, {DATA0:#x}", "mov ds, ax", "mov es, ax", "mov ss, ax", f"mov esp, {STACK:#x}",
                   f"mov dword ptr [{TSS + 4:#x}], {STACK - 0x1000:#x}", f"mov dword ptr [{TSS + 8:#x}], {DATA0:#x}",
                   f"mov word ptr [{TSS + 0x66:#x}], 0x200", f"mov eax, {TR0:#x}", "ltr ax")
        entry.emit(b"\xe9" + pack("<i", self.base - entry.here - 5))
        self.place(ROM + 0x400, entry.code)
        self.emit("cli", "hlt")
        assert len(self.code) < 0x8000, hex(len(self.code))
        self.place(self.base, self.code)
        return self.rom, self.expected

    def stubs(self):
        s = Program(STUBS)
        idt = bytearray(0x800)
        jumps = []
        for v in range(0x60):
            entry = s.here
            if v not in ERRCODE:
                s.emit(b"\x6a\0")
            s.emit(bytes((0x6a, v)))
            jumps.append(len(s.code) + 1)
            s.emit(b"\xe9\0\0\0\0")
            dpl3 = 0x60 if v in (3, 4) or v >= 0x40 else 0
            idt[8 * v:8 * v + 8] = gate(CODE0, entry, 0x8e | dpl3)
        for v, g in self.idt.items():
            idt[8 * v:8 * v + 8] = g
        common = s.here
        s.emit("push eax")
        s.emit("mov eax, ss:[esp + 4]", f"mov ss:[{VEC:#x}], eax")
        for i in range(10):
            s.emit(f"mov eax, ss:[esp + {8 + 4 * i}]", f"mov ss:[{FRAME + 4 * i:#x}], eax")
        s.emit(f"mov eax, ss:[{FRAME:#x}]", f"mov ss:[{ERR:#x}], eax", f"mov eax, ss:[{FRAME + 4:#x}]",
               f"mov ss:[{EIP:#x}], eax", "xor eax, eax", "mov ax, ds", f"mov ss:[{FRAME + 40:#x}], eax",
               f"cmp dword ptr ss:[{ESCAPE:#x}], 0")
        s.emit(b"\x75\x12")
        at = s.here
        s.emit(f"mov eax, ss:[{RESUME:#x}]", "mov ss:[esp + 12], eax", "pop eax", "add esp, 8", "iretd")
        s.emit(b"\x90" * (0x12 - (s.here - at)))
        s.emit(f"mov eax, {DATA0:#x}", "mov ds, ax", "mov es, ax", "mov ss, ax", f"mov esp, [{KESP:#x}]",
               f"mov eax, [{ESCAPE:#x}]", f"mov dword ptr [{ESCAPE:#x}], 0", "jmp eax")
        for j in jumps:
            s.code[j:j + 4] = pack("<i", common - (STUBS + j + 4))
        assert s.here <= OWN, hex(s.here)
        self.place(ROM + 0xb000, s.code)
        assert len(self.own.code) < 0x600
        self.place(ROM + 0xb000 + OWN - STUBS, self.own.code)
        self.place(ROM + 0xa800, idt)


SMRAM, SMRAM2 = 0x30000, 0x60000
NMIC, INSIDE, NESTED = V + 0x100, V + 0x104, V + 0x108
SCRATCH = 0x20000


def out(port, value):
    return (f"mov al, {value:#x}", f"out {port:#x}, al")


# Keystone cuts the 32-bit absolute addresses of 16-bit code; these are the MOV
# forms A1 and A3 with an address-size prefix.
def store(address, operand=b"\x66"):
    return b"\x67" + operand + b"\xa3" + pack("<I", address)


def load(address, operand=b"\x66"):
    return b"\x67" + operand + b"\xa1" + pack("<I", address)


def push16(value):
    return b"\x68" + pack("<H", value)


def events():
    p = System()
    own = p.own
    # NMI handler: a second NMI raised inside waits for IRET.
    nmi = own.here
    own.emit("push eax", f"inc dword ptr ss:[{NMIC:#x}]", f"mov eax, ss:[{INSIDE:#x}]",
             f"add ss:[{NESTED:#x}], eax", f"mov dword ptr ss:[{INSIDE:#x}], 1",
             f"cmp dword ptr ss:[{NMIC:#x}], 1", b"\x75\x13", *out(0xe4, 0), b"\x90" * 15,
             f"mov dword ptr ss:[{INSIDE:#x}], 0", "pop eax", "iretd")
    p.idt[2] = gate(CODE0, nmi, 0x8e)
    irq13 = own.here
    own.emit("fnstsw ax", f"mov ss:[{SCRATCH + 0x80:#x}], ax", "fnclex", f"inc dword ptr ss:[{SCRATCH + 0x84:#x}]", "iretd")
    p.idt[0x2d] = gate(CODE0, irq13, 0x8e)

    p.emit(*out(0xe4, 0), b"\x90" * 60)
    p.check_mem("nmi.count", NMIC, 2)
    p.check_mem("nmi.nested", NESTED, 0)
    p.emit("cli", *out(0xe4, 60), "hlt", "mov ebx, 0x77")
    p.check("nmi.hlt", "ebx", 0x77)
    p.check_mem("nmi.hlt.count", NMIC, 3)

    # SMM. The handler starts at SMBASE+8000h with 16-bit code.
    h = Program(0x8000, 16)
    S = 0x20100
    h.emit("mov eax, cr0", store(S), "mov ax, cs", store(S + 4),
           "mov eax, dr7", store(S + 8))
    for i, off in enumerate((0xfffc, 0xfff8, 0xfff4, 0xfff0, 0xffdc, 0xffd0, 0xffc8, 0xffc4, 0xffb4, 0xffac, 0xffa8,
                             0xff94, 0xff88, 0xfefc, 0xfef8)):
        h.emit(f"mov eax, cs:[{off:#x}]", store(S + 0x10 + 4 * i))
    h.emit("in al, 0xf3", "movzx eax, al", store(S + 12))
    h.emit("mov eax, 0x5555aaaa", "mov cs:[0xffdc], eax")                       # EBX image
    h.emit(f"mov eax, {SMRAM2:#x}", "mov cs:[0xfef8], eax")                      # SMBASE image
    h.emit(*out(0xe4, 0), b"\x90" * 30, load(NMIC), store(S + 0x60))
    h.emit(b"\x0f\xaa")
    # Second handler, at the new base: clears the HLT restart slot when set.
    h2 = Program(0x8000, 16)
    h2.emit("mov ax, cs:[0xff02]", store(S + 0x70, b""), f"inc dword ptr [{S + 0x74:#x}]",
            load(S + 0x78, b""), "mov cs:[0xff02], ax", b"\x0f\xaa")
    for base, code in ((SMRAM, h.code), (SMRAM2, h2.code)):
        src = ROM + 0x9800 + (0x400 if base == SMRAM2 else 0)
        assert len(code) < 0x400
        p.place(src, code)
        p.emit("cld", f"mov esi, {src:#x}", f"mov edi, {base + 0x8000:#x}", "mov ecx, 0x400", b"\xf3\xa4")
    p.fault("rsm.outside", b"\x0f\xaa", 6)
    p.emit("mov eax, 0x401", "mov dr7, eax", "mov eax, 0x11223344", "mov ebx, 0x12345678",
           "xor ecx, ecx", "mov dr7, ecx")
    p.emit(*out(0xe6, 0), b"\x90" * 60, "mov esi, ebx", "mov edi, eax")
    p.check("smm.ebx", "esi", 0x5555aaaa)
    p.check("smm.eax", "edi", 0x11223300)
    p.check_mem("smm.cr0", S, 0x10)
    p.check_mem("smm.cs", S + 4, 0x3000)
    p.check_mem("smm.dr7", S + 8, 0x400)
    p.check_mem("smm.smiact", S + 12, 2)                    # SMIACT# low, FERR# high
    p.emit(f"mov eax, [{S + 0x10:#x}]")
    p.check("smm.s.cr0", "eax", 0x11)
    p.check_mem("smm.s.cr3", S + 0x14, 0)
    p.check_mem("smm.s.ebx", S + 0x20, 0x12345678)
    p.check_mem("smm.s.eax", S + 0x24, 0x11223300)
    p.check_mem("smm.s.dr7", S + 0x28, 0x400)
    p.check_mem("smm.s.tr", S + 0x2c, TR0)
    p.check_mem("smm.s.ds", S + 0x30, DATA0)
    p.check_mem("smm.s.cs", S + 0x34, CODE0)
    p.check_mem("smm.s.es", S + 0x38, DATA0)
    p.check_mem("smm.s.idt", S + 0x3c, IDT)
    p.check_mem("smm.s.gdt", S + 0x40, GDT)
    p.check_mem("smm.s.rev", S + 0x44, 0x20000)
    p.check_mem("smm.s.base", S + 0x48, SMRAM)
    p.check_mem("smm.nmi.held", S + 0x60, 3)
    p.check_mem("smm.nmi.after", NMIC, 4)
    p.emit("mov eax, cr0")
    p.check("smm.cr0.back", "eax", 0x11)
    # HLT and SMI with the restart slot cleared: continue after HLT.
    p.emit("cli", *out(0xe6, 60), "hlt", "mov ebx, 0x99")
    p.check("smm.hlt.go", "ebx", 0x99)
    p.check_mem("smm.hlt.slot", S + 0x70, 1)
    # Slot kept: HLT runs again and an NMI ends it.
    p.emit(f"mov dword ptr [{S + 0x78:#x}], 1", *out(0xe4, 250), *out(0xe6, 60), "hlt")
    p.check_mem("smm.hlt.again", NMIC, 5)
    p.check_mem("smm.count", S + 0x74, 2)

    # FLUSH#: dirty data goes to memory and one acknowledge cycle follows.
    p.emit(f"mov dword ptr [{SCRATCH:#x}], 0xcafe0001", *out(0xea, 0), b"\x90" * 20, "xor eax, eax", "in al, 0xf0")
    p.check("flush.ack", "eax", 1)
    p.check_mem("flush.data", SCRATCH, 0xcafe0001)

    # A20M# low clears address bit 20.
    p.emit("mov dword ptr [0x600], 0x11111111", "mov dword ptr [0x100600], 0x22222222", *out(0xec, 6), "nop")
    p.emit("mov ebx, [0x100600]", "mov dword ptr [0x100604], 0x33333333", *out(0xec, 7), "nop")
    p.check("a20.masked.read", "ebx", 0x11111111)
    p.check_mem("a20.masked.write", 0x604, 0x33333333)
    p.check_mem("a20.open.read", 0x100600, 0x22222222)

    # Machine check: BUSCHK#, then a parity error, on an uncached read.
    def mc(name, arm, enable, pins=3):
        p.emit(f"mov dword ptr [{VEC:#x}], 0xffffffff")
        p.emit("mov eax, %#x" % (0x40 if enable else 0), "mov cr4, eax", *out(0xec, pins), *out(0xee, arm))
        p.emit(f"mov dword ptr [{RESUME:#x}], {p.here + 10 + 5 + 8:#x}", "mov eax, [0xa0010]", b"\x90" * 8)
        p.check_mem(name + ".vector", VEC, 18 if enable else 0xffffffff)
        p.emit("xor ecx, ecx", "rdmsr")
        p.check(name + ".addr", "eax", 0xa0010)
        p.emit("inc ecx", "rdmsr")
        p.check(name + ".type", "eax", 0x0d)
        p.emit("rdmsr")
        p.check(name + ".read", "eax", 0x0c)
    mc("mc.buschk", 1, True)
    mc("mc.masked", 1, False)
    mc("mc.parity", 2, True, 3)
    p.emit("xor eax, eax", "mov cr4, eax", *out(0xec, 7), *out(0xee, 2), "mov eax, [0xa0010]", b"\x90" * 8,
           "mov ecx, 1", "rdmsr")
    p.check("mc.parity.pen", "eax", 0x0c)                   # PEN# high: no machine check

    # x87 errors with CR0.NE = 0: FERR#, freeze at the next waiting instruction.
    CW, D0, D1 = SCRATCH + 0x90, SCRATCH + 0xa0, SCRATCH + 0xa8
    p.emit("fninit", f"mov dword ptr [{CW:#x}], 0x37b", f"mov dword ptr [{D0 + 4:#x}], 0", f"fldcw [{CW:#x}]",
           "fldz", "fld1", "sti", b"\xd8\xf1", "fwait", "mov ebx, 1", "cli")
    p.check_mem("ferr.count", SCRATCH + 0x84, 1)
    p.emit(f"mov eax, [{SCRATCH + 0x80:#x}]", "and eax, 0x84")
    p.check("ferr.status", "eax", 0x84)
    p.emit("fnstsw ax", "and eax, 0x84")
    p.check("ferr.clear", "eax", 0)
    # IGNNE# low: waiting instructions run.
    p.emit(*out(0xec, 5), "fninit", f"fldcw [{CW:#x}]", "fldz", "fld1", b"\xd8\xf1", "fwait", "fld1", "fnstsw ax", "and eax, 0x3884")
    p.check("ignne", "eax", 0x2884)
    # NE = 1: #MF at the next waiting instruction, not at FNSTSW.
    p.emit("fninit", f"fldcw [{CW:#x}]", *out(0xec, 7), "mov eax, 0x31", "mov cr0, eax", "fldz", "fld1", b"\xd8\xf1", "fnstsw ax",
           "and eax, 0x84")
    p.check("ne.fnstsw", "eax", 0x84)
    p.fault("ne.mf", b"\x9b", 16)
    p.fault("ne.mf.fld1", b"\xd9\xe8", 16)
    p.emit("fnclex", "mov eax, 0x11", "mov cr0, eax", f"mov dword ptr [{CW:#x}], 0x37f", f"fldcw [{CW:#x}]")

    # INIT keeps MSRs and SMBASE; EAX, EDX and CR0 take their reset values.
    def reinit(cause):
        p.emit("mov dword ptr [0x524], 0x494e4954", f"mov dword ptr [0x514], {CODE0:#x}",
               b"\xc7\x05" + pack("<II", 0x510, 0))
        hole = p.here - 4
        p.emit(*cause)
        p.emit("cli", b"\xeb\xfe")
        p.patch(hole, p.here)
        p.emit(f"mov eax, {DATA0:#x}", "mov ds, ax", "mov es, ax", "mov ss, ax", f"mov esp, {STACK:#x}")
    p.emit("mov ecx, 0xe", "mov eax, 1", "xor edx, edx", "wrmsr")
    reinit(out(0xe8, 0))
    p.check_mem("init.eax", 0x518, 0)
    p.check_mem("init.edx", 0x51c, 0x517)
    p.check_mem("init.cr0", 0x520, 0x10)
    p.emit("mov ecx, 0xe", "rdmsr")
    p.check("init.tr12", "eax", 1)
    p.emit("xor eax, eax", "wrmsr", *out(0xe6, 0), b"\x90" * 30)
    p.check_mem("init.smbase", S + 0x74, 3)
    # Triple fault: shutdown cycle, and the bench answers with INIT.
    p.emit("mov dword ptr [0x530], 0", "mov dword ptr [0x534], 0")
    reinit(("lidt [0x530]", "int3"))
    p.emit("xor eax, eax", "in al, 0xf1")
    p.check("shutdown.cycles", "eax", 1)
    return p.build()


def debug():
    p = System()
    own = p.own
    # Vector 1: log EIP and DR6, clear DR6, set RF, clear TF after STEPS traps.
    h = own.here
    own.emit("push eax", "push ebx", f"mov ebx, ss:[{LOGN:#x}]", "mov eax, ss:[esp + 8]",
             f"mov ss:[{LOG:#x} + ebx*4], eax", "mov eax, dr6", "and eax, 0xe00f", f"mov ss:[{LOG + 4:#x} + ebx*4], eax",
             "xor eax, eax", "mov dr6, eax", f"add dword ptr ss:[{LOGN:#x}], 2",
             "or dword ptr ss:[esp + 16], 0x10000", f"dec dword ptr ss:[{STEPS:#x}]", b"\x75\x08",
             "and dword ptr ss:[esp + 16], 0xfffffeff", "pop ebx", "pop eax", "iretd")
    p.idt[1] = gate(CODE0, h, 0x8e)
    X = SCRATCH
    BS, BD, BT = 0x4000, 0x2000, 0x8000

    def step(n):
        p.emit(f"mov dword ptr [{STEPS:#x}], {n}")

    # Single stepping; none after POPF that sets TF or MOV SS, one per REP iteration
    p.emit("mov ax, ss", "mov ecx, 2", f"mov esi, {X:#x}", f"mov edi, {X + 16:#x}", "cld")
    step(6)
    p.emit("pushfd", "or dword ptr [esp], 0x100", "popfd")
    where = []
    p.emit("nop"); where.append(p.here)
    p.emit("mov ss, ax", "inc edx"); where.append(p.here)
    rep = p.here
    p.emit(b"\xf3\xa4"); where += [rep, p.here]
    p.emit(b"\xeb\x03", b"\x90" * 3); where.append(p.here)
    p.emit("nop"); where.append(p.here)
    p.emit("nop", "nop")
    p.log("tf", *(v for w in where for v in (w, BS)))

    def bp(n, address, rw, size, enable=True):
        """DR7 image; sets the address register."""
        p.emit(f"mov eax, {address:#x}", f"mov dr{n}, eax")
        return ((rw | size << 2) << (16 + 4 * n)) | ((2 << (2 * n)) if enable else 0)

    def dr7(value):
        p.emit(f"mov eax, {value | 0x400:#x}", "mov dr7, eax")

    step(100)
    # Data breakpoints: write only (4 bytes), read or write (1 byte), a disabled match also shows
    v = bp(0, X + 0x40, 1, 3) | bp(1, X + 0x47, 3, 0) | bp(3, X + 0x43, 1, 0, False)
    p.emit(f"mov ebx, {X + 0x40:#x}")
    dr7(v)
    where = []
    p.emit("mov word ptr [ebx + 2], ax"); where += [p.here, 9]
    p.emit("mov eax, [ebx]", "mov [ebx + 0x48 - 0x40], eax", "mov dword ptr [ebx - 4], eax")
    p.emit("mov byte ptr [ebx], al"); where += [p.here, 1]
    p.emit("mov eax, [ebx + 4]"); where += [p.here, 2]
    p.emit("push dword ptr [ebx + 7]"); where += [p.here, 2]
    p.emit("pop eax", "mov word ptr [ebx + 3], ax"); where += [p.here, 9]
    p.emit(f"mov edi, {X + 0x3e:#x}", "mov ecx, 4", b"\xf3\xaa"); where += [p.here - 2, 1, p.here, 1]
    p.emit("nop")
    dr7(0)
    p.log("data", *where)
    # Code breakpoint: a fault before the instruction, once with RF set; not after MOV SS
    p.emit("mov eax, 0")
    mark = p.here
    p.emit("mov eax, 0x11111111", "mov dr2, eax", "mov eax, 0x420", "mov dr7, eax", "xor ecx, ecx", "mov ax, ss")
    at = p.here
    p.patch(mark + 1, at)
    p.emit("inc ecx", "nop", "cmp ecx, 2", b"\x72" + pack("b", -7))
    p.check("code.count", "ecx", 2)
    p.log("code", at, 4, at, 4)
    mark = p.here
    p.emit("mov eax, 0x11111111", "mov dr2, eax", "mov ax, ss", "mov ss, ax")
    p.patch(mark + 1, p.here)
    p.emit("nop")
    dr7(0)
    p.log("code.movss")
    # I/O breakpoint needs CR4.DE
    p.emit("mov eax, 8", "mov cr4, eax")
    dr7(bp(3, 0xf1, 2, 0))
    p.emit("in al, 0xf0", "in al, 0xf1")
    w = p.here
    p.emit("in ax, 0xf0")
    w2 = p.here
    dr7(0)
    p.emit("xor eax, eax", "mov cr4, eax")
    p.log("io", w, 8, w2, 8)
    # General detect
    dr7(0x2000)
    w = p.here
    p.emit("mov eax, dr0", "mov eax, dr7")
    p.check("gd.dr7", "eax", 0x400)
    p.log("gd", w, BD)
    # Reserved bits, DR4 as DR6 without CR4.DE and #UD with it
    p.emit("xor eax, eax", "mov dr6, eax", b"\x0f\x21\xe0")
    p.check("dr6.fixed", "eax", 0xffff0ff0)
    p.emit("mov eax, 8", "mov cr4, eax")
    p.fault("dr4.de", b"\x0f\x21\xe0", 6)
    p.emit("xor eax, eax", "mov cr4, eax")
    # Task switch with the T bit: trap before the first instruction of the new task
    p.emit(f"mov eax, {TSS2:#x}", f"mov dword ptr [eax + 0x64], 0x2000001", "mov dword ptr [eax + 0x24], 2",
           f"mov dword ptr [eax + 0x38], {STACK - 0x2000:#x}", f"mov dword ptr [eax + 0x4c], {CODE0:#x}",
           f"mov dword ptr [eax + 0x50], {DATA0:#x}", f"mov dword ptr [eax + 0x48], {DATA0:#x}",
           f"mov dword ptr [eax + 0x54], {DATA0:#x}")
    mark = p.here
    p.emit(b"\xc7\x40\x20\0\0\0\0", b"\x9a" + pack("<IH", 0, TR2), b"\xeb\x01")
    p.patch(mark + 3, p.here)
    w = p.here
    p.emit("iretd")
    p.log("tbit", w, BT)

    # Alignment check at CPL 3 only
    p.emit("mov eax, 0x40011", "mov cr0, eax")

    def user(name, lines, vector=0x40, error=0, at=None, flags=0x40002):
        def body():
            p.emit(f"push {DATA3 | 3:#x}", f"push {USTACK:#x}", f"push {flags:#x}", f"push {CODE3 | 3:#x}")
            mark = p.here
            p.emit(b"\x68\0\0\0\0", "iretd")
            p.patch(mark + 1, p.here)
            p.emit(f"mov eax, {DATA3 | 3:#x}", "mov ds, ax", "mov es, ax")
            for i, line in enumerate(lines):
                if i == at:
                    body.eip = p.here
                p.emit(line)
            p.emit("int 0x40")
        body.eip = None
        p.escape(body)
        p.raised(name, vector, error, body.eip)
    p.emit(f"mov ebx, {X + 0x100:#x}")
    user("ac.aligned", ["mov eax, [ebx]", "mov ax, [ebx + 2]", "mov al, [ebx + 3]", "fldz", "fstp qword ptr [ebx + 8]"])
    user("ac.dword", ["mov eax, [ebx + 4]", "mov eax, [ebx + 2]"], 17, 0, 1)
    user("ac.word", ["mov [ebx + 1], ax"], 17, 0, 0)
    user("ac.qword", ["fld qword ptr [ebx + 4]"], 17, 0, 0)
    user("ac.string", ["mov esi, ebx", "lea edi, [ebx + 1]", b"\xa5"], 17, 0, 2)
    user("ac.off", ["mov eax, [ebx + 2]"], flags=2)
    p.emit("pushfd", "or dword ptr [esp], 0x40000", "popfd", "mov eax, [ebx + 1]", "mov eax, 0x11", "mov cr0, eax")
    user("ac.noam", ["mov eax, [ebx + 2]"])
    user("rdmsr.cpl3", ["xor ecx, ecx", "rdmsr"], 13, 0, 1)

    # MSRs and performance counters
    p.emit("mov ecx, 0x2000")
    p.fault("rdmsr.bad", asm("rdmsr", 0), 13)
    p.fault("wrmsr.bad", asm("wrmsr", 0), 13)
    p.emit("mov ecx, 0x10", "mov eax, 0", "mov edx, 0x1234", "wrmsr", "rdtsc")
    p.check("tsc.write", "edx", 0x1234)

    def count(events, body):
        """CTR0 and CTR1 over body, less the counting overhead; in ESI and EDI."""
        cesr = events[0] | 0x40 | (events[1] | 0x40) << 16
        for code, sign in ((b"", "sub"), (body, "add")):
            p.emit("xor eax, eax", "xor edx, edx")
            for msr in (0x12, 0x13):
                p.emit(f"mov ecx, {msr:#x}", "wrmsr")
            if not code:
                p.emit("xor esi, esi", "xor edi, edi")
            p.emit("mov ecx, 0x11", f"mov eax, {cesr:#x}", "wrmsr")
            p.emit(code)
            p.emit("mov ecx, 0x11", "xor eax, eax", "xor edx, edx", "wrmsr", "mov ecx, 0x12", "rdmsr", f"{sign} esi, eax",
                   "mov ecx, 0x13", "rdmsr", f"{sign} edi, eax")
    # The loop runs warm: 8 iterations of 6 instructions, 2 reads, 1 write each
    loop = (asm("mov ebp, 8", 0) + asm("mov eax, [ebx]", 0) + asm("mov edx, [ebx + 4]", 0) + asm("mov [ebx + 8], eax", 0) +
            asm("inc edx", 0) + asm("dec ebp", 0))
    loop += b"\x75" + pack("b", -(len(loop) - 5 + 2))
    count((0x16, 0x28), loop)
    p.check("perf.instructions", "esi", 1 + 8 * 6)
    p.check("perf.accesses", "edi", 8 * 3)
    count((0x00, 0x01), loop)
    p.check("perf.reads", "esi", 16)
    p.check("perf.writes", "edi", 8)
    count((0x17, 0x12), loop)
    p.emit("cmp esi, 8", "setae al", "movzx eax, al")
    p.check("perf.pairs", "eax", 1)
    p.check("perf.branches", "edi", 8)
    # TR12.SE: no pairing
    p.emit("mov ecx, 0xe", "mov eax, 4", "xor edx, edx", "wrmsr")
    count((0x17, 0x16), loop)
    p.check("se.pairs", "esi", 0)
    p.check("se.instructions", "edi", 49)
    # TR12.TR: a branch trace cycle for each taken branch
    p.emit("mov ecx, 0xe", "xor eax, eax", "xor edx, edx", "wrmsr", "in al, 0xf2", "mov bl, al", "mov al, 2", "wrmsr",
           b"\xeb\x01\x90", b"\xeb\x01\x90", b"\x72\x01\x90", "mov eax, 0", "wrmsr", "in al, 0xf2", "sub al, bl",
           "movzx eax, al")
    p.check("trace.cycles", "eax", 2)
    return p.build()


def vm():
    VCODE = 0x50000          # virtual-8086 code segment 5000h
    n = len(G)
    CG32, CG16, CGU, CGNP, CGK, CGN = (8 * (n + i) for i in range(6))
    TG = 8 * (n + 6)
    CONF = 8 * (n + 7)
    RO0, XO3, NPD = (8 * (n + 8 + i) for i in range(3))
    p = System()
    own = p.own
    t32 = own.here                                 # call gate target: record frame, return 32-bit
    own.emit(f"mov eax, ss:[esp + 8]", "mov edx, ss:[esp + 12]", "mov esi, esp", "mov edi, ss:[esp + 4]", "mov cx, cs",
             "mov ebp, ss:[esp + 16]", "retf 8")
    t0 = own.here
    own.emit("mov eax, ss:[esp]", "mov edx, ss:[esp + 4]", "mov esi, esp", "retf")
    t16 = own.here
    own.emit("movzx eax, word ptr ss:[esp]", "movzx edx, word ptr ss:[esp + 2]", "mov esi, esp", b"\x66\xcb")
    tj = own.here
    own.emit("jmp ebp")
    p.gdt += [gate(CODE0, t0, 0x8c), gate(CODE0, t16, 0x84), pack("<HHBBH", t32 & 0xffff, CODE0, 2, 0xec, 0),
              gate(CODE0, t0, 0x0c), gate(CODE0, tj, 0x8c), gate(0, t0, 0x8c),
              gate(TR2, 0, 0x85), descriptor(0, 0xfffff, 0x9f, 0xc0),
              descriptor(0, 0xfffff, 0x91, 0xc0), descriptor(0, 0xfffff, 0xf9, 0xc0), descriptor(0, 0xfffff, 0x13, 0xc0)]
    p.idt[0x5e] = gate(TR2, 0, 0xe5)
    p.idt[0x0b] = gate(TR2, 0, 0x85)
    p.idt[0x5f] = gate(CONF, own.here, 0xee)       # conforming handler
    own.emit("iretd")
    IOPL3, VM, VIF, VIP = 0x3000, 0x20000, 0x80000, 0x100000

    def v86(name, code, vector=0x40, error=0, eip=None, flags=IOPL3, segs=(0x2100, 0x2200, 0x2300, 0x2400)):
        """Run 16-bit code at 5000:0100 in VM86 mode until an exception or INT."""
        prog = Program(VCODE + 0x100, 16)
        prog.base = 0x100
        at = None
        for i, line in enumerate(code):
            if i == eip:
                at = prog.here
            prog.emit(line)
        end = prog.here
        prog.emit("int 0x40")
        blob = bytes(prog.code) + b"\x90" * (-len(prog.code) % 4)
        for i in range(0, len(blob), 4):
            p.emit(f"mov dword ptr [{VCODE + 0x100 + i:#x}], {int.from_bytes(blob[i:i + 4], 'little'):#x}")

        def body():
            es, ds, fs, gs = segs
            for value in (gs, fs, ds, es, 0x2800, 0x1000, flags | VM | 2, 0x5000, 0x100):
                p.emit(b"\x68" + pack("<I", value))
            p.emit("iretd")
        p.escape(body)
        p.raised(name, vector, error, at if eip is not None else (end + 2 if vector == 0x40 else None))

    # ---- virtual-8086 mode
    v86("vm.run", ["mov ax, cs", "mov word ptr [0x10], ax", "mov ax, 0x2500", "mov es, ax", "mov word ptr es:[2], 0x4321",
                   push16(0x1111), "mov bx, sp", "mov cx, ss:[bx]", "mov word ptr fs:[0], cx", "xor eax, eax", "mov ax, sp"])
    p.check_mem("vm.ds", 0x22010, 0x5000)
    p.check_mem("vm.es", 0x25000, 0x43210000)
    p.check_mem("vm.fs", 0x23000, 0x1111)
    for name, i, value in (("cs", 2, 0x5000), ("ss", 5, 0x2800), ("es", 6, 0x2500), ("ds", 7, 0x2200),
                           ("fs", 8, 0x2300), ("gs", 9, 0x2400), ("handler.ds", 10, 0)):
        p.check_mem("vm.frame." + name, FRAME + 4 * i, value)
    p.check_mem("vm.frame.esp", FRAME + 16, 0xffe)
    # x87 environment in the real-mode formats (figures 6-7 and 6-9)
    v86("vm.fpenv", ["fninit", "fld1", b"\xd9\x1e\x34\x12", b"\xd9\x36\x40\x01", b"\x66\xd9\x36\x60\x01",
                     b"\xd9\x26\x40\x01", b"\xd9\x36\x80\x01", b"\x66\xd9\x26\x60\x01", b"\x66\xd9\x36\xa0\x01", "fninit"])
    FIP, FDP, FOP = 0x50104, 0x23234, 0x11e
    for name, at, env in (("16", 0x140, pack("<7H", 0x37f, 0, 0xffff, FIP & 0xffff, FIP >> 16 << 12 | FOP, FDP & 0xffff, FDP >> 16 << 12)),
                          ("32", 0x160, pack("<7I", 0xffff037f, 0xffff0000, 0xffffffff, 0xffff0000 | FIP & 0xffff, FIP >> 16 << 12 | FOP,
                                            0xffff0000 | FDP & 0xffff, FDP >> 16 << 12))):
        for back in (0, 0x40):                      # as stored, and stored again after FLDENV
            for i in range(0, len(env) - 3, 4):
                p.check_mem(f"vm.fpenv{name}.{back + i:x}", 0x22000 + at + back + i, int.from_bytes(env[i:i + 4], "little"))
    p.emit(f"mov eax, [{FRAME + 12:#x}]", "and eax, 0x3f3700")
    p.check("vm.frame.eflags", "eax", VM | IOPL3)
    p.check_mem("vm.push", 0x28ffe, 0x1111)
    v86("vm.int.dpl", ["int 0x21"], 13, 0x21 * 8 + 2, 0)
    v86("vm.hlt", ["hlt"], 13, 0, 0)
    v86("vm.wrap", ["mov word ptr [0xffff], ax"], 13, 0, 0)
    v86("vm.wrap.ss", ["mov bp, 0xffff", "mov ax, [bp]"], 12, 0, 1)
    v86("vm.lgdt", ["lgdt [0]"], 13, 0, 0)
    v86("vm.lldt", ["lldt ax"], 6, 0, 0)
    v86("vm.io", ["in al, 0xf0"], 13, 0, 0)
    v86("vm.conforming", ["int 0x5f"], 13, CONF, 0)
    for name, line in (("cli", "cli"), ("sti", "sti"), ("pushf", "pushf"), ("popf", "popf"), ("iret", "iret"),
                       ("int", "int 0x40")):
        v86(f"vm.iopl0.{name}", [line], 13, 0, 0, flags=0)
    v86("vm.iopl0.int3", ["int3"], 3, flags=0)
    v86("vm.flags3", ["cli", "sti", "pushf", "pop ax", "mov [0x20], ax", push16(0x7ed7), "popf", "pushf", "pop ax", "mov [0x22], ax"])
    p.check_mem("vm.flags3.images", 0x22020, 0x7ed73202)

    # ---- virtual interrupts (CR4.VME)
    p.emit("mov eax, 1", "mov cr4, eax", "mov dword ptr [0x84], 0x50000300", "mov dword ptr [0x50300], 0xcf1234bb",
           "mov dword ptr [0x%x], 0" % (TSS + 0x1e0))
    eflags = lambda name, value: (p.emit(f"mov eax, [{FRAME + 12:#x}]", "and eax, 0x3f3200"), p.check(name, "eax", value))
    # Redirection bitmap below the I/O map base (200h): vector 40h goes to the monitor
    p.emit(f"mov dword ptr [{TSS + 0x1e0 + 8:#x}], 1")
    v86("vme.sti", ["sti", "pushf", "pop word ptr [0x40]", "hlt"], 13, 0, 3, flags=0)
    eflags("vme.sti.flags", VM | VIF)
    p.check_mem("vme.pushf", 0x22040, 0x3202)
    v86("vme.cli", ["cli", "pushf", "pop word ptr [0x40]", "hlt"], 13, 0, 3, flags=VIF)
    eflags("vme.cli.flags", VM)
    p.check_mem("vme.pushf.off", 0x22040, 0x3002)
    v86("vme.sti.vip", ["sti"], 13, 0, 0, flags=VIP)
    v86("vme.popf", [push16(0x200), "popf", "hlt"], 13, 0, 2, flags=0)
    eflags("vme.popf.flags", VM | VIF)
    v86("vme.popf.tf", [push16(0x100), "popf"], 13, 0, 1, flags=0)
    v86("vme.pushfd", ["pushfd"], 13, 0, 0, flags=0)
    v86("vme.int", ["sti", "int 0x21", "mov [0x50], bx", "pushf", "pop word ptr [0x52]", "hlt"], 13, 0, 5, flags=0)
    p.check_mem("vme.int.handler", 0x22050, 0x32021234)
    p.check_mem("vme.int.frame", 0x28ffa, 0x50000103 + 0)
    p.check_mem("vme.int.flags", 0x28ffc, 0x32025000)
    v86("vme.int.monitor", ["int 0x40"], 13, 0, 0, flags=0)
    v86("vme.int.iopl3", ["int 0x21", "mov [0x54], bx"])
    p.check_mem("vme.int.iopl3.handler", 0x22054, 0x1234)

    # ---- protected-mode virtual interrupts (CR4.PVI)
    p.emit("mov eax, 2", "mov cr4, eax")

    def user(name, lines, vector=0x40, error=0, at=None, flags=2):
        def body():
            p.emit(f"push {DATA3 | 3:#x}", f"push {USTACK:#x}", f"push {flags:#x}", f"push {CODE3 | 3:#x}")
            mark = p.here
            p.emit(b"\x68\0\0\0\0", "iretd")
            p.patch(mark + 1, p.here)
            for i, line in enumerate(lines):
                if i == at:
                    body.eip = p.here
                p.emit(line)
            p.emit("int 0x40")
        body.eip = None
        p.escape(body)
        p.raised(name, vector, error, body.eip)
    user("pvi.sti", ["sti"])
    eflags("pvi.sti.flags", VIF)
    user("pvi.cli", ["cli"], flags=VIF | 0x202)
    eflags("pvi.cli.flags", 0x200)
    user("pvi.vip", ["sti"], 13, 0, 0, flags=VIP)
    p.emit("xor eax, eax", "mov cr4, eax")
    user("pvi.off", ["sti"], 13, 0, 0)

    # ---- VM86 task through a task switch, and back with a task gate
    def task(tss, eip, flags, segs):
        p.emit(f"mov edi, {tss:#x}", f"mov dword ptr [edi + 0x24], {flags:#x}", f"mov dword ptr [edi + 0x38], 0xf00" if flags & VM else
               f"mov dword ptr [edi + 0x38], {STACK - 0x3000:#x}", f"mov dword ptr [edi + 4], {STACK - 0x4000:#x}",
               f"mov dword ptr [edi + 8], {DATA0:#x}", "mov dword ptr [edi + 0x60], 0", "mov dword ptr [edi + 0x64], 0x2000000")
        for i, s in enumerate(segs):
            p.emit(f"mov dword ptr [edi + {0x48 + 4 * i:#x}], {s:#x}")
        p.emit(b"\xc7\x47\x20" + pack("<I", eip))
        return p.here - 4
    code = asm("mov ax, ds; mov [0x60], ax; hlt", 0x400, 16)
    code += b"\x90" * (-len(code) % 4)
    for i in range(0, len(code), 4):
        p.emit(f"mov dword ptr [{VCODE + 0x400 + i:#x}], {int.from_bytes(code[i:i + 4], 'little'):#x}")
    task(TSS3, 0x400, VM | IOPL3 | 2, (0x2100, 0x5000, 0x2800, 0x2200, 0x2300, 0x2400))
    p.escape(lambda: p.emit(b"\xea" + pack("<IH", 0, TR3)))
    p.raised("vmtask", 13, 0)
    p.check_mem("vmtask.ds", 0x22060, 0x2200)
    p.check_mem("vmtask.frame.ds", FRAME + 28, 0x2200)
    p.emit("xor eax, eax", "str ax")
    p.check("vmtask.tr", "eax", TR3)
    # Back to the main task: its TSS holds this point; the JMP saves nothing useful there
    hole = task(TSS, 0, 2, (DATA0, CODE0, DATA0, DATA0, DATA0, DATA0))
    p.emit(f"mov dword ptr [edi + 0x38], {STACK:#x}", f"mov dword ptr [edi + 4], {STACK - 0x1000:#x}",
           b"\xea" + pack("<IH", 0, TR0))
    p.patch(hole, p.here)
    p.emit("xor eax, eax", "str ax")
    p.check("maintask.tr", "eax", TR0)

    # ---- task gates in the IDT
    hole = task(TSS2, 0, 2, (DATA0, CODE0, DATA0, DATA0, DATA0, DATA0))
    skip = p.here
    p.emit(b"\xe9\0\0\0\0")
    p.patch(hole, p.here)
    again = p.here
    p.emit(f"mov [{SCRATCH + 0x200:#x}], esp", "pushfd", f"pop dword ptr [{SCRATCH + 0x204:#x}]",
           f"mov eax, [{TSS2:#x}]", f"mov [{SCRATCH + 0x208:#x}], eax", f"mov eax, [{TSS + 0x20:#x}]",
           f"mov [{SCRATCH + 0x20c:#x}], eax", "iretd")
    p.emit("pop eax", f"mov [{SCRATCH + 0x210:#x}], eax", f"mov [{SCRATCH + 0x214:#x}], esp",
           f"mov eax, [{SCRATCH + 0x218:#x}]", f"mov [{TSS + 0x20:#x}], eax", "iretd", f"jmp {again:#x}")
    p.code[skip + 1 - p.base:skip + 5 - p.base] = pack("<i", p.here - skip - 5)
    p.emit("int 0x5e")
    ret = p.here
    p.check_mem("taskgate.esp", SCRATCH + 0x200, STACK - 0x3000)
    p.emit(f"mov eax, [{SCRATCH + 0x204:#x}]", "and eax, 0x4200")
    p.check("taskgate.nt", "eax", 0x4000)
    p.emit(f"movzx eax, word ptr [{SCRATCH + 0x208:#x}]")
    p.check("taskgate.link", "eax", TR0)
    p.check_mem("taskgate.eip", SCRATCH + 0x20c, ret)
    p.emit("pushfd", "pop eax", "and eax, 0x4000")
    p.check("taskgate.back", "eax", 0)
    # #NP through the task gate: the error code is on the new task's stack
    p.emit(b"\xc7\x05" + pack("<II", SCRATCH + 0x218, 0))
    hole = p.here - 4
    p.emit(f"mov eax, {NPD:#x}", "mov fs, ax")
    p.patch(hole, p.here)
    p.check_mem("taskgate.error", SCRATCH + 0x210, NPD)
    p.check_mem("taskgate.error.esp", SCRATCH + 0x214, STACK - 0x3000)
    # From VM86 mode, and the return restores it
    v86("taskgate.vm", ["int 0x5e", "mov [0x70], cs"])
    p.check_mem("taskgate.vm.after", 0x22070, 0x5000)

    # ---- call gates
    far = lambda sel: b"\x9a" + pack("<IH", 0xdeadbeef, sel)
    p.emit("mov ebx, esp", far(CG32))
    ret = p.here
    p.emit("sub ebx, esi")
    p.check("gate32.eip", "eax", ret)
    p.check("gate32.cs", "edx", CODE0)
    p.check("gate32.depth", "ebx", 8)
    # A 16-bit gate saves the low half of EIP; the target returns to that offset.
    # Call it from a copy of the code below 64 KiB
    stub = Program(0x7000)
    stub.emit("mov ebx, esp", far(CG16), "sub ebx, esi", "ret")
    blob = bytes(stub.code) + b"\x90" * (-len(stub.code) % 4)
    for i in range(0, len(blob), 4):
        p.emit(f"mov dword ptr [{0x7000 + i:#x}], {int.from_bytes(blob[i:i + 4], 'little'):#x}")
    p.emit("mov eax, 0x7000", "call eax")
    p.check("gate16.ip", "eax", 0x7009)
    p.check("gate16.cs", "edx", CODE0)
    p.check("gate16.depth", "ebx", 4)
    hole = p.here
    p.emit("mov ebp, 0x11111111", b"\xea" + pack("<IH", 0, CGK), "hlt")
    p.patch(hole + 1, p.here)
    p.check("gate.jmp", "ebp", p.here)
    p.fault("gate.null", far(CGN), 13, 0)
    # CPL 3 to 0 with two parameters
    user("gate.inner", ["push 0x1111", "push 0x2222", far(CGU), f"mov ss:[{SCRATCH + 0x300:#x}], eax", f"mov ss:[{SCRATCH + 0x304:#x}], edx",
                        f"mov ss:[{SCRATCH + 0x308:#x}], esi", f"mov ss:[{SCRATCH + 0x30c:#x}], edi", f"mov ss:[{SCRATCH + 0x310:#x}], esp",
                        f"mov ss:[{SCRATCH + 0x314:#x}], cx", f"mov ss:[{SCRATCH + 0x318:#x}], ebp"])
    for i, (name, value) in enumerate((("param0", 0x2222), ("param1", 0x1111), ("esp", STACK - 0x1000 - 24), ("cs", CODE3 | 3),
                                       ("outer.esp", USTACK), ("handler.cs", CODE0), ("frame.esp", USTACK - 8))):
        p.check_mem("gate.inner." + name, SCRATCH + 0x300 + 4 * i, value)
    p.check_mem("gate.inner.frame.ss", STACK - 0x1000 - 4, DATA3 | 3)
    user("gate.dpl", [far(CG32)], 13, CG32, 0)
    user("gate.jmp.inner", [b"\xea" + pack("<IH", 0, CGU)], 13, CODE0, 0)

    # ---- ENTER with nesting levels
    p.emit("mov ebx, esp", f"mov ebp, {SCRATCH + 0x420:#x}", f"mov dword ptr [{SCRATCH + 0x41c:#x}], 0xaaaa1111",
           f"mov dword ptr [{SCRATCH + 0x418:#x}], 0xbbbb2222", "enter 0x10, 3", "mov ecx, ebx", "sub ecx, esp", "mov edx, ebx",
           "sub edx, ebp", "mov esi, [ebp]", "mov edi, [ebp - 4]", "mov eax, [ebp - 8]", "push dword ptr [ebp - 12]", "pop ebp", "sub ebp, ebx",
           "mov esp, ebx")
    p.check("enter.level1", "edi", 0xaaaa1111)
    p.check("enter.level2", "eax", 0xbbbb2222)
    p.check("enter.ebp", "esi", SCRATCH + 0x420)
    p.check("enter.frame", "ebp", -4)
    p.check("enter.esp", "ecx", 4 + 12 + 16)
    p.check("enter.newebp", "edx", 4)
    p.emit("mov ebx, esp", f"mov ebp, {SCRATCH + 0x420:#x}", b"\x66\xc8\x02\x00\x02", "mov ecx, ebx", "sub ecx, esp",
           "mov eax, [esp + 2]", "mov esp, ebx", "sub ebx, 2", "shl eax, 16", "shl ebx, 16", "sub eax, ebx")
    p.check("enter16.esp", "ecx", 2 + 4 + 2)
    p.check("enter16.frame", "eax", 0)

    # ---- VERR, VERW
    def verify(name, op, selector, want):
        p.emit(f"mov eax, {selector:#x}", f"{op} ax", "sete al", "movzx eax, al")
        p.check(name, "eax", want)
    for op, sel, want in (("verr", DATA0, 1), ("verw", DATA0, 1), ("verr", RO0, 1), ("verw", RO0, 0), ("verr", CODE0, 1),
                          ("verw", CODE0, 0), ("verr", XO3, 0), ("verr", 0, 0), ("verr", TR0, 0), ("verr", 0x1f8, 0),
                          ("verr", DATA0 | 3, 0), ("verr", CONF | 3, 1), ("verr", NPD, 1)):
        verify(f"{op}.{sel:x}", op, sel, want)
    return p.build()


def apic():
    p = System()
    own = p.own
    # Vectored interrupts log their number; LOG order shows priorities.
    A = 0xfee00000
    ID, VER, TPR, APR, PPR, EOI, RRR, LDR, DFR, SVR = (A + 16 * i for i in (2, 3, 8, 9, 10, 11, 12, 13, 14, 15))
    ISR, TMR, IRR, ESR, ICR, ICRH = A + 0x100, A + 0x180, A + 0x200, A + 0x280, A + 0x300, A + 0x310
    TIMER, LINT0, LINT1, ERROR, IC, CC, DCR = (A + i for i in (0x320, 0x350, 0x360, 0x370, 0x380, 0x390, 0x3e0))

    def handler(v, eoi=True):
        at = own.here
        own.emit("push eax", "push ebx", f"mov ebx, ss:[{LOGN:#x}]", f"mov dword ptr ss:[{LOG:#x} + ebx*4], {v:#x}",
                 f"inc dword ptr ss:[{LOGN:#x}]")
        if eoi:
            own.emit(f"mov dword ptr [{EOI:#x}], 0")
        own.emit("pop ebx", "pop eax", "iretd")
        p.idt[v] = gate(CODE0, at, 0x8e)
    for v in (0x41, 0x52, 0x53, 0x54, 0x63, 0x74):
        handler(v)
    handler(0x2e, False)
    handler(0x02, False)

    def w(reg, value):
        p.emit(f"mov dword ptr [{reg:#x}], {value:#x}")

    def msg(mode, vector, dest=2, logical=0, trig=0, eoi=0, level=1):
        """apic_msg_t"""
        return eoi << 22 | logical << 21 | mode << 18 | trig << 17 | level << 16 | dest << 8 | vector

    def send(value, seen=None, name=None):
        p.emit(f"mov eax, {value:#x}", "mov dx, 0xd0", "out dx, eax", "nop", "nop")
        if seen is not None:
            port(3)
            p.check(name, "eax", seen)

    def port(n):
        p.emit(f"mov al, {n}", "mov dx, 0xd8", "out dx, al", "in eax, 0xf0")

    def status(v):
        p.emit(f"mov al, {v:#x}", "mov dx, 0xd4", "out dx, al")
    wait = b"\x90" * 40
    p.emit("mov eax, 1", "cpuid", "and edx, 0x200")
    p.check("cpuid", "edx", 0x200)
    for name, reg, value in (("id", ID, 2 << 24), ("version", VER, 0x30010), ("tpr", TPR, 0), ("ldr", LDR, 0), ("dfr", DFR, 0xffffffff),
                             ("svr", SVR, 0xff), ("lvt0", TIMER, 0x10000), ("lvt1", LINT0, 0x10000), ("lvt2", LINT1, 0x10000),
                             ("lvt3", ERROR, 0x10000), ("icr", ICR, 0), ("esr", ESR, 0)):
        p.check_mem("reset." + name, reg, value)
    # Masked mode: LVT masks stay set, INTR and NMI do not pass, fixed messages are not accepted, NMI messages are
    w(LINT0, 0x700)
    p.check_mem("masked.lvt", LINT0, 0x10700)
    p.emit("sti", *out(0xe4, 0), *out(0xe0, 0x2e), wait)
    p.check_mem("masked.pins", LOGN, 0)
    send(msg(0, 0x41), 0, "masked.fixed")
    send(msg(4, 0), 1, "masked.nmi")
    p.emit(wait)
    p.log("masked.nmi.taken", 2)
    # Through-local mode: the pending 8259A request arrives with its own vector
    w(SVR, 0x1f3)
    p.check_mem("svr", SVR, 0x1ff)
    w(LINT0, 0x700)
    p.emit(wait)
    p.log("extint", 0x2e)
    w(LINT1, 0x400)
    p.emit(*out(0xe4, 0), wait)
    p.log("lint1.nmi", 2)
    p.check_mem("extint.isr", ISR + 0x20, 0)
    # Register read and write widths, code fetches elsewhere
    w(TPR, 0x35)
    p.emit(f"movzx eax, byte ptr [{TPR:#x}]")
    p.check("tpr.byte", "eax", 0x35)
    p.check_mem("ppr.tpr", PPR, 0x35)
    w(TPR, 0)
    # Fixed edge LINT1
    w(LINT1, 0x41)
    p.emit(*out(0xe4, 0), wait)
    p.log("lint1.fixed", 0x41)
    # Priorities: requests of 41, 63, 52 and 74 made with IF = 0 leave highest first
    p.emit("cli")
    for v in (0x41, 0x63, 0x52, 0x74):
        send(msg(0, v), 1, f"accept.{v:x}")
    p.check_mem("irr.2", IRR + 0x20, 1 << 1 | 1 << 0x12)
    p.check_mem("irr.3", IRR + 0x30, 1 << 3 | 1 << 0x14)
    p.check_mem("apr", APR, 0x70)
    w(TPR, 0x60)
    p.emit("sti", wait, "cli")
    p.log("tpr.blocks", 0x74)
    p.check_mem("irr.after", IRR + 0x30, 1 << 3)
    w(TPR, 0)
    p.emit("sti", wait)
    p.log("order", 0x63, 0x52, 0x41)
    # Two slots per level: 52 and 53 pend, 54 must retry, 53 again is accepted
    p.emit("cli")
    send(msg(0, 0x52), 1, "slot.1")
    send(msg(1, 0x53), 1, "slot.2")
    send(msg(0, 0x54), 3, "slot.full")
    send(msg(1, 0x53), 5, "slot.same")
    p.emit("sti", wait)
    p.log("slots", 0x53, 0x52)
    # Destinations: other ID, broadcast, flat and cluster logical
    p.emit("cli")
    w(LDR, 0x24000000)
    for name, d, logical, hit in (("other", 3, 0, 0), ("all", 15, 0, 1), ("flat", 0x04, 1, 1), ("flat.miss", 0x03, 1, 0)):
        send(msg(0, 0x41, d, logical), hit, "dest." + name)
        p.emit("sti", wait, "cli", f"mov dword ptr [{LOGN:#x}], 0")
    w(DFR, 0)
    p.check_mem("dfr.cluster", DFR, 0x0fffffff)
    for name, d, hit in (("cluster", 0x26, 1), ("cluster.member", 0x23, 0), ("cluster.other", 0x34, 0), ("cluster.all", 0xff, 1)):
        send(msg(0, 0x41, d, 1), hit, "dest." + name)
        p.emit("sti", wait, "cli", f"mov dword ptr [{LOGN:#x}], 0")
    w(DFR, 0xf0000000)
    # Level messages set TMR, and their EOI goes out as a message
    send(msg(0, 0x63, trig=1), 1, "level")
    p.check_mem("level.tmr", TMR + 0x30, 1 << 3)
    p.emit("sti", wait)
    p.log("level.taken", 0x63)
    port(1)
    p.check("level.eoi", "eax", 1 << 22 | 0x63)
    port(2)
    p.check("level.eoi.count", "eax", 1)
    # Commands: self, to others, retried, not accepted, all but self
    w(ICR, 0x40000 | 0x4000 | 0x52)
    p.emit(wait)
    p.log("self", 0x52)
    w(ICRH, 5 << 24)
    w(ICR, 0x4000 | 0x74)
    p.check_mem("ipi.busy", ICR, 0x5074)
    p.emit(wait, wait)
    p.check_mem("ipi.idle", ICR, 0x4074)
    port(1)
    p.check("ipi.message", "eax", msg(0, 0x74, 5))
    status(1)
    w(ICR, 0x4000 | 0x75)
    p.emit(wait, wait, wait)
    port(2)
    p.check("ipi.retried", "eax", 4)
    w(ICR, 0xc0000 | 0x4000 | 0x400)
    p.emit(wait, wait)
    port(1)
    p.check("ipi.nmi.others", "eax", msg(4, 0, 15))
    w(ICR, 0x80000 | 0x4000 | 0x41)
    p.emit(wait, wait)
    p.log("ipi.all", 0x41)
    p.emit(f"mov dword ptr [{ESR:#x}], 0", f"mov eax, [{ESR:#x}]")
    # Errors, with the error interrupt
    w(ERROR, 0x54)
    status(2)
    w(ICR, 0x4000 | 0x74)
    p.emit(wait, wait)
    p.log("error.taken", 0x54)
    p.check_mem("esr.send.accept", ESR, 4)
    p.check_mem("esr.cleared", ESR, 0)
    status(0)
    w(ICR, 0x40000 | 0x4000 | 0x08)
    p.check_mem("esr.illegal.vector", ESR, 0x40)
    p.emit(f"mov eax, [{A + 0x40:#x}]")
    p.check_mem("esr.illegal.register", ESR, 0x80)
    p.emit(wait, f"mov dword ptr [{LOGN:#x}], 0")
    # Remote read
    status(0x93)
    w(ICR, 0x4000 | 0x300 | 0x02)
    p.check_mem("remote.progress", ICR, 0x15302)
    p.emit(wait, wait)
    p.check_mem("remote.valid", ICR, 0x24302)
    p.check_mem("remote.data", RRR, 0x93939393)
    status(0)
    w(ICR, 0x4000 | 0x300 | 0x02)
    p.emit(wait, wait)
    p.check_mem("remote.invalid", ICR, 0x04302)
    # Timer: one shot, then periodic
    w(DCR, 0xb)
    w(TIMER, 0x41)
    w(IC, 300)
    p.emit(f"mov eax, [{CC:#x}]", "cmp eax, 300", "setbe bl", "cmp eax, 200", "seta bh", "movzx ebx, bx")
    p.check("timer.counts", "ebx", 0x101)
    p.emit("mov ecx, 400", b"\x49\x75\xfd")
    p.log("timer.once", 0x41)
    p.check_mem("timer.stopped", CC, 0)
    w(TIMER, 0x20041)
    w(DCR, 1)
    w(IC, 200)
    p.emit(f"cmp dword ptr [{LOGN:#x}], 3", b"\x72\xf7", "cli")
    w(IC, 0)
    p.log("timer.periodic", 0x41, 0x41, 0x41)
    p.emit("sti", wait, f"mov dword ptr [{LOGN:#x}], 0", "cli")
    # The two prescales: 100 counts at divide by 8 take at least 800 clocks
    w(TIMER, 0x10000)
    w(DCR, 2)
    w(IC, 100)
    p.emit("rdtsc", "mov esi, eax", f"cmp dword ptr [{CC:#x}], 0", b"\x75\xf7", "rdtsc", "sub eax, esi", "cmp eax, 700", "seta bl",
           "cmp eax, 900", "setb bh", "movzx ebx, bx")
    p.check("timer.divide", "ebx", 0x101)
    # Software disable masks the LVT and keeps requests
    send(msg(0, 0x52), 1, "off.request")
    w(SVR, 0xff)
    p.check_mem("off.lvt", LINT0, 0x10700)
    p.check_mem("off.irr", IRR + 0x20, 1 << 0x12)
    p.emit("sti", wait)
    p.log("off.taken", 0x52)
    # The page never enters a cache or the bus: memory there reads FFh
    p.emit("mov eax, [0xfee01020]")
    p.check("beside", "eax", 0xffffffff)
    return p.build()


def fpu():
    """x87 exceptions as a program sees them: #MF, blocked stores, environment."""
    D = SCRATCH + 0x200
    CW, SRC, DST, ENV = D, D + 0x10, D + 0x20, D + 0x40
    p = System()
    p.emit("mov eax, 0x31", "mov cr0, eax")

    def start(cw, *lines):
        p.emit("fninit", f"mov dword ptr [{CW:#x}], {cw:#x}", f"fldcw [{CW:#x}]", *lines)

    def status(name, value, mask=0xffff):
        p.emit("fnstsw ax", f"and eax, {mask:#x}")
        p.check(name, "eax", value)

    def store_check(name, cw, prepare, instruction, sw, *stored):
        """An x87 store over 0xaaaaaaaa words, then the status word."""
        start(cw, *prepare)
        p.emit("mov eax, 0xaaaaaaaa", *(f"mov [{DST + 4 * i:#x}], eax" for i in range(3)), instruction)
        status(name + ".sw", sw)
        for i, v in enumerate(stored):
            p.check_mem(f"{name}.{i}", DST + 4 * i, v)
    A = 0xaaaaaaaa
    huge = [f"mov dword ptr [{SRC:#x}], 0x7f7fffff", f"fld dword ptr [{SRC:#x}]", "fmul st(0), st(0)"]
    # Store of 2^256 as a single: masked gives infinity, unmasked leaves memory and stack.
    store_check("of.masked", 0x37f, huge, f"fstp dword ptr [{DST:#x}]", 0x0228, 0x7f800000, A)
    store_check("of.unmasked", 0x377, huge, f"fstp dword ptr [{DST:#x}]", 0xb888, A, A)
    p.fault("of.mf", b"\x9b", 16)
    p.emit(f"fnstenv [{ENV:#x}]")
    p.check_mem("of.env.sw", ENV + 4, 0xffffb888)
    p.check_mem("of.env.tw", ENV + 8, 0xffff3fff)
    # An unmasked precision error stores first.
    store_check("pe", 0x35f, ["fldpi"], f"fistp dword ptr [{DST:#x}]", 0x80a0, 3, A)
    p.fault("pe.mf", "fld1", 16)
    # Invalid: integer overflow masked and not, NaN to packed decimal, empty stack
    store_check("ie.masked", 0x37f, huge, f"fistp qword ptr [{DST:#x}]", 0x0001, 0, 0x80000000, A)
    store_check("ie.unmasked", 0x37e, huge, f"fistp qword ptr [{DST:#x}]", 0xb881, A, A)
    p.emit("fnclex")
    store_check("bcd.indefinite", 0x37f, ["fldz", b"\xd8\xf0"], f"fbstp [{DST:#x}]", 0x0001, 0, 0xc0000000, 0xaaaaffff)
    store_check("sf.masked", 0x37f, [], f"fstp qword ptr [{DST:#x}]", 0x0841, 0, 0xfff80000, A)
    store_check("sf.unmasked", 0x37e, [], f"fist word ptr [{DST:#x}]", 0x80c1, A)
    p.emit("fnclex")
    # Stack overflow sets C1 and, unmasked, keeps TOP.
    start(0x37e, *["fld1"] * 8)
    p.emit("fldpi")
    status("overflow", 0x82c1)
    p.fault("overflow.mf", "fldz", 16)
    # FLDCW can unmask an earlier exception: the next waiting instruction reports it.
    start(0x37f, "fld1", "fldz", b"\xd8\xf9")                          # 1 / 0
    status("unmask.before", 0x3004)
    p.emit(f"mov dword ptr [{CW:#x}], 0x37b", f"fldcw [{CW:#x}]")
    status("unmask.after", 0xb084)
    p.fault("unmask.mf", b"\x9b", 16)
    p.emit("fnclex", b"\x9b")
    # Protected-mode environment: pointers, opcode, restored by FLDENV
    start(0x37f)
    p.emit(f"mov dword ptr [{SRC:#x}], 0x40490fdb")
    at = p.here
    p.emit(f"fld dword ptr [{SRC:#x}]", f"fnstenv [{ENV:#x}]", b"\x66\xd9\x35" + pack("<I", ENV + 0x40))
    env = pack("<7I", 0xffff037f, 0xffff3800, 0xffff3fff, at, 0x01050000 | CODE0, SRC, 0xffff0000 | DATA0)
    env16 = pack("<6H", 0x37f, 0x3800, 0x3fff, at & 0xffff, CODE0, SRC & 0xffff)
    for i in range(0, 28, 4):
        p.check_mem(f"env32.{i:x}", ENV + i, int.from_bytes(env[i:i + 4], "little"))
    for i in range(0, 12, 4):
        p.check_mem(f"env16.{i:x}", ENV + 0x40 + i, int.from_bytes(env16[i:i + 4], "little"))
    p.emit("fninit", f"fldenv [{ENV:#x}]", f"fnsave [{ENV + 0x80:#x}]", f"fnstenv [{ENV + 0x120:#x}]")
    for i in range(0, 28, 4):
        p.check_mem(f"env.again.{i:x}", ENV + 0x80 + i, int.from_bytes(env[i:i + 4], "little"))
    p.check_mem("save.st0.low", ENV + 0x80 + 28, 0)
    p.check_mem("save.st0.high", ENV + 0x80 + 32, 0xc90fdb00)
    for i, v in enumerate((0xffff037f, 0xffff0000, 0xffffffff, 0, 0, 0, 0xffff0000)):
        p.check_mem(f"save.clears.{i}", ENV + 0x120 + 4 * i, v)
    # FNSTENV masks every exception.
    start(0x340)
    p.emit(f"fnstenv [{ENV:#x}]", f"mov dword ptr [{CW:#x}], 0", f"fnstcw [{CW:#x}]")
    p.check_mem("stenv.mask", CW, 0x37f)
    # Instruction pointer: FNOP sets it (241430-004, FNOP), FNSTSW AX, FLDCW and
    # FNCLEX do not (checked on an Intel processor). FXCH in the V pipe does.
    start(0x37f, "fld1", "fldz")
    for name, code in (("fnop", "fnop"), ("fxch", "fxch st(1)"), ("fadd", "fadd st(0), st(1)")):
        at = p.here
        p.emit(code, "fnstsw ax", f"fldcw [{CW:#x}]", "fnclex", f"fnstenv [{ENV:#x}]")
        p.check_mem(f"fip.{name}", ENV + 12, at)
    p.emit("fadd st(0), st(1)")
    at = p.here
    p.emit("fxch st(1)", f"fnstenv [{ENV:#x}]")
    p.check_mem("fip.pair", ENV + 12, at)
    # An unmasked error of a pipelined instruction is reported by the next one
    # that waits, whatever integer instructions run between.
    start(0x377, *huge, *["fmul st(0), st(0)"] * 6)
    at = p.here
    p.emit("fmul st(0), st(0)", "mov eax, 5", "add eax, 6", "mov ecx, eax")
    p.fault("late.mf", "fld1", 16)
    p.emit(f"fnstenv [{ENV:#x}]", "fnclex")
    p.check("late.integer", "ecx", 11)
    p.check_mem("late.fip", ENV + 12, at)
    return p.build()


def fpuirq():
    """INTR at random clocks during x87 loads, stores and environment transfers.

    Each value must survive the round trips, and the stack must end empty: an
    ESC instruction that is abandoned after it changed the x87 state, or run
    twice, breaks one of them. The handler saves, uses and restores the x87.
    """
    D = SCRATCH + 0x200
    SRC, DST, ENV, SAVE, COUNT, SUM = D, D + 0x20, D + 0x40, D + 0x100, D + 0x200, D + 0x204
    p = System()
    p.own.emit(f"inc dword ptr ss:[{COUNT:#x}]", f"fnsave [{SAVE:#x}]", "fldpi", f"fstp tbyte ptr [{SAVE + 0x80:#x}]",
               f"frstor [{SAVE:#x}]", "iretd")
    p.idt[0x41] = gate(CODE0, OWN, 0x8e)
    p.emit("mov eax, 0x31", "mov cr0, eax", "fninit", f"mov dword ptr [{COUNT:#x}], 0", f"mov dword ptr [{SUM:#x}], 0",
           "mov ebx, 25", *out(0xf4, 250), "sti")
    loop = p.here
    p.emit(f"mov [{SRC:#x}], ebx", f"fild dword ptr [{SRC:#x}]", "fld1", "fdivp",
           f"fstp qword ptr [{DST:#x}]", f"fld qword ptr [{DST:#x}]",
           f"fstp tbyte ptr [{DST:#x}]", f"fld tbyte ptr [{DST:#x}]",
           f"fst dword ptr [{DST:#x}]", f"fadd dword ptr [{DST:#x}]",
           f"fbstp [{DST:#x}]", f"fbld [{DST:#x}]",
           f"fnstenv [{ENV:#x}]", f"fldenv [{ENV:#x}]", f"fnsave [{ENV:#x}]", f"frstor [{ENV:#x}]",
           f"fistp dword ptr [{DST:#x}]", f"mov eax, [{DST:#x}]", f"add [{SUM:#x}], eax", "dec ebx")
    p.emit(b"\x0f\x85" + pack("<i", loop - (p.here + 6)))
    p.emit("cli", *out(0xf4, 0), "fnstsw ax", "and eax, 0x38ff")
    p.check("status", "eax", 0)
    p.emit(f"fnstenv [{ENV:#x}]")
    p.check_mem("tags", ENV + 8, 0xffffffff)
    p.check_mem("sum", SUM, 2 * sum(range(1, 26)))
    p.emit("xor eax, eax", f"cmp dword ptr [{COUNT:#x}], 100", "setae al")
    p.check("interrupts", "eax", 1)
    return p.build()


def fpclk():
    """Clocks of x87 sequences in hot code against Intel's timing.

    Each sequence runs four times between two RDTSC and the last run counts,
    less the same with no sequence. FDIV, FSQRT and arithmetic leave E after one
    clock, so a following instruction that needs the result shows the latency.
    Expected values: Intel 241430-004 appendix F, and the stage diagrams and
    rules of 241428-003 sec. 3.6.
    """
    D, BASE, CW = SCRATCH + 0x200, SCRATCH + 0x300, SCRATCH + 0x310
    M = f"qword ptr [{D:#x}]"
    M4 = f"dword ptr [{D + 0x40:#x}]"
    p = System()
    p.emit("mov eax, 0x31", "mov cr0, eax", "xor ebp, ebp")
    for i in range(4):
        p.emit(f"mov dword ptr [{D + 8 * i:#x}], 0", f"mov dword ptr [{D + 8 * i + 4:#x}], {0x3ff80000 + (i << 16):#x}")
    p.emit(f"mov dword ptr [{D + 0x40:#x}], 0x3fc00000", f"mov dword ptr [{D + 0x44:#x}], 7")

    def measure(name, clocks, *lines, cw=0x37f):
        p.emit(f"mov dword ptr [{CW:#x}], {cw:#x}", "mov edi, 4")
        p.emit(b"\x90" * (-p.here % 32))
        top = p.here
        # Seven registers, so that a sequence may push one.
        p.emit("fninit", f"fldcw word ptr [{CW:#x}]", *[f"fld qword ptr [{D + 8 * (i % 4):#x}]" for i in range(7)], "fnop",
               f"mov eax, [{D:#x}]", f"mov edx, [{D + 0x40:#x}]", f"mov [{D + 0x60:#x}], eax", "mov ebx, eax")
        p.emit(b"\x90" * (-p.here % 32), "rdtsc", "mov esi, eax", *lines, "rdtsc", "sub eax, esi", "dec edi")
        p.emit(b"\x0f\x85" + pack("<i", top - (p.here + 6)))
        if name is None:
            p.emit(f"mov dword ptr [{BASE:#x}], eax")
        else:
            p.emit(f"sub eax, dword ptr [{BASE:#x}]")
            p.check(name, "eax", clocks)

    measure(None, 0)
    add = [f"fadd st({i}), st(0)" for i in range(1, 7)]
    mul = [f"fmul st({i}), st(0)" for i in range(1, 7)]
    measure("fadd.throughput", 6, *add)
    measure("fmul.throughput", 11, *mul)                              # 2 clocks after an FMUL
    measure("fadd.fmul", 6, *(x for t in zip(add[::2], mul[1::2]) for x in t))
    measure("fadd.latency", 10, *["fadd st(0), st(1)"] * 4)
    measure("fmul.latency", 10, *["fmul st(0), st(1)"] * 4)
    measure("fadd.m64", 4, f"fadd {M}", "fadd st(1), st(0)")
    measure("fadd.m32", 4, f"fadd {M4}", "fadd st(1), st(0)")
    # FXCH takes no clock behind the set F, else one
    measure("fxch.paired", 3, "fadd st(0), st(1)", "fxch st(2)", "fadd st(0), st(1)", "fxch st(3)", "fmul st(0), st(1)", "fxch st(4)")
    measure("fxch.chain", 5, *(x for i in (2, 3, 4, 5, 6) for x in ("fadd st(0), st(1)", f"fxch st({i})")))
    measure("fxch.alone", 4, *["fxch st(1)"] * 4)
    measure("fxch.integer", 3, "fadd st(0), st(1)", "fxch st(2)", "mov ecx, 1")
    measure("fld.throughput", 4, "fstp st(0)", "fstp st(0)", f"fld {M}", f"fld {M4}")
    measure("fld.use", 3, "fstp st(0)", f"fld {M}", "fadd st(1), st(0)")
    measure("fld.st", 3, "fstp st(0)", "fld st(3)", "fadd st(1), st(0)")
    measure("fld1", 3, "fstp st(0)", "fld1")
    measure("fldz", 3, "fstp st(0)", "fldz")
    measure("fchs.fabs", 3, "fchs", "fabs", "fchs")
    measure("fild", 5, "fstp st(0)", f"fild dword ptr [{D + 0x44:#x}]", "fadd st(1), st(0)")
    # Stores take two clocks and read the register file after it was written.
    measure("fst.m64", 4, f"fst {M}", f"fst {M}")
    measure("fst.m32", 4, f"fst {M4}", f"fst {M4}")
    measure("fld.fst", 5, "fstp st(0)", f"fld {M}", f"fst {M}")
    measure("fadd.fst", 6, "fadd st(0), st(1)", f"fst {M}")
    # Four stall clocks between the compare and FNSTSW, which takes two.
    measure("fcom.fnstsw", 7, "fcom st(1)", "fnstsw ax")
    measure("ftst", 2, "ftst", "fucom st(1)")
    for name, cw, clocks in (("24", 0x07f, 19), ("53", 0x27f, 33), ("64", 0x37f, 39)):
        measure("fdiv" + name, clocks + 1, "fdiv st(0), st(1)", "fadd st(1), st(0)", cw=cw)
    measure("fdiv.m64", 40, f"fdiv {M}", "fadd st(1), st(0)")
    measure("fsqrt", 71, "fsqrt", "fadd st(1), st(0)")
    # Integer instructions run while the divider works.
    measure("fdiv.integer", 40, "fdiv st(0), st(1)", *["add ecx, edx", "add ebx, ecx"] * 15, "fadd st(1), st(0)")
    measure("fdiv.free", 21, "fdiv st(0), st(1)", *["add ecx, edx"] * 20)
    # With PM unmasked an instruction is unsafe and holds the next until ER (sec. 3.6.3).
    measure("unsafe", 6, "fsub st(0), st(1)", "fsub st(2), st(0)", cw=0x35f)
    measure("unsafe.integer", 4, "fsub st(0), st(1)", "add ecx, edx", "add ebx, ecx", "add ecx, ebx", cw=0x35f)
    return p.build()


def cache():
    """WBINVD, INVD, special cycles, CR0.CD/NW, PWT and PCD (241428-003 sec. 3.5, 3.6 and 6.3.8)."""
    X, PD = SCRATCH + 0x400, 0x40000
    p = System()
    p.idt[2] = gate(CODE0, p.own.here, 0x8e)
    p.own.emit("iretd")

    def count(select):
        return (*out(0xd8, select), "in eax, 0xf0")

    def cached(value):
        """Leave the line of X exclusive, with memory equal to value."""
        p.emit(f"mov dword ptr [{X:#x}], {value:#x}", "wbinvd", f"mov eax, [{X:#x}]")
    p.emit("wbinvd", *count(5), "mov esi, eax")
    for i in range(5):
        p.emit(f"mov eax, [{X + 32 * i:#x}]", f"mov dword ptr [{X + 32 * i:#x}], {0x700 + i:#x}")
    p.emit(*count(5), "sub eax, esi")
    p.check("wb.none", "eax", 0)                             # write-back: nothing on the bus yet
    p.emit("wbinvd", *count(5), "sub eax, esi")
    p.check("wb.lines", "eax", 5)
    p.emit(*count(4), "and eax, 0xffff")
    p.check("wbinvd.cycles", "eax", 0x0802)                  # write-back, then flush
    for i in range(5):
        p.check_mem(f"wb.{i}", X + 32 * i, 0x700 + i)
    p.emit("cli", *out(0xe4, 60), "hlt", *count(4), "and eax, 0xffff")
    p.check("hlt.cycle", "eax", 0x0204)
    # INVD drops modified lines.
    cached(1)
    p.emit(f"mov dword ptr [{X:#x}], 2", "invd", f"mov eax, [{X:#x}]")
    p.check("invd.lost", "eax", 1)
    p.emit(*count(4), "and eax, 0xffffff")
    p.check("invd.cycles", "eax", 0x080202)
    # CD = 1: hits still use the cache, misses do not fill it.
    for name, bits in (("cd", 0x40000011), ("cdnw", 0x60000011)):
        cached(3)
        p.emit(f"mov eax, {bits:#x}", "mov cr0, eax", f"mov dword ptr [{X:#x}], 4", f"mov ebx, [{X:#x}]")
        p.emit(*count(6), "mov esi, eax", f"mov eax, [{X + 0x400:#x}]", f"mov eax, [{X + 0x404:#x}]", *count(6), "sub eax, esi")
        p.check(name + ".fills", "eax", 0)
        p.check(name + ".hit", "ebx", 4)
        p.emit("invd", f"mov ebx, [{X:#x}]", "mov eax, 0x11", "mov cr0, eax")
        p.check(name + ".memory", "ebx", 3)
    # A 4 MB page with PWT: the line stays shared and every store goes to memory.
    p.emit(f"mov dword ptr [{PD:#x}], 0x8b", "wbinvd", "mov eax, 0x10", "mov cr4, eax", f"mov eax, {PD:#x}", "mov cr3, eax")
    cached(5)
    p.emit("mov eax, 0x80000011", "mov cr0, eax", f"mov eax, [{X + 0x800:#x}]", f"mov dword ptr [{X + 0x800:#x}], 6",
           f"mov dword ptr [{X:#x}], 7", f"mov ecx, [{X + 0x800:#x}]", "invd", f"mov ebx, [{X + 0x800:#x}]", f"mov edx, [{X:#x}]")
    p.check("pwt.hit", "ecx", 6)
    p.check("pwt.memory", "ebx", 6)
    p.check("pwt.exclusive", "edx", 7)
    # PCD: no line fills.
    p.emit("mov eax, 0x11", "mov cr0, eax", f"mov dword ptr [{PD:#x}], 0x93", "wbinvd", f"mov eax, {PD:#x}", "mov cr3, eax",
           "mov eax, 0x80000011", "mov cr0, eax", "wbinvd", f"mov eax, [{X:#x}]", b"\x90" * 64)     # translation loaded
    p.emit(*count(6), "mov esi, eax", f"mov eax, [{X:#x}]", f"mov eax, [{X:#x}]", *count(6), "sub eax, esi")
    p.check("pcd.fills", "eax", 0)
    p.emit("mov eax, 0x11", "mov cr0, eax", "xor eax, eax", "mov cr4, eax")
    return p.build()


def tlb():
    """TLB size, ways, pseudo LRU and page sizes (241428-003 sec. 3.7.2), counted by events 02h and 0Dh."""
    PD, PT0, PTD, PTC, DATA, RET = 0x40000, 0x41000, 0x42000, 0x43000, 0x50000, 0x51000
    D, B, C = 0x400000, 0x800000, 0x3000000          # 4 KB data, 4 MB and code pages
    p = System()
    p.emit("mov edi, 0x41000", "mov eax, 3", b"\xb9" + pack("<I", 1024))
    p.emit("stosd", "add eax, 0x1000", b"\xe2\xf8")                      # LOOP to STOSD
    for value in (DATA + 3, RET + 3):
        p.emit(f"mov eax, {value:#x}", "mov ecx, 1024", b"\xf3\xab")
    p.emit(f"mov byte ptr [{RET:#x}], 0xc3", f"mov dword ptr [{DATA:#x}], 0x1234")
    for i, value in {0: PT0 + 3, D >> 22: PTD + 3, C >> 22: PTC + 3, **{(B >> 22) + i: 0x83 for i in range(8)}}.items():
        p.emit(f"mov dword ptr [{PD + 4 * i:#x}], {value:#x}")
    p.emit("mov eax, 0x10", "mov cr4, eax", f"mov eax, {PD:#x}", "mov cr3, eax", "mov eax, 0x80000011", "mov cr0, eax")

    def count(name, want, body, event=2):
        p.emit("mov ecx, 0x11", f"mov eax, {0x40 | event:#x}", "xor edx, edx", "wrmsr", "inc ecx", "xor eax, eax", "wrmsr")
        p.emit(*body, "mov ecx, 0x12", "rdmsr")
        p.check(name, "eax", want)

    def load(*pages):
        return [f"mov eax, [{a:#x}]" for a in pages]

    def call(*pages):
        return [line for a in pages for line in (f"mov eax, {a:#x}", "call eax")]
    small = [D + 0x1000 * (s + 16 * w) for w in range(4) for s in range(2, 14)]      # sets 2 to 13
    p.emit(*load(*small))
    count("data.48", 0, load(*small))
    five = [D + 0x1000 * (8 + 16 * w) for w in range(5)]
    count("data.fifth", 1, load(five[4]))
    count("data.kept", 0, load(*five[1:]))
    count("data.victim", 1, load(five[0]))
    # Ways 0 and 1 used last: the victim is the older one of ways 2 and 3.
    nine = [D + 0x1000 * (9 + 16 * w) for w in range(5)]
    p.emit("mov eax, cr3", "mov cr3, eax", *load(*nine[:4], *nine[:2]))
    count("plru.fill", 1, load(nine[4]))
    count("plru.kept", 0, load(nine[0], nine[1], nine[3]))
    count("plru.victim", 1, load(nine[2]))
    p.emit("mov eax, cr3", "mov cr3, eax", *load(*small))
    big = [B + (i << 22) + DATA for i in range(8)]
    count("big.fill", 8, load(*big))
    count("big.hit", 0, load(*(a + 0x1000 for a in big)))
    count("big.apart", 0, load(*(a for a in small if a not in five)))
    p.emit(f"invlpg [{big[3] + 0x5000:#x}]")
    count("big.invlpg", 1, load(*big))
    p.emit(f"invlpg [{small[0]:#x}]")
    count("data.invlpg", 1, load(*small[:12]))
    code = [C + 0x1000 * (4 + 8 * w) for w in range(5)]
    p.emit(*call(*code[:4]))
    p.emit(*load(*small))
    count("code.apart", 0, call(*code[:4]), 13)
    count("code.fifth", 1, call(code[4]), 13)
    count("code.kept", 0, call(*code[1:]), 13)
    # The code TLB holds 4 KB parts of a 4 MB page; INVLPG drops all of them.
    p.emit(f"mov byte ptr [{RET + 0x2000:#x}], 0xc3")
    parts = [B + RET, B + RET + 0x2000]
    count("part.fill", 2, call(*parts), 13)
    count("part.hit", 0, call(*parts), 13)
    p.emit(f"invlpg [{B:#x}]")
    count("part.invlpg", 2, call(*parts), 13)
    # A page that grows from 4 KB to 4 MB without a flush: the store walks for
    # the D bit and must use the new translation.
    X = D + 0x3f000
    p.emit("mov eax, cr3", "mov cr3, eax", f"mov eax, [{X:#x}]")
    p.check("grow.old", "eax", 0x1234)
    p.emit(f"mov dword ptr [{PD + 4 * (D >> 22):#x}], 0x83", f"mov dword ptr [{X:#x}], 0x5678", f"mov ebx, [{X:#x}]")
    p.check("grow.new", "ebx", 0x5678)
    p.emit("mov eax, 0x11", "mov cr0, eax", "xor eax, eax", "mov cr4, eax")
    p.check_mem("grow.memory", X - D, 0x5678)
    p.check_mem("grow.untouched", DATA, 0x1234)
    return p.build()


def main(kind, where):
    where = Path(where)
    where.mkdir(parents=True, exist_ok=True)
    rom, expected = {"events": events, "debug": debug, "vm": vm, "fpu": fpu, "fpuirq": fpuirq, "fpclk": fpclk, "cache": cache, "tlb": tlb, "apic": apic}[kind]()
    (where / "disk.hex").write_text("".join(f"{b:02x}\n" for b in rom))
    (where / "expected.txt").write_text("".join(f"{a:x} {v & 0xffffffff:08x} {n.replace(' ', '_')}\n" for a, v, n in expected))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else f"work/jobs/{sys.argv[1]}-0")
