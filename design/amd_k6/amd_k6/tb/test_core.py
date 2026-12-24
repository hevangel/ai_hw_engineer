#!/usr/bin/env python3
"""Tests of the core with caches, TLBs, load and store path.

usage: test_core.py SIMULATOR SEED COUNT [part ...]     parts: stream smc rules
"""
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

SIM = sys.argv[1]
SPACE = 1 << 24
FILL = random.Random(7).randbytes(SPACE)
PD, PT, GDT, STUB = 0xC00000, 0xC01000, 0xC08000, 0x8000    # page tables lie in no mapped page
P, W, U, PWT, PCD, A, D, PS = (1 << i for i in range(8))
PG, WP, CD, NW, PSE, TRCI, USER = (1 << i for i in range(7))    # MODE of the simulator
KEEP, LEAVE, INVD, IDEAL, SNOOPS, BUS, TIMES = 0x100, 0x200, 0x400, 0x40, 0x80, 0x20, 0x800
EVENTS = ("hit under miss", "load parked", "forwarded", "load waits for store", "load split", "store split",
          "SMC by scheduler", "SMC in buffer", "modified line replaced", "write allocate", "code sector filled",
          "A or D written", "table in data cache", "code in data cache", "data in code cache", "from bus to buffer")
CS16, CS32 = [capstone.Cs(capstone.CS_ARCH_X86, m) for m in (capstone.CS_MODE_16, capstone.CS_MODE_32)]
CS16.detail = CS32.detail = True


def simulate(programs):
    """A program is its input lines; returns the output lines, split into words, of each, and the events."""
    with tempfile.NamedTemporaryFile() as image, tempfile.NamedTemporaryFile("r") as events:
        image.write(FILL)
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
        self.faulted, self.writes, self.pending = False, [], False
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
        if self.faulted == 14:
            # A jump to a page that is not there: it is done, the fault belongs to the next instruction
            self.pending = self.uc.reg_read(ux.UC_X86_REG_EIP) != pc
            return None if self.pending else "fault"
        return "interrupt %d" % self.faulted if self.faulted else None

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
    return "P%x %x %x %x %x %x %x\nR%s %x\nS%s\n" % (flags, seed, eip, count, mode, whcr, cr3, " ".join(
        "%x" % r for r in regs), pack(eflags), " ".join("%x" % x for x in bases + sel))


def ranges(rng):
    """Where KEN# is high and WB/WT# low."""
    text = ""
    for c in "KT":
        for _ in range(rng.choice([0, 0, 1, 1, 6])):
            lo = rng.randrange(SPACE) & ~31
            text += "%s%x %x\n" % (c, lo, lo + (32 << rng.randrange(20)))
    return text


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


def compare(ref, case, lines, stats, smc):
    """Follows the simulator with Unicorn; returns a message if they differ."""
    d, code, eip, eflags, bases, regs, mode, cr3, memory = case
    ref.start(d, mode & USER, bases, regs, eflags, mode, cr3, memory)
    mask = 0xFFFFFFFF if d else 0xFFFF
    base, pc = bases[1], eip
    disasm = CS32 if d else CS16
    kept = regs, eflags & 0x8D5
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

    for w in lines:
        v = [int(x, 16) for x in w[1:]] if w[0] not in ("hang", "limit", "error:", "b") else []
        if w[0] == "c":
            if v[0] and v[1] != pc:
                return "commit at %x, Unicorn at %x" % (v[1], pc)
            for i in range(v[0]):
                after = 0
                if smc:
                    ins = instruction()
                    if ins and ref.walk(mode, cr3, (base + pc + ins.size) & 0xFFFFFFFF):
                        after = (base + pc + ins.size) & 0xFFFFFFFF
                got = ref.step(pc, after)
                if got == "fault":
                    return "commit at %x, page fault in Unicorn at %x" % (pc, ref.uc.reg_read(ux.UC_X86_REG_CR2))
                if got:
                    stats["left"] += 1                  # outside of the memory
                    return None
                if after and ref.writes and any(set(range(a, a + n)) & where(base + pc, ins.size) for a, n in ref.writes):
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
            if v[3:] != kept[0]:
                return "registers after %x: %s, Unicorn %s" % (v[1], w[4:], ["%x" % x for x in kept[0]])
            if unpack(v[2]) & 0x8D5 != kept[1]:
                return "flags after %x: %x, Unicorn %x" % (v[1], unpack(v[2]) & 0x8D5, kept[1])
        elif w[0] in "xf":
            end = w[0]
            esp = ref.uc.reg_read(ux.UC_X86_REG_ESP)
            ins = instruction()
            if w[0] == "x" and v[0] != pc:
                return "fault at %x, Unicorn at %x" % (v[0], pc)
            got = ref.step(pc)
            if got != "fault":
                return "%s, in Unicorn %s at %x" % (" ".join(w), got, pc)
            cr2 = ref.uc.reg_read(ux.UC_X86_REG_CR2)
            present = ref.walk(mode, cr3, cr2) is not None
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
                stack = ins.id in (capstone.x86.X86_INS_PUSH, capstone.x86.X86_INS_CALL)
                reads = [o for o in ins.operands if o.type == capstone.x86.X86_OP_MEM]
                writes = [o for o in reads if o.access & capstone.CS_AC_WRITE]
                top = (bases[2] + (esp if d else esp & 0xFFFF)) & 0xFFFFFFFF
                near = (cr2 - top + 8) & 0xFFFFFFFF < 12
                if (writes and len(reads) == 1 and ins.id != capstone.x86.X86_INS_POP) or (stack and not reads):
                    want = 2
                elif not writes and not stack:
                    want = 0
                else:
                    want = 2 if stack and near else code & 2
                if code & 2 != want:
                    return "%s: %s %s is a %s" % (" ".join(w), ins.mnemonic, ins.op_str, "write" if want else "read")
        elif w[0] == "v":
            end = "v"
            if v[0] != pc:
                return "stopped at %x, Unicorn at %x" % (v[0], pc)
        elif w[0] in ("hang", "error:"):
            return " ".join(w)
        elif w[0] == "limit":
            stats["endless"] += 1
            return None
        elif w[0] == ".":
            stats["clocks"] += v[0]
            if end and (v[3:] != kept[0] or unpack(v[2]) & 0x8D5 != kept[1]):
                return "registers at the end: %s, Unicorn %s" % (w[4:], ["%x" % x for x in kept[0]])
    # Memory, after the caches were written back
    want = ref.uc.mem_read(0, SPACE)
    got = bytearray(FILL)
    for a, data in memory:
        got[a:a + len(data)] = data
    for w in lines:
        if w[0] == "m":
            got[int(w[1], 16):int(w[1], 16) + 32] = bytes.fromhex(w[2])
    if mode & PG:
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
        message = compare(Reference(), case, lines, stats, name == "smc")
        if message:
            wrong += 1
            if wrong < 6:
                print("%s %d: D=%d %s MODE=%x: %s" % (name, wrong_at, case[0], text.split("\n")[0], case[6], message))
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
        texts.append(head(flags, rng.getrandbits(31), eip, 2000, mode, rng.choice([0, 1, 2, 5, 8, 0xFF]), cr3, regs,
                          eflags, bases, sel) + ranges(rng) + poke(memory) + "E\n")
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


def test_smc(rng, count):
    cases, texts = build(rng, count, smc_program, True)
    return check("smc", cases, texts)


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    parts = sys.argv[4:] or ["stream", "smc", "rules"]
    wrong = sum(globals()["test_" + p](random.Random(seed), count) for p in parts)
    print("FAIL" if wrong else "PASS")
    sys.exit(bool(wrong))


if __name__ == "__main__":
    main()
