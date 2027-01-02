#!/usr/bin/env python3
"""Rules of protected mode that QEMU does not check, one by one, with the results the manuals give.

usage: test_segments.py SIMULATOR

Limits and types of segments, room on stacks, errors while an exception is delivered, bits EXT and
"accessed". The rules at random levels that QEMU knows are in test_levels.py. Source: Intel 243191
and 243192 (chapters on protection and interrupts, and the pages of the instructions). Each vector
has a handler of its own with a HLT, at level 0.
"""
import struct
import sys

from test_core import poke, simulate
from test_levels import descriptor, gate

GDT, IDT, TSS, LDT, PDIR, PTAB, STUBS, START = 0x1000, 0x1800, 0x2000, 0x2800, 0x3000, 0x4000, 0x9000, 0xA000
C0, D0, TR, LT, C3, D3, C016, D016, X, Y, Z, C1, D1, CONF = 0x08, 0x10, 0x18, 0x20, 0x2B, 0x33, 0x38, 0x40, 0x50, 0x58, 0x60, 0x69, 0x71, 0x78
UD, DF, TS, NP, STACK, GP, PF, DONE = 6, 8, 10, 11, 12, 13, 14, 0x40
AX, CX, DX, BX, SP, BP, SI, DI = range(8)
STACK0, STACK0_TSS, STACK3 = 0x10F00, 0x11F00, 0x13F00
FLAT = 0xFFFFFFFF
rules = []


def seg(limit, access, big=1, base=0, g=0):
    """`limit` as in the descriptor if g is set"""
    return struct.pack("<HHBBBB", limit & 0xFFFF, base & 0xFFFF, base >> 16 & 0xFF, access, g << 7 | big << 6 | limit >> 16, base >> 24)


def h(text):
    return bytes.fromhex(text)


def d(*v):
    return struct.pack("<%dI" % len(v), *v)


def w(*v):
    return struct.pack("<%dH" % len(v), *v)


def rule(name, code, level=3, gdt=None, idt=None, ldt=None, mem=(), regs=None, paging=False, tss=None, idtl=0x207, gdtl=0x7F, **want):
    """want: v: vector (default: the end), error: its code, ip: of the instruction, cs; frame: SP of the handler;
    regs_, mem_, sel (ES, CS, SS, DS, FS, GS at the end; None: any), cr2, down: shutdown;
    seen: a system flag that must have been set"""
    rules.append((name, code + b"\xcd\x40", level, gdt or {}, idt or {}, ldt or {}, list(mem), regs or {}, paging, tss or {}, idtl, gdtl, want))


def fault(name, code, v, error, at=0, **k):
    rule(name, code, v=v, error=error, ip=START + at, **k)


def image(r):
    name, code, level, gdt, idt, ldt, mem, regs, paging, tss, idtl, gdtl, want = r
    m = bytearray(0x20000)

    def put(a, data):
        m[a:a + len(data)] = data
    table = {C0: descriptor(0, FLAT, 0x9B, 4), D0: descriptor(0, FLAT, 0x93, 4), TR: descriptor(TSS, 0xFF, 0x89, 0), LT: descriptor(LDT, 0x1F, 0x82, 0),
             C3: descriptor(0, FLAT, 0xFB, 4), D3: descriptor(0, FLAT, 0xF3, 4), C016: descriptor(0, 0xFFFF, 0x9B, 0), D016: descriptor(0x10000, 0xFFFF, 0x93, 0),
             C1: descriptor(0, FLAT, 0xBB, 4), D1: descriptor(0, FLAT, 0xB3, 4), CONF: descriptor(0, FLAT, 0x9F, 4)}
    table.update(gdt)
    for s, x in table.items():
        put(GDT + (s & ~7), x)
    for s, x in ldt.items():
        put(LDT + (s & ~7), x)
    for n in range(0x41):
        put(IDT + 8 * n, idt.get(n, gate(C0, STUBS + 16 * n, 0xEE if n == DONE else 0x8E)))
        put(STUBS + 16 * n, b"\xf4")
    put(TSS + 4, d(STACK0_TSS, D0, 0x12F00, D1, 0, 0))
    put(TSS + 0x66, w(0x100))
    for a, x in tss.items():
        put(TSS + a, x)
    for p in range(32):
        put(PTAB + 4 * p, d(p << 12 | 7))
    put(PDIR, d(PTAB | 7))
    put(START, code)
    for a, x in mem:
        put(a, x)
    put(0x8000, h("fa31c08ed8 660f0116f083 660f011ef883 0f20c0 6625ffffff9f 40 0f22c0 66ea00810000 0800"))
    put(0x83F0, struct.pack("<HI", gdtl, GDT))
    put(0x83F8, struct.pack("<HI", idtl, IDT))
    boot = h("b8") + d(D0) + h("8ed0bc") + d(STACK0) + h("b8") + d(LT) + h("0f00d0b8") + d(TR) + h("0f00d8")
    if paging:
        boot += h("b8") + d(PDIR) + h("0f22d80f20c00d") + d(0x80010000) + h("0f22c0eb00")
    if "cr4" in want:
        boot += h("b8") + d(want["cr4"]) + h("0f22e0")
    v86 = level == "v"                                              # V86 mode, CS = 0A00h, SS = 1000h, SP = F000h
    data = {0: D0, 1: D1, 3: D3, "v": D0}[level]
    boot += h("b8") + d(data) + h("8ed88ec08ee08ee8")
    if v86:
        for x in 0x1600, 0x1500, 0x1400, 0x1300, 0x1000, regs.get(SP, 0xF000):
            boot += h("68") + d(x)                                  # GS, FS, DS, ES, SS, ESP
    elif level:
        boot += h("68") + d(data) + h("68") + d(regs.get(SP, STACK3))
    boot += h("68") + d(want.get("flags", 2) | v86 << 17) + h("68") + d({0: C0, 1: C1, 3: C3, "v": START >> 4}[level]) + h("68") + d(0 if v86 else START)
    for i in range(8):
        if i != SP:
            boot += bytes([0xB8 + i]) + d(regs.get(i, 0x1110 * i))
    put(0x8100, boot + b"\xcf")
    return m


def show(v):
    return "%X" % v if isinstance(v, int) else str(v)


def check(r, before, lines):
    name, code, level, gdt, idt, ldt, mem, regs, paging, tss, idtl, gdtl, want = r
    m = bytearray(before)
    for x in lines:
        if x[0] == "m" and int(x[1], 16) < len(m):
            m[int(x[1], 16):int(x[1], 16) + 32] = bytes.fromhex(x[2])
    end = next((x for x in lines if x[0] in ("v", "d", "hang", "limit", "error:")), ["nothing"])
    if want.get("down") or end[0] != "v":
        return None if want.get("down") and end[0] == "d" else "ends with " + end[0]
    n = int(end[1], 16)
    last = [int(x, 16) for x in next(x for x in lines if x[0] == ".")[4:12]]
    system = [[int(y, 16) for y in x[1:]] for x in lines if x[0] == "k"]
    v = want.get("v", DONE)
    if (n - STUBS) >> 4 != v:
        return "vector %X instead of %X" % ((n - STUBS) >> 4, v)
    sp = last[SP] & (0xFFFF if want.get("sp16") else FLAT)
    sp += want.get("stack", 0)
    size = want.get("size", 4)

    def pop(at):
        return int.from_bytes(m[at:at + size], "little")
    got = []
    if want.get("error") is not None:
        got.append(("error code", pop(sp), want["error"]))
        sp += size
    if "ip" in want:
        got.append(("EIP", pop(sp), want["ip"]))
    for i, x in enumerate(want.get("frame", ())):                   # EIP, CS, EFLAGS, ESP, SS, ES, DS, FS, GS
        if x is not None:
            got.append(("frame %d" % i, pop(sp + size * i) & (0xFFFF if i in (1, 4, 5, 6, 7, 8) else FLAT), x))
    if "cs" in want:
        got.append(("CS", pop(sp + size) & 0xFFFF, want["cs"]))
    if "outer" in want:
        got.append(("outer SP", pop(sp + 3 * size), want["outer"]))
        got.append(("outer SS", pop(sp + 4 * size) & 0xFFFF, want["ss"]))
    if v == PF or "cr2" in want:
        cr2 = [int(x[2], 16) for x in lines if x[0] in "xf" and len(x) > 3 and int(x[3], 16) < 8]
        got.append(("CR2", cr2[-1] if cr2 else None, want["cr2"]))
    for i, x in want.get("regs_", {}).items():
        got.append(("register %d" % i, last[i], x))
    if want.get("same", v != DONE):
        got += [("register %d" % i, last[i], regs.get(i, 0x1110 * i)) for i in range(8) if i != SP and i not in want.get("regs_", {}) and i not in want.get("changed", ())]
    if "rf" in want:                                                # instructions that were complete while RF was set
        on, at = False, []
        for x in lines:
            if x[0] == "k":
                on = bool(int(x[1], 16) & 0x10000)
            elif x[0] == "c" and on:
                at.append(int(x[2], 16))
        got.append(("RF", [None if b is None else a for a, b in zip(at, want["rf"])] + at[len(want["rf"]):], want["rf"]))
    if "seen" in want:
        got.append(("system flags", any(x[0] & want["seen"] for x in system), True))
    for i, x in enumerate(want.get("sel", ())):
        if x is not None:
            got.append(("selector %d" % i, system[-1][1 + i], x))
    for a, x in want.get("mem_", ()):
        got.append(("memory %X" % a, m[a:a + len(x)].hex(), x.hex()))
    bad = ["%s %s instead of %s" % (what, show(a), show(b)) for what, a, b in got if a != b]
    return ", ".join(bad) or None


# ---- Limits of data segments ----
DS = h("66b853008ed8")                                              # DS = X, level 3
X3 = X | 3
READ, WRITE, READ4, WRITE4 = h("8a03"), h("8803"), h("8b03"), h("8903")
for title, x, good, bad in (
        ("limit FFFh", seg(0xFFF, 0xF2), (0xFFF, 0), (0x1000, 0x1FFFF, FLAT)),
        ("limit 0", seg(0, 0xF2), (0,), (1,)),
        ("limit in pages", seg(1, 0xF2, g=1), (0x1FFF,), (0x2000,)),
        ("down, limit FFFh", seg(0xFFF, 0xF6), (0x1000, 0x1F000), (0xFFF, 0)),
        ("down, 16 bits", seg(0xFFF, 0xF6, big=0), (0x1000, 0xFFFF), (0xFFF, 0x10000, 0x1F000)),
        ("down, in pages", seg(1, 0xF6, g=1), (0x2000,), (0x1FFF, 0)),
        ("down, FFFFFh pages: nothing", seg(0xFFFFF, 0xF6, g=1), (), (0, 0x5000, FLAT)),
        ("code", seg(0xFFF, 0xFA), (0xFFF,), (0x1000,))):
    for at in good:
        rule("byte at %X: %s" % (at, title), DS + READ, gdt={X3: x}, regs={BX: at}, mem=[(at, b"\x5A")], regs_={AX: 0x5A})
    for at in bad:
        fault("byte at %X: %s" % (at, title), DS + READ, GP, 0, 6, gdt={X3: x}, regs={BX: at}, changed=[AX])
        if not x[5] & 8:
            fault("write at %X: %s" % (at, title), DS + WRITE, GP, 0, 6, gdt={X3: x}, regs={BX: at}, changed=[AX])
rule("dword at the last bytes", DS + READ4, gdt={X3: seg(0xFFF, 0xF2)}, regs={BX: 0xFFC}, mem=[(0xFFC, d(0x12345678))], regs_={AX: 0x12345678})
for at in 0xFFD, 0xFFE, 0xFFF, 0xFFFFFFFD:
    fault("dword at %X" % at, DS + WRITE4, GP, 0, 6, gdt={X3: seg(0xFFF, 0xF2)}, regs={BX: at}, changed=[AX], mem=[(0xFFC, d(7, 7))], mem_=[(0xFFC, d(7, 7))])
fault("dword from above the limit of a segment downwards", DS + READ4, GP, 0, 6, gdt={X3: seg(0xFFF, 0xF6)}, regs={BX: 0xFFE}, changed=[AX])
fault("dword at FFFEh of a 16-bit segment downwards", DS + READ4, GP, 0, 6, gdt={X3: seg(0xFFF, 0xF6, big=0)}, regs={BX: 0xFFFE}, changed=[AX])
rule("base", DS + READ, gdt={X3: seg(0xFFF, 0xF2, base=0x12345)}, regs={BX: 1}, mem=[(0x12346, b"\x77")], regs_={AX: 0x77})
# ---- Types ----
for title, x, code in (("write to read-only data", 0xF0, WRITE), ("write to code", 0xFA, WRITE), ("read and write read-only data", 0xF0, h("0103")),
                       ("INC of read-only data", 0xF0, h("ff03")), ("XCHG with code", 0xFA, h("8703")), ("CMPXCHG with read-only data", 0xF0, h("0fb10b")),
                       ("POP to read-only data", 0xF0, h("8f03")), ("write to read-only data downwards", 0xF4, WRITE)):
    fault(title, DS + code, GP, 0, 6, gdt={X3: seg(0xFFFFF, x, g=1)}, regs={BX: 0x1000}, changed=[AX])
rule("read of read-only data", DS + READ, gdt={X3: seg(0xFFF, 0xF0)}, regs={BX: 8}, mem=[(8, b"\x99")], regs_={AX: 0x99})
fault("write through CS", h("2e8803"), GP, 0, regs={BX: 0x1000})
rule("read through CS", h("2e8a03"), regs={BX: 0x12000}, mem=[(0x12000, b"\x33")], regs_={AX: 0x33})
JMP_X = h("ea07a0000053 00".replace(" ", ""))                       # JMP X:A007h
fault("read through CS without the right", JMP_X + h("2e8a03"), GP, 0, 7, gdt={X3: seg(0xFFFFF, 0xF8, g=1)}, regs={BX: 0x1000}, cs=X3)
fault("null selector: read", h("31c08ed8") + READ, GP, 0, 4, regs={BX: 0x1000}, changed=[AX], sel=(None, None, None, 0))
fault("null selector: write", h("66b803008ec0268803"), GP, 0, 6, regs={BX: 0x1000}, changed=[AX])
fault("null selector: STOS", h("31c08ec0aa"), GP, 0, 4, regs={DI: 0x1000}, changed=[AX])
fault("null selector: LODS", h("31c08ed8ac"), GP, 0, 4, regs={SI: 0x1000}, changed=[AX])
fault("null selector: XLAT", h("31c08ed8d7"), GP, 0, 4, regs={BX: 0x1000}, changed=[AX])
rule("null selector: LEA and INVLPG see no segment", h("31c08ed88d03"), regs={BX: 0x1234}, regs_={AX: 0x1234})
# REP goes on where it stopped
fault("REP STOSB runs into the limit", h("66b853008ec0f3aa"), GP, 0, 6, gdt={X3: seg(0xFFF, 0xF2)}, regs={DI: 0xFFC, CX: 9}, changed=[AX], regs_={DI: 0x1000, CX: 5},
      mem_=[(0xFFC, h("53535353"))])
# ---- Stacks ----
SS = h("66b853008ed0")
for title, x, sp, code in (("push below 0", seg(0xFFF, 0xF2), 2, h("50")), ("push above the limit", seg(0xFFF, 0xF2), 0x1004, h("50")),
                           ("pop above the limit", seg(0xFFF, 0xF2), 0xFFE, h("58")), ("push below a segment downwards", seg(0xFFF, 0xF6), 0x1002, h("50")),
                           ("CALL", seg(0xFFF, 0xF2), 2, h("e800000000")), ("RET", seg(0xFFF, 0xF2), 0xFFD, h("c3")),
                           ("PUSHA", seg(0xFFF, 0xF2), 0x1010, h("60")), ("POPA", seg(0xFFF, 0xF2), 0xFF0, h("61")),
                           ("ENTER", seg(0xFFF, 0xF2), 3, h("c8000000")), ("far RET", seg(0xFFF, 0xF2), 0xFFB, h("cb")), ("IRET", seg(0xFFF, 0xF2), 0xFFA, h("cf"))):
    fault("stack: " + title, SS + code, STACK, 0, 6, gdt={X3: x}, regs={SP: sp}, changed=[AX], outer=sp, ss=X3)
fault("stack: far RET needs six bytes; the selector is null", SS + h("cb"), GP, 0, 6, gdt={X3: seg(0xFFF, 0xF2)}, regs={SP: 0xFFA}, changed=[AX], outer=0xFFA, ss=X3)
rule("stack: push to the start of a segment downwards", SS + h("50"), gdt={X3: seg(0xFFF, 0xF6)}, regs={SP: 0x1004}, mem_=[(0x1000, d(0x53))])
rule("stack: push at the limit", SS + h("50"), gdt={X3: seg(0xFFF, 0xF2)}, regs={SP: 0x1000}, mem_=[(0xFFC, d(0x53))])
fault("stack: address in EBP", SS + h("8b4500"), STACK, 0, 6, gdt={X3: seg(0xFFF, 0xF2)}, regs={BP: 0xFFE}, changed=[AX])
rule("stack: 16 bits, SP wraps, ESP keeps its upper half", SS + h("50"), gdt={X3: seg(0xFFFF, 0xF2, big=0)}, regs={SP: 0x120000}, mem_=[(0xFFFC, d(0x53))], outer=0x12FFFC, ss=X3)
# ---- Loads of segment registers: what is not in the random programs ----
rule("load: accessed", h("66b853008ed8"), gdt={X3: seg(0xFFF, 0xF2)}, mem_=[(GDT + X + 5, b"\xF3")], sel=(None, None, None, X3))
rule("load: accessed, LDT", h("66b80f008ee0"), ldt={0xF: seg(0xFFF, 0xF2)}, mem_=[(LDT + 8 + 5, b"\xF3")], sel=(None, None, None, None, 0xF))
fault("load: not present, not accessed", h("66b853008ed8"), NP, X, 4, gdt={X3: seg(0xFFF, 0x72)}, changed=[AX], mem_=[(GDT + X + 5, b"\x72")])
fault("load: SS not present", h("66b853008ed0"), STACK, X, 4, gdt={X3: seg(0xFFF, 0x72)}, changed=[AX])
fault("load: LES beyond the table keeps the register", h("c403"), GP, 0x80, regs={BX: 0x12000}, mem=[(0x12000, d(0x11223344) + w(0x83))], sel=(D3,))
fault("load: half of a descriptor is beyond the limit", h("66b853008ed8"), GP, X, 4, gdt={X3: seg(0xFFF, 0xF2)}, gdtl=0x56, changed=[AX])
rule("load: the last descriptor of the GDT", h("66b853008ed8"), gdt={X3: seg(0xFFF, 0xF2)}, gdtl=0x57, sel=(None, None, None, X3))
rule("load: last descriptor of the LDT", h("66b81f008ed8"), ldt={0x1F: seg(0xFFF, 0xF2)}, sel=(None, None, None, 0x1F))
fault("load: beyond the LDT", h("66b827008ed8"), GP, 0x24, 4, changed=[AX])
fault("load: LDT without one", h("31c00f00d066b81f008ed8"), GP, 0x1C, 9, level=0, changed=[AX])
# ---- Code ----
for call, what in (("ea", "JMP"), ("9a", "CALL")):
    rule(what + ": accessed", h(call + "07a000005300"), gdt={X3: seg(0xFFFFF, 0xFA, g=1)}, mem_=[(GDT + X + 5, b"\xFB")])
    fault(what + ": beyond the limit", h(call + "07a000005300"), GP, 0, gdt={X3: seg(0xA006, 0xFA)})
    rule(what + ": last byte of the segment, then beyond", h(call + "20a000005300"), gdt={X3: seg(0xA020, 0xFA)}, mem=[(0xA020, h("90cd40"))], v=GP, error=0, ip=0xA021, cs=X3)
fault("instruction over the limit", JMP_X + h("8b83 00000000"), GP, 0, 7, gdt={X3: seg(0xA00B, 0xFA)}, cs=X3)
fault("jump beyond the limit", JMP_X + h("eb70"), GP, 0, 7, gdt={X3: seg(0xA040, 0xFA)}, cs=X3)
fault("conditional jump beyond the limit", JMP_X + h("39c07470"), GP, 0, 9, gdt={X3: seg(0xA040, 0xFA)}, cs=X3)
fault("near CALL beyond the limit pushes nothing", JMP_X + h("e800010000"), GP, 0, 7, gdt={X3: seg(0xA040, 0xFA)}, cs=X3, outer=STACK3, ss=D3)
fault("near RET beyond the limit", JMP_X + h("6800b00000c3"), GP, 0, 12, gdt={X3: seg(0xA040, 0xFA)}, cs=X3, outer=STACK3 - 4, ss=D3)
fault("LOOP beyond the limit keeps ECX", JMP_X + h("e270"), GP, 0, 7, gdt={X3: seg(0xA040, 0xFA)}, cs=X3)
rule("jump over the limit that is not taken", JMP_X + h("39c07570"), gdt={X3: seg(0xA040, 0xFA)})
rule("code with 16 bits", h("ea07a000005300") + h("b83412 0fb7c0".replace(" ", "")), gdt={X3: seg(0xFFFF, 0xFA, big=0)}, regs_={AX: 0x1234})
rule("the base of code", h("ea000000005300"), gdt={X3: seg(0xFFFF, 0xFA, base=0x12340)}, mem=[(0x12340, h("b801000000cd40"))], regs_={AX: 1}, ip=7, cs=X3)
# ---- Gates ----
CALLX = h("9a000000005300")
fault("call gate: beyond the limit", CALLX, GP, 0, gdt={X3: gate(Y, 0xB001, 0xEC), Y: seg(0xB000, 0x9A)})
fault("call gate, same level: beyond the limit", CALLX, GP, 0, gdt={X3: gate(Y, 0xB001, 0xEC), Y: seg(0xB000, 0xFA)})
fault("JMP to a gate: beyond the limit", h("ea000000005300"), GP, 0, gdt={X3: gate(Y, 0xB001, 0xEC), Y: seg(0xB000, 0xFA)})
fault("JMP to a gate: code not present", h("ea000000005300"), NP, Y, gdt={X3: gate(Y, 0xB001, 0xEC), Y: seg(0xFFFF, 0x7A)})
fault("call gate not present", CALLX, NP, X, gdt={X3: gate(C0, 0xB000, 0x6C)})
rule("call gate: accessed code and stack", CALLX, gdt={X3: gate(Y, 0xB000, 0xEC, 1), Y: seg(0xFFFF, 0xBA), Z: seg(0xFFFFF, 0xB2, g=1)}, tss={12: d(0x12F00, Z | 1)},
     mem=[(0xB000, h("cd40"))], idt={DONE: gate(C0, STUBS + 16 * DONE, 0xEE)}, mem_=[(GDT + Y + 5, b"\xBB"), (GDT + Z + 5, b"\xB3"), (0x12F00 - 20, d(START + 7, C3, 0, STACK3, D3))],
     cs=Y | 1, outer=0x12F00 - 20, ss=Z | 1)
for n, words, error in (0, 16, None), (0, 15, STACK), (2, 24, None), (2, 23, STACK):
    k = dict(gdt={X3: gate(C1 & ~3, 0xB000, 0xEC, n), Z: seg(0xFFF, 0xB3)}, tss={12: d(words, Z | 1)}, mem=[(0xB000, h("cd40"))])
    if error:
        fault("call gate: room for %d bytes, %d parameters" % (words, n), CALLX, error, 0, **k)
    else:
        rule("call gate: room for %d bytes, %d parameters" % (words, n), CALLX, outer=0, ss=Z | 1, **k)
fault("call gate: parameters beyond the old stack", SS + h("9a000000005b00"), STACK, 0, 6, gdt={X3: seg(0xFFF, 0xF2), Y: gate(C0, 0xB000, 0xEC, 2)}, regs={SP: 0xFFC}, changed=[AX],
      outer=0xFFC, ss=X3)
rule("call gate: SP = 0 on a 16-bit stack", CALLX, gdt={X3: gate(C1 & ~3, 0xB000, 0xEC), Z: seg(0xFFFF, 0xB3, big=0)}, tss={12: d(0, Z | 1)}, mem=[(0xB000, h("cd40"))],
     mem_=[(0xFFF0, d(START + 7, C3, STACK3, D3))])
rule("INT: SP = 0 on a 16-bit stack", h("cd20"), idt={0x20: gate(C1 & ~3, 0xB000, 0xEE)}, gdt={Z: seg(0xFFFF, 0xB3, big=0)}, tss={12: d(0x70000, Z | 1)}, mem=[(0xB000, h("cd40"))],
     mem_=[(0xFFEC, d(START + 2, C3))])
# The size of the stack counts from the next instruction on, however it changes
for title, first in ("MOV", "588ed0"), ("POP", "17"), ("LSS", "580fb223"):
    for follow, size in ("50", 4), ("6650", 2), ("9050", 4), ("e800000000", 4), ("ff33", 4), ("60", 32), ("c8000000", 4):
        code = "66b85300 bc00000100 50" + first
        rule("%s SS to 16 bits, then %s" % (title, follow), h(code + follow), gdt={X3: seg(0xFFFF, 0xF2, big=0)}, regs={BX: 0x12000}, mem=[(0x12000, d(0x10000, X3))], outer=0x20000 - size, ss=X3)
        if title == "LSS":
            rule("LSS to 32 bits, then %s" % follow, h("66b85300 8ed0 bc00000100 0fb223" + follow), gdt={X3: seg(0xFFFF, 0xF2, big=0)}, regs={BX: 0x12000}, mem=[(0x12000, d(0x10000, D3))],
                 outer=0x10000 - size, ss=D3)
for limit, error in (0x13, None), (0x12, TS):
    k = dict(gdt={X3: gate(C1 & ~3, 0xB000, 0xEC), TR: descriptor(TSS, limit, 0x89, 0)}, mem=[(0xB000, h("cd40"))])
    if error:
        fault("call gate: TSS too short by one", CALLX, TS, TR, **k)
    else:
        rule("call gate: TSS just long enough", CALLX, outer=0x12F00 - 16, ss=D1, **k)
# A return to an outer level: more privileged data are gone, conforming code and what the level may use stay
LOADS = h("66b878008ed8 66b810008ec0 66b833008ee0 66b861008ee8")
for iret in (0, 1):
    code = LOADS + h("6a33 68003f0100") + h("6a02") * iret + h("6a2b") + b"\x68" + d(START + len(LOADS) + 16 + 2 * iret - 1) + h("cf" if iret else "cb")
    code += b"\x90"
    rule("return to an outer level by %s: DS to GS" % ("IRET" if iret else "RETF"), code, level=0, gdt={Z: seg(0xFFFF, 0xBA)}, sel=(0, None, None, CONF, D3, 0))
    # A null selector keeps its RPL until then; "not valid for the outer level" (486 manual, RET) includes it
    null = h("66b803008ee0 66b802008ee8")
    code = null + h("6a33 68003f0100") + h("6a02") * iret + h("6a2b") + b"\x68" + d(START + len(null) + 15 + 2 * iret) + h("cf" if iret else "cb")
    rule("return to an outer level by %s: null selectors" % ("IRET" if iret else "RETF"), code, level=0, sel=(None, None, None, None, 0, 0))
rule("null selectors keep their RPL", h("66b803008ee0 66b802008ee8"), level=0, sel=(None, None, None, None, 3, 2))
# ---- Interrupts ----
fault("INT: beyond the limit of the handler's segment", h("cd20"), GP, 0, idt={0x20: gate(Y, 0xB001, 0xEE)}, gdt={Y: seg(0xB000, 0x9A)})
SHOW = [(0xB000, h("9c58cd40"))]                                    # a handler that brings its flags to EAX
for title, kind, there in ("interrupt", 0xEE, 0x240002), ("trap", 0xEF, 0x240002):
    rule("INT: NT and TF of the handler, %s gate" % title, h("68024124009dcd20"), idt={0x20: gate(C0, 0xB000, kind)}, mem=SHOW, regs_={AX: there},
         mem_=[(STACK0_TSS - 20, d(START + 8, C3, 0x244102))])
rule("IRETD: RF comes from the frame", h("6802000100 6a2b 680da00000 cf"), seen=0x10000)
fault("INT: DPL of the gate", h("cd20"), GP, 0x102)
fault("INT: the last gate is cut", h("cd21"), GP, 0x10A, idt={0x21: gate(C0, 0xB000, 0xEE)}, idtl=0x10E)
fault("INT: gate not present", h("cd20"), NP, 0x102, idt={0x20: gate(C0, 0xB000, 0x6E)})
fault("INT: code not present", h("cd20"), NP, Y, idt={0x20: gate(Y, 0xB000, 0xEE)}, gdt={Y: seg(0xFFFF, 0x1A)})
fault("INT: no gate", h("cd20"), GP, 0x102, idt={0x20: seg(0xFFFF, 0xF2)})
fault("INT: call gate", h("cd20"), GP, 0x102, idt={0x20: gate(C0, 0xB000, 0xEC)})
rule("INT: accessed code and stack", h("cd20"), idt={0x20: gate(Y, 0xB000, 0xEE)}, gdt={Y: seg(0xFFFF, 0x9A), Z: seg(0xFFFFF, 0x92, g=1)}, tss={8: d(Z)}, mem=[(0xB000, h("cd40"))],
     mem_=[(GDT + Y + 5, b"\x9B"), (GDT + Z + 5, b"\x93")])
for room, error in (20, None), (19, STACK):
    k = dict(idt={0x20: gate(C1 & ~3, 0xB000, 0xEE)}, gdt={Z: seg(0xFFF, 0xB3)}, tss={12: d(room, Z | 1)}, mem=[(0xB000, h("cd40"))])
    if error:
        fault("INT: room for 19 bytes", h("cd20"), STACK, 0, **k)
    else:
        rule("INT: room for 20 bytes", h("cd20"), outer=0, ss=Z | 1, **k)
fault("INT at level 0: no room", SS.replace(b"\x53", b"\x50") + h("bc0a000000cd20"), DF, 0, 11, level=0, gdt={X: seg(0xFFF, 0x93)}, down=True)
# Errors on the way to a handler: bit EXT, and which pairs make a double fault
TYPE, GONE = seg(0xFFFF, 0x92), gate(C0, 0xB000, 0x0E)
UD2, DIV = h("0f0b"), h("31c9f7f1")
rule("#UD, no gate: #GP with EXT", UD2, idt={UD: TYPE}, v=GP, error=0x33, ip=START, cs=C3)
rule("#UD, gate not present: #NP with EXT", UD2, idt={UD: GONE}, v=NP, error=0x33, ip=START)
rule("#UD, code not present: #NP with EXT", UD2, idt={UD: gate(Y, 0xB000, 0x8E)}, gdt={Y: seg(0xFFFF, 0x1A)}, v=NP, error=Y | 1, ip=START)
rule("#UD, null selector: #GP with EXT", UD2, idt={UD: gate(0, 0xB000, 0x8E)}, v=GP, error=1, ip=START)
rule("#UD, beyond the limit of the code: #GP with EXT", UD2, idt={UD: gate(Y, 0xB001, 0x8E)}, gdt={Y: seg(0xB000, 0x9A)}, v=GP, error=1, ip=START)
rule("#DE, gate not present: #DF", DIV, idt={0: GONE}, v=DF, error=0, ip=START + 2, changed=[CX])
rule("#GP, no gate: #DF", h("f4"), idt={GP: TYPE}, v=DF, error=0, ip=START)
rule("#NP, no gate: #DF", h("66b853008ed8"), gdt={X3: seg(0xFFF, 0x72)}, idt={NP: TYPE}, v=DF, error=0, ip=START + 4, changed=[AX])
rule("#SS, gate not present: #DF", h("36a100000100"), gdt={D3: seg(0xFFFF, 0xF3)}, idt={STACK: GONE}, v=DF, error=0, ip=START)
rule("#TS, gate not present: #DF", CALLX, gdt={X3: gate(C1 & ~3, 0xB000, 0xEC)}, tss={12: d(0, 0)}, idt={TS: GONE}, v=DF, error=0, ip=START)
rule("#TS", CALLX, gdt={X3: gate(C1 & ~3, 0xB000, 0xEC)}, tss={12: d(0, 0)}, v=TS, error=0, ip=START)
# A pair of instructions that were decoded together; the first pass brings them into the cache. The first or the
# second one faults, and then its delivery does
for pad in range(4):
    for title, pair, at in ("first", h("8a1741"), 0), ("second", h("418a17"), 1), ("second, a push", h("41ff37"), 1):
        for gone in (0, 1):
            rule("pair: fault of the %s, %d bytes before, %s" % (title, pad, "#DF" if gone else "#GP"), DS + b"\x90" * pad + pair + h("bf00200000") + bytes([0xEB, 256 - 7 - len(pair)]),
                 gdt={X3: seg(0xFFF, 0xF2)}, regs={DI: 0x800, CX: 0, SP: STACK3}, idt={GP: GONE} if gone else {}, v=DF if gone else GP, error=0, ip=START + 6 + pad + at,
                 changed=[AX, BX, DX, DI], regs_={CX: 1 + at})
    # The handler's own accesses fault, in each position of a group of operations
    for title, pair, at in ("first", h("8a1741"), 0), ("second", h("418a17"), 1):
        for room in range(4, 24, 4):
            rule("pair: fault of the %s, %d bytes before, %d bytes of room" % (title, pad, room), DS + b"\x90" * pad + pair + h("bf00200000") + bytes([0xEB, 256 - 7 - len(pair)]),
                 gdt={X3: seg(0xFFF, 0xF2), Z: seg(0xFFF, 0xB3)}, tss={12: d(room, Z | 1)}, regs={DI: 0x800, CX: 0}, idt={GP: gate(C1 & ~3, 0xB000, 0x8E)}, v=DF, error=0, ip=START + 6 + pad + at,
                 changed=[AX, BX, DX, DI], regs_={CX: 1 + at})
rule("#DF, no gate: shutdown", h("f4"), idt={GP: TYPE, DF: TYPE}, down=True)
rule("INT with an error, then an error: #DF", h("cd20"), idt={GP: GONE}, v=DF, error=0, ip=START)
AWAY = [(PTAB + 4 * 0x1C, d(0x1C007 & ~1))]                         # page 1C000h is not there
rule("#PF", h("a100c00100"), paging=True, mem=AWAY, v=PF, error=4, ip=START, cr2=0x1C000)
for at in 0x1BFFA, 0x1BFFB, 0x1BFFC, 0x1BFFE, 0x1BFFF:           # nothing is written before the fault
    for op, name in ("0f0103", "SGDT"), ("0f010b", "SIDT"):
        if at > 0x1BFFA:
            rule("#PF, %s at %X" % (name, at), h("b800000000") + h(op), paging=True, regs={BX: at}, mem=AWAY + [(at, bytes(0x1C000 - at))], v=PF, error=6, cr2=0x1C000,
                 changed=[AX], mem_=[(at, bytes(0x1C000 - at))])
rule("#PF, gate not present: #DF", h("a100c00100"), paging=True, mem=AWAY, idt={PF: GONE}, v=DF, error=0, ip=START, cr2=0x1C000)
rule("#PF, then #PF: #DF", h("a100c00100"), paging=True, mem=AWAY, idt={PF: gate(C1 & ~3, 0xB000, 0x8E)}, tss={12: d(0x1C800, D1)}, v=DF, error=0, ip=START, cr2=0x1C7FC)
rule("#UD, then #PF", UD2, paging=True, mem=AWAY, idt={UD: gate(C1 & ~3, 0xB000, 0x8E)}, tss={12: d(0x1C800, D1)}, v=PF, error=2, ip=START, cr2=0x1C7FC)
rule("#DE, then #PF: one after the other", DIV, paging=True, mem=AWAY, idt={0: gate(C1 & ~3, 0xB000, 0x8E)}, tss={12: d(0x1C800, D1)}, v=PF, error=2, ip=START + 2, cr2=0x1C7FC, changed=[CX])
# ---- Task register and LDT ----
AX_ = h("66b85000")
for name, op, good, busy in ("LLDT", "0f00d0", 0x82, 0x82), ("LTR", "0f00d8", 0x89, 0x8B), ("LTR of 16 bits", "0f00d8", 0x81, 0x83):
    rule(name, AX_ + h(op + ("0f00c1" if name == "LLDT" else "0f00c9")), level=0, gdt={X: descriptor(0x2800, 0xFF, good, 0)}, regs_={CX: X}, mem_=[(GDT + X + 5, bytes([busy]))])
    fault(name + " not present", AX_ + h(op), NP, X, 4, level=0, gdt={X: descriptor(0x2800, 0xFF, good & 0x7F, 0)}, changed=[AX])
    fault(name + " in the LDT", h("66b80c00") + h(op), GP, 0xC, 4, level=0, ldt={0xC: descriptor(0x2800, 0xFF, good, 0)}, changed=[AX])
    fault(name + " beyond the limit", h("66b88000") + h(op), GP, 0x80, 4, level=0, changed=[AX])
    fault(name + " at level 1", AX_ + h(op), GP, 0, 4, level=1, gdt={X: descriptor(0x2800, 0xFF, good, 0)}, changed=[AX])
for access in range(0x80, 0xA0):
    for name, op, types in ("LLDT", "0f00d0", (0x82,)), ("LTR", "0f00d8", (0x81, 0x89)):
        if access not in types:
            fault("%s of access %02X" % (name, access), AX_ + h(op), GP, X, 4, level=0, gdt={X: descriptor(0x2800, 0xFF, access, 0)}, changed=[AX])
fault("LTR of 0", h("66b803000f00d8"), GP, 0, 4, level=0, changed=[AX])
rule("LLDT of 0", h("66b803000f00d0 0f00c1 66b80c00 0f02d8 0f95c3"), level=0, ldt={0xC: seg(0xFFFF, 0x92)}, regs_={CX: 3, BX: 0x3301})
fault("LLDT of 0, then a selector of the LDT", h("66b800000f00d066b80c008ed8"), GP, 0xC, 11, level=0, changed=[AX])
for limit in 0x60, 0x65, 0x66, 0x67, 0x100, 0x101:
    k = dict(gdt={TR: descriptor(TSS, limit, 0x89, 0)}, regs={DX: 0})
    if limit < 0x101:
        fault("IN: task state segment with limit %X" % limit, h("ec"), GP, 0, **k)
    else:
        rule("IN: task state segment with limit %X" % limit, h("ec"), **k)
# ---- LAR and LSL: every type ----
for access in range(0x80, 0xA0):
    x = struct.pack("<HHBBBB", 0x1234, 0x5678, 0x9A, access, 0xD5, 0xBC)
    known = access & 0x10 or access & 15 in (1, 2, 3, 4, 5, 9, 11, 12)
    limit = access & 0x10 or access & 15 in (1, 2, 3, 9, 11)
    for op, ok, value in ("02", known, 0x00D5009A & 0xF00000 | access << 8), ("03", limit, 0x51234FFF):
        rule("%s of access %02X" % ("LAR" if op == "02" else "LSL", access), h("66b85000 0f%sd8 0f94c1 0fb6c9" % op), level=0, gdt={X: x}, regs_={BX: value if ok else 0x3330, CX: int(bool(ok))})
for text, name in ("0f02d8", "LAR"), ("0f03d8", "LSL"), ("0f00e0", "VERR"), ("0f00e8", "VERW"):
    for sel, where in (0x83, "beyond the GDT"), (0x27, "beyond the LDT"), (3, "null"), (LT, "of the LDT"):
        ok = sel == LT and name in ("LAR", "LSL")
        rule("%s of a selector %s" % (name, where), h("30c9 66b8") + w(sel) + h(text) + h("0f94c1"), level=0, regs_={CX: 0x1100 | ok, BX: (0x8200 if name == "LAR" else 0x1F) if ok else 0x3330})
rule("LSL in bytes", h("66b85000 0f03d8"), level=0, gdt={X: seg(0xFEDCB, 0x92)}, regs_={BX: 0xFEDCB})
rule("LAR with 16 bits", h("66b85000 660f02d8"), level=0, gdt={X: seg(0xFEDCB, 0x92)}, regs_={BX: 0x9200})


def main(rules=rules, title="segments"):
    images = [image(r) for r in rules]
    out, _ = simulate(["P%x %x 8000 200 0 0 0\nR0 0 0 0 0 0 0 0 0\nS0 0 0 0 0 0 0 0 0 0 0 0\nX2 0 3FF\n" % (0x3000000 | (0x40 if i % 2 else 0), i) + poke([(0, m)]) + "E\n"
                       for i, m in enumerate(images)])
    wrong = 0
    for r, m, lines in zip(rules, images, out):
        message = check(r, m, lines)
        if message:
            wrong += 1
            print("%s: %s: %s" % (title, r[0], message))
    print("%s: %d rules, %d wrong" % (title, len(rules), wrong))
    print("FAIL" if wrong else "PASS")
    return int(bool(wrong))


if __name__ == "__main__":
    sys.exit(main())
