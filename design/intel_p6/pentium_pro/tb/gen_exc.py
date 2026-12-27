#!/usr/bin/env python3
"""A 32-bit protected-mode program that raises exceptions and handles them.

usage: gen_exc.py SEED OUTPUT [paging] [irq]
Cases in random order, with arithmetic between them, first at privilege level 0
and then at level 3. The handlers return with IRETD; a page fault on a page that
is not present maps it and returns to the same instruction. The expected
vectors, error codes and addresses are worked out here from Intel 242692
chapter 5 and written to 300000h for lockstep.cpp:
  count, then per event {raised, delivered, error code, address pushed}.
Layout as in gen_page.py, with the controls at FFECh (bit 5: CR0.PE).
"""
import random
import struct
import sys

import keystone

seed, out = int(sys.argv[1]), sys.argv[2]
paging = "paging" in sys.argv
irq = "irq" in sys.argv                           # lockstep.cpp raises INTR and NMI at random
rng = random.Random(seed)
ks = keystone.Ks(keystone.KS_ARCH_X86, keystone.KS_MODE_32)

ORG, GDT, IDT, TSS, PSEUDO, VARS, EXPECT = 0x10000, 0x1000, 0x1800, 0x2000, 0x2100, 0x2200, 0x300000
STACK0, STACK3, DATA = 0x60000, 0x58000, 0x40000
PD, PT = 0x200000, 0x201000
RESUME = VARS                                     # where a handler goes on
CODE0, DATA0, CODE3, DATA3, TSEL = 0x08, 0x10, 0x1b, 0x23, 0x28
NVEC = 0x40

mem = bytearray(8 << 20)
code = bytearray()
events = []


def here():
    return ORG + len(code)


def emit(text):
    at = here()
    code.extend(bytes(ks.asm(text, at)[0]))
    return at


def raw(b):
    at = here()
    code.extend(b)
    return at


def later(text):
    """`text` with {} for an address that is not known yet; returns the patch"""
    at = here()
    placeholder = 0x11223344
    emit(text.format(placeholder))
    off = code.index(struct.pack("<I", placeholder), at - ORG)

    def patch(value):
        code[off:off + 4] = struct.pack("<I", value)
    return patch


def desc(base, limit, access, flags):
    return struct.pack("<HHBBBB", limit & 0xffff, base & 0xffff, base >> 16 & 0xff, access, limit >> 16 & 0xf | flags << 4, base >> 24)


GDT_N = 20
mem[GDT:GDT + 8 * GDT_N] = (bytes(8) + desc(0, 0xfffff, 0x9a, 0xc) + desc(0, 0xfffff, 0x92, 0xc) + desc(0, 0xfffff, 0xfa, 0xc)
                            + desc(0, 0xfffff, 0xf3, 0xc) + desc(TSS, 0x67, 0x89, 0)
                            + desc(0x1000, 0xfffff, 0xf2, 0xc)     # 30h: data, level 3, based
                            + desc(0x2000, 0xfffff, 0x92, 0xc)     # 38h: data, level 0, based
                            + desc(0x3000, 0xfffff, 0xf2, 0x4)     # 40h: data, level 3, 16-bit, based
                            + desc(0, 0xfffff, 0x72, 0xc)          # 48h: data, level 3, not present
                            + desc(0, 0xfffff, 0x98, 0xc)          # 50h: code, execute only
                            + desc(0, 0xfffff, 0x9a, 0xc)          # 58h: code, level 0
                            + desc(0, 0xfffff, 0x9e, 0xc)          # 60h: code, conforming
                            + desc(0, 0xfffff, 0xfa, 0xc)          # 68h: code, level 3
                            + desc(0, 0xfffff, 0x92, 0xc)          # 70h: data, level 0, a second stack
                            + desc(0, 0xfffff, 0xf2, 0xc)          # 78h: data, level 3, a second stack
                            + desc(0x40000, 0x13ff, 0xf2, 0x4)     # 80h: data, level 3, 5 Kbytes
                            + desc(0x40000, 0x0fff, 0xf6, 0x4)     # 88h: data, level 3, expand-down: from 1000h
                            + desc(0x40000, 0xfffff, 0xf0, 0xc)    # 90h: data, level 3, read only
                            + desc(0, 0x5ffff, 0xf2, 0x4))         # 98h: data, level 3, a stack up to 5FFFFh
struct.pack_into("<IH", mem, TSS + 4, STACK0, DATA0)
struct.pack_into("<HI", mem, PSEUDO, 8 * GDT_N - 1, GDT)
struct.pack_into("<HI", mem, PSEUDO + 8, NVEC * 8 - 1, IDT)


def gate(v, target, dpl=0, trap=False, present=True):
    access = (0x80 if present else 0) | dpl << 5 | (0xf if trap else 0xe)
    struct.pack_into("<HHBBH", mem, IDT + 8 * v, target & 0xffff, CODE0, 0, access, target >> 16)


emit("jmp 0x10800")
code.extend(bytes(0x800 - len(code)))             # main starts at 10800h; the handlers follow further up

# ----------------------------------------------------------------------
# Handlers, at 12000h. They add what they see into EBX, ECX, EDI.
main = code
code = bytearray()
HANDLERS = 0x12000
ORG = HANDLERS
LOG = VARS + 16                                   # sums of what the handlers see


def handler(has_err):
    """Logs what was pushed and leaves every register as it was"""
    at = here()
    e = 4 if has_err else 0
    emit("push eax")
    if has_err:
        emit(f"mov eax, [esp+4]; add dword ptr [{LOG}], eax; rol dword ptr [{LOG}], 3")
    emit(f"mov eax, [esp+{e + 8}]; add dword ptr [{LOG + 4}], eax; rol dword ptr [{LOG + 4}], 3")     # CS
    emit(f"mov eax, [esp+{e + 12}]; add dword ptr [{LOG + 8}], eax; rol dword ptr [{LOG + 8}], 5")    # EFLAGS, with RF for a fault
    emit(f"pushfd; pop eax; add dword ptr [{LOG + 12}], eax; rol dword ptr [{LOG + 12}], 1")          # IF cleared by an interrupt gate
    emit(f"mov eax, [{GDT + 12}]; add dword ptr [{LOG + 16}], eax; rol dword ptr [{LOG + 16}], 1")    # the code descriptor, accessed by now
    emit("pop eax")
    return at


def back():
    emit("iretd")


common = {}
for v in (0, 6):                                  # faults: go on at RESUME
    common[v] = handler(False)
    emit(f"mov eax, dword ptr [{RESUME}]; mov dword ptr [esp], eax")
    back()
for v in (8, 11, 12, 13):
    common[v] = handler(True)
    emit(f"add esp, 4; mov eax, dword ptr [{RESUME}]; mov dword ptr [esp], eax")
    back()
for v in (3, 0x30, 0x31, 0x32):                   # traps: go on behind the instruction
    common[v] = handler(False)
    back()
# Page fault: map the page, or go on at RESUME for a protection violation
common[14] = handler(True)
emit(f"push eax; mov eax, cr2; add dword ptr [{LOG + 20}], eax; test dword ptr [esp+4], 1")
raw(b"\x0f\x85\0\0\0\0")                        # JNE to the second half
prot = len(code)
emit(f"shr eax, 12; or dword ptr [eax*4+{PT}], 1; mov eax, cr2; invlpg [eax]; pop eax; add esp, 4")
back()
code[prot - 4:prot] = struct.pack("<i", len(code) - prot)
emit(f"pop eax; add esp, 4; mov eax, dword ptr [{RESUME}]; mov dword ptr [esp], eax")
back()
# Hardware interrupts: vectors 20h to 27h, two that are exceptions with an error code
# elsewhere (10, 12), and NMI
for v in [2, 10, 17] + list(range(0x20, 0x28)):
    common[v] = handler(False)
    back()
# End of the program, reached from level 3
common[0x33] = here()
emit("hlt")
handlers = code
code, ORG = main, 0x10000

for v, h in common.items():
    gate(v, h, dpl=3 if v in (3, 0x31, 0x33) else 0, trap=v in (0x32, 0x27) or (v == 0x31 and rng.random() < .5))
gate(0x35, common[0x30], present=False)
for v in range(NVEC, 256):                        # good gates behind the limit
    gate(v, common[0x30], dpl=3)

# ----------------------------------------------------------------------
# Cases


def dtr(n, addr):
    """LGDT (2) or LIDT (3) with a 32-bit operand; the assembler picks the 16-bit form"""
    return bytes([0x0f, 0x01, 0x05 | n << 3]) + struct.pack("<I", addr)


def expect(raised, delivered, err, addr):
    events.append((raised, delivered, err, addr))


def noise():
    for _ in range(rng.randrange(4)):
        r = rng.choice(["eax", "edx", "ebx", "edi", "esi"])
        emit(rng.choice([f"add {r}, {rng.getrandbits(31)}", f"xor {r}, ecx", f"rol {r}, 5", f"adc {r}, edx",
                         f"mov dword ptr [{DATA + 4 * rng.randrange(64)}], {r}", f"add {r}, dword ptr [{DATA + 4 * rng.randrange(64)}]",
                         f"imul {r}, {r}, 77", "stc", "clc", "std", "cld"]))


def resume():
    return later(f"mov dword ptr [{RESUME}], {{}}")


absent = [0x80 + i for i in range(12)]            # pages from 80000h that are mapped on demand
rng.shuffle(absent)


def load(seg, s, user):
    if rng.random() < .5:
        emit(f"mov eax, {s}; mov {seg}, ax")
    else:
        emit(f"push {s}")
        raw({"es": b"\x07", "ds": b"\x1f", "fs": b"\x0f\xa1", "gs": b"\x0f\xa9"}[seg])


def case(kind, user):
    u = 4 if user else 0
    noise()
    if kind == "div":
        p = resume(); emit("xor edx, edx; xor ecx, ecx; mov eax, 5")
        expect(0, 0, 0, emit("div ecx")); p(here())
    elif kind == "ud":
        p = resume(); expect(6, 6, 0, raw(b"\x0f\x0b")); p(here())
    elif kind == "int3":
        emit("nop"); at = raw(b"\xcc"); expect(3, 3, 0, at + 1)
    elif kind == "int":
        at = emit("int 0x31"); expect(0x31, 0x31, 0, at + 2)
    elif kind == "int0":                          # a gate that only level 0 may use
        if user:
            p = resume(); expect(0x30, 13, 0x30 * 8 + 2, emit("int 0x30")); p(here())
        else:
            at = emit("int 0x30"); expect(0x30, 0x30, 0, at + 2)
    elif kind == "limit":                         # beyond the IDT
        v = rng.randrange(NVEC, 256)
        p = resume(); expect(v, 13, v * 8 + 2, emit(f"int {v}")); p(here())
    elif kind == "np":                            # gate not present; the DPL is looked at first
        p = resume(); at = emit("int 0x35")
        expect(0x35, 13 if user else 11, 0x35 * 8 + 2, at)
        p(here())
    elif kind == "cli":
        if user:
            p = resume(); expect(13, 13, 0, emit("cli")); p(here())
            p = resume(); expect(13, 13, 0, emit("sti")); p(here())
        else:
            emit("cli; pushfd; pop eax; add ebx, eax; sti; pushfd; pop eax; add ebx, eax")
    elif kind == "cr":
        if user:
            p = resume()
            expect(13, 13, 0, rng.choice([lambda: emit("mov eax, cr0"), lambda: emit("mov cr3, eax"), lambda: raw(dtr(2, PSEUDO)),
                                          lambda: emit(f"invlpg [{DATA}]")])()); p(here())
        else:
            emit("mov eax, cr0; add ebx, eax; mov eax, cr4; add ebx, eax; mov eax, cr3; mov cr3, eax; add ebx, eax")
            emit(f"mov eax, {rng.getrandbits(32)}; mov cr2, eax; mov edx, cr2; add ebx, edx")
    elif kind == "ltr" and not user:              # a selector outside the GDT
        s = rng.randrange(6, 100) * 8
        p = resume(); emit(f"mov eax, {s}")
        expect(13, 13, s, emit("ltr ax")); p(here())
    elif kind == "df":                            # #NP while delivering #GP
        if not user:
            emit(f"mov byte ptr [{IDT + 13 * 8 + 5}], 0x0e")
            p = resume(); at = emit("int 0x80"); expect(0x80, 8, 0, at); p(here())
            emit(f"mov byte ptr [{IDT + 13 * 8 + 5}], 0x8e")
    elif kind == "accessed" and not user:         # delivery sets the bit again
        emit(f"mov byte ptr [{GDT + 13}], 0x9a")
        at = raw(b"\xcc")
        expect(3, 3, 0, at + 1)
    elif kind == "iret":                          # within the level: IF and IOPL only as allowed
        emit(f"pushfd; pop eax; and eax, {~0x200 & 0xffffffff}; or eax, {rng.choice([0x0d5, 0x801, 0x400, 0])}; push eax; push {CODE3 if user else CODE0}")
        p = later("push {}")
        emit("iretd")
        p(here())
        emit("cld; pushfd; pop eax; add ebx, eax")
        if not user:
            emit("sti")
    elif kind == "remap" and paging and not user:  # a mapping changes under a loaded TLB entry
        a, pte = 0x73000 + 4 * rng.randrange(64), PT + 4 * 0x73
        emit(f"add ebx, dword ptr [{a}]")
        for target in (0x74, 0x73):
            emit(f"mov dword ptr [{pte}], {target << 12 | 0x67}")
            emit(f"invlpg [{a}]" if rng.random() < .7 else "mov eax, cr3; mov cr3, eax")
            emit(f"add ebx, dword ptr [{a}]; rol ebx, 7")
    elif kind == "string":                        # interruptible between its iterations
        emit(f"cld; mov esi, {DATA}; mov edi, {DATA + 0x800}; mov ecx, {rng.randrange(1, 80)}")
        raw(rng.choice([b"\xf3\xa5", b"\xf3\xab", b"\xf3\xa4"]))
    elif kind == "wait" and irq and not user:     # HLT until an interrupt; STI holds them off for one instruction
        emit(rng.choice(["sti; hlt", "cli; nop; nop; sti; hlt", "cli; nop; sti; nop; cli; nop; sti"]))
    elif kind == "masked" and irq and not user:
        emit("cli")
        for _ in range(rng.randrange(3, 12)):
            noise()
        emit(rng.choice(["sti", "sti; cli; sti", "sti; nop"]))
    elif kind == "sreg":                          # loads and stores of the data segment registers
        seg = rng.choice(["es", "fs", "gs", "ds"])
        sels = [0x23, 0x33, 0x43, 0x7b] + ([] if user else [0x30, 0x38, 0x10, 0x70, 0x58, 0x60])
        readonly = (0x58, 0x60)                   # code segments
        if seg != "ds":
            sels += [0, 3]
        else:                                     # the handlers write through DS
            sels = [s for s in sels if s not in readonly]
        s = rng.choice(sels)
        load(seg, s, user)
        emit(f"mov eax, {seg}; add ebx, eax; push {seg}; pop eax; add ebx, eax; mov word ptr [{DATA + 0x100 + 2 * rng.randrange(16)}], {seg}")
        if s not in (0, 3):
            a = DATA - 0x4000 + 4 * rng.randrange(64)     # through the new base
            emit(f"add ebx, dword ptr {seg}:[{a}]" + ("" if s in readonly else f"; mov dword ptr {seg}:[{a + 0x200}], ebx"))
            if s not in readonly:
                emit(f"fnstsw word ptr {seg}:[{a + 0x204}]")
        emit(f"mov ax, {0x23 if seg != 'fs' else rng.choice([0x23, 0x33])}; mov {seg}, ax")
    elif kind == "lxs":                           # LDS and its siblings
        op, seg = rng.choice([(b"\xc4", "es"), (b"\x0f\xb4", "fs"), (b"\x0f\xb5", "gs"), (b"\xc5", "ds"), (b"\x0f\xb2", "ss")])
        ptr = DATA + 0x180 + 8 * rng.randrange(8)
        sel = (0x7b if user else 0x70) if seg == "ss" else rng.choice([0x23, 0x33, 0x43])
        value = STACK3 - 0x1000 if seg == "ss" else rng.getrandbits(32)
        if seg == "ss":                           # LSS ESP, [ptr] onto the second stack, and back
            emit(f"mov edx, esp; mov dword ptr [{ptr}], esp; mov word ptr [{ptr + 4}], {sel}")
            raw(b"\x0f\xb2\x25" + struct.pack("<I", ptr))
            emit(f"push ebx; pop eax; mov ax, {0x23 if user else 0x10}; mov ss, ax")
        else:
            emit(f"mov dword ptr [{ptr}], {value}; mov word ptr [{ptr + 4}], {sel}")
            raw(op + b"\x35" + struct.pack("<I", ptr))   # ..., ESI
            emit(f"add ebx, esi; mov eax, {seg}; add ebx, eax; mov ax, 0x23; mov {seg}, ax")
    elif kind == "stack":                         # MOV SS and POP SS
        sel = 0x7b if user else 0x70
        emit(f"mov eax, {sel}")
        if rng.random() < .5:
            emit("mov ss, ax")
        else:
            emit("push eax")
            raw(b"\x17")                           # POP SS
        emit(f"push ebx; pop eax; mov eax, ss; add ebx, eax; mov ax, {0x23 if user else 0x10}; mov ss, ax")
    elif kind == "badseg":                        # descriptors that may not be loaded
        rpl = 3 if user else 0
        what = rng.choice(["outside", "absent", "priv", "ssnull", "sstype", "ssabsent", "cs", "farjmp", "farabsent", "exec"])
        p = resume()
        if what == "outside":
            s = 8 * rng.randrange(GDT_N, 200) | rpl
            emit(f"mov eax, {s}"); expect(13, 13, s & ~3, emit("mov fs, ax"))
        elif what == "absent":
            emit("mov eax, 0x4b"); expect(11, 11, 0x48, emit("mov es, ax"))
        elif what == "priv" and user:
            emit("mov eax, 0x3b"); expect(13, 13, 0x38, emit("mov gs, ax"))
        elif what == "ssnull":
            emit("xor eax, eax"); expect(13, 13, 0, emit("mov ss, ax"))
        elif what == "sstype":
            s = 0x1b if user else 0x08
            emit(f"mov eax, {s}"); expect(13, 13, s & ~3, emit("mov ss, ax"))
        elif what == "ssabsent" and user:
            emit("mov eax, 0x4b"); expect(12, 12, 0x48, emit("mov ss, ax"))
        elif what == "cs":
            expect(6, 6, 0, raw(b"\x8e\xc8"))        # MOV CS, AX
        elif what == "farjmp":                    # to a data segment
            expect(13, 13, 0x30, here()); raw(b"\xea" + struct.pack("<IH", here(), 0x30 | rpl))
        elif what == "farabsent":
            expect(13, 13, 0x48, here()); raw(b"\xea" + struct.pack("<IH", here(), 0x48 | rpl))
        elif what == "exec":                      # an execute-only segment cannot be read
            emit("mov eax, 0x50"); expect(13, 13, 0x50, emit("mov es, ax"))
        p(here())
    elif kind == "far":                           # far jumps, calls and returns at this level
        other = 0x68 | 3 if user else rng.choice([0x58, 0x60])
        home = 0x1b if user else 0x08
        raw(b"\xea" + struct.pack("<IH", here() + 7, other))
        emit("mov eax, cs; add ebx, eax")
        if rng.random() < .5:
            raw(b"\xea" + struct.pack("<IH", here() + 7, home))
        else:                                     # push the pair and return far
            p = later(f"push {home}; push {{}}")
            raw(b"\xcb")
            p(here())
        emit("mov eax, cs; add ebx, eax")
        # CALL far to a routine that returns with RETF and drops an argument
        p = later("jmp over; over: push {}" if False else "push {}")
        skip = len(code); raw(b"\xeb\x00")
        sub_at = here()
        emit("mov eax, cs; add ebx, eax; add ebx, dword ptr [esp+8]")
        n = rng.choice([4, 0])
        raw(b"\xca" + struct.pack("<H", n) if n else b"\xcb")
        code[skip + 1] = len(code) - skip - 2
        p(rng.getrandbits(31))
        if rng.random() < .5:
            raw(b"\x9a" + struct.pack("<IH", sub_at, rng.choice([home, other])))
        else:
            ptr = DATA + 0x1c0
            emit(f"mov dword ptr [{ptr}], {sub_at}; mov word ptr [{ptr + 4}], {home}")
            raw(b"\xff\x1d" + struct.pack("<I", ptr))   # CALL FAR [ptr]
        if not n:
            emit("add esp, 4")
    elif kind == "lim":                           # outside the segment: 100h marks what Unicorn does not check
        seg = rng.choice(["es", "fs", "gs"])
        rpl = 3 if user else 0

        def fault(vector, text):
            p = resume()
            expect(0x100, vector, 0, emit(text) if isinstance(text, str) else raw(text))
            p(here())
        what = rng.choice(["small", "down", "ro", "null", "cs", "rep", "ss"])
        if what == "small":
            load(seg, 0x80 | rpl, user)
            emit(f"add ebx, dword ptr {seg}:[0x13fc]; mov byte ptr {seg}:[0x13ff], bl")
            fault(13, rng.choice([f"add ebx, dword ptr {seg}:[0x13fd]", f"mov byte ptr {seg}:[0x1400], bl",
                                  f"mov word ptr {seg}:[0x13ff], bx", f"add dword ptr {seg}:[0x2000], ebx"]))
        elif what == "down":
            load(seg, 0x88 | rpl, user)
            emit(f"add ebx, dword ptr {seg}:[0x1000]")
            fault(13, rng.choice([f"mov al, byte ptr {seg}:[0x0fff]", f"mov dword ptr {seg}:[0x0ffe], ebx", f"push dword ptr {seg}:[0x10]"]))
        elif what == "ro":
            load(seg, 0x90 | rpl, user)
            emit(f"add ebx, dword ptr {seg}:[0x100]")
            fault(13, rng.choice([f"mov dword ptr {seg}:[0x100], ebx", f"add dword ptr {seg}:[0x104], ebx", f"pop dword ptr {seg}:[0x108]"]))
        elif what == "null":
            load(seg, 0, user)
            fault(13, rng.choice([f"mov eax, dword ptr {seg}:[{DATA}]", f"mov dword ptr {seg}:[{DATA}], eax"]))
        elif what == "cs":
            fault(13, f"mov dword ptr cs:[{DATA}], eax")
        elif what == "rep":                       # a string instruction that runs out of its segment
            load("es", 0x80 | rpl, user)
            emit(f"cld; mov edi, {0x1400 - 4 * rng.randrange(1, 9)}; mov ecx, 16; xor eax, ebx")
            fault(13, b"\xf3\xab")
            emit("mov ax, 0x23; mov es, ax")
        elif what == "ss" and user:
            emit("mov eax, 0x9b; mov ss, ax")
            emit("push ebx; pop eax; add ebx, dword ptr ss:[0x5fffc]")
            fault(12, rng.choice(["mov eax, dword ptr ss:[0x60000]", "mov dword ptr ss:[0x5fffd], eax", "mov eax, dword ptr [esp + 0x20000]"]))
            emit("mov ax, 0x23; mov ss, ax")
        if seg != "es":
            emit(f"mov ax, 0x23; mov {seg}, ax")
        else:
            emit("mov ax, 0x23; mov es, ax")
    elif kind == "pf" and paging and absent:
        n = absent.pop()
        a = n << 12 | rng.randrange(0, 4000) & ~3
        # at level 0 a push that faults would find no stack for its handler
        op = rng.choice(["load", "store", "rmw", "rep"] + (["push"] if user else []))
        if op == "load":
            expect(14, 14, u, emit(f"add ebx, dword ptr [{a}]"))
        elif op == "store":
            expect(14, 14, u | 2, emit(f"mov dword ptr [{a}], ebx"))
        elif op == "rmw":                         # ASSUMPTION P20: the load faults first
            expect(14, 14, u, emit(f"add dword ptr [{a}], ebx"))
        elif op == "rep":                         # faults in the middle and goes on
            emit(f"cld; mov esi, {DATA}; mov edi, {(n << 12) - 16}; mov ecx, 12")
            before = n - 1
            if before in absent:
                absent.remove(before)
                emit(f"or dword ptr [{PT + 4 * before}], 1")
            elif 0x80 <= before:
                emit(f"or dword ptr [{PT + 4 * before}], 1")
            expect(14, 14, u | 2, raw(b"\xf3\xa5"))
        else:                                     # a push across the boundary into the page
            emit(f"mov edx, esp; mov esp, {(n << 12) + 4096 + 0}")
            expect(14, 14, u | 2, emit("push ebx"))
            emit("pop eax; mov esp, edx")
    elif kind == "prot" and paging:
        if user:                                  # a supervisor page
            p = resume(); expect(14, 14, 5, emit(f"mov eax, dword ptr [{0x70000 + 8}]")); p(here())
            p = resume(); expect(14, 14, 7, emit(f"mov dword ptr [{0x70000 + 12}], eax")); p(here())
        else:                                     # read-only with CR0.WP
            p = resume(); expect(14, 14, 3, emit(f"mov dword ptr [{0x71000 + 4}], eax")); p(here())
    elif kind == "fetch" and paging and absent:   # jump into a page that is not there
        n = absent.pop()
        a = n << 12 | 0x100
        mem[a:a + 1] = b"\xc3"                    # RET
        emit(f"mov eax, {a}")
        emit("call eax")
        expect(14, 14, u, a)


KINDS = ["div", "ud", "int3", "int", "int0", "limit", "np", "cli", "cr", "ltr", "df", "pf", "pf", "pf", "prot", "fetch",
         "accessed", "iret", "remap", "remap",
         "string", "string", "wait", "masked",
         "sreg", "sreg", "sreg", "lim", "lim", "lim", "lxs", "lxs", "stack", "badseg", "badseg", "far", "far"]

# main, at 10800h
emit(f"mov esp, {STACK0}")
emit("xor eax, eax; xor ebx, ebx; xor ecx, ecx; xor edx, edx; xor esi, esi; xor edi, edi; xor ebp, ebp")
raw(dtr(2, PSEUDO)); raw(dtr(3, PSEUDO + 8)); emit(f"mov ax, {TSEL}; ltr ax; xor eax, eax")
if irq:
    emit("sti")
# In every program: the x87 status word goes through a segment with a base
emit(f"mov ax, 0x30; mov gs, ax; xor eax, eax; fnstsw word ptr gs:[{DATA - 0x1000 + 0x1f0}]")
# ... and an execute-only segment cannot be loaded for data
p = resume(); emit("mov eax, 0x50"); expect(13, 13, 0x50, emit("mov es, ax")); p(here())
for _ in range(rng.randrange(8, 20)):
    case(rng.choice(KINDS), False)
# Down to level 3
emit(f"mov ax, 0x38; mov fs, ax; mov ax, 0x30; mov gs, ax")
if rng.random() < .5:
    p = later("push {}".format(DATA3) + "; push " + str(STACK3) + "; push 0x202; push " + str(CODE3) + "; push {}")
    emit("iretd")
else:
    p = later("push {}".format(DATA3) + "; push " + str(STACK3) + "; push " + str(CODE3) + "; push {}")
    raw(b"\xcb")
p(here())
emit("mov eax, fs; add ebx, eax; mov eax, gs; add ebx, eax; mov ax, 0x23; mov fs, ax; mov gs, ax")
for _ in range(rng.randrange(8, 20)):
    case(rng.choice(KINDS), True)
noise()
at = emit("int 0x33")
expect(0x33, 0x33, 0, at + 2)

assert len(code) < 0x2000 and len(handlers) < 0x1000
mem[0x10000:0x10000 + len(code)] = code
mem[HANDLERS:HANDLERS + len(handlers)] = handlers
for base in (DATA, 0x73000, 0x74000):
    for i in range(base, base + 0x200):
        mem[i] = rng.getrandbits(8)

ctl = 32 | (64 if irq else 0)
cr3 = 0
if paging:
    ctl |= 1 | 2
    cr3 = PD
    struct.pack_into("<I", mem, PD, PT | 0x67)
    for n in range(1024):
        v = n << 12 | 0x67                        # present, writable, user, accessed, dirty
        if 0x80 <= n < 0x8c:
            v &= ~1
        if n == 0x70:
            v &= ~4
        if n == 0x71:
            v &= ~2
        struct.pack_into("<I", mem, PT + 4 * n, v)
mem[0xffe0:0xfffc] = struct.pack("<IIIIIII", 0x10000, 32, cr3, ctl, 0, 0, 0)
struct.pack_into("<I", mem, EXPECT, len(events))
for i, e in enumerate(events):
    struct.pack_into("<IIII", mem, EXPECT + 4 + 16 * i, *e)
open(out, "wb").write(mem)
