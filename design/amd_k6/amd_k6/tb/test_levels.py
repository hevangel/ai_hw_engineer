#!/usr/bin/env python3
"""Random programs of protected mode at all levels, against QEMU.

usage: test_levels.py SIMULATOR SEED COUNT

Every program has its own descriptor tables, gates, task state segment, permission map of the
ports and pages, most of them good and some not. It starts in real mode, goes to a random level,
and there does what depends on descriptors and levels: loads segment registers, jumps, calls,
returns, interrupts, reads and writes ports, flags and protected pages. The first exception, or
the end, goes to a routine that saves everything on its stack. Then the memories must agree.

QEMU runs the same bytes from the same address, on a machine without devices. It does not check
limits and types of segments when data are accessed; those are in test_segments.py.
More differences are allowed, because QEMU leaves out what Intel's manual says: the accessed bit
of code and of a stack that comes from the task state segment, RF in the flags that a fault saves, and bit 0 (EXT) of an error code when an exception
could not be delivered. Then there is the code of a far jump beyond the limit of the new segment
(Intel: 0, QEMU: the selector), and the page fault of a read-modify-write instruction, which the K6
reports as a write. test_segments.py has rules for them.
"""
import os
import random
import shutil
import struct
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

SIZE = 0x20000                                  # what a program uses; the machine has 1 Mbyte
GDT, IDT, TSS_, LDT, PDIR, PTAB = 0x1000, 0x1800, 0x2000, 0x2800, 0x3000, 0x4000
BOOT, STUBS, CODE = 0x8000, 0x9000, 0xA000
STACKS = 0x10000                                # 1000h for each level, then the pages with random rights
BUFFER = 0x1E000                                # what INS writes is not compared
FLAGS = 0x8D5
LAST = 0x40                                     # INT that ends a program


def descriptor(base, limit, access, flags):
    """flags: G, D/B"""
    if limit > 0xFFFFF:
        limit, flags = limit >> 12, flags | 8
    return struct.pack("<HHBBBB", limit & 0xFFFF, base & 0xFFFF, base >> 16 & 0xFF, access, flags << 4 | limit >> 16, base >> 24)


def gate(sel, offset, access, count=0):
    return struct.pack("<HHBBH", offset & 0xFFFF, sel, count, access, offset >> 16)


class Program:
    strict = False                              # handlers at level 0 only

    def __init__(self, seed):
        self.r = r = random.Random(seed)
        self.m = bytearray(SIZE)
        self.gdt = [bytes(8)]
        self.ldt = []
        self.idt = [None] * (LAST + 1)
        flat = 0xFFFFFFFF
        # Fixed: code and stack for level 0, TSS, LDT
        self.c0, self.d0 = self.add(descriptor(0, flat, 0x9A, 4)), self.add(descriptor(0, flat, 0x92, 4))
        self.wide_tss = r.random() < 0.75
        self.tss_limit = r.choice([0x67, 0x68, 0x80, 0xA0, 0x2B, r.randrange(0x100)]) if r.random() < 0.4 else 0xFF
        self.tr = self.add(descriptor(TSS_, self.tss_limit, 0x89 if self.wide_tss else 0x81, 0))
        self.lt = self.add(descriptor(LDT, 0x7F, 0x82, 0))
        # For each level flat code and data, 32 and 16 bits
        self.code = {(n, big): self.add(descriptor(0, flat if big else 0xFFFF, 0x9A | n << 5 | r.choice([0, 1]), 4 * big), n)
                     for n in range(4) for big in (1, 0)}
        self.data = {(n, big): self.add(descriptor(0, flat, 0x92 | n << 5 | r.choice([0, 1]), 4 * big), n)
                     for n in range(4) for big in (1, 0)}
        self.conforming = [self.add(descriptor(0, flat, 0x9E | n << 5, 4)) for n in range(4)]
        self.odd = []
        for _ in range(8):                      # anything
            access = r.randrange(256) if r.random() < 0.6 else 0x90 | r.randrange(16) | r.randrange(4) << 5
            self.odd.append(self.add(descriptor(0, r.choice([flat, 0xFFFF, 0xFFF, r.getrandbits(32), r.randrange(0x20000)]),
                                                access, r.choice([4, 4, 4, 0])), r.randrange(4)))
        self.level = r.choice([0, 1, 2, 3, 3, 3])
        self.big = r.random() < 0.8
        self.iopl = r.choice([0, 0, 1, 2, 3])
        self.paging = r.random() < 0.6
        self.out, self.extends = bytearray(), []
        self.first = self.level, self.big
        self.build()

    def blind(self, lines):
        return False

    # ---- Tables ----
    def add(self, d, rpl=0):
        """Into the GDT, or the LDT at times; returns the selector."""
        table, ti = (self.ldt, 4) if len(self.gdt) > 5 and len(self.ldt) < 16 and self.r.random() < 0.25 else (self.gdt, 0)
        table.append(d)
        return 8 * (len(table) - 1) | ti | rpl

    def all_conforming(self):
        return [8 * i | ti for table, ti in ((self.gdt, 0), (self.ldt, 4)) for i, d in enumerate(table) if d[5] & 0x1C == 0x1C]

    def selector(self, good):
        """`good`, or at times something else"""
        r = self.r
        x = r.random()
        if x < 0.75:
            s = good
        elif x < 0.93:
            s = r.choice(self.odd + list(self.code.values()) + list(self.data.values()) + self.conforming + [self.tr, self.lt])
        elif x < 0.96:
            s = r.randrange(4)
        else:
            s = r.randrange(0x400)
        return s & ~3 | r.randrange(4) if r.random() < 0.12 else s

    def new_gate(self, to_idt, offset, level=None):
        r = self.r
        lower = [n for n in range(4) if n <= self.level] if level is None else [level]
        n = r.choice(lower)
        wide = r.random() < 0.7
        sel = self.selector(r.choice([self.code[n, 1], self.code[n, 1], self.code[n, 0], self.conforming[n]]))
        kind = (0x0E if wide else 0x06) + r.randrange(2) if to_idt else 0x0C if wide else 0x04
        access = 0x80 | r.choice([3, 3, 3, 3, r.randrange(4)]) << 5 | kind
        if r.random() < 0.06:
            access ^= 1 << r.randrange(8)
        if access & 0x1F == 5 or (access & 0x17 == 1 and not to_idt):
            access ^= 0x80                      # tasks are for test_tasks.py
        count = 0 if to_idt else r.choice([0, 1, 2, r.randrange(32)])
        self.arrive = n, 0 if sel & ~3 == self.code[n, 0] & ~3 else 1
        if not access & 8:
            offset &= 0xFFFF                    # QEMU uses the reserved half in some places
        return gate(sel, offset, access, count)

    # ---- Code ----
    def here(self):
        return CODE + len(self.out)

    def put(self, *parts):
        for p in parts:
            self.out += bytes.fromhex(p) if isinstance(p, str) else p

    def sized(self, wide):
        """Prefix that gives this operand size"""
        return "" if wide == bool(self.big) else "66"

    def imm(self, wide, v):
        return struct.pack("<I" if wide else "<H", v & (0xFFFFFFFF if wide else 0xFFFF))

    def mov(self, reg, v):
        self.put(self.sized(1), bytes([0xB8 + reg]), self.imm(1, v))

    def push(self, wide, v):
        self.put(self.sized(wide), "68", self.imm(wide, v))

    def esp(self):
        """[ESP] with 32-bit address needs a prefix in 16-bit code; not if SS is a 16-bit stack: ESP has it all"""
        return "" if self.big else "67"

    def build(self):
        r = self.r
        self.start_eip = CODE
        for _ in range(r.randrange(1, 7)):
            r.choice([self.load, self.load, self.load, self.jump, self.jump, self.gated, self.gated, self.gated, self.ret, self.ret, self.ret,
                      self.inter, self.inter, self.ask, self.ask, self.flags, self.ports, self.ports, self.system, self.table, self.memory, self.memory])()
            if r.random() < 0.3:
                self.put(r.choice(["90", "40", "f7d8", "85c0", "f9"]))
        self.put("cd%02x" % LAST)
        self.tables()

    def load(self):
        r = self.r
        n = r.choice([0, 0, 2, 3, 4, 5])
        good = self.data[self.level, r.randrange(2) if r.random() < 0.3 else 1] if n == 2 or r.random() < 0.5 else \
            self.data[r.randrange(self.level, 4), 1]
        if n != 2 and r.random() < 0.1:
            good = 0
        sel, wide = self.selector(good), r.randrange(2)
        how = r.randrange(3)
        if how == 0:
            self.put(self.sized(0), "b8", self.imm(0, sel), "8e%02x" % (0xC0 | n << 3))
        elif how == 1:
            self.push(wide, sel)
            self.put(self.sized(wide), {0: "07", 2: "17", 3: "1f", 4: "0fa1", 5: "0fa9"}[n])
        else:
            self.push(wide, sel)
            self.push(wide, r.getrandbits(32))
            self.put(self.sized(wide), self.esp(), {0: "c4", 2: "0fb2", 3: "c5", 4: "0fb4", 5: "0fb5"}[n], "1c24")    # EBX
        self.check(n)

    def check(self, n):
        """Is the segment usable? LAR of its selector, and a read through it if it is flat."""
        if self.r.random() < 0.3:
            self.put(self.sized(1), "8c%02x" % (0xC2 | n << 3), "0f02ca" if self.big else "660f02ca")

    def target(self):
        """A code segment for JMP or CALL, and its size"""
        r = self.r
        if r.random() < 0.3:
            sel = r.choice(self.conforming[:self.level + 1])
            big = 1
        else:
            big = r.random() < 0.7
            sel = self.code[self.level, int(big)]
        return self.selector(sel), big

    def jump(self):
        r = self.r
        sel, big = self.target()
        call, wide = r.randrange(2), r.random() < 0.7
        if r.random() < 0.6:
            size = (1 if wide != bool(self.big) else 0) + 1 + (4 if wide else 2) + 2
            eip = self.where(self.here() + size)
            self.put(self.sized(wide), "9a" if call else "ea", self.imm(wide, eip), self.imm(0, sel))
        else:
            size = 2 * (1 + (4 if wide else 2) + (wide != bool(self.big))) + (wide != bool(self.big)) + (not self.big) + 3
            eip = self.where(self.here() + size)
            self.push(wide, sel)
            self.push(wide, eip)
            self.put(self.sized(wide), self.esp(), "ff", "1c24" if call else "2c24")
        self.big = big

    def where(self, eip):
        return eip if self.r.random() < 0.95 else 0x1F000       # INT 40h, beyond the limit of 16-bit code

    def gated(self):
        """A call gate"""
        r = self.r
        call = r.random() < 0.75
        level = None if call else self.level
        size = (0 if self.big else 1) + 7
        d = self.new_gate(False, self.where(self.here() + size), level)
        sel = self.add(d, r.choice([0, self.level, r.randrange(4)]))
        self.put(self.sized(1), "9a" if call else "ea", self.imm(1, r.getrandbits(32)), self.imm(0, sel))
        self.level, self.big = self.arrive

    def inter(self):
        r = self.r
        n = r.choice([i for i in range(0x20, LAST) if self.idt[i] is None])
        if r.random() < 0.1 and self.idt[3] is None:
            n = 3
        short = n == 3 and r.randrange(2)
        self.idt[n] = self.new_gate(True, self.where(self.here() + (1 if short else 2)))
        self.put("cc" if short else "cd%02x" % n)
        self.level, self.big = self.arrive

    def ret(self):
        """RETF or IRET, to this level or an outer one"""
        r = self.r
        iret, wide = r.randrange(2), r.random() < 0.7
        level = r.choice([self.level, r.randrange(self.level, 4), r.randrange(self.level, 4)])
        big = r.random() < 0.7
        sel = r.choice([self.code[level, int(big)]] * 3 + self.conforming[:level + 1]) & ~3 | level
        if sel & ~3 in self.conforming:
            big = 1
        sel = self.selector(sel)
        drop = 0 if iret else r.choice([0, 0, 0, 4, 8, 0x7FF0])         # QEMU takes the count as signed
        slot = 1 + (4 if wide else 2) + (wide != bool(self.big))
        flags = r.getrandbits(32) & (0x253ED5 if r.random() < 0.3 else 0x243ED5) | 2
        parts = [self.imm(wide, sel), None]
        if iret:
            parts.insert(0, self.imm(wide, flags))
        head = []
        outer = level != self.level or r.random() < 0.05
        stack = self.stack(level)
        if outer:
            head = [self.imm(wide, self.selector(self.data[level, 1 if r.random() < 0.8 else 0])), self.imm(wide, stack)]
            if drop:                            # lies between
                head += [self.imm(wide, 0x55)] * (drop // (4 if wide else 2) if drop < 9 else 0)
        n = len(head) + len(parts)
        size = n * slot + (wide != bool(self.big)) + (1 if iret or not drop else 3)
        parts[-1] = self.imm(wide, self.where(self.here() + size))
        for p in head + parts:
            self.put(self.sized(wide), "68", p)
        self.put(self.sized(wide), "cf" if iret else "ca" + struct.pack("<H", drop).hex() if drop else "cb")
        self.level, self.big = level, big
        self.put("90")                          # QEMU keeps RF if a jump is next

    def ask(self):
        """LAR, LSL, VERR, VERW, ARPL"""
        r = self.r
        sel = self.selector(r.choice(self.odd + self.odd + self.odd + [self.tr, self.lt] + list(self.data.values()) + self.conforming))
        self.put(self.sized(0), "bf", self.imm(0, sel))                             # DI
        self.put(self.sized(r.randrange(2)), r.choice(["0f02cf", "0f03cf", "0f02d7", "0f03d7", "0f00e7", "0f00ef", "63fe", "63f7"]))
        self.put("0f94c5", "00ed", "00ed", "85c0")                  # SETZ CH, times 4; then new flags, because QEMU may forget ZF

    def flags(self):
        r = self.r
        x = r.randrange(5)
        if x < 2:
            self.put("fa" if x else "fb")
        elif x == 2:
            self.put(self.sized(r.randrange(2)), "9c")
        else:
            wide = r.randrange(2)
            self.push(wide, r.getrandbits(32) & 0x243ED5)
            self.put(self.sized(wide), "9d")
            self.put(self.sized(1), "9c")

    def ports(self):
        r = self.r
        port, wide = r.randrange(0x100, 0x140), r.randrange(2)
        w = r.randrange(2)
        self.mov(2, port)
        x = r.randrange(5)
        if x < 2:
            self.put(self.sized(wide), "ed" if w else "ec")
            self.mov(0, 0)
        elif x < 4:
            self.put(self.sized(wide), "ef" if w else "ee")
        else:
            self.mov(7, BUFFER)
            self.mov(6, STACKS)
            self.mov(1, r.randrange(4))
            self.push(1, self.data[self.level, 1])
            self.put(self.sized(1), "07")
            self.put(self.sized(wide), r.choice(["", "f3"]), "" if self.big else "67", r.choice(["36" + ("6f" if w else "6e"), "6d" if w else "6c"]))

    def system(self):
        r = self.r
        self.put(r.choice(["0f06", "fa", "0f20c0", "0f20d8", "0f20d80f22d8", "0f01e1", "0f01f0", "0f09", "0f0139", "0f20e0",
                           self.sized(1) + "0f00c1", self.sized(1) + "0f00cb"]))

    def table(self):
        """LLDT and LTR"""
        r = self.r
        ldt = r.randrange(2)
        sel = self.selector(r.choice([self.lt, self.lt, 0]) if ldt else self.tr)
        if not ldt and sel < 4:
            sel = self.tr                       # QEMU loads 0 into TR
        self.put(self.sized(0), "b8", self.imm(0, sel), "0f00d0" if ldt else "0f00d8")

    def memory(self):
        """Pages with rights of their own, through SS, which is always there"""
        r = self.r
        a = STACKS + 0x8000 + r.randrange(6) * 0x1000 + r.choice([0, 0xFFC, 0xFFE, 0xFFF, 0x800])
        self.mov(3, a if a < BUFFER - 32 else a - 0x40)
        self.put("" if self.big else "67", self.sized(r.randrange(2)), "36", r.choice(["8b03", "8903", "0103", "ff33", "8f03", "8a03", "8703", "0fb10b", "0fc103"]))

    def stack(self, level):
        r = self.r
        s = STACKS + 0x1000 * level + 0xF00
        x = r.random()
        if x < 0.1:
            s = STACKS + 0x8000 + r.randrange(1, 6) * 0x1000 + r.choice([0, 4, 8, 16])      # over a page boundary
        elif x < 0.2:
            s += r.randrange(16)
        return s

    # ---- Everything into memory ----
    def tables(self):
        r, m = self.r, self.m

        def write(a, data):
            m[a:a + len(data)] = data

        for a in range(STACKS, STACKS + 0xE000):
            m[a] = a * 7 + (a >> 8) & 0xFF
        assert len(self.out) < 0x2000 and len(self.gdt) < 0x100 and len(self.ldt) <= 16
        write(CODE, self.out + b"\xcd\x40" * 64)
        write(0x1F000, b"\xcd\x40")
        write(0xF000, b"\xcd\x40")
        gdt = b"".join(self.gdt)
        write(GDT, gdt)
        write(LDT, b"".join(self.ldt))
        # What exceptions do: save everything, at level 0 only; from there INT 40h
        for n in range(LAST + 1):
            code = bytes.fromhex("6a%02x 60 1e 06 0fa0 0fa8 9c 16 8cc8 50 a803 7404 cd%02x ebfe 0f20d0 50 0f20c0 50 e6f4 f4" % (n, LAST))
            write(STUBS + 48 * n, code)
            if self.idt[n] is None:
                level = 0 if n == LAST or self.strict or r.random() < 0.8 else r.randrange(4)
                access = 0xEE if n == LAST else (0x8E if r.random() < 0.7 else 0x86) | r.randrange(2)
                sel = self.code[level, 1]
                if n != LAST and r.random() < 0.05:
                    sel = self.selector(sel)
                    access ^= r.choice([0, 0x80, 8])
                self.idt[n] = gate(self.c0 if n == LAST else sel, STUBS + 48 * n, access)
        write(IDT, b"".join(self.idt))
        # Task state segment
        for n in range(3):
            sel = self.data[n, 1] if r.random() < 0.85 else self.data[n, 0]
            sel = self.selector(sel) if r.random() < 0.15 else sel
            esp = self.stack(n)
            write(TSS_ + (4 + 8 * n if self.wide_tss else 2 + 4 * n), struct.pack("<II" if self.wide_tss else "<HH", esp & (0xFFFFFFFF if self.wide_tss else 0xFFFF), sel))
        if self.wide_tss:
            write(TSS_ + 0x66, struct.pack("<H", r.choice([0x68, 0x68, 0x70, 0xE0, 0xD7])))
            write(TSS_ + 0x68, bytes(r.choice([0, 0, 0, 0xFF, 1 << r.randrange(8), r.randrange(256)]) for _ in range(0x98)))
        # Pages
        write(PDIR, struct.pack("<I", PTAB | r.choice([7, 7, 7, 7, 7, 7, 7, 5, 3])))
        for p in range(32):
            rights = 7
            if p in range(0x18, 0x1E):
                rights = r.choice([7, 7, 5, 3, 1, 0, 6])
            elif p < 8 and r.random() < 0.5:
                rights = 3
            write(PTAB + 4 * p, struct.pack("<I", p << 12 | rights))
        self.boot(len(gdt) - 1 if r.random() < 0.9 else r.randrange(len(gdt)) | 7)

    def boot(self, limit):
        r, m = self.r, self.m
        self.big, code = 0, self.out
        self.out = b = bytearray()
        level, big = self.first
        idtl = 8 * LAST + 7
        b += bytes.fromhex("fa 31c0 31d2 8ed8 b0ff e621 66 0f0116 %s 66 0f011e %s 0f20c0 6625ffffff9f 0c05 0f22c0 66ea %s %s" % (
            struct.pack("<H", BOOT + 0x3F0).hex(), struct.pack("<H", BOOT + 0x3F8).hex(), struct.pack("<I", BOOT + 0x100).hex(), struct.pack("<H", self.c0).hex()))
        m[BOOT:BOOT + len(b)] = b
        m[BOOT + 0x3F0:BOOT + 0x3F6] = struct.pack("<HI", limit, GDT)
        m[BOOT + 0x3F8:BOOT + 0x3FE] = struct.pack("<HI", idtl, IDT)
        self.big = 1
        b.clear()
        self.put("b8", self.imm(1, self.d0), "8ed8 8ec0 8ed0", "bc", self.imm(1, STACKS + 0xF00))
        self.put("b8", self.imm(1, self.lt), "0f00d0", "b8", self.imm(1, self.tr), "0f00d8")
        if self.paging:
            self.put("b8", self.imm(1, PDIR), "0f22d8", "0f20c0", "0d", self.imm(1, 0x80000000 | r.randrange(2) << 16), "0f22c0", "eb00")
        for op in ("8ed8", "8ec0", "8ee0", "8ee8"):
            self.put("b8", self.imm(1, r.choice([0, self.data[3, 1], self.data[level, 1]])), op)
        if level:
            self.push(1, self.data[level, 1])
            self.push(1, self.stack(level))
        self.push(1, r.getrandbits(32) & 0x240AD5 | self.iopl << 12 | 2)
        self.push(1, self.code[level, int(big)] & ~3 | level)
        self.push(1, CODE)
        for i in range(8):
            if i != 4:
                self.mov(i, r.getrandbits(32))
        self.put("cf")
        m[BOOT + 0x100:BOOT + 0x100 + len(b)] = b
        self.out = code


BIOS = bytearray(65536)
BIOS[0xFFF0:0xFFF5] = b"\xea" + struct.pack("<HH", BOOT, 0)


def qemu(work, i, image):
    """The memory at the end, and whether it ended in shutdown; None: it did not end."""
    path = os.path.join(work, "ram%d" % i)
    with open(path, "wb") as f:
        f.write(image)
        f.truncate(1 << 20)
    try:
        run = subprocess.run(["qemu-system-i386", "-M", "isapc,memory-backend=m", "-cpu", "pentium", "-accel", "tcg", "-m", "1M", "-object",
                              "memory-backend-file,id=m,size=1M,share=on,mem-path=" + path, "-bios", os.path.join(work, "bios"), "-nodefaults",
                              "-display", "none", "-no-reboot", "-device", "isa-debug-exit,iobase=0xf4,iosize=1"], capture_output=True, timeout=5)
        code = run.returncode if run.returncode >= 0 else None      # an assertion of QEMU's own failed
        assert code is None or not run.stderr, run.stderr
    except subprocess.TimeoutExpired:
        code = None
    with open(path, "rb") as f:
        memory = f.read(SIZE)
    os.remove(path)
    return memory, code


def text(image, ideal, seed):
    from test_core import PINS, SMM, poke
    events = seed % 5 == 1                      # SMI#, FLUSH# and STPCLK#, which the program cannot see
    head = "P%x %x 8000 4000 0 0 0\nR0 0 0 0 0 0 0 0 0\nS0 0 0 0 0 0 0 0 0 0 0 0\nX2 0 3FF\n%s" % (0xB000000 | ideal | (PINS if events else 0), seed, SMM if events else "")
    return head + poke([(0, image)]) + "E\n"


def run_k6(texts):
    """RETF n and wild code reach addresses outside of the image; QEMU reads zeros there."""
    from test_core import simulate, SPACE
    return simulate(texts, bytes(SPACE))[0]


def linear(lines):
    """EIP in V86 mode as a linear address"""
    base, out = 0, []
    for w in lines:
        if w[0] == "k":
            base = int(w[3], 16) << 4 if int(w[1], 16) & 0x20000 else 0
        if base and w[0] in "xf":
            w = [w[0], "%x" % (int(w[1], 16) + base)] + w[2:]
        elif base and w[0] == "c":
            w = w[:2] + ["%x" % (int(w[2], 16) + base)] + w[3:]
        out.append(w)
    return out


def blind(image, lines):
    """Did the K6 find something that QEMU does not look at?"""
    after, sp, before, this = False, None, None, None
    paging = any(w[0] == "." and int(w[4], 16) >> 31 for w in lines)   # the last handler has CR0 in EAX
    for w in lines:
        before, this = this, w[0]
        if w[0] == "c":
            sp = int(w[8], 16)
        if w[0] in "xf" and after and int(w[-1], 16) < 8 and int(w[-1], 16) & 4:
            return True                         # the stack of an exception, see below
        after = w[0] in "xf" or w[0] != "c" and after
        if w[0] != "x":
            continue
        pc, code = int(w[1], 16), int(w[3], 16)
        op = image[pc:pc + 16].lstrip(b"\x26\x36\x66\x67\xf2\xf3")[:3]
        if code == 0x20 and int(w[2], 16) == 6 and op[0] == 0x0F and (0x60 <= op[1] < 0x80 or op[1] >= 0xD0):
            return True                         # MMX, the same way
        if code == 8 and image[pc:pc + 16].lstrip(b"\x66\x67")[:1] in (b"\x9A", b"\xFF") and sp is not None and paging and \
                any(image[PTAB + (a >> 12) * 4] & 7 != 7 for a in (sp - 1 & 0xFFFFF, sp - 8 & 0xFFFFF)):
            return True                         # a far CALL beyond the limit of its target: QEMU has its page fault first
        if code == 8 and op[0] not in (0x9A, 0xEA, 0xFF):
            return True                         # a limit, except that of the target of a far jump or call
        if code == 0x10:
            return True                         # a limit of the stack segment, also of an inner stack
        if code == 8 and before in ("x", "f"):
            return True                         # the start of the handler of the fault before
        if code == 8 and op[0] != 0xFF and struct.pack("<H", int(w[2], 16) & 0xFFFF) != op[1:3]:
            return True                         # the address came from a gate
        if code < 8 and len(op) > 1 and op[0] in (0xC0, 0xC1, 0xD0, 0xD1, 0xD2, 0xD3) and op[1] < 0xC0 and op[1] >> 3 & 7 in (2, 3):
            return True                         # RCL and RCR with a page fault: QEMU 8.2.2 has changed CF
        if code in (3, 7) and op and op[0] in (0x01, 0x0F, 0x87) and int(w[2], 16) & 0xFFF > 0xFFC:
            return True                         # both pages may have faults; QEMU reads the second before it writes the first
        if code == 0x20 and int(w[2], 16) & 0x1F == 11 and (op[0] == 0xEA or op[0] == 0xFF and op[1] >> 3 & 7 == 5):
            return True                         # code behind a call gate is not present: QEMU has exception 13 for JMP
        if code < 8 and code & 4 and op[0] in (0x9A, 0xFF, 0xCC, 0xCD, 0xCA, 0xCB, 0xCF) and (op[0] != 0xFF or op[1] >> 3 & 7 in (3, 5)):
            return True                         # the stack of a far CALL, INT or return: QEMU uses it with the rights of level 0
    return False


def odd_code(image, lines):
    """What only random bytes contain, and where QEMU 8.2.2 is not like a processor"""
    # A task state segment with a limit of 2 GB or more: QEMU holds it in a signed int and finds it too short, exception 10
    if any(image[a + 5] & 0x95 == 0x81 and image[a + 6] & 0x88 == 0x88 for a in range(GDT + 8, IDT, 8)):
        return True
    for w in lines:
        if w[0] == "c":                         # F6 /1 and F7 /1 are TEST, too; QEMU has exception 6
            op = image[int(w[2], 16):][:15].lstrip(b"\x26\x2E\x36\x3E\x64\x65\x66\x67\xF2\xF3")[:2]
            if len(op) == 2 and op[0] in (0xF6, 0xF7) and op[1] >> 3 & 7 == 1:
                return True
        elif w[0] == "x" and w[3] == "20" and w[2] == "6":      # LOCK where it is not allowed; QEMU ignores it
            if image[int(w[1], 16):][:15].lstrip(b"\x26\x2E\x36\x3E\x64\x65\x66\x67\xF2\xF3")[:1] == b"\xF0":
                return True
    return False


def wild(image, lines):
    """Zeros executed as ADD [EAX], AL, with an address where the machine of QEMU has no memory: a second one reads what the first one wrote.
    C6, C7 and 8F with a second byte that is not defined: QEMU does not look at its middle field"""
    old = None
    for w in lines:
        if w[0] == "x" and w[3] == "20" and w[2] == "6":
            op = image[int(w[1], 16):][:6].lstrip(b"\x26\x2E\x36\x3E\x64\x65\x66\x67")
            if op[:1] in (b"\xC6", b"\xC7", b"\x8F") and op[1] & 0x38:
                return True
        if w[0] == "c":
            pc = int(w[2], 16)
            if old is not None and pc >= CODE and image[pc:pc + 2] == b"\0\0" and old >= 1 << 20:
                return True
            old = int(w[4], 16)
    return False


def odd_port(lines):
    """A word or a dword from a port that is not a multiple of its size: QEMU 8.2.2 reads 0 there, the board all ones"""
    for w in lines:
        if w[0] == "i" and int(w[2], 16):
            be = int(w[2], 16)
            if ((be & -be).bit_length() - 1) % bin(be).count("1"):
                return True
    return False


def compare(image, lines, memory, code, conforming, extends=()):
    """None: equal"""
    cs = 8
    for w in lines:
        if w[0] == "k":
            cs = int(w[3], 16)
        for a, b, big in extends:               # a 16-bit task before its registers are made equal, or code of the wrong size there
            if w[0] in ("x", "f") and a <= int(w[1], 16) < b or w[0] == "c" and a <= int(w[2], 16) < b and \
                    image[(LDT if cs & 4 else GDT) + (cs & ~7) + 6] >> 6 & 1 != big:
                return "left"
    mine = bytearray(image)
    for w in lines:
        if w[0] == "m" and int(w[1], 16) < SIZE:
            mine[int(w[1], 16):int(w[1], 16) + 32] = bytes.fromhex(w[2])
    end = next((w[0] for w in lines if w[0] in ("v", "d", "hang", "limit", "error:")), "nothing")
    if code is None or blind(image, lines) or (end == "limit" and code == 0 and sum(w[0] in "xf" for w in lines) > 20):
        return "left"
    for a, n in (IDT, 8 * LAST + 8), (STUBS, 48 * LAST + 48):
        if image[a:a + n] != memory[a:a + n] or image[a:a + n] != mine[a:a + n]:
            return "left"                       # exceptions in the handler, until the stack came here
    if end != ("d" if code == 0 else "v"):
        return "ends with %s, QEMU with %s" % (end, "shutdown" if code == 0 else "exit %d" % (code >> 1))
    theirs = bytearray(memory)
    for a in (mine, theirs):
        a[BUFFER - 32:BUFFER + 32] = bytes(64)
        for p in range(PTAB, PTAB + 128, 4):        # accessed, dirty: fetching ahead may set A
            a[p] &= 0x9F
        a[PDIR] &= 0xDF
    at = [a for a in range(SIZE) if mine[a] != theirs[a]] if mine != theirs else []
    faults = sum(w[0] in "xf" for w in lines)
    allowed = faults                                # RF; EXT if an exception came while another one was delivered
    # What a faulting instruction leaves below the stack pointer: only one of the two wrote there
    sp = None
    for w in lines:
        if w[0] == "c":
            sp = int(w[8], 16)
        elif w[0] in "xf" and sp is not None:
            at = [a for a in at if not (sp - 0x90 <= a < sp and image[a] in (mine[a], theirs[a]))]
            if w[0] == "x" and w[3] == "8" and image[int(w[1], 16)] in (0x66, 0x9A, 0xFF):
                # A far CALL beyond the limit of its target: QEMU has already stored the return address
                at = [a for a in at if not sp - 8 <= a < sp]
    # Where the error codes of far transfers beyond the limit of their target lie: QEMU has the selector, not 0
    beyond, last = [], False
    for w in lines:
        if w[0] == "c":
            if last:
                beyond.append(int(w[8], 16) & 0xFFFF)
            last = False
        last = last or w[0] == "x" and w[3] == "8"
    # A return to an outer level clears null selectors, as Intel's 486 manual has it; QEMU keeps them in FS and GS for the sake of its 64-bit mode
    bottom = next((int(w[8], 16) for w in lines if w[0] == "."), 0) & 0xFFFF
    nulls = [{int(w[n], 16) for w in lines if w[0] == "k"} & {1, 2, 3} for n in (7, 6)]
    at = [a for a in at if not (a & 0xFFFF in (bottom + 0x14, bottom + 0x18) and mine[a] == 0 and theirs[a] in nulls[a & 0xFFFF == bottom + 0x18])]
    rmw = any(w[0] == "x" and int(w[3], 16) < 8 and int(w[3], 16) & 2 for w in lines)
    for a in list(at):
        if a not in at:
            continue
        if a & 0xFFFF in beyond and mine[a] in (0, 1):
            at = [b for b in at if b not in (a, a + 1)]
            continue
        if mine[a] & ~3 | mine[a + 1] << 8 in conforming and mine[a] ^ theirs[a] < 4 and mine[a] & 3 > theirs[a] & 3:
            at.remove(a)                        # QEMU takes RPL of CS from DPL behind a call gate
            continue
        if rmw and mine[a] == theirs[a] | 2:
            at.remove(a)
            rmw = False
            continue
        if mine[a] == theirs[a] | 1:
            if (GDT <= a < IDT or LDT <= a < LDT + 128) and a % 8 == 5:
                if mine[a] & 0x10:
                    at.remove(a)
            elif mine[a] & 0x90 == 0x90 and not mine[a - 1]:
                at.remove(a)                    # the same bit, from LAR
            elif allowed and (mine[a - 2] & 0x2A == 2 or mine[a + 1:a + 4] == b"\0" * 3 or mine[a + 1] < 4):
                at.remove(a)                    # in the upper half of flags, or of an error code
                allowed -= 1
    # QEMU clears RF only at the end of some of its blocks of code
    if any(w[0] == "k" and int(w[1], 16) & 0x10000 for w in lines):
        at = [a for a in at if not (theirs[a] == mine[a] | 1 and mine[a] & 0xD8 == 0 and mine[a - 2] & 0x2A == 2 and not mine[a + 1])]
    if os.environ.get('SHOW'): print([hex(a) for a in range(SIZE) if mine[a]!=theirs[a]], faults, allowed)
    # OF after DAA and DAS is undefined; programs come to them only in the middle of another instruction
    if at and any(w[0] == "c" and int(w[2], 16) < len(image) and image[int(w[2], 16)] in (0x27, 0x2F) for w in lines):
        at = [a for a in at if mine[a] ^ theirs[a] != 8]
    # and so are OF, SF, ZF and PF after AAA and AAS
    if at and any(w[0] == "c" and int(w[2], 16) < len(image) and image[int(w[2], 16)] in (0x37, 0x3F) for w in lines):
        at = [a for a in at if mine[a] ^ theirs[a] != 8 and (mine[a] ^ theirs[a]) & ~0xC4]
    if at and (wild(image, lines) or odd_port(lines)):
        return "left"
    if at:
        return "memory: " + ", ".join("%x: %02x %02x" % (a, mine[a], theirs[a]) for a in at[:24]) + (" ..." if len(at) > 24 else "")
    return None


def main(program=Program, name="levels"):
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    if not shutil.which("qemu-system-i386"):
        print("test_levels.py needs qemu-system-i386 (Debian, Ubuntu: qemu-system-x86)")
        return 1
    programs = [program(seed * 1000003 + i) for i in range(count)]
    with tempfile.TemporaryDirectory() as work, ThreadPoolExecutor(4) as pool:
        with open(os.path.join(work, "bios"), "wb") as f:
            f.write(BIOS)
        want = list(pool.map(lambda i: qemu(work, i, programs[i].m), range(count)))
        texts = [text(p.m, 0x40 if i % 3 == 0 else 0, i) for i, p in enumerate(programs)]
        got = [None] * count
        for i, part in enumerate(pool.map(lambda i: run_k6(texts[i::4]), range(min(4, count)))):
            got[i::4] = [linear(x) for x in part]
    wrong = left = down = 0
    vectors = {}
    for i, p in enumerate(programs):
        message = compare(p.m, got[i], *want[i], p.all_conforming(), p.extends)
        if message and (p.blind(got[i]) or odd_code(p.m, got[i])):     # asked only if the results differ
            message = "left"
        down += want[i][1] == 0
        if want[i][1]:
            vectors[want[i][1] >> 1] = vectors.get(want[i][1] >> 1, 0) + 1
        if message == "left":
            left += 1
        elif message:
            wrong += 1
            if wrong <= 20:
                print("%s %d: %s" % (name, i, message[:400]))
    print("%s: %d programs, %d shut down, %d left, %d wrong" % (name, count, down, left, wrong))
    print("FAIL" if wrong else "PASS")
    return int(bool(wrong))


if __name__ == "__main__":
    sys.exit(main())
