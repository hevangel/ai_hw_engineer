"""Directed architecture program for p5_core, checked by tb_arch.sv.

The replay oracle (Unicorn 2.1.4, QEMU 5.0) is silent or wrong on some P5
behavior: it cannot report #UD, checks no segment limits, uses 4-byte steps
for the selectors of a 16-bit TSS and saves the outgoing task in the
incoming TSS's format. The expected values here come from Intel 241430-004
instead: ch. 11-14 (protection, tasks, interrupts) and ch. 25 (instruction
pseudo-code). Each check stores one dword in RESULTS.

    python3 tb/test_core_arch.py OUTPUT_DIR
"""
import sys
from pathlib import Path
from struct import pack

from keystone import Ks, KS_ARCH_X86, KS_MODE_16, KS_MODE_32

KS = {16: Ks(KS_ARCH_X86, KS_MODE_16), 32: Ks(KS_ARCH_X86, KS_MODE_32)}
ROM = 0xf0000
GDT, IDT, STUBS = 0x1000, 0x2000, 0x3000        # built in RAM from ROM images
RESULTS = 0x30000
DATA = 0x20000
STACK = 0x2f000
VEC, ERR, EIP, RESUME, EBXV, ECXV = (0x31000 + 4 * i for i in range(6))
TSS_A, TSS_B = 0x32000, 0x32100
PD, PT = 0x40000, 0x41000
PAGE_CODE = 0x50000


def asm(text, address, mode=32):
    encoding, _ = KS[mode].asm(text, address)
    return bytes(encoding)


def descriptor(base, limit, access, flags=0):
    return pack("<HHBBBB", limit & 0xffff, base & 0xffff, (base >> 16) & 0xff, access,
                flags | ((limit >> 16) & 0xf), base >> 24)


def gate(selector, offset, access):
    return pack("<HHBBH", offset & 0xffff, selector, 0, access, offset >> 16)


CODE0, DATA0, STK16, SMALL, TA, TB, CODE16 = (8 * i for i in range(1, 8))
GDT_IMAGE = b"".join((
    bytes(8),
    descriptor(0, 0xfffff, 0x9b, 0xc0),          # 08 flat code
    descriptor(0, 0xfffff, 0x93, 0xc0),          # 10 flat data
    descriptor(0, 0xffff, 0x93, 0x00),           # 18 16-bit stack
    descriptor(0xf0000, 0x8fff, 0x9b, 0x40),     # 20 code with a small limit
    descriptor(TSS_A, 0x2b, 0x81),               # 28 16-bit TSS A
    descriptor(TSS_B, 0x2b, 0x81),               # 30 16-bit TSS B
    descriptor(0, 0xffff, 0x9b, 0x00),           # 38 16-bit code
))


class Program:
    def __init__(self, base, mode=32):
        self.base, self.mode, self.code = base, mode, bytearray()
        self.expected = []

    @property
    def here(self):
        return self.base + len(self.code)

    def emit(self, *lines):
        for text in lines:
            self.code += text if isinstance(text, bytes) else asm(text, self.here, self.mode)

    def slot(self, name, value):
        address = RESULTS + 4 * len(self.expected)
        self.expected.append((address, value & 0xffffffff, name))
        return address

    def check(self, name, register, value):
        """Record a 32-bit register."""
        self.emit(f"mov dword ptr [{self.slot(name, value):#x}], {register}")

    def check_mem(self, name, address, value):
        self.emit(f"mov eax, dword ptr [{address:#x}]")
        self.check(name, "eax", value)

    def fault(self, name, body, vector, error=0, at=None):
        """`body` (bytes or text) must raise `vector`; execution resumes after it."""
        self.emit(f"mov dword ptr [{VEC:#x}], 0xffffffff")
        size = len(body if isinstance(body, bytes) else asm(body, self.here + 10))
        self.emit(f"mov dword ptr [{RESUME:#x}], {self.here + 10 + size:#x}")
        start = self.here
        self.emit(body)
        assert self.here == start + size
        self.check_mem(name + ".vector", VEC, vector)
        self.check_mem(name + ".error", ERR, error)
        self.check_mem(name + ".eip", EIP, start if at is None else at)


def build():
    rom = bytearray(65536)

    def place(address, data):
        rom[address - ROM:address - ROM + len(data)] = data

    # Real mode: relocate the IVT with LIDT and take INT 21h through it.
    r = Program(ROM + 0x100, 16)
    r.emit("xor ax, ax", "mov ds, ax", "mov ss, ax", "mov sp, 0x7000",
           "mov word ptr [0x684], 0x90", "mov word ptr [0x686], 0xf000",     # 600h + 21h*4
           "lidt cs:[0x70]", "int 0x21", "mov word ptr [0x500], bx",
           "lgdt cs:[0x78]")
    # Copy the GDT, IDT and stubs from ROM to RAM.
    r.emit("mov ax, 0xf000", "mov ds, ax", "xor ax, ax", "mov es, ax", "cld")
    for source, target, size in ((0xa000, GDT, 0x100), (0xb000, IDT, 0x800), (0xc000, STUBS, 0x1000)):
        r.emit(f"mov si, {source:#x}", f"mov di, {target:#x}", f"mov cx, {size:#x}", b"\xf3\xa4")
    r.emit("mov eax, cr0", "or al, 1", "mov cr0, eax")
    r.emit(bytes.fromhex("66 ea") + pack("<IH", ROM + 0x400, CODE0))
    assert len(r.code) < 0x300
    place(ROM + 0x100, r.code)
    place(ROM + 0x90, asm("mov bx, 0x1234; iret", 0x90, 16))
    place(ROM + 0x70, pack("<HI", 0x3ff, 0x600))
    place(ROM + 0x78, pack("<HI", len(GDT_IMAGE) - 1, GDT))
    place(ROM + 0x80, pack("<HI", 0x40 * 8 - 1, IDT))
    place(ROM + 0xfff0, bytes.fromhex("ea 00 01 00 f0"))
    place(ROM + 0xa000, GDT_IMAGE)

    # Exception stubs: record vector, error code and EIP, resume at RESUME.
    stubs = Program(STUBS)
    idt = bytearray(0x800)
    entries = []
    common_jumps = []
    for v in range(0x20):
        entries.append(stubs.here)
        if v not in (8, 10, 11, 12, 13, 14, 17):
            stubs.emit(b"\x6a\x00")
        stubs.emit(bytes((0x6a, v)))
        common_jumps.append(len(stubs.code) + 1)
        stubs.emit(b"\xe9\0\0\0\0")
    common = stubs.here
    stubs.emit("push eax")
    for i, where in enumerate((VEC, ERR, EIP)):
        stubs.emit(f"mov eax, dword ptr ss:[esp + {4 + 4 * i}]", f"mov dword ptr ss:[{where:#x}], eax")
    stubs.emit(f"mov eax, dword ptr ss:[{RESUME:#x}]", "mov dword ptr ss:[esp + 12], eax", "pop eax", "add esp, 8",
               "iretd")
    for position in common_jumps:
        stubs.code[position:position + 4] = pack("<i", common - (STUBS + position + 4))
    for v, target in enumerate(entries):
        idt[v * 8:v * 8 + 8] = gate(CODE0, target, 0x8e)
    irq = stubs.here                                 # external interrupts, vector 30h
    stubs.emit(f"mov dword ptr [{EBXV:#x}], ebx", f"mov dword ptr [{ECXV:#x}], ecx", "push eax",
               "mov eax, dword ptr [esp + 4]", f"mov dword ptr [{EIP:#x}], eax", "pop eax", "iretd")
    idt[0x30 * 8:0x30 * 8 + 8] = gate(CODE0, irq, 0x8e)
    assert len(stubs.code) < 0x1000
    place(ROM + 0xb000, idt)
    place(ROM + 0xc000, stubs.code)

    p = Program(ROM + 0x400)
    p.emit(f"mov ax, {DATA0:#x}", "mov ds, ax", "mov es, ax", "mov ss, ax", f"mov esp, {STACK:#x}",
           f"lidt [{ROM + 0x80:#x}]")
    p.emit("movzx eax, word ptr [0x500]")
    p.check("real-mode IVT follows IDTR", "eax", 0x1234)

    # BT family: a register bit index is a signed offset from the operand.
    p.emit("mov eax, -1", f"bts dword ptr [{DATA + 0x40:#x}], eax")
    p.check_mem("BTS m32, -1", DATA + 0x3c, 0x80000000)
    p.emit("mov eax, -33", f"btc dword ptr [{DATA + 0x80:#x}], eax")
    p.check_mem("BTC m32, -33", DATA + 0x78, 0x80000000)
    p.emit("mov eax, -17", f"bts word ptr [{DATA + 0xc0:#x}], ax")
    p.check_mem("BTS m16, -17", DATA + 0xbc, 0x00008000)
    p.emit("mov eax, 100", f"bts dword ptr [{DATA + 0x100:#x}], eax")
    p.check_mem("BTS m32, 100", DATA + 0x10c, 0x10)

    # Decimal adjust: carries and borrows out of AL.
    def bcd(name, ax, flags, op, result, flag_mask, flag_value):
        p.emit(f"mov eax, {(flags | 2) << 8:#x}", "sahf", f"mov eax, {ax:#x}", bytes((op,)))
        p.emit("mov ebx, eax", "lahf", "movzx ecx, ah", f"and ecx, {flag_mask:#x}")
        p.check(name, "ebx", result)
        p.check(name + " flags", "ecx", flag_value)
    bcd("DAS borrow", 0x03, 0x10, 0x2f, 0xfd, 0x11, 0x11)
    bcd("DAA", 0xfa, 0x00, 0x27, 0x60, 0x11, 0x11)
    bcd("AAA carry", 0x1fa, 0x00, 0x37, 0x300, 0x11, 0x11)
    bcd("AAS borrow", 0x502, 0x10, 0x3f, 0x30c, 0x11, 0x11)

    # LAR and LSL: RPL 3 may not see a DPL 0 data segment; RPL 0 may.
    p.emit(f"mov eax, {DATA0:#x}", "mov ebx, 0", "lsl ebx, eax", "sete cl", "movzx ecx, cl")
    p.check("LSL limit", "ebx", 0xffffffff)
    p.check("LSL ZF", "ecx", 1)
    p.emit(f"mov eax, {DATA0 | 3:#x}", "lar ebx, eax", "sete cl", "movzx ecx, cl")
    p.check("LAR privilege", "ecx", 0)

    # POP SS adjusts ESP with the stack size in effect before the load.
    p.emit("mov edx, esp", "mov dword ptr [0x2fffc], 0x18", "mov esp, 0x2fffc", b"\x17", "mov ebx, esp")
    p.emit(f"mov ax, {DATA0:#x}", "mov ss, ax", "mov esp, edx")
    p.check("POP SS stack size", "ebx", 0x30000)

    # Undefined encodings and misplaced LOCK.
    p.fault("LOCK MOV", b"\xf0\x89\x05" + pack("<I", DATA), 6)
    p.fault("LOCK ADD reg", b"\xf0\x01\xc8", 6)
    p.fault("LOCK BT", b"\xf0\x0f\xa3\x05" + pack("<I", DATA), 6)
    p.fault("LOCK CMP", b"\xf0\x39\x05" + pack("<I", DATA), 6)
    p.fault("FF /7", b"\xff\xf8", 6)
    p.fault("LEA reg", b"\x8d\xc0", 6)
    p.fault("0F FF", b"\x0f\xff", 6)
    p.fault("MOV CR1", b"\x0f\x20\xc8", 6)
    p.fault("FCMOVB", b"\xda\xc1", 6)
    p.emit("mov ebx, 5", b"\xf3\x43")                 # REP INC: the prefix is ignored
    p.check("REP on INC", "ebx", 6)

    # Control register checks.
    p.emit("mov eax, 0x80000010")
    p.fault("CR0.PG without PE", "mov cr0, eax", 13)
    p.emit("mov eax, 0x20000011")
    p.fault("CR0.NW without CD", "mov cr0, eax", 13)
    p.emit("mov eax, 0x20")
    p.fault("CR4 reserved bit", "mov cr4, eax", 13)
    p.emit("mov eax, 7", "cpuid", "and eax, 0xf00")
    p.check("CPUID past the maximum leaf", "eax", 0x500)

    # A near jump past the CS limit faults at the jump.
    small = ROM + 0x7f00
    p.emit(f"mov dword ptr [{VEC:#x}], 0")
    back = p.here + 10 + 7
    p.emit(f"mov dword ptr [{RESUME:#x}], {ROM + 0x7f10 - ROM:#x}")
    p.emit(b"\xea" + pack("<IH", small - ROM, SMALL))
    assert p.here == back
    place(small, b"\xe9" + pack("<i", 0x9000 - (0x7f00 + 5)))
    place(small + 0x10, b"\xea" + pack("<IH", back, CODE0))
    p.check_mem("JMP past limit.vector", VEC, 13)
    p.check_mem("JMP past limit.eip", EIP, 0x7f00)

    # STI and MOV SS delay an external interrupt by one instruction.
    p.emit("xor ebx, ebx", "mov al, 0x30", "out 0xe0, al", "sti", "inc ebx", "inc ebx", "inc ebx", "cli")
    p.check_mem("STI shadow", EBXV, 1)
    # A REP string is interruptible and returns to its prefix.
    p.emit(f"mov esi, {DATA + 0x1000:#x}", f"mov edi, {DATA + 0x2000:#x}", "mov ecx, 0x200", "mov ebx, esi",
           f"mov byte ptr [{DATA + 0x11ff:#x}], 0x5a", "mov al, 0x30", "sti", "out 0xe2, al")
    rep = p.here
    p.emit(b"\xf3\xa4", "cli")
    p.check_mem("REP interrupted at", EIP, rep)
    p.emit(f"mov eax, dword ptr [{ECXV:#x}]", "test eax, eax", "setne al", "movzx eax, al")
    p.check("REP interrupted with ECX left", "eax", 1)
    p.check("REP finished", "ecx", 0)
    p.emit(f"movzx eax, byte ptr [{DATA + 0x21ff:#x}]")
    p.check("REP last byte", "eax", 0x5a)

    # External interrupt through a vector past the IDT limit: #GP with EXT set.
    p.emit(f"mov dword ptr [{VEC:#x}], 0", "mov al, 0x50", "out 0xe0, al", "sti")
    p.emit(f"mov dword ptr [{RESUME:#x}], {p.here + 11:#x}", b"\x90" * 8, "cli")
    p.check_mem("EXT.vector", VEC, 13)
    p.check_mem("EXT.error", ERR, 0x50 * 8 + 3)

    # 16-bit TSS (figure 13-6): selectors at 22h, 24h, 26h, 28h, LDT at 2Ah.
    entry16, stack_b = 0x8000, 0x6800
    t = Program(entry16, 16)
    t.emit("mov word ptr [0x510], cs", "mov word ptr [0x512], ss", "mov word ptr [0x514], es",
           "mov word ptr [0x516], sp", b"\xea" + pack("<HH", 0, TA))
    for i, byte in enumerate(t.code):
        p.emit(f"mov byte ptr [{entry16 + i:#x}], {byte:#x}")
    tss_b = {0x0e: entry16, 0x10: 2, 0x1a: stack_b, 0x22: STK16, 0x24: CODE16, 0x26: STK16, 0x28: STK16, 0x2a: 0}
    for offset, value in tss_b.items():
        p.emit(f"mov word ptr [{TSS_B + offset:#x}], {value:#x}")
    p.emit(f"mov eax, {TA:#x}", "ltr ax", f"mov ax, {STK16:#x}", "mov es, ax", "mov edx, esp", "mov eax, 0x7004",
           "mov esp, eax")
    # Leave from 16-bit code so that TSS A's IP fits in 16 bits.
    leave = 0x8100
    lv = Program(leave, 16)
    lv.emit(b"\xea" + pack("<HH", 0, TB))
    resume_ip = lv.here
    lv.emit(b"\x66\xea" + pack("<IH", 0, CODE0))
    slot = len(p.code)
    image = lv.code
    # reserve room for the byte stores, then patch the return address
    size = sum(len(asm(f"mov byte ptr [{leave + i:#x}], {0x11:#x}", 0)) for i in range(len(image)))
    after = p.base + slot + size + 7
    image[-6:-2] = pack("<I", after)
    for i, byte in enumerate(image):
        p.emit(f"mov byte ptr [{leave + i:#x}], {byte:#x}")
    p.emit(b"\xea" + pack("<IH", leave, CODE16))
    assert p.here == after
    p.emit(f"mov bx, {DATA0:#x}", "mov ds, bx", "mov ss, bx", f"mov esp, {STACK:#x}")
    p.check_mem("TSS16 loaded CS, SS", 0x510, STK16 << 16 | CODE16)
    p.check_mem("TSS16 loaded ES, SP", 0x514, stack_b << 16 | STK16)
    p.check_mem("TSS16 saved SP, BP..", TSS_A + 0x1a, 0x7004 | 0)
    p.check_mem("TSS16 saved ES, CS", TSS_A + 0x22, CODE16 << 16 | STK16)
    p.check_mem("TSS16 saved SS, DS", TSS_A + 0x26, DATA0 << 16 | DATA0)
    p.emit("mov ax, es", "movzx eax, ax")
    p.check("TSS16 restored ES", "eax", STK16)
    p.emit(f"mov ax, {DATA0:#x}", "mov es, ax", f"movzx eax, word ptr [{TSS_A + 0x0e:#x}]")
    p.check("TSS16 saved IP", "eax", resume_ip)

    # The last instruction of a page maps the following page: the fault seen
    # by an early prefetch must not be delivered.
    p.emit(f"mov edi, {PT:#x}", "mov eax, 3", "mov ecx, 0x100", "cld", "xor edx, edx")
    loop = p.here
    p.emit("mov dword ptr [edi], eax", "add edi, 4", "add eax, 0x1000", "dec ecx")
    p.emit(b"\x75" + pack("<b", loop - (p.here + 2)))
    p.emit(f"mov dword ptr [{PD:#x}], {PT | 3:#x}", f"mov dword ptr [{PT + 0x51 * 4:#x}], 0")
    store = asm(f"mov dword ptr [{PT + 0x51 * 4:#x}], 0x51003", 0)
    where = PAGE_CODE + 0x1000 - len(store)
    for i, byte in enumerate(store):
        p.emit(f"mov byte ptr [{where + i:#x}], {byte:#x}")
    p.emit(f"mov byte ptr [{PAGE_CODE + 0x1000:#x}], 0x43", f"mov byte ptr [{PAGE_CODE + 0x1001:#x}], 0xc3")
    p.emit(f"mov dword ptr [{VEC:#x}], 0x77", "xor ebx, ebx", f"mov eax, {PD:#x}", "mov cr3, eax", "mov eax, cr0",
           "or eax, 0x80000000", "mov cr0, eax", b"\xe8" + b"\0\0\0\0")
    p.code[-4:] = pack("<i", where - p.here)
    p.check("page mapped by its predecessor", "ebx", 1)
    p.check_mem("no stale fetch fault", VEC, 0x77)
    p.emit("mov eax, cr0", "and eax, 0x7fffffff", "mov cr0, eax")

    p.emit("cli", "hlt")
    assert p.here < small, hex(p.here)
    place(p.base, p.code)
    return bytes(rom), p.expected


def main(out):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    rom, expected = build()
    (out / "disk.hex").write_text("".join(f"{b:02x}\n" for b in rom))
    (out / "expected.txt").write_text("".join(f"{a:x} {v:08x} {n.replace(' ', '_')}\n" for a, v, n in expected))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "work/jobs/arch-0")
