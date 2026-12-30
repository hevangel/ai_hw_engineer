#!/usr/bin/env python3
"""Tests of the core with caches, TLBs, load and store path.

usage: test_core.py SIMULATOR SEED COUNT [part ...]     parts: stream vector smc cache rules
"""
import os
import random
import struct
import subprocess
import sys
import tempfile

import capstone
import unicorn
from unicorn import x86_const as ux

from test_decode import REGS, SEGS, random_instruction
from test_exec import pack, program, unpack
from vectors import below, correct, invalid_ext, lock_neg, not_yet, repeats, test_alias, undefined, vector_instruction, writes

SIM = sys.argv[1]
LIMIT = 6                                       # messages in each part
SPACE = 1 << 24
GEN = int(os.environ.get("GEN", "0"))         # 1, 2: the K6-2, Model 8/[7:0] and 8/[F:8]
FILL = random.Random(7).randbytes(SPACE)
PD, PT, GDT, STUB = 0xC00000, 0xC01000, 0xC08000, 0x8000    # page tables lie in no mapped page
P, W, U, PWT, PCD, A, D, PS = (1 << i for i in range(8))
PG, WP, CD, NW, PSE, TRCI, USER = (1 << i for i in range(7))    # MODE of the simulator
KEEP, LEAVE, INVD, IDEAL, SNOOPS, BUS, TIMES = 0x100, 0x200, 0x400, 0x40, 0x80, 0x20, 0x800
EVENTS = ("hit under miss", "load parked", "forwarded", "load waits for store", "load split", "store split",
          "SMC by scheduler", "SMC in buffer", "modified line replaced", "write allocate", "code sector filled",
          "A or D written", "table in data cache", "code in data cache", "data in code cache", "from bus to buffer",
          "inquiry during fill", "fill not kept", "inquiry before write-back", "inquiry during write-back",
          "code lines overlap", "store waits for bus", "inquiry of modified line", "from the target cache",
          "branch predicted", "branch mispredicted", "return predicted", "microcode branch mispredicted")
CS16, CS32 = [capstone.Cs(capstone.CS_ARCH_X86, m) for m in (capstone.CS_MODE_16, capstone.CS_MODE_32)]
CS16.detail = CS32.detail = True
SEGMENTS = [0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65]        # prefixes


def simulate(programs, fill=None):
    """A program is its input lines; returns the output lines, split into words, of each, and the events.
    fill: the memory outside of the program, if not the usual pattern."""
    with tempfile.NamedTemporaryFile() as image, tempfile.NamedTemporaryFile("r") as events:
        image.write(FILL if fill is None else fill)
        image.flush()
        run = subprocess.run([SIM, image.name, events.name], input="".join(programs), capture_output=True, text=True)
        assert run.returncode == 0, run.stderr
        counts = [int(x) for x in events.read().split()]
    result = [[]]
    for line in run.stdout.splitlines():
        result[-1].append(line.split())
        if line[0] == ".":
            result.append([])
    assert not result.pop() and len(result) == len(programs), "simulator output"
    return result, counts


def descriptor(base, typ, big):
    return struct.pack("<Q", 0xFFFF | (base & 0xFFFFFF) << 16 | typ << 40 | (0x8F | big << 6) << 48 | base >> 24 << 56)


class Reference:
    """Unicorn in protected mode, with its own paging, privilege and segment bases; for one program."""
    def __init__(self):
        self.uc = uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_32)
        uc.mem_map(0, SPACE)
        uc.mem_write(0, FILL)
        self.faulted, self.writes, self.pending, self.ahead = False, [], False, False
        uc.hook_add(unicorn.UC_HOOK_INTR, self.interrupt)
        uc.hook_add(unicorn.UC_HOOK_MEM_WRITE, lambda u, a, adr, n, v, x: self.writes.append((adr, n)))    # physical

    def interrupt(self, uc, n, x):
        self.faulted = n
        uc.emu_stop()

    def start(self, d, user, bases, regs, flags, mode, cr3, memory):
        uc, rpl = self.uc, 3 if user else 0
        table = bytes(8) + b"".join(descriptor(b, 0x9B if i == 1 else 0x93, d) if not user else
                                    descriptor(b, 0xFB if i == 1 else 0xF3, d) for i, b in enumerate(bases))
        uc.mem_write(GDT, table)
        sel = [8 * i + 8 | rpl for i in range(6)]
        uc.reg_write(ux.UC_X86_REG_GDTR, (0, GDT, len(table) - 1, 0))
        uc.mem_write(STUB, struct.pack("<5I", 0, sel[1], 2, 0, sel[2]) + (b"\xcf" if user else b"\xcb"))
        uc.reg_write(ux.UC_X86_REG_ESP, STUB)
        self.faulted = False
        uc.ctl_flush_tb()
        uc.emu_start(STUB + 20, 0xFFFFFFFF, count=1)
        if not user:
            uc.reg_write(ux.UC_X86_REG_SS, sel[2])
        assert not self.faulted and uc.reg_read(ux.UC_X86_REG_CS) == sel[1] and uc.reg_read(ux.UC_X86_REG_SS) == sel[2]
        for i in (0, 3, 4, 5):
            uc.reg_write(SEGS[i], sel[i])
        for r, v in zip(REGS, regs):
            uc.reg_write(r, v)
        uc.reg_write(ux.UC_X86_REG_EFLAGS, flags)
        uc.mem_write(GDT, FILL[GDT:GDT + len(table)])
        uc.mem_write(STUB, FILL[STUB:STUB + 32])
        for a, data in memory:
            uc.mem_write(a, data)
        uc.reg_write(ux.UC_X86_REG_CR4, 0x10 if mode & PSE else 0)
        uc.reg_write(ux.UC_X86_REG_CR3, cr3)
        uc.reg_write(ux.UC_X86_REG_CR0, 0x11 | (1 << 16 if mode & WP else 0) | (1 << 31 if mode & PG else 0))
        uc.ctl_flush_tb()
        return sel

    def step(self, pc, after=0):
        """Runs one instruction. Returns None, "fault", or the reason why it cannot be compared.
        after: the linear address behind it, if a store might write to code. Unicorn's translation
        then ends there; it would not finish a store into a translation that is running."""
        if self.pending:
            return "fault"
        self.faulted, self.writes = False, []
        if after:
            self.uc.ctl_flush_tb()
        try:
            self.uc.emu_start(pc, after, count=1)       # an end that is not mapped would leave a fault pending
        except unicorn.UcError as e:
            return str(e)
        if self.faulted == 8 and self.ahead:            # it still has the fault that did not belong to an instruction
            self.faulted = 14
        if self.faulted == 14:
            # A jump to a page that is not there: it is done, the fault belongs to the next instruction
            self.pending = self.uc.reg_read(ux.UC_X86_REG_EIP) != pc
            return None if self.pending else "fault"
        return "interrupt %d" % self.faulted if self.faulted is not False else None

    def whole(self, pc, after, repeat):
        """The same with all repetitions of a string instruction."""
        writes = []
        for _ in range(100000):
            got = self.step(pc, after)
            writes += self.writes
            if got or not repeat or self.uc.reg_read(ux.UC_X86_REG_EIP) != pc:
                break
        self.writes = writes
        return got

    def u32(self, a):
        return struct.unpack("<I", self.uc.mem_read(a, 4))[0]

    def walk(self, mode, cr3, lin):
        """Physical address and rights, or None."""
        if not mode & PG:
            return lin, P | W | U
        pde = self.u32((cr3 & ~0xFFF) + (lin >> 22) * 4)
        if not pde & P:
            return None
        if mode & PSE and pde & PS:
            return pde & 0xFFC00000 | lin & 0x3FFFFF, pde & 7
        pte = self.u32((pde & ~0xFFF) + (lin >> 12 & 1023) * 4)
        if not pte & P:
            return None
        return pte & ~0xFFF | lin & 0xFFF, pte & pde & 7

    def regs(self):
        return [self.uc.reg_read(r) for r in REGS]

    def flags(self):
        return self.uc.reg_read(ux.UC_X86_REG_EFLAGS) & 0x8D5


def head(flags, seed, eip, count, mode, whcr, cr3, regs, eflags, bases, sel):
    # Random code may reach x87 instructions. CR0.EM ends them with exception 7: test_x87.py has them
    return "P%x %x %x %x %x %x %x\nR%s %x\nS%s\n" % (flags, seed, eip, count, mode | EM, whcr, cr3, " ".join(
        "%x" % r for r in regs), pack(eflags), " ".join("%x" % x for x in bases + sel))


def ranges(rng):
    """Where KEN# is high and WB/WT# low."""
    text = ""
    for c in "KT":
        for _ in range(rng.choice([0, 0, 1, 1, 6])):
            lo = rng.randrange(SPACE) & ~31
            text += "%s%x %x\n" % (c, lo, lo + (32 << rng.randrange(20)))
    return text


EM = 0x80                                       # of the mode
PINS = 0x10000000                               # SMI#, FLUSH# and STPCLK# at random, which programs cannot see
SMM = "D0 0 0 0 0 0 7E330000\n"                  # their base of SMM


def features(rng):
    """Model 8/[F:8]: EFER (order of writes, prefetching) and UWCCR (uncacheable and write-combining memory)"""
    if GEN != 2 or rng.random() < 0.2:
        return ""
    ranges = [rng.randrange(128) << 17 | (0x7FFF & ~rng.choice([0, 1, 7, 0x3F, 0x7F, rng.randrange(128)])) << 2 | rng.choice([0, 1, 2, 2, 3]) for _ in range(2)]
    return "G%x %x %x\n" % (rng.choice([2, 2, 0, 6, 10, rng.randrange(16)]), ranges[1], ranges[0])


def poke(memory):
    return "".join("M%x %s\n" % (a, data.hex()) for a, data in memory)


def page_tables(rng, code_pages, alias):
    """Tables for 16 Mbytes: frames in any order, some shared, some rights missing."""
    bad = rng.choice([0, 0, 0.01, 0.1])
    rights = lambda b=1: P * (rng.random() >= bad * b) | W * (rng.random() >= bad * b) | U * (rng.random() >= bad * b) | \
        A * (rng.random() < .5) | D * (rng.random() < .5) | PWT * (rng.random() < .1) | PCD * (rng.random() < .1) | \
        rng.choice([0, 0, 0, 0x100, 0x200, 0xC00])
    frames = rng.sample(range(0xC00), 0xC00)
    pte = []
    for i in range(4096):
        f = frames[i % 0xC00] if rng.random() < 0.7 else frames[rng.randrange(64)]
        pte.append(f << 12 | rights())
    for i, p in enumerate(code_pages):
        pte[p] = frames[0xB00 + i] << 12 | rights(0.3)
        if rng.random() < 0.9:
            pte[p] |= P | U
    if alias is not None:
        pte[alias] = pte[code_pages[0]] & ~0xFFF | rights(0.1)
    pde = [PT + 4096 * i | rights(0.1) & ~PCD for i in range(4)]
    big = rng.random() < 0.4
    if big:
        for i in range(4):
            if rng.random() < 0.5 and all(p >> 10 != i for p in code_pages + [alias or 0]):
                pde[i] = rng.randrange(3) << 22 | rights(0.3) | PS
    if rng.random() < 0.5:
        pde += [rng.getrandbits(32) & ~P for _ in range(1020)]
    else:                                               # the same again up to 4 Gbytes
        pde = pde * 256
    return [(PD, struct.pack("<1024I", *pde)), (PT, struct.pack("<4096I", *pte))], big


def compare(ref, case, lines, stats):
    """Follows the simulator with Unicorn; returns a message if they differ."""
    d, code, eip, eflags, bases, regs, mode, cr3, memory = case
    ref.start(d, mode & USER, bases, regs, eflags, mode, cr3, memory)
    mask = 0xFFFFFFFF if d else 0xFFFF
    base, pc = bases[1], eip
    disasm = CS32 if d else CS16
    kept = regs, eflags & 0x8D5
    system = eflags & 0x7400
    end = None
    # Pages whose A bit an early fetch may set
    fetched = {(base + eip + i) >> 12 & 0xFFFFF for i in range(-256, len(code) + 512, 256)}

    def instruction():
        got = ref.walk(mode, cr3, (base + pc) & 0xFFFFFFFF)
        if got is None:
            return None
        text = bytes(ref.uc.mem_read(got[0] % SPACE, min(15, 4096 - got[0] % 4096)))
        more = ref.walk(mode, cr3, (base + pc + len(text)) & 0xFFFFFFFF)
        if len(text) < 15 and more:
            text += bytes(ref.uc.mem_read(more[0] % SPACE, 15 - len(text)))
        return next(disasm.disasm(text, pc, 1), None)

    def where(lin, n):
        """Physical addresses of some bytes."""
        found = set()
        for i in range(n):
            got = ref.walk(mode, cr3, (lin + i) & 0xFFFFFFFF)
            if got:
                found.add(got[0])
        return found

    loose = []                                          # assumption A39
    half = set()                                        # pages with the first half of a write whose second half faults: A86
    for w in lines:
        v = [int(x, 16) for x in w[1:]] if w[0] not in ("hang", "limit", "error:", "b") else []
        if w[0] == "c":
            if v[0] and v[1] != pc:
                return "commit at %x, Unicorn at %x" % (v[1], pc)
            for i in range(v[0]):
                after, ins = 0, instruction()
                if ins and ins.mnemonic.split()[-1] in ("in", "insb", "insd", "insw"):
                    stats["left"] += 1                  # code changed to it; test_real.py has the ports
                    return None
                if ins and ref.walk(mode, cr3, (base + pc + ins.size) & 0xFFFFFFFF):
                    after = (base + pc + ins.size) & 0xFFFFFFFF
                cl, ebp = [ref.uc.reg_read(r) for r in (ux.UC_X86_REG_CL, ux.UC_X86_REG_EBP)]
                alias = ins and test_alias(ins.bytes)
                if alias:
                    alias = ref.walk(mode, cr3, (base + pc + alias) & 0xFFFFFFFF)[0]
                    ref.uc.mem_write(alias, bytes([ref.uc.mem_read(alias, 1)[0] & ~8]))
                if ref.pending and ins and (ref.uc.reg_read(ux.UC_X86_REG_CR2) - base - pc) & 0xFFFFFFFF >= ins.size:
                    ref.pending, ref.ahead = False, True    # Unicorn looked further ahead than this instruction
                got = ref.whole(pc, after, bool(ins) and repeats(ins))
                if alias:
                    ref.uc.mem_write(alias, bytes([ref.uc.mem_read(alias, 1)[0] | 8]))
                if got and got[:19] == "Invalid instruction":
                    return "%x is invalid in Unicorn" % pc
                if got == "fault":
                    if ins and not after and ref.uc.reg_read(ux.UC_X86_REG_CR2) == (base + pc + ins.size) & 0xFFFFFFFF and any(x[0] == "f" for x in lines) and \
                            (base + pc) >> 12 != (base + pc + ins.size) >> 12:
                        stats["left"] += 1              # Unicorn sometimes asks for the page behind the instruction before running it
                        return None
                    return "commit at %x, page fault in Unicorn at %x" % (pc, ref.uc.reg_read(ux.UC_X86_REG_CR2))
                if got:
                    stats["left"] += 1                  # outside of the memory
                    return None
                # A write across two pages is reported as one range of physical addresses, so the second part is
                # not seen here. That Unicorn has not finished such an instruction shows all the same
                crossed = any(a % 4096 + n > 4096 for a, n in ref.writes) and ref.uc.reg_read(ux.UC_X86_REG_EIP) == pc
                if after and ref.writes and (crossed or any(set(range(a, a + n)) & where(base + pc, ins.size) for a, n in ref.writes)):
                    stats["left"] += 1                  # it wrote over itself: Unicorn does not finish that
                    return None
                pc = ref.uc.reg_read(ux.UC_X86_REG_EIP) & mask
                stats["instructions"] += 1
                if i == 0 and v[0] == 2 and ref.writes:
                    code_bytes = where(base + pc, 15)
                    if any(set(range(a, a + n)) & code_bytes for a, n in ref.writes):
                        stats["stale"] += 1             # assumption A18: the old instruction may run
                        return None
            kept = ref.regs(), ref.flags()
            free = undefined(ins, cl) if ins else 0
            if ins:
                correct(ref.uc, ins, 4 if d ^ (0x66 in ins.prefix) else 2, ebp, d, lambda at, b: ref.uc.mem_write(
                    ref.walk(mode, cr3, (bases[2] + at) & 0xFFFFFFFF)[0], bytes([b])))
                if ins.mnemonic == "lock neg":
                    a, n = ref.writes[0][0], ins.operands[0].size
                    if a % 4096 + n > 4096:
                        free = 0x8D5                    # only the first of two pages is known; memory is compared at the end
                    ref.uc.reg_write(ux.UC_X86_REG_EFLAGS, ref.uc.reg_read(ux.UC_X86_REG_EFLAGS) & ~0x8D5 |
                                     lock_neg(int.from_bytes(ref.uc.mem_read(a, n), "little"), n))
                kept = ref.regs(), ref.flags()
            if free:
                ref.uc.reg_write(ux.UC_X86_REG_EFLAGS, ref.uc.reg_read(ux.UC_X86_REG_EFLAGS) & ~free | unpack(v[2]) & free)
                kept = kept[0], ref.flags()
            if v[3:] != kept[0]:
                return "registers after %x: %s, Unicorn %s" % (v[1], w[4:], ["%x" % x for x in kept[0]])
            if unpack(v[2]) & 0x8D5 != kept[1]:
                return "flags after %x: %x, Unicorn %x" % (v[1], unpack(v[2]) & 0x8D5, kept[1])
            if system != ref.uc.reg_read(ux.UC_X86_REG_EFLAGS) & 0x7400:
                return "DF, IOPL, NT after %x: %x" % (v[1], system)
        elif w[0] == "k":
            system = v[0] & 0x7400
            if v[0] & 0x100:
                stats["left"] += 1                      # code changed to a POPF that sets TF: test_real.py has single step
                return None
            if any(x < 4 for x in v[1:]):
                stats["left"] += 1                      # ... or to a load of an empty selector: Unicorn lets it be used
                return None
        elif w[0] == "x" and v[2] >> 3:                 # not a page fault
            end, ins = "x", instruction()
            tables = bytes(ref.uc.mem_read(PD, GDT - PD))
            got = ref.whole(pc, 0, bool(ins) and repeats(ins))
            if v[1] & 31 == 6:                          # Unicorn reads the operand of some invalid instructions
                ref.uc.mem_write(PD, tables)
            if got and got[:14] == "Invalid memory":
                stats["left"] += 1                      # outside of the memory
                return None
            got = "interrupt 6" if got and got[:7] == "Invalid" else got
            at = ref.walk(mode, cr3, (base + pc) & 0xFFFFFFFF)
            if not ins and at and ref.uc.mem_read(at[0] % SPACE, 1)[0] == 0xF0:
                got = "interrupt 6"                     # LOCK where it is not allowed: Unicorn does not mind
                if bytes(ref.uc.mem_read(at[0] % SPACE, 15)).lstrip(b"\x26\x2e\x36\x3e\x64\x65\x66\x67\xf0\xf2\xf3")[:1] in [bytes([x]) for x in range(0xD8, 0xE0)] and v[0] == pc and v[1] & 31 == 6:
                    stats["left"] += 1                  # code changed to LOCK and an x87 store, and Unicorn has stored
                    return None
            if ins and ins.mnemonic in ("pop", "mov") and invalid_ext(ins) or \
                    not ins and at and bytes(ref.uc.mem_read(at[0] % SPACE, 15)).lstrip(b"\x26\x2e\x36\x3e\x64\x65\x66\x67\xf2\xf3")[0] in (0x8F, 0xC6, 0xC7):
                if v[0] != pc or v[1] & 31 != 6:
                    return "%s: exception 6 expected" % " ".join(w)
                stats["left"] += 1                      # code changed to it, and Unicorn has run it
                return None
            if ins and ins.mnemonic == "hlt":           # the end of a program at level 3
                if not mode & USER or v[0] != pc or v[1] & 31 != 13 or got != "interrupt 13":
                    return "%s, in Unicorn %s at %x" % (" ".join(w), got, pc)
                continue
            if ins and not_yet(ins) or not ins and at and ref.uc.mem_read(at[0] % SPACE, 1)[0] >> 3 == 0x1B:    # x87, unknown to Capstone
                stats["left"] += 1                      # code changed to it
                return None
            if v[0] != pc or v[2] >> 3 != 4 or got != "interrupt %d" % (v[1] & 31):
                return "%s, in Unicorn %s at %x" % (" ".join(w), got, pc)
            stats["faults"] += 1
        elif w[0] in "xf":
            end = w[0]
            esp = ref.uc.reg_read(ux.UC_X86_REG_ESP)
            ins = instruction()
            if w[0] == "x":
                loose = [ref.walk(mode, cr3, bases[2] + x & 0xFFFFFFFF) for x in below(ins, esp, 0xFFFFFFFF if d else 0xFFFF)]
            if w[0] == "x" and v[0] != pc:
                return "fault at %x, Unicorn at %x" % (v[0], pc)
            got = ref.whole(pc, 0, bool(ins) and repeats(ins))
            if ins and repeats(ins):
                kept = ref.regs(), ref.flags()          # what was done stays done
            if got != "fault" and ins and not_yet(ins) and got and got[:9] == "interrupt":
                stats["left"] += 1                      # code changed to a far jump or INT: there are no tables here
                return None
            if got != "fault":
                return "%s, in Unicorn %s at %x" % (" ".join(w), got, pc)
            cr2 = ref.uc.reg_read(ux.UC_X86_REG_CR2)
            if ins and ins.mnemonic.split()[-1][:4] == "cmps" and w[0] == "x":     # Unicorn begins with the operand at EDI
                seg = bases[SEGMENTS.index(ins.prefix[1])] if ins.prefix[1] in SEGMENTS else bases[3]
                for b, r in (bases[0], ux.UC_X86_REG_EDI), (seg, ux.UC_X86_REG_ESI):
                    a = ref.uc.reg_read(r)
                    operand = {b + x + i & 0xFFFFFFFF for x in (a, a & 0xFFFF) for i in range(4)}
                    fetched |= {x >> 12 for x in operand}
                if v[-2] in operand:                    # both have no access; the core begins with ESI
                    cr2 = v[-2]
            if ins and not cr2 & 0xFFF and v[-2] in [o.mem.disp & 0xFFFFFFFF for o in ins.operands if o.type == 3 and not o.mem.base and not o.mem.index]:
                cr2 = v[-2]                             # a store to a page that had code: Unicorn reports the start of the page
            behind = (base + pc & 0xFFFFFFFF | 0xFFF) + 1
            if ins and w[0] == "x" and v[-2] != cr2 == behind and (base + pc & 0xFFF) + ins.size <= 4096 and ref.walk(mode, cr3, behind) is None:
                stats["left"] += 1                      # Unicorn sometimes asks for the page behind the code first
                return None
            present = ref.walk(mode, cr3, cr2) is not None
            if w[0] == "x" and v[-1] & 2 and not cr2 & 0xFFF:
                half.add((cr2 >> 12) - 1)
            code = v[-1]
            if code & 3 == 3:
                fetched.add(cr2 >> 12)                  # Unicorn may have read the operand before
            stats["fetch faults" if w[0] == "f" else "faults"] += 1
            if v[-2] != cr2 and (w[0] == "x" or v[-2] >> 12 != cr2 >> 12):
                return "%s at %x: CR2 in Unicorn %x" % (" ".join(w), pc, cr2)
            if code & 5 != (4 if mode & USER else 0) | present:
                return "%s: error code" % " ".join(w)
            if w[0] == "f":
                if code & 2:
                    return "write in the code of a fetch fault"
            elif ins is not None:
                stack = ins.id in (capstone.x86.X86_INS_PUSH, capstone.x86.X86_INS_CALL, capstone.x86.X86_INS_PUSHAL,
                                   capstone.x86.X86_INS_PUSHAW)
                reads = [o for o in ins.operands if o.type == capstone.x86.X86_OP_MEM]
                written = [o for o in reads if o.access & capstone.CS_AC_WRITE] or writes(ins)
                top = (bases[2] + (esp if d else esp & 0xFFFF)) & 0xFFFFFFFF
                near = (cr2 - top + 8) & 0xFFFFFFFF < 12
                if any(ins.reg_name(o.mem.base) in ("esp", "sp") for o in reads if o.mem.base):
                    near = near and code & 2            # the operand may lie there as well
                if ins.mnemonic == "enter":                # it also reads the frames before
                    want = code & 2
                elif (written and len(reads) == 1 and ins.id != capstone.x86.X86_INS_POP) or (stack and not reads):
                    want = 2
                elif not written and not stack:
                    want = 0
                else:
                    want = 2 if stack and near else code & 2
                if code & 2 != want:
                    return "%s: %s %s is a %s" % (" ".join(w), ins.mnemonic, ins.op_str, "write" if want else "read")
        elif w[0] == "v":
            end = "v"
            if v[0] != pc:
                return "stopped at %x, Unicorn at %x" % (v[0], pc)
        elif w[0] == "hang" and (ref.step(pc) or "")[:9] == "interrupt":
            stats["left"] += 1                          # code changed to an INT: milestone 5b
            return None
        elif w[0] in ("hang", "error:"):
            return " ".join(w)
        elif w[0] == "limit":
            stats["endless"] += 1
            return None
        elif w[0] == ".":
            stats["clocks"] += v[0]
            if end and (v[3:] != kept[0] or unpack(v[2]) & 0x8D5 != kept[1]):
                return "registers at the end: %s %x, Unicorn %s %x" % (w[4:], unpack(v[2]) & 0x8D5, ["%x" % x for x in kept[0]], kept[1])
    # Memory, after the caches were written back
    want = ref.uc.mem_read(0, SPACE)
    got = bytearray(FILL)
    for a, data in memory:
        got[a:a + len(data)] = data
    for w in lines:
        if w[0] == "m":
            got[int(w[1], 16):int(w[1], 16) + 32] = bytes.fromhex(w[2])
    for x in loose:
        if x:
            got[x[0] % SPACE] = want[x[0] % SPACE]
    if mode & PG:
        for p in half:
            got[PT + p % 4096 * 4] |= D
            want[PT + p % 4096 * 4] |= D
        fetched |= {int(w[1], 16) for w in lines if w[0] == "g"}    # also on paths that were not taken (A23)
        for p in fetched:                               # A bits of pages that were fetched
            for a in (cr3 + (p >> 10) * 4, PT + p % 4096 * 4):
                got[a] |= A
                want[a] |= A
    if got != want:
        a = next(i for i in range(0, SPACE, 4096) if got[i:i + 4096] != want[i:i + 4096])
        a = next(i for i in range(a, a + 4096) if got[i] != want[i])
        return "memory at %x: %s, Unicorn %s" % (a, got[a:a + 8].hex(), want[a:a + 8].hex())
    return None


def check(name, cases, texts, extra=""):
    results, events = simulate(texts)
    stats = dict.fromkeys(["instructions", "clocks", "faults", "fetch faults", "left", "stale", "endless"], 0)
    wrong = 0
    for wrong_at, (case, text, lines) in enumerate(zip(cases, texts, results)):
        message = compare(Reference(), case, lines, stats)
        if message:
            wrong += 1
            if wrong < LIMIT:
                print("%s %d: D=%d %s MODE=%x: %s" % (name, wrong_at, case[0], text.split("\n")[0], case[6], message))
                text = message.replace(",", "").split()
                last = next((int(b, 16) for a, b in zip(text, text[1:]) if a in ("at", "after", "after:") and b[0] in "456" and len(b) == 4), 0) or next((int(w[2], 16) for w in reversed(lines) if w[0] == "c" and w[1] != "0"), case[2])
                code = [i for i in (CS32 if case[0] else CS16).disasm(case[1], case[2])]
                print("    ... " + "; ".join("%x %s %s" % (i.address, i.mnemonic, i.op_str) for i in code if -8 < i.address - last < 3) + " | " + case[1][max(0, last - case[2]):][:8].hex())
    print("%s: %d programs, %s, %d wrong" % (name, len(cases), ", ".join("%d %s" % (v, k) for k, v in stats.items()), wrong))
    print("%s events: %s" % (name, ", ".join("%d %s" % (v, k) for v, k in zip(events, EVENTS))))
    missing = [k for v, k in zip(events, EVENTS) if not v]
    if missing:
        print("%s: never seen: %s" % (name, ", ".join(missing)))
    return wrong


def machine(rng, d, code, eip, smc):
    """Mode, segments, registers and memory for a program."""
    paging = rng.random() < 0.75
    user = paging and rng.random() < 0.5
    mode = (PG if paging else 0) | (USER if user else 0) | (WP if rng.random() < .5 else 0) | \
        rng.choice([0] * 12 + [CD, TRCI])
    if d:
        bases = [0] * 6 if rng.random() < 0.7 else [rng.randrange(0x10000) for _ in range(6)]
    else:
        bases = [rng.randrange(0x10000, 0xA0000) & (-16 if rng.random() < .8 else -1) for _ in range(6)]
    if smc:
        bases[3] = bases[1]
    top = bases[1] + eip
    pages = list(range((top - 32) >> 12, (top + len(code) + 600 >> 12) + 1))
    alias = None
    if smc and paging and d:
        alias = rng.randrange(0x400, 0x800)
    memory, big = page_tables(rng, pages, alias) if paging else ([], False)
    mode |= PSE if big or rng.random() < 0.2 else 0
    # Code
    put = []
    for i, b in enumerate(code):
        lin = top + i
        a = lin
        if paging:
            a = struct.unpack_from("<I", memory[1][1], (lin >> 12) * 4)[0] & ~0xFFF | lin & 0xFFF
        if put and put[-1][0] + len(put[-1][1]) == a:
            put[-1][1].append(b)
        else:
            put.append((a, bytearray([b])))
    memory = memory + [(a, bytes(b)) for a, b in put]
    here = rng.randrange(0x9000, 0xF000)
    if rng.random() < 0.6:                              # all pointers in one place
        regs = [here + rng.randrange(0x60) for _ in range(8)]
        regs[1] = rng.randrange(4)
    else:
        regs = [rng.choice([rng.getrandbits(32) & 0x3FFFF, rng.getrandbits(32) & 0xFFFFFF, 0, 1]) for _ in range(8)]
    regs[4] = rng.randrange(0x1000, 0xF000) if not d else rng.randrange(0x200000, 0x300000)
    if rng.random() < 0.8:
        regs[4] &= ~3
    return mode, bases, regs, memory, alias


def build(rng, count, make, smc):
    cases, texts = [], []
    for _ in range(count):
        d = int(rng.random() < 0.7)
        eip = 0x4000 + rng.choice([rng.randrange(64), 0xF00 + rng.randrange(256)])
        code = make(rng, d)
        eflags = (rng.getrandbits(12) & 0x8D5 | 2) | (0x400 if rng.random() < 0.3 else 0)
        mode, bases, regs, memory, alias = machine(rng, d, code, eip, smc)
        if smc:
            code, memory = finish_smc(rng, d, code, eip, alias, memory, mode, bases[1])
        cr3 = PD if mode & PG else rng.getrandbits(32) & ~0xFFF
        sel = [8 * i + 8 | (3 if mode & USER else 0) for i in range(6)]
        flags = d * 3 | (4 if eflags & 0x400 else 0) | rng.choice([0, 0, 0, 8, IDEAL]) | rng.choice([0, 0, SNOOPS])
        cases.append((d, code, eip, eflags, bases, regs, mode, cr3, memory))
        flags |= rng.choice([0, 0, PINS])
        texts.append(head(flags, rng.getrandbits(31), eip, 2000, mode, rng.choice([0, 1, 2, 5, 8, 0xFF]), cr3, regs,
                          eflags, bases, sel) + (SMM if flags & PINS else "") + features(rng) + ranges(rng) + poke(memory) + "E\n")
    return cases, texts


class Changing(bytes):
    """Code with stores to itself: `stores` has the place of each address and its target,
    `loops` the places of the addresses of loop counters."""


def smc_program(rng, d):
    n, parts, stores, loops, at = 4 if d else 2, [], [], [], 0
    absolute = lambda op, reg, tail: bytes([op, (5 if d else 6) | reg << 3]) + bytes(n) + tail
    count = rng.randrange(8, 30)
    kinds = [rng.choice("ttswwwn") for _ in range(count)]
    # First the instructions, then the values that the stores write
    for k in kinds:
        if k == "t":                                    # MOV register, immediate: any value will do
            parts.append(bytearray([0xB8 | rng.randrange(8) & ~4]) + rng.randbytes(n))
        elif k == "w":
            size = rng.choice([1, n, n])
            reg = rng.random() < 0.3
            parts.append(bytearray(absolute((0x88 if reg else 0xC6) | (size > 1), rng.choice([0, 1, 2, 3]) if reg else 0,
                                            b"" if reg else bytes(size))))
        else:
            parts.append(bytearray(random_instruction(rng, d)))
    # Loops: decrement a counter in memory, then jump back
    loop = rng.randrange(count // 2) if rng.random() < 0.6 else None
    offsets = [sum(map(len, parts[:i])) for i in range(count)] + [sum(map(len, parts))]
    for i, k in enumerate(kinds):
        if k != "w":
            continue
        near = [j for j in range(count) if kinds[j] == "t" and (abs(j - i) < 6 or rng.random() < 0.1)]
        size = 1 if not parts[i][0] & 1 else n
        reg = parts[i][0] < 0xC0
        if near and (not reg or rng.random() < 0.9):
            j = rng.choice(near)
            if size == 1 and not reg and rng.random() < 0.5:
                parts[i][-1] = 0xB8 | rng.randrange(8) & ~4
                to = offsets[j]
            else:
                to = offsets[j] + 1 + (rng.randrange(n) if size == 1 else 0)
                if not reg:
                    parts[i][-size:] = rng.randbytes(size)
        else:                                           # the bytes that are there already, or data near the code
            to = rng.randrange(offsets[-1] - size) if not reg else offsets[-1] + rng.randrange(8, 100)
            stores.append((offsets[i] + 2, to, None if reg else (offsets[i] + 2 + n, size)))
            continue
        stores.append((offsets[i] + 2, to, None))
    code = bytearray(b"".join(parts))
    if loop is not None:
        loops.append(len(code) + 2)
        code += absolute(0xFF, 1, b"")
        code += b"\x0f\x85" + (offsets[loop] - len(code) - 2 - n).to_bytes(n, "little", signed=True)
    code = Changing(code + b"\xf4")
    code.stores, code.loops = stores, loops
    return code


def physical(memory, mode, lin):
    if not mode & PG:
        return lin
    return struct.unpack_from("<I", memory[1][1], (lin >> 12) * 4)[0] & ~0xFFF | lin & 0xFFF


def finish_smc(rng, d, code, eip, alias, memory, mode, base):
    """Fills in the addresses."""
    n, new = 4 if d else 2, bytearray(code)
    for at, to, _ in code.stores:
        a = eip + to
        if alias is not None and rng.random() < 0.5 and base + a >> 12 == base + eip - 32 >> 12:
            a = (alias << 12 | base + a & 0xFFF) - base # the same bytes at another linear address
        new[at:at + n] = (a % (1 << 8 * n)).to_bytes(n, "little")
    counter = eip + 0x800 & ~3
    for at in code.loops:
        new[at:at + n] = counter.to_bytes(n, "little")
    for at, to, same in code.stores:
        if same and not set(range(to, to + same[1])) & set(range(same[0], same[0] + same[1])):
            new[same[0]:same[0] + same[1]] = new[to:to + same[1]]
    memory = [m for m in memory if m[0] in (PD, PT)] if mode & PG else []
    memory += [(physical(memory, mode, base + eip + i), bytes([b])) for i, b in enumerate(new)]
    memory.append((physical(memory, mode, base + counter), struct.pack("<I", rng.randrange(1, 6))))
    return bytes(new), memory


def test_stream(rng, count):
    cases, texts = build(rng, count, program, False)
    return check("stream", cases, texts)


def cache_program(rng, d):
    """A loop over a few pages that compete for the same sectors."""
    n = 4 if d else 2
    pages = [rng.randrange(16 if d else 5) for _ in range(rng.randrange(3, 14))]
    spots = [rng.randrange(0x1000) for _ in range(rng.randrange(1, 4))]
    reg = lambda: rng.choice([0, 1, 2, 3, 5, 7])
    out = b""
    for _ in range(rng.randrange(10, 45)):
        k = rng.random()
        if k < 0.75:
            a = (0x400000 if d else 0x9000) + rng.choice(pages) * 0x1000 + rng.choice(spots) + rng.randrange(-40, 40)
            op = rng.choice([0x88, 0x89, 0x89, 0x8A, 0x8B, 0x8B, 0x01, 0x03, 0x31, 0x3B, 0x28])
            out += b"\x66" * (rng.random() < 0.2) + bytes([op, (5 if d else 6) | reg() << 3]) + a.to_bytes(n, "little")
        elif k < 0.8:                                   # a branch over the next short instruction
            out += bytes([rng.randrange(0x70, 0x80), 1, 0x90])
        else:
            out += bytes([rng.choice([0x01, 0x11, 0x29, 0x31, 0x89]), 0xC0 | reg() << 3 | reg()])
    top = bytes([0xBE]) + rng.randrange(2, 9).to_bytes(n, "little")
    return top + out + b"\x4e\x0f\x85" + (-len(out) - 3 - n).to_bytes(n, "little", signed=True) + b"\xf4"


def test_cache(rng, count):
    cases, texts = build(rng, count // 3, cache_program, False)
    return check("cache", cases, texts)


def vector_program(rng, d):
    parts = []
    for _ in range(rng.randrange(4, 25)):
        parts += vector_instruction(rng, d, False) if rng.random() < 0.7 else [random_instruction(rng, d)]
    return b"".join(parts) + HLT


def test_vector(rng, count):
    cases, texts = build(rng, count, vector_program, False)
    return check("vector", cases, texts)


def test_smc(rng, count):
    cases, texts = build(rng, count, smc_program, True)
    return check("smc", cases, texts)


# ---- the rules of the data sheet, one by one ----------------------------------------------------

INV, SHR, EXC, MOD = range(4)
HLT = b"\xf4"
load = lambda a: b"\xa1" + struct.pack("<I", a)              # MOV EAX, [a]
store = lambda a: b"\xc7\x05" + struct.pack("<II", a, 0x11223344)


class Rule:
    """A chain of programs that keep caches and TLBs, each with what it must show:
    bus   requests of data and page tables, "kind address"; code=True: those of code instead
    lines (address, state in the data cache, in the code cache)
    snoop (address, INV, HIT#, HITM#)
    end   first letter and numbers of the line that ended it; eax: EAX afterwards
    pins  kind, address, byte enables, PCD, PWT of all cycles
    near  the first two cycles of code start within so many clocks; negative: at least
    ask   (kind, address, line, INV, clocks, HIT#, HITM#): inquiry so long after ADS# of this cycle
    boff  (kind, address, clocks): BOFF# then
    other: (address, value) that another bus master writes in front of a locked read
    empty: the caches are written back or, with INVD, only cleared at its end
    """
    # Without prefetching of data, so that the rules of the K6 hold
    def __init__(self, name, more="G0 0 0\n" if GEN else ""):
        self.more = more
        self.name, self.steps, self.at = name, [], 0x4000
        self.start = {}                             # memory of the first step that is not as in FILL

    def step(self, code=b"", bus=None, lines=(), snoop=(), end=None, eax=None, mem=None, code_bus=None, times=None,
             mode=0, whcr=0, ken=(), wt=(), poke=(), flush=False, inv=(), flags=0, eip=None, cr3=PD,
             empty=False, other=(), pins=None, near=None, ask=(), boff=()):
        if eip is None:
            eip, self.at = self.at, self.at + 0x40
        code = b"".join(b"\x0f\x01\x3d" + struct.pack("<I", a) for a in inv) + code      # INVLPG
        if not self.steps:
            self.start = {a + i: v for a, b in poke for i, v in enumerate(bytes(b))}
        text = [(flags, eip, mode, whcr, cr3, empty)]
        text += ["K%x %x\n" % (a, a + 32) for a in ken] + ["T%x %x\n" % (a, a + 32) for a in wt]
        text += ["M%x %s\n" % (a, bytes(b).hex()) for a, b in poke] + ["M%x %s\n" % (eip, (code + HLT).hex())]
        text += ["F\n"] * flush + ["L%x\n" % l[0] for l in lines]
        text += ["Q%x %x\n" % q[:2] for q in snoop] + ["N%x %x\n" % n for n in other]
        text += ["J%s %x %x %x %x\n" % j[:5] for j in ask] + ["H%s %x %x\n" % h for h in boff]
        self.steps.append((text, dict(bus=bus, lines=list(lines), snoop=list(snoop), end=end, eax=eax, mem=mem,
                                      code_bus=code_bus, times=times, pins=pins, near=near, ask=list(ask))))

        return self

    def texts(self):
        out = []
        for i, (text, _) in enumerate(self.steps):
            flags, eip, mode, whcr, cr3, empty = text[0]
            flags |= 3 | IDEAL | BUS | TIMES | (KEEP if i else 0) | (LEAVE if i < len(self.steps) - 1 and not empty else 0)
            regs = [0x11223344, 0, 0, 0, 0x8000, 0, 0, 0]
            out.append(head(flags, 1, eip, 100, mode, whcr, cr3, regs, 2, [0] * 6, [0] * 6) + self.more + "".join(text[1:]) + "E\n")
        return out

    def verify(self, results):
        def same(key, got, want):
            if key in ("lines", "snoop") and not want or key == "end" and want == "v" and got[0] == "v":
                return True
            # Behind the end the simulator goes on to fetch the start of the program
            return got[:len(want) - 1] == want[:-1] if isinstance(want, list) and want[-1:] == [...] else got == want

        for i, ((_, want), lines) in enumerate(zip(self.steps, results)):
            last = next((k for k, w in enumerate(lines) if w[0] in "vxf"), len(lines))
            stop = next((k for k, w in enumerate(lines) if w[0] in "l.e" or (w[0] == "q" and k > last)), len(lines))
            requests = [(w[1], int(w[2], 16)) for w in lines[:stop] if w[0] == "b"]
            clock = [int(w[6], 16) for w in lines[:stop] if w[0] == "b" and "c" in w[1]]
            got = dict(
                bus=["%s %x" % r for r in requests if "c" not in r[0]],
                code_bus=["%s %x" % r for r in requests if "c" in r[0]],
                pins=[" ".join(w[1:6]) for w in lines[:stop] if w[0] == "b" and ("c" in w[1]) == ("c" in (want["pins"] or ["r"])[0].split()[0])],
                near=clock[1] - clock[0] if len(clock) > 1 else None,
                lines=[tuple(int(x, 16) for x in w[1:]) for w in lines if w[0] == "l"],
                snoop=[tuple(int(x, 16) for x in w[1:]) for w in lines if w[0] == "q"],
                end=next((" ".join(w) for w in lines if w[0] in "xfv"), None),
                eax=next(int(w[4], 16) for w in lines if w[0] == "."),
                mem={int(w[1], 16): bytes.fromhex(w[2]) for w in lines if w[0] == "m"},
                times=[(w[2], int(w[1], 16)) for w in lines if w[0] == "u"])
            if want["times"]:
                kinds, gaps = want["times"]
                t = [c for k, c in got["times"] if k in kinds]
                gap = [b - a for a, b in zip(t, t[1:])]
                if isinstance(gaps, str):               # the order in which they finish
                    got["times"], want["times"] = "".join(k for k, _ in got["times"]), gaps
                elif gaps == 2.5:                       # 3 if it was sent back to wait (contradiction C12)
                    got["times"], want["times"] = sorted(set(gap)), [2, 3]
                else:
                    got["times"], want["times"] = gap, [gaps] * len(gap)
            if want["near"] is not None and got["near"] is not None:
                n = want["near"]
                got["near"], want["near"] = (got["near"] <= n if n > 0 else got["near"] >= -n), True
            want["snoop"] = [(j[2],) + j[5:] for j in want.pop("ask")] + [(a, hit, hitm) for a, _, hit, hitm in want["snoop"]]
            if want["mem"] is not None:
                for a, b in want["mem"].items():
                    is_now = bytes(got["mem"][x & ~31][x & 31] if x & ~31 in got["mem"] else self.start.get(x, FILL[x])
                                   for x in range(a, a + len(b)))     # a line that did not change is not printed
                    if is_now != b:
                        return "step %d: memory at %x: %s, expected %s" % (i, a, is_now.hex(), b.hex())
            for key, value in want.items():
                if key != "mem" and value is not None and not same(key, got[key], value):
                    return "step %d: %s: %s, expected %s" % (i, key, got[key], value)
            if any(w[0] in ("hang", "error:") for w in lines):
                return "step %d: hang or error" % i
        return None


def identity(**change):
    """Page tables that map everything to itself; change: p123=entry, d1=entry (hexadecimal page)."""
    pte = [i << 12 | A | D | P | W | U for i in range(4096)]
    pde = [PT + 4096 * i | A | P | W | U for i in range(4)] + [0] * 1020
    for name, value in change.items():
        (pte if name[0] == "p" else pde)[int(name[1:], 16)] = value
    return (PD, struct.pack("<1024I", *pde)), (PT, struct.pack("<4096I", *pte))


def rules():
    word = lambda a: struct.unpack("<I", FILL[a:a + 4])[0]
    entry = lambda i, value: (PT + 4 * i, struct.pack("<I", value))
    ALL = P | W | U | A | D
    X, Y = 0x123400, 0x345600                                   # two addresses of different sets
    R = Rule
    yield R("read: exclusive, no bus at the hit").step(load(X), ["BC %x" % X], [(X, EXC, 0)], eax=word(X)).step(
        load(X + 4), [], eax=word(X + 4)).step(load(X + 32), ["BC %x" % (X + 32)], [(X, EXC, 0), (X + 32, EXC, 0)])
    yield R("read: shared if WB/WT# is low").step(load(X), ["BC %x" % X], [(X, SHR, 0)], wt=[X])
    yield R("read: not kept if KEN# is high").step(load(X), ["BC %x" % X], [(X, INV, 0)], ken=[X], eax=word(X)).step(
        load(X), ["BC %x" % X], ken=[X])
    for name, mode in ("CR0.CD", CD), ("TR12.CI", TRCI):
        yield R("read: single with %s, hits still count" % name).step(load(X), ["r %x" % X], [(X, INV, 0)], mode=mode).step(
            load(X)).step(load(X), [], [(X, EXC, 0)], mode=mode)
    own = ["r c00000", "r c01010"]                              # the walk for the code of these programs
    yield R("read: PCD and PWT of the page").step(b"", [], poke=identity(p123=X & ~0xFFF | ALL | PCD, p345=Y & ~0xFFF | ALL | PWT)).step(
        load(X) + load(Y), own + ["r c00000", "r %x" % (PT + 0x48C & ~7), "r %x" % X, "r c00000", "r %x" % (PT + 0xD14 & ~7), "BC %x" % Y],
        [(X, INV, 0), (Y, SHR, 0)], mode=PG)
    yield R("write: invalid, no allocate").step(store(X), ["w %x" % X], [(X, INV, 0)], mem=None).step(
        b"", mem={X: b"\x44\x33\x22\x11"})
    yield R("write: exclusive, then modified").step(load(X)).step(store(X), [], [(X, MOD, 0)]).step(
        store(X + 8), [], [(X, MOD, 0)]).step(b"", mem={X: b"\x44\x33\x22\x11" + FILL[X + 4:X + 8] + b"\x44\x33\x22\x11"})
    yield R("write: shared, WB/WT# decides").step(load(X), wt=[X]).step(store(X), ["w %x" % X], [(X, SHR, 0)], wt=[X]).step(
        store(X), ["w %x" % X], [(X, EXC, 0)]).step(store(X), [], [(X, MOD, 0)])
    yield R("write: shared stays shared with PWT").step(load(X), poke=identity(p123=X & ~0xFFF | ALL | PWT), mode=PG).step(
        store(X), ["w %x" % X], [(X, SHR, 0)], mode=PG)
    yield R("write: hits stay in the cache with CD = NW = 1").step(load(X) + load(Y), wt=[X]).step(
        store(X) + store(Y), [], [(X, SHR, 0), (Y, MOD, 0)], mode=CD | NW)
    yield R("write: through and in the cache with CD = 1, NW = 0").step(load(X), wt=[X]).step(
        store(X), ["w %x" % X], [(X, SHR, 0)], mode=CD, wt=[X])
    yield R("write allocate: page of the last fill").step(load(X)).step(store(X + 0x80), ["BC %x" % (X + 0x80)], [(X + 0x80, MOD, 0)]).step(
        load(Y)).step(store(X + 0x100), ["w %x" % (X + 0x100)], [(X + 0x100, INV, 0)])
    yield R("write allocate: sector").step(load(X)).step(load(Y)).step(store(X + 32), ["BC %x" % (X + 32)], [(X, EXC, 0), (X + 32, MOD, 0)])
    yield R("write allocate: limit of 4 Mbytes").step(store(0x3FFFE0), ["BC 3fffe0"], [(0x3FFFE0, MOD, 0)], whcr=2).step(
        store(0x400000), ["w 400000"], whcr=2).step(store(0x400000), ["BC 400000"], whcr=4)
    yield R("write allocate: 640 Kbytes to 1 Mbyte").step(store(0x9FFE0), ["BC 9ffe0"], whcr=0xFE).step(
        store(0xA0000), ["w a0000"], whcr=0xFE).step(store(0xFFFE0), ["w fffe0"], whcr=0xFF).step(store(0x100000), ["BC 100000"], whcr=0xFE)
    yield R("write allocate: 15 to 16 Mbytes").step(store(0xEFFFE0), ["BC efffe0"], whcr=0xFE).step(
        store(0xF00000), ["w f00000"], whcr=0xFE).step(store(0xFFFFE0), ["w ffffe0"], whcr=0xFE).step(
        store(0xF00000), ["BC f00000"], whcr=0xFF)
    yield R("write allocate: KEN# high").step(store(X), ["BC %x" % X, "w %x" % X], [(X, INV, 0)], whcr=0xFE, ken=[X]).step(
        b"", mem={X: b"\x44\x33\x22\x11"})
    yield R("write allocate: not with CD or PCD").step(store(X), ["w %x" % X], whcr=0xFE, mode=CD).step(
        store(X), None, [(X, INV, 0)], whcr=0xFE, mode=PG, poke=identity(p123=X & ~0xFFF | ALL | PCD))
    yield R("inquire: INV = 0 makes shared").step(load(X) + load(Y) + store(Y), snoop=[(X, 0, 1, 0), (Y, 0, 1, 1), (X + 32, 0, 0, 0)]).step(
        b"", [], [(X, SHR, 0), (Y, SHR, 0)], mem={}).step(b"", mem={Y: b"\x44\x33\x22\x11"}, flags=INVD)
    yield R("inquire: INV = 1 makes invalid").step(load(X) + load(Y) + store(Y), snoop=[(X, 1, 1, 0), (Y, 1, 1, 1)]).step(
        b"", [], [(X, INV, 0), (Y, INV, 0)]).step(b"", mem={Y: b"\x44\x33\x22\x11"}, flags=INVD)
    yield R("inquire: code cache").step(b"", eip=X, snoop=[(X, 0, 1, 0)]).step(b"", lines=[(X, 0, 1)], snoop=[(X, 1, 1, 0)]).step(
        b"", lines=[(X, 0, 0)])
    yield R("INVD forgets modified lines, WBINVD writes them").step(load(X) + store(X)).step(b"", mem={X: FILL[X:X + 4]}, flags=INVD)
    for name, flags in ("INVD", INVD), ("WBINVD", 0):
        yield R("%s empties both caches" % name).step(eip=Y, lines=[(Y, 0, 1), (Y + 32, 0, 1)]).step(load(X) + store(X) + load(X + 0x4000), lines=[(X, MOD, 0)], flags=flags, empty=True).step(
            load(X), ["BC %x" % X], [(X + 0x4000, INV, 0), (Y, 0, 0), (Y + 32, 0, 0)],
            eax=word(X))
    way = 0x4000
    a, b, c = X, X + way, X + 2 * way
    yield R("data sectors: least recently allocated is replaced").step(load(a) + load(a + 32) + load(b)).step(load(a), []).step(
        load(c), ["BC %x" % c], [(a, INV, 0), (a + 32, INV, 0), (b, EXC, 0), (c, EXC, 0), (c + 32, INV, 0)])
    yield R("data sectors: both modified lines are written back").step(
        load(a) + store(a) + load(a + 32) + store(a + 32) + load(b)).step(
        load(c), ["BC %x" % c, "W %x" % a, "W %x" % (a + 32)], [(a, INV, 0), (b, EXC, 0), (c, EXC, 0)]).step(
        b"", mem={a: b"\x44\x33\x22\x11", a + 32: b"\x44\x33\x22\x11"}, flags=INVD)
    yield R("data sectors: second line modified only").step(load(a) + load(a + 32) + store(a + 32) + load(b)).step(
        load(c), ["BC %x" % c, "W %x" % (a + 32)])
    for n in range(24):
        yield R("data sectors: a store hits one that is being replaced, %d" % n).step(
            load(a) + load(a + 32) + store(a + 32) + load(b)).step(load(c) + b"\x90" * n + store(a)).step(
            b"", mem={a: b"\x44\x33\x22\x11", a + 32: b"\x44\x33\x22\x11"})
    last = 0x103FE0
    yield R("write back: the last line of the last sector").step(load(last) + load(last + way) + store(last + way), lines=[
        (last, EXC, 0), (last + way, MOD, 0)]).step(b"", mem={last + way: b"\x44\x33\x22\x11"})
    yield R("write allocate: the page of the last fill is forgotten by INVD").step(load(X), flags=INVD, empty=True).step(
        store(X + 0x80), ["w %x" % (X + 0x80)])
    yield R("code sectors: least recently used is replaced").step(eip=a).step(eip=b).step(eip=a).step(eip=c).step(
        b"", lines=[(a, 0, 1), (a + 32, 0, 1), (b, 0, 0), (b + 32, 0, 0), (c, 0, 1)])
    yield R("code sectors: the other line of the old sector goes").step(eip=a).step(eip=b).step(
        eip=c + 32, lines=[(a, 0, 0), (a + 32, 0, 0), (c, 0, 0), (c + 32, 0, 1), (b, 0, 1), (b + 32, 0, 1)])
    yield R("code: second line is fetched after the first").step(eip=X, code_bus=["BcC %x" % X, "BcC %x" % (X + 32)])
    yield R("code: first line is not fetched after the second").step(eip=X + 32, code_bus=["BcC %x" % (X + 32)], lines=[
        (X + 32, 0, 1), (X, 0, 0)]).step(eip=X, code_bus=["BcC %x" % X], lines=[(X, 0, 1), (X + 32, 0, 1)])
    yield R("code: not cacheable").step().step(b"\x90" * 24, eip=X, mode=CD, code_bus=["rc %x" % (X + 8 * i) for i in range(4)] + [...], lines=[(X, 0, 0)])
    yield R("exclusion: code miss takes a modified data line").step(load(X) + store(X) + load(X + 8), poke=[(X, b"\xf4" * 32)]).step(
        eip=X + 8, bus=["W %x" % X], lines=[(X, INV, 1)])
    yield R("exclusion: read takes a code line").step(eip=X).step(load(X), ["BC %x" % X], [(X, EXC, 0), (X + 32, 0, 1)])
    yield R("exclusion: write takes a code line").step(eip=X).step(store(X + 4), ["w %x" % X], [(X, INV, 0), (X + 32, 0, 1)])

    # ---- Translation ----
    walk = lambda a: ["r c00000", "r %x" % (PT + (a >> 12) * 4 & ~7)]
    yield R("TLB: one walk, valid until CR3 is written").step(load(X), own + walk(X) + ["BC %x" % X], mode=PG, poke=identity()).step(
        load(X), [], mode=PG, poke=[entry(X >> 12, Y & ~0xFFF | ALL)], eax=word(X)).step(
        load(X), own + walk(X) + ["BC %x" % (Y & ~0xFFF | X & 0xFFF)], mode=PG, flush=True, eax=word(Y & ~0xFFF | X & 0xFFF))
    yield R("TLB: INVLPG drops one page").step(load(X) + load(Y), mode=PG, poke=identity()).step(
        load(X) + load(Y), walk(X), mode=PG, inv=[X])
    yield R("TLB: INVLPG drops it from either way, and the other page stays").step(
        load(0x100000) + load(0x140040), mode=PG, poke=identity()).step(
        load(0x100000) + load(0x140040), walk(0x140040), mode=PG, inv=[0x140000]).step(
        load(0x100000) + load(0x140040), walk(0x100000), mode=PG, inv=[0x100000])
    yield R("TLB: a page looked up again for a right keeps its place").step(
        load(0x140040) + load(0x100000), mode=PG, poke=identity(p100=0x100000 | P | W | A)).step(
        store(0x100000), mode=PG).step(load(0x140040) + load(0x100000), [], mode=PG)
    big = {"d%x" % i: (i - 1) << 22 | P | W | A | PS for i in range(1, 5)}
    four = b"".join(load(i * 0x400000 + 0x300000 + 32 * i) for i in range(1, 5))
    yield R("TLB: so does one of 4 Mbytes").step(four, mode=PG | PSE, poke=identity(**big)).step(
        store(0x1300080), mode=PG | PSE).step(four, [], mode=PG | PSE)
    yield R("TLB: INVLPG drops a 4-Mbyte page").step(load(X + 0x400000), own + ["r c00000", "BC %x" % (X + 0x800000)], mode=PG | PSE,
        poke=identity(d1=0x800000 | ALL | PS)).step(load(X + 0x400000), [], mode=PG | PSE).step(
        load(X + 0x400000), ["r c00000"], mode=PG | PSE, inv=[0x7FF000])
    yield R("TLB: PS counts only with CR4.PSE").step(load(X), own + walk(X) + ["BC %x" % X], mode=PG, poke=identity(d0=PT | ALL | PS))
    p0, p1, p2 = 0x100000, 0x140040, 0x180080                  # one set of the data TLB, three of the cache
    yield R("TLB: data, two ways, least recently used").step(load(p0) + load(p1), mode=PG, poke=identity()).step(
        load(p0), [], mode=PG).step(load(p2), mode=PG).step(load(p0), [], mode=PG).step(
        load(p1), walk(p1), mode=PG)
    yield R("TLB: code, direct mapped").step(eip=0x104000, mode=PG, poke=identity()).step(eip=0x144000, mode=PG).step(
        eip=0x104000, bus=["r c00000", "r c01410"], code_bus=[], mode=PG).step(eip=0x104000, bus=[], mode=PG)
    yield R("A and D: written once, in a locked sequence").step(load(X), own + ["r c00000", "r c01488", "rL c01488", "wL c01488", "BC %x" % X],
        mode=PG, poke=identity(p123=X & ~0xFFF | P | W)).step(store(X), ["r c00000", "r c01488", "rL c01488", "wL c01488"], mode=PG).step(
        store(X), [], mode=PG).step(b"", mem={PT + 0x48C: struct.pack("<I", X & ~0xFFF | P | W | A | D)})
    yield R("A of the directory, D of a 4-Mbyte page").step(store(0x400000), own + ["r c00000", "rL c00000", "wL c00000", "w 800000"],
        mode=PG | PSE, poke=identity(d1=0x800000 | P | W | PS)).step(b"", mem={PD + 4: struct.pack("<I", 0x800000 | P | W | PS | A | D)})
    p = X & ~0xFFF | P | W
    yield R("A and D: another bus master takes the page away").step(store(X), own + ["r c00000", "r c01488", "rL c01488", "wL c01488"],
        end="x 4000 %x 2" % X, mode=PG, poke=identity(p123=p), other=[(PT + 0x48C, p & ~P)]).step(
        b"", mem={PT + 0x48C: struct.pack("<I", p & ~P)})
    yield R("A and D: another bus master changes the page").step(load(X), own + ["r c00000", "r c01488", "rL c01488", "wL c01488",
        "BC %x" % (Y & ~0xFFF | X & 0xFFF)], mode=PG, poke=identity(p123=p), other=[(PT + 0x48C, Y & ~0xFFF | P | W)])
    yield R("a right just granted counts without INVLPG").step(load(X), mode=PG | WP, poke=identity(p123=X & ~0xFFF | P | A)).step(
        store(X), end="v", mode=PG | WP, poke=[entry(X >> 12, X & ~0xFFF | P | A | W)])
    yield R("page tables in the data cache are written back first").step(load(PT + 0x48C) + store(PT + 0x48C), own + [
        "r c00008", "r c04000", "BC c01488"], [(PT + 0x480, MOD, 0)], mode=PG, poke=identity(p123=X & ~0xFFF | ALL)).step(
        load(X), ["r c00000", "W c01480", "r c01488"], [(PT + 0x480, INV, 0)], end="x 4040 %x 0" % X, mode=PG)
    for name, bits, mode, op, code in (
            ("not present, read", 0, 0, load, 0), ("not present, write", 0, 0, store, 2),
            ("not present, user", 0, USER, store, 6), ("read only, user", P | U, USER, store, 7),
            ("read only, supervisor and WP", P | U, WP, store, 3), ("read only, supervisor", P | U, 0, store, None),
            ("supervisor page, user", P | W, USER, load, 5), ("supervisor page, supervisor", P | W, 0, load, None)):
        yield R("fault: " + name).step(op(X), end="v" if code is None else "x 4000 %x %x" % (X, code), mode=PG | mode,
                                       poke=identity(p123=X & ~0xFFF | bits), eax=None if code is None else 0x11223344)
        if bits:
            yield R("fault: %s, by the directory" % name).step(op(X + 0x400000), mode=PG | mode,
                end="v" if code is None else "x 4000 %x %x" % (X + 0x400000, code), poke=identity(d1=PT | bits))
            yield R("fault: %s, 4 Mbytes" % name).step(op(X + 0x400000), mode=PG | PSE | mode,
                end="v" if code is None else "x 4000 %x %x" % (X + 0x400000, code), poke=identity(d1=bits | PS))
    yield R("fault: user reads a supervisor line that is in cache and TLB").step(load(X), mode=PG, poke=identity(p123=X & ~0xFFF | P | W)).step(
        load(X), end="x 4040 %x 5" % X, eax=0x11223344, mode=PG | USER)
    yield R("fault: user runs supervisor code that is in cache and TLB").step(eip=X, mode=PG, poke=identity(p123=X & ~0xFFF | P | W)).step(
        eip=X, end="f %x 5" % X, mode=PG | USER)
    yield R("fault: write protection set after the page was used").step(store(X), mode=PG, poke=identity(p123=X & ~0xFFF | P)).step(
        store(X), end="x 4040 %x 3" % X, mode=PG | WP)
    for name, a in ("store", X | 0xFFE), ("store, first part refused", X - 0x1000 | 0xFFE):
        bad = (a >> 12) + ("first" not in name)
        yield R("fault: split %s writes nothing" % name).step(store(a), end="x 4000 %x 2" % (a if a >> 12 == bad else (a | 0xFFF) + 1),
            mode=PG, poke=identity(**{"p%x" % bad: 0}), mem={a: FILL[a:a + 4]})

    for name, a in ("load", X | 0xFFE), ("load, first part refused", X - 0x1000 | 0xFFE):
        bad = (a >> 12) + ("first" not in name)
        yield R("fault: split %s, address" % name).step(load(a), end="x 4000 %x 0" % (a if a >> 12 == bad else (a | 0xFFF) + 1),
            mode=PG, poke=identity(**{"p%x" % bad: 0}), eax=0x11223344)
    yield R("a store to a page table counts for the next instruction").step(
        b"\xc7\x05" + struct.pack("<II", PT + 0x48C, X & ~0xFFF | ALL) + load(X), end="v", mode=PG, poke=identity(p123=0), eax=word(X))

    # ---- Order of accesses ----
    slow = b"\x31\xc0" + b"\x8b\x00" * 4 + b"\x40\x48" * 4 + b"\x85\xc0\x74\x05"     # decided late, predicted wrongly
    yield R("order: no read on a path that is found wrong later").step(slow + load(X), end="v 401b", poke=[(0, bytes(4))]).step(
        slow + load(Y), [], end="v 405b").step(slow + load(Y + 7), [], end="v 409b")
    for n in range(1, 5):                                       # the right path starts in a line that is not in the cache
        jump = b"\x31\xc0" + b"\x8b\x00" * 4 + b"\x40\x48" * n + b"\x85\xc0\x74"
        jump += bytes([0x7F - len(jump)]) + b"\xe9" + struct.pack("<I", 0x500000 - 0x5006 - len(jump))
        jump += b"\x90" * (0x80 - len(jump))
        yield R("order: a page fault of fetching on such a path, %d" % n).step(jump, eip=0x5000, end="v 5080", mode=PG,
            poke=(*identity(d1=0), (0, bytes(4))), snoop=[(0x5080, 1, 1, 0)]).step(jump, eip=0x5000, end="v 5080", mode=PG)
    for at in 0, 5, 8, 11:                                      # with a write to X + 5 to X + 8
        code = b"\x89\x1d" + struct.pack("<I", X + 5) + load(X + at)
        now = bytearray(b"\x99" * 16)
        now[5:9] = bytes(4)
        yield R("order: read of 4 bytes at %d behind a split write" % at).step(load(X) + load(Y), poke=[(X, b"\x99" * 16)]).step(
            code, eip=0x5000, snoop=[(X, 1, 1, 1)]).step(load(X), poke=[(X, b"\x99" * 16)]).step(
            code, eip=0x5000, eax=struct.unpack_from("<I", now, at)[0])
    yield R("order: no read on a path that was not taken").step(b"\x31\xc0\x74\x05" + load(X), [], ken=[X], end="v")
    yield R("order: read waits for an older write").step(store(X) + load(Y), ["w %x" % X, "BC %x" % Y])
    yield R("order: read of the bytes just written").step(store(X) + load(X), ["w %x" % X], eax=0x11223344)
    early = b"\x8b\x15" + struct.pack("<I", Y) + b"\xa0" + struct.pack("<I", X + 5) + b"\x89\x1d" + struct.pack("<I", X + 5)
    yield R("order: read before a younger split write of the same bytes").step(early, eip=0x5000, snoop=[(X, 1, 1, 1), (Y, 1, 1, 0)]).step(
        early, eip=0x5000, poke=[(X + 5, b"\x99")], eax=0x11223399)
    yield R("order: read of more than was written").step(b"\xa2" + struct.pack("<I", X + 1) + load(X), ["w %x" % X, "BC %x" % X],
                                                       eax=word(X) & 0xFFFF00FF | 0x4400)

    for prefixes in b"\x67", b"\x66\x2e", b"\xf3\x66\x67":
        yield R("prefixes stay while an instruction for the ROM waits, %d" % len(prefixes)).step(
            load(X) + prefixes + HLT, end="v 4005").step(load(X) + b"\x40" + prefixes + HLT, end="v 4046")

    # A store changes the first of four prefixes from 66 to NOP; it is the last byte of a line
    # that holds nothing else of what runs. Or it changes a jump whose last bytes are alone in theirs
    for n in range(24):
        to = lambda a: b"\x90" * n + b"\xeb" + bytes([a - 0x5009 - n])
        code = b"\xb0\x90\xa2" + struct.pack("<I", 0x505F) + to(0x505F)
        code += b"\x90" * (0x5F - len(code)) + b"\x66\x3e\x3e\x3e\xb8\x11\x22\x90\x90"
        yield R("self-modifying code: a prefix that was taken already, %d" % n).step(code, eip=0x5000, snoop=[(0x5040, 1, 1, 0)]).step(
            code[0x5F:], eip=0x505F).step(code, eip=0x5000, eax=0x90902211)
        code = b"\xb0\x6c\xa2" + struct.pack("<I", 0x5040) + to(0x503F)
        code += b"\x90" * (0x3F - len(code)) + b"\xe9\x5c\x00\x00\x00"
        code += b"\x90" * (0xA0 - len(code)) + b"\xb8\x11\x11\x11\x11\xf4" + b"\x90" * 10 + b"\xb8\x22\x22\x22\x22"
        yield R("self-modifying code: the last byte of a jump, %d" % n).step(code, eip=0x5000, snoop=[(0x5040, 1, 1, 0)]).step(
            code[0x3F:], eip=0x503F, eax=0x11111111).step(code, eip=0x5000, eax=0x22222222)
    # A store turns the access behind it into a LEA while a slow read in its own group is under way
    for n in range(4):
        for op, name in (b"\x88\x1d", "write"), (b"\x8a\x1d", "read"):
            code = b"\xb0\x8d" + b"\x90" * n + b"\x88\x05" + struct.pack("<I", 0x500E + n)
            code += b"\x8b\x15" + struct.pack("<I", Y) + op + struct.pack("<I", X)
            for mode in 0, PG:
                yield R("self-modifying code: a %s that is taken back, %d%s" % (name, n, ", paging" if mode else "")).step(
                    code, eip=0x5000, mode=mode, ken=[Y], poke=identity(p123=X & ~0xFFF | P | W, p345=Y & ~0xFFF | ALL | PCD)).step(
                    code, eip=0x5000, mode=mode, ken=[Y], eax=0x1122338D,
                    mem={X: FILL[X:X + 4], PT + 0x48C: struct.pack("<I", X & ~0xFFF | P | W)})

    # ---- The bus ----
    NEXT, EWBE, A20 = 0x1000, 0x4000, 0x2000
    slow = lambda n: n << 16
    byte = lambda a: b"\xa0" + struct.pack("<I", a)
    a, b, c = X, X + way, X + 2 * way
    for at in range(8):
        for size, op in (1, byte), (2, lambda a: b"\x66" + load(a)), (4, load):
            be = (1 << size) - 1 << at
            pins = ["r %x %x 1 0" % (X + i // 2 * 8, (be >> 4 * i & 15) << 4 * (i & 1)) for i in range(3) if be >> 4 * i & 15]
            yield R("bus: byte enables of a read of %d at %d" % (size, at)).step(
                op(X + at), pins=pins + [...], mode=CD)
    yield R("bus: PCD with CR0.CD").step(
        store(X), pins=["w %x f 1 0" % X, ...], mode=CD).step(
        store(X), pins=["w %x f 0 0" % X])
    yield R("bus: PCD of uncached code").step().step(b"\x90" * 16, eip=X, mode=CD, pins=["rc %x ff 1 0" % X, "rc %x ff 1 0" % (X + 8), ...])
    yield R("bus: PCD and PWT of pages").step(mode=PG, poke=identity(
        p123=X & ~0xFFF | ALL | PCD, p345=Y & ~0xFFF | ALL | PWT)).step(load(X) + store(X) + load(Y) + store(Y), mode=PG, pins=[
        "r c00000 f 0 0", "r %x f0 0 0" % (PT + 0x488), "r %x f 1 0" % X, "w %x f 1 0" % X,
        "r c00000 f 0 0", "r %x f0 0 0" % (PT + 0xD10), "BC %x f 0 1" % Y, "w %x f 0 1" % Y])
    yield R("bus: PCD and PWT of the tables").step(mode=PG, poke=[*identity()[1:], (PD, struct.pack(
        "<I", PT | ALL | PWT))]).step(load(X), mode=PG, cr3=PD | PCD, pins=[
        "r c00000 f 1 0", "r %x f0 0 1" % (PT + 0x488), "BC %x f 0 0" % X])
    yield R("bus: code lines overlap with NA#").step().step(eip=X, near=4, flags=NEXT)
    yield R("bus: code lines do not overlap without NA#").step().step(eip=X, near=-6)
    yield R("bus: nor if KEN# is high").step().step(b"\x90" * 16, eip=X, code_bus=["BcC %x" % X, "BcC %x" % (X + 8), ...], ken=[X], flags=NEXT)
    for flags in 0, NEXT:
        yield R("bus: the second code line is modified in the data cache" + ", NA#" * (flags > 0)).step(
            load(X + 32) + b"\xc7\x05" + struct.pack("<I", X + 32) + b"\x40\x40\x40\xf4", poke=[(X, b"\x90" * 32)]).step(
            b"\xe9" + struct.pack("<I", X - 0x4045), eip=0x4040, bus=["W %x" % (X + 32)], flags=flags, end="v %x" % (X + 35),
            lines=[(X, 0, 1), (X + 32, 0, 1)], eax=0x11223347)
    for inv in 0, 1:
        for at in 1, 3, 8, 9, 10, 11:
            t = "INV = %d, clock %d" % (inv, at)
            keep = INV if inv else SHR
            yield R("bus: inquiry while a line is read, " + t).step(load(X), ["BC %x" % X], [(X, keep, 0)], flags=slow(8),
                       ask=[("BC", X, X, inv, at, 1, 0)], eax=word(X))
            yield R("bus: inquiry for the line beside it, " + t).step(load(X), ["BC %x" % X], [(X, EXC, 0)], flags=slow(8),
                       ask=[("BC", X, X + 32, inv, at, 0, 0)], eax=word(X))
            yield R("bus: inquiry while a line is allocated, " + t).step(
                store(X), ["BC %x" % X] + ["w %x" % X] * (at < 10), [(X, INV if inv else EXC if at < 10 else SHR, 0)],
                whcr=0xFE, flags=slow(8), ask=[("BC", X, X, inv, at, 1, at > 9)]).step(mem={X: b"\x44\x33\x22\x11"}, flags=INVD)
            # The program starts elsewhere, so that the line is not read again at its end
            yield R("bus: inquiry while code is read, " + t).step().step(b"\xe9" + struct.pack("<I", X - 0x4045), eip=0x4040,
                poke=[(X, b"\x40" * 8 + HLT)], flags=slow(8), ask=[("BcC", X, X, inv, at, 1, 0)],
                lines=[(X, 0, not inv), (X + 32, 0, 1)], eax=0x1122334C, end="v %x" % (X + 8))
            for name, more in ("", 0), (" that overlaps", NEXT):
                yield R("bus: inquiry while the second code line%s is read, %s" % (name, t)).step().step(
                    b"\xe9" + struct.pack("<I", X - 0x4045), eip=0x4040, poke=[(X, b"\x40" * 8 + HLT)], flags=slow(8) | more,
                    ask=[("BcC", X + 32, X + 32, inv, at, 1, 0)], lines=[(X, 0, 1), (X + 32, 0, not inv)], eax=0x1122334C)
        yield R("bus: inquiry for a line that waits to be replaced, INV = %d" % inv).step(load(a) + store(a) + load(b)).step(
            load(c), ["BC %x" % c, "W %x" % a], [(a, INV, 0), (c, EXC, 0)], flags=slow(8),
            ask=[("BC", c, a, inv, 1, 1, 1)]).step(mem={a: b"\x44\x33\x22\x11"}, flags=INVD)
        for at in 0, 1, 4, 7:                                   # it has left the cache, but the bus unit has no room yet
            yield R("bus: inquiry for a line that waits for the bus unit, INV = %d, clock %d" % (inv, at)).step(
                load(a) + store(a) + load(a + 32) + store(a + 32) + load(b)).step(
                load(c) + load(Y), ["BC %x" % c, "W %x" % a, "W %x" % (a + 32), "BC %x" % Y],
                [(a, INV, 0), (a + 32, INV, 0), (c, EXC, 0)], flags=slow(8), ask=[("W", a, a + 32, inv, at, 1, 1)]).step(mem={a: b"\x44\x33\x22\x11", a + 32: b"\x44\x33\x22\x11"}, flags=INVD)
        for at in range(9):
            yield R("bus: inquiry for a line that is written back, INV = %d, clock %d" % (inv, at)).step(
                load(a) + store(a) + load(b)).step(
                load(c), ["BC %x" % c, "W %x" % a], [(a, INV, 0), (c, EXC, 0)], flags=slow(4),
                ask=[("W", a, a, inv, at, at < 4, at < 4)]).step(mem={a: b"\x44\x33\x22\x11"}, flags=INVD)
    for n in range(1, 7):
        yield R("bus: BOFF# in a line fill, clock %d" % n).step(load(X), ["BC %x" % X] * 2, [(X, EXC, 0)], flags=slow(3), boff=[("BC", X, n)], eax=word(X))
    for n in range(1, 4):
        yield R("bus: BOFF# in a write, clock %d" % n).step(store(X), ["w %x" % X] * 2, flags=slow(3), boff=[("w", X, n)], mem={X: b"\x44\x33\x22\x11"})
    yield R("bus: LOCK# stays on while an inquiry gets its line").step(load(Y) + store(Y), mode=PG, poke=identity(p123=X & ~0xFFF | P | W)).step(
        load(X), ["r c00000", "r c01488", "rL c01488", "WL %x" % Y, "wL c01488", "BC %x" % X], mode=PG, flags=slow(8),
        ask=[("rL", 0xC01488, Y, 1, 1, 1, 1)])
    # EWBE#: a write to a line of the cache waits until the write before it is out
    yield R("bus: EWBE# high holds a write to the cache").step(load(X) + b"\x90" * 0x20).step(
        store(Y) + store(X), ["w %x" % Y, "BC %x" % X], [(X, MOD, 0)], flags=EWBE, ask=[("w", Y, X, 1, 12, 1, 0)])
    yield R("bus: EWBE# low does not").step(load(X) + b"\x90" * 0x20).step(
        store(Y) + store(X), ["w %x" % Y], [(X, INV, 0)], ask=[("w", Y, X, 1, 12, 1, 1)])
    yield R("bus: EWBE# high does not hold reads and other writes").step(
        store(Y) + load(X) + store(Y + 8), ["w %x" % Y, "BC %x" % X, "w %x" % (Y + 8)], flags=EWBE,
        ask=[("w", Y + 8, X, 0, 1, 1, 0)])
    yield R("bus: a write waits for the one before it even with EWBE# low").step(load(X) + b"\x90" * 0x20).step(
        store(Y) + store(X), ["w %x" % Y, "BC %x" % X], [(X, MOD, 0)], flags=slow(20), ask=[("w", Y, X, 1, 12, 1, 0)])
    low = X & ~0x100000
    yield R("bus: A20M# clears bit 20 of data").step(load(X), ["BC %x" % low], [(low, EXC, 0), (X, INV, 0)], flags=A20, eax=word(low)).step(
        load(low) + store(X) + load(low), [], [(low, MOD, 0)], flags=A20, eax=0x11223344).step(load(X), ["BC %x" % X], eax=word(X))
    yield R("bus: A20M# clears bit 20 of code").step(eip=low, lines=[(low, 0, 1)], flags=A20).step(eip=X, code_bus=[], flags=A20, poke=[(low, HLT)])

    # ---- Clocks ----
    loads = lambda *a: b"".join(b"\x8b\x05" + struct.pack("<I", X + x) for x in a)
    first = loads(0, 32, 64)
    # The last column of OPT table 13: one clock more if the operand crosses 8 bytes
    for name, code, gaps in (
            ("a load each clock, two clocks long", loads(*range(0, 72, 8)), 1),
            ("a load that crosses 8 bytes", loads(*range(5, 69, 8)), 2),
            ("a load that needs the one before", b"\x8b\x00" * 9, 2.5),
            ("a store each clock", b"".join(b"\x89\x0d" + struct.pack("<I", X + 8 * i) for i in range(6)), 1),
            ("hits pass one miss", loads(0x4000, 0, 8, 16), "plllm"),
            ("a load of the same line waits for it", loads(0x4000, 0x4008), "pml"),
            ("a second miss waits", loads(0x4000, 0x4100, 0, 8), "pmpllm")):
        yield R("clocks: " + name).step(first, poke=[(0, bytes(4))]).step(
            code, eip=0x5000, snoop=[(X + a, 1, n, 0) for a, n in ((0x4000, "miss" in name or "same" in name), (0x4100, "second" in name))]).step(
            code, eip=0x5000, times=("ls", gaps))
    forward = b"\xb9\x78\x56\x34\x12" + b"\x89\x0d" + struct.pack("<I", X) + loads(0)
    yield R("clocks: a load takes the data of the store just before").step(first).step(forward, eip=0x5000).step(
        forward, eip=0x5000, times=("ls", 1), eax=0x12345678)


def test_rules(rng, count):
    todo = list(rules())
    results, _ = simulate([t for r in todo for t in r.texts()])
    wrong, at = 0, 0
    for r in todo:
        message = r.verify(results[at:at + len(r.steps)])
        at += len(r.steps)
        if message:
            wrong += 1
            print("rule %s: %s" % (r.name, message))
    print("rules: %d rules in %d programs, %d wrong" % (len(todo), at, wrong))
    return wrong


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    parts = sys.argv[4:] or ["stream", "vector", "smc", "cache", "rules"]
    wrong = sum(globals()["test_" + p](random.Random(seed), count) for p in parts)
    print("FAIL" if wrong else "PASS")
    sys.exit(bool(wrong))


if __name__ == "__main__":
    main()
