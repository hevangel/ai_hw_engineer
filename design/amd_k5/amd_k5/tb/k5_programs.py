"""Programs for the features only the K5 has (see test_system.py).

Expected values come from AMD 18524C (technical reference manual), 20007E
(software development guide), 20734J (CPUID) and 21326F (write allocate).
"""
from struct import pack

import test_core_system as common
from test_core_arch import Program, gate
from test_core_system import CODE0, CODE3, DATA0, DATA3, EIP, ERR, FRAME, KESP, ROM, SCRATCH, SMRAM, USTACK, V, VEC, load, out, store

PD, PT, PT2 = 0x40000, 0x41000, 0x42000
MODEL, STEPPING = 1, 4              # of the simulated part; test_system.py sets MODEL


def count(select):
    return (*out(0xd8, select), "in eax, 0xf0")


def rdmsr(n):
    return (f"mov ecx, {n:#x}", "rdmsr")


def wrmsr(n, value, high=0):
    return (f"mov ecx, {n:#x}", f"mov eax, {value:#x}", f"mov edx, {high:#x}", "wrmsr")


def program():
    p = common.System()
    p.shared = False                 # nothing in it needs adjusting to the K5
    return p


def loop(p, start, cond="jnz"):
    p.emit(f"{cond} {start:#x}")


def find(p, pointer, mask, value):
    """EDX and EDI: array pointer and way of the entry that matches."""
    p.emit("mov ecx, 0x82", f"mov edx, {pointer:#x}")
    top = p.here
    p.emit("rdmsr", "mov ebx, eax", f"and eax, {mask:#x}", f"cmp eax, {value:#x}", b"\x74\x0e", "add edx, 0x10000000", "cmp edx, 0x40000000")
    loop(p, top, "jb")
    p.emit("mov edi, edx", "and edi, 0x30000000")


def undefined(p, name, code):
    p.emit(f"mov dword ptr [{VEC:#x}], 0xffffffff", f"mov dword ptr [{common.RESUME:#x}], 0")
    hole = p.here - 4
    start = p.here
    p.emit(code, b"\x90")
    p.patch(hole, p.here)
    p.check_mem(name + ".vector", VEC, 6)
    p.check_mem(name + ".eip", EIP, start)


def user(p, name, lines, vector, error=0, v86=False, at=0):
    """Run lines at CPL 3 (or in virtual-8086 mode); they must fault at line `at`."""
    where = 0x5000

    def body():
        u = Program(where, 16 if v86 else 32)
        faulting = where
        for i, line in enumerate(lines):
            if i == at:
                faulting = u.here
            u.emit(line)
        src = p.here
        for i in range(0, len(u.code), 4):
            p.emit(f"mov dword ptr [{where + i:#x}], {int.from_bytes(u.code[i:i + 4].ljust(4, bytes(1)), 'little'):#x}")
        assert src
        p.emit(b"\xeb\x00")
        if v86:
            p.emit(*(f"push {0:#x}" for _ in range(4)), "push 0", "push 0x7000", "push 0x23002", "push 0", f"push {where:#x}", "iretd")
        else:
            p.emit(f"push {DATA3 | 3:#x}", f"push {USTACK:#x}", "push 0x3002", f"push {CODE3 | 3:#x}", f"push {where:#x}", "iretd")
        body.eip = faulting
    p.escape(body)
    p.raised(name, vector, error, body.eip)


def k5isa():
    p = program()
    sig = 0x500 | MODEL << 4 | STEPPING
    feat = 0x21bf if MODEL else 0x03bf                              # global pages: bit 13, bit 9 on Model 0
    ext = {
        0x80000000: (0x80000005, None, None, None), 0x80000001: (sig, None, None, feat),
        0x80000002: (0x2d444d41, 0x7428354b, 0x5020296d, 0x65636f72), 0x80000003: (0x726f7373, 0, 0, 0),
        0x80000004: (0, 0, 0, 0), 0x80000005: (None, 0x04800000, 0x08040120, 0x10040120),
    } if MODEL else {}
    # CPUID, 20734J table 11; reserved fields are not checked.
    for fn, want in {
        0: (1, 0x68747541, 0x444d4163, 0x69746e65), 1: (sig, None, None, feat),
        **ext,
    }.items():
        for reg, value in zip(("eax", "ebx", "ecx", "edx"), want):
            if value is not None:
                p.emit(f"mov eax, {fn:#x}", "mov ebx, 0x11", "mov ecx, 0x22", "mov edx, 0x33", "cpuid")
                p.check(f"cpuid.{fn:x}.{reg}", reg, value)
    p.emit("pushfd", "pop eax", "mov ebx, eax", "xor eax, 0x200000", "push eax", "popfd", "pushfd", "pop eax", "xor eax, ebx",
           "push ebx", "popfd")
    p.check("eflags.id", "eax", 0x200000)

    # CMPXCHG8B, 20007E p. 31: only ZF changes.
    X = SCRATCH
    def cx(lo, hi, code=b"\x0f\xc7\x0d" + pack("<I", X)):
        p.emit(f"mov dword ptr [{X:#x}], 0x11111111", f"mov dword ptr [{X + 4:#x}], 0x22222222", f"mov eax, {lo:#x}", f"mov edx, {hi:#x}",
               "mov ebx, 0x33333333", "mov ecx, 0x44444444", "mov esi, 0x8d5", "push esi", "popfd", code, "pushfd", "pop esi",
               "push 2", "popfd")
    for name, args, zf, mem, regs in (
            ("cx8.equal", (0x11111111, 0x22222222), 0x8d7, (0x33333333, 0x44444444), (0x11111111, 0x22222222)),
            ("cx8.low", (0x11111110, 0x22222222), 0x897, (0x11111111, 0x22222222), (0x11111111, 0x22222222)),
            ("cx8.high", (0x11111111, 0x22222223), 0x897, (0x11111111, 0x22222222), (0x11111111, 0x22222222)),
            ("cx8.lock", (0x11111111, 0x22222222, b"\xf0\x0f\xc7\x0d" + pack("<I", X)), 0x8d7, (0x33333333, 0x44444444), (0x11111111, 0x22222222))):
        cx(*args)
        p.check(name + ".flags", "esi", zf)
        p.emit("mov edi, edx")
        p.check(name + ".eax", "eax", regs[0])
        p.check(name + ".edx", "edi", regs[1])
        p.check_mem(name + ".m0", X, mem[0])
        p.check_mem(name + ".m1", X + 4, mem[1])

    # Opcodes the K5 does not have (or reserves for ever)
    for name, code in (("0fff", b"\x0f\xff\xc0"), ("cx8.reg", b"\x0f\xc7\xc8"), ("cx8.r0", b"\x0f\xc7\x05" + pack("<I", X)), ("cmov", b"\x0f\x44\xc1"),
                       ("rdpmc", b"\x0f\x33"), ("syscall", b"\x0f\x05"), ("sysenter", b"\x0f\x34"), ("emms", b"\x0f\x77"), ("paddb", b"\x0f\xfc\xc0"),
                       ("3dnow", b"\x0f\x0f\xc0\x9e"), ("femms", b"\x0f\x0e"), ("ud2", b"\x0f\x0b"), ("rsm", b"\x0f\xaa"), ("lock.nop", b"\xf0\x90")):
        undefined(p, "ud." + name, code)

    # MSRs, 20007E p. 25 to 28 and 34
    for n in (2, 0xe, 0x11, 0x12, 0x81, 0x84, 0x87, 0x1b, 0xc0000080, *(() if MODEL else (0x85, 0x86))):
        p.emit(f"mov ecx, {n:#x}", "xor eax, eax", "xor edx, edx")
        p.fault(f"rdmsr.{n:x}", "rdmsr", 13)
        p.fault(f"wrmsr.{n:x}", "wrmsr", 13)
    for n, value, back in ((0x83, 0x31, 0x31), (0x83, 0, 0), (0x85, 0x50100, 0x50100), (0x86, 0x00ff00f0, 0x00ff00f0), (0x0, 0x12345678, 0x12345678)):
        if not MODEL and n in (0x85, 0x86):
            continue                                                 # write allocate came with Model 1
        p.emit(*wrmsr(n, value), "mov edx, 0x77", "xor eax, eax", *rdmsr(n))
        p.check(f"msr.{n:x}.{value:x}", "eax", back)
        p.check(f"msr.{n:x}.{value:x}.high", "edx", 0)
    if MODEL:
        p.emit(*wrmsr(0x85, 0), *wrmsr(0x86, 0))
    # Time stamp counter: writable, counts through RDTSC, CR4.TSD
    p.emit(*wrmsr(0x10, 0xfffffff0, 0x55), b"\x90" * 40, "rdtsc")
    p.check("tsc.high", "edx", 0x56)
    p.emit(*wrmsr(0x10, 0, 0), "rdtsc", "mov esi, eax", *rdmsr(0x10), "cmp eax, esi", "seta cl", "movzx ecx, cl", "cmp eax, 400", "setb dl", "movzx edx, dl")
    p.check("tsc.counts", "ecx", 1)
    p.check("tsc.near", "edx", 1)
    p.emit("mov eax, 4", "mov cr4, eax", "rdtsc")                          # CPL 0 may always read it
    user(p, "tsc.tsd", ["nop", "rdtsc"], 13, at=1)
    p.emit("xor eax, eax", "mov cr4, eax")
    user(p, "tsc.user", ["rdtsc", b"\x0f\xff"], 6, at=1)
    user(p, "tsc.v86", [b"\x0f\x31"], 6, v86=True)
    for name, line in (("rdmsr", "rdmsr"), ("wrmsr", "wrmsr"), ("movcr4", "mov eax, cr4"), ("invd", "invd"), ("wbinvd", "wbinvd"), ("hlt", "hlt")):
        user(p, "user." + name, [line], 13)
    user(p, "v86.movcr4", [b"\x0f\x20\xe0"], 13, v86=True)
    user(p, "v86.rdmsr", [b"\x0f\x32"], 13, v86=True)
    user(p, "v86.cpuid", ["cpuid", b"\x0f\xff"], 6, v86=True, at=1)
    return p.build()


def k5page():
    """Global pages (20007E p. 9 to 11) and 4-Mbyte pages, seen through stale translations."""
    p = program()
    A, B, G, M = 0x20000, 0x21000, 0x10000, 0x800000          # two frames, a 4-Kbyte linear page, a 4-Mbyte page
    p.emit(f"mov dword ptr [{A + 0x10:#x}], 0xaaaa", f"mov dword ptr [{B + 0x10:#x}], 0xbbbb", f"mov dword ptr [0x400010], 0xcccc")
    p.emit("cld", f"mov edi, {PT:#x}", "mov eax, 3", "mov ecx, 0x400", "mov dword ptr [0x510], 0")
    top = p.here
    p.emit("stosd", "add eax, 0x1000", f"loop {top:#x}")
    p.emit(f"mov dword ptr [{PD:#x}], {PT | 0x103:#x}", f"mov dword ptr [{PD + 4:#x}], 0", f"mov dword ptr [{PD + 8:#x}], 0")

    def run(name, cr4, want, action, pte, entry=None, address=None):
        entry = entry or PT + 4 * (G >> 12)
        address = address or G + 0x10
        p.emit("mov eax, 0x11", "mov cr0, eax", "xor eax, eax", "mov cr4, eax", f"mov dword ptr [{entry:#x}], {pte[0]:#x}")
        p.emit(f"mov eax, {PD:#x}", "mov cr3, eax", f"mov eax, {cr4:#x}", "mov cr4, eax", "mov eax, 0x80000011", "mov cr0, eax", b"\xeb\x00")
        p.emit(f"mov ebx, [{address:#x}]", f"mov dword ptr [{entry:#x}], {pte[1]:#x}", *action, f"mov ecx, [{address:#x}]")
        p.check(name + ".first", "ebx", 0xaaaa)
        p.check(name + ".then", "ecx", want)
    cr3 = ("mov eax, cr3", "mov cr3, eax")
    a, b = A | 3, B | 3
    run("local.cr3", 0x90, 0xbbbb, cr3, (a, b))
    run("local.none", 0x90, 0xaaaa, (), (a, b))
    run("global.cr3", 0x90, 0xaaaa, cr3, (a | 0x100, b | 0x100))
    run("global.off", 0x10, 0xbbbb, cr3, (a | 0x100, b | 0x100))
    run("global.invlpg", 0x90, 0xbbbb, (f"invlpg [{G + 0x40:#x}]",), (a | 0x100, b | 0x100))
    run("global.gpe", 0x90, 0xbbbb, ("mov eax, 0x10", "mov cr4, eax"), (a | 0x100, b | 0x100))
    run("other.invlpg", 0x90, 0xaaaa, ("invlpg [0x18000]",), (a | 0x100, b | 0x100))
    # 4-Mbyte pages: linear 800000h first at 0, then at 400000h
    big = dict(entry=PD + 8, address=M + A + 0x10)
    p.emit("mov eax, 0x11", "mov cr0, eax", f"mov dword ptr [{0x400000 + A + 0x10:#x}], 0xbbbb")
    run("big.cr3", 0x90, 0xbbbb, cr3, (0x83, 0x400083), **big)
    run("big.global", 0x90, 0xaaaa, cr3, (0x183, 0x400183), **big)
    run("big.invlpg", 0x90, 0xbbbb, (f"invlpg [{M + 0x345678:#x}]",), (0x183, 0x400183), **big)
    # Accessed and dirty bits of a 4-Mbyte page
    p.emit("mov eax, 0x11", "mov cr0, eax", f"mov dword ptr [{PD + 8:#x}], 0x83", f"mov eax, {PD:#x}", "mov cr3, eax",
           "mov eax, 0x80000011", "mov cr0, eax", f"mov eax, [{M + A:#x}]")
    p.check_mem("big.accessed", PD + 8, 0xa3)
    p.emit(f"mov dword ptr [{M + A + 0x20:#x}], 5")
    p.check_mem("big.dirty", PD + 8, 0xe3)
    p.check_mem("big.store", A + 0x20, 5)
    p.emit("mov eax, 0x11", "mov cr0, eax", "xor eax, eax", "mov cr4, eax")
    return p.build()


def k5cache():
    """Write allocate (21326F) and the array access register (20007E ch. 4, app. A)."""
    p = program()
    X = SCRATCH + 0x400

    def fills(name, address, want, prepare=()):
        """Burst reads caused by a store that misses, then by a second one."""
        p.emit("wbinvd", *prepare, *count(11), "mov esi, eax", f"mov dword ptr [{address:#x}], 0x1234", f"mov eax, [{SCRATCH + 0x80:#x}]", 
               *count(11), "sub eax, esi")
        p.check(name, "eax", want + 1)                              # one is the load's
    fills("wa.off", X, 0)
    p.emit(*wrmsr(0x83, 0x10))
    if MODEL:
        fills("wa.on", X, 1)
        p.emit(*count(5), "mov esi, eax", f"mov dword ptr [{X + 4:#x}], 0x5678", "wbinvd", *count(5), "sub eax, esi")
        p.check("wa.modified", "eax", 2)                                 # this line and the one of the results
        p.check_mem("wa.data0", X, 0x1234)
        p.check_mem("wa.data1", X + 4, 0x5678)
        # The protected ranges
        p.emit(*wrmsr(0x85, 0x40002))                                    # top of memory 20000h
        fills("wa.top.above", X, 0)
        fills("wa.top.below", 0x1f000, 1)
        p.emit(*wrmsr(0x86, 0x00010001), *wrmsr(0x85, 0x20000))          # 10000h to 1FFFFh
        fills("wa.range.in", 0x1f000, 0)
        fills("wa.range.out", X, 1)
        p.emit(*wrmsr(0x85, 0x10000))
        fills("wa.fixed.below", 0x9f000, 1)
        p.emit(*wrmsr(0x85, 0), *wrmsr(0x86, 0), *wrmsr(0x83, 0))
        fills("wa.off.again", X, 0)
    else:
        fills("wa.none", X, 0)                                       # HWCR bit 4 has no effect
        p.emit(*wrmsr(0x83, 0))

    # A read says which bytes it wants, cacheable or not (18524C p. 5-33): a video
    # adapter loads its latches from exactly those.
    for where, base in (("rom", ROM + 0x40), ("ram", SCRATCH + 0x800)):
        for i, (off, line, be) in enumerate(((3, "mov al, [{:#x}]", 0x08), (0x25, "mov ax, [{:#x}]", 0x60), (0x40, "mov eax, [{:#x}]", 0x0f),
                                             (0x64, "mov eax, [{:#x}]", 0xf0))):
            p.emit(line.format(base + off), *out(0xd8, 13), "in eax, 0xf0")
            p.check(f"be.{where}.{i}", "eax", be)

    # A cached line in the arrays: find the way by its linear tag.
    p.emit("wbinvd", f"mov dword ptr [{X + 8:#x}], 0x11223344", f"mov eax, [{X + 12:#x}]")   # not the forwarded store
    index = (X >> 5 & 63) << 13
    find(p, index | 0xe1, 0x3fffff, 0x200000 | X >> 11)
    p.emit("mov eax, ebx", "and eax, 0x1f800000")
    p.check("aar.d.status", "eax", 0x13800000 if MODEL else 0x03800000)                       # write-back, dirty bit set, user, writable: paging is off
    p.emit(f"lea edx, [edi + {index | 0xec:#x}]", "rdmsr", "mov ebx, edx")
    p.check("aar.d.phys", "eax", 3 << 21 | X >> 11)                  # exclusive
    p.emit("sub ebx, edi")
    p.check("aar.edx", "ebx", index | 0xec)                          # EDX keeps the pointer
    p.emit(f"lea edx, [edi + {index | 2 << 10 | 0xe0:#x}]", "xor eax, eax", "rdmsr")
    p.check("aar.d.data", "eax", 0x11223344)
    p.emit("mov eax, 0x55667788", "wrmsr", f"mov eax, [{X + 8:#x}]")
    p.check("aar.d.write", "eax", 0x55667788)                        # the load hits the changed copy
    p.emit("invd", f"mov eax, [{X + 8:#x}]")
    p.check("aar.d.memory", "eax", 0x11223344)

    # Instruction cache: a RAM routine that ends with a taken loop branch
    R = 0x5000
    u = Program(R)
    u.emit("mov ecx, 20", "mov eax, 20", "nop", "nop")
    top = u.here
    u.emit("nop", f"loop {top:#x}", "nop", b"\xeb\x0e", b"\x90" * 14, "ret")
    last = top + 2
    p.emit("cld")
    for i in range(0, len(u.code), 4):
        p.emit(f"mov dword ptr [{R + i:#x}], {int.from_bytes(u.code[i:i + 4].ljust(4, bytes(1)), 'little'):#x}")
    p.emit(f"mov ebx, {R:#x}", "call ebx", "call ebx")
    p.check("icache.loop", "eax", 20)
    iset = (R >> 5 & 127) << 13
    find(p, iset | 0xe5, *((0x2fffff, 0x200000 | R >> 12) if MODEL else (0xfffff, R >> 12)))
    p.emit("rdmsr")
    p.check("aar.i.linear", "eax", (0x700000 if MODEL else 0) | R >> 12)               # D, valid, user (paging off)
    p.emit(f"lea edx, [edi + {iset | 0xed:#x}]", "rdmsr")
    p.check("aar.i.phys", "eax", 0x100000 | R >> 12)
    p.emit(f"lea edx, [edi + {iset | 0xe6:#x}]", "rdmsr")
    p.check("aar.i.bytes", "eax", 0xffffffff if MODEL else 0x7ffff)     # Model 0: D, valid, user and 16 bytes
    assert last < R + 16 and u.code[16] == 0xeb
    p.emit(f"lea edx, [edi + {iset | 1 << 12 | 0xe7:#x}]", "rdmsr", "and eax, 0xffffcfff")
    p.check("aar.i.taken", "eax", 1 << 18 | 1 << 14 | (R + 32 >> 4 & 255) << 4)
    p.emit(f"lea edx, [edi + {iset | 0xe7:#x}]", "rdmsr", "mov ebx, edi", "shr ebx, 16")
    p.emit("sub eax, ebx")
    p.check("aar.i.fell_through", "eax", (last & 15) << 14 | (top >> 4 & 255) << 4 | top & 15)
    # Word n holds the bytes n and n + 8 of a 16-byte packet, on Model 0 2n and 2n + 1.
    p.emit(f"lea edx, [edi + {iset | 0xe4:#x}]", "rdmsr", "mov ebx, eax", "and eax, 0x1cff", "shr ebx, 13", "and ebx, 0xff")
    p.check("aar.i.byte0", "eax", 0x1400 | u.code[0])                # start bit and opcode byte
    p.check("aar.i.byte8", "ebx", u.code[8 if MODEL else 1])

    # 4-Kbyte TLB
    p.emit("cld", f"mov edi, {PT:#x}", "mov eax, 0x7", "mov ecx, 0x400")
    top = p.here
    p.emit("stosd", "add eax, 0x1000", f"loop {top:#x}")
    p.emit(f"mov dword ptr [{PD:#x}], {PT | 7:#x}", f"mov dword ptr [{PT + 4 * 0x155:#x}], 0x2011f", "mov eax, 0x80", "mov cr4, eax", f"mov eax, {PD:#x}", "mov cr3, eax",
           "mov eax, 0x80000011", "mov cr0, eax", b"\xeb\x00", f"mov eax, [0x155{X & 0xfff:03x}]")
    tset = 0x15 << 8                                                 # linear bits 16:12
    find(p, tset | 0xe9, 0xffff, 0x8000 | 0x155 >> 5)
    p.emit("rdmsr")
    p.check("aar.tlb.tag", "eax", 0xb8000 | 0x155 >> 5)              # global, clean, user, writable, valid
    p.emit(f"lea edx, [edi + {tset | 0xe8:#x}]", "rdmsr")
    p.check("aar.tlb.page", "eax", 0x3 << 20 | 0x20)                 # PCD, PWT, page frame
    p.emit("mov eax, 0x21", "wrmsr", "mov dword ptr [0x21040], 0x8765", "mov eax, [0x155040]")
    p.check("aar.tlb.write", "eax", 0x8765)                          # the entry now names frame 21h
    p.emit("mov eax, 0x11", "mov cr0, eax", "xor eax, eax", "mov cr4, eax")

    # Cache disable bits of the HWCR
    p.emit("wbinvd", *wrmsr(0x83, 0x80), *count(11), "mov esi, eax", f"mov eax, [{X + 0x100:#x}]", f"mov eax, [{X + 0x100:#x}]", *count(11), "sub eax, esi")
    p.check("ddc.fills", "eax", 0)
    p.emit(*wrmsr(0x83, 0))
    return p.build()


def k5pins():
    """I/O trap restart, Stop Grant, R/S# and PRDY, branch trace (18524C ch. 5 and 6)."""
    p = program()
    S = 0x20100
    h = Program(0x8000, 16)
    h.emit(f"inc dword ptr [{S:#x}]")
    for i, off in enumerate((0xffa4, 0xff00, 0xff9c, 0xff10, 0xff0c, 0xff08, 0xff04, 0xff38, 0xff30, 0xff80)):
        h.emit(f"mov eax, cs:[{off:#x}]", store(S + 0x10 + 4 * i))
    # A valid I/O instruction is repeated once the device has power.
    h.emit("test byte ptr cs:[0xffa4], 2", b"\x74\x0b", *out(0xc1, 1), "mov word ptr cs:[0xff00], 0xff", b"\x0f\xaa")
    src = ROM + 0x9800
    p.place(src, h.code)
    p.emit("cld", f"mov esi, {src:#x}", f"mov edi, {SMRAM + 0x8000:#x}", "mov ecx, 0x400", b"\xf3\xa4")
    p.emit("mov eax, 8", "mov cr4, eax", "mov edx, 0xc0", "mov eax, 0x12345600")
    io = p.here
    p.emit("in al, dx", "mov ebx, eax", b"\x90" * 20)
    p.check("trap.in.value", "ebx", 0x1234565a)                      # value of the repeated read
    p.check_mem("trap.in.count", S, 1)
    p.emit(f"mov eax, [{S + 0x10:#x}]", "and eax, 0xffff0003")
    p.check("trap.in.dword", "eax", 0x00c00003)
    p.emit(f"mov eax, [{S + 0x14:#x}]", "and eax, 0xffff")
    p.check("trap.in.slot", "eax", 0)
    p.check_mem("trap.in.eip", S + 0x18, io)
    p.check_mem("smm.cr4", S + 0x1c, 8)
    p.emit(f"mov eax, [{S + 0x2c:#x}]", "and eax, 0xfff")
    p.check("smm.cs.attr", "eax", 0xc9b)
    p.emit(f"mov eax, [{S + 0x30:#x}]", "and eax, 0xfffff")
    p.check("smm.cs.limit", "eax", 0xfffff)
    p.emit(f"mov eax, [{S + 0x34:#x}]", "and eax, 0xfff")
    p.check("smm.tr.attr", "eax", 0x08b)
    # INSB with REP: the second transfer is trapped and repeated.
    p.emit(*out(0xc1, 2), "mov edx, 0xc0", f"mov edi, {SCRATCH + 0x40:#x}", "mov ecx, 4", f"mov dword ptr [{SCRATCH + 0x40:#x}], 0", b"\xf3\x6c", "mov ebx, ecx",
           b"\x90" * 20)
    p.check("trap.ins.ecx", "ebx", 0)
    p.check("trap.ins.edi", "edi", SCRATCH + 0x44)
    p.check_mem("trap.ins.data", SCRATCH + 0x40, 0x5a5a5a5a)
    p.check_mem("trap.ins.count", S, 2)
    p.check_mem("trap.ins.s.ecx", S + 0x24, 3)
    p.check_mem("trap.ins.s.edi", S + 0x28, SCRATCH + 0x41)
    # OUT
    p.emit(*out(0xc1, 0), "mov edx, 0xc0", "mov al, 0x77", "out dx, al", b"\x90" * 20)
    p.check_mem("trap.out.count", S, 3)
    p.emit(f"mov eax, [{S + 0x10:#x}]", "and eax, 0xffff0003")
    p.check("trap.out.dword", "eax", 0x00c00002)
    p.emit(*count(12))
    p.check("trap.out.data", "eax", 0x177)                           # written once with power on
    # An SMI# away from I/O
    p.emit("mov ecx, 200", *out(0xe6, 2))
    top = p.here
    p.emit("dec ecx")
    loop(p, top)
    p.check_mem("smi.count", S, 4)
    p.emit(f"mov eax, [{S + 0x10:#x}]", "and eax, 2")
    p.check("smi.dword", "eax", 0)

    # STPCLK#: a Stop Grant cycle, nothing executed until it is high again
    p.emit(*out(0xda, 20), "mov ebx, 1", b"\x90" * 30, *count(7), "and eax, 0xff")
    p.check("stop.cycles", "eax", 1)
    p.emit(*count(3))
    p.check("stop.address", "eax", 0x10)
    # From the halt state, and back to it: the halt cycle is driven again.
    p.idt[0x41] = gate(CODE0, p.own.here, 0x8e)
    p.own.emit("iretd")
    p.emit("sti", *out(0xda, 20), *count(7), "and eax, 0xff", "mov esi, eax", "cli")
    p.emit(*out(0xd9, 8), *out(0xe4, 250), "hlt", *count(4))
    p.idt[2] = gate(CODE0, p.own.here, 0x8e)
    p.own.emit("iretd")
    p.check("halt.stop.cycles", "eax", 0x04040404)                   # Stop Grant, halt, Stop Grant, halt
    # R/S#: PRDY, no execution while it is high
    p.emit("rdtsc", "mov esi, eax", *out(0xdc, 20), b"\x90" * 60, "rdtsc", "sub eax, esi", "cmp eax, 300", "seta bl", "movzx ebx, bl", *count(7), "shr eax, 8", "cmp eax, 200", "seta al", "movzx eax, al")
    p.check("rs.prdy", "eax", 1)
    p.check("rs.stopped", "ebx", 1)

    # Branch trace: HWCR DC = 001 and DBP = 1, two cycles after each taken branch (20007E table 4-4)
    p.emit(*count(8), "mov edi, eax", *wrmsr(0x83, 0x22))
    p.emit("xor eax, eax", "cmp eax, 1")
    p.emit(b"\x74\x00")                                              # JZ not taken: no message
    jz = p.here
    p.emit(b"\x75\x02", b"\x90\x90")
    t1 = p.here
    p.emit(b"\xe8\x01\x00\x00\x00", b"\x90")
    t2 = t1 + 6
    p.emit("pop eax")
    p.emit(*wrmsr(0x83, 0), *count(8), "sub eax, edi")
    p.check("btm.cycles", "eax", 4)
    source, target = CODE0 << 4, 0xd0000000 | CODE0 << 4             # A30-29 = 10 protected, A28 = 1 32-bit
    for name, addr, data in (("jnz.source", source, jz), ("jnz.target", target, t1), ("call.source", source, t1), ("call.target", target, t2)):
        p.emit(*count(9))
        p.check(f"btm.{name}.address", "eax", addr)
        p.emit(*count(10))
        p.check(f"btm.{name}.eip", "eax", data)
    return p.build()


def k5icache():
    """A prefetched line saved while a halt or interrupt acknowledge cycle starts.

    The linear and the physical tags of the instruction cache must agree
    (failure_notes/2026-12-23-amd-k5-icache-way-reuse.md).
    """
    p = program()
    area, lines = 0x70000, 512
    p.idt[0x41] = gate(CODE0, p.own.here, 0x8e)
    p.own.emit("iretd")
    # 16 Kbytes of code, one line each: ADD EBX, 10001h * (line + 1); JMP to the next
    p.emit("cld", f"mov edi, {area:#x}", "mov edx, 0x10001")
    top = p.here
    p.emit("mov word ptr [edi], 0xc381", "mov [edi + 2], edx", "mov word ptr [edi + 6], 0x18eb", "add edi, 32", "add edx, 0x10001",
           f"cmp edi, {area + 32 * lines:#x}")
    loop(p, top, "jb")
    p.emit("mov byte ptr [edi], 0xc3")
    total = sum(0x10001 * (i + 1) for i in range(lines)) & 0xffffffff
    run = ("xor ebx, ebx", f"mov eax, {area:#x}", "call eax")
    p.emit(*run)
    p.check("icache.first", "ebx", total)
    # A halt at each place of two lines never fetched before: NOPs, then STI, HLT, CLI,
    # INC ESI, 40 NOPs and RET. The ROM is not cacheable, so this code runs from RAM as well.
    p.emit("mov edi, 0x60000", "mov ecx, 0x800", "mov eax, 0x90909090", b"\xf3\xab", "xor esi, esi", "xor ecx, ecx", "mov ebx, 0x60000")
    top = p.here
    p.emit("mov dword ptr [ebx + ecx], 0x46faf4fb", "mov byte ptr [ebx + ecx + 44], 0xc3", *out(0xe2, 0x41), "call ebx",
           "add ebx, 128", "inc ecx", "cmp ecx, 64")
    loop(p, top, "jb")
    p.check("icache.halts", "esi", 64)
    p.emit("mov eax, cr3", "mov cr3, eax", *run)                     # only the physical tags are left
    p.check("icache.again", "ebx", total)
    # 48 pieces of code in 12 pages that compete for a few sets. In each, an ADD
    # crosses a line boundary, and the jump to the next piece follows.
    piece = lambda i: 0x60000 + 0x1000 * (i * 5 % 12) + 0x20 * (i // 12) + 0x1c
    p.emit("mov edi, 0x60000", "mov ecx, 0x3000", "xor eax, eax", b"\xf3\xab", "mov edx, 0x10203")
    p.emit(*(f"mov dword ptr [{piece(i) + k:#x}], {v:#x}" for i in range(48)
             for k, v in ((0, 0xc381 | (0x10203 * (i + 1) & 0xffff) << 16),
                          (4, (0x10203 * (i + 1)) >> 16 | 0xe990 << 16),
                          (8, (piece(i + 1) - piece(i) - 12) & 0xffffffff)) if i < 47))
    p.emit(f"mov dword ptr [{piece(47):#x}], 0xc3")
    p.emit("xor ebx, ebx", "mov esi, 12", f"mov edi, {piece(0):#x}")
    top = p.here
    p.emit("call edi", "dec esi")
    loop(p, top)
    p.check("icache.conflict", "ebx", 12 * sum(0x10203 * (i + 1) for i in range(47)) & 0xffffffff)
    return p.build()
