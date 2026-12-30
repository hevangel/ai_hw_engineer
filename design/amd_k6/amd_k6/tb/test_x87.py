#!/usr/bin/env python3
"""x87 and MMX programs on the whole core, compared with the processor of this machine.

usage: test_x87.py SIMULATOR SEED COUNT [--mmx] [--now TRACER] [--ops N] [-v]

With --mmx a large part of each program are MMX instructions and EMMS, between the x87 instructions that
share their registers. With --now (K6-2) there are 3DNow! instructions, FEMMS and PREFETCH, too; on the host TRACER
(../../amd_k6_2/tb/host3d.cpp) does what they do.

The same machine code runs as a 32-bit Linux program and on the K6 in protected mode with paging. It
logs status words, stores, environments and complete states. Integer instructions, loops and branches
over other x87 instructions lie in between. Exceptions are masked or not; if one is reported, a
handler (exception 16; on the host the signal SIGFPE) logs where and the status word, clears it, and the
instruction runs again.

Things happen on the K6 alone that the program must not notice: pages of its data are missing, INTR
switches to another x87 context and back and takes pages away, CR0.TS is set, SMI# does the same in SMM.
Predicted branches and the waits of the bus are random too.

The host does not keep the instruction and data pointers like a K6, so that this file computes what
they must be. A transcendental result may be one unit off, and is stored at once, with PE and C1 cleared.
"""
import os
import random
import struct
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_core import SMM, poke, simulate                   # noqa: E402

CODE, STUB, DATA, LOG, TRAPS, SPACE = 0x10000, 0x50000, 0x60000, 0x80000, 0xF0000, 0x100000
REAL, GO_ON, IDEAL, INTR, PINS, SNOOPS = 0x1000000, 0x2000000, 0x40, 0x40000000, 0x10000000, 0x80
CWORD = DATA + 0x10
le = lambda v, n: (v & (1 << 8 * n) - 1).to_bytes(n, "little")
NAMES = "eax ecx edx ebx esp ebp esi edi".split()

COMMON = """
.set TRAP, 0x%x                                     # pointer to the next entry of the log of exceptions
.set LOG, 0x%x
.set SPACE, 0x%x
.set CODE, 0x%x
""" % (DATA, LOG, SPACE, CODE)
# At STUB: start, at STUB + 16: end
HOST = COMMON + """
.code32
    jmp start
.org 16
    movl $4, %eax
    movl $1, %ebx
    movl $LOG, %ecx
    movl $SPACE - LOG, %edx
    int $0x80
    movl $1, %eax
    xorl %ebx, %ebx
    int $0x80
start:
    movl $174, %eax                                 # rt_sigaction: SA_SIGINFO, SA_RESTORER, SA_NODEFER
    movl $8, %ebx
    movl $action, %ecx
    xorl %edx, %edx
    movl $8, %esi
    int $0x80
    movl $CODE, %eax
    jmp *%eax
handler:                                            # signal, information, context
    movl 12(%esp), %eax
    movl 20+76(%eax), %ecx                          # x87 state
    movl TRAP, %edx
    movl 20+56(%eax), %eax
    movl %eax, (%edx)
    movzwl 4(%ecx), %eax
    movl %eax, 4(%edx)
    addl $8, TRAP
    andl $~0x80FF, 4(%ecx)
    ret
restore:
    movl $173, %eax
    int $0x80
.balign 4
action: .long handler, 0x44000004, restore, 0, 0
"""
# The part of the K6 at 0:8000h: start in real mode, tables, handlers. 4000h: page directory, 5000h: table
BOARD = COMMON + """
.set BASE, 0x8000
.macro gate at, label
    movl $\\label - start + BASE, %eax
    movw %ax, 0x3000 + 8 * \\at
    movw $8, 0x3002 + 8 * \\at
    movl $0x8E00, 0x3004 + 8 * \\at
.endm
.code16
start:
    cli
    lgdtl %cs:gdtr
    movl $0x4000, %eax
    movl %eax, %cr3
    movl %cr0, %eax
    orl $0x80000021, %eax                           # PG, NE, PE
    movl %eax, %cr0
    ljmpl $8, $flat - start + BASE
.code32
flat:
    movl $0x10, %eax
    movl %eax, %ds
    movl %eax, %es
    movl %eax, %ss
    movl $0x7F00, %esp
    gate 7, no_unit
    gate 14, no_page
    gate 16, error
    gate 0x40, switch
    lidt idtr
    fninit
    sti
    movl $CODE, %eax
    jmp *%eax
error:
    pushl %eax
    pushl %edx
    movl 8(%esp), %eax
    movl TRAP, %edx
    movl %eax, (%edx)
    movl $0, 4(%edx)
    fnstsw 4(%edx)
    addl $8, TRAP
    fnclex
    popl %edx
    popl %eax
    iretl
no_page:
    pushl %eax
    movl %cr2, %eax
    shrl $12, %eax
    btsl $0, 0x5000(,%eax,4)
    jc bad
    popl %eax
    addl $4, %esp
    iretl
no_unit:
    clts
    incl 0x7008
    iretl
switch:                                             # to another x87 program and back
    pushal
    movl 0x7000, %ebx                               # random numbers
    imull $1103515245, %ebx, %ebx
    addl $12345, %ebx
    movl %ebx, 0x7000
    incl 0x7004
    testl $0x10000, %ebx
    jz 1f
    fnsave 0x7100
    fldpi
    btl $20, %ebx
    jc 3f
    movl $0x360, 0x7010                             # IE to ZE unmasked
    movl $0, 0x7014
    fldcw 0x7010
    fdivs 0x7014                                    # an exception that nobody meets
3:  fnstenv 0x7180
    btl $21, %ebx
    jc 2f
    fnclex
    fldenv 0x7180
2:  fnclex
    frstor 0x7100
1:  btl $18, %ebx
    jnc 1f
    movl %cr0, %eax                                 # the next x87 instruction gets exception 7
    orl $8, %eax
    movl %eax, %cr0
1:  movl %ebx, %ecx
    shrl $22, %ecx                                  # a page of the data or of the log goes away
    andl $0x7F, %ecx
    addl $0x60, %ecx
    btrl $0, 0x5000(,%ecx,4)
    shll $12, %ecx
    invlpg (%ecx)
    popal
    iretl
bad:
    movl $0xBAD, 0x700C
    hlt
.balign 8
gdt: .quad 0, 0x00CF9B000000FFFF, 0x00CF93000000FFFF
gdtr: .word 23
    .long gdt - start + BASE
.set idtr, idt - start + BASE
idt: .word 0x3FF
    .long 0x3000
"""
SMM_CODE = """
.code16
    fnsave %cs:0x9000
    fldpi
    fld1
    fdivp
    frstor %cs:0x9000
    rsm
"""


def assemble(work, name, text, org):
    path = os.path.join(work, name)
    with open(path + ".s", "w") as f:
        f.write(".text\n" + text)
    for command in (["as", "--32", path + ".s", "-o", path + ".o"], ["ld", "-m", "elf_i386", "-Ttext=0x%x" % org, "-e", "0", path + ".o", "-o", path + ".elf"],
                    ["objcopy", "-O", "binary", "-j", ".text", path + ".elf", path + ".bin"]):
        run = subprocess.run(command, capture_output=True, text=True)
        assert run.returncode == 0, run.stderr
    with open(path + ".bin", "rb") as f:
        return f.read()


def f80(rng):
    k, s = rng.randrange(24), rng.getrandbits(1) << 15
    m = rng.choice([1 << 63, rng.getrandbits(63) | 1 << 63, (rng.getrandbits(24) | 1 << 23) << 40, (rng.getrandbits(53) | 1 << 52) << 11,
                    (1 << 64) - 1, (rng.getrandbits(8) | 128) << 56])
    if k == 0: return s, 0
    if k == 1: return s | 0x7FFF, 1 << 63
    if k == 2: return s | 0x7FFF, 3 << 62 | rng.getrandbits(40)
    if k == 3: return s | 0x7FFF, 2 << 62 | rng.getrandbits(40) | 1
    if k == 4: return s, rng.getrandbits(63)                    # denormal
    if k == 5: return s | rng.choice([1, 2, 0x7FFE, 0x7FFD, 0x3C01, 0x3F81, 0x43FE, 0x407E, 0x3C00, 0x3F80, 0x3BCD, 0x3F69]), m
    if k == 6 and rng.random() < .3: return s | rng.randrange(1, 0x7FFF), rng.getrandbits(63)   # unnormal
    if k < 16: return s | 0x3FFF + rng.randrange(-4, 5), m
    if k < 21: return s | 0x3FFF + rng.randrange(-70, 71), m
    return s | rng.randrange(1, 0x7FFF), m


def small(rng, e, m):
    """A number with e bits of exponent and m of fraction"""
    k, s = rng.randrange(14), rng.getrandbits(1) << e + m
    top, mid = (1 << e) - 1, (1 << e - 1) - 1
    if k == 0: return s
    if k == 1: return s | top << m
    if k == 2: return s | top << m | rng.getrandbits(m) | 1
    if k == 3: return s | rng.getrandbits(m)
    if k < 11: return s | (mid + rng.randrange(-5, 6)) << m | rng.choice([0, rng.getrandbits(m), rng.getrandbits(8) << m - 8])
    return s | rng.getrandbits(e + m)


def integer(rng, n):
    return rng.choice([0, 1, -1, 1 << n - 1, (1 << n - 1) - 1, rng.getrandbits(n), rng.getrandbits(8), rng.getrandbits(n // 2)])


def bcd(rng):
    v = 0
    for i in range(18):
        v |= rng.randrange(10) << 4 * i if rng.random() < .8 else 0
    return v | rng.getrandbits(1) << 79


class Program:
    """code, data; recs: what each part of the log is"""
    def __init__(self, seed, ops, mmx=False, now=False):
        self.mmx, self.now = mmx or now, now
        rng = self.rng = random.Random(seed)
        self.code, self.recs, self.log, self.quiet = bytearray(), [], LOG + rng.randrange(8), 0
        self.data = bytearray(rng.randbytes(0x10100))
        self.data[0:4] = le(TRAPS, 4)
        self.pool, at = {}, 0x100
        kinds = (("t", 40, lambda: struct.pack("<QH", *reversed(f80(rng)))), ("d", 40, lambda: le(small(rng, 11, 52), 8)), ("s", 40, lambda: le(small(rng, 8, 23), 4)),
                 ("q", 20, lambda: le(integer(rng, 64), 8)), ("l", 20, lambda: le(integer(rng, 32), 4)), ("w", 20, lambda: le(integer(rng, 16), 2)),
                 ("b", 15, lambda: le(bcd(rng), 10)),
                 # Operands for which F2XM1 and FYL2XP1 are defined
                 ("r", 15, lambda: struct.pack("<QH", rng.getrandbits(63) | 1 << 63, rng.getrandbits(1) << 15 | 0x3FFF - rng.randrange(3, 70))))
        if self.now:                                            # pairs of single-precision numbers, no infinities
            def single():
                e = rng.choice([127 + rng.randrange(-4, 5), 127 + rng.randrange(-30, 31), rng.randrange(255), 0, 1, 254])
                return le(rng.getrandbits(1) << 31 | e << 23 | rng.choice([rng.getrandbits(23), 0, 0x7FFFFF, 1]), 4)
            kinds += (("p", 40, lambda: single() + single()),)
        for kind, n, make in kinds:
            for _ in range(n):
                v = make()
                at += rng.choice([0, 0, 1, 4, rng.randrange(200)])
                if at < 0xD000 and not rng.randrange(40):
                    at = (at | 0xFFF) + 1 - rng.randrange(1, len(v) + 1)        # across two pages
                self.data[at:at + len(v)] = v
                self.pool.setdefault(kind, []).append(DATA + at)
                at += len(v)
        assert at < 0x10000
        self.ptr = [0, 0, 0]                                    # instruction, opcode, data
        self.masked = True
        self.emit(b"\xdb\xe3")
        for i in range(8):
            if i != 4:
                self.emit(bytes([0xB8 + i]) + le(rng.getrandbits(32), 4))
        for i in range(ops):
            self.piece(i)
        self.emit(b"\xdb\xe2")
        self.masked = True
        self.save()
        self.emit(b"\x60\x89\xe0")                              # PUSHA
        for i in range(8):
            if i != 4 and i != 3:                               # EAX is a stack address now, its value was pushed
                self.emit(b"\x8b\x50" + bytes([28 - 4 * i]) + b"\x89\x15" + le(self.log, 4))
                self.note(NAMES[i], 4, "reg")
        self.emit(b"\x61\xb8" + le(STUB + 16, 4) + b"\xff\xe0")
        assert len(self.code) < STUB - CODE and self.log < TRAPS, (len(self.code), self.log)

    def emit(self, b): self.code += b

    def note(self, text, n, kind, extra=None):
        self.recs.append((self.log, n, kind, text, CODE + len(self.code), extra))
        self.log += n + self.rng.choice([0, 0, 0, 1, 2, 3, 40])

    # ---- Pieces ----
    def piece(self, i):
        rng = self.rng
        k = rng.random()
        if i % 12 == 0:
            self.control_word()
        if self.mmx and rng.random() < .6:
            self.multimedia()
        elif k < .05 and self.masked:
            self.function()
        elif k < .11:
            self.loop()
        elif k < .22:
            self.skip()
        elif k < .45:
            self.integer()
        else:
            self.op()
        if k < .78 and rng.random() < .4:
            self.status()
        if rng.random() < .12:
            self.save()

    def control_word(self):
        rng = self.rng
        self.masked = rng.random() < .55
        v = (0x3F if self.masked else rng.choice([rng.getrandbits(6), 0x3F & ~(1 << rng.randrange(6))])) | \
            rng.choice([0, 2, 3, 3, 3]) << 8 | rng.randrange(4) << 10
        if self.masked:
            self.emit(b"\xdb\xe2")
        self.emit(b"\x66\xc7\x05" + le(CWORD, 4) + le(v, 2) + b"\xd9\x2d" + le(CWORD, 4))

    def status(self):
        k = self.rng.randrange(4)
        if k == 0:
            self.emit(b"\xdf\xe0\x66\xa3" + le(self.log, 4))      # FNSTSW AX
        else:
            self.emit(b"\x9b" * (k == 1) + b"\xdd\x3d" + le(self.log, 4))
        self.note("status", 2, "sw")

    def save(self):
        """FNSAVE and FRSTOR or FNSTENV and maybe FLDENV, with 32 or 16 bits"""
        rng, wide = self.rng, self.rng.random() < .8
        p, a = b"" if wide else b"\x66", le(self.log, 4)
        full = rng.random() < .7
        n = (28 if wide else 14) + 80 * full
        self.emit(b"\x9b" * (rng.random() < .3) + p + (b"\xdd\x35" if full else b"\xd9\x35") + a)
        back = full or rng.random() < .5
        # The pointers are not in the log when they are written, so that they are known only here
        self.note("fnsave" if full else "fnstenv", n, "state", (wide, list(self.ptr)))
        if back:
            self.emit(p + (b"\xdd\x25" if full else b"\xd9\x25") + a)
            if not wide:
                self.ptr = [self.ptr[0] & 0xFFFF, 0, self.ptr[2] & 0xFFFF]
        else:
            self.masked = True

    def function(self):
        """A transcendental function; its results leave at once"""
        t = self.rng.choice([0xF0, 0xF1, 0xF2, 0xF3, 0xF9, 0xFB, 0xFE, 0xFF])
        self.emit(b"\xdb\xe2")
        if t in (0xF0, 0xF9):
            self.fp(b"\xdd\xd8")
            self.fpmem(0xDB, 5, self.rng.choice(self.pool["r"]))
            self.emit(b"\xdb\xe2")
        self.fp(bytes([0xD9, t]))
        self.emit(b"\xdd\x3d" + le(self.log, 4))
        self.note("d9%02x" % t, 2, "near sw")
        self.emit(b"\xdb\xe2")
        for _ in range(1 + (t in (0xF2, 0xFB))):
            self.fpmem(0xDB, 7, self.log)
            self.note("d9%02x" % t, 10, "near")
        self.emit(b"\xdb\xe2")
        if self.mmx:            # an MMX instruction would see what is left in the registers: put zeros there
            for b in (b"\xd9\xee", b"\xd9\xee", b"\xdd\xd8", b"\xdd\xd8"):
                self.fp(b)

    def integer(self):
        rng = self.rng
        for _ in range(rng.randrange(1, 5)):
            r, s = [rng.choice([0, 1, 2, 3, 5, 6, 7]) for _ in range(2)]
            k = rng.randrange(8)
            if k < 3:
                self.emit(bytes([rng.choice([0x01, 0x29, 0x31, 0x21, 0x09]), 0xC0 | s << 3 | r]))
            elif k < 5:
                self.emit(bytes([rng.choice([0x8B, 0x03, 0x33]), 5 | r << 3]) + le(DATA + 0x100 + rng.randrange(0xFE00), 4))
            elif k == 5:
                self.emit(bytes([0x89, 5 | r << 3]) + le(self.log, 4))
                self.note("integer", 4, "reg")
            elif k == 6:
                self.emit(bytes([0x50 | r, 0x58 | s]))
            else:
                self.emit(bytes([0x69, 0xC0 | r << 3 | s]) + le(rng.getrandbits(32), 4))

    def skip(self):
        """A branch whose direction is known here; what lies on the wrong way must not leave a trace"""
        rng = self.rng
        n = rng.randrange(0xFF00)
        bit = rng.randrange(8)
        self.emit(b"\xf6\x05" + le(DATA + 0x100 + n, 4) + bytes([1 << bit]))
        is_set = self.data[0x100 + n] >> bit & 1
        if rng.random() < .3:
            self.op()                                           # keeps the flags
        taken = rng.random() < .5
        ptr, masked, log, recs = list(self.ptr), self.masked, self.log, len(self.recs)
        at = len(self.code)
        self.emit(bytes([0, 0]))
        if taken:
            for _ in range(rng.randrange(1, 4)):
                self.op()
            self.ptr, self.masked, self.log = ptr, masked, log
            del self.recs[recs:]
        else:
            self.op()
        n = len(self.code) - at - 2
        assert n < 128
        self.code[at:at + 2] = bytes([0x74 | (is_set == taken), n])      # JZ, JNZ

    def loop(self):
        rng = self.rng
        self.emit(b"\xb9" + le(rng.randrange(2, 7), 4))
        at = len(self.code)
        for _ in range(rng.randrange(1, 6)):
            self.op()
        n = len(self.code) + 3 - at
        assert n < 128
        self.emit(b"\x49\x75" + bytes([256 - n]))

    # ---- MMX ----
    BINARY = (0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x6B, 0x74, 0x75, 0x76, 0xD1, 0xD2, 0xD3, 0xD5,
              0xD8, 0xD9, 0xDB, 0xDC, 0xDD, 0xDF, 0xE1, 0xE2, 0xE5, 0xE8, 0xE9, 0xEB, 0xEC, 0xED, 0xEF, 0xF1, 0xF2, 0xF3, 0xF5,
              0xF8, 0xF9, 0xFA, 0xFC, 0xFD, 0xFE)

    def address(self):
        """Of an operand in the data; often across 8 bytes, sometimes across a page"""
        rng = self.rng
        if rng.random() < .5:
            return rng.choice(self.pool[rng.choice("tdq")])
        if rng.random() < .1:
            return DATA + 0x1000 * rng.randrange(1, 13) - rng.randrange(1, 8)
        return DATA + 0x100 + rng.randrange(0xFE00)

    def mm(self, op, reg, a):
        """0F op with a memory operand, in one of three ways of addressing"""
        rng = self.rng
        k = rng.randrange(4)
        prefix = b"\x3e" * (rng.random() < .1)
        if k == 0:
            r, d = rng.choice([2, 3, 5, 6, 7]), rng.randrange(-128, 128)
            self.emit(bytes([0xB8 | r]) + le(a - d, 4))
            m = bytes([0x40 | reg << 3 | r]) + le(d, 1)
        elif k == 1:
            x, s = rng.randrange(1 << 16), rng.randrange(4)
            self.emit(b"\xbe" + le(x, 4) + b"\xbf" + le(a - (x << s), 4))
            m = bytes([0x04 | reg << 3, s << 6 | 6 << 3 | 7])
        else:
            m = bytes([0x05 | reg << 3]) + le(a, 4)
        self.emit(prefix + bytes([0x0F, op]) + m)

    def multimedia(self):
        rng = self.rng
        # A few registers, so that results are used at once
        few = [rng.randrange(8) for _ in range(3)]
        reg = lambda: rng.choice(few) if rng.random() < .7 else rng.randrange(8)
        gpr = lambda: rng.choice([0, 1, 2, 3, 5, 6, 7])
        for _ in range(rng.randrange(1, 9)):
            k = rng.random()
            if self.now and rng.random() < .35:
                self.floats()
                continue
            if k < .34:
                self.emit(bytes([0x0F, rng.choice(self.BINARY), 0xC0 | reg() << 3 | reg()]))
            elif k < .46:
                op = rng.choice(self.BINARY + (0xD5, 0xE5, 0xF5))
                self.mm(op, reg(), self.address())
            elif k < .53:                                       # by an immediate count
                op, ext = rng.choice([(0x71, 2), (0x71, 4), (0x71, 6), (0x72, 2), (0x72, 4), (0x72, 6), (0x73, 2), (0x73, 6)])
                self.emit(bytes([0x0F, op, 0xC0 | ext << 3 | reg(), rng.choice([rng.randrange(70), rng.randrange(256)])]))
            elif k < .60:                                       # MOVQ, MOVD from memory
                self.mm(rng.choice([0x6F, 0x6F, 0x6E]), reg(), self.address())
            elif k < .64:
                self.emit(bytes([0x0F, rng.choice([0x6F, 0x7F]), 0xC0 | reg() << 3 | reg()]))
            elif k < .73:                                       # MOVQ to the log
                self.mm(0x7F, few[0], self.log)
                self.note("movq", 8, "mem")
            elif k < .76:
                self.mm(0x7E, reg(), self.log)
                self.note("movd", 4, "mem")
            elif k < .80:                                       # MOVD to an integer register
                r = gpr()
                self.emit(bytes([0x0F, 0x7E, 0xC0 | reg() << 3 | r]) + b"\x89" + bytes([5 | r << 3]) + le(self.log, 4))
                self.note("movd register", 4, "reg")
            elif k < .85:                                       # MOVD from an integer register, just written
                r = gpr()
                if rng.random() < .5:
                    self.emit(bytes([0x03, 5 | r << 3]) + le(self.address(), 4))
                self.emit(bytes([0x0F, 0x6E, 0xC0 | reg() << 3 | r]))
            elif k < .91:                                       # store and load again
                i = reg()                                       # in the log: skip() counts on the data
                self.mm(0x7F, i, self.log)
                self.mm(rng.choice([0x6F, 0x6E, 0xFC, 0xD5]), reg(), self.log + rng.choice([0, 0, 0, 1, 4]))
                self.note("movq stored and loaded", 8, "mem")
            elif k < .94:
                self.empty()
            elif k < .97:
                self.integer()
            else:
                self.op()                                       # x87 between them
        if rng.random() < .4:
            self.mm(0x7F, reg(), self.log)
            self.note("movq", 8, "mem")
        if rng.random() < .25:
            self.empty()

    def empty(self):
        self.emit(b"\x0f\x0e" if self.now and self.rng.random() < .5 else b"\x0f\x77")

    def floats(self):
        """3DNow! instructions on numbers that they support: loaded from memory, or their own results"""
        rng = self.rng
        good = []

        def load(r):
            self.mm(0x6F, r, rng.choice(self.pool["p"]))
            if r not in good:
                good.append(r)

        def now(code, d, s=None):                               # s: a register; None: memory
            self.emit(b"\x0f\x0f" + (bytes([0xC0 | d << 3 | s]) if s is not None else bytes([5 | d << 3]) + le(rng.choice(self.pool["p"]), 4)) + bytes([code]))

        for r in rng.sample(range(8), rng.randrange(1, 4)):
            load(r)
        for _ in range(rng.randrange(1, 9)):
            k, d, s = rng.random(), rng.choice(good), rng.choice(good + [None])
            if k < .5:
                now(rng.choice([0x9E, 0x9A, 0xAA, 0xAE, 0xB4, 0x94, 0xA4]), d, s)
            elif k < .6:                                        # the result is not a number
                now(rng.choice([0x90, 0xA0, 0xB0, 0x1D]), d, s)
                self.mm(0x7F, d, self.log)
                self.note("3DNow! compare", 8, "mem")
                load(d)
            elif k < .7:
                r = rng.randrange(8)
                now(rng.choice([0xBF, 0xB7]), r, rng.choice([None, rng.randrange(8)]))
                if r in good:
                    load(r)
            elif k < .78:
                now(0x0D, d, rng.randrange(8))
            elif k < .9:                                        # the sequences of the manual
                a, r, t = rng.sample(range(8), 3)
                load(a)
                root = rng.random() < .5
                now(0x97 if root else 0x96, r, a)
                if root:
                    self.emit(bytes([0x0F, 0x6F, 0xC0 | t << 3 | r]))
                    now(0xB4, r, r)
                    self.emit(bytes([0x0F, 0x6F, 0xC0 | r << 3 | r]) * (rng.random() < .2))
                    now(0xA7, r, a)
                    now(0xB6, r, t)
                else:
                    self.emit(bytes([0x0F, 0x62, 0xC0 | a << 3 | a, 0x0F, 0x6F, 0xC0 | t << 3 | a]))
                    now(0xA6, t, r)
                    now(0xB6, t, r)
                good[:] = [a]
                self.mm(0x7F, r if root else t, self.log)
                self.note("3DNow! root" if root else "3DNow! reciprocal", 8, "mem")
            else:
                a = rng.choice([self.address(), rng.getrandbits(32)])
                self.emit(b"\x0f\x0d" + bytes([5 | rng.randrange(2) << 3]) + le(a, 4))
        for r in rng.sample(good, rng.randrange(len(good) + 1)):
            self.mm(0x7F, r, self.log)
            self.note("3DNow!", 8, "mem")

    # ---- Instructions ----
    def fp(self, b):
        self.ptr[0], self.ptr[1] = CODE + len(self.code), (b[0] & 7) << 8 | b[1]
        self.emit(b)

    def fpmem(self, op, reg, a):
        rng, at = self.rng, CODE + len(self.code)
        k = rng.randrange(4)
        prefix = b"\x3e" * (rng.random() < .1)
        if k == 0:                                              # base and a byte
            r, d = rng.choice([1, 2, 3, 5, 6, 7]), rng.randrange(-128, 128)
            if r == 1:
                r = 2                                           # ECX counts
            self.emit(bytes([0xB8 | r]) + le(a - d, 4))
            at = CODE + len(self.code)
            m = bytes([0x40 | reg << 3 | r]) + le(d, 1)
        elif k == 1:                                            # base, index
            x, s = rng.randrange(1 << 16), rng.randrange(4)
            self.emit(b"\xbe" + le(x, 4))
            self.emit(b"\xbf" + le(a - (x << s), 4))
            at = CODE + len(self.code)
            m = bytes([0x04 | reg << 3, s << 6 | 6 << 3 | 7])
        else:
            m = bytes([0x05 | reg << 3]) + le(a, 4)
        self.emit(prefix + bytes([op]) + m)
        self.ptr = [at, (op & 7) << 8 | m[0], a]

    def op(self):
        rng = self.rng
        k, i = rng.randrange(94), rng.randrange(8)
        load = lambda op, reg, kind: self.fpmem(op, reg, rng.choice(self.pool[kind]))
        if k < 22:
            kind, op, reg = rng.choice([("t", 0xDB, 5), ("d", 0xDD, 0), ("s", 0xD9, 0), ("q", 0xDF, 5), ("l", 0xDB, 0), ("w", 0xDF, 0), ("b", 0xDF, 4)])
            if rng.random() < .3:
                self.fp(b"\xdd\xc7")                            # makes room
            load(op, reg, kind)
        elif k < 26:
            self.fp(bytes([0xD9, 0xE8 + rng.randrange(7)]))
        elif k < 46:
            self.fp(bytes([rng.choice([0xD8, 0xDC, 0xDE]), 0xC0 | rng.choice([0, 1, 4, 5, 6, 7]) << 3 | i]))
        elif k < 58:
            kind, op = rng.choice([("s", 0xD8), ("d", 0xDC), ("l", 0xDA), ("w", 0xDE)])
            load(op, rng.randrange(8), kind)
        elif k < 66:
            self.fp(rng.choice([bytes([0xD8, 0xD0 + i]), bytes([0xD8, 0xD8 + i]), b"\xde\xd9", b"\xda\xe9", bytes([0xDD, 0xE0 + i]),
                                bytes([0xDD, 0xE8 + i]), b"\xd9\xe4", b"\xd9\xe5"]))
        elif k < 78:
            self.fp(rng.choice([b"\xd9\xe0", b"\xd9\xe1", b"\xd9\xfa", b"\xd9\xfc", b"\xd9\xfd", b"\xd9\xf4", b"\xd9\xf8", b"\xd9\xf5", bytes([0xD9, 0xC8 + i]),
                                bytes([0xD9, 0xC0 + i]), bytes([0xDD, 0xD0 + i]), bytes([0xDD, 0xD8 + i])]))
        elif k < 82:
            t = rng.choice([b"\xd9\xf6", b"\xd9\xf7", bytes([0xDD, 0xC0 + i]), b"\xdb\xe2", b"\xd9\xd0", b"\x9b"])
            if t in (b"\xdb\xe2", b"\x9b"):
                self.emit(t)
            else:
                self.fp(t)
        else:
            op, reg, n = rng.choice([(0xD9, 2, 4), (0xD9, 3, 4), (0xDD, 2, 8), (0xDD, 3, 8), (0xDB, 7, 10), (0xDB, 2, 4), (0xDB, 3, 4), (0xDF, 2, 2),
                                     (0xDF, 3, 2), (0xDF, 7, 8), (0xDF, 6, 10), (0xD9, 7, 2)])
            if (op, reg) == (0xD9, 7):
                self.emit(b"\xd9\x3d" + le(self.log, 4))
            else:
                self.fpmem(op, reg, self.log)
            self.note("store %02x /%d" % (op, reg), n, "mem")


def elf(code, stub, data):
    """The program as a 32-bit Linux executable that writes its log"""
    parts = [(CODE, bytes(code), 0x10000, 7), (STUB, stub, 0x1000, 7), (DATA, data, SPACE - DATA, 6)]
    out = bytearray(b"\x7fELF\x01\x01\x01" + bytes(9) + struct.pack("<HHIIIIIHHHHHH", 2, 3, 1, STUB, 52, 0, 0, 52, 32, len(parts), 0, 0, 0))
    body, at = b"", 0x1000
    for a, b, n, rights in parts:
        out += struct.pack("<8I", 1, at + len(body), a, a, len(b), max(n, len(b)), rights, 0x1000)
        body += b + bytes(-len(b) % 0x1000)
    return bytes(out + bytes(at - len(out)) + body)


def text(p, seed, board, smm):
    """Input for the simulator"""
    rng = random.Random(~seed)
    flags = REAL | GO_ON | rng.choice([0, 0, IDEAL]) | rng.choice([0, 0, SNOOPS]) | rng.choice([0, INTR, INTR]) | rng.choice([0, 0, PINS])
    table = b"".join(le(a << 12 | (0x62 if a >= 0x60 and rng.random() < .3 else 0x63), 4) for a in range(SPACE >> 12))
    memory = [(0x4000, le(0x5063, 4)), (0x5000, table), (0x7000, le(rng.getrandbits(32), 4) + bytes(28)), (0x8000, board), (CODE, bytes(p.code)),
              (STUB + 16, b"\xfa\xf4"), (DATA, bytes(p.data))]
    return "P%x %x 8000 %x 0 0 0\nR0 0 0 0 0 0 0 0 0\nS0 0 0 0 0 0 0 0 0 0 0 0\nX2 0 3FF\nV40\n" % (flags, seed & 0xFFFF, 20000) + \
        (SMM + "Z%s\n" % smm.hex() if flags & PINS else "") + poke(memory) + "M%x %s\n" % (LOG, "00" * 32) + "E\n"


def close(a, b):
    """Extended values within one unit in the last place"""
    (ma, ea), (mb, eb) = struct.unpack("<QH", a), struct.unpack("<QH", b)
    va, vb = (ea & 0x7FFF) << 63 | ma & (1 << 63) - 1, (eb & 0x7FFF) << 63 | mb & (1 << 63) - 1
    return ea >> 15 == eb >> 15 and abs(va - vb) <= 1


def pointers(b, wide):
    if wide:
        ip, sel, dp, ds = struct.unpack("<4I", b[12:28])
        return [ip, sel >> 16, dp], (sel & 0xFFFF, ds & 0xFFFF)
    ip, cs, dp, ds = struct.unpack("<4H", b[6:14])
    return [ip, 0, dp], (cs, ds)


def compare(p, host, lines, stats, smm):
    """The first difference"""
    end = [w for w in lines if w[0] in ("v", "hang", "limit", "error:", "d")]
    if not end or len(end) > 1 or end[0][0] != "v":
        return "ends with %s" % (end[:3] or lines[-1])
    log = bytearray(SPACE)
    for w in lines:
        if w[0] == "m" and int(w[1], 16) < SPACE:
            a = int(w[1], 16)
            log[a:a + 32] = bytes.fromhex(w[2])
    word = lambda a: int.from_bytes(log[a:a + 4], "little")
    if word(0x700C):
        return "a page fault without reason"
    stats["switches"] += word(0x7004)
    stats["lazy"] += word(0x7008)
    known = [(0, 0)]                                            # since the start or FNINIT the selectors are 0
    for a, n, kind, name, pc, extra in p.recs:
        h, k = host[a - LOG:a - LOG + n], bytes(log[a:a + n])
        if kind == "near sw":
            if (h[0] ^ k[0]) & ~0x30 or (h[1] ^ k[1]) & ~2:
                return "%s before %x: K6 %s host %s" % (name, pc, k.hex(), h.hex())
            continue
        if kind == "near":
            stats["near"] += h != k
            if h != k and not close(h, k):
                return "%s before %x: K6 %s host %s" % (name, pc, k.hex(), h.hex())
            continue
        if kind == "state":
            wide, ptr = extra
            now, sel = pointers(k, wide)
            # The format of SMM has linear addresses: this file computes what they are after FRSTOR there
            for i, base in (0, 0x80), (2, 0x100):
                if smm and ptr[i] and not sel[i // 2]:
                    now[i] = now[i] - base & (0xFFFFFFFF if wide else 0xFFFF)
            sel = [sel[i] or (smm and want) for i, want in enumerate((8, 0x10))]
            m = 0xFFFFFFFF if wide else 0xFFFF
            if now != [ptr[0] & m, ptr[1] if wide else 0, ptr[2] & m]:
                return "%s before %x: pointers %s, not %s" % (name, pc, ["%x" % x for x in now], ["%x" % x for x in ptr])
            if (ptr[0] and sel[0] != 8) or (ptr[2] and sel[1] != 0x10):
                return "%s before %x: selectors %x %x" % (name, pc, *sel)
            z = slice(12, 28) if wide else slice(6, 14)
            h, k = bytearray(h), bytearray(k)
            tags = struct.unpack("<H", h[8:10] if wide else h[4:6])[0]
            for i in range(8 if len(h) > 28 else 0):            # an empty register keeps the result of a function
                at = len(h) - 80 + 10 * i
                if tags >> 2 * ((h[5 if wide else 3] >> 3) + i & 7) & 3 == 3 and h[at:at + 10] != k[at:at + 10] and close(h[at:at + 10], k[at:at + 10]):
                    k[at:at + 10] = h[at:at + 10]
            h[z] = k[z] = b""
        if h != k:
            show = lambda x: x.hex() if kind != "state" or len(x) < 80 else x[:-80].hex() + "".join(
                " %d:%s.%s" % (i, x[-72 + 10 * i:][:2][::-1].hex(), x[-80 + 10 * i:][:8][::-1].hex()) for i in range(8))
            x, y = show(k).split(), show(h).split()
            return "%s before %x: K6 %s host %s" % (name, pc, " ".join(a for a, b in zip(x, y) if a != b), " ".join(b for a, b in zip(x, y) if a != b))
    for a in range(TRAPS, SPACE, 8):
        h, k = host[a - LOG:a - LOG + 8], bytes(log[a:a + 8])
        if h != k:
            return "exception %d: K6 %x %04x host %x %04x" % ((a - TRAPS) // 8, *struct.unpack("<II", k), *struct.unpack("<II", h))
        if not any(h):
            break
        stats["errors"] += 1


def main():
    args = [a for a in sys.argv[2:] if a[0] != "-"]
    seed, count = int(args[0]), int(args[1])
    ops = int(args[2]) if "--ops" in sys.argv else 150
    tracer = sys.argv[sys.argv.index("--now") + 1:][:1] if "--now" in sys.argv else []
    if tracer:
        args.remove(tracer[0])
        ops = 150 if "--ops" not in sys.argv else int(args[2])
    with tempfile.TemporaryDirectory() as work, ThreadPoolExecutor(4) as pool:
        stub, board, smm = assemble(work, "host", HOST, STUB), assemble(work, "board", BOARD, 0x8000), assemble(work, "smm", SMM_CODE, 0)
        programs = [Program(seed * 100000 + i, ops, "--mmx" in sys.argv, tracer) for i in range(count)]

        def on_host(i):
            path = os.path.join(work, "x%d" % i)
            with open(path, "wb") as f:
                f.write(elf(programs[i].code, stub, bytes(programs[i].data)))
            os.chmod(path, 0o755)
            run = subprocess.run(tracer + [path], stdout=subprocess.PIPE, timeout=20)
            os.unlink(path)
            assert len(run.stdout) == SPACE - LOG, "the program %d ended with %d on the host" % (i, run.returncode)
            return run.stdout

        hosts = [on_host(i) for i in range(count)]
        texts = [text(p, seed * 100000 + i, board, smm) for i, p in enumerate(programs)]
        parts = list(pool.map(lambda k: simulate(texts[k::16], bytes(1 << 24)) if texts[k::16] else ([], []), range(16)))
    wrong, stats = 0, dict(switches=0, lazy=0, near=0, errors=0)
    for i, p in enumerate(programs):
        bad = compare(p, hosts[i], parts[i % 16][0][i // 16], stats, bool(int(texts[i].split()[0][1:], 16) & PINS))
        if bad:
            wrong += 1
            if wrong <= (1000 if "-v" in sys.argv else 12):
                print("program %d: %s" % (seed * 100000 + i, bad[:300]))
    print(("3dnow" if tracer else "mmx" if "--mmx" in sys.argv else "x87") + ": %d programs with %d stores, %d exceptions reported, %d other programs between, %d times exception 7, %d results one unit off, %d wrong" % (
        count, sum(len(p.recs) for p in programs), stats["errors"], stats["switches"], stats["lazy"], stats["near"], wrong))
    print("FAIL" if wrong else "PASS")
    return bool(wrong)


if __name__ == "__main__":
    sys.exit(main())
