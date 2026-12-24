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
    p.raised(name, vector, error, None if at is None else body.eip)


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
    # Invalid tags: the changed copy is gone.
    find(p, index | 0xe1, 0x3fffff, 0x200000 | X >> 11)
    p.emit(f"lea edx, [edi + {index | 2 << 10 | 0xe0:#x}]", "mov eax, 0x99aabbcc", "wrmsr", f"mov ebx, [{X + 8:#x}]", "xor eax, eax",
           f"lea edx, [edi + {index | 0xec:#x}]", "wrmsr", f"lea edx, [edi + {index | 0xe1:#x}]", "wrmsr", f"mov eax, [{X + 8:#x}]")
    p.check("aar.d.copy", "ebx", 0x99aabbcc)
    p.check("aar.d.untagged", "eax", 0x11223344)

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

    # The immediate of MOV EAX, 20 changes in the cache only; then both tags become invalid.
    p.emit(f"lea edx, [edi + {iset | (6 if MODEL else 3) << 9 | 0xe4:#x}]", "rdmsr", "mov al, 42", "wrmsr", f"mov ebx, {R:#x}", "push edi", "call ebx", "pop edi", "mov ecx, 0x82")
    p.check("aar.i.patched", "eax", 42)
    p.emit(f"lea edx, [edi + {iset | 0xe7:#x}]", "mov eax, 0x5a5a5", "wrmsr", "xor eax, eax", "rdmsr")
    p.check("aar.i.prediction", "eax", 0x5a5a5)
    p.emit("xor eax, eax", *(["wrmsr"] if MODEL else []), f"lea edx, [edi + {iset | (0xe5 if MODEL else 0xe6):#x}]", "wrmsr",      # the linear tag first
           f"lea edx, [edi + {iset | 0xed:#x}]", "wrmsr", f"mov ebx, {R:#x}", "call ebx")
    p.check("aar.i.untagged", "eax", 20)

    # 4-Kbyte TLB
    p.emit("cld", f"mov edi, {PT:#x}", "mov eax, 0x7", "mov ecx, 0x400")
    top = p.here
    p.emit("stosd", "add eax, 0x1000", f"loop {top:#x}")
    p.emit(f"mov dword ptr [{PD:#x}], {PT | 7:#x}", f"mov dword ptr [{PD + 4:#x}], 0x4000e7", f"mov dword ptr [{PT + 4 * 0x155:#x}], 0x2011f", "mov eax, 0x90", "mov cr4, eax", f"mov eax, {PD:#x}", "mov cr3, eax",
           "mov eax, 0x80000011", "mov cr0, eax", b"\xeb\x00", f"mov eax, [0x155{X & 0xfff:03x}]")
    tset = 0x15 << 8                                                 # linear bits 16:12
    find(p, tset | 0xe9, 0xffff, 0x8000 | 0x155 >> 5)
    p.emit("rdmsr")
    p.check("aar.tlb.tag", "eax", 0xb8000 | 0x155 >> 5)              # global, clean, user, writable, valid
    p.emit(f"lea edx, [edi + {tset | 0xe8:#x}]", "rdmsr")
    p.check("aar.tlb.page", "eax", 0x3 << 20 | 0x20)                 # PCD, PWT, page frame
    p.emit("mov eax, 0x21", "wrmsr", "mov dword ptr [0x21040], 0x8765", "mov eax, [0x155040]")
    p.check("aar.tlb.write", "eax", 0x8765)                          # the entry now names frame 21h
    # 4-Mbyte TLB: linear 400000h is physical 400000h, then 0
    p.emit("mov eax, [0x400040]")
    find(p, 0xeb, 0x7ff, 0x401)
    p.emit("lea edx, [edi + 0xea]", "rdmsr")
    p.check("aar.big.page", "eax", 1)
    p.emit("xor eax, eax", "wrmsr", "mov eax, [0x421040]")
    p.check("aar.big.write", "eax", 0x8765)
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
    p.emit("xor ebx, ebx", "mov esi, 60", f"mov edi, {piece(0):#x}")
    top = p.here
    p.emit("call edi", "dec esi")
    loop(p, top)
    p.check("icache.conflict", "ebx", 60 * sum(0x10203 * (i + 1) for i in range(47)) & 0xffffffff)
    return p.build()


def k5fault():
    """Page faults: error code, CR2, saved EIP and the state that a restart needs; expand-down segments.

    Architecture from Intel 241430-004 sec. 11.3, 12.3 and 14.9.14, which 18524C does not change.
    """
    p = common.System(gdt=(common.descriptor(0, 0x2fff, 0x97, 0x40), common.descriptor(0, 0x2fff, 0x97, 0x00)))
    p.shared = False
    A, B, C = 0x300000, 0x301000, 0x302000          # A present; B is the page under test; C present
    BIG = 0x400000                                  # through PT2; its directory entry is under test

    def pte(value, page=B):
        p.emit(f"mov dword ptr [{PT + 4 * (page >> 12):#x}], {value:#x}", f"invlpg [{page:#x}]")

    def pde(value):
        p.emit(f"mov dword ptr [{PD + 4:#x}], {value:#x}", f"invlpg [{BIG:#x}]")

    def cr2(name, value):
        p.emit("mov ebp, cr2")
        p.check(name + ".cr2", "ebp", value)

    def pf(name, line, error, address, at=None):
        p.emit("xor ebp, ebp", "mov cr2, ebp")
        p.fault(name, line, 14, error, at)
        cr2(name, address)

    def upf(name, lines, error, address, at=0):
        p.emit("xor ebp, ebp", "mov cr2, ebp", f"mov eax, {DATA3 | 3:#x}", "mov ds, ax")
        user(p, name, lines, 14, error, at=at)
        cr2(name, address)

    p.emit("cld", f"mov edi, {PT:#x}", "mov eax, 3", "mov ecx, 0x400")
    top = p.here
    p.emit("stosd", "add eax, 0x1000", f"loop {top:#x}")
    for page in (0x5000, USTACK - 0x1000, USTACK, A, C):
        p.emit(f"or dword ptr [{PT + 4 * (page >> 12):#x}], 4")
    p.emit(f"mov dword ptr [{PD:#x}], {PT | 7:#x}", f"mov dword ptr [{PD + 4:#x}], 0", f"mov dword ptr [{PT2:#x}], {B | 7:#x}")
    p.emit(f"mov dword ptr [{A + 0xffc:#x}], 0x11223344", f"mov dword ptr [{B:#x}], 0x55667788", f"mov dword ptr [{B + 0x10:#x}], 0xb0b0")
    p.emit(f"mov eax, {PD:#x}", "mov cr3, eax", "mov eax, 0x10", "mov cr4, eax", "mov eax, 0x80000011", "mov cr0, eax", b"\xeb\x00")

    # Not present, CPL 0
    pte(B)
    pf("np.load", f"mov eax, [{B + 0x10:#x}]", 0, B + 0x10)
    pf("np.store", f"mov [{B + 0x14:#x}], eax", 2, B + 0x14)
    pf("np.rmw", f"add dword ptr [{B + 0x18:#x}], 5", 2, B + 0x18)
    pf("np.xchg", f"xchg eax, [{B + 0x1c:#x}]", 2, B + 0x1c)
    pf("np.split.load", f"mov eax, [{A + 0xffe:#x}]", 0, B)
    pf("np.split.store", f"mov dword ptr [{A + 0xffd:#x}], 0xeeeeeeee", 2, B)
    p.check_mem("np.split.kept", A + 0xffc, 0x11223344)
    # Registers must be as before the instruction
    p.emit("mov eax, 0x1234", f"mov ecx, {B + 0x20:#x}")
    pf("keep.pop", "pop dword ptr [ecx]", 2, B + 0x20)
    p.emit(f"push 0x77", "mov esi, esp")
    pf("keep.pop2", "pop dword ptr [ecx]", 2, B + 0x20)
    p.emit("sub esi, esp", "pop edx")
    p.check("keep.pop2.esp", "esi", 0)
    p.check("keep.pop2.top", "edx", 0x77)
    p.emit(f"mov esi, {C:#x}", f"mov edi, {A + 0xff0:#x}", "mov ecx, 8")
    pf("rep.movs", b"\xf3\xa5", 2, B)
    p.check("rep.movs.ecx", "ecx", 4)
    p.check("rep.movs.edi", "edi", B)
    p.check("rep.movs.esi", "esi", C + 16)
    pte(B | 3)
    p.emit(b"\xf3\xa5")                                  # and it goes on from there
    p.check("rep.movs.end", "edi", B + 16)
    p.emit(f"mov dword ptr [{A + 0xffc:#x}], 0x11223344", f"mov dword ptr [{B:#x}], 0x55667788")
    pte(B)
    p.emit(f"mov esi, {A + 0xffc:#x}", f"mov edi, {C + 0x100:#x}", "mov ecx, 2")
    pf("rep.source", b"\xf3\xa5", 0, B)
    p.check("rep.source.ecx", "ecx", 1)
    p.check("rep.source.esi", "esi", B)
    p.emit("fninit", "fld1")
    pf("fpu.load", f"fld tbyte ptr [{A + 0xffa:#x}]", 0, B)
    p.emit("fnstsw ax", "movzx edx, ax")
    p.check("fpu.load.sw", "edx", 0x3800)
    pf("fpu.store", f"fstp tbyte ptr [{A + 0xffa:#x}]", 2, B)
    p.emit("fnstsw ax", "movzx edx, ax")
    p.check("fpu.store.sw", "edx", 0x3800)
    pf("fpu.save", f"fnsave [{A + 0xfc0:#x}]", 2, B)
    p.emit(f"fistp dword ptr [{C + 0x200:#x}]", "fnstsw ax", "movzx edx, ax")
    p.check_mem("fpu.kept", C + 0x200, 1)
    p.check("fpu.kept.sw", "edx", 0)
    p.emit("mov eax, 1", "mov edx, 2", "mov ebx, 3", "mov ecx, 4")
    pf("cx8", b"\x0f\xc7\x0d" + pack("<I", B + 0x40), 2, B + 0x40)
    p.check("cx8.edx", "edx", 2)
    # Instruction fetch: the target page, and an instruction over the end of a page
    pf("fetch.jump", f"jmp {B + 0x123:#x}", 0, B + 0x123, at=B + 0x123)
    p.emit(f"mov word ptr [{A + 0xffe:#x}], 0xb890")     # NOP; MOV EAX, imm32
    pf("fetch.split", f"jmp {A + 0xffe:#x}", 0, B, at=A + 0xfff)
    p.emit(f"mov dword ptr [{A + 0xffc:#x}], 0x11223344")
    # Wrong paths raise nothing, and nothing after a fault takes effect
    p.emit(f"mov dword ptr [{VEC:#x}], 0xffffffff")
    p.emit("mov ecx, 1", "cmp ecx, 1", b"\x74\x05", b"\xa1" + pack("<I", B))
    p.check_mem("wrong.load", VEC, 0xffffffff)
    p.emit(f"mov dword ptr [{C + 0x400:#x}], 0")
    pf("after", f"mov eax, [{B:#x}]\nmov dword ptr [{C + 0x400:#x}], 9", 0, B)
    p.check_mem("after.store", C + 0x400, 0)
    # An entry that was not present is not kept: no INVLPG is needed
    p.emit(f"mov dword ptr [{PT + 4 * (B >> 12):#x}], {B | 3:#x}", f"mov eax, [{B + 0x10:#x}]")
    p.check("np.fixed", "eax", 0xb0b0)

    # Write protection at CPL 0 follows CR0.WP (18524C sec. 2.2)
    pte(B | 5)
    p.emit(f"mov dword ptr [{B + 0x50:#x}], 0x50")
    p.check_mem("wp.off", B + 0x50, 0x50)
    p.emit("mov eax, 0x80010011", "mov cr0, eax")
    pf("wp.store", f"mov dword ptr [{B + 0x50:#x}], 0x51", 3, B + 0x50)
    pf("wp.rmw", f"inc dword ptr [{B + 0x50:#x}]", 3, B + 0x50)
    p.check_mem("wp.kept", B + 0x50, 0x50)
    p.emit(f"mov ebx, [{B + 0x50:#x}]")
    p.check("wp.load", "ebx", 0x50)
    p.emit("mov eax, 0x80000011", "mov cr0, eax")

    # Accessed and dirty bits
    pte(B | 3)
    p.emit(f"mov eax, [{B:#x}]", f"mov ebx, [{PT + 4 * (B >> 12):#x}]", f"mov [{B + 0x60:#x}], eax", f"mov ecx, [{PT + 4 * (B >> 12):#x}]")
    p.check("ad.load", "ebx", B | 0x23)
    p.check("ad.store", "ecx", B | 0x63)
    pte(B | 1)
    p.emit("mov eax, 0x80010011", "mov cr0, eax")
    pf("ad.wp", f"mov [{B:#x}], eax", 3, B)
    p.emit("mov eax, 0x80000011", "mov cr0, eax", f"mov ebx, [{PT + 4 * (B >> 12):#x}]", "and ebx, 0x40")
    p.check("ad.wp.clean", "ebx", 0)

    # CPL 3: U/S and R/W of both levels
    pte(B)
    upf("user.np.load", ["nop", f"mov eax, [{B + 4:#x}]"], 4, B + 4, at=1)
    upf("user.np.store", ["nop", f"mov [{B + 4:#x}], eax"], 6, B + 4, at=1)
    upf("user.push", [f"mov esp, {C:#x}", "push eax"], 6, C - 4, at=1)
    p.check_mem("user.push.esp", FRAME + 16, C)
    upf("user.pushad", [f"mov esp, {C + 8:#x}", "pushad"], 6, C - 4, at=1)
    p.check_mem("user.pushad.esp", FRAME + 16, C + 8)
    upf("user.enter", [f"mov esp, {C:#x}", "enter 8, 0"], 6, C - 4, at=1)
    p.check_mem("user.enter.esp", FRAME + 16, C)
    upf("user.popad", [f"mov esp, {B - 8:#x}", "popad"], 4, B, at=1)
    p.check_mem("user.popad.esp", FRAME + 16, B - 8)
    upf("user.call", [f"mov esp, {C:#x}", "call 0x5000"], 6, C - 4, at=1)
    pte(B | 3)
    upf("user.super.load", [f"mov eax, [{B + 4:#x}]"], 5, B + 4)
    upf("user.super.store", [f"mov [{B + 4:#x}], eax"], 7, B + 4)
    upf("user.super.fetch", ["nop", f"jmp {B:#x}"], 5, B, at=None)
    p.check_mem("user.super.fetch.eip", EIP, B)
    # IRETD to user mode at a supervisor line that a prefetch buffer still holds: its own or a neighbour
    for i in range(4):
        def enter():
            line = (p.here & ~31) + 32 * i - 32
            p.emit(f"push {DATA3 | 3:#x}", f"push {USTACK:#x}", "push 0x3002", f"push {CODE3 | 3:#x}", f"push {line:#x}", "iretd")
            enter.line = line
        p.emit("xor ebp, ebp", "mov cr2, ebp")
        p.escape(enter)
        p.raised(f"user.super.prefetched{i}", 14, 5, None)
        cr2(f"user.super.prefetched{i}", enter.line)
        p.check_mem(f"user.super.prefetched{i}.eip", EIP, enter.line)
    pte(B | 5)
    upf("user.ro.store", [f"mov eax, [{B + 4:#x}]", f"mov [{B + 4:#x}], eax"], 7, B + 4, at=1)
    pf("dir.np", f"mov eax, [{BIG + 0x10:#x}]", 0, BIG + 0x10)
    pde(PT2 | 3)
    upf("dir.super", [f"mov eax, [{BIG + 0x10:#x}]"], 5, BIG + 0x10)
    p.emit(f"mov eax, [{BIG + 0x10:#x}]")
    p.check("dir.super.load", "eax", 0xb0b0)
    pde(PT2 | 5)
    upf("dir.ro", [f"mov eax, [{BIG + 0x10:#x}]", f"mov [{BIG + 0x10:#x}], eax"], 7, BIG + 0x10, at=1)
    pde(BIG | 0x85)
    upf("big.ro", [f"mov eax, [{BIG + 0x12340:#x}]", f"mov [{BIG + 0x12340:#x}], eax"], 7, BIG + 0x12340, at=1)
    pde(BIG | 0x83)
    upf("big.super", [f"mov eax, [{BIG + 0x12340:#x}]"], 5, BIG + 0x12340)
    pde(BIG | 0x82)
    upf("big.np", [f"mov eax, [{BIG + 0x12340:#x}]"], 4, BIG + 0x12340)

    # Descriptor tables are read as supervisor, whatever the CPL
    pte(B)
    low, high = 0x1000 | (B & 0xffff) << 16, (B >> 16 & 0xff) | 0x8200
    p.emit(f"mov dword ptr [{common.GDT + common.LDTS:#x}], {low | 0xff:#x}", f"mov dword ptr [{common.GDT + common.LDTS + 4:#x}], {high:#x}",
           f"mov eax, {common.LDTS:#x}", "lldt ax", "mov eax, 0xc")
    pf("ldt", "mov es, ax", 0, B + 8)
    upf("ldt.user", ["mov eax, 0xf", "mov es, ax"], 0, B + 8, at=1)

    # A fault while delivering a page fault is a double fault
    p.emit(f"mov eax, [{common.IDT + 112:#x}]", "mov ebx, eax", "and ebx, 0xffff", "or ebx, 0x7ff80000", f"mov [{common.IDT + 112:#x}], ebx", "push eax")
    p.fault("double", f"mov eax, [{B:#x}]", 8, 0)
    p.emit("pop eax", f"mov [{common.IDT + 112:#x}], eax")
    p.emit("mov eax, 0x11", "mov cr0, eax")

    # Expand-down data: offsets above the limit are valid, up to FFFFFFFFh or FFFFh (241430-004 sec. 12.1.1)
    p.emit(f"mov eax, {10 * 8:#x}", "mov es, ax", f"mov eax, {11 * 8:#x}", "mov fs, ax", f"mov dword ptr [{C:#x}], 0xc0c0")
    p.emit(f"mov ebx, es:[{C:#x}]")
    p.check("down.valid", "ebx", 0xc0c0)
    p.fault("down.limit", "mov al, es:[0x2fff]", 13)
    p.fault("down.across", "mov eax, es:[0x2ffd]", 13)
    p.emit("mov al, es:[0x3000]", "mov al, fs:[0xffff]")
    p.fault("down.16.top", "mov eax, fs:[0xfffd]", 13)
    p.fault("down.16.low", "mov al, fs:[0x2fff]", 13)
    p.fault("down.16.high", "mov al, fs:[0x10000]", 13)
    # An unmasked x87 exception that is found after the operation: the next waiting instruction reports it,
    # also one that is ready to retire in the same clock. TRM p. 5-63 and 5-79; CR0.NE = 1.
    p.emit("mov eax, cr0", "mov edi, eax", "or eax, 0x20", "mov cr0, eax", f"mov dword ptr [{C + 16:#x}], 0x31f", f"mov dword ptr [{C + 20:#x}], 3")
    for name, setup, op, status in (("div", ["fld1", f"fidiv dword ptr [{C + 20:#x}]", "fld1"], b"\xd8\xf1", 0xa0), ("sqrt", [f"fild dword ptr [{C + 20:#x}]"], b"\xd9\xfa", 0xa0),
                                    ("sin", ["fld1"], b"\xd9\xfe", 0xa0), ("sincos", ["fld1"], b"\xd9\xfb", 0xa0), ("tan", ["fld1"], b"\xd9\xf2", 0xa0)):
        for wait, second in enumerate((b"\x9b", b"\xd9\xe8", b"\xd9\xc9")):      # FWAIT, FLD1, FXCH
            p.emit("fninit", *setup, "fnclex", f"fldcw [{C + 16:#x}]", "fnop")
            p.fault(f"mf.{name}{wait}", op + second, 16, at=p.here + 20 + len(op))
            p.emit("fnstsw ax", "and eax, 0xff", "fninit")
            p.check(f"mf.{name}{wait}.status", "eax", status)
    # FERR# goes low at the next waiting instruction, whatever NE and IGNNE# are, and high again after
    # FNCLEX, FNINIT, FNSAVE and FNSTENV (TRM p. 5-63, 5-79).
    def ferr(name, low):
        p.emit(*common.out(0xd8, 0), "mov edx, 0xf0", "in eax, dx", "and eax, 0x2000000")
        p.check(name, "eax", 0 if low else 0x2000000)
    p.emit("mov eax, cr0", "and eax, 0xffffffdf", "mov cr0, eax", *common.out(0xec, 5), f"mov dword ptr [{C + 16:#x}], 0x37b")
    for name, clear in (("fnclex", "fnclex"), ("fninit", "fninit"), ("fnsave", f"fnsave [{C + 0x40:#x}]"), ("fnstenv", f"fnstenv [{C + 0x40:#x}]")):
        p.emit("fninit", f"fldcw [{C + 16:#x}]", "fldz", "fld1", b"\xd8\xf1")
        ferr(f"ferr.{name}.before", False)
        p.emit("fwait")
        ferr(f"ferr.{name}.ignne", True)
        p.emit(clear)
        ferr(f"ferr.{name}.after", False)
    # FLDCW, FLDENV and FRSTOR end it when they mask the exception or load a state without one.
    p.emit("fninit", f"fnstenv [{C + 0x40:#x}]", f"fnsave [{C + 0x80:#x}]", f"mov dword ptr [{C + 20:#x}], 0x37f")
    for name, clear in (("fldcw", f"fldcw [{C + 20:#x}]"), ("fldenv", f"fldenv [{C + 0x40:#x}]"), ("frstor", f"frstor [{C + 0x80:#x}]")):
        p.emit("fninit", f"fldcw [{C + 16:#x}]", "fldz", "fld1", b"\xd8\xf1", "fwait")
        ferr(f"ferr.{name}.ignne", True)
        p.emit(clear)
        ferr(f"ferr.{name}.after", False)
    # NE = 1: #MF and FERR# together, with IGNNE# high
    p.emit(*common.out(0xec, 7), "mov eax, cr0", "or eax, 0x20", "mov cr0, eax", "fninit", f"fldcw [{C + 16:#x}]", "fldz", "fld1", b"\xd8\xf1")
    p.fault("ferr.ne", b"\x9b", 16)
    ferr("ferr.ne.low", True)
    p.emit("fninit", "mov eax, cr0", "and eax, 0xffffffdf", "mov cr0, eax")
    # With NE = 0 and IGNNE# high the instruction waits; an NMI ends the wait, and here clears the exception.
    nmi = p.own.here
    p.own.emit("push eax", "mov eax, [esp + 4]", f"mov ss:[{C + 24:#x}], eax", "pop eax", "fnclex", "iretd")
    p.idt[2] = common.gate(CODE0, nmi, 0x8e)
    p.emit("fninit", *common.out(0xec, 7), f"fldcw [{C + 16:#x}]", f"mov dword ptr [{C + 24:#x}], 0", "fldz", "fld1", *common.out(0xe4, 20), b"\xd8\xf1")
    wait = p.here
    p.emit("fwait")
    p.check_mem("mf.wait.nmi.eip", C + 24, wait)
    p.emit("fninit")
    # x87 instructions with EM or TS, and FWAIT only with MP and TS, raise #NM (486 PRM 9.9.7)
    for bits in range(8):
        p.emit("mov eax, edi", "and eax, 0xfffffff1", f"or eax, {bits << 1:#x}", "mov cr0, eax")
        mp, em, ts = bits & 1, bits >> 1 & 1, bits >> 2
        for name, code, trap in (("esc", b"\xd9\xe8", em | ts), ("fnstsw", b"\xdf\xe0", em | ts), ("fwait", b"\x9b", mp & ts)):
            if trap: p.fault(f"nm.{name}{bits}", code, 7)
            else: p.emit(code)
    p.emit("mov cr0, edi", "fninit")
    p.emit(f"mov eax, {DATA0:#x}", "mov es, ax", "mov fs, ax", "xor eax, eax", "mov cr4, eax")
    return p.build()


def k5smc():
    """Stores into an instruction line while it is fetched, in both cache states and at several distances."""
    p = program()
    CODE, N = 0x60000, 96          # blocks of 32 bytes
    # Each block: MOV EAX, imm32; ADD EBX, EAX; RET. Every call first stores the new imm32.
    p.emit("cld", f"mov edi, {CODE:#x}", f"mov ecx, {N}")
    top = p.here
    p.emit("mov dword ptr [edi], 0x000000b8", "mov dword ptr [edi + 4], 0xc3c30100", "add edi, 32", "dec ecx")
    loop(p, top)
    for k, gap in enumerate((0, 1, 2, 3, 5, 8, 12)):
        p.emit("wbinvd" if k % 2 == 0 else "nop", f"mov edi, {CODE:#x}", f"mov ecx, {N}", f"mov edx, {0x1000 * (k + 1):#x}", "xor ebx, ebx")
        top = p.here
        # The prefetch of the target runs next to the store.
        p.emit("lea esi, [edx + ecx]", "mov [edi + 1], esi", b"\x90" * gap, "call edi", "add edi, 32", "dec ecx")
        loop(p, top)
        want = sum(0x1000 * (k + 1) + c for c in range(1, N + 1))
        p.check(f"smc.gap{gap}", "ebx", want)
        # The same through a predicted path: the store hits the line after the one that runs.
        p.emit(f"mov edi, {CODE:#x}", f"mov ecx, {N - 1}", "xor ebx, ebx", f"mov edx, {0x100000 * (k + 1):#x}")
        top = p.here
        p.emit("lea esi, [edx + ecx]", "mov [edi + 33], esi", "call edi", "add edi, 32", "dec ecx")
        loop(p, top)
        first = 0x1000 * (k + 1) + N
        p.check(f"smc.next{gap}", "ebx", first + sum(0x100000 * (k + 1) + c for c in range(2, N)))
    before = [0x1000 * 7 + N] + [0x100000 * 7 + c for c in range(N - 1, 0, -1)]           # what the last round left
    # The store waits behind others that miss, and its target is cached: the old
    # instructions could run and retire before the store is done.
    for slow in range(1, 4):
        for gap in (0, 2, 6):
            p.emit(f"mov edi, {CODE:#x}", f"mov ecx, {N}", f"mov ebp, {0x70000 + 0x4000 * slow + 0x1000 * (gap // 2):#x}", "xor ebx, ebx")
            top = p.here
            p.emit("mov edx, [edi + 8]", "call edi", f"lea esi, [ecx + {0x100 * slow + gap:#x}]")          # warm; the old value counts too
            p.emit(*(f"mov [ebp + {64 * i}], esi" for i in range(slow)), "mov [edi + 1], esi", b"\x90" * gap, "call edi",
                   "add edi, 32", "add ebp, 8", "dec ecx")
            loop(p, top)
            now = [0x100 * slow + gap + c for c in range(N, 0, -1)]
            p.check(f"smc.queue{slow}.{gap}", "ebx", sum(before) + sum(now))
            before = now
    # Cold code: divisions hold the stores back while the line of the call is
    # already on its way or has just arrived.
    p.emit(f"mov dword ptr [{0x7f000:#x}], 3")
    for divs in range(4):
        for slow in (0, 2, 3):
            p.emit(f"mov edi, {CODE:#x}", "mov ecx, 24", f"mov ebp, {0x78000 + 0x1000 * divs + 0x400 * slow:#x}", "xor ebx, ebx")
            top = p.here
            p.emit("wbinvd", f"lea esi, [ecx + {0x1000 * (divs + 1) + 0x100 * slow:#x}]", "xor edx, edx", "mov eax, 9")
            p.emit(*(["div dword ptr [0x7f000]", "xor edx, edx"] * divs), *(f"mov [ebp + {64 * i}], esi" for i in range(slow)),
                   "mov [edi + 1], esi",
                   *(["mov edx, [ebp + 0x80]", "mov edx, [ebp + 0xc0]"] if divs % 2 else []), "call edi", "add edi, 32", "add ebp, 8", "dec ecx")      # loads that miss: a line fetch may join them
            loop(p, top)
            p.check(f"smc.cold{divs}.{slow}", "ebx", sum(0x1000 * (divs + 1) + 0x100 * slow + c for c in range(1, 25)))
    # The changed line is replaced in the cache, by lines of the same set, after
    # its instructions were fetched and before the store retires.
    X, CHAIN = 0x48000, 7
    code = b"\xb8" + pack("<I", 0) + b"\xe9" + pack("<i", 0x1000 - 10)                        # MOV EAX, imm32; JMP X + 1000h
    for k in range(3):
        p.emit(f"mov dword ptr [{X + 4 * k:#x}], {int.from_bytes((code + bytes(2))[4 * k:4 * k + 4], 'little'):#x}")
    for k in range(1, CHAIN):
        jump = b"\xe9" + pack("<i", 0x1000 - 5) + bytes(3) if k < CHAIN - 1 else b"\x01\xc3\xc3" + bytes(5)       # ... ADD EBX, EAX; RET
        p.emit(*(f"mov dword ptr [{X + 0x1000 * k + 4 * i:#x}], {int.from_bytes(jump[4 * i:4 * i + 4], 'little'):#x}" for i in range(2)))
    p.emit(b"\xdb\xe3\xd9\xe8\xd9\xeb")                      # FNINIT; FLD1; FLDPI; one FDIV is one operation of 39 clocks
    for divs in range(1, 7):
        p.emit("mov ecx, 24", "xor ebx, ebx")
        top = p.here
        p.emit(f"lea esi, [ecx + {0x1000 * divs:#x}]", f"mov edi, {X:#x}", *([b"\xd8\xf1"] * divs), f"mov [{X + 1:#x}], esi", "call edi", "dec ecx")
        loop(p, top)
        p.check(f"smc.evict{divs}", "ebx", sum(0x1000 * divs + c for c in range(1, 25)))
    # A load that misses holds the bus while the store retires; the address of the
    # call is ready only then. The line must not be fetched beside the load.
    for n in range(4, 20, 3):
        p.emit(f"mov edi, {CODE:#x}", "mov ecx, 24", "mov ebp, 0x7c000", "xor ebx, ebx")
        top = p.here
        p.emit("wbinvd", "mov edx, [0x7f000]", f"lea esi, [ecx + {0x1000 * n:#x}]", "mov eax, edi", "mov edx, 1", "imul edx, edx", b"\xd8\xf1", *(["imul eax, edx"] * n),
               "mov [edi + 1], esi", "mov edx, [ebp]", "call eax", "add edi, 32", "dec ecx")
        loop(p, top)
        p.check(f"smc.join{n}", "ebx", sum(0x1000 * n + c for c in range(1, 25)))
    return p.build()


def k5dma():
    """Another master changes an instruction line at any moment of its fetch; the inquire cycle must keep the old copy out."""
    p = program()
    CODE, N = 0x60000, 600
    p.emit(f"mov dword ptr [{CODE:#x}], 0x000000b8", f"mov dword ptr [{CODE + 4:#x}], 0xc3c30100", "wbinvd")     # MOV EAX, imm32; ADD EBX, EAX; RET
    p.emit(f"mov edi, {CODE:#x}", f"mov ebp, {N}", "xor esi, esi", *out(0xd8, 14))
    top = p.here
    p.emit("lea eax, [ebp + 0x5000]", "out 0xd4, eax")
    wait = p.here
    p.emit("wbinvd", "call edi", "in eax, 0xf0", "sub eax, 0x5000", "cmp eax, ebp")          # fetches it again and again
    loop(p, wait)
    p.emit("xor ebx, ebx", "call edi", "add esi, ebx", "dec ebp")                            # now the new value counts
    p.emit(b"\x0f\x85" + pack("<i", top - p.here - 6))
    p.check("dma.sum", "esi", sum(0x5000 + k for k in range(1, N + 1)))
    # The inquire cycle comes while instructions of the line wait behind a store
    # into it, which waits for divisions. They may use either new value, not the old one.
    p.emit(b"\xdb\xe3\xd9\xe8\xd9\xeb", "mov ebp, 200", "xor esi, esi")           # FNINIT; FLD1; FLDPI
    top = p.here
    p.emit("call edi", "lea eax, [ebp + 0x7000]", "out 0xd4, eax", "lea ecx, [ebp + 0x6000]", b"\xd8\xf1" * 6, f"mov [{CODE + 1:#x}], ecx", "call edi",
           "sub eax, ecx", "cmp eax, 1", "adc esi, 0", "add eax, ecx", "sub eax, ebp", "sub eax, 0x7000", "cmp eax, 1", "adc esi, 0")
    wait = p.here
    p.emit("in eax, 0xf0", "sub eax, 0x7000", "cmp eax, ebp")
    loop(p, wait)
    p.emit("dec ebp")
    loop(p, top)
    p.check("dma.new", "esi", 200)
    return p.build()


def k5irq():
    """Interrupts at random times while loads, stores and read-modify-writes cross quadwords on the bus."""
    p = program()
    p.idt[0x41] = gate(CODE0, p.own.here, 0x8e)
    p.own.emit("inc dword ptr [0x72000]", "iretd")
    B, N = 0x71000, 250
    for k in range(4):
        p.emit(f"mov dword ptr [{B + 4 * k:#x}], {0x01020304 * (k + 1):#x}")
    p.emit("mov dword ptr [0x72000], 0", f"mov dword ptr [{B + 0x46:#x}], 0")
    p.emit("mov eax, cr0", "or eax, 0x40000000", "mov cr0, eax", "wbinvd")                       # no new cache lines: every access uses the bus
    p.emit("xor ebx, ebx", "xor esi, esi", f"mov ecx, {N}", *out(0xf4, 250), "sti")
    top = p.here
    p.emit(f"mov eax, [{B + 6:#x}]", "add ebx, eax", f"mov eax, [{B + 5:#x}]", "xor esi, eax", f"add dword ptr [{B + 0x46:#x}], 3", f"mov [{B + 0x65:#x}], ecx",
           f"mov eax, [{B + 0x65:#x}]", "add esi, eax", "dec ecx")
    loop(p, top)
    p.emit("cli", *out(0xf4, 0))
    data = b"".join(pack("<I", 0x01020304 * (k + 1)) for k in range(4))
    a, b = (int.from_bytes(data[i:i + 4], "little") for i in (6, 5))
    x = 0
    for c in range(N, 0, -1):
        x = ((x ^ b) + c) & 0xffffffff
    p.check("irq.load", "ebx", a * N & 0xffffffff)
    p.check("irq.store", "esi", x)
    p.check_mem("irq.rmw", B + 0x46, 3 * N)
    p.emit("cmp dword ptr [0x72000], 40", "sbb eax, eax")
    p.check("irq.taken", "eax", 0)
    return p.build()


def k5order():
    """Stores reach the other bus masters in program order, whether they go to the bus or into the cache."""
    p = program()
    p.emit("xor eax, eax", "mov [0xa0100], eax", "mov [0x73000], eax", "mov eax, [0xa0100]", *out(0xd5, 1), "xor ecx, ecx")
    top = p.here
    p.emit("mov edx, [0x73000]", "inc ecx", "mov [0xa0100], ecx", "mov [0x73000], ecx", "mov [0x73004], ecx", "cmp ecx, 2000")
    loop(p, top)
    p.emit("mov eax, [0xa0100]", "sub eax, [0x73000]", "push eax", *out(0xd5, 0), "pop eax")
    p.check("order.last", "eax", 0)
    return p.build()


def k5lock():
    """Locked operands across a cache line or a page: nothing may come between the locked cycles.

    18524C p. 5-73 and 5-93: cached lines are written back and invalidated before the locked
    operation. The bus monitor reports any other cycle inside it, so a fault of the second part
    must also come before the first locked read.
    """
    p = common.System(gdt=(common.descriptor(0, 0x2fff, 0x93, 0x40),))
    p.shared = False
    A, B = 0x300000, 0x301000

    def pte(value):
        p.emit(f"mov dword ptr [{PT + 4 * (B >> 12):#x}], {value:#x}", f"invlpg [{B:#x}]")

    p.emit("cld", f"mov edi, {PT:#x}", "mov eax, 3", "mov ecx, 0x400")
    top = p.here
    p.emit("stosd", "add eax, 0x1000", f"loop {top:#x}")
    p.emit(f"mov dword ptr [{PD:#x}], {PT | 7:#x}", "mov dword ptr [0x2ff8], 0x0f0f0f0f", "mov dword ptr [0x2ffc], 0x1e1e1e1e",
           f"mov eax, {PD:#x}", "mov cr3, eax", "mov eax, 0x10", "mov cr4, eax", "mov eax, 0x80010011", "mov cr0, eax", b"\xeb\x00")
    W0, W1, W2 = 0x11223344, 0x55667788, 0x99aabbcc
    mem = pack("<III", W0, W1, W2)
    regs = ("mov eax, {eax:#x}", "mov edx, {edx:#x}", "mov ebx, 0x0a0b0c0d", "mov ecx, 0x1a1b1c1d")

    def cases(at):
        """Locked instructions on an operand that starts `at` bytes into the three words."""
        old = int.from_bytes(mem[at:at + 4], "little")
        old8 = int.from_bytes(mem[at:at + 8], "little")
        new8 = 0x1a1b1c1d0a0b0c0d
        yield "add", "lock add dword ptr [{m}], ebx", old, 0, 4, old + 0x0a0b0c0d
        yield "xchg", "xchg dword ptr [{m}], ebx", old, 0, 4, 0x0a0b0c0d
        yield "cx.eq", "lock cmpxchg dword ptr [{m}], ebx", old, 0, 4, 0x0a0b0c0d
        yield "cx.ne", "lock cmpxchg dword ptr [{m}], ebx", old ^ 1, 0, 4, old
        yield "cx8.eq", "lock cmpxchg8b qword ptr [{m}]", old8 & 0xffffffff, old8 >> 32, 8, new8
        yield "cx8.ne", "lock cmpxchg8b qword ptr [{m}]", old8 & 0xffffffff, old8 >> 32 ^ 1, 8, old8

    def check(name, base, at, n, value):
        after = bytearray(mem)
        after[at:at + n] = (value & (1 << 8 * n) - 1).to_bytes(n, "little")
        for i in range(3):
            p.check_mem(f"{name}.m{i}", base + 4 * i, int.from_bytes(after[4 * i:4 * i + 4], "little"))

    def fill(base, *order):
        for i in order:                                  # cached, then written: both lines are modified
            p.emit(f"mov eax, [{base + 4 * i:#x}]")
        for i in order:
            p.emit(f"mov dword ptr [{base + 4 * i:#x}], {(W0, W1, W2)[i]:#x}")

    # Across a line; both lines modified, or only the second or first one cached
    for at in (1, 2, 3):
        for name, line, eax, edx, n, value in cases(at):
            base = 0x40f1c if n == 4 else 0x40f18 + 4 * (at & 1)
            fill(base, 0, 1, 2)
            p.emit(*(r.format(eax=eax, edx=edx) for r in regs), line.format(m=hex(base + at)))
            check(f"line{at}.{name}", base, at, n, value)

    # Across a page whose translation is not in the TLB, absent or read-only
    for at in (1, 2, 3, 0):
        for name, line, eax, edx, n, value in cases(at):
            if n == 4 and at == 0:
                continue
            base = A + 0xffc
            fill(base, 0, 1, 2)
            for what, bits, error in (("absent", 0, 2), ("readonly", 1, 3)):
                pte(B | bits)
                p.emit("xor ebp, ebp", "mov cr2, ebp", *(r.format(eax=eax, edx=edx) for r in regs))
                p.fault(f"{what}{at}.{name}", line.format(m=hex(base + at)), 14, error)
                p.emit("mov ebp, cr2")
                p.check(f"{what}{at}.{name}.cr2", "ebp", B)
            pte(B | 3)
            p.emit(*(r.format(eax=eax, edx=edx) for r in regs), line.format(m=hex(base + at)))
            check(f"page{at}.{name}", base, at, n, value)

    # The upper half of the operand beyond the segment limit
    p.emit("mov eax, 0x50", "mov es, ax", "mov eax, 0x1e1e1e1e", "xor edx, edx")
    p.fault("limit.cx8", "lock cmpxchg8b qword ptr es:[0x2ffc]", 13, 0)
    p.check_mem("limit.kept", 0x2ffc, 0x1e1e1e1e)

    # Two 4-Mbyte pages: the second translation may not push the first one out of the TLB.
    p.emit(f"mov dword ptr [{PD + 4:#x}], 0x83", f"mov dword ptr [{PD + 8:#x}], 0x83", f"mov dword ptr [{PD + 12:#x}], 0x83",
           "mov dword ptr [0x3ffffc], 0", "mov dword ptr [0], 0", "mov ecx, 60")
    top = p.here
    p.emit(f"mov eax, {PD:#x}", "mov cr3, eax", "mov eax, [0xc00000]", "test cl, 1", b"\x74\x05", "mov eax, [0x800000]",
           "lock add dword ptr [0x7ffffe], 0x10001", "dec ecx")
    loop(p, top)
    p.check_mem("big.low", 0x3ffffc, 60 << 16)
    p.check_mem("big.high", 0, 60)
    return p.build()
