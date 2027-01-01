#!/usr/bin/env python3
"""Tests of the whole processor so far: fetch, decoders, integer core, load/store unit, caches and page walks.

usage: test_l1.py SIMULATOR SEED COUNT [part ...]       parts: flat paging pae code real tables timing sizes
"""
import random
import re
import subprocess
import sys

import capstone
import unicorn
from unicorn import x86_const as ux

import test_core as tc
from memtypes import CODES, FIXED, RESET_PAT, Registers, commands
from test_core import ALL, CF, OF, PF, REGS, SEGS, SF, UD, ZF, flags_of, page_bytes

SIM = sys.argv[1]
BUS = "/bus" in SIM          # the simulator has the bus unit and a second processor (bus.h)
M32, SLOW, PROBES, TRACE, SHARED, CALM = 1, 2, 4, 8, 16, 64
L2_OFF, NO_CACHE, FLIPS, CLOSE, DISCON, OWN = 128, 1024, 2048, 4096, 8192, 16384      # bits 9:8: clock of the L2; # flags of l1.cpp
PG, WP, PSE, PAE, PGE, USER = 32, 16, 8, 4, 2, 1            # modes
P, W, U, A, D, PS, G = 1, 2, 4, 0x20, 0x40, 0x80, 0x100
FULL = 0xFFFFFFFF
MODIFY = "add or adc sbb and sub xor inc dec not neg rol ror rcl rcr shl sal shr sar".split()     # also read what they write


# Registers of memory types: everything is write-back memory
MEMORY = {0xC0010010: 7 << 18, 0xC001001A: 0x3FF800000 if BUS else 0xFFF800000, 0x2FF: 0xC06}
MEMORY.update({a: 0x1E1E1E1E1E1E1E1E for a in (0x250, 0x258, 0x259, *range(0x268, 0x270))})


class Program:
    def __init__(self, flags, eip, seed, modes=0, cr3=0, bases=(0,) * 6):
        self.flags, self.eip, self.seed, self.modes, self.cr3, self.bases = flags, eip, seed, modes, cr3, bases
        self.types, self.typed, self.litmus = dict(MEMORY), False, None
        self.devs = [(MEMORY[0xC001001A] >> 6, 1 << 30, 3)]     # a wrong page table can lead above TOP_MEM
        self.count, self.pred, self.handlers, self.zero, self.memory, self.sels = 1 << 30, {}, [], [], [], [0] * 6

    stop = None                                 # where a program ends, for models that look at it

    def text(self):
        out = ["P %d %x %d %d %d %x %s" % (self.flags, self.eip, self.seed, self.count, self.modes, self.cr3, " ".join(map(str, self.bases)))]
        out += ["N %d %x %x" % self.litmus] if self.litmus else []
        out += ["B %x %x" % x for x in self.pred.items()] + ["H %x" % x for x in self.handlers] + ["Z %x" % x for x in self.zero]
        out += ["T %x %x" % x for x in self.types.items()] + ["D %x %x %d" % x for x in self.devs]
        return "\n".join(out + ["M %x %s" % (a, b.hex()) for a, b in self.memory] + ["X", ""])


class Run:
    def __init__(self):
        self.states, self.writes, self.bits, self.traps, self.events, self.clocks, self.seen, self.error = [], [], [], [], [], 0, 0, None


def simulate(programs):
    p = subprocess.run([SIM], input="".join(p.text() for p in programs), capture_output=True, text=True)
    result, r = [], Run()
    for line in p.stdout.splitlines():
        kind, *w = line.split()
        if kind == "!":
            r.error = r.error or line
            continue
        if kind == "B":
            continue
        w = tuple(int(x) if x.isdigit() else x for x in w)
        if kind == ".":
            r.clocks, r.seen = w[0], w[1] | w[2] << 60
            result.append(r)
            r = Run()
        else:
            {"R": r.states, "W": r.writes, "O": r.bits, "E": r.traps}.get(kind, r.events).append(w if kind in "RWOE" else (kind,) + w)
    assert p.returncode == 0 and len(result) == len(programs), "simulator stopped in program %d: %s" % (len(result), p.stderr[-300:])
    return result


# ---------------------------------------------------------------- the oracle

TESTS = [(f, getattr(capstone.x86, "X86_EFLAGS_TEST_" + n)) for f, n in ((CF, "CF"), (PF, "PF"), (ZF, "ZF"), (SF, "SF"), (OF, "OF"))]


class Clash(Exception):
    """The program does with WP memory what has no defined result, or it is not clear which type an access has."""


class Fault(Exception):
    def __init__(self, addr, code):
        self.addr, self.code = addr, code


GROUPS = {(x,) for x in (0x80, 0x81, 0x83, 0xC0, 0xC1, 0xC6, 0xC7, 0xD0, 0xD1, 0xD2, 0xD3, 0xF6, 0xF7, 0xFE, 0xFF, 0x8F)} | {(0x0F, 0xBA), (0x0F, 0x0D), (0x0F, 0x18)}


def shape(i):
    """What decides if the test programs may contain an instruction."""
    op = tuple(i.opcode[:2]) if i.opcode[0] == 0x0F else (i.opcode[0],)
    has = i.modrm_offset != 0
    return op, i.prefix[2] == 0x66, has and i.modrm >> 6 == 3, has and op in GROUPS and i.modrm >> 3 & 7


def shapes(d32):
    """Changed code may become anything; what test_core.py does not know (FPU, microcode) ends a program."""
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32 if d32 else capstone.CS_MODE_16)
    md.detail = True
    build, known = tc.Builder(random.Random(1), d32), set()
    for row in tc.ARITH + tc.MULS:
        for _ in range(60):
            known.add(shape(next(md.disasm(build.insn(row), 0))))
    for cc in range(16):
        known |= {((0x70 + cc,), False, False, False), ((0x0F, 0x80 + cc), False, False, False)}
    known |= {((0x0F, op), False, False, x) for op, n in ((0x0D, 2), (0x18, 4)) for x in range(n)}       # prefetches
    known |= {shape(next(md.disasm(p + bytes([0x0F, op, 0x40 | r << 3, 1]), 0)))
              for op in (0x6E, 0x6F, 0x7E, 0x7F, 0xE7) for r in range(8) for p in (b"", b"\x67")}
    return known | {((x,), False, False, False) for x in (0xE9, 0xEB)} | {((0xFF,), False, True, 4)}


class Oracle:
    """Unicorn, one instruction at a time. Translation is done here, from the tables in memory (Intel's and AMD's rules)."""
    SLOTS = 2048

    def __init__(self, d32):
        self.d = d32
        self.md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_32 if d32 else capstone.CS_MODE_16)
        self.md.detail = True
        self.cache, self.known = {}, shapes(d32)

    def reset(self):
        self.uc = uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_32 if self.d else unicorn.UC_MODE_16)
        uc.ctl_set_tlb_mode(unicorn.UC_TLB_VIRTUAL)
        uc.mem_map(0, self.SLOTS << 12)
        uc.hook_add(unicorn.UC_HOOK_TLB_FILL, self.fill)
        uc.hook_add(unicorn.UC_HOOK_MEM_WRITE, self.write)
        uc.hook_add(unicorn.UC_HOOK_MEM_READ, self.read)
        self.slot, self.back = {}, {}

    # Physical memory: page frames get places in Unicorn's memory when they are used
    def place(self, a):
        s = self.slot.get(a >> 12)
        if s is None:
            s = self.slot[a >> 12] = len(self.slot)
            assert s < self.SLOTS - 3
            self.back[s] = a >> 12
            self.uc.mem_write(s << 12, page_bytes(a >> 12))
        return s << 12 | a & 4095

    def load(self, a, n):
        if self.regs:
            self.touch(a >> 12, "read")
        return int.from_bytes(self.uc.mem_read(self.place(a), n), "little")

    def set_bits(self, a, n, old, bits):
        new = old | bits
        if new != old:
            self.undo.append((a, n, old))
            if self.regs:
                self.touch(a >> 12, "write")
            self.uc.mem_write(self.place(a), new.to_bytes(n, "little"))
            for i in range(8):
                if (new & ~old) >> i & 1:
                    self.bits.setdefault((a + i // 8, 1 << i % 8), len(self.states) - 1)

    def translate(self, lin, wr, effect=True):
        """Physical address, or Fault. effect: sets accessed and dirty bits."""
        m = self.p.modes
        self.index = 0
        if not m & PG:
            return lin
        code = (2 if wr else 0) | (4 if m & USER else 0)
        if m & PAE:
            if not self.pdpt[lin >> 30] & P:
                raise Fault(lin, code)
            n, pde_a = 8, (self.pdpt[lin >> 30] & 0xFFFFFF000) + (lin >> 21 & 511) * 8
        else:
            n, pde_a = 4, (self.cr3 & 0xFFFFF000) + (lin >> 22) * 4
        pde = self.load(pde_a, n)
        if not pde & P:
            raise Fault(lin, code)
        big = pde & PS and m & (PAE | PSE)
        if pde >> 36 or (big and pde & (0x1FE000 if m & PAE else 0x3FE000)):
            raise Fault(lin, code | 9)
        rights, last, last_a = pde, pde, pde_a
        if not big:
            last_a = (pde & 0xFFFFFF000) + ((lin >> 12 & 511) * 8 if m & PAE else (lin >> 12 & 1023) * 4)
            last = self.load(last_a, n)
            if not last & P:
                raise Fault(lin, code)
            if last >> 36:
                raise Fault(lin, code | 9)
            rights = pde & last
        if (m & USER and not rights & U) or (wr and not rights & W and m & (USER | WP)):
            raise Fault(lin, code | 1)
        if effect:
            if not big:
                self.set_bits(pde_a, n, pde, A)
            self.set_bits(last_a, n, self.load(last_a, n), A | (D if wr else 0))
            if last & G and m & PGE:
                if lin >> 12 not in self.globals:           # what the TLB may keep, whatever happens to the tables
                    self.globals[lin >> 12] = self.entry(lin)
        size = 12 if not big else 21 if m & PAE else 22
        self.index = last >> 3 & 3 | (0 if m & PAE else (last >> (12 if big else 7) & 1) << 2)
        return (last & 0xFFFFFFFFF & -(1 << size)) | lin & (1 << size) - 1

    def entry(self, lin):
        """What a page translates to, for reading and for writing."""
        out = []
        for wr in (False, True):
            try:
                out.append((self.translate(lin, wr, False), self.index))
            except Fault:
                out.append(None)
        return out

    def fill(self, uc, va, access, entry, x):
        va &= FULL
        try:
            if access == 18:                                # done by run()
                entry.paddr = self.SLOTS - (2 if va >> 12 == self.at else 3) << 12
                entry.perms = unicorn.UC_PROT_EXEC
                return True
            wr = access == 17 or self.modify
            a = self.translate(va, wr)
            entry.paddr = self.place(a) & ~4095
            if self.regs:                                   # the type of the page for this access
                kind = self.regs.page(a, self.index, bool(self.p.flags & NO_CACHE), not self.p.modes & PG)[0]
                self.kinds[va >> 12] = (a >> 12, kind)
                if access != 17:
                    self.reads.setdefault(entry.paddr >> 12, va >> 12)
            entry.perms = unicorn.UC_PROT_WRITE if access == 17 else unicorn.UC_PROT_READ
            if access == 17:
                self.lins.setdefault(entry.paddr >> 12, va >> 12)
            return True
        except Clash as e:
            self.error = e
            return False
        except Fault as f:                                  # `va` is the beginning of the page
            if self.first >> 12 == va >> 12:
                f.addr = self.first
            self.fault = self.fault or f
            return False
        except Exception as e:                              # would be lost in the callback
            self.error = e
            return False

    def write(self, uc, kind, addr, n, value, x):
        value &= (1 << 8 * n) - 1
        addr = self.lins[addr >> 12] << 12 | addr & 4095    # the hook has the address after translation
        self.reach.append((addr, n, value))
        while n:
            addr &= FULL
            k = min(n, 8 - (addr & 7))
            self.writes.append((addr, k, value & (1 << 8 * k) - 1))
            addr, n, value = addr + k, n - k, value >> 8 * k

    def read(self, uc, kind, addr, n, value, x):
        if self.regs:
            self.reach.append((self.reads[addr >> 12] << 12 | addr & 4095, n, None))

    def note(self):
        """Uncached accesses of the instruction that have to be in order, by quadwords. Only what has a translation."""
        out = []
        for addr, n, value in self.reach:
            parts = []
            while n:
                addr &= FULL
                k = min(n, 8 - (addr & 7))
                if addr >> 12 in self.kinds:
                    page, kind = self.kinds[addr >> 12]
                    self.touch(page, "read" if value is None else "wp" if kind == "WP" else "write")
                    parts.append((kind, page << 12 | addr & 4095, k, value))
                if value is not None:
                    value >>= 8 * k
                addr, n = addr + k, n - k
            types = {x[0] for x in parts}
            for t, a, k, v in parts:
                be = (1 << k) - 1 << (a & 7)
                name = commands(a & ~63, be << 8 * (a >> 3 & 7))[0][0]
                if value is None and types & {"UC", "CD", "WC"} and types != {"WC"}:        # half WC, half cacheable: in order, too
                    out.append(("U", a & ~7, be, name))
                if value is not None and t in ("UC", "CD", "WP"):
                    out.append(("u", a & ~7, be, (v & (1 << 8 * k) - 1) << 8 * (a & 7), name))
        return out

    def touch(self, page, how):
        """A page written as WP memory can have old contents in the caches (OPT table 12): nobody may look, or write in another way."""
        old = self.used.get(page, "")
        if (old == "wp" and how != "wp") or (how == "wp" and old == "write"):
            raise Clash("WP")
        if how != "read":
            self.used[page] = how

    def fetch(self, lin):
        """The instruction there, or Fault."""
        code = b""
        for a, n in ((lin, min(15, 4096 - (lin & 4095))), (lin + 4095 & FULL & ~4095, 15 - min(15, 4096 - (lin & 4095)))):
            if n:
                at = self.translate(a, False)
                if self.regs:
                    self.touch(at >> 12, "read")
                code += bytes(self.uc.mem_read(self.place(at), n))
                key = code[:15]
                i = self.cache.get(key)
                if i is None:
                    i = next(self.md.disasm(code, 0), None)
                    self.cache[key] = i
                if i is not None:
                    return code, i
        return code, None

    def run(self, p, limit):
        """states, writes, traps. A state: EIP, registers, flags, mask of the defined flags."""
        self.reset()
        uc, self.p, self.cr3 = self.uc, p, p.cr3
        self.used, self.order, self.regs = {}, [], None
        if p.typed:
            self.regs = Registers()
            for a, d in p.types.items():
                assert self.regs.write(a, d), hex(a)
        for page in p.zero:
            uc.mem_write(self.place(page << 12), bytes(4096))
        for a, b in p.memory:
            while b:
                n = min(len(b), 4096 - (a & 4095))
                uc.mem_write(self.place(a), b[:n])
                a, b = a + n, b[n:]
        self.load_pdpt()
        for r in REGS:
            uc.reg_write(r, 0)
        if not self.d:
            for r, v in zip(SEGS, p.sels):
                uc.reg_write(r, v)
        uc.reg_write(ux.UC_X86_REG_EFLAGS, 2)
        eip, undef, handlers, self.error = p.eip, 0, list(p.handlers), None
        states, writes, traps, self.bits = [(eip, [0] * 8, 0, ALL)], [], [], {}
        self.states, self.globals = states, {}
        tables = set(p.zero) if p.modes & PG else set()
        if p.modes & PG and p.modes & PGE:                  # the fetch may be there before the program
            self.globals = {v: self.entry(v << 12) for v in range(eip >> 12, (eip >> 12) + 4)}
        while len(states) <= limit:
            lin = eip + p.bases[1] & FULL
            self.fault, self.writes, self.lins, self.undo, name = None, [], {}, [], "?"
            self.kinds, self.reads, self.reach = {}, {}, []
            try:
                code, i = self.fetch(lin)
                if i is None and re.match(rb"[\x26\x2e\x36\x3e\x64-\x67]*\x0f[\x0d\x18]", code):
                    limit = len(states) - 1                 # reserved prefetches, which Capstone does not know: test_decode.py
                    break
                if i is None or i.mnemonic == "ud2":
                    traps.append((1, eip, 0, 0))
                    break
                name = i.mnemonic
                paged, to_cr3 = p.modes & PG, i.opcode[:2] == [0x0F, 0x22] and i.modrm >> 3 & 7 == 3
                special = name == "invlpg" and not p.modes & USER or to_cr3 and paged
                # LOCK, REP and 3DNow!: from the bytes, as Capstone forgets one of two prefixes, and gives the suffix as opcode
                locked = re.match(rb"[\x26\x2e\x36\x3e\x64-\x67]*([\xf0\xf2\xf3]|\x0f\x0f)", code)
                if not special and (shape(i) not in self.known or locked):
                    limit = len(states) - 1                 # not for this comparison
                    break
                if not self.d and any(o.type == capstone.x86.X86_OP_MEM for o in i.operands) and tc.Oracle.wraps(self, i):
                    limit = len(states) - 1
                    break
                if name != "invlpg" and self.over(i):       # behind the limit (specification 8.6): test_real.py
                    limit = len(states) - 1
                    break
                if any(undef & f and i.eflags & t for f, t in TESTS):   # code that was changed reads a flag that has no defined value
                    limit = len(states) - 1
                    break
                if name == "invlpg":
                    eip += i.size
                    self.globals.pop(self.address(i) >> 12, None)
                elif to_cr3:
                    self.cr3, eip = uc.reg_read(REGS[i.modrm & 7]), eip + i.size
                    self.load_pdpt()
                    if any(self.entry(v << 12) != e for v, e in self.globals.items()):
                        limit = len(states) - 1             # global pages that are different now: the TLB may have the old ones
                        break
                else:
                    self.modify = name in MODIFY and i.operands[0].type == capstone.x86.X86_OP_MEM
                    self.first = self.address(i)
                    cl = uc.reg_read(ux.UC_X86_REG_CL) & 31
                    uc.ctl(unicorn.UC_CTL_TLB_FLUSH, unicorn.UC_CTL_IO_WRITE)
                    uc.ctl_flush_tb()
                    # It runs from a copy of its bytes: Unicorn stops in front of a store into the code that it has translated
                    self.at = lin >> 12
                    k = min(i.size, 4096 - (lin & 4095))
                    uc.mem_write((self.SLOTS - 2 << 12) + (lin & 4095), code[:k])
                    if k < i.size:
                        uc.mem_write(self.SLOTS - 3 << 12, code[k:i.size])
                    try:
                        uc.emu_start(eip if self.d else lin, FULL, count=1)
                    except unicorn.UcError:
                        assert self.fault or self.error, "%s at %x, %s" % (name, eip, code.hex())
                    if self.error:
                        raise self.error
                    if self.fault:
                        raise self.fault
                    eip = uc.reg_read(ux.UC_X86_REG_EIP)
                    undef = tc.Oracle.undefined(i, cl, undef)
            except Fault as f:
                if name == "?" and any(w[0] == len(states) - 1 and w[1] >> 12 in tables for w in writes[-4:]):
                    limit = len(states) - 1                 # the INVLPG behind a changed entry did not run: the TLB may have the old one
                    break
                self.order += [(len(states), True) + x for x in self.note()]        # it may do that, also twice
                traps.append((5 if name == "?" else 6, eip, f.addr, f.code))
                # The first page of an access whose second page faults does not become dirty, and need not be marked as accessed
                for a, n, old in reversed(self.undo):
                    uc.mem_write(self.place(a), old.to_bytes(n, "little"))
                self.bits = {b: k for b, k in self.bits.items() if k < len(states) - 1 or b[1] != D}
                if not handlers:
                    break
                eip = handlers.pop(0)
                uc.reg_write(ux.UC_X86_REG_EIP, eip)
                continue
            self.order += [(len(states), False) + x for x in self.note()]
            states.append((eip, [uc.reg_read(r) for r in REGS], uc.reg_read(ux.UC_X86_REG_EFLAGS) & ALL, ALL & ~undef))
            writes += [(len(states) - 1, self.translate(a, True, False), n, v) for a, n, v in self.writes]
        else:
            limit = len(states) - 1
        self.ended = len(states) - 1 < limit
        return states, writes, traps

    def over(self, i):
        """An operand that goes on behind FFFF_FFFFh of its segment."""
        size = [o.size for o in i.operands if o.type == capstone.x86.X86_OP_MEM] if i.mnemonic != "lea" else [1]
        return self.address(i) + (size[0] if size else 2 if i.prefix[2] == 0x66 and self.d else 4 if self.d else 2) - 1 > FULL

    def address(self, i):
        """Linear address of the memory operand, or of what a PUSH writes."""
        get = lambda r: self.uc.reg_read(getattr(ux, "UC_X86_REG_" + i.reg_name(r).upper())) if r else 0
        for o in i.operands:
            if o.type == capstone.x86.X86_OP_MEM:
                ea = get(o.mem.base) + get(o.mem.index) * o.mem.scale + o.mem.disp
                return ea & (FULL if i.addr_size == 4 else 0xFFFF)
        return self.uc.reg_read(ux.UC_X86_REG_ESP) - (2 if i.prefix[2] == 0x66 else 4) & FULL

    def load_pdpt(self):
        if self.p.modes & PAE:
            self.pdpt = [self.load((self.cr3 & ~31) + 8 * i, 8) for i in range(4)]


# ---------------------------------------------------------------- programs

SEEN = {i: s for i, s in enumerate((
    ("a load gets data of a store", "flat paging pae code real"), ("a load waits for a store to be written", "flat paging pae real"),
    ("a load waits for the data of a store", "flat"), ("bank conflict", "flat paging"), ("LS2 is full", "flat"),
    ("a store can not write", "flat paging"), ("a second part and another access", "flat paging"),
    ("two stores write", "flat paging"), ("all miss buffers are used", "flat"),
    ("the right to write is asked for", "flat paging"), ("several victims", ""), ("a line in another colour", "paging pae"),
    ("code that was data", "code"), ("a probe gets data", "flat paging"), ("a probe finds a clean line", "flat paging"),
    ("a store changes code in flight", "code"), ("a data page fault is confirmed", "paging pae"),
    ("a code page fault is confirmed", "paging pae"), ("a fault was not real", ""), ("code page fault", "paging pae"),
    ("data page fault", "paging pae"), ("predecoding again over the end of a line", "flat"),
    ("the fetch waits for a store", "code"), ("sixteen lines of code in flight", "flat paging"),
    ("bits of a table in a line that is not writable", "paging"), ("a walk is given up", "paging pae"),
    ("stores first because LS2 is nearly full", "flat"), ("a second try waits", "flat"), ("hit in the L2 TLB", "paging pae"),
    ("a dirty bit is set", "paging pae"), ("synchronisation", "code"), ("two code misses", "flat"),
    ("the line of a victim is there", ""), ("LS2 frees four places", "flat"), ("the walker waits for a port", "paging"),
    ("a page fault is removed", "paging pae"), ("the right to write is refused", ""),
    ("both lines of a split access miss", "flat paging"), ("a probe waits", ""), ("a table changes during a walk", ""),
    ("a load gets 64 bits of a store", "flat"), ("a load of 64 bits is split", "flat paging"),
    ("a line from the L2", "flat paging small"), ("a line leaves the L2", "small"), ("the L2 writes a line to memory", "small"),
    ("L1 gives a line back while another one leaves", ""), ("the system is asked for the right to write", "flat types"),
    ("the right is refused, and the line is lost", ""), ("a dirty line goes from L1 to L2", "flat small"),
    ("an uncached access finds a dirty line in the L2", "types"), ("a WT store changes the L2", "types"),
    ("a wrong bit is corrected", "flat types"), ("doublewords leave a write buffer together", "types"),
    ("all write buffers are used", "types"), ("a load in program order", "types"), ("a store has its line removed first", "types"),
    ("bits of an uncached table", "types"), ("code that is not cacheable", "types"),
    ("a line is needed that an open write buffer has a part of", "types"),
    ("an instruction goes on behind an uncached line", "types")))}
if BUS:                                                     # those of the bus unit
    SEEN = {i: (s[0], "") for i, s in SEEN.items()}
    SEEN.update({60 + i: s for i, s in enumerate((
        ("a probe finds a victim that has been sent", "share small"), ("a probe finds a line whose right to write is asked for", "share"),
        ("a probe ends a victim that has not been sent", ""), ("such a victim is shared", ""), ("the right is not asked for any more", ""),
        ("a line answers SharedToDirty", "share"), ("a line that is not kept arrives changed", "types"), ("data without SFILLVAL", "flat share types"),
        ("ReadDataError", "flat"), ("a wrong bit on the bus", "flat share types"), ("an answer without credits", ""),
        ("a probe waits for a line or a buffer", "share"), ("the system connects the bus again", "flat share types"),
        ("the processor connects it", "flat share types"), ("the processor ends a disconnection", "flat share types"),
        ("M1 in another command", ""), ("eight requests", "flat"), ("seven victim buffers are used", "small"),
        ("four write buffers are used", "types"), ("a load runs again because of a probe", "share"), ("a probe finds state O", "share"),
        ("quadwords that come twice", "types"), ("ChangeToDirtyFail", "share"), ("a store waits for a write on the bus", "types"),
        ("four probes wait", ""), ("only the oldest access gets new lines", "")))})


class Builder(tc.Builder):
    """The programs of test_core.py and more: values for registers, stores into code, changed page tables, MOV CR3."""
    def __init__(self, rng, d32, near, extra=(), **kw):
        super().__init__(rng, d32, **kw)
        self.near, self.extra, self.reloads, self.targets, self.stores = near, extra, [], [], []

    def value(self):
        rng = self.rng
        v = rng.choice([self.near + rng.randrange(-64, 64)] * 5 + [self.near + rng.randrange(-4096, 4096), rng.getrandbits(5)])
        return (v & (FULL if self.d else 0x7FFF)).to_bytes(4, "little")

    def reload(self, regs):
        return b"".join((b"" if self.d else b"\x66") + bytes([0xB8 + r]) + self.value() for r in regs)

    def unit(self):
        rng = self.rng
        if rng.random() < 0.15:
            b = self.reload(rng.sample(range(8), rng.choice([2, 3, 4, 8])))
            self.reloads.append(b)
            return b
        if self.extra and rng.random() < 0.25:
            kind = rng.choice(self.extra)
            if kind == "code":
                token = rng.randbytes(4)
                if rng.random() < 0.4:                      # an instruction to be changed
                    self.targets.append(token)
                    return bytes([0xB8 + rng.randrange(8)]) + token
                if rng.random() < 0.3:                      # a store near code
                    return bytes([0x89, 0x05 | rng.randrange(8) << 3]) + self.late(token, "near")
                return b"\xc6\x05" + self.late(token, "code") + rng.randbytes(1)
            return kind(rng)
        if rng.random() < 0.05:                             # PREFETCH, PREFETCHW, PREFETCHNTA to T2
            op, x = rng.choice([(0x0D, 0), (0x0D, 1), (0x0D, 1), (0x18, rng.randrange(4))])
            m = 0x40 | x << 3 | rng.choice([0, 1, 2, 3, 5, 6, 7])
            return (b"" if self.d else b"\x67") + bytes([0x0F, op, m]) + rng.randbytes(1)
        if rng.random() < 0.12:                             # MOVD and MOVQ, the only ones that tb_fpu.sv knows
            m = 0x40 | rng.randrange(3) << 3 | rng.choice([0, 1, 2, 3, 5, 6, 7])
            at = b"" if self.d else b"\x67"
            d = rng.randbytes(1)
            if rng.random() < 0.15:                         # a store, and at once a load of the same bytes
                return at + bytes([0x0F, 0x7F, m]) + d + at + bytes([0x0F, rng.choice([0x6E, 0x6F, 0x6F]), m]) + d
            return at + bytes([0x0F, rng.choice([0x6E, 0x6F, 0x6F, 0x7E, 0x7F, 0x7F, 0xE7, 0xE7]), m]) + d
        return super().unit()

    def late(self, token, what):
        self.stores.append((token, what))
        return token

    def finish(self, code, base, alias):
        """Puts the addresses into the stores to code."""
        rng = self.rng
        at = [code.index(t) for t in self.targets if t in code]
        for token, what in self.stores:
            i = code.index(token)
            ahead = [x for x in at if x > i] or at
            if what == "code" and at:
                x = rng.choice(ahead[:3] + at) + rng.randrange(4)
            else:                                           # behind the program
                x = len(code) + 8 + rng.randrange(40)
            a = base + x
            if alias is not None and rng.random() < 0.5:
                a = alias + (a & 0xFFF) if a >> 12 == base >> 12 else a
            code = code[:i] + (a & FULL).to_bytes(4, "little") + code[i + 4:]
        return code


class Tables:
    """Page tables of one or two directories in physical memory."""
    def __init__(self, rng, modes, frames, typed=False):
        self.typed = typed
        self.rng, self.m, self.frames, self.mem, self.big = rng, modes, frames, {}, 21 if modes & PAE else 22
        self.n = 8 if modes & PAE else 4
        self.tables, self.zero, self.tops = {}, [], []

    def frame(self):
        f = self.frames.pop()
        self.zero.append(f)
        return f

    def top(self):
        i = next(i for i, f in enumerate(self.frames) if f < 1 << 20)       # CR3 has 32 bits
        self.zero.append(self.frames[i])
        a = self.frames.pop(i) << 12
        if self.m & PAE:
            a += 32 * self.rng.randrange(128)
            for i in range(4):
                self.mem[a + 8 * i] = self.frame() << 12 | P | self.bits() & 0x18
        self.tops.append(a)
        return a

    def pde(self, top, lin):
        if self.m & PAE:
            return (self.mem[top + 8 * (lin >> 30)] & ~4095) + (lin >> 21 & 511) * 8
        return top + (lin >> 22) * 4

    def map(self, top, lin, entry):
        """Returns the address of the entry of the page."""
        a = self.pde(top, lin)
        if a not in self.mem or self.mem[a] & PS:
            self.mem[a] = self.frame() << 12 | P | W | U | self.rng.choice([0, A]) | self.bits() & 0x18
        a = (self.mem[a] & 0xFFFFFF000) + ((lin >> 12 & 511) * 8 if self.m & PAE else (lin >> 12 & 1023) * 4)
        self.mem[a] = entry | self.bits()
        return a

    def bits(self, big=False):
        """PCD, PWT and PAT of an entry."""
        if not self.typed or self.rng.random() < 0.4:
            return 0
        return self.rng.randrange(4) << 3 | self.rng.randrange(2) << (12 if big else 7)

    def memory(self):
        return [(a, v.to_bytes(self.n, "little")) for a, v in self.mem.items()]


def paged(rng, modes, extra, typed=False):
    """A program with page tables: code, data around one address with synonyms, and perhaps large pages everywhere else."""
    high = (22 if BUS else 24) if modes & PAE and rng.random() < 0.5 else 20        # the bus has 34 address bits (A62)
    frames = rng.sample(range(16, (1 << high) - 0x800), 64)             # TOP_MEM can not include the last 8 MB
    if any(f & 0xFFFFF >= 0xFF800 or high > 20 and 0xFC000 <= f & 0xFFFFF < 0xFE000 for f in frames):         # nor may an entry get there, or to the ports, whose lower half `edit` has changed
        return None
    frames[:2] = [f & 0xFFFFF | 16 for f in frames[:2]]
    if typed:                                               # some below 1 MB, where the fixed ranges are
        frames[2:] = [rng.randrange(16, 256) if rng.random() < 0.2 else f for f in frames[2:]]
        if len(set(frames)) < len(frames):
            return None
    t = Tables(rng, modes, frames, typed)
    code_at, near = rng.randrange(0x08000000, 0xF0000000), rng.getrandbits(32)
    if rng.random() < 0.3:                                  # a page ends in the middle of the program
        code_at = code_at & ~4095 | rng.randrange(0xE00, 0x1000)
    if near >> 22 == code_at >> 22 or not 0x10000 < near < 0xFFFF0000:
        return None
    alias, window = rng.randrange(0x100, 0xFFF00) << 12, rng.randrange(0x100, 0xFFF00) << 12
    code_f, data_f = [frames.pop() for _ in range(4)], [frames.pop() for _ in range(4)]
    glob = G if modes & PGE else 0
    background = rng.random() < 0.5 and modes & (PSE | PAE)
    edits, tops = [], [t.top()] + ([t.top()] if rng.random() < 0.4 else [])
    bits = lambda: rng.choice([0, A, A, A | D, A | D])

    def data_entry():
        e = rng.choice(data_f) << 12 | bits() | rng.choice([P | W | U] * 10 + [P | U, P | U, P | W, P, 0, W | U])
        if modes & PAE and rng.random() < 0.02:
            e |= 1 << rng.randrange(36, 63)
        return e | t.bits()
    for top in tops:
        if background:
            for lin in range(0, 1 << 32, 1 << t.big):
                if rng.random() < 0.8:
                    f = rng.randrange((1 << high) - 0x800 >> t.big - 12) << t.big
                    if 0x1FC000000 <= f < 0x1FE000000:                  # ports
                        f -= 1 << 28
                    if rng.random() < 0.01:
                        f |= 1 << rng.randrange(13, t.big - 1)
                    t.mem[t.pde(top, lin)] = f | PS | bits() | rng.choice([P | W | U] * 6 + [P | U, P | W]) | t.bits(True)
    # The code is the same in both directories
    for i, f in enumerate(code_f):
        e = f << 12 | P | U | rng.choice([0, W]) | bits() | rng.choice([0, glob])
        if i and rng.random() < 0.3:
            e &= ~rng.choice([P, U])
        for top in tops:
            t.map(top, code_at + (i << 12), e)
    for top in tops:
        if alias >> 12 not in range(code_at >> 12, (code_at >> 12) + 4):
            t.map(top, alias, code_f[0] << 12 | P | W | U | bits())
        if near >> t.big != 0 and not (background and rng.random() < 0.3):
            for i in range(-3, 4):
                a = t.map(top, near + (i << 12), data_entry())
                edits.append((top, near + (i << 12), a))
    # A window to the tables of the data
    pages = sorted({a >> 12 for _, _, a in edits})[:4]
    for top in tops:
        for i, f in enumerate(pages):
            t.map(top, window + (i << 12), f << 12 | P | W | U | bits())

    region = rng.randrange(0x100, 0xFFF00) << 12
    far = lambda a, b: abs(a - b) >> 22 > 1
    if rng.random() < 0.4 and far(region, near) and far(region, alias) and far(region, window) and far(region, code_at) and not background:
        for top in tops:
            for i in range(40):
                t.map(top, region + (i << 12), rng.choice(data_f) << 12 | P | W | U | bits())

        def tour(rng):
            """More pages than the first TLB has, twice."""
            at, r = [region + (i << 12) + rng.randrange(0xFFC) for i in range(rng.choice([26, 34]))], rng.randrange(8)
            return b"".join(bytes([0x8B, 5 | r << 3]) + a.to_bytes(4, "little") for a in at + at[:12])
    else:
        tour = None

    def edit(rng):
        """A store to an entry, then INVLPG. Without it only if the entry was not present; that is seen when it runs."""
        top, lin, a = rng.choice(edits)
        if a >> 12 not in pages:
            return b"\x90"
        w = window + (pages.index(a >> 12) << 12) + (a & 4095)
        e = data_entry()
        inv = b"\x0f\x01\x3d" + ((lin & ~4095 | rng.randrange(4096)) & FULL).to_bytes(4, "little")
        return b"\xc7\x05" + w.to_bytes(4, "little") + (e & FULL).to_bytes(4, "little") + inv

    def open_(rng):
        """Makes a page present, reads it at once; no INVLPG. Right only for an entry that is not present all the time before."""
        top, lin, a = closed
        w = window + (pages.index(a >> 12) << 12) + (a & 4095)
        e = data_f[0] << 12 | P | W | U | A | D             # it may run again, and then the TLB has the entry
        return b"\xc7\x05" + w.to_bytes(4, "little") + (e & FULL).to_bytes(4, "little") + b"\x8b\x05" + ((lin & ~4095 | 0x84) & FULL).to_bytes(4, "little")

    def cr3(rng):
        r = rng.randrange(8)
        return bytes([0xB8 + r]) + (rng.choice(tops) | rng.choice([0, 0x18])).to_bytes(4, "little") + bytes([0x0F, 0x22, 0xD8 | r])
    kinds = [tour] if tour else []
    if "code" in extra:
        kinds.append("code")
    closed = [x for x in edits if not t.mem[x[2]] & P and x[2] >> 12 in pages]
    if closed and rng.random() < 0.5:
        closed = closed[0]
        edits = [x for x in edits if x[1] >> 12 != closed[1] >> 12]
        kinds.append(open_)
    if not modes & USER:
        kinds += [cr3] * (1 + 2 * (len(tops) > 1)) + ([edit] * 3 if edits else [])
    elif len(tops) > 1:
        pass
    if alias >> t.big in (near >> t.big, window >> t.big, code_at >> t.big) or window >> t.big in (near >> t.big, code_at >> t.big):
        return None
    memory = lambda code: t.memory() + [(f << 12 | (code_at & 4095 if i == 0 else 0), part) for i, (f, part) in enumerate(split(code, code_at, code_f))]
    return code_at, near, alias, kinds, tops[0], t, memory


def split(code, at, frames):
    out = []
    for f in frames:
        n = 4096 - (at & 4095)
        out.append((f, code[:n]))
        code, at = code[n:], at + n
        if not code:
            break
    return out


def aliases(rng):
    """Accesses across two lines, to a few lines through 16 linear pages: each wants lines that others have just moved to
    another place in the D-cache (specification 9.3, A38)."""
    flags = M32 | SLOW * (rng.random() < 0.5) | PROBES * (rng.random() < 0.5) | SHARED * (rng.random() < 0.5)
    eip, base, frames, bits = 0x40000, 0x400000, rng.sample(range(0x200, 0x300), rng.choice([1, 2, 3])), P | W | U | A | D
    p = Program(flags, eip, rng.randrange(1 << 30), PG, 0x100000)
    p.near = base
    code = b"".join(bytes([0xB8 + i]) + rng.getrandbits(32).to_bytes(4, "little") for i in range(8))
    writes, lines = rng.choice([0, 0, 0.1, 0.3]), rng.sample([1, 2, 3, 4, 63, 64], 3)
    own = rng.random() < 0.5                                    # stores have a pair of lines of their own
    few = rng.choice([0, 0, 0.5, 0.8])                          # with few accesses LS2 does not fill
    for _ in range(rng.choice([rng.randrange(18, 40), rng.randrange(40, 200)])):
        if rng.random() < few:
            code += b"\x40"                                      # INC EAX
            continue
        store = rng.random() < writes
        at = base + 0x1000 * rng.randrange(15) + 64 * (rng.choice(lines) if not own else lines[0] if store else rng.choice(lines[1:])) - rng.randrange(1, 4)
        code += bytes([0x89 if store else 0x8B, rng.randrange(8) << 3 | 5]) + at.to_bytes(4, "little")
    p.code = code + UD
    entry = lambda x: x.to_bytes(4, "little")
    p.memory = [(0x100000, entry(0x101000 | bits) + entry(0x102000 | bits)),
                (0x101000, b"".join(entry(i << 12 | bits) for i in range(1024))),
                (0x102000, b"".join(entry(rng.choice(frames) << 12 | bits & ~rng.choice([0, 0, D, A | D])) for i in range(16))), (eip, p.code)]
    p.memory += [(f << 12, rng.randbytes(4096)) for f in frames]
    return p


def share(rng):
    """A few lines that two processors write: this one the lower half of each quadword, the other one the rest."""
    flags = M32 | PROBES | OWN | SLOW * (rng.random() < 0.6) | SHARED * (rng.random() < 0.5)
    eip, at = 0x40000, 0x400000 + 64 * rng.randrange(64)
    lines = [at + rng.choice([0, 0, 0x8000, 0x10000, 0x40000, 0x80000]) + 64 * rng.randrange(3) for _ in range(rng.choice([1, 2, 4, 8]))]
    code = b"".join(bytes([0xB8 + i]) + rng.getrandbits(32).to_bytes(4, "little") for i in range(8))
    quiet = rng.choice([0, 0.3, 0.7])
    for _ in range(rng.randrange(40, 230)):
        if rng.random() < quiet:
            code += rng.choice([b"\x40", b"\x0f\xaf\xc0", b"\x01\xc8"])
            continue
        size = rng.choice([1, 2, 4, 4])
        a = rng.choice(lines) + 8 * rng.randrange(8) + rng.randrange(5 - size)
        op, r = rng.choice([0x89, 0x89, 0x8B, 0x01, 0x31, 0x03, 0xFF]), rng.randrange(8)
        r = rng.randrange(2) if op == 0xFF else r
        code += b"\x66" * (size == 2) + bytes([op - (size == 1), r << 3 | 5]) + a.to_bytes(4, "little")
    p = Program(flags, eip, rng.randrange(1 << 30))
    p.code, p.near = code + UD, at
    p.memory = [(eip, p.code)]
    return p


def types(rng, frames, low):
    """Random contents of the type registers; `frames`: pages that matter; `low`: ranges below 1 MB, too."""
    wp = 5 if rng.random() < 0.3 else 4
    kind = lambda: rng.choice([0, 1, 4, wp, 6, 6, 6])
    out = {0xC0010010: 7 << 18, 0xC001001A: rng.choice([MEMORY[0xC001001A]] * 3 + [0x800000, 0x10000000, 0x200000000 if BUS else 0x800000000]),
           0x2FF: rng.choice([0xC06] * 6 + [0xC04, 0xC01, 0xC00, 0x806, 0x006]),
           0x277: rng.choice([RESET_PAT, sum(rng.choice([0, 1, 4, wp, 6, 7]) << 8 * i for i in range(8))])}
    for a in FIXED:
        out[a] = sum((kind() | rng.choice([3, 3, 3, 0, 1, 2]) << 3) << 8 * i for i in range(8)) if low and rng.random() < 0.5 else 0x1E1E1E1E1E1E1E1E
    for i in range(rng.choice([0, 1, 3, 8])):
        size = 1 << rng.choice([12, 12, 14, 16, 21, 24, 26])
        out[0x200 + 2 * i] = rng.choice(frames) << 12 & -size | kind()
        out[0x201 + 2 * i] = 0x1000000000 - size | 0x800
    return out


def one(rng, part):
    """A random program."""
    if part == "aliases":
        return aliases(rng)
    if part == "share":
        return share(rng)
    if part == "small":
        if BUS and rng.random() < 0.4:
            return share(rng)
        part = rng.choice(["types", "types", "paging", "flat", "code", "aliases"])
        return one(rng, part)
    if part == "types":
        p = one_(rng, rng.choice(["flat", "paging", "paging", "pae", "code", "real"]), True)
        if p:
            frames = {a >> 12 for a, b in p.memory if len(b) > 8} | set(p.zero) | {(p.near + i & FULL) >> 12 for i in (-4096, 0, 4096)}
            if p.modes & PG:
                frames |= {int.from_bytes(b, "little") >> 12 & 0xFFFFFF for a, b in p.memory if len(b) <= 8}
            frames = sorted(frames)
            p.types, p.typed = types(rng, frames, min(frames) < 256), True
            regs = Registers()
            for a, d in p.types.items():
                assert regs.write(a, d)
            top = p.types[0xC001001A] >> 6
            for x in range(256):
                _, rd, wr = regs.mtrr(x << 12)
                if not rd & wr:
                    p.devs.append((x << 6, x + 1 << 6, 1 - rd | (1 - wr) << 1))
            p.devs.append((max(top, 1 << 14), 1 << 30, 3))
            p.flags |= NO_CACHE * (rng.random() < 0.08)
        return p
    return one_(rng, part)


def one_(rng, part, typed=False):
    flags = M32 if part != "real" else 0
    flags |= SLOW * (rng.random() < 0.7) | PROBES * (rng.random() < 0.5) | SHARED * (rng.random() < 0.5)
    modes, cr3, bases, sels, alias, extra, t = 0, 0, [0] * 6, [0] * 6, None, [], None
    if part in ("paging", "pae") or (part == "code" and rng.random() < 0.5):
        modes = PG | rng.choice([0, WP]) | rng.choice([0, USER]) | rng.choice([0, PSE]) | rng.choice([0, PGE])
        if part == "pae" or (part == "code" and rng.random() < 0.3):
            modes |= PAE
        made = paged(rng, modes, [part], typed)
        if made is None:
            return None
        eip, near, alias, extra, cr3, t, memory = made
    elif part == "real":
        eip, near = rng.randrange(0x100, 0x8000), rng.randrange(0x100, 0x7000)
        sels = [rng.randrange(0x1000, 0xE000) for _ in range(6)]
        if rng.random() < 0.3:
            sels[3] = 0
        bases = [s << 4 for s in sels]
    else:
        eip, near = rng.randrange(0x10000000, 0xE0000000), rng.randrange(0x10000, 0xFFFF0000)
        extra = ["code"] if part == "code" else []
    b = Builder(rng, part != "real", near, extra, mul=0.03, mem=rng.choice([0.5, 0.9]))
    start = b.reload(rng.sample(range(8), 8))
    body, pred = b.program(rng.randrange(8, 70), eip + len(start))
    code = start + body
    if part == "code":
        code = b.finish(code, eip, alias)
    p = Program(flags, eip, rng.randrange(1 << 30), modes, cr3, bases)
    p.sels, p.code, p.near = sels, code, near + bases[3]
    p.pred = {a + len(start) + eip + bases[1] & FULL: x + len(start) + eip & FULL for a, x in pred.items()}
    places = [eip + code.index(r) for r in b.reloads if r in code] or [eip]
    p.handlers = [rng.choice(places) for _ in range(rng.choice([0, 3, 12]))]
    if t:
        p.memory, p.zero = memory(code), t.zero
    else:
        p.memory = [(eip + bases[1], code)]
    return p


def variants(p):
    """The L2 off, its clocks, wrong bits in its RAMs, buffers that close without a reason."""
    rng = random.Random(p.seed)
    if BUS:
        p.flags |= DISCON * (rng.random() < 0.3)
        if rng.random() < 0.2 and not p.typed and 128 < p.near < FULL - 128 and p.near & -64 != 0x400000:      # lines that may be answered by an error: ones
            p.memory.insert(0, ((p.near & -64) + 64 * rng.choice([-1, 0, 1]), b"\xff" * 64))
    p.flags |= L2_OFF * (rng.random() < 0.15) | rng.randrange(4) << 8 | FLIPS * (rng.random() < 0.3) | CLOSE * (rng.random() < 0.2)


def in_order(r, order, last, ended, what, near):
    """Uncached accesses: each once, with the right command, in program order. An instruction that faults may do its loads before
    that, and again when it runs alone. What follows the end of a program that did not end by itself is not compared."""
    got, at, i, block = [e for e in r.events if e[0] in "Uu"], {0}, 0, {}
    n = 0
    while n < len(order):                                   # the loads of a faulting instruction: from, to
        m = n
        while m < len(order) and order[m][1] and order[m][0] == order[n][0]:
            m += 1
        for k in range(n, m):
            block[k] = (n, m)
        n = max(m, n + 1)

    def closure(s):
        todo, out = list(s), set()
        while todo:
            k = todo.pop()
            if k not in out:
                out.add(k)
                if k in block:
                    todo.append(k + 1)                      # not done
                if k - 1 in block:
                    todo.append(block[k - 1][0])            # again
        return out
    at = closure(at)
    for i, e in enumerate(got):
        if len(order) in at and not ended:
            return i
        new = {k + 1 for k in at if k < len(order) and order[k][2:] == e}
        near_ = min(max(at), len(order) - 1)
        assert new, "uncached access %d: %s, expected %s, %s" % (i, e, order[near_:near_ + 2], what + near(order[near_][0] if order else 0))
        at = closure(new)
    assert any(k == len(order) or order[k][0] > last for k in at), "uncached access is missing after %d: %s, %s" % (
        len(got), order[max(at)], what + near(order[max(at)][0]))
    return len(got)


def random_part(rng, count, name):
    oracle, programs, info, clashes = Oracle(name != "real"), [], [], 0
    others = {oracle.d: oracle}
    while len(programs) < count:
        p = one(rng, name)
        if p is None:
            continue
        if oracle.d != bool(p.flags & M32):
            oracle = others.setdefault(bool(p.flags & M32), None) or Oracle(bool(p.flags & M32))
            others[oracle.d] = oracle
        variants(p)
        try:
            states, writes, traps = oracle.run(p, 250)
        except Clash:
            clashes += 1
            continue
        n = len(states) - 1
        if n < 25:
            continue
        p.count = n + 200 if oracle.ended else n - 12
        programs.append(p)
        info.append((states, writes, traps, oracle.bits, oracle.ended, oracle.order))
    total = clocks = seen = faults = uncached = 0
    for p, (states, writes, traps, bits, ended, order), r in zip(programs, info, simulate(programs)):
        if BUS and r.error and r.error.startswith("! undefined"):      # a store to WP memory whose line is changed in the cache
            clashes += 1
            continue
        what = "%s, seed %d, flags %d, modes %d, cr3 %x, %d programs before" % (name, p.seed, p.flags, p.modes, p.cr3, programs.index(p))

        def near(n):
            out = []
            for e, g, *_ in states[max(0, n - 8):n + 1]:
                b = p.code[e - p.eip:e - p.eip + 15]
                i = next(oracle.md.disasm(b, e), None)
                out.append("%x %s %s | %s" % (e, i.mnemonic if i else "?", i.op_str if i else "", " ".join("%x" % v for v in g)))
            return "\n" + "\n".join(out)
        last = 0
        for n, eip, *regs, f in r.states:
            assert n < len(states), "went on after the end, " + what
            want = states[n]
            assert (eip, regs) == (want[0], want[1]), "after %d instructions: EIP %x %s\nUnicorn %x %s\n%s %s" % (
                n, eip, ["%x" % v for v in regs], want[0], ["%x" % v for v in want[1]], what + near(n), r.error)
            assert flags_of(f) & want[3] == want[2] & want[3], "after %d instructions: flags %x, Unicorn %x of %x, %s" % (
                n, flags_of(f), want[2], want[3], what + near(n))
            last = n
        have = ["%d %x %x %x" % x for x in r.traps]
        want = ["%d %x %x %x" % (x if x[0] != 1 else (1, x[1], 0, 0)) for x in traps]
        have = [h if not h.startswith("1 ") else "%s 0 0" % " ".join(h.split()[:2]) for h in have]
        assert have == want[:len(have)] and (not ended or len(have) == len(want)), "exceptions %s, expected %s, after %d, %s %s" % (
            have, want, last, what + near(last), r.error)
        assert last >= min(p.count, len(states) - 1), "only %d of %d instructions, %s, %s" % (last, len(states) - 1, r.error, what + near(last))
        mine = []
        for a, be, d, _ in r.writes:
            k = (be & -be).bit_length() - 1
            size = be.bit_count()
            mine.append((a + k, size, d >> 8 * k & (1 << 8 * size) - 1))
        for i, w in enumerate(writes):
            if i >= len(mine):
                assert w[0] > last, "store %d is missing, %s, %s" % (i, what + near(w[0]), r.error)
                break
            assert mine[i] == w[1:], "store %d of instruction %d: %s, expected %s, %s" % (
                i, w[0], ["%x" % x for x in mine[i]], ["%x" % x for x in w[1:]], what + near(w[0]))
        assert r.error is None, "%s, %s" % (r.error, what + near(last))
        if p.typed:
            uncached += in_order(r, order, last, ended, what, near)
        dirty = {(a + i // 8, 1 << i % 8) for a, d in r.bits for i in range(64) if d >> i & 1}
        wrong = {x for x in dirty if x[1] == D} - set(bits)
        assert not wrong, "dirty bits that nobody wrote: %s, %s" % ([("%x" % a, d) for a, d in wrong], what)
        if ended and not p.modes & PGE:         # global translations outlive MOV CR3: no accessed bits in the new tables
            wrong = set(bits) - dirty
            assert not wrong, "bits that were not set: %s, %s" % ([("%x" % a, d, bits[a, d]) for a, d in wrong], what + near(min(bits[x] for x in wrong)))
        total, clocks, seen, faults = total + last, clocks + r.clocks, seen | r.seen, faults + len(r.traps)
    if uncached:
        name_ = ", %d uncached accesses in order, %d programs left out" % (uncached, clashes)
        print("PASS: %s%s" % (name, name_))
    missing = [s[0] for i, s in SEEN.items() if not seen >> i & 1 and name in s[1].split()]
    rare = [s[0] for i, s in SEEN.items() if not s[1] and seen >> i & 1 and (i >= 60 or not BUS)]
    print("PASS: %s, %d programs, %d instructions, %d exceptions, %d of %d situations, rare ones: %s%s" % (
        name, count, total, faults, seen.bit_count(), len(SEEN), "; ".join(rare) or "none", ", not yet: %s" % missing if missing else ""))
    assert not missing or count < 300, "%s never reached: %s" % (name, missing)


def test_order(rng, count):
    """Two processors and two places: the other one writes X = k, then Y = k, and what this one reads must not go back; or this
    one writes and the other one reads (OPT p. 85, specification 9.10)."""
    programs, want = [], []
    for _ in range(count):
        kind, eip, slow = rng.choice([1, 1, 2]), 0x40000, rng.random() < 0.5
        x = 0x400000 + 4 * rng.randrange(1024)
        y = rng.choice([x ^ 4, x ^ 64, x ^ 0x140, x + 0x8000, x + 0x3040])
        others = [x + 0x8000, x + 0x10000, x + 0x18000, y + 0x10000, x + 0x40000, x + 0x80000, 0x500000]
        code, reads, n = b"\x31\xc0", [], 1                 # EAX is 0
        late, more = rng.choice([0, 0.3, 0.7]), rng.choice([0, 0.2])
        for k in range(1, rng.randrange(30, 110)):
            pair = [y, x] if rng.random() < 0.8 else [x, y] if rng.random() < 0.5 else [x, x]
            for a in pair:
                if rng.random() < more:
                    code, n = code + b"\x8b\xa8" + rng.choice(others).to_bytes(4, "little"), n + 1        # MOV EBP, [EAX+..]
                if rng.random() < late and a is pair[0]:
                    m = rng.randrange(1, 8)
                    code, n = code + b"\x0f\xaf\xc0" * m, n + m
                if kind == 1:
                    r = (1, 2, 3, 7)[len(reads) % 4]
                    code += bytes([0x8B, 0x80 | r << 3]) + a.to_bytes(4, "little")
                    n += 1
                    reads.append((n, r, a == x))
            if kind == 2:
                for a in (x, y):
                    code, n = code + bytes([0xC7, 0x80]) + a.to_bytes(4, "little") + k.to_bytes(4, "little"), n + 1
        p = Program(M32 | SLOW * slow | SHARED * (rng.random() < 0.5) | L2_OFF * (rng.random() < 0.1) | rng.randrange(4) << 8, eip, rng.randrange(1 << 30))
        p.memory, p.zero, p.litmus = [(eip, code + UD)], sorted({a >> 12 for a in others + [x, y]}), (kind, x, y)
        programs.append(p)
        want.append((n, reads))
    changes = seen = 0
    for i, (p, (n, reads), r) in enumerate(zip(programs, want, simulate(programs))):
        what = "order, program %d, X at %x, Y at %x, kind %d, flags %d" % (i, p.litmus[1], p.litmus[2], p.litmus[0], p.flags)
        assert r.error is None and r.states[-1][0] == n and r.traps[-1][0] == 1, "%s, %s of %d instructions, %s" % (r.error, r.states[-1][0], n, what)
        low, states, seen = [0, 0], r.states, seen | r.seen      # what Y and X must be at least
        at = 0
        for k, reg, is_x in reads:
            while states[at][0] < k:
                at += 1
            assert states[at][0] < k + 3
            v = states[at][2 + reg]
            assert v >= low[is_x], "instruction %d reads %s = %d, but %d is known: %s" % (k, "YX"[is_x], v, low[is_x], what)
            changes += v > low[is_x]
            low[is_x] = v
            low[not is_x] = max(low[not is_x], v - is_x)    # Y = k is after X = k; X = k after Y = k - 1
    print("PASS: order, %d programs, %d new values seen%s" % (count, changes, ", with loads that ran again" if seen >> 79 & 1 else ""))
    assert count < 300 or seen >> 79 & 1, "no load ran again"


# ---------------------------------------------------------------- timing

def second(code, setup=b"", memory=(), pad=28, flags=0):
    """The events of code that runs twice, the second time from the caches: {instruction's offset: {stage: [clocks]}}.
    ESP counts; registers begin with the values of `setup` both times."""
    start = b"\xbc\x02\x00\x00\x00"
    head = setup + b"\x90" * pad + b"\xeb"                    # a jump, so that the code begins with a window and a line
    gap = -(len(start) + len(head) + 1) % 16
    head += bytes([gap]) + b"\x90" * gap
    body = head + code
    loop = b"\x90" * 300 + b"\x4c\x0f\x85" + (-(len(body) + 307) & FULL).to_bytes(4, "little")
    eip = 0x40000
    p = Program(M32 | TRACE | CALM | flags, eip, 1)
    p.memory = [(eip, start + body + loop + UD)] + list(memory)
    p.zero = [a for a in range(0, 0x30)]
    end = eip + len(start) + len(body) + len(loop) - 1
    first = eip + len(start) + len(head)
    p.pred = {end: eip + len(start), first - gap - 1: first}
    r = simulate([p])[0]
    assert r.error is None, r.error
    out, tags = {}, {}
    for e in sorted((e for e in r.events if e[0] in "DIGAXLSMTC"), key=lambda e: (e[1], e[0] == "D")):     # a tag may be free and used again
        if e[0] == "D":
            out[e[3] - first] = tags[e[2]] = {"D": [e[1]]}          # the last time counts
            if e[3] == first:
                place = e[2] & 3
        elif e[2] in tags:
            tags[e[2]].setdefault(e[0], []).append(e[1])
    return out if place == 0 else second(code, setup, memory, pad + 1, flags)      # it has to begin a line


def table(name, code, expect, setup, memory=()):
    """As in test_core.py: one string per instruction, a column per clock, in the letters of OPT p. 228."""
    at, start, events = 0, None, second(b"".join(code), setup, memory)
    for number, (b, want) in enumerate(zip(code, expect), 1):
        s = events[at]
        at += len(b)
        start = start or s["D"][0] - 1
        have = {}

        def put(clock, letter):
            have[clock - start] = have.get(clock - start, "") + letter
        put(s["D"][0], "D")
        if "G" in s:
            a = s["S"][0]
            put(s["G"][0], "I"), put(s["A"][0], "&"), put(a, "S"), put(a + 1, "A"), put(a + 2, "$")
            assert s.get("L", [a + 2]) == [a + 2] and "M" not in s, "%s, instruction %d: %s" % (name, number, s)
        if "I" in s:
            put(s["I"][-1], "I")
            for c in range(s["I"][-1] + 1, s.get("X", [s["I"][-1] + 4])[-1] + 1):
                put(c, "E")
        want = {c: w for c, w in enumerate(want.split(), 1) if w != "."}
        assert have == want, "%s, instruction %d: %s, expected %s" % (name, number, have, want)


def test_tables(rng, count):
    """OPT tables 7 and 8 again, now with the caches."""
    h = bytes.fromhex
    regs = lambda **v: b"".join(bytes([0xB8 + tc.NAMES.index(k)]) + x.to_bytes(4, "little") for k, x in v.items())
    table("OPT table 7", [h(x) for x in ("0fafc1", "46", "bff4070000", "03fb", "c1e008", "83c80f", "43", "03f2")],
          ["D I E E E E", ". D I E", ". D I E", ". D . I E", ". . D . . I E", ". . D . . . I E", ". . D . I E", ". . . D I E"], b"")
    rest = [h(x) for x in ("8b39", "2b4214", "c1f805", "034f04", "83e31f", "8b3500f10000", "0b4c8608")]
    printed = ["D I E", "D I &S A $", "D I &S A $I E", ". D . . . I E", ". D . . I &S A $I E", ". D I E",
               ". . D I & S A $", ". . D . . . . I &S A $I E"]
    table("OPT table 8", [h("4d")] + rest, printed, regs(ax=0, cx=0x10000, dx=0x11000, bx=5, bp=0, si=0, di=0),
          [(0x10000, b"\x08")])                               # instructions 5 and 7 use different banks
    print("PASS: tables, OPT tables 7 and 8 from the caches, all clocks")


def test_timing(rng, count):
    """What specification 9.1 to 9.3 says about clocks. EBX = 10000h, ECX = 11223344h, memory is zero there."""
    h, n = bytes.fromhex, 0
    setup = h("bb00000100 b944332211 be00000100 bf00000100".replace(" ", ""))

    def run(text):
        code = [h(x) for x in text.split()]
        e, at, out = second(b"".join(code), setup), 0, []
        for b in code:
            out.append(e[at])
            at += len(b)
        return out
    use = lambda s: s["L"][-1] - s["G"][0]              # address operation to data
    # Load, and a load that is split between two quadwords: one clock more
    for text, want in (("8b03", 3), ("8b4305", 4), ("668b4307", 4), ("8a4307", 3), ("8b433d", 4), ("8b4304", 3)):
        s = run(text)[0]
        assert use(s) == want and "M" not in s, "%s: %s" % (text, s)
        n += 1
    # Two loads in one clock: the same bank only with the same set (ASSUMPTION A30)
    for text, late in (("8b03 8b5308", 0), ("8b03 8b5304", 0), ("8b03 8b5340", 1), ("8b03 8b9300010000", 1), ("8b03 8b5348", 0),
                       ("8b03 8b9300800000", 0), ("8b03 8b9308800000", 0)):
        a, b = run(text)
        assert b["L"][-1] - a["L"][-1] == late, "%s: %s %s" % (text, a, b)
        n += 1
    # Forwarding (OPT p. 86 to 90): store, load; True: from the store, False: only when the store has written
    for text, forward in (
            ("890b 8b03", True), ("890b 668b03", True), ("890b 8a03", True), ("66890b 668b03", True), ("66890b 8a03", True),
            ("880b 8a03", True), ("890b 8b4304", None), ("890b 8b4308", None),
            ("66890b 8b03", False), ("880b 8b03", False), ("880b 668b03", False),                  # narrow to wide
            ("890b 668b4302", False), ("890b 8a4301", False), ("890b 8a4303", False),              # not at the beginning
            ("894b02 8b4302", False), ("894b01 8a4301", False), ("66894b03 668b4303", False),      # misaligned
            ("0f7f03 0f6f03", True), ("0fe703 0f6f03", False),                                     # MOVQ; MOVNTQ is write-combining (A49)
            ("882b 8a03", False),                                                                  # AH, BH, CH, DH
            ("890b 8b8300100000", None), ("890b 8b8300800000", None)):                             # another page
        store, load = run(text)
        good = "M" not in load and use(load) <= 4
        assert "C" in store, "%s: %s %s" % (text, store, load)
        wrote = store["C"][-1]
        if forward is False:
            assert load["S"][-1] > wrote and "M" in load, "%s: %s %s" % (text, store, load)
        else:
            assert good and load["S"][-1] < wrote, "%s: %s %s" % (text, store, load)
        n += 1
    # The value is there: no time to compare, the random programs do that. A store waits for its data, a load for them
    store, load = run("0fafc9 890b 8b03")[1:]
    assert load["M"] and load["L"][-1] > store["T"][-1] and load["S"][-1] < store["C"][-1], (store, load)
    # Two stores per clock into different banks, one into the same
    for text, late in (("890b 894b08", 0), ("890b 894b04", 1), ("890b 894b48", 0)):
        a, b = run(text)
        assert b["C"][-1] - a["C"][-1] == late, "%s: %s %s" % (text, a, b)
        n += 1
    # A line from the L2, at each clock of its RAMs: from the address operation to data. Another line of the same place in L1
    # has taken it away before. The RAMs' clock runs free, so two results are possible or more
    clocks = {}
    for ratio, name in enumerate(("1/2", "2/5", "1/3", "2/3")):
        for wait in range(12):
            # MOV EAX, [EBX]; MOV EAX, [EAX+EBX+8000h]; MOV EAX, [EAX+EBX+10000h]; IMUL EAX, EAX ...; MOV EAX, [EAX+EBX]
            code = h("8b03 8b841800800000 8b841800000100".replace(" ", "")) + h("0fafc0") * (wait % 6) + h("01c0") * (wait // 6) + h("8b0418")
            out = second(b"".join([code]), setup, flags=ratio << 8)
            s = out[len(code) - 3]
            clocks.setdefault(name, set()).add(use(s))
            n += 1
    print("PASS: timing, %d cases of loads and stores; a load from the L2: %s clocks" % (
        n + 1, ", ".join("%d to %d (RAMs at %s)" % (min(v), max(v), k) for k, v in clocks.items())))


def identity(modes, big):
    """Tables that translate every address below 64 MB to itself, from 16 MB on with large pages if `big`."""
    top, n, bits, flags = 0x100000, 8 if modes & PAE else 4, 21 if modes & PAE else 22, P | W | U | A | D
    entry = lambda x: x.to_bytes(n, "little")
    out, tables = [], top + 0x1000 * (2 if modes & PAE else 1)
    directory = b""
    for i in range(1 << 26 - bits):
        if big and i << bits >= 1 << 24:
            directory += entry(i << bits | flags | PS)
        else:
            directory += entry(tables + 0x1000 * i | flags)
            out.append((tables + 0x1000 * i, b"".join(entry(i << bits | j << 12 | flags) for j in range(4096 // n))))
    if modes & PAE:
        out += [(top, entry(top + 0x1000 | P) + bytes(24)), (top + 0x1000, directory)]
    else:
        out.append((top, directory))
    return top, out


def test_sizes(rng, count):
    """Sizes, ways and replacement of caches and TLBs (specification 9.3 to 9.5), counted in misses."""
    cases = 0

    def run(code, modes=0, big=False, more=(), zero=(), change=None, end=1):
        """`code` at 40000h in program order. Returns the misses: lines from memory, and entries for the first TLBs."""
        nonlocal cases
        cases += 1
        cr3, tables = identity(modes, big) if modes else (0, [])
        p = Program(M32 | TRACE | CALM, 0x40000, 1, modes, cr3)
        p.memory = tables + [(0x40000, code)] + list(more)
        p.zero = sorted(set(zero))
        if change:
            change(p)
        r = simulate([p])[0]
        assert r.error is None and r.traps[-1][0] == end, (r.error, r.traps)
        return [(e[2] > 5, e[4]) for e in r.events if e[0] == "Q"], [e[2:] for e in r.events if e[0] == "K"], r

    def loads(addresses):
        """One after the other: each address needs the zero that the load before it gives."""
        return b"\x31\xc0" + b"".join(b"\x8b\x80" + a.to_bytes(4, "little") for a in addresses)

    def data(addresses, *a, **k):
        q, t, r = run(loads(addresses) + UD, *a, zero=[x >> 12 for x in addresses], **k)
        return [x for c, x in q if not c and x & ~63 in {y & ~63 for y in addresses}], [x[1:] for x in t if x[0] == 0]

    def jumps(places, rounds, *a, **k):
        """A chain of jumps through the places, so many times."""
        code = b"\xbc" + rounds.to_bytes(4, "little") + b"\xe9" + (places[0] - 0x4000A & FULL).to_bytes(4, "little")
        more = [(x, b"\xe9" + (y - x - 5 & FULL).to_bytes(4, "little") + UD) for x, y in zip(places, places[1:])]
        x = places[-1]
        more.append((x, b"\x4c\x0f\x85" + (places[0] - x - 7 & FULL).to_bytes(4, "little") + UD))
        q, t, r = run(code, *a, more=more, **k)
        return [x for c, x in q if c and x & ~63 in {y & ~63 for y in places}], [x[1:] for x in t if x[0] == 1]
    # Caches: 64 KB, two ways of 32 KB, the line used least recently goes
    a, b, c = 0x210000, 0x218000, 0x220000
    assert data([a, b, a, c, a, b, c])[0] == [a, b, c, b, c], "D-cache, replacement"
    all_ = [0x210000 + 64 * i for i in range(1024)]
    assert data(all_ * 2)[0] == all_, "D-cache, size"
    assert sorted(jumps([a, b, a + 64, b + 64], 3)[0]) == [a, a + 64, b, b + 64], "I-cache, ways"      # a miss brings the next line, too
    many = jumps([a, b, c], 3)[0]
    assert many == [a, b, c] * 3, "I-cache, three lines in two ways: %s" % many
    # L2: 512 KB, two ways of 256 KB, the line used least recently goes. What it does not have comes from the system
    def second_level(ranges, rounds, flags=0, gone=None, then=()):
        """Loops through (first address, lines). Returns the lines that the system was asked for in each round."""
        code = b"\x31\xc0"
        for i, (x, n) in enumerate(ranges * rounds + list(then)):                    # MOV EBX, x; ADD EBX, EAX, which is zero; MOV ECX, n; L: MOV EAX, [EBX]; ADD EBX, 64; DEC ECX; JNZ L
            if gone and i == len(ranges) * rounds:          # MOV EBX, gone; ADD EBX, EAX; MOVNTQ [EBX], MM0
                code += b"\xbb" + gone.to_bytes(4, "little") + b"\x01\xc3\x0f\xe7\x03"
            code += b"\xbb" + x.to_bytes(4, "little") + b"\x01\xc3\xb9" + n.to_bytes(4, "little") + bytes.fromhex("8b0383c3404975f8")
        nonlocal cases
        cases += 1
        p = Program(M32 | TRACE | CALM | flags, 0x40000, 1)
        p.memory = [(0x40000, code + UD)]
        p.zero = sorted({i for x, n in ranges + list(then) for i in range(x >> 12, x + 64 * n + 4095 >> 12)})
        out = simulate([p])[0]
        assert out.error is None and out.traps[-1][0] == 1, (out.error, out.traps)
        return [e[4] for e in out.events if e[0] == "Y" and e[2] < 6 and any(x <= e[4] < x + 64 * n for x, n in ranges + list(then))]        # not wrong paths
    line = lambda x, n: [x + 64 * i for i in range(n)]
    a, b, c = 0x201000, 0x241000, 0x281000                  # the code is in sets 0 to 7, these begin in set 64
    x, y = a + 0x8000, a + 0x10000                          # the same place in L1, another one here
    each = lambda *x: [(y, 1) for y in x]
    assert second_level(each(a, b, x, y, a, c, a, b), 1) == [a, b, x, y, c, b], "L2, replacement"
    assert second_level(each(a, b, a, c, a), 1) == [a, b, c, a], "L2: it does not see what L1 has, and takes it away"
    some = lambda *x: [y for z in x for y in line(z, 600)]
    # MOVNTQ removes a line. The next one goes to its place, although the other way was used longer ago
    assert second_level(each(a, b), 1, gone=b, then=each(c, x, y, a)) == [a, b, c, x, y], "L2, an empty way"
    assert second_level([(a, 600), (b, 600)], 3) == some(a, b), "L2, two ways"
    assert second_level([(a, 600), (b, 600), (c, 600)], 2) == some(a, b, c) * 2, "L2, three lines in two ways"
    assert second_level([(a, 1536)], 2, L2_OFF) == line(a, 1536) * 2, "L2 off"
    assert second_level([(a, 4032), (b, 4032)], 2) == line(a, 4032) + line(b, 4032), "L2, size"
    # TLBs. Each list is walked through twice; what counts is the second time
    small = lambda n: [0x400000 + 0x1040 * i for i in range(n)]
    page = lambda x: x & ~0xFFF
    for modes in (PG, PG | PAE):
        for n, level in ((24, 0), (25, 1), (256, 1), (320, 2)):
            t = data(small(n) * 2, modes)[1]
            want = [(2, page(x)) for x in small(n)] + [(level, page(x)) for x in small(n) if level]
            assert t == want, "D-TLB, %d pages, modes %d: %d and %d" % (n, modes, len(t), len(want))
        t = data([0x400000, 0x401000] + [0x400000, 0x402000] * 12 + small(25)[3:] + [0x401000, 0x400000], modes)[1]
        assert t[25:] == [(1, 0x401000), (1, 0x400000)], "D-TLB, replacement: %s" % t[-3:]
        size = 1 << (21 if modes & PAE else 22)
        for pages, again in ((range(8), 0), (range(0, 8, 2), 0), (range(0, 10, 2), 1), (range(1, 9, 2), 0)):
            if (max(pages) + 1) * size > 0x3000000:
                continue
            at = [0x1000000 + size * i for i in pages]
            t = data(at * 2, modes | (PSE if size >> 22 else 0), True)[1]
            assert t == [(2, x) for x in at] * (1 + again), "D-TLB, large pages %s, modes %d: %s" % (list(pages), modes, t)
        # Code: 16 entries with the page where it starts
        for n, level in ((15, 0), (16, 0), (17, 1)):
            at = small(n)
            t = jumps(at, 3, modes)[1]
            want = [(2, 0x40000)] + [(2, page(x)) for x in at] + [(level, page(x)) for _ in range(2) for x in at if level]
            assert t == want, "I-TLB, %d pages, modes %d: %s" % (n, modes, t)
        at = [0x1000040 + 0x40 * i + size * i for i in range(8)]
        t = jumps(at, 3, modes | (PSE if size >> 22 else 0), True)[1]
        assert t == [(2, 0x40000)] + [(2, page(x)) for x in at], "I-TLB, large pages: %s" % t

    # MOV CR3 leaves global entries alone
    def global_(p):
        i = next(i for i, (a, b) in enumerate(p.memory) if b[:4] == (0x400000 | P | W | U | A | D).to_bytes(4, "little"))
        a, b = p.memory[i]
        p.memory[i] = (a, bytes([b[0]]) + bytes([b[1] | G >> 8]) + b[2:])
    for modes, want in ((PG | PGE, [0x401000]), (PG, [0x400000, 0x401000])):
        code = loads([0x400000, 0x401000]) + b"\xbb" + (0x100000).to_bytes(4, "little") + b"\x0f\x22\xdb" + loads([0x400000, 0x401000]) + UD
        t = [x[2] for x in run(code, modes, zero=[0x400, 0x401], change=global_)[1] if x[0] == 0]
        assert t == [0x400000, 0x401000] + want, "global pages, modes %d: %s" % (modes, t)

    # The TLB still has a page that may be written and is not dirty. Meanwhile its entry has gone: the walk for the dirty bit faults.
    # The second instruction has loaded its value before that
    def clean(p):
        i = next(i for i, (a, b) in enumerate(p.memory) if b[:4] == (0x400000 | P | W | U | A | D).to_bytes(4, "little"))
        a, b = p.memory[i]
        p.memory[i] = (a, bytes([b[0] & ~D]) + b[1:])
    for modes in (PG, PG | PAE):
        for insn in (b"\x89\x05", b"\x01\x05", b"\xff\x05"):
            tables = identity(modes, False)[1]
            at = next(a for a, b in tables if b[:4] == (0x400000 | P | W | U | A | D).to_bytes(4, "little"))
            code = loads([0x400000]) + b"\xc7\x05" + at.to_bytes(4, "little") + bytes(4) + b"\x8b\x05" + at.to_bytes(4, "little")
            code += insn + (0x400000).to_bytes(4, "little")
            r = run(code + UD, modes, zero=[0x400], change=clean, end=6)[2]
            assert r.traps == [(6, 0x40000 + len(code) - 6, 0x400000, 2)], "an entry that has gone: %s" % r.traps

    # A store across two pages, and the second one is not there: the first one must not become dirty
    def half(p):
        for lin, off in ((0x400000, D), (0x401000, P)):
            word = (lin | P | W | U | A | D).to_bytes(4, "little")
            i = next(i for i, (a, b) in enumerate(p.memory) if word in b)
            a, b = p.memory[i]
            at = b.index(word)
            p.memory[i] = (a, b[:at] + (lin | (P | W | U | A | D) & ~off).to_bytes(4, "little") + b[at + 4:])
    for modes in (PG, PG | PAE):
        for before in ([], [0x400000]):                     # the first page is in the TLB, or not
            for insn in (b"\x89\x05", b"\x01\x05"):
                code = loads(before) + insn + (0x400FFE).to_bytes(4, "little")
                r = run(code + UD, modes, zero=[0x400], change=half, end=6)[2]
                assert r.traps[0][:3] == (6, 0x40000 + len(code) - 6, 0x401000) and not any(x[1] & (D | D << 32) for x in r.bits), (
                    "the first page is dirty", modes, before, r.traps, r.bits)

    # A line is kept out of the caches for a MOVNTQ, and loads behind it want the line: the store has to get a port (A31)
    for n in range(1, 20):
        for split in (0, 1):
            run(b"\xbb" + (0x210000 - 4 * split).to_bytes(4, "little") + b"\x0f\xe7\x03" + b"\x8b\x43\x20" * n + UD, zero=[0x20F, 0x210])

    # The lines of a MOVNTQ are changed in the caches. They have to go to memory first, both of them, also if a UC access has just
    # been there. The bench compares memory with the stores in their order
    for split in (0, 1):
        for uc in (b"", b"\x89\x0d", b"\x8b\x15"):          # MOV [220000h], ECX; MOV EDX, [220000h]
            for wait in range(8):
                p = Program(M32 | CALM, 0x40000, 1 + wait)
                p.types.update({0x200: 0x220000, 0x201: 0xFFFFFF000 | 0x800})
                code = b"\xb9\x11\x22\x33\x44\xbb" + (0x210000 - 4 * split).to_bytes(4, "little")
                code += b"\x89\x4b\x08\x89\x4b\xf8\x89\x0b\x89\x4b\x04" + b"\x0f\x6f\x05" + (0x210100).to_bytes(4, "little")      # stores around it, MM0
                code += b"\x40" * 9 * wait + (uc + (0x220000).to_bytes(4, "little") if uc else b"") + b"\x0f\xe7\x03\x8b\x43\x04\x8b\x53\x08"
                p.memory, p.zero = [(0x40000, code + UD)], [0x20F, 0x210, 0x220]
                r = simulate([p])[0]
                assert r.error is None and r.traps[-1][0] == 1, ("MOVNTQ to changed lines", split, uc, wait, r.error)
                cases += 1

    # A large page of two memory types has entries for 4 KB. INVLPG for one of its addresses has to remove them all
    def mixed(p):
        p.types.update({0x200: 0x1010000 | 4, 0x201: 0xFFFFFF000 | 0x800})
    two = [0x1000000, 0x1001000]
    for modes in (PG | PSE, PG | PAE):
        code = loads(two * 2) + b"\x0f\x01\x3d" + two[0].to_bytes(4, "little") + loads(two) + UD
        t = [x[2] for x in run(code, modes, True, zero=[0x1000, 0x1001], change=mixed)[1] if x[0] == 0]
        assert t == two * 2, "INVLPG in a large page of two types, modes %d: %s" % (modes, [hex(x) for x in t])

    # Code that is not cacheable, and a store to it whose address becomes known at any clock around the read of the line
    programs = []
    for kind in (0, 1):
        for coarse in range(24):                            # so many times five clocks, and one
            for fine in range(5):
                p = Program(M32 | CALM, 0x40000, 1 + fine)
                p.types.update({0x200: 0x210000 | kind, 0x201: 0xFFFFFF000 | 0x800})
                code = b"\x31\xc0\x31\xc9\xbb" + (0x210000 - fine).to_bytes(4, "little") + b"\x6b\xdb\x01" * coarse + b"\x43" * fine
                code += b"\xc6\x03\x41\xe9"                  # MOV BYTE [EBX], 41h: INC EAX becomes INC ECX
                code += (0x210000 - 0x40000 - len(code) - 4).to_bytes(4, "little")
                p.memory = [(0x40000, code), (0x210000, b"\x40" + UD)]
                programs.append(p)
    for i, r in enumerate(simulate(programs)):
        assert r.error is None and r.traps[-1][0] == 1, (i, r.error, r.traps)
        assert r.states[-1][2:4] == (0, 1), "old code from a line that is not cacheable, delay %d: %s" % (i, r.states[-1])
    cases += len(programs)
    print("PASS: sizes, %d cases" % cases)


def test_flat(rng, count):
    """No paging."""
    random_part(rng, count, "flat")


def test_paging(rng, count):
    """Tables with 32-bit entries, changed while the program runs."""
    random_part(rng, count, "paging")


def test_pae(rng, count):
    random_part(rng, count, "pae")


def test_code(rng, count):
    """Stores into the code, also through another linear address."""
    random_part(rng, count, "code")


def test_share(rng, count):
    """Lines that a second processor writes, too."""
    random_part(rng, count, "share")


def test_aliases(rng, count):
    """Split accesses that dispute lines."""
    random_part(rng, count, "aliases")


def test_types(rng, count):
    """Pages and ranges of all memory types."""
    random_part(rng, count, "types")


def test_small(rng, count):
    """All kinds of programs. For a simulator whose L2 has 16 sets: lines leave it all the time."""
    random_part(rng, count, "small")


def test_real(rng, count):
    """16-bit code with segment bases."""
    random_part(rng, count, "real")


def show(seed, part, number):
    """For debugging: one program of a part with all events."""
    rng, programs = random.Random("%d %s" % (seed, part)), []
    oracles = {}
    while len(programs) <= number:
        p = one(rng, part)
        if p is None:
            continue
        variants(p)
        d = bool(p.flags & M32)
        oracle = oracles.get(d) or oracles.setdefault(d, Oracle(d))
        try:
            n = len(oracle.run(p, 250)[0]) - 1
        except Clash:
            continue
        if n >= 25:
            p.count = n + 200 if oracle.ended else n - 12
            programs.append(p)
    p = programs[number]
    p.flags |= TRACE
    print(subprocess.run([SIM], input=p.text(), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout)


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    if sys.argv[4:5] == ["show"]:                            # show PART NUMBER
        return show(seed, sys.argv[5], int(sys.argv[6]))
    for part in sys.argv[4:] or "flat paging pae code aliases real".split():
        globals()["test_" + part](random.Random("%d %s" % (seed, part)), count)


if __name__ == "__main__":
    main()
