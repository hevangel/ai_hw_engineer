#!/usr/bin/env python3
"""Rules of task switches, V86 mode, VME and PVI that QEMU does not check, or has not got.

usage: test_switch.py SIMULATOR

The expected results come from Intel 243192 (chapters on tasks, V86 mode and its extensions) and the
assumptions A54 to A62 of the specification. VME and PVI: a small model of the manual's tables gives
them for every combination of IOPL, VIF, VIP, image and map. Format of a rule: test_segments.py.
"""
import struct
import sys

import test_segments as T
from test_levels import descriptor, gate
from test_segments import (AWAY, C0, C1, C3, CONF, CX, D0, D3, DF, GDT, GP, LT, NP, PDIR, PF, PTAB, SP, STACK, START, TR, TS, TSS, UD, Y,
                           d, h, seg, w)

rules = []
T.rules = rules                                                     # rule() of test_segments.py adds to this list
rule = T.rule
T2, GATE, L2, E1 = 0x80, 0x88, 0x90, 0x98                           # new segments: task, gate to it, LDT, free
NEW, CODE, TOP = 0x2400, 0xB000, 0x15000                            # the new task: its segment, code and stack
IF, NT, RF, VM, AC, VIF, VIP = 1 << 9, 1 << 14, 1 << 16, 1 << 17, 1 << 18, 1 << 19, 1 << 20
IOPL3 = 0x3000
OLD_REGS = [0x1110 * i for i in range(8)]
REGS = [0x9A000001 + 0x01010100 * i for i in range(8)]
UD2 = h("0f0b")


def tss32(link=0, cr3=PDIR, eip=CODE, flags=2, regs=None, segs=None, trap=0, **change):
    r, s = list(regs or REGS), list(segs or [D0, C0, D0, D0, D0, D0, 0])
    r[SP] = change.get("esp", TOP)
    for name, value in change.items():
        if name != "esp":
            s["es cs ss ds fs gs ldt".split().index(name)] = value
    return d(link, TOP, D0, 0, 0, 0, 0, cr3, eip, flags, *r) + d(*s) + w(trap, 0x68)


def tss16(link=0, eip=CODE, flags=2, regs=None, **change):
    r, s = [x & 0xFFFF for x in regs or REGS], [D0, C0, D0, D0, 0]
    r[SP] = change.get("esp", 0x5000)
    for name, value in change.items():
        if name != "esp":
            s["es cs ss ds ldt".split().index(name)] = value
    return w(link, 0x5000, D0, 0, 0, 0, 0, eip, flags & 0xFFFF, *r, *s)


JMP, CALL = b"\xEA" + d(0) + w(T2), b"\x9A" + d(0) + w(T2)
JMPG, CALLG = b"\xEA" + d(0) + w(GATE), b"\x9A" + d(0) + w(GATE)
INT, IRET = h("cd30"), h("cf")


def switch(name, code, new=None, wide=True, limit=0x67, access=None, gdt=None, idt=None, mem=(), tss=None, end=b"\xcd\x40", level=0, old=0x89, oldlimit=0xFF, base=NEW, **want):
    """The old task runs `code` at START, the new one `end` at CODE"""
    access = (0x89 if wide else 0x81) if access is None else access
    table = {T2: descriptor(base, limit, access, 0), GATE: gate(T2, 0, 0xE5), TR: descriptor(TSS, oldlimit, old, 0), L2: descriptor(0x2800, 0x1F, 0x82, 0)}
    table.update(gdt or {})
    vectors = {0x30: gate(T2, 0, 0xE5)}
    vectors.update(idt or {})
    content = new if new is not None else (tss32() if wide else tss16())
    want.setdefault("same", False)
    rule(name, code, level, gdt=table, idt=vectors, mem=[(base, content), (CODE, end)] + list(mem), tss=tss, gdtl=0x9F, **want)


def early(name, code, new, v, error, cs=C0, nt=0, **k):
    """A fault before SS is valid: no handler can run on its stack, but one in a task of its own can (table 9-7 asks for one)"""
    third = {Y: descriptor(0x2500, 0x67, 0x89, 0)}
    third.update(k.pop("gdt", {}))
    more = dict(idt={v: gate(Y, 0, 0x85)}, mem=[(0x2500, tss32(eip=CODE + 0x100, esp=0x16000)), (CODE + 0x100, b"\xcd\x40")])
    switch(name, code, new, gdt=third, frame=(CODE + 0x102, C0, NT | 2), mem_=[(0x15FFC, d(error)), (NEW + 0x20, d(CODE, RF | nt | 2)), (NEW + 0x4C, w(cs)), (0x2500, w(T2)), (GDT + T2 + 5, b"\x8b")], **more, **k)
    switch(name + ", ordinary handler", code, new, gdt=third, down=True, **k)


def busy(a, b):
    return [(GDT + TR + 5, bytes([a])), (GDT + T2 + 5, bytes([b]))]


# ---- What is saved and loaded ----
READ = h("0f01e0 0f20d9 cd40")                                      # SMSW EAX, MOV ECX,CR3
for name, code, step, nt, link in (("JMP", JMP, 7, 0, 0x7777), ("CALL", CALL, 7, NT, TR), ("JMP to a gate", JMPG, 7, 0, 0x7777), ("CALL to a gate", CALLG, 7, NT, TR), ("INT", INT, 2, NT, TR)):
    jump = name.startswith("JMP")
    for before in 0, NT, AC | 0xD5 | IF | IOPL3:
        saved = d(START + step, before | 2) + d(*[x if i != SP else 0x10F00 for i, x in enumerate(OLD_REGS)]) + d(D0, C0, D0, D0, D0, D0)
        for image in 0, NT, AC | IOPL3 | 0x8D5:
            switch("%s, flags %X and %X" % (name, before, image), code, tss32(link=0x7777, flags=image | 2), flags=before | 2, end=READ, frame=(CODE + 8, C0, image & ~NT | nt | 2),
                   regs_={i: x for i, x in enumerate(REGS) if i not in (0, CX, SP)}, sel=(D0, C0, D0, D0, D0, D0),
                   mem_=busy(0x89 if jump else 0x8B, 0x8B) + [(TSS + 0x20, saved), (TSS, w(0)), (NEW, w(link))],
                   tss={0x20: bytes([0x5A] * 40)})
    saved = w(START + step, 0x40D7) + w(*[x & 0xFFFF if i != SP else 0xF00 for i, x in enumerate(OLD_REGS)]) + w(D0, C0, D0, D0)
    switch(name + " from a 16-bit segment", code, old=0x81, flags=0x40D7, mem_=busy(0x81 if jump else 0x83, 0x8B) + [(TSS + 0x0E, saved), (TSS + 0x2A, bytes([0x5A] * 40))],
           tss={0x2A: bytes([0x5A] * 40)}, end=UD2, v=UD, frame=(CODE, C0, nt | RF | 2))
    # ASSUMPTION A54: upper halves; FS and GS null
    switch(name + " to a 16-bit segment", code, tss16(link=0x7777, flags=0x48D7), wide=False, limit=0x2B, frame=(CODE + 2, C0, 0x8D7 | nt), size=4,
           regs_={i: x | 0xFFFF0000 for i, x in enumerate(REGS) if i != SP}, sel=(D0, C0, D0, D0, 0, 0), sp16=True, gdt={T.D0: seg(0xFFFFF, 0x93, big=0, g=1)},
           mem_=busy(0x89 if jump else 0x8B, 0x83) + [(NEW, w(link))])
# IRET with NT: the link, what is left behind
for old, bytes_old in (0x89, 0x89), (0x81, 0x81):
    switch("IRET from type %X" % (old | 2), IRET, tss32(link=0x7777, flags=NT | 0xD7), access=0x8B, old=old, flags=NT | 0x57, tss={0: w(T2)}, end=UD2, v=UD, frame=(CODE, C0, NT | RF | 0xD7),
           mem_=busy(bytes_old, 0x8B) + [(NEW, w(0x7777))] + ([(TSS + 0x20, d(START + 1, 0x57))] if old == 0x89 else [(TSS + 0x0E, w(START + 1, 0x57))]))
# ---- TS, CR3 ----
for name, code in ("JMP", JMP), ("CALL", CALL), ("INT", INT):
    switch(name + " sets TS", code, end=h("0f01e0 a808 0f95c1 cd40"), regs_={CX: REGS[CX] & ~0xFF | 1})
PD2 = 0x7000
for paging, wide, cr3 in (True, True, PD2), (True, False, PDIR), (False, True, 0):
    switch("CR3, paging %d, to %d bits" % (paging, 32 if wide else 16), JMP, tss32(cr3=PD2) if wide else tss16(), wide, paging=paging, mem=[(PD2, d(PTAB | 7))], end=h("0f20d9 cd40"), regs_={CX: cr3},
           gdt=None if wide else {D0: seg(0xFFFFF, 0x93, big=0, g=1)}, sp16=not wide)
PT2 = 0x6000                                                        # a page table that maps 1C000h to 1D000h
switch("the new page tables count", JMP, tss32(cr3=PD2), paging=True, end=h("8b0d00c00100 cd40"), regs_={CX: 0x55555555},
       mem=[(PD2, d(PT2 | 7)), (PT2, b"".join(d((p + (p == 0x1C)) << 12 | 7) for p in range(32))), (0x1D000, d(0x55555555)), (0x1C000, d(0x11111111))])
# ---- The T bit: exception 1 before the first instruction ----
for name, code, nt in ("JMP", JMP, 0), ("CALL", CALL, NT), ("INT", INT, NT):
    switch(name + " with the T bit", code, tss32(trap=1, flags=0x202), end=h("41cd40"), v=1, frame=(CODE, C0, 0x202 | nt), regs_={CX: REGS[CX]})
# ---- Faults in the old task change nothing ----
KEPT = [(TSS + 0x20, bytes(0x40)), (NEW, w(0))]
for name, code in ("JMP", JMP), ("CALL", CALL), ("INT", INT), ("CALL to a gate", CALLG):
    def bad(title, v, error, **k):
        ext = k.pop("mem_", busy(0x8B, k.get("access", 0x89))) + KEPT
        switch("%s: %s" % (name, title), code, v=v, error=error, ip=START, same=True, mem_=ext, **k)
    bad("not present", NP, T2, access=0x09)
    bad("busy", GP, T2, access=0x8B)
    bad("limit 66h", TS, T2, limit=0x66)
    switch(name + ": limit 67h", code)
    bad("16 bits, limit 2Ah", TS, T2, new=tss16(), wide=False, limit=0x2A, access=0x81)
    switch(name + ": 16 bits, limit 2Bh", code, wide=False, limit=0x2B, gdt={D0: seg(0xFFFFF, 0x93, big=0, g=1)}, sp16=True)
    # ASSUMPTION A57
    bad("old limit 5Ch", TS, TR, oldlimit=0x5C)
    switch(name + ": old limit 5Dh", code, oldlimit=0x5D)
    bad("old, 16 bits, limit 28h", TS, TR, old=0x81, oldlimit=0x28, mem_=busy(0x83, 0x89))
    switch(name + ": old, 16 bits, limit 29h", code, old=0x81, oldlimit=0x29)
    away = dict(paging=True, mem=AWAY)
    bad("page of the new segment", PF, 0, cr2=0x1C000, base=0x1C000, **away) if name == "JMP" else None
    bad("last page of the new segment", PF, 0, cr2=0x1C000 + 0x67 - 0x20, base=0x1BFE0, **away) if name == "JMP" else None
INLDT = {0xC: descriptor(NEW, 0x67, 0x89, 0)}                       # a task state segment has no business there
for name, code in ("JMP", JMPG), ("CALL", CALLG), ("INT", INT):
    # ASSUMPTION A56
    for title, target, error in (("null", 0, 0), ("a task in the LDT", 0xC, 0xC), ("code", C0, C0), ("the LDT itself", LT, LT), ("beyond the table", 0xA0, 0xA0), ("busy", TR, TR)):
        switch("%s, gate to %s" % (name, title), code, gdt={GATE: gate(target, 0, 0xE5)}, idt={0x30: gate(target, 0, 0xE5)}, ldt=INLDT, v=GP, error=error, ip=START, same=True, mem_=KEPT)
    gone = dict(gdt={GATE: gate(T2, 0, 0x65)}, idt={0x30: gate(T2, 0, 0x65)})
    switch(name + ", gate not present", code, v=NP, error=0x30 * 8 | 2 if name == "INT" else GATE, ip=START, same=True, mem_=KEPT, **gone)
for title, link, error, access in (("null", 0, 0, 0x8B), ("in the LDT", 0xC, 0xC, 0x8B), ("available", T2, T2, 0x89), ("beyond the table", 0xA0, 0xA0, 0x8B), ("code", C0, C0, 0x8B)):
    switch("IRET, link: " + title, IRET, access=access, flags=NT | 2, tss={0: w(link)}, ldt={0xC: descriptor(NEW, 0x67, 0x8B, 0)}, v=TS, error=error, ip=START, same=True, mem_=KEPT)
switch("IRET, link: null, entry 0 is a busy task", IRET, access=0x8B, gdt={0: descriptor(NEW, 0x67, 0x8B, 0)}, flags=NT | 2, tss={0: w(0)}, v=TS, error=0, ip=START, same=True, mem_=KEPT)
switch("IRET, link: not present", IRET, access=0x0B, flags=NT | 2, tss={0: w(T2)}, v=NP, error=T2, ip=START, same=True, mem_=KEPT)
switch("IRET, link: limit 66h", IRET, access=0x8B, limit=0x66, flags=NT | 2, tss={0: w(T2)}, v=TS, error=T2, ip=START, same=True, mem_=KEPT)
# ---- Faults in the new task, in the order of the manual ----
ORDER = ("ldt", "cs", "ss", "es", "ds", "fs", "gs")
for name, code, nt in ("JMP", JMP, 0), ("CALL", CALL, NT), ("INT", INT, NT), ("IRET", IRET, 0):
    back = dict(access=0x8B, flags=NT | 2, tss={0: w(T2)}) if name == "IRET" else {}
    for i, first in enumerate(ORDER):
        # This one is wrong and all that follow
        change = {x: 0xA0 + 8 * k for k, x in enumerate(ORDER) if k >= i and x != "cs"}
        if first == "cs" or first == "ldt":
            change["cs"] = 0xA8
        if i < 3:
            early("%s: bad %s first" % (name, first), code, tss32(**change), TS, 0xA0 + 8 * i, change.get("cs", C0), nt, **back)
            continue
        switch("%s: bad %s first" % (name, first), code, tss32(**change), v=TS, error=0xA0 + 8 * i, frame=(CODE, change.get("cs", C0), nt | RF | 2), mem_=[(GDT + T2 + 5, b"\x8b")], **back)
for part in ORDER[2:]:
    away = seg(0xFFFFF, 0x13, g=1)
    if part == "ss":
        early("ss not present", JMP, tss32(ss=E1), STACK, E1, gdt={E1: away})
        early("ss: code that cannot be read", JMP, tss32(ss=E1), TS, E1, gdt={E1: seg(0xFFFFF, 0x99, g=1)})
        early("ss: read-only", JMP, tss32(ss=E1), TS, E1, gdt={E1: seg(0xFFFFF, 0x91, g=1)})
        continue
    switch("%s not present" % part, JMP, tss32(**{part: E1}), gdt={E1: away}, v=NP, error=E1, frame=(CODE, C0))
    code_only = seg(0xFFFFF, 0x99, g=1)                             # cannot be read
    switch("%s: code that cannot be read" % part, JMP, tss32(**{part: E1}), gdt={E1: code_only}, v=TS, error=E1, frame=(CODE, C0))
for part in ORDER[3:]:
    switch("%s null" % part, JMP, tss32(**{part: 3}), sel=[3 if x == part else None for x in ("es", "cs", "ss", "ds", "fs", "gs")])
    switch("%s of level 0 for level 3" % part, JMP, tss32(cs=C3, ss=D3, **{x: D3 for x in ORDER[3:] if x != part}), gdt={T2: descriptor(NEW, 0x67, 0x89, 0)}, v=TS, error=D0)
early("SS null", JMP, tss32(ss=0), TS, 0)
early("CS null", JMP, tss32(cs=0), TS, 0, 0)
early("CS not present", JMP, tss32(cs=E1), NP, E1, E1, gdt={E1: seg(0xFFFFF, 0x1B, g=1)})
early("CS: data", JMP, tss32(cs=E1), TS, E1, E1, gdt={E1: seg(0xFFFFF, 0x93, g=1)})
early("CS: DPL is not RPL", JMP, tss32(cs=C1 & ~3), TS, C1 & ~3, C1 & ~3)
switch("CS conforming, RPL above DPL", JMP, tss32(cs=CONF | 3, ss=D3, es=D3, ds=D3, fs=D3, gs=D3), frame=(CODE + 2, CONF | 3, 2, TOP, D3))
early("CS conforming, RPL below DPL", JMP, tss32(cs=E1), TS, E1, E1, gdt={E1: seg(0xFFFFF, 0xDF, g=1)})
early("SS: DPL is not the level", JMP, tss32(ss=T.D1 & ~3), TS, T.D1 & ~3)
early("LDT not present", JMP, tss32(ldt=L2), TS, L2, gdt={L2: descriptor(0x2800, 0x1F, 0x02, 0)})
early("LDT of a wrong type", JMP, tss32(ldt=TR), TS, TR)
early("LDT in the LDT", JMP, tss32(ldt=0xC), TS, 0xC, ldt={0xC: descriptor(0x2800, 0x1F, 0x82, 0)})
for name, code in ("JMP", b"\xEA"), ("CALL", b"\x9A"):
    switch(name + " to a task in the LDT", code + d(0) + w(0xC), ldt=INLDT, v=GP, error=0xC, ip=START, same=True, mem_=KEPT)
switch("a segment of the old LDT, the new one is null", JMP, tss32(fs=0xC), ldt={0xC: seg(0xFFFFF, 0x92, g=1)}, v=TS, error=0xC, frame=(CODE, C0))
switch("a segment of the new LDT", JMP, tss32(ldt=L2, fs=0xC), mem=[(0x2808, seg(0xFFFFF, 0x92, g=1))], sel=(D0, C0, D0, D0, 0xC, D0), mem_=[(0x280D, b"\x93")])
ZERO_CODE, ZERO_DATA, ZERO_LDT = seg(0xFFFFF, 0x9B, g=1), seg(0xFFFFF, 0x93, g=1), descriptor(0x2800, 0x1F, 0x82, 0)
early("CS null, entry 0 is code", JMP, tss32(cs=0), TS, 0, 0, gdt={0: ZERO_CODE})
early("SS null, entry 0 is data", JMP, tss32(ss=0), TS, 0, gdt={0: ZERO_DATA})
switch("DS null, entry 0 is data", JMP, tss32(ds=0), gdt={0: ZERO_DATA}, end=h("a100000000cd40"), v=GP, error=0, frame=(CODE, C0))
early("LDT null, entry 0 is one", JMP, tss32(ldt=0, ss=0xC), TS, 0xC, gdt={0: ZERO_LDT}, ldt={0xC: seg(0xFFFFF, 0x92, g=1)})
switch("CS: DPL below RPL", JMP, tss32(cs=C0 | 3, ss=D3, es=D3, ds=D3, fs=D3, gs=D3), v=TS, error=C0, frame=(CODE, C0 | 3))
for part, access in ("cs", 0x9A), ("ss", 0x92), ("es", 0x92), ("ds", 0x90), ("fs", 0x9A), ("gs", 0x92):
    switch(part + ": accessed bit", JMP, tss32(**{part: E1}), gdt={E1: seg(0xFFFFF, access, g=1)}, mem_=[(GDT + E1 + 5, bytes([access | 1]))])
switch("EIP beyond the limit", JMP, tss32(cs=E1, eip=0x10000), gdt={E1: seg(0xFFFF, 0x9B)}, v=GP, error=0, frame=(0x10000, E1))
switch("bad GS before EIP beyond the limit", JMP, tss32(cs=E1, eip=0x10000, gs=0xA0), gdt={E1: seg(0xFFFF, 0x9B)}, v=TS, error=0xA0, frame=(0x10000, E1))
switch("EIP beyond the limit before the T bit", JMP, tss32(cs=E1, eip=0x10000, trap=1), gdt={E1: seg(0xFFFF, 0x9B)}, v=GP, error=0)
# A second exception, and a third, while that of the new task is delivered
ABSENT = gate(C0, 0, 0x0E)
for part, bad, v in ("ds", 0xA0, TS), ("gs", 0xA0, TS), ("fs", TR, TS):
    switch("exception %d of %s, its gate not present" % (v, part), JMP, tss32(**{part: bad}), idt={v: ABSENT}, v=DF, error=0, frame=(CODE, C0))
    switch("exception %d of %s, two gates not present" % (v, part), JMP, tss32(**{part: bad}), idt={v: ABSENT, DF: ABSENT}, down=True)
# ---- Exceptions through a task gate ----
TASK = gate(T2, 0, 0x85)
BADSEG = h("66b8a0008ed8")                                          # DS = A0h: exception 13 with this code
for wide in True, False:
    k = {} if wide else dict(gdt={D0: seg(0xFFFFF, 0x93, big=0, g=1)}, limit=0x2B)
    top = TOP if wide else 0x5000
    switch("error code on the stack of %d bits" % (32 if wide else 16), BADSEG, wide=wide, idt={GP: TASK}, 
           mem_=[(top - (4 if wide else 2), d(0xA0) if wide else w(0xA0)), (TSS + 0x20, d(START + 4, RF | 2)), (NEW, w(TR))], sp16=not wide, frame=(CODE + 2, C0), **k)
switch("exception without a code", UD2, idt={UD: TASK}, frame=(CODE + 2, C0, NT | 2, None), mem_=[(TSS + 0x20, d(START, RF | 2)), (TOP - 16, d(0))])
SMALL = {E1: seg(0xFFF, 0x93)}
switch("no room for the error code", BADSEG, tss32(ss=E1, esp=0x1800), idt={GP: TASK, DF: gate(C0, T.STUBS + 16 * DF, 0x8E)}, gdt=SMALL, down=True)
switch("exception 8 through a gate", h("cd31"), idt={0x31: gate(C0, 0, 0x6E), NP: gate(C0, 0, 0x0E), DF: TASK}, mem_=[(TOP - 4, d(0)), (TSS + 0x20, d(START, RF | 2))], frame=(CODE + 2, C0))
switch("exception 8 through a gate to a bad task", h("cd31"), idt={0x31: gate(C0, 0, 0x6E), NP: gate(C0, 0, 0x0E), DF: TASK}, access=0x8B, down=True)
switch("exception 8 to a task with a bad segment", h("cd31"), tss32(ds=0xA0), idt={0x31: gate(C0, 0, 0x6E), NP: gate(C0, 0, 0x0E), DF: TASK}, down=True)
switch("exception 13 to a task with a bad segment", BADSEG, tss32(ds=0xA0), idt={GP: TASK}, v=DF, error=0, frame=(CODE, C0))
switch("exception 14 to a task with a bad segment", h("a100c00100"), tss32(ds=0xA0), idt={PF: TASK}, paging=True, mem=AWAY, v=DF, error=0, frame=(CODE, C0), cr2=0x1C000)
switch("exception 6 to a task with a bad segment", UD2, tss32(ds=0xA0), idt={UD: TASK}, v=TS, error=0xA1, frame=(CODE, C0))
# ---- V86 mode: entry and exit ----
switch("task in V86 mode", JMP, tss32(flags=VM | 0x202, cs=0xB00, eip=0, ss=0x1000, esp=0xF000, es=1, ds=2, fs=3, gs=0xFFFF), end=UD2, v=UD, frame=(0, 0xB00, VM | RF | 0x202, 0xF000, 0x1000, 1, 2, 3, 0xFFFF), sel=(0, C0, D0, 0, 0, 0))
switch("task in V86 mode, EIP 10000h", JMP, tss32(flags=VM | 2, cs=0xB00, eip=0x10000, ss=0x1000, esp=0xF000), v=GP, error=0, frame=(0x10000, 0xB00, VM | RF | 2, 0xF000, 0x1000))
switch("task in V86 mode, T bit", JMP, tss32(flags=VM | 2, cs=0xB00, eip=0, ss=0x1000, esp=0xF000, trap=1), end=UD2, v=1, frame=(0, 0xB00, VM | 2, 0xF000, 0x1000))
# ASSUMPTION A54: a 16-bit segment has no VM
switch("from V86 mode to a 16-bit segment", INT, wide=False, limit=0x2B, level="v", flags=IOPL3 | 2, gdt={D0: seg(0xFFFFF, 0x93, big=0, g=1)}, sp16=True, frame=(CODE + 2, C0, NT | 2),
       mem_=[(TSS + 0x20, d(2, VM | IOPL3 | 2)), (TSS + 0x48, d(0x1300, 0xA00, 0x1000, 0x1400, 0x1500, 0x1600))])
for level, cs, ss in (3, C3, D3), (1, C1, T.D1):
    rule("IRETD at level %d ignores VM" % level, h("6a02 832c2400 68") + d(VM | 2) + h("68") + d(cs) + h("68") + d(CODE) + IRET, level=level, mem=[(CODE, b"\xcd\x40")], frame=(CODE + 2, cs, 2))
for eip in 0xFFFF, 0x10000, 0x80000000:
    code = b"".join(h("68") + d(x) for x in (4, 3, 2, 1, 0x1000, 0xF000, VM | 2, 0xB00, eip))
    if eip > 0xFFFF:
        rule("IRETD to V86 mode, EIP %X" % eip, code + IRET, level=0, v=GP, error=0, ip=START + len(code))
    else:
        rule("IRETD to V86 mode, EIP FFFFh", code + IRET, level=0, mem=[(CODE + 0xFFFF, b"\x90")], v=GP, error=0, frame=(0x10000, 0xB00, VM | RF | 2, 0xF000, 0x1000, 1, 2, 3, 4))


def v86(name, code, end=None, map_=0, limit=0xFF, cr4=1, tss=None, mem=(), **want):
    base = {0x66: w(0x88), 0x68: bytes([map_] * 33)}
    base.update(tss or {})
    rule(name, code + (UD2 if end is None else b""), "v", tss=base, cr4=cr4, mem=[(0x84, w(0, 0xB00)), (CODE, UD2)] + list(mem), gdt={TR: descriptor(TSS, limit, want.pop("access", 0x89), 0), **want.pop("gdt", {})}, same=False, **want)


for n, x, title in (C1 & ~3, None, "level 1"), (CONF, None, "conforming"), (E1, seg(0xFFFFF, 0xFB, g=1), "level 3"):
    v86("V86: handler: " + title, h("cd21"), flags=IOPL3 | 2, cr4=0, gdt={E1: x or bytes(8)}, gdtl=0x9F, idt={0x21: gate(n, CODE, 0xEE)}, v=GP, error=n, frame=(0, 0xA00, VM | RF | IOPL3 | 2, 0xF000, 0x1000, 0x1300, 0x1400, 0x1500, 0x1600))
v86("V86: 16-bit gate", h("cd21"), flags=IOPL3 | 2, cr4=0, idt={0x21: gate(C0, 0x9000 + 0x210, 0xE6)}, v=0x21, size=2, frame=(2, 0xA00, IOPL3 | 2, 0xF000, 0x1000, 0x1300, 0x1400, 0x1500, 0x1600))


# ---- VME: a model of the manual's tables ----
def model(op, vme, flags, image, redirect):
    """-> flags after it and what it pushed, or None for exception 13. `image`: what POPF and IRET read"""
    iopl = flags >> 12 & 3
    if op == "INT" and vme and redirect:
        pushed = flags & 0xFFFF if iopl == 3 else flags & 0xFFFF & ~IF | IOPL3 | (IF if flags & VIF else 0)
        return flags & ~(IF if iopl == 3 else VIF), pushed
    if iopl == 3:
        if op == "CLI":
            return flags & ~IF, None
        if op == "STI":
            return flags | IF, None
        if op in ("PUSHF", "PUSHFD"):
            return flags, flags & (0xFFFF if op == "PUSHF" else 0xFCFFFF)
        can = 0x4FD5 if op in ("POPF", "IRET") else 0x244FD5
        return flags & ~can | image & can, None
    if not vme or op in ("PUSHFD", "POPFD", "IRETD", "INT"):
        return None
    if op == "CLI":
        return flags & ~VIF, None
    if op == "STI":
        return None if flags & VIP else (flags | VIF, None)
    if op == "PUSHF":
        return flags, flags & 0xFFFF & ~IF | IOPL3 | (IF if flags & VIF else 0)
    if image & 0x100 or image & IF and flags & VIP:
        return None
    return flags & ~(0x4DD5 | VIF) | image & 0x4DD5 | (VIF if image & IF else 0), None


OPS = {"CLI": "fa", "STI": "fb", "PUSHF": "9c", "PUSHFD": "669c", "POPF": "9d", "POPFD": "669d", "IRET": "cf", "IRETD": "66cf", "INT": "cd21"}
for vme in 0, 1:
    for iopl in range(4):
        for virtual in 0, VIF, VIP, VIF | VIP:
            for real in 0, IF, NT:
                flags = VM | 2 | iopl << 12 | virtual | real
                for op, code in OPS.items():
                    images = [None]
                    if op in ("POPF", "POPFD", "IRET", "IRETD"):
                        images = [2, IF | 0xD7, NT | 0x3C02 | (AC | VIF | VIP | RF if op.endswith("D") else 0)] + ([0x102] if iopl < 3 else [])
                    for image in images:
                        for redirect in (0, 1) if op == "INT" else (0,):
                            if op == "INT" and iopl == 3 and not (vme and redirect):
                                continue                            # to a handler at level 0: test_tasks.py
                            sp, stack = 0xF000, b""
                            size = 4 if op.endswith("D") else 2
                            if image is not None:
                                stack = image.to_bytes(4, "little")[:size]
                                if op.startswith("IRET"):
                                    stack = (0x10).to_bytes(size, "little") + (0xB00).to_bytes(size, "little") + stack
                                sp -= len(stack)
                            title = "%s, VME %d, flags %X, image %s, map %d" % (op, vme, flags, "-" if image is None else "%X" % image, redirect)
                            k = dict(cr4=vme, flags=flags, regs={SP: sp}, map_=0 if redirect else 0xFF, mem=[(0x10000 + sp, stack), (CODE + 0x10, UD2)])
                            result = model(op, vme, flags, image, redirect)
                            if result is None:
                                v86(title, h(code), v=GP, error=0, frame=(0, 0xA00, flags | RF, sp, 0x1000), **k)
                                continue
                            after, pushed = result
                            at, cs, mem_ = len(code) // 2, 0xA00, []
                            if pushed is not None and op != "INT":
                                sp -= size
                                mem_ = [(0x10000 + sp, pushed.to_bytes(size, "little"))]
                            if image is not None:
                                sp += len(stack)
                            if op.startswith("IRET"):
                                at, cs = 0x10, 0xB00
                            if op == "INT":
                                sp, at, cs = sp - 6, 0, 0xB00
                                mem_ = [(0x10000 + sp, w(2, 0xA00, pushed))]
                            v86(title, h(code), v=UD, frame=(at, cs, after | RF, sp, 0x1000), mem_=mem_, **k)
# ---- VME: the map and the table ----
for n in 0x21, 0x20, 0x27, 0, 0xFF:
    for inverse in 0, 0xFF:
        m = bytearray([0xFF ^ inverse] * 32)
        m[n >> 3] ^= 1 << (n & 7)
        k = dict(tss={0x68: bytes(m)}, mem=[(4 * n, w(0, 0xB00)), (CODE, UD2)])
        if inverse:
            v86("INT %X, only its bit set" % n, b"\xcd" + bytes([n]), v=GP, error=0, frame=(0, 0xA00), **k)
        else:
            v86("INT %X, only its bit clear" % n, b"\xcd" + bytes([n]), v=UD, frame=(0, 0xB00), **k)
v86("INT: map up to the limit", h("cd21"), limit=0x88 - 32 + 4, v=UD, frame=(0, 0xB00))
v86("INT: map beyond the limit by one", h("cdff"), limit=0x86, v=GP, error=0, frame=(0, 0xA00))
v86("INT: last byte of the map", h("cdff"), limit=0x87, mem=[(0x3FC, w(0, 0xB00))], v=UD, frame=(0, 0xB00))
v86("INT: limit 66h", h("cd21"), limit=0x66, v=GP, error=0, frame=(0, 0xA00))
v86("INT 3 is not redirected", h("cc"), flags=2, idt={3: gate(C0, T.STUBS + 48, 0xEE)}, v=3, frame=(1, 0xA00, VM | 2))
v86("INTO is not redirected", h("ce"), flags=0x802, idt={4: gate(C0, T.STUBS + 64, 0xEE)}, v=4, frame=(1, 0xA00, VM | 0x802))
v86("INT: SP wraps", h("cd21"), regs={SP: 2}, v=UD, frame=(0, 0xB00, VM | RF | 2, 0xFFFC), mem_=[(0x10000, w(0x3002)), (0x1FFFC, w(2, 0xA00))])
v86("INT: no room", h("cd21"), regs={SP: 1}, v=STACK, error=0, frame=(0, 0xA00, VM | RF | 2, 1))
v86("INT: upper half of ESP", h("cd21"), regs={SP: 0x5000F000}, v=UD, frame=(0, 0xB00, VM | RF | 2, 0x5000EFFA))
SUPER = [(PTAB, d(3)), (PTAB + 4 * 2, d(0x2003))]                   # pages of the table and of the task state segment: supervisor
v86("INT: map and table on supervisor pages", h("cd21"), paging=True, mem=SUPER, v=UD, frame=(0, 0xB00))
v86("INT: page of the stack", h("cd21"), paging=True, regs={SP: 0xC002}, mem=AWAY, v=PF, error=6, cr2=0x1C000, frame=(0, 0xA00, VM | RF | 2, 0xC002))
v86("INT: page of the second word on the stack", h("cd21"), paging=True, regs={SP: 0xC002}, mem=[(PTAB + 4 * 0x1B, d(0x1B006))], v=PF, error=6, cr2=0x1BFFE, frame=(0, 0xA00, VM | RF | 2, 0xC002))
v86("IRET, VME: page of the stack", h("cf"), paging=True, regs={SP: 0xBFFC}, mem=AWAY, v=PF, error=4, cr2=0x1C000, frame=(0, 0xA00, VM | RF | 2, 0xBFFC))
for eip in 0x10000, 0x80000010:
    v86("IRETD in V86 mode, EIP %X" % eip, h("66cf"), flags=IOPL3 | 2, regs={SP: 0xEFF4}, mem=[(0x1EFF4, d(eip, 0xB00, IOPL3 | 2))], v=GP, error=0, frame=(0, 0xA00, VM | RF | IOPL3 | 2, 0xEFF4))
v86("IRETD in V86 mode loads RF", h("66cf"), flags=IOPL3 | 2, regs={SP: 0xEFF4}, mem=[(0x1EFF4, d(0x10, 0xB00, RF | IOPL3 | 2)), (CODE + 0x10, b"\x90\x90" + UD2)], v=UD, rf=[0, 0x10])
for iopl in 0, IOPL3:                                              # the boot code's IRETD loads RF, INT has to end it
    v86("INT: RF, IOPL %d" % (iopl >> 12), h("cd21"), flags=RF | iopl | 2, mem=[(CODE, b"\x90" + UD2)], v=UD, rf=[None])
v86("INT: 16-bit task state segment", h("cd21"), access=0x81, tss={2: w(0xF00, D0)}, v=GP, error=0, frame=(0, 0xA00))
v86("POPFD leaves VIF and VIP", h("669d"), flags=VIF | IOPL3 | 2, regs={SP: 0xEFFC}, mem=[(0x1EFFC, d(VIP | IOPL3 | 2))], v=UD, frame=(2, 0xA00, VM | RF | VIF | IOPL3 | 2))
# ---- PVI: only CLI and STI at level 3 ----
for pvi in 0, 2:
    for iopl in range(4):
        for level, cs in (3, C3), (1, C1):
            for virtual in 0, VIF, VIP:
                for op in "CLI", "STI":
                    flags = 2 | iopl << 12 | virtual
                    after = None
                    if iopl >= level:
                        after = flags | IF if op == "STI" else flags
                    elif pvi and level == 3 and not (op == "STI" and virtual == VIP):
                        after = flags | VIF if op == "STI" else flags & ~VIF
                    k = dict(level=level, cr4=pvi, flags=flags, same=False)
                    if after is None:
                        rule("%s, PVI %d, level %d, flags %X" % (op, pvi, level, flags), h(OPS[op]), v=GP, error=0, frame=(START, cs, flags | RF), **k)
                    else:
                        rule("%s, PVI %d, level %d, flags %X" % (op, pvi, level, flags), h(OPS[op]) + UD2, v=UD, frame=(START + 1, cs, after | RF), **k)
rule("PUSHF with PVI shows IF", h("669c 6658") + UD2, cr4=2, flags=VIF | 2, v=UD, regs_={0: 2}, same=False)
rule("POPF with PVI leaves VIF", h("6668 0202 669d") + UD2, cr4=2, flags=2, v=UD, frame=(START + 6, C3, RF | 2), same=False)
# ---- RF lasts for one instruction ----
rule("RF of IRETD", h("68") + d(RF | 2) + h("68") + d(C0) + h("68") + d(CODE) + IRET, level=0, mem=[(CODE, UD2)], v=UD, frame=(CODE, C0, RF | 2))
for n, title in (0, "in"), (1, "after"):
    rule("RF %s the first instruction" % title, h("68") + d(RF | 2) + h("68") + d(C0) + h("68") + d(CODE) + IRET, level=0, mem=[(CODE, b"\x90" * n + h("cd40"))], frame=(CODE + n + 2, C0, 2), rf=[START + 15, CODE][:n + 1])
for title, first in ("REP", h("f3aa")), ("a microcoded instruction", h("60")):
    rule("RF during " + title, h("68") + d(RF | 2) + h("68") + d(C0) + h("68") + d(CODE) + IRET, level=0, regs={7: 0x1C000, CX: 5}, mem=[(CODE, first + h("9090cd40"))], rf=[START + 15, CODE])

if __name__ == "__main__":
    sys.exit(T.main(rules, "switch"))
