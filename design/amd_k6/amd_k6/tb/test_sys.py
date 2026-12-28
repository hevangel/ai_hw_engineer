#!/usr/bin/env python3
"""Rules of real mode and of the system instructions, one by one, with the results the manuals give.

usage: test_sys.py SIMULATOR

Sources: Intel 243191/243192 (80386 to Pentium programmer's reference: instructions, real mode
exceptions) and the K6 data sheet (DS). Every interrupt has a handler of its own with a HLT, so
the address of the HLT tells which one was reached.
"""
import os
import struct
import sys

from test_core import FILL, HLT, poke, simulate
from test_exec import pack, unpack

BUS, REAL, HANDLERS = 0x20, 0x1000000, 0x2000000
CS, DS, ES, SS, FS, GS = 0x20000, 0x40000, 0x60000, 0x80000, 0xA0000, 0xC0000
BASES = [ES, CS, SS, DS, FS, GS]
IDT, HANDLER, START = 0x1000, 0x8000, 0x4000
AX, CX, DX, BX, SP, BP, SI, DI = range(8)
SHUTDOWN, FLUSH, WRITEBACK = "z 1 0", "z 2 0", "z 8 0"       # DS table 24: BE# FEh, FDh, F7h
DE, UD, DF_, GP, STACK, BR, OF_ = 0, 6, 8, 13, 12, 5, 4
IF, TF = 0x200, 0x100
rules = []


def h(text):
    return bytes.fromhex(text)


def word(*v):
    return struct.pack("<%dH" % len(v), *v)


def dword(v):
    return struct.pack("<I", v)


def rule(name, code, regs=None, memory=(), start=START, efl=2, limit=0x3FF, **want):
    """regs, memory: before; regs_, mem, sp, k (system flags): afterwards; bus: cycles of the kinds in
    `only`; vector: the handler that was reached, ip: the pushed address; stop: address of the last HLT"""
    r = [0x11110000 + 0x100 * i for i in range(8)]
    r[AX] = 0x11110000
    r[SP] = 0x7000
    for i, v in (regs or {}).items():
        r[i] = v
    rules.append((name, code, r, list(memory), start, efl, limit, want))


def fault(name, code, vector, at=START, regs=None, **k):
    """The fault leaves the registers alone, except SP; the return address is that of the instruction."""
    rule(name, code, regs, vector=vector, ip=at, same=True, **k)


# ---- Segment limits: FFFFh ----
# at the last bytes
rule("limit: byte at FFFFh", h("8a07"), {BX: 0xFFFF}, regs_={AX: 0x11110000 | FILL[DS + 0xFFFF]})
rule("limit: word at FFFEh", h("8b07"), {BX: 0xFFFE}, regs_={AX: 0x11110000 | FILL[DS + 0xFFFE] | FILL[DS + 0xFFFF] << 8})
for text, name in ("8b07", "read"), ("8907", "write"), ("0107", "read and write"), ("f7 27", "MUL"), ("ff37", "PUSH m"), \
        ("ff27", "JMP m"), ("ff17", "CALL m"), ("8f07", "POP m"), ("8e07", "MOV ES, m"), ("6907 0100", "IMUL"), ("8707", "XCHG"), \
        ("d127", "SHL"), ("0fb107", "CMPXCHG"), ("0fc107", "XADD"), ("0fbb07", "BTC"), ("8507", "TEST"), ("a5", "MOVS from"):
    fault("limit: %s of a word at FFFFh" % name, h(text), GP, regs={BX: 0xFFFF, AX: 0, SI: 0xFFFF})
fault("limit: MOVS to FFFFh", h("a5"), GP, regs={DI: 0xFFFF})
for at in 0xFFFD, 0xFFFE, 0xFFFF:
    fault("limit: dword at %X" % at, h("668b07"), GP, regs={BX: at})
for at in 0xFFFC, 0xFFFD, 0xFFFF:
    fault("limit: LES at %X" % at + ("" if at > 0xFFFC else " with 32 bits"), h("66" * (at == 0xFFFC) + "c407"), GP, regs={BX: at})
for at in 0xFFF9, 0xFFFC, 0xFFFF:
    fault("limit: CMPXCHG8B at %X" % at, h("0fc70f"), GP, regs={BX: at})
for at in 0xFFFB, 0xFFFE, 0xFFFF:
    fault("limit: LGDT at %X" % at, h("0f0117"), GP, regs={BX: at})
    fault("limit: SIDT at %X" % at, h("0f010f"), GP, regs={BX: at})
    fault("limit: SGDT at %X" % at, h("0f0107"), GP, regs={BX: at})
fault("limit: BOUND, second word", h("6207"), GP, regs={BX: 0xFFFE, AX: 0})
fault("limit: 32-bit address beyond 64 Kbytes", h("678a03"), GP, regs={BX: 0x10000})
for at in 0xFFFFFFFD, 0xFFFFFFFE, 0xFFFFFFFF:
    fault("limit: dword at %X" % at, h("66678b03"), GP, regs={BX: at})
fault("limit: 32-bit address of the stack", h("678a4500"), STACK, regs={BP: 0x10000})
fault("limit: word at BP = FFFFh", h("8b4600"), STACK, regs={BP: 0xFFFF})
fault("limit: SS prefix", h("368b07"), STACK, regs={BX: 0xFFFF})
fault("limit: DS prefix with BP", h("3e8b4600"), GP, regs={BP: 0xFFFF})
rule("limit: address wraps at 64 Kbytes", h("8b4702"), {BX: 0xFFFF}, regs_={AX: 0x11110000 | FILL[DS + 1] | FILL[DS + 2] << 8})
# ---- The stack ----
fault("stack: POP at FFFFh", h("58"), STACK, regs={SP: 0xFFFF}, sp=0xFFF9)
rule("stack: SP wraps in PUSH", h("50"), {SP: 0}, regs_={SP: 0xFFFE}, mem=[(SS + 0xFFFE, word(0))])
rule("stack: SP wraps in POP", h("58"), {SP: 0xFFFE}, regs_={SP: 0, AX: 0x11110000 | FILL[SS + 0xFFFE] | FILL[SS + 0xFFFF] << 8})
rule("stack: the upper half of ESP stays", h("50"), {SP: 0x12340000}, regs_={SP: 0x1234FFFE})
# A fault that cannot be delivered: neither can the double fault
for at in 1, 3, 5:
    rule("stack: PUSH and INT with SP = %d shut down" % at, (h("50") if at == 1 else b"") + h("cd40"), {SP: at}, bus=[SHUTDOWN])
rule("stack: PUSH ESP and SP", h("5466 54"), mem=[(SS + 0x6FFA, dword(0x6FFE) + word(0x7000))])
rule("stack: POP SP", h("5c"), regs_={SP: FILL[SS + 0x7000] | FILL[SS + 0x7001] << 8})
rule("stack: POP m uses the new SP", h("67668f0424"), memory=[(SS + 0x7000, dword(0xCAFE1234))], mem=[(SS + 0x7004, dword(0xCAFE1234))], regs_={SP: 0x7004})
# ---- Interrupts ----
rule("INT: frame, IF and TF", h("cd40"), efl=0x7202, vector=0x40, ip=START + 2, sp=0x6FFA, mem=[(SS + 0x6FFA, word(START + 2, CS >> 4, 0x7202))], k=0x7000)
rule("INT 3", h("cc"), vector=3, ip=START + 1)
rule("INTO with OF", h("b07f0401ce"), vector=OF_, ip=START + 5)
rule("INTO without OF", h("30c0ce"))
rule("INT1, ICEBP", h("f1"), vector=1, ip=START + 1)
rule("IRET: the flags of the frame", h("cf"), efl=2, memory=[(SS + 0x7000, word(0x5000, CS >> 4, 0x7E97)), (CS + 0x5000, HLT)], stop=0x5000, k=0x7600, flags=0x897, sp=0x7006)
rule("IRETD: AC and ID", h("66cf"), memory=[(SS + 0x7000, dword(0x5000) + dword(CS >> 4) + dword(0x240002)), (CS + 0x5000, HLT)], stop=0x5000, k=0x240000, sp=0x700C)
rule("IRETD: VM, VIF, VIP do not change", h("66cf"), memory=[(SS + 0x7000, dword(0x5000) + dword(CS >> 4) + dword(0x1A0002)), (CS + 0x5000, HLT)], stop=0x5000, k=0)
fault("IRETD to 10000h", h("66cf"), GP, memory=[(SS + 0x7000, dword(0x10000) + dword(CS >> 4) + dword(2))])
rule("POPF: IOPL, IF, NT", h("6800729d"), k=0x7200)
rule("POPF: 16 bits keep AC and ID", h("6668020024 00669d6a029d".replace(" ", "")), k=0x240000)
rule("POPFD: VIF, VIP, VM and RF do not change", h("666802001b00669d"), k=0)
rule("PUSHFD: RF and VM are 0", h("669c6658"), efl=0x240002, regs_={AX: 0x240002})
for limit, code, vector in (0x103, "cd40", 0x40), (0x102, "cd40", GP), (0x37, "cd40", GP), (0x36, "cd40", DF_), (0x23, "cd40", DF_), (0x1B, "0f0b", UD), (0x1A, "0f0b", None):
    if vector is None:                                          # nor #GP, nor #DF
        rule("IDT limit %X: %s" % (limit, code), h(code), limit=limit, bus=[SHUTDOWN])
    elif limit < 0x103:
        fault("IDT limit %X: %s" % (limit, code), h(code), vector, limit=limit)
    else:
        rule("IDT limit %X: %s" % (limit, code), h(code), limit=limit, vector=vector, ip=START + 2)
rule("IDT elsewhere", h("0f011e0030cd40"), memory=[(DS + 0x3000, word(0x1FF) + dword(0x35000)), (0x35100, word(0x6000, CS >> 4)), (CS + 0x6000, HLT)],
     stop=0x6000)
rule("LIDT: the limit", h("0f011e0030 0f010e1030 cd40"), memory=[(DS + 0x3000, word(0x3F) + dword(IDT))], vector=GP, ip=START + 10,
     mem=[(DS + 0x3010, word(0x3F) + dword(IDT))])
# ---- Faults: what they push, and that nothing else changes ----
rule("fault: frame", h("0f0b"), efl=0x7202, vector=UD, ip=START, sp=0x6FFA, mem=[(SS + 0x6FFA, word(START, CS >> 4, 0x7202))], k=0x7000)
fault("DIV by 0", h("f7f1"), DE, regs={CX: 0})
fault("DIV: quotient too large", h("f7f1"), DE, regs={CX: 1, DX: 1})
fault("IDIV: -32768 / -1", h("f7f9"), DE, regs={CX: 0xFFFF, DX: 0xFFFF, AX: 0x8000})
rule("IDIV: -32768 / 1", h("f7f9"), {CX: 1, DX: 0xFFFF, AX: 0x8000}, regs_={AX: 0x8000, DX: 0})
fault("IDIV by 0 in memory", h("f637"), DE, memory=[(DS + 0x700, b"\0")], regs={BX: 0x700})
fault("AAM 0", h("d400"), DE)
fault("BOUND: below", h("6207"), BR, regs={AX: 4, BX: 0x300}, memory=[(DS + 0x300, word(5, 9))])
fault("BOUND: above", h("6207"), BR, regs={AX: 10, BX: 0x300}, memory=[(DS + 0x300, word(5, 9))])
rule("BOUND: at the limits", h("62076207"), {AX: 9, BX: 0x300}, memory=[(DS + 0x300, word(9, 9))])
rule("BOUND: signed", h("6207"), {AX: 0xFFFF, BX: 0x300}, memory=[(DS + 0x300, word(0xFFFE, 0))])
fault("BOUND with a register", h("62c0"), UD)
for text in "8cf8", "8ec8", "8ef8", "0f00c0", "0f00d8", "0f00e0", "0f02c0", "0f03c0", "63c0", "0f0b", "0fff", "0f0100"[:4] + "c0", "0f01d0", "0f01f8", \
        "0f20c8", "0f20e8"[:4] + "e8", "0f22c8", "0f22e8", "0fc7c8", "0fba00 00".replace(" ", ""), "0fbae000"[:4] + "c000", "c4c0", "c5c0", "0fb2c0", "8dc0", \
        "fec8"[:2] + "d0", "ffd8", "ffe8", "fff8", "8fc8", "c6c800"[:2] + "c800", "0fa6", "0f04", "0f24c0", "0f26c0":
    fault("invalid: %s" % text, h(text), UD)
# LOCK: only these, and only with memory (Intel: LOCK)
for text in "8b07", "3907", "f0c0", "01c0", "90", "8507", "8f07", "ff37", "f627", "d007", "0fa307", "0fba2703", "83 3f 00", "a4", "c607 00", "6b0701", "87c0", "0fc0c0", "e600", "cd40", "0f0117":
    fault("LOCK: not with %s" % text, b"\xf0" + h(text), UD, regs={BX: 0x300})
# ---- Transfers ----
fault("JMP to 10000h", h("66e9 0a c0 00 00"), GP)
fault("Jcc to 10000h", h("660f84 09 c0 00 00"), GP, flags_in=0x40)
fault("JMP r32 beyond the limit", h("66ffe0"), GP, regs={AX: 0x10000})
fault("CALL r32 beyond the limit", h("66ffd0"), GP, regs={AX: 0x10000})
fault("JMP ptr16:32 beyond the limit", h("66ea 00000100 0030"), GP)
fault("RET to 10000h", h("66c3"), GP, memory=[(SS + 0x7000, dword(0x10000))])
rule("JMP r16 ignores the upper half", h("ffe0"), {AX: 0x15000}, memory=[(CS + 0x5000, HLT)], stop=0x5000)
rule("JMP wraps with 16 bits", h("e9 fd b0"), memory=[(CS + 0xF100, HLT)], stop=0xF100)
rule("CALL far: the upper half of ESP stays", h("9a 0050 0030 f4"), {SP: 0x12340002}, memory=[(0x35000, HLT)], stop=0x5000, regs_={SP: 0x1234FFFE})
rule("CALL far, RETF n", h("9a 0050 0030 f4"), memory=[(0x35000, h("ca0400"))], stop=START + 5, sp=0x7004, mem=[(SS + 0x6FFC, word(START + 5, CS >> 4))])
rule("CALL far with 32 bits, RETF", h("669a 00500000 0030 f4"), memory=[(0x35000, h("66cb"))], stop=START + 8, sp=0x7000, mem=[(SS + 0x6FF8, dword(START + 8) + word(CS >> 4))])
fault("an instruction that crosses 64 Kbytes", h("90 b8"), GP, at=0xFFFF, start=0xFFFE)
rule("code behind 64 Kbytes", h("9090"), start=0xFFFE, vector=GP, ip=0, no_hlt=True)
rule("Jcc not taken beyond the limit", h("660f8409c00000"))
for text, name in ("e0", "LOOPNE"), ("e2", "LOOP"), ("e3", "JECXZ"), ("75", "JNZ"), ("eb", "JMP short"):
    fault("%s to 10013h" % name, h("66%s20" % text), GP, at=0xFFF0, start=0xFFF0, regs={CX: 0 if text == "e3" else 5})
# ---- Segment registers ----
rule("MOV SS, POP SS and LSS", h("b80030 8ed0 58"), regs_={AX: 0x11110000 | FILL[0x37000] | FILL[0x37001] << 8, SP: 0x7002})
rule("PUSH DS and POP ES with 32 bits", h("661e 6607 268b07"), {BX: 0x100}, regs_={AX: 0x11110000 | FILL[DS + 0x100] | FILL[DS + 0x101] << 8}, sp=0x7000)
rule("MOV r32, DS", h("668cd8"), {AX: 0xFFFFFFFF}, regs_={AX: DS >> 4})
rule("MOV m, DS writes 2 bytes", h("668c1f"), {BX: 0x300}, mem=[(DS + 0x300, word(DS >> 4) + FILL[DS + 0x302:DS + 0x304])])
# ---- System registers ----
rule("SMSW after RESET", h("0f01e0"), regs_={AX: 0x11110010})
fault("MOV CR0: PG without PE", h("0f22c0"), GP, regs={AX: 0x80000000})
fault("MOV CR0: NW without CD", h("0f22c0"), GP, regs={AX: 0x20000000})
rule("MOV CR0: CD and NW", h("0f22c0 0f20c3"), {AX: 0x60000000}, regs_={BX: 0x60000010})
CR4 = 0xDF if os.environ.get("GEN") == "2" else 0x5F      # Model 8/[F:8] has global pages
fault("MOV CR4: reserved bits", h("0f22e0"), GP, regs={AX: 0x20})
rule("MOV CR4", h("0f22e0 0f20e3"), {AX: CR4}, regs_={BX: CR4})
fault("MOV CR4: bit 7", h("0f22e0"), GP, regs={AX: 0x80}) if CR4 == 0x5F else None
rule("MOV CR3 and CR2", h("0f22d8 0f22d1 0f20db 0f20d6"), {AX: 0x12345018, CX: 0xFFFFFFFF}, regs_={BX: 0x12345018, SI: 0xFFFFFFFF})
rule("CLTS", h("b80800 0f01f0 0f06 0f01e0"), regs_={AX: 0x11110010})
rule("LMSW: TS, EM, MP only", h("b8feff 0f01f0 0f20c0"), regs_={AX: 0x1E})
rule("LMSW does not clear PE", h("0f20c0 6683c801 0f22c0 31db 0f01f3 0f20c0"), regs_={AX: 0x11})
rule("LGDT with 16 bits: 24 bits of the base", h("0f0117 0f014708"), {BX: 0x300}, memory=[(DS + 0x300, h("3412785634120000"))],
     mem=[(DS + 0x308, h("341278563400"))])
rule("LGDT with 32 bits", h("660f0117 0f014708"), {BX: 0x300}, memory=[(DS + 0x300, h("3412785634120000"))],
     mem=[(DS + 0x308, h("341278563412"))])
# ---- Self-modifying code: the instruction that wrote finishes, and is not run again ----
rule("SMC: CMPXCHG in front of its operand", h("2e0fb10e0640 9090"), {AX: 0x9090, CX: 0x4343}, regs_={AX: 0x9090, BX: 0x11110302}, flags=0)
rule("SMC: XADD", h("2e0fc10e0640 9090"), {CX: 0xB2B3}, regs_={CX: 0x9090, BX: 0x11110302})
rule("SMC: XCHG", h("2e870e0640 9090"[:4] + "0e0540 9090"), {CX: 0x4343}, regs_={CX: 0x9090, BX: 0x11110302})
rule("SMC: MOVS", h("a5 9090"), {SI: 0x300, DI: 0x4001}, memory=[(DS + 0x300, h("4343"))], es=CS, regs_={SI: 0x302, DI: 0x4003, BX: 0x11110302})
# ---- Bus: ports, special cycles, order ----
rule("IN AL", h("e443"), bus=["i 40 8"], regs_={AX: 0x11110000 | (0x43 * 37 + 11 ^ 0) & 255})
rule("IN EAX, split", h("66ed"), {DX: 0x102}, bus=["i 100 c", "i 100 30"])
rule("IN AX over 8 bytes", h("ed"), {DX: 0x107}, bus=["i 100 80", "i 108 1"])
rule("OUT EAX, split: the lower bytes first", h("66ef"), {DX: 0x203, AX: 0x44332211}, bus=["o 200 8", "o 200 70"])
rule("OUT AX in 4 bytes", h("ef"), {DX: 0x201}, bus=["o 200 6"])
rule("OUT ends when its cycle has ended", h("ee 40"), {DX: 0x80}, order=("o", START + 1))
rule("OUTS ends when its cycle has ended", h("6e 40"), {DX: 0x80}, order=("o", START + 1))
rule("OUT after a write", h("8807 ee 8807"), {BX: 0x300, DX: 0x80}, only="wo", bus=["w 40300 1", "w 80 1", "o 80 1", "w 40300 1"])
rule("INS: the segment is checked before the port", h("6d"), {DI: 0xFFFF, DX: 0x80}, vector=GP, ip=START, bus=[])
rule("REP INSB and OUTSB", h("b90200 f36c b90200 f36e"), {DX: 0x80, SI: 0x300, DI: 0x500}, bus=["i 80 1", "i 80 1", "o 80 1", "o 80 1"], regs_={CX: 0x11110000})
rule("REP OUTSB with CX = 0", h("31c9 f36e"), {CX: 0}, bus=[])
rule("WBINVD: modified lines, then two special cycles", h("8807 8807 0f09"), {BX: 0x300}, memory=[], warm=True, only="Wz", bus=["W 40300 ff", WRITEBACK, FLUSH])
rule("INVD", h("0f08"), only="Wz", bus=[FLUSH])
rule("INVLPG in real mode", h("0f013f"), {BX: 0x300}, bus=[])
rule("XCHG locks without the prefix", h("8707"), {BX: 0x300}, only="L", bus=["rL 40300 3", "wL 40300 3"])
rule("LOCK: split over 8 bytes", h("f0ff07"), {BX: 0x307}, only="L", bus=["rLS 40300 80", "rLS 40308 1", "wLS 40300 80", "wLS 40308 1"])
rule("LOCK: split over 4 bytes", h("f0ff07"), {BX: 0x303}, only="L", bus=["rLS 40300 8", "rLS 40300 10", "wLS 40300 8", "wLS 40300 10"])
rule("LOCK CMPXCHG8B over two modified lines: both leave first", h("8807 884704 f00fc70f"), {BX: 0x31C}, warm=True, only="WL",
     bus=["W 40300 ff", "W 40320 ff", "rL 40318 f0", "rL 40320 f", "wL 40318 f0", "wL 40320 f"])
rule("LOCK CMPXCHG writes in any case", h("f00fb10f"), {BX: 0x300, AX: 1}, only="L", bus=["rL 40300 3", "wL 40300 3"], mem=[(DS + 0x300, FILL[DS + 0x300:DS + 0x302])])
rule("CMPXCHG without LOCK", h("0fb10f"), {BX: 0x300, AX: 1}, only="L", bus=[])


def run(rules):
    texts = []
    for name, code, r, memory, start, efl, limit, want in rules:
        for ideal in (0x40, 0):
            table = b"".join(word(HANDLER + n, CS >> 4) for n in range(256))
            mem = [(IDT, table), (CS + HANDLER, HLT * 256), (CS + start, code + HLT * (not want.get("no_hlt")))] + memory
            bases = list(BASES)
            bases[0], bases[2] = want.get("es", ES), want.get("ss", SS)
            flags = REAL | HANDLERS | ideal | BUS
            texts.append("P%x 1 %x 64 0 %x 0\nR%s %x\nS%s\nX%x %x %x\n" % (
                flags, start, 0xFE if want.get("warm") else 0, " ".join("%x" % x for x in r), pack(want.get("flags_in", 0)),
                " ".join("%x" % x for x in bases + [b >> 4 for b in bases]), efl & 0x3F7700, IDT, limit) + poke(mem) + "E\n")
    results, _ = simulate(texts)
    return [verify(rule, lines) for i, rule in enumerate(rules) for lines in results[2 * i:2 * i + 2]]


def verify(rule, lines):
    name, code, r, memory, start, efl, limit, want = rule
    want = dict(want)
    end = next((w for w in lines if w[0] in ("v", "d", "hang", "error:", "limit")), ["nothing"])
    before = lines[:lines.index(end)] if end in lines else lines
    regs = [int(x, 16) for x in next(w for w in reversed(lines) if w[0] == ".")[4:]]
    now = {}
    for w in lines:
        if w[0] == "m":
            now.update((int(w[1], 16) + i, b) for i, b in enumerate(bytes.fromhex(w[2])))
    old = {a + i: b for a, data in memory for i, b in enumerate(data)}
    k = next((int(w[1], 16) for w in reversed(before) if w[0] == "k"), efl & 0x247700)

    def at(a, n):
        return bytes(now.get(x, old.get(x, FILL[x])) for x in range(a, a + n))

    only = want.get("only", "ioz")
    cycles = []
    for w in before if want.get("vector") is None else lines:
        if w[0] in "ioz" and w[0] in only:
            cycles.append(" ".join(w[:3]))
        elif w[0] == "b" and (w[1][0] in only or "L" in only and "L" in w[1]) and "c" not in w[1]:
            cycles.append(" ".join(w[1:4]))
    if "bus" in want and cycles != want["bus"]:
        return "%s: cycles %s, expected %s" % (name, cycles, want["bus"])
    if "order" in want:
        kind, at_ip = want["order"]
        first = next(i for i, w in enumerate(lines) if w[0] == "c" and int(w[2], 16) == at_ip)
        if not any(w[0] == kind for w in lines[:first]):
            return "%s: the next instruction was faster" % name
    if want.get("bus") == [SHUTDOWN]:
        return None if end[0] == "d" else "%s: %s after shutdown" % (name, end)
    stop = START + len(code)
    sp = want.get("sp")
    if want.get("vector") is not None:
        stop = HANDLER + want["vector"]
        sp = sp or (r[SP] - 6 & 0xFFFF)
        ip = at(SS + sp, 2)
        if ip != word(want["ip"]):
            return "%s: pushed IP %s, %s" % (name, ip.hex(), end)
    stop = want.get("stop", stop)
    if end != ["v", "%x" % stop]:
        return "%s: ends with %s, expected v %x" % (name, end, stop)
    if sp is not None and regs[SP] & 0xFFFF != sp:
        return "%s: SP %x, expected %x" % (name, regs[SP], sp)
    if want.get("same"):
        expected = [x if i != SP else regs[SP] for i, x in enumerate(r)]
        if regs != expected:
            return "%s: registers %s, expected %s" % (name, ["%x" % x for x in regs], ["%x" % x for x in expected])
        # Memory too, but for what lies below the stack pointer (A39)
        kept = {(want.get("ss", SS) + (r[SP] - i & 0xFFFF)) % len(FILL) for i in range(1, 160)}
        for a, b in now.items():
            if b != old.get(a, FILL[a]) and a not in kept:
                return "%s: memory at %x has changed" % (name, a)
    for i, v in want.get("regs_", {}).items():
        if regs[i] != v:
            return "%s: register %d is %x, expected %x" % (name, i, regs[i], v)
    for a, data in want.get("mem", []):
        if at(a, len(data)) != data:
            return "%s: memory at %x: %s, expected %s" % (name, a, at(a, len(data)).hex(), data.hex())
    flags = unpack(int(next(w for w in reversed(lines) if w[0] == ".")[3], 16)) & 0x8D5
    if "flags" in want and flags != want["flags"] & 0x8D5:
        return "%s: flags %x, expected %x" % (name, flags, want["flags"])
    if "k" in want and k != want["k"]:
        return "%s: system flags %x, expected %x" % (name, k, want["k"])
    return None


messages = [m for m in run(rules) if m]
for m in messages[:60]:
    print(m)
print("system: %d rules, %d wrong" % (len(rules), len(messages)))
print("FAIL" if messages else "PASS")
sys.exit(bool(messages))
