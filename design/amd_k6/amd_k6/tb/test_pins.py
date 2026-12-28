#!/usr/bin/env python3
"""Events between instructions, debugging, system management mode, CPUID and model-specific registers.

usage: test_pins.py SIMULATOR [-v] [NAME..]          a name may end with *

Each rule is a small program with changes of pins, and what must be seen on the bus, in order; the
expected results come from the data sheet and the other documents that the specification names. Tokens:
  H halt  G stop grant  F flush acknowledge  D shutdown  (special cycles)
  S SMIACT# falls  s it rises  E FERR# falls  e it rises  A both interrupt acknowledge cycles
  anything else: a number that the program wrote to port 80h. Handlers write VECTOR << 16 | saved IP.
Programs write to port 90h where pins shall change. They run without waits and with random ones.
"""
import os
import re
import struct
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_core import poke, simulate                        # noqa: E402

REAL, GO_ON, IDEAL, NO_HALT = 0x1000000, 0x2000000, 0x40, 0x20000000
A20M, EWBE = 0x2000, 0x4000
MODEL7 = 0x80000000
RULES = []
# The K6-2 has the same rules but for what ID table 19 and DS2 give: Model 8/[7:0] (1) and 8/[F:8] (2)
GEN = int(os.environ.get("GEN", "0"))
SIGNATURE = (0x562, 0x580, 0x58C)[GEN]
SIGNATURE7 = SIGNATURE if GEN else 0x570
EFER = 2 if GEN == 2 else 0                     # after RESET: DPE

HEAD = """
.macro say v
    movl \\v, %eax
    outl %eax, $0x80
.endm
.macro done
    outb %al, $0xFE
1:  jmp 1b
.endm
.macro go                                       # here the pins change
    outb %al, $0x90
.endm
.macro spin                                     # until an event comes; then `w` is the saved IP
    movw $1200, %cx
w:  loop w
.endm
.macro msr n
    movl $\\n, %ecx
.endm
.code16
.text
.org 0
vectors:
.set n, 0
.rept 32
    .word h0 + 32 * n, 0
    .set n, n + 1
.endr
.org 0x600
.set n, 0
h0:
.rept 32
    .balign 32
    pushl %eax
    pushw %bp
    movw %sp, %bp
    movzwl 6(%bp), %eax
    orl $n << 16, %eax
    outl %eax, $0x80
    popw %bp
    popl %eax
    iretw
    .set n, n + 1
.endr
.org 0x8000
main:
    movw $0x7000, %sp
"""


def rule(name, source, code, want, pins=(), smm="    rsm\n", vector=0x15, idle=False, flags=0, seeds=5, check=None, latency=(), limit=0x4000, extra=""):
    """pins: (pin, delay after `go`, width) or with a cycle: (pin, kind, address, delay, width).
    latency: run only without random waits, but with each of these numbers of them"""
    RULES.append(dict(name=name, source=source, code=code, want=want.split() if isinstance(want, str) else want, pins=pins, smm=smm,
                      vector=vector, flags=flags, seeds=seeds, check=check, latency=latency, limit=limit, extra=extra))


def build(work, i, r):
    path = os.path.join(work, "r%d" % i)
    text = HEAD + r["code"] + "\n.code16\n    done\n" + r["extra"] + "\n.org 0x38000\n.code16\nsmm:\n" + r["smm"] + "\n"
    with open(path + ".s", "w") as f:
        f.write(text)
    for command in (["as", "--32", path + ".s", "-o", path + ".o"], ["ld", "-m", "elf_i386", "-Ttext=0", "-e", "0", path + ".o", "-o", path + ".elf"],
                    ["objcopy", "-O", "binary", "-j", ".text", path + ".elf", path + ".bin"]):
        run = subprocess.run(command, capture_output=True, text=True)
        assert run.returncode == 0, r["name"] + ": " + run.stderr
    names = {}
    for line in subprocess.check_output(["nm", path + ".elf"], text=True).splitlines():
        value, _, name = line.split()
        names[name] = int(value, 16)
    with open(path + ".bin", "rb") as f:
        return f.read(), names


def text(r, image, flags, seed):
    chunks = [(a, image[a:a + 256]) for a in range(0, len(image), 256) if a < 0x9000 or any(image[a:a + 256])]
    out = "P%x %x 8000 %x 0 0 0\nR0 0 0 0 0 0 0 0 0\nS0 0 0 0 0 0 0 0 0 0 0 0\nX2 0 3FF\nV%x\n" % (
        REAL | GO_ON | NO_HALT | r["flags"] | flags, seed, r["limit"], r["vector"])
    for p in r["pins"]:
        if p[0] == "inquiry":                  # ("inquiry", delay after `go`, address, INV)
            out += "Jw 90 %x %x %x\n" % (p[2], p[3], p[1])
            continue
        pin, kind, a, delay, width = p if len(p) == 5 else (p[0], "w", 0x90, p[1], p[2])
        out += "A%s %s %x %x %x\n" % (pin, kind, a, delay, width)
    return out + poke(chunks) + "E\n"


def seen(lines):
    """The tokens of a run, and what is wrong anyway"""
    out, acks = [], []
    special = {("4", "0"): "H", ("4", "10"): "G", ("10", "0"): "F", ("1", "0"): "D", ("8", "0"): "W", ("2", "0"): "I"}
    for w in lines:
        if w[0] == "z":
            out.append(special.get((w[1], w[2]), "?"))
        elif w[0] == "y":
            out.append("S" if w[1] == "1" else "s")
        elif w[0] == "j":
            out.append("E" if w[1] == "1" else "e")
        elif w[0] == "a":
            acks.append(tuple(w[1:]))
            if len(acks) == 2:
                out.append("A" if acks == [("0", "10"), ("0", "1")] else "A?%s" % acks)
                acks = []
        elif w[0] == "o" and int(w[1], 16) == 0x80:
            out.append(int(w[3], 16) & 0xFFFFFFFF)
        elif w[0] in ("hang", "limit", "error:"):
            out.append(" ".join(w))
    return out


def resolve(want, names):
    """13:label is a handler with a saved IP; label alone its address; else a number"""
    out = []
    for t in want:
        if isinstance(t, str) and t not in ("H", "G", "F", "D", "S", "s", "E", "e", "A", "W", "I", "hang"):
            v, _, label = t.rpartition(":")
            value = names[label] if label in names else int(label, 0)
            t = value | (int(v) << 16 if v else 0)
        out.append(t)
    return out


def memory(image, lines):
    m = bytearray(image) + bytes(0x50000 - len(image))
    for w in lines:
        if w[0] == "m" and int(w[1], 16) < len(m):
            m[int(w[1], 16):int(w[1], 16) + 32] = bytes.fromhex(w[2])
    return m



# ---- Interrupts ----------------------------------------------------------------------------------
rule("intr", "DS 5.30, 6.6", "sti\n go\n spin\n say $1", "A 21:w 1", [("intr", 20, 9000)])
rule("nmi", "DS 5.36", "go\n spin\n say $1", "2:w 1", [("nmi", 20, 30)])
rule("nmi.edge", "DS 5.36: rising edge", "go\n spin\n say $1", "2:w 1", [("nmi", 20, 60000)])
rule("nmi.until-iret", "DS 5.36", """
    movw $slow, 8
    go
    spin
    say $1""", "0xa0 0xa1 0xa0 0xa1 1", [("nmi", 20, 4), ("nmi", "w", 0x98, 20, 4)], extra="""
slow:
    pushl %eax
    pushw %cx
    say $0xA0
    cmpb $0, 0xB00
    jne 2f
    incb 0xB00
    outb %al, $0x98                             # the next one
    movw $300, %cx
1:  loop 1b
2:  say $0xA1
    popw %cx
    popl %eax
    iretw""")
rule("intr.not-in-handler", "PRM: an interrupt gate clears IF", """
    movw $slow, 0x15 * 4
    sti
    go
    spin
    say $1""", "A 0xa0 0xa1 A 0xa0 0xa1 1", [("intr", 20, 9000), ("intr", "w", 0x98, 10, 9000)], extra="""
slow:
    pushl %eax
    pushw %cx
    say $0xA0
    cmpb $0, 0xB00
    jne 2f
    incb 0xB00
    outb %al, $0x98
    movw $300, %cx
1:  loop 1b
2:  say $0xA1
    popw %cx
    popl %eax
    iretw""")
# All at once: FLUSH#, SMI#, NMI, then STPCLK# because the handler of NMI has IF = 0, and INTR at its end
rule("order", "GUIDE table 8", "sti\n go\n spin\n say $1", "F S 0x77 s 2:w 1",
     [("flush", 20, 4), ("smi", 20, 4), ("nmi", 20, 4)], smm="say $0x77\n rsm\n")
rule("order.nmi-before-intr", "GUIDE table 8", "movw $h, 8\n sti\n go\n spin\n say $1", None,
     [("nmi", 12, 4), ("intr", 13, 9000)], extra="h: say $2\n iretw", check=lambda got, n, m, w: None if got[:3] == [2, "A", 0x150000 | n["w"]] else "got %s" % got[:4])
rule("order.nmi-before-stpclk", "GUIDE table 8", "movw $h, 8\n go\n spin\n say $1", "G 2 1",
     [("nmi", 20, 4), ("stpclk", 5, 300)], extra="h: say $2\n iretw")

# ---- Interrupt shadows ---------------------------------------------------------------------------
SWEEP = [("intr", 21), ("nmi", 2)]


def sweep(name, code, bad, pins, source, check, delays=range(0, 40), **more):
    for d in delays:
        rule("%s.%d" % (name, d), source, code, None, [(p, d, w) for p, w in pins], seeds=1, check=check, **more)


MIXED = """
    movw $0x1234, %ax
    movl $0x10203, %ebx
    movw $5, %cx
    movw %sp, %bp
    movw $4, %di
    sti
    go
again:
    incw %bx
    pushw %ss
    popw %ss
no1: movw %bp, %sp
    imulw $77, %bx
    xorl %eax, %eax
    movw %ax, %ss
no2: movl %ebp, %esp
    pushfw
    popw %dx
    cli
    addw %bx, %ax
    sti
no3: rolw $3, %ax
    pushw %ax
    popw %si
    addw %si, %bx
    movb $0, %ah
    divb %cl
    lahf
    decw %di
    jnz again
    movzwl %bx, %ebx
    say %ebx"""
import functools


def mixed(vector):
    def check(got, n, m, w):
        code = [t for t in got if isinstance(t, int) and t >> 16]
        final = [t for t in got if isinstance(t, int) and not t >> 16]
        if len(code) != 1 or code[0] >> 16 != vector or len(final) != 1:
            return "got %s" % got
        at = code[0] & 0xFFFF
        if at in (n["no1"], n["no2"]) or (vector == 21 and at == n["no3"]):
            return "%x follows MOV SS or STI" % at
        ref.setdefault("mixed", final[0])
        if final[0] != ref["mixed"]:
            return "result %x, else %x" % (final[0], ref["mixed"])
        where.add(at)
    return check


ref, where = {}, set()
for pin, vector in SWEEP:
    sweep(pin + ".sweep", MIXED, None, [(pin, 3 if pin == "nmi" else 9000)], "PRM 9.4: MOV SS, POP SS, STI", mixed(vector))


# ---- HLT -----------------------------------------------------------------------------------------
rule("hlt.intr", "DS 12.1", "sti\n go\n hlt\n n: say $1", "H A 21:n 1", [("intr", 30, 9000)])
rule("hlt.sti-hlt", "DS 5.30, STI", "go\n sti\n hlt\n n: say $1", "H A 21:n 1", [("intr", 0, 9000)], latency=(0, 3))
rule("hlt.nmi", "DS 12.1", "go\n hlt\n n: say $1", "H 2:n 1", [("nmi", 40, 4)])
rule("hlt.masked-intr", "DS 12.1", "go\n hlt\n n: say $1", "H 2:n 1", [("intr", 40, 9000), ("nmi", 200, 4)])
rule("hlt.flush", "DS 12.1, 5.22", "go\n hlt\n n: say $1", "H F H 2:n 1", [("flush", 40, 4), ("nmi", 400, 4)])
rule("hlt.stpclk", "ASSUMPTION A70", "go\n hlt\n n: say $1", "H 2:n 1", [("stpclk", 40, 40), ("nmi", 200, 4)])
rule("hlt.smi", "DS 10.6", "go\n hlt\n n: say $1", "H S 1 s H 2:n 1", [("smi", 40, 4), ("nmi", 1500, 4)],
     smm="movl $0x3FF00, %ebx\n movzwl 2(%ebx), %eax\n outl %eax, $0x80\n rsm\n")
rule("hlt.smi-leave", "DS 10.6", "go\n hlt\n n: say $1", "H S n s 1", [("smi", 40, 4)],
     smm="movl $0x3FF00, %ebx\n movw $0, 2(%ebx)\n movl 0xF0(%ebx), %eax\n outl %eax, $0x80\n rsm\n")
rule("smi.not-halted", "DS 10.6", "go\n spin\n say $1", "S 0 s 1", [("smi", 40, 4)], smm="movl $0x3FF00, %ebx\n movzwl 2(%ebx), %eax\n outl %eax, $0x80\n rsm\n")
rule("hlt.after-hlt", "DS 10.6", "movw $2, %bx\n go\n hlt\n hlt\n n: say $1", None,
     [("nmi", 60, 4), ("smi", 600, 4), ("nmi", 3000, 4)], smm="movl $0x3FF00, %ebx\n movzwl 2(%ebx), %eax\n outl %eax, $0x80\n rsm\n",
     check=lambda got, n, m, w: None if [t for t in got if isinstance(t, str)] == ["H", "H", "S", "s", "H"] else "got %s" % got)
rule("hlt.tf", "PRM 11.3.1.4", "pushw $0x100\n popfw\n nop\n a: hlt\n b: say $1", None, limit=0x200,
     check=lambda got, n, m, w: None if got[:4] == [0x10000 | n["a"], "H", 0x10000 | n["b"]] + got[3:4] else "got %s" % got)

# ---- Stop grant ----------------------------------------------------------------------------------
rule("stpclk", "DS 12.2", "go\n spin\n say $1", "G 1", [("stpclk", 20, 60)])
rule("stpclk.nmi", "DS 12.2: edges are remembered", "go\n spin\n say $1", "G 2:w 1", [("stpclk", 20, 90), ("nmi", 50, 4)])
rule("stpclk.flush-smi", "DS 12.2", "go\n spin\n say $1", "G F S 7 s 1", [("stpclk", 20, 90), ("smi", 50, 4), ("flush", 60, 4)], smm="say $7\n rsm\n")


def still(got, n, m, w):
    """No instruction while STPCLK# is low; one at least between two grants"""
    grants = [i for i, x in enumerate(w) if x[0] == "z" and x[2] == "10"]
    if len(grants) != 2:
        return "%d grants" % len(grants)
    if not any(x[0] == "c" for x in w[grants[0]:grants[1]]):
        return "no instruction between"


rule("stpclk.twice", "DS 12.2", "go\n spin\n say $1", "G G 1", [("stpclk", 20, 40), ("stpclk", 64, 40)], check=still, latency=(0, 1, 2, 5))
rule("stpclk.after-writes", "DS 12.2: EWBE# low", "movl $0x11223344, 0xB00\n go\n movl $5, 0xB08\n spin\n say $1", "G 1", [("stpclk", 1, 60)], flags=EWBE)

# ---- FLUSH# --------------------------------------------------------------------------------------
rule("flush.writes-back", "DS 5.22", """
    movl 0xB40, %eax
    movl $0x55667788, 0xB40                     # modified, if it is allowed to be
    go
    spin
    say 0xB40""", "F 0x55667788", [("flush", 20, 4)])

# ---- INIT ----------------------------------------------------------------------------------------
RESET = """
.org 0x20000
reset:                                          # FFFFFFF0h goes here: see below
"""
# The 16 MB of the bench repeat, so FFFFFFF0h is FFFFF0h
AT_RESET = """
    movl $0xFFFFF0, %edi
    movl $0x8000EA00 | 0xEA, %eax               # LJMP 0:init
    movb $0xEA, %al
    movl $init, %ebx
    movb %al, (%edi)
    movw %bx, 1(%edi)
    movw $0, 3(%edi)
"""
BIG = """
    cli
    lgdtl gdt_ptr
    movl %cr0, %eax
    orb $1, %al
    movl %eax, %cr0
    movw $8, %bx
    movw %bx, %ds
    andb $0xFE, %al
    movl %eax, %cr0
"""
GDT = """
.balign 8
gdt: .quad 0, 0x00CF93000000FFFF
gdt_ptr: .word 15
    .long gdt
"""
rule("init", "DS 7.4, table 26", BIG + AT_RESET + """
    movl $0x12345678, %esi
    movw $0x100, %sp
    go
    spin
    say $1""", "%#x 0 0x10 0xffff0ff0 0x400 0x30000 0" % SIGNATURE, [("init", 20, 4)], extra=GDT + """
init:
    say %edx
    say %esi
    say %cr0
    say %dr6
    say %dr7
    movw $0x7000, %sp
    pushfw
    popw %ax
    movzwl %ax, %eax
    orl $0x30000, %eax
    andl $0x3FFFD, %eax
    outl %eax, $0x80
    movl $0, %eax
    movw %cs, %ax
    outl %eax, $0x80
    done""")
WHCR = "0x400000" if GEN == 2 else "0x10"
rule("init.keeps", "DS 7.4: caches, model-specific registers, CD and NW, time stamp", BIG + AT_RESET + """
    msr 0
    movl $0x11112222, %eax
    movl $0x33334444, %edx
    wrmsr
    msr 0xC0000082
    movl $WHCR, %eax
    wrmsr
    movl $0x90000000, %eax
    msr 0x10
    movl $5, %edx
    wrmsr
    movl %cr0, %eax
    andl $0x9FFFFFFF, %eax
    movl %eax, %cr0
    movl 0xB40, %eax
    movl $0xABCD, 0xB40
    go
    spin
    say $1""".replace("WHCR", WHCR), "0x10 0xABCD 0x11112222 0x33334444 %s 5" % WHCR, [("init", 20, 4)], extra=GDT + """
init:
    say %cr0
    say 0xB40
    msr 0
    rdmsr
    outl %eax, $0x80
    say %edx
    msr 0xC0000082
    rdmsr
    outl %eax, $0x80
    rdtsc
    say %edx
    done""")
rule("init.drops-nmi", "DS 7.4", BIG + AT_RESET + "go\n spin\n say $1", "G 9", [("stpclk", 20, 60), ("nmi", 30, 4), ("init", 40, 4)],
     extra=GDT + "init: movw $0x7000, %sp\n movw $300, %cx\n 1: loop 1b\n say $9\n done")
rule("init.from-hlt", "DS 12.1", BIG + AT_RESET + "go\n hlt\n say $1", "H 9", [("init", 60, 4)], extra=GDT + "init: say $9\n done")
rule("init.waits-for-rsm", "DS 5.29", BIG + AT_RESET + "go\n spin\n say $1", "S 7 8 s 9", [("smi", 20, 4), ("init", "w", 0x98, 2, 4)],
     smm="say $7\n outb %al, $0x98\n movw $300, %cx\n 1: loop 1b\n say $8\n rsm\n", extra=GDT + "init: say $9\n done")

# ---- Shutdown ------------------------------------------------------------------------------------
DOWN = "lidtl short\n movl $1, %%eax\n go\n x: int $%d\n y: say $1"
SHORT = "short: .word %d\n .long 0\n"
rule("shutdown.nmi", "DS 5.44", "movw $h, 8\n" + DOWN % 0x40, "D x", [("nmi", 200, 4)],
     extra=SHORT % 11 + "h: popw %ax\n movzwl %ax, %eax\n outl %eax, $0x80\n done")
rule("shutdown.init", "DS 5.44", BIG + AT_RESET + DOWN % 0x40, "D 9", [("init", 200, 4)], extra=GDT + SHORT % 11 + "init: say $9\n done")
rule("shutdown.smi", "DS 5.44", DOWN % 0x40, "D S x s 1", [("smi", 200, 4)], extra=SHORT % 11,
     smm="movl $0x3FF00, %ebx\n movl 0xF0(%ebx), %eax\n outl %eax, $0x80\n movl $y, 0xF0(%ebx)\n movl $0x3FF, 0x8C(%ebx)\n rsm\n")

# ---- System management mode ----------------------------------------------------------------------
MAP = "movl $0x3FF00, %ebx\n"                      # FE00h + 100h above the base
SEE = MAP + "movl {0}(%ebx), %eax\n outl %eax, $0x80\n rsm\n"
# DS table 33
rule("smm.environment", "DS table 33", """
    movl %cr4, %eax
    orb $8, %al
    movl %eax, %cr4
    movl $0x3FF, %eax
    movl %eax, %dr7
    movw $0x40, %ax
    movw %ax, %es
    movw %ax, %ds
    std
    sti
    go
    spin
    say $1""", "S 2 0x10 0 0x400 0x3000 0 0 0 0 0 0x8000 0x12345678 s 1", [("smi", 20, 4)], flags=0, extra="", smm="""
    call 1f
1:  popw %si                                    # not from the program's stack: SS:ESP goes on in memory
    pushfw
    popw %ax
    movzwl %ax, %eax
    outl %eax, $0x80
    movl %cr0, %eax
    andl $0x9FFFFFFF, %eax
    outl %eax, $0x80
    say %cr4
    say %dr7
    movl $0, %eax
    .irp s, cs, ds, es, fs, gs, ss
    movw %\\s, %ax
    outl %eax, $0x80
    .endr
    subw $1b - smm, %si
    movzwl %si, %eax
    outl %eax, $0x80
    movl $0x90000, %ebx                         # no limit of 64 Kbytes
    movl $0x12345678, (%ebx)
    movl (%ebx), %eax
    outl %eax, $0x80
    rsm
""")
rule("smm.registers", "DS table 34", """
    movl $0x0A0A0A0A, %edx
    movl $0x0B0B0B0B, %ebx
    movl $0x0D0D0D0D, %ebp
    movl $0x0E0E0E0E, %esi
    movl $0x0F0F0F0F, %edi
    movl $0x01010101, %eax
    movl %eax, %cr2
    movl $0x00123000, %eax
    movl %eax, %cr3
    movl $0x02020202, %eax
    movl %eax, %dr0
    movl $0xFFFF4FF1, %eax
    movl %eax, %dr6
    movl $0x00040000, %eax                      # not enabled
    movl %eax, %dr7
    movl $0x4F, %eax
    movl %eax, %cr4
    movw $0x1111, %ax
    movw %ax, %ds
    movw $0x2222, %ax
    movw %ax, %es
    movw $0x3333, %ax
    movw %ax, %fs
    movw $0x4444, %ax
    movw %ax, %gs
    movl $0xEAEAEAEA, %eax
    movl $0xCACA0001, %ecx
    sti
    std
    stc
    go
w:  jmp w
""", "S s", [("smi", 60, 4)], smm=MAP + """
    movl $out, 0xF0(%ebx)                       # the loop has no other end
    rsm
""", extra="out: done", check=lambda got, n, m, lines: table(m, {
    0xFFFC: 0x10, 0xFFF8: 0x00123000, 0xFFF4: 0x603, 0xFFF0: n["out"], 0xFFEC: 0x0F0F0F0F, 0xFFE8: 0x0E0E0E0E, 0xFFE4: 0x0D0D0D0D, 0xFFE0: 0x7000,
    0xFFDC: 0x0B0B0B0B, 0xFFD8: 0x0A0A0A0A, 0xFFD4: 0xCACA0001, 0xFFD0: 0xEAEAEAEA, 0xFFCC: 0xFFFF4FF1, 0xFFC8: 0x00040400, 0xFFC4: 0, 0xFFC0: 0,
    0xFFBC: 0x4444, 0xFFB8: 0x3333, 0xFFB4: 0x1111, 0xFFB0: 0, 0xFFAC: 0, 0xFFA8: 0x2222, 0xFFA4: 0, 0xFF90: 0, 0xFF8C: 0x3FF,
    0xFF68: 0x93, 0xFF64: 0x44440, 0xFF60: 0xFFFF, 0xFF5C: 0x93, 0xFF58: 0x33330, 0xFF54: 0xFFFF, 0xFF50: 0x93, 0xFF4C: 0x11110, 0xFF48: 0xFFFF,
    0xFF44: 0x93, 0xFF40: 0, 0xFF3C: 0xFFFF, 0xFF38: 0x93, 0xFF34: 0, 0xFF30: 0xFFFF, 0xFF2C: 0x93, 0xFF28: 0x22220, 0xFF24: 0xFFFF,
    0xFF14: 0x01010101, 0xFF10: 0x4F, 0xFF00: 0, 0xFEFC: 0x00030002, 0xFEF8: 0x30000}))


def table(m, want):
    for offset, value in want.items():
        have = struct.unpack_from("<I", m, 0x30000 + offset)[0]
        if have != value:
            return "%X: want %x, got %x" % (offset, value, have)


# Protected mode with paging, LDT, TSS; the program runs at level 3 with segments of all kinds
PM = """
    cli
    lgdtl gptr
    lidtl iptr
    movl $0x100000 - 0x4000, %edi               # page tables: directory FC000h, table FD000h
    movl $page_dir, %eax
    movl %cr0, %eax
    orb $1, %al
    movl %eax, %cr0
    ljmpl $8, $1f
.code32
1:  movw $0x10, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movl $0x7000, %esp
    movl $page_dir, %eax
    movl %eax, %cr3
    movl %cr0, %eax
    orl $0x80000000, %eax
    movl %eax, %cr0
    movw $0x28, %ax
    lldt %ax
    movw $0x30, %ax
    ltr %ax
    movw $0x07, %ax                             # LDT: 32 pages, read only
    movw %ax, %fs
    movw $0x0F, %ax                             # LDT: expand down
    movw %ax, %gs
    movw $0x23, %ax
    movw %ax, %ds
    movw $0, %ax
    movw %ax, %es
    pushl $0x23
    pushl $0x6000
    pushl $0x3202
    pushl $0x1B
    pushl $user
    iretl
user:
"""
TABLES = """
.balign 8
gdt: .quad 0, 0x00CF9B000000FFFF, 0x00CF93000000FFFF, 0x00CFFB000000FFFF, 0x00CFF3000000FFFF
    .word 15, ldt, 0x8200, 0                    # 28h
    .word 0x67, tss, 0x8900, 0                  # 30h
    .word 0x67, tss2, 0x8900, 0                 # 38h
    .quad 0x0000920B8000FFFF                    # 40h
gdt_end:
ldt: .quad 0x0080F1000000001F, 0x0040F605123400FF
gptr: .word gdt_end - gdt - 1
    .long gdt
iptr: .word 0x1FF
    .long idt
.balign 8
.macro igate to
    .word \\to, 8, 0xEE00, 0
.endm
idt:
.set n, 0
.rept 64
    .if n == 47
    .word 0, 0x38, 0xE500, 0
    .else
    igate (g0 + 16 * n)
    .endif
    .set n, n + 1
.endr
tss: .long 0, 0x7000, 0x10
    .fill 22, 4, 0
    .long 0x680000
    .long 0
tss2: .long 0, 0x6800, 0x10, 0, 0, 0, 0
    .long page_dir, task, 2, 0, 0, 0, 0, 0x6800, 0, 0, 0
    .long 0x10, 8, 0x10, 0x10, 0x10, 0x10, 0
    .long 0x680000
.code32
task:
    outb %al, $0x90
    movl $1200, %ecx
1:  loop 1b
    outb %al, $0xFE
1:  jmp 1b
.set n, 0
.balign 16
g0:
.rept 64
    .balign 16
    pushl $n
    jmp g_all
    .set n, n + 1
.endr
g_all:                                          # VECTOR << 16 | EIP; exceptions with an error code are not used
    pushl %eax
    movl 4(%esp), %eax
    shll $16, %eax
    orl 8(%esp), %eax
    outl %eax, $0x80
    popl %eax
    addl $4, %esp
    iretl
.balign 4096
page_dir: .long page_table + 7
    .fill 1023, 4, 0
page_table:
.set n, 0
.rept 256
    .long n * 4096 + 7
    .set n, n + 1
.endr
    .fill 768, 4, 0
.code16
"""


def pm(name, source, code, want, **more):
    rule(name, source, PM + code + "\n.code32\n outb %al, $0xFE\n 1: jmp 1b\n.code16\n", want, extra=TABLES + more.pop("extra", ""), **more)


GO32 = "outb %al, $0x90\n movl $1200, %ecx\n w: loop w\n"
pm("smm.protected", "DS table 34, A72, A73", GO32 + "movl %fs:0, %eax\n str %ax\n movzwl %ax, %eax\n outl %eax, $0x80\n movw %cs, %ax\n outl %eax, $0x80\n movw %gs, %ax\n outl %eax, $0x80\n",
   "S s 0x30 0x1B 0xF", pins=[("smi", 20, 4)], check=lambda got, n, m, w: table(m, {
       0xFFFC: 0x80000011, 0xFFF8: n["page_dir"], 0xFFF0: n["w"], 0xFFC4: 0x30, 0xFFC0: 0x28, 0xFFBC: 0xF, 0xFFB8: 7, 0xFFB4: 0x23, 0xFFB0: 0x23, 0xFFAC: 0x1B,
       0xFFA8: 0, 0xFF90: n["idt"], 0xFF8C: 0x1FF, 0xFF88: n["gdt"], 0xFF84: 0x47, 0xFF80: 0x8B, 0xFF7C: n["tss"], 0xFF78: 0x67,
       0xFF70: 0x8200, 0xFF6C: n["ldt"] << 16 | 15, 0xFF68: 0x4F6, 0xFF64: 0x51234, 0xFF60: 0xFF,
       0xFF5C: 0xF1, 0xFF58: 0, 0xFF54: 0x1FFFF, 0xFF50: 0xCF3, 0xFF4C: 0, 0xFF48: 0xFFFFF, 0xFF38: 0xCFB, 0xFF44: 0xCF3}))
pm("smm.busy", "DS table 34: the task register after a task switch", "int $47\n", "S s", pins=[("smi", 20, 4)],
   check=lambda got, n, m, w: table(m, {0xFFC4: 0x38, 0xFF80: 0x8B, 0xFF7C: n["tss2"], 0xFF78: 0x67, 0xFFC0: 0, 0xFF44: 0xC93}))
pm("smm.limits", "DS table 34: limits count again after RSM", GO32 + "movl %gs:0x100, %eax\n x: movl %gs:0xFF, %eax\n y: nop\n", None, pins=[("smi", 20, 4)],
   check=lambda got, n, m, w: None if [x for x in w if x[0] == "x"][:1] and int([x for x in w if x[0] == "x"][0][1], 16) == n["x"] else "no fault at x", limit=0x700)
pm("intr.user", "DS 5.30: from level 3", "outb %al, $0x90\n movl $1200, %ecx\n w: loop w\n", "A 0x21:w".replace("0x21", "33"), pins=[("intr", 20, 9000)], vector=33)
pm("nmi.user", "DS 5.36", GO32, "2:w", pins=[("nmi", 20, 4)])

# What RSM loads
rule("rsm.registers", "DS 10.2", "go\n spin\n say $1", "S s 0x11 0x22 0x33 0x44 0x55000", [("smi", 20, 4)],
     smm=MAP + "movl $0x11, 0xD0(%ebx)\n movl $0x22, 0xDC(%ebx)\n movw $0x5000, 0xB4(%ebx)\n movl $0x33, 0x50000\n movl $0x33, 0xE8(%ebx)\n movl $t, 0xF0(%ebx)\n movl $0x44, 0x14(%ebx)\n movl $0x55000, 0xF8(%ebx)\n rsm\n",
     extra="t: outl %eax, $0x80\n say %ebx\n say %esi\n say %cr2\n say %cr3\n done")
rule("rsm.outside", "DS 10.1: exception 6", "go\n movw $h, 6 * 4\n x: rsm\n say $1", "x", extra="h: popw %ax\n movzwl %ax, %eax\n outl %eax, $0x80\n done")
for what, code in (("base", "movl $0x34000, -8(%ebx)"), ("cr4", "movl $%#x, 0x10(%%ebx)" % (0x80 if GEN < 2 else 0x100)), ("cr4-bit5", "movl $0x20, 0x10(%ebx)"),
                   ("pg", "movl $0x80000010, 0xFC(%ebx)"), ("nw", "movl $0x20000010, 0xFC(%ebx)")):
    rule("rsm.bad-" + what, "DS 10.5, 5.44: shutdown", "go\n spin\n say $1", None, [("smi", 20, 4)], limit=0x100, latency=(0, 2),
             smm=MAP + code + "\n rsm\n", check=lambda got, n, m, w: None if got[:2] == ["S", "D"] and 1 not in got else "got %s" % got)
rule("smm.relocated", "DS 10.5, A71", "go\n movw $1200, %cx\n 1: loop 1b\n go\n spin\n say $1", "S 0x3000 s S 0x4000 0x40000 s 1",
     [("smi", 20, 4), ("smi", 1700, 4)], latency=(0, 1), smm=MAP + """
    movl $0x40000, -8(%ebx)
    movw %cs, %ax
    movzwl %ax, %eax
    outl %eax, $0x80
    rsm
.org 0x48000
    movw %cs, %ax
    movzwl %ax, %eax
    outl %eax, $0x80
    movl $0x4FEF8, %ebx
    say (%ebx)
    rsm
""")
rule("smm.second-waits", "DS 5.42: SMI# in SMM", "go\n spin\n say $1", "S 5 6 s S 5 6 s 1", [("smi", 20, 4), ("smi", "w", 0x98, 10, 4)], smm="""
    say $5
    cmpb $0, 0xB00
    jne 2f
    incb 0xB00
    outb %al, $0x98
    movw $200, %cx
1:  loop 1b
2:  say $6
    rsm
""")
rule("smm.nmi", "DS 10.9: after an IRET", "go\n spin\n say $1", "S 5 6 2:z s 1", [("smi", 20, 4), ("nmi", "w", 0x98, 10, 4)], extra=".set z, 0x8000 + smm_z - smm", smm="""
    say $5
    movw $0x6800, %sp
    outb %al, $0x98
    movw $200, %cx
1:  loop 1b
    say $6
    pushfw
    pushw %cs
    pushw $0x8000 + smm_z - smm
    iretw
smm_z:
    rsm
""") 
rule("smm.nmi-after", "DS 10.9: masked in SMM", "go\n spin\n say $1", "S 6 s 2:w 1", [("smi", 20, 4), ("nmi", "w", 0x98, 10, 4)], smm="""
    outb %al, $0x98
    movw $200, %cx
1:  loop 1b
    say $6
    rsm
""")
rule("smm.nmi-mask-restored", "DS 10.9: the handler of NMI was interrupted", "movw $h, 8\n go\n spin\n say $1", "3 S 6 s 4 3 4 1",
     [("nmi", 20, 4), ("smi", "w", 0x98, 10, 4), ("nmi", "w", 0xA0, 10, 4)], smm="outb %al, $0xA0\n movw $200, %cx\n 1: loop 1b\n say $6\n rsm\n", extra="""
h:  pushw %cx
    say $3
    cmpb $0, 0xB00
    jne 2f
    incb 0xB00
    outb %al, $0x98
    movw $200, %cx
1:  loop 1b
2:  say $4
    popw %cx
    iretw""")
rule("smm.a20m", "DS 5.1: no effect in SMM", "movl $0x111, 0xB20\n go\n spin\n say $1", "S 0x222 0x111 s 1", [("smi", 20, 4)], flags=A20M, smm="""
    movl $0x100B20, %esi
    movl $0x222, (%esi)
    movl (%esi), %eax
    outl %eax, $0x80
    say 0xB20
    rsm
""")
rule("smm.smi-over-sti", "ASSUMPTION A82", "sti\n go\n spin\n say $1", "S 5 s A 21:w 1", [("smi", 20, 4), ("intr", 30, 9000)], smm="say $5\n rsm\n")

# I/O instructions that SMI# traps. The third number of clocks before BRDY# is the last that is guaranteed
IO = [("in-al", "inb $0x40, %al", "r", 0x40, 0x00400003), ("in-ax", "movw $0x142, %dx\n inw %dx, %ax", "r", 0x140, 0x01420003),
      ("in-eax", "movw $0x144, %dx\n inl %dx, %eax", "r", 0x140, 0x01440003), ("out-al", "outb %al, $0x40", "w", 0x40, 0x00400002),
      ("out-eax", "movw $0x148, %dx\n outl %eax, %dx", "w", 0x148, 0x01480002),
      ("insb", "movw $0x40, %dx\n movw $0xC00, %di\n insb", "r", 0x40, 0x00400007), ("rep-insw", "movw $0x40, %dx\n movw $0xC00, %di\n movw $3, %cx\n rep insw", "r", 0x40, 0x0040000F),
      ("outsl", "movw $0x40, %dx\n movw $0xC00, %si\n outsl", "w", 0x40, 0x00400006), ("rep-outsb", "movw $0x40, %dx\n movw $0xC00, %si\n movw $3, %cx\n rep outsb", "w", 0x40, 0x0040000E),
      ("rep-insb-down", "movw $0x40, %dx\n movw $0xC10, %di\n movw $3, %cx\n std\n rep insb", "r", 0x40, 0x0040000F)]
for name, code, kind, port, dword in IO:
    lines_ = code.split("\n")
    count = 3 if "rep" in name else 1
    size = {"b": 1, "w": 2, "l": 4}[name.split("-")[-1][-1]] if "s" in name.split("-")[-1][:4] and "down" not in name else 1
    step = -1 if "down" in name else size
    prog = "movl $0x10000, %esi\n movl $0x20000, %edi\n movl $0x30000, %ecx\n" + "\n".join(lines_[:-1]) + "\nx: " + lines_[-1] + "\ny: movl %esi, %ebp\n say %edi\n say %ebp\n say %ecx\n"

    def check(got, n, m, w, again, count=count, step=step, name=name, dword=dword, kind=kind, port=port):
        ins = "ins" in name
        outs = "outs" in name
        rep = count == 3
        di = (0x20C10 if step < 0 else 0x20C00) if ins else 0x20000
        si = 0x10C00 if outs else 0x10000
        cx = 0x30003 if rep else 0x30000
        bad = table(m, {0xFFA4: dword, 0xFF9C: n["x"], 0xFF0C: si, 0xFF08: cx, 0xFF04: di, 0xFFF0: n["x"] if rep else n["y"]})
        if bad:
            return bad
        cycles = sum(x[0] == ("o" if kind == "w" else "i") and int(x[1], 16) & ~7 == port for x in w)
        end = [di + step * count * ins, si + step * count * outs, 0x30000]
        want = ["S", "s"] + end
        if got != want:
            return "got %s, want %s" % (got, want)
        if cycles != count + again:
            return "%d cycles" % cycles
    for again in (0, 1):
        rule("io-trap.%s%s" % (name, ".again" * again), "DS 10.7, 10.8", prog, None, [("smi", kind, port, 0, 4)], latency=(8, 12, 19),
             smm=MAP + ("movw $0xFF, (%ebx)\n" if again else "") + "rsm\n", check=lambda got, n, m, w, check=check, again=again: check(got, n, m, w, again))
rule("io-trap.second", "DS 10.8: back to back, not valid", "x: outb %al, $0x40\n say $1", "S 0x400002 s S 0 s 1", [("smi", "w", 0x40, 0, 4), ("smi", "w", 0x98, 4, 4)],
     latency=(8, 12), smm=MAP + """
    movl $0xFFFF, %edx
    movl 0xA4(%ebx), %eax
    outl %eax, $0x80
    testb $2, %al
    jz 1f
    movw $0xFF, (%ebx)
    outb %al, $0x98
1:  rsm
""")
rule("io-trap.ignored-slot", "ASSUMPTION A74", "go\n spin\n say $1", "S s 1", [("smi", 40, 4)], smm=MAP + "movw $0xFF, (%ebx)\n rsm\n")


def pmx(name, source, code, want, pmode, tables, **more):
    """As pm(), with changes of the set-up and of the tables"""
    head, tail = PM, TABLES
    for a, b in pmode:
        assert head.count(a) == 1, a
        head = head.replace(a, b)
    for a, b in tables:
        assert tail.count(a) == 1, a
        tail = tail.replace(a, b)
    rule(name, source, head + code + "\n", want, extra=tail + more.pop("extra", ""), **more)


# V86 mode: external interrupts look at IF, not at VIF and VIP, and never at the redirection map (GUIDE: virtual mode extensions).
# The map has 0 for all vectors, so INT n goes to the handler of real mode
V86 = [(".long 0x680000\n    .long 0\n", ".long 0x880000\n    .fill 16, 4, 0\n    .long 0xFF\n"), (".word 0x67, tss, 0x8900, 0 ", ".word 0xAB, tss, 0x8900, 0 ")]
for vme in 0, 1:
    for virtual in 0, 0x80000, 0x100000, 0x180000:
        for iopl in (0, 3) if vme else (3,):
            for allowed in 0x200, 0:
                soft = vme and (iopl == 3 or virtual != 0x180000)    # IRET of the handler with VIF and VIP is a fault
                flags = 0x20002 | virtual | iopl << 12 | allowed
                setup = [("    pushl $0x23\n    pushl $0x6000\n    pushl $0x3202\n    pushl $0x1B\n    pushl $user\n",
                          "    movl $%d, %%eax\n    movl %%eax, %%cr4\n    pushl $0\n    pushl $0\n    pushl $0\n    pushl $0\n    pushl $0\n    pushl $0x6000\n"
                          "    pushl $%d\n    pushl $0\n    pushl $user\n" % (vme, flags)), ("    iretl\nuser:", "    iretl\n.code16\nuser:")]
                pmx("v86.intr-%d-%x" % (vme, flags), "GUIDE: virtual mode extensions", "go\n spin\n" + ("int $0x15\n x: nop\n" if soft else "") + "say $1",
                    ("A 33:w " if allowed else "") + ("21:x " if soft else "") + "1", setup, V86, pins=[("intr", 20, 9000 if allowed else 200)], vector=33, seeds=2)

# Debugging and tasks. The program runs at level 0; the new task shows DR6 and DR7
LEVEL0 = [("    iretl\nuser:", "    movl $0, %eax\n    movl %eax, %dr6\n    movl $0x40F, %eax\n    movl %eax, %dr7\n    jmp user\nuser:")]
# The count of RET is a number without sign. The references of the random tests take 8000h and more as negative
for count in 0x7FF0, 0x8000, 0x9000, 0xFFFC:
    pm("ret.count.near-%x" % count, "PRM RET", "movl %%esp, %%ebx\n pushl $x\n ret $%d\n x: subl %%ebx, %%esp\n say %%esp\n" % count, hex(count))
    pm("ret.count.far-%x" % count, "PRM RET", "movl %%esp, %%ebx\n pushl %%cs\n pushl $x\n lret $%d\n x: subl %%ebx, %%esp\n say %%esp\n" % count, hex(count))
    pmx("ret.count.outer-%x" % count, "PRM RET", "pushl $0x3002\n popfl\n movl $0xC010 + %d, %%esp\n pushl $0x23\n pushl $0x30000\n movl $0xC008, %%esp\n pushl $0x1B\n pushl $x\n"
        " lret $%d\n x: say %%esp\n" % (count, count), hex(0x30000 + count), LEVEL0, [])
SHOW = ("    outb %al, $0x90\n    movl $1200, %ecx\n1:  loop 1b\n", "    nop\n    say %dr6\n    say %dr7\n")
TBIT = ("    .long 0x10, 8, 0x10, 0x10, 0x10, 0x10, 0\n    .long 0x680000\n", "    .long 0x10, 8, 0x10, 0x10, 0x10, 0x10, 0\n    .long 0x680001\n")
NEWTF = (".long page_dir, task, 2, 0,", ".long page_dir, task, 0x102, 0,")
SETTF = "pushfl\n orl $0x100, (%esp)\n popfl\n"
for how, jump in ("jmp", "ljmp $0x38, $0\n"), ("call", "lcall $0x38, $0\n"), ("int", "int $47\n"):
    pmx("task.%s-dr7" % how, "DS 11.5: a switch clears the local bits", jump, "0xFFFF0FF0 0x40A", LEVEL0, [SHOW])
    pmx("task.%s-t-bit" % how, "DS 11.5: bit T, before the first instruction", jump, "1:task 0xFFFF8FF0 0x40A", LEVEL0, [SHOW, TBIT])
    pmx("task.%s-tf-old" % how, "A65", SETTF + jump, ("1:task " if how != "int" else "") +
        ("0xFFFF4FF0" if how != "int" else "0xFFFF0FF0") + " 0x40A", LEVEL0, [SHOW])
    pmx("task.%s-tf-new" % how, "A65: TF at the start of an instruction decides", jump, None, LEVEL0, [SHOW, NEWTF], seeds=2,
        check=lambda got, n, m, w: None if got[:1] == [0x10000 | n["task"] + 1] else "got %s" % got)

# ---- What is over when an event is taken ---------------------------------------------------------
# One instruction between STI and CLI is enough for an interrupt, whatever else could start with it
for name, one in ("nop", "nop"), ("load", "movl 0xB00, %eax"), ("store", "movl %eax, 0xB00"), ("ss", "movw %bp, %ss\n movl %edx, %esp"):
    rule("intr.window-" + name, "PRM, STI: after the next instruction", "movw $0, %%bp\n movl $0x7000, %%edx\n go\n movw $400, %%di\n 1: sti\n %s\n c: cli\n decw %%di\n jnz 1b\n say $1" % one,
         "A 21:c 1", [("intr", 20, 9000)], seeds=3)
for d in range(0, 50):
    rule("smi.sti-hlt.%d" % d, "ASSUMPTION A84", "go\n movw $4, %cx\n 1: loop 1b\n sti\n hlt\n h: say $1", None, [("smi", d, 4), ("intr", "w", 0x98, 2, 9000)],
         seeds=1, smm="outb %al, $0x98\n movl 0xB00, %eax\n movl 0xB40, %eax\n rsm\n",
         check=lambda got, n, m, w: None if [t for t in got if t not in ("H", "S", "s")] == ["A", 21 << 16 | n["h"], 1] else "got %s" % got)
    # An interrupt ends Halt; SMI# that comes then must not say that the processor was halted
    rule("hlt.over-intr.%d" % d, "DS 10.6", "sti\n go\n hlt\n h: say $1", None, [("intr", 40, 9000), ("smi", 38 + d, 4)], seeds=1,
         smm=MAP + "movl 0xF0(%ebx), %eax\n orl $0x800000, %eax\n outl %eax, $0x80\n movzwl 2(%ebx), %eax\n outl %eax, $0x80\n rsm\n",
         check=lambda got, n, m, w: None if got[-1:] == [1] and (0x800000 | n["h"] in got) == (got[got.index("S") + 2] == 1) else "got %s" % got)
    # FLUSH# in SMM is not one in Halt
    rule("hlt.over-smi.%d" % d, "DS 10.6, 12.1", "go\n hlt\n h: say $1", None, [("smi", 40, 4), ("flush", 40 + d, 4), ("nmi", 1500, 4)], seeds=1,
         check=lambda got, n, m, w: None if got[-2:] == [2 << 16 | n["h"], 1] and "H" not in got[got.index("S"):got.index("s")] else "got %s" % got)
    rule("hlt.over-init.%d" % d, "DS 12.1, 7.4", BIG + AT_RESET + "go\n hlt\n say $1", "H F 9", [("init", 60, 4), ("flush", 66 + d, 4)], seeds=1,
         extra=GDT + "init: movw $300, %cx\n 1: loop 1b\n say $9\n done")
rule("init.nmi", "DS 7.4: NMI is not masked", BIG + AT_RESET + "movw $h, 8\n go\n spin\n say $1", "7 8 9", [("nmi", 20, 4), ("init", "w", 0x98, 2, 4), ("nmi", "w", 0xA0, 2, 4)],
     extra=GDT + """
h:  say $7
    outb %al, $0x98
1:  jmp 1b
init:
    movw $0x7000, %sp
    movw $h2, 8
    outb %al, $0xA0
    movw $200, %cx
1:  loop 1b
    say $9
    done
h2: say $8
    iretw""")


def two(got, n, m, w):
    return None if [t >> 16 for t in got if isinstance(t, int) and t >> 16] == [2, 2] else "got %s" % got


TWICE = [("nmi", 20, 4), ("nmi", "w", 0x80, 30, 4)]
pm("nmi.iretd", "DS 5.36: IRET ends the mask, to level 3", GO32, None, pins=TWICE, check=two)
pmx("nmi.iretd-same", "DS 5.36: to the same level", GO32 + "outb %al, $0xFE\n 1: jmp 1b\n.code16\n", None, LEVEL0, [], pins=TWICE, check=two)
pmx("nmi.iretd-v86", "DS 5.36: to V86 mode", "go\n spin", None, setup, V86, pins=TWICE, check=two)
pmx("nmi.task", "DS 5.36: IRET of a task", GO32 + "outb %al, $0xFE\n 1: jmp 1b\n.code16\n", "7 7", LEVEL0,
    [(".if n == 47\n", ".if n == 47 || n == 2\n"), (SHOW[0], "    say $7\n    iretl\n    jmp task\n"),
     ("tss: .long 0, 0x7000, 0x10\n    .fill 22, 4, 0\n", "tss: .long 0, 0x7000, 0x10\n    .fill 4, 4, 0\n    .long page_dir\n    .fill 16, 4, 0\n    .long 0x28\n")], pins=TWICE)
for name, code in (("dr-read", "movl %dr0, %eax"), ("dr-write", "movl %eax, %dr7"), ("hlt", "hlt"), ("rdmsr", "msr 0\n rdmsr"), ("wrmsr", "msr 0\n wrmsr")):
    pm("level3." + name, "PRM: exception 13 at level 3", code + "\n say $1\n", None, seeds=1, limit=0x100,
       check=lambda got, n, m, w: None if got[:1] == [13 << 16] and "H" not in got else "got %s" % got[:4])
TSD = [("    movl %cr0, %eax\n    orl $0x80000000, %eax\n", "    movl $4, %eax\n    movl %eax, %cr4\n    movl %cr0, %eax\n    orl $0x80000000, %eax\n")]
END = "outb %al, $0xFE\n 1: jmp 1b\n.code16\n"
pmx("tsd.level3", "DS table 4: CR4.TSD", "rdtsc\n say $1\n" + END, None, TSD, [], seeds=1, limit=0x100,
    check=lambda got, n, m, w: None if got[:1] == [13 << 16] else "got %s" % got[:4])
pmx("tsd.level0", "DS table 4: CR4.TSD", "rdtsc\n say $1\n" + END, "1", TSD + LEVEL0, [], seeds=1)
pm("tsd.off", "DS table 4: CR4.TSD", "rdtsc\n cpuid\n say $1\n", "1", seeds=1)

# Alignment check of MMX operands at level 3: 8 bytes for 64 bits, 4 for 32 (PRM)
AM = [("    movl %cr0, %eax\n    orl $0x80000000, %eax\n", "    movl %cr0, %eax\n    orl $0x80040000, %eax\n")]
for i, (op, good) in enumerate((("movq 0xD00, %mm0", 1), ("movq 0xD04, %mm0", 0), ("movq %mm0, 0xD04", 0), ("paddb 0xD04, %mm0", 0), ("movd 0xD04, %mm0", 1),
                                ("movd 0xD02, %mm0", 0), ("movd %mm0, 0xD02", 0), ("punpcklbw 0xD04, %mm0", 1), ("punpcklbw 0xD02, %mm0", 0))):
    pmx("mmx.ac.%d" % i, "PRM: exception 17", "pushfl\n orl $0x40000, (%%esp)\n popfl\n %s\n say $1\n" % op + END, None, AM, [], seeds=1, limit=0x100,
        check=lambda got, n, m, w, good=good: None if got[:1] == [1 if good else 17 << 16] else "got %s" % got[:4])


# A store to the read-only segment in FS on a way that is predicted wrongly: the stores in front of it stay in the queue
for i, slow in enumerate((0, 1, 3)):
    pm("branch.fault-behind-stores.%d" % i, "a discarded operation leaves no trace",
       "movl $16, %%ecx\n movl $0x5A000000, %%ebx\n xorl %%edx, %%edx\n movl $1, %%esi\n movl $0x2468ACE1, %%edi\n 1: movl %%edi, %%eax\n shll $13, %%eax\n xorl %%eax, %%edi\n movl %%edi, %%eax\n"
       " shrl $17, %%eax\n xorl %%eax, %%edi\n testl $0x100, %%edi\n jz 3f\n incl %%ebp\n 3: movl %%ecx, %%esi\n shll $6, %%esi\n movl 0x20000(%%esi,%%ebp,4), %%esi\n %s movl %%ebx, 0x9000(,%%ecx,4)\n movl %%ebx, 0x9100(,%%ecx,4)\n testl $0, %%esi\n jz 2f\n"
       " movl %%eax, %%fs:0x9400\n 2: addl 0x9000(,%%ecx,4), %%edx\n addl 0x9100(,%%ecx,4), %%edx\n addl $5, %%ebx\n decl %%ecx\n jnz 1b\n say %%edx\n" % ("nop\n " * slow),
       [hex(2 * sum(0x5A000000 + 5 * k for k in range(16)) & 0xFFFFFFFF)], seeds=12)
    pm("branch.fault-on-wrong-way.%d" % i, "a discarded operation leaves no trace",
       "movl $12, %%ecx\n movl $0x5A000000, %%ebx\n xorl %%edx, %%edx\n 1: movl %%ebx, 0x9000(,%%ecx,4)\n movl %%ebx, 0x9100(,%%ecx,4)\n"
       " movl %%ebx, 0x9200(,%%ecx,4)\n %s testl $0, %%ebx\n jz 2f\n movl %%eax, %%fs:0x9400\n 2: addl 0x9000(,%%ecx,4), %%edx\n addl 0x9100(,%%ecx,4), %%edx\n addl 0x9200(,%%ecx,4), %%edx\n"
       " addl $5, %%ebx\n decl %%ecx\n jnz 1b\n say %%edx\n" % ("imull $1, %ebx, %ebx\n " * slow),
       [hex(3 * sum(0x5A000000 + 5 * k for k in range(12)) & 0xFFFFFFFF)], seeds=12)


# ---- Model 7: EFER, STAR, SYSCALL, SYSRET (DS ch. 24, SYS) ---------------------------------------
M7 = dict(flags=MODEL7, seeds=2)
GPF = "h: popw %ax\n movzwl %ax, %eax\n orl $0xD0000, %eax\n outl %eax, $0x80\n done"
rule("model7.zero", "DS table 65", "msr 0xC0000080\n rdmsr\n outl %eax, $0x80\n say %edx\n msr 0xC0000081\n rdmsr\n outl %eax, $0x80\n say %edx", "%d 0 0 0" % EFER, **M7)
rule("model7.efer", "DS table 60: SCE alone", "msr 0xC0000080\n movl $%s, %%eax\n movl $%s, %%edx\n wrmsr\n movl $5, %%eax\n movl $5, %%edx\n rdmsr\n outl %%eax, $0x80\n say %%edx" % (("1", "0") if GEN == 2 else ("-1", "-1")), "1 0", **M7)
rule("model7.star", "DS table 61", "msr 0xC0000081\n movl $0x89ABCDEF, %eax\n movl $0x01234567, %edx\n wrmsr\n movl $0, %eax\n movl $0, %edx\n rdmsr\n outl %eax, $0x80\n say %edx",
     "0x89ABCDEF 0x01234567", **M7)
for n in (0xC0000080, 0xC0000081) if GEN == 0 else ():
    for op in ("rdmsr", "wrmsr"):
        rule("model7.not-in-6.%s.%x" % (op, n), "DS ch. 24: Model 7 only", "movw $h, 13 * 4\n msr %d\n movl $0, %%eax\n movl $0, %%edx\n %s\n say $1" % (n, op), "7", seeds=1,
             extra="h: say $7\n done")
for flags, name in ((0, "model6"), (MODEL7, "model7"))[GEN != 0:]:
    for op, b in (("syscall", "0x0F, 0x05"), ("sysret", "0x0F, 0x07")):
        rule("%s.%s-off" % (name, op), "SYS: exception 6 without EFER.SCE", "movw $h, 6 * 4\n .byte %s\n say $1" % b, "6", seeds=1, flags=flags, extra="h: say $6\n done")
for n, want in (1, SIGNATURE7), (0x80000001, SIGNATURE7 + 0x100):
    rule("model7.cpuid.%x" % n, "DS table 65, ID table 19", "movl $%d, %%eax\n cpuid\n outl %%eax, $0x80" % n, hex(want), **M7)
rule("model7.init", "DS 7.4, table 65: INIT keeps EFER and STAR; EAX is 0", BIG + AT_RESET + "msr 0xC0000080\n movl $1, %eax\n movl $0, %edx\n wrmsr\n msr 0xC0000081\n movl $0x1234, %eax\n movl $0x5678, %edx\n wrmsr\n"
     " movl $7, %eax\n go\n spin\n say $1", None, [("init", 90, 4)], extra=GDT + "init: movw $0x7000, %sp\n outl %eax, $0x80\n say %edx\n movl $0xC0000080, %ecx\n rdmsr\n outl %eax, $0x80\n"
     " movl $0xC0000081, %ecx\n rdmsr\n outl %eax, $0x80\n say %edx\n done", check=lambda got, n, m, w: None if got[-5:] == [0, SIGNATURE7, 1, 0x1234, 0x5678] else "got %s" % got, flags=MODEL7, seeds=2)

# In protected mode. STAR: SYSCALL to CS 08h, SS 10h at `entry`; SYSRET to CS 1Bh, SS 23h
def star(entry="entry", back="001B"):
    return ("    movl $0xC0000080, %%ecx\n    movl $1, %%eax\n    movl $0, %%edx\n    wrmsr\n    movl $0xC0000081, %%ecx\n    movl $%s, %%eax\n    movl $0x%s0008, %%edx\n    wrmsr\n" % (entry, back))


def syscall(name, source, code, want, extra, level=3, **more):
    setup = [("    iretl\nuser:", star() + "    iretl\nuser:")] if level == 3 else \
        [("    iretl\nuser:", star() + "    jmp user\nuser:")]
    pmx("model7." + name, source, code, want, setup, [], extra="\n.code32\n" + extra + ".code16\n", limit=0x400, **dict(M7, **more))


# What the handler sees: ECX, CS, SS, IF and VM; DS stays, a 4-Gbyte stack
ENTRY = ("entry: say %ecx\n movl %cs, %eax\n outl %eax, $0x80\n movl %ss, %eax\n outl %eax, $0x80\n pushfl\n popl %eax\n andl $0x20200, %eax\n outl %eax, $0x80\n")
syscall("syscall", "SYS: ECX, CS, SS, IF", "syscall\n back: say $1\n", None,
        ENTRY + " movl $0xFFFFFFF0, %esi\n movl %ss:0x7000, %eax\n done2: outb %al, $0xFE\n 1: jmp 1b\n",
        check=lambda got, n, m, w: None if got[:4] == [n["back"], 8, 0x10, 0] else "got %s" % got)
syscall("sysret", "SYS: back to level 3 with IF set", "syscall\n back: movl %cs, %eax\n outl %eax, $0x80\n movl %ss, %eax\n outl %eax, $0x80\n pushfl\n popl %eax\n andl $0x200, %eax\n outl %eax, $0x80\n cli\n",
        None, "entry: sysret\n", check=lambda got, n, m, w: None if got[:4] == [0x1B, 0x23, 0x200, 13 << 16 | 0] or got[:3] == [0x1B, 0x23, 0x200] else "got %s" % got)
syscall("sysret-level3", "SYS: exception 13 with error code 0 if CPL is not 0", "x: sysret\n say $1\n", None, "entry: nop\n",
        check=lambda got, n, m, w: None if got[:1] == [13 << 16] else "got %s" % got[:4])
# CPL is 0 behind SYSCALL: a privileged instruction runs; SYSRET at level 0 is at level 3 again: it does not
syscall("syscall-cpl", "SYS: CPL 0, then 3", "syscall\n hlt\n say $1\n", None, "entry: movl %cr0, %eax\n say $2\n sysret\n",
        check=lambda got, n, m, w: None if got[:2] == [2, 13 << 16] else "got %s" % got[:4])
# The segments are flat whatever the descriptors say; at level 0 already SYSCALL works as well
syscall("syscall-level0", "SYS: no checks of CPL", "syscall\n back: say $1\n", None, ENTRY + " done3: outb %al, $0xFE\n 1: jmp 1b\n", level=0,
        check=lambda got, n, m, w: None if got[:4] == [n["back"], 8, 0x10, 0] else "got %s" % got)
# STAR with a selector of level 0 for SYSRET: it sets RPL 3 itself
pmx("model7.sysret-rpl", "DS table 63: RPL of the selectors is 3 (A114)", "syscall\n back: movl %cs, %eax\n outl %eax, $0x80\n movl %ss, %eax\n outl %eax, $0x80\n cli\n", None,
    [("    iretl\nuser:", star(back="0018") + "    iretl\nuser:")], [], extra="\n.code32\n entry: sysret\n .code16\n",
    check=lambda got, n, m, w: None if got[:2] == [0x1B, 0x23] else "got %s" % got[:4], limit=0x400, **M7)
# From V86 mode: the handler is not in V86 mode. PUSHF never shows VM, but a segment load there would give 64 Kbytes
pmx("model7.syscall-v86", "SYS: SYSCALL clears VM", "syscall\n say $1\n", None,
    [("    pushl $0x23\n    pushl $0x6000\n    pushl $0x3202\n    pushl $0x1B\n    pushl $user\n",
      star() + "    pushl $0\n    pushl $0\n    pushl $0\n    pushl $0\n    pushl $0\n    pushl $0x6000\n    pushl $0x23002\n    pushl $0\n    pushl $user\n"),
     ("    iretl\nuser:", "    iretl\n.code16\nuser:")], V86, extra="\n.code32\n" + ENTRY + " movw $0x10, %ax\n movw %ax, %es\n movl %es:0x12340, %eax\n say $2\n done4: outb %al, $0xFE\n 1: jmp 1b\n .code16\n",
    check=lambda got, n, m, w: None if got[1:5] == [8, 0x10, 0, 2] else "got %s" % got[:5], limit=0x400, **M7)
# A 4-Gbyte code segment: a jump beyond the limit of 1 Mbyte that user code has would fault
rule("model7.syscall-real", "SYS: also in real mode, to a flat 32-bit segment", "msr 0xC0000080\n movl $1, %eax\n movl $0, %edx\n wrmsr\n msr 0xC0000081\n movl $entry, %eax\n movl $0x00000008, %edx\n wrmsr\n syscall\n back: say $1",
     None, extra=".org 0x9400\n .code32\n entry: say %ecx\n movl %cs, %eax\n outl %eax, $0x80\n outb %al, $0xFE\n 1: jmp 1b\n .code16", check=lambda got, n, m, w: None if got[:2] == [n["back"], 8] else "got %s" % got, **M7)

# ---- Clock control (DS ch. 12) -------------------------------------------------------------------
def stood(at_least, then=None):
    def check(got, n, m, w):
        k = sum(int(x[1], 16) for x in w if x[0] == "k")
        if k < at_least:
            return "the clock of the core stood for %d clocks only" % k
        return then(got) if then else None
    return check


# Nothing but the clock tells how long it was halted: the time stamp counter goes on
TSC = "rdtsc\n movl %eax, %esi\n go\n hlt\n rdtsc\n subl %esi, %eax\n cmpl $3000, %eax\n seta %al\n movzbl %al, %eax\n outl %eax, $0x80"
for pin, kind, extra in (("intr", "halt", "sti\n "), ("nmi", "halt-nmi", ""), ("smi", "halt-smi", "")):
    rule("clock.%s" % kind, "DS 12.1: the core stops, the TSC goes on, %s wakes it" % pin.upper(), "movw $h, 0x15 * 4\n movw $h, 2 * 4\n " + extra + TSC, None, [(pin, 4000, 4 if pin != "intr" else 100)] + [("nmi", 9000, 4)] * (pin == "smi"),     # RSM halts again
         extra="h: iretw", check=stood(1000, lambda got: None if 1 in got else "TSC stood too: %s" % got), seeds=3, limit=0x800)
rule("clock.stop-grant", "DS 12.2: the core stops in stop grant", "rdtsc\n movl %eax, %esi\n go\n movw $200, %cx\n 1: loop 1b\n rdtsc\n subl %esi, %eax\n cmpl $3000, %eax\n seta %al\n movzbl %al, %eax\n outl %eax, $0x80", None,
     [("stpclk", 20, 4000)], check=stood(1000, lambda got: None if 1 in got else "got %s" % got), seeds=3, limit=0x800)
rule("clock.runs", "a program that does not halt is never stopped", "movw $2000, %cx\n 1: loop 1b\n say $1", "1", seeds=2,
     check=lambda got, n, m, w: None if not [x for x in w if x[0] == "k"] else "the clock stood")


def answered(hitm, address=0):
    def then(w):
        q = [x for x in w if x[0] == "q"]
        if not q or int(q[0][3], 16) != hitm:
            return "inquiry answered %s" % q
        if hitm and not [x for x in w if x[0] == "b" and x[1] == "W" and int(x[2], 16) & ~31 == 0xB40]:
            return "no write-back"
        # The line was invalidated, or is shared now: the accesses behind the inquiry go to the bus again
        if hitm and address:
            seen = [x[1] for x in w if x[0] == "b" and int(x[2], 16) & ~31 == 0xB40]
            # After a read inquiry the write goes through (w), after an invalidation the line is filled again (BC)
            if (address == 1 and "w" not in seen) or (address == 2 and seen.count("BC") < 2):
                return "the line stayed in the data cache: %s" % seen
    return then


# Halt and stop grant with a modified line: the core runs again for the inquiry and stands again (DS 12.3)
CACHE_ON = "movl %cr0, %eax\n andl $0x9FFFFFFF, %eax\n movl %eax, %cr0\n movl 0xB40, %eax\n movl $0x55667788, 0xB40\n"
for inv in 0, 1:
    for name, wait, pin in (("halt", "hlt", [("nmi", 9000, 4)]), ("grant", "movw $400, %cx\n 1: loop 1b", [("stpclk", 20, 9000)])):
        for line, hitm in ((0xB40, 1), (0x7000, 0)):
            rule("clock.inquiry.%s.%x.%d" % (name, line, inv), "DS 12.3: stop grant inquire state", BIG + "movl $h, %eax\n" if False else BIG + CACHE_ON +
                 "movw $h, 2 * 4\n go\n " + wait + "\n say 0xB40\n movl $1, 0xB40", None, pin + [("inquiry", 3000, line, inv)], extra=GDT + "h: iretw", flags=0x20, seeds=3, limit=0x800,
                 check=lambda got, n, m, w, hitm=hitm, inv=inv: stood(1000, lambda got: None if 0x55667788 in got else "got %s" % got)(got, n, m, w) or answered(hitm, 1 + inv)(w))
# A slow bus: a line of code that is under way at HLT must end before the clock stops
rule("clock.slow-bus", "A118: nothing is under way when the clock stops", BIG + "movw $h, 2 * 4\n go\n jmp 2f\n .balign 32\n 2: hlt\n say $1", "H 1", [("nmi", 9000, 4)], extra=GDT + "h: iretw",
     latency=(20, 40, 100), flags=0x20, limit=0x800, check=stood(1000))
# FLUSH# writes the line back out of Halt and halts again (DS 12.1); INIT starts the program at `init`
rule("clock.flush", "DS 12.1: FLUSH# in Halt", BIG + CACHE_ON + "movw $h, 2 * 4\n go\n hlt\n say $1", None, [("flush", 3000, 4), ("nmi", 9000, 4)], extra=GDT + "h: iretw",
     flags=0x20, seeds=3, limit=0x800, check=stood(1000, lambda got: None if got.count("H") == 2 and "F" in got and got[-1] == 1 else "got %s" % got))
rule("clock.init", "DS 12.1: INIT wakes the core", BIG + AT_RESET + "go\n hlt\n say $1", None, [("init", 3000, 4)], extra=GDT + "init: movw $0x7000, %sp\n say $9\n done", seeds=3, limit=0x800,
     check=stood(1000, lambda got: None if got[-1] == 9 else "got %s" % got))


def written_back(got, n, m, w):
    bus = [x[1] + " " + x[2] for x in w if x[0] == "b"]
    at = next(i for i, x in enumerate(w) if x[0] == "z")
    before, after = [[(x[1], int(x[2], 16) & ~31) for x in part if x[0] == "b"] for part in (w[:at], w[at:])]
    if ("W", 0xB40) not in before:
        return "no write-back before the acknowledge cycle: %s" % bus
    if ("BC", 0xB40) not in after or not any(k == "BcC" for k, _ in after):
        return "not read again: %s" % bus


rule("flush.caches", "DS 5.22", BIG + """
    movl %cr0, %eax
    andl $0x9FFFFFFF, %eax
    movl %eax, %cr0
    movl 0xB40, %eax
    movl $0x55667788, 0xB40                   # modified
    go
    spin
    say 0xB40""", "F 0x55667788", [("flush", 20, 4)], flags=0x20, extra=GDT, check=written_back)
rule("shutdown.flush", "A79", "movw $h, 8\n" + DOWN % 0x40, "D F x", [("flush", 200, 4), ("nmi", 600, 4)],
     extra=SHORT % 11 + "h: popw %ax\n movzwl %ax, %eax\n outl %eax, $0x80\n done")
rule("shutdown.after-ss", "DS 5.44", "movw $h, 8\n" + (DOWN % 0x40).replace(" x:", " movw %bp, %bp\n movw $0, %cx\n movw %cx, %ss\n x:"), "D x", [("nmi", 200, 4)],
     extra=SHORT % 11 + "h: popw %ax\n movzwl %ax, %eax\n outl %eax, $0x80\n done")
rule("io-trap.wrap", "DS 10.7: 16-bit registers", "movw $0x40, %dx\n movl $0x2FFFF, %edi\n x: insb\n say %edi", "S 0x2FFFF s 0x20000", [("smi", "r", 0x40, 0, 4)],
     latency=(8, 12), smm=MAP + "movl 0x04(%ebx), %eax\n outl %eax, $0x80\n rsm\n")
rule("io-trap.wrap32", "DS 10.7: 32-bit registers", "movw $0x40, %dx\n movl $0xFFFF, %edi\n x: addr32 insb\n say %edi", "S 0xFFFF s 0x10000", [("smi", "r", 0x40, 0, 4)],
     latency=(8, 12), smm=MAP + "movl 0x04(%ebx), %eax\n outl %eax, $0x80\n rsm\n")
pm("rsm.level", "A73", GO32 + "hlt\n", None, pins=[("smi", 20, 4)], limit=0x600, check=lambda got, n, m, w: None if got[:3] == ["S", "s", 13 << 16] else "got %s" % got[:4])
pm("rsm.ldt", "DS table 34", GO32 + "movw $7, %ax\n lsl %eax, %ebx\n say %ebx\n", "S s 0xFF", pins=[("smi", 20, 4)],
   smm=MAP + "movl $((ldt - vectors) + 8) * 0x10000 + 7, 0x6C(%ebx)\n rsm\n")
rule("io-trap.flush", "GUIDE table 8", "x: outb %al, $0x40\n say $1", "F S 0x400002 s 1", [("smi", "w", 0x40, 0, 4), ("flush", "w", 0x40, 0, 4)], latency=(8, 12),
     smm=MAP + "movl 0xA4(%ebx), %eax\n outl %eax, $0x80\n rsm\n")

# ---- Debugging -----------------------------------------------------------------------------------
# The handler of vector 1 writes 1 << 16 | saved IP, then what DR6 has, and clears it. With 0xB10 not 0 it also clears DR7
DEBUG = "movw $hd, 4\n movb $0, 0xB10\n"
HD = """
hd: pushl %eax
    pushw %bp
    movw %sp, %bp
    movzwl 6(%bp), %eax
    orl $0x10000, %eax
    outl %eax, $0x80
    movl %dr6, %eax
    andl $0xE00F, %eax
    outl %eax, $0x80
    xorl %eax, %eax
    movl %eax, %dr6
    cmpb $0, 0xB10
    je 1f
    movl %eax, %dr7
1:  popw %bp
    popl %eax
    iretw
"""


def dr(**regs):
    """DR0 to DR3, then DR7"""
    return "".join("movl $%s, %%eax\n movl %%eax, %%%s\n" % (v if isinstance(v, str) else hex(v), k) for k, v in sorted(regs.items()))


def debug(name, source, code, want, **more):
    rule("debug." + name, source, DEBUG + code + "\n say $0xE", want + " 0xE", extra=HD + more.pop("extra", ""), **more)


def bp(n, rw, length, on=1):
    return on << 2 * n | (length - 1 << 2 | rw) << 16 + 4 * n


D11 = "DS 11.5"
for size, op in (1, "movb %al, {0}"), (2, "movw %ax, {0}"), (4, "movl %eax, {0}"):
    for at in range(0xC02, 0xC0A):
        meets = at < 0xC08 and at + size > 0xC04
        debug("write%d.%x" % (size, at), D11, dr(dr0=0xC04, dr7=bp(0, 1, 4)) + op.format(hex(at)) + "\n y: nop", "1:y 1" if meets else "", seeds=1)
debug("len2", D11, dr(dr1=0xC02, dr7=bp(1, 1, 2)) + "movb %al, 0xC01\n movb %al, 0xC04\n movb %al, 0xC03\n y: nop", "1:y 2")
debug("len.unaligned", "A67: the low bits do not count", dr(dr1=0xC03, dr7=bp(1, 1, 2)) + "movb %al, 0xC04\n movb %al, 0xC02\n y: nop", "1:y 2")
debug("read", D11, dr(dr2=0xC00, dr7=bp(2, 3, 1)) + "movb 0xC00, %al\n y: movb 0xC01, %al\n movb %al, 0xC00\n z: nop", "1:y 4 1:z 4")
debug("read.write-only", D11, dr(dr2=0xC00, dr7=bp(2, 1, 1)) + "movb 0xC00, %al\n incb 0xC00\n z: nop", "1:z 4")
debug("global", D11, dr(dr0=0xC00, dr7=bp(0, 1, 1, 2)) + "movb %al, 0xC00\n z: nop", "1:z 1")
debug("disabled", D11, dr(dr0=0xC00, dr7=bp(0, 1, 1, 0)) + "movb %al, 0xC00\n z: nop", "")
debug("disabled.bit", "DR6: also without enable bits", dr(dr0=0xC00, dr1=0xC00, dr2=0xC08, dr7=bp(0, 1, 1) | bp(1, 1, 1, 0) | bp(2, 1, 1, 0)) + "movb %al, 0xC00\n z: nop", "1:z 3")
debug("two", D11, dr(dr0=0xC00, dr3=0xC01, dr7=bp(0, 1, 1) | bp(3, 1, 1)) + "movw %ax, 0xC00\n z: nop", "1:z 9")
debug("page", D11 + ": over a quadword and a page", dr(dr0=0x1000, dr7=bp(0, 1, 1)) + "movl %eax, 0xFFE\n z: movl %eax, 0xFFC\n nop", "1:z 1")
debug("push", D11, dr(dr0=0x6FFC, dr7=bp(0, 1, 4)) + "pushl %eax\n y: popl %eax\n nop", "1:y 1")
debug("pusha", D11, dr(dr0=0x6FF4, dr7=bp(0, 1, 2)) + "pushaw\n y: popaw", "1:y 1")
debug("rmw", D11, dr(dr0=0xC00, dr7=bp(0, 1, 4)) + "lock\n incl 0xC00\n y: nop", "1:y 1")
debug("le-ge", D11 + ": without effect", dr(dr0=0xC00, dr7=0x300 | bp(0, 1, 4)) + "movl %eax, 0xC00\n y: nop", "1:y 1")
debug("rep", "PRM 11.3.1.4", dr(dr0=0xC04, dr7=bp(0, 1, 4)) + "movw $0xC00, %di\n movw $4, %cx\n cld\n x: rep stosl\n y: nop", "1:x 1")
debug("rep.last", "PRM 11.3.1.4", dr(dr0=0xC0C, dr7=bp(0, 1, 4)) + "movw $0xC00, %di\n movw $4, %cx\n cld\n x: rep stosl\n y: nop", "1:y 1")
debug("tf.rep", "PRM 11.3.1.4", "movw $3, %cx\n movw $0xC00, %di\n pushw $0x100\n popfw\n x: rep stosb\n pushw $0\n y: popfw\n z: nop", "1:x 0x4000 1:x 0x4000 1:x 0x4000 1:y 0x4000 1:z 0x4000".replace(
    "1:x 0x4000 1:x 0x4000 1:x", "1:x 0x4000 1:x 0x4000 1:v"), extra=".set v, y - 2")
debug("tf.data", D11, dr(dr0=0xC00, dr7=bp(0, 1, 1)) + "pushw $0\n pushw $0x100\n popfw\n x: movb %al, 0xC00\n y: popfw\n z: nop", "1:y 0x4001 1:z 0x4000")
debug("ss-shadow", "DS 11.5, A66", dr(dr0=0xC00, dr7=bp(0, 3, 2)) + "movw $0, 0xC00\n x: nop\n movw 0xC00, %ss\n movw $0x7000, %sp\n y: nop", "1:x 1 1:y 1")
debug("lss", "SS shadow: not LSS", "movl $0x7000, 0xC00\n" + dr(dr0=0xC00, dr7=bp(0, 3, 2)) + "lss 0xC00, %sp\n y: nop", "1:y 1")
debug("code", D11, "movb $1, 0xB10\n" + dr(dr0="x", dr7=1) + "nop\n x: movl %eax, %ebx\n nop", "1:x 1")
debug("code.prefix", D11 + ": address of the first prefix", dr(dr0="x + 1", dr7=1) + "x: addr32 movl %eax, %eax\n movb $1, 0xB10\n" + dr(dr0="y", dr7=1) + "nop\n y: rep movsb", "1:y 1")
debug("code.fault-before", "GUIDE table 8", "movb $1, 0xB10\n movw $h, 24\n" + dr(dr0="x", dr7=1) + "x: ud2\n z: nop", "1:x 1 0x66 ", extra="h: say $0x66\n popw %ax\n addw $2, %ax\n pushw %ax\n iretw")
debug("code.ss-shadow", "A66", dr(dr0="x", dr7=1) + "movw $0, %ax\n movw %ax, %ss\n x: movw $0x7000, %sp\n nop", "")
debug("code.after-loop", D11, "movb $1, 0xB10\n movw $50, %cx\n" + dr(dr0="x", dr7=1) + "1: loop 1b\n x: nop", "1:x 1")
debug("code.jump", D11, "movb $1, 0xB10\n" + dr(dr0="x", dr7=1) + "jmp 1f\n y: hlt\n x: nop\n jmp 2f\n 1: jmp x\n 2:", "1:x 1")
IOBP = "movl %cr4, %eax\n orb $8, %al\n movl %eax, %cr4\n"
debug("io.out", "DS table 41: DE", IOBP + dr(dr0=0x42, dr7=bp(0, 2, 1)) + "outb %al, $0x41\n outb %al, $0x42\n y: nop\n inb $0x42, %al\n z: nop", "1:y 1 1:z 1")
debug("io.size", "DS table 41: DE", IOBP + dr(dr0=0x142, dr7=bp(0, 2, 2)) + "movw $0x140, %dx\n outw %ax, %dx\n outl %eax, %dx\n y: nop", "1:y 1")
debug("io.ins", "DS table 41: DE", IOBP + dr(dr0=0x40, dr7=bp(0, 2, 1)) + "movw $0x40, %dx\n movw $0xC00, %di\n movw $2, %cx\n x: rep insb\n y: nop", "1:x 1 1:y 1")
debug("io.not-memory", "DS table 41", IOBP + dr(dr0=0xC00, dr7=bp(0, 2, 1)) + "movb %al, 0xC00\n nop", "")
debug("len.reserved", "A67: LEN = 10b", dr(dr0=0xC00, dr7=bp(0, 1, 3)) + "movb %al, 0xC04\n movb %al, 0xC03\n y: nop", "1:y 1")
debug("code.other-kinds", "DS table 41", dr(dr0="x", dr1="x", dr2="x", dr7=bp(0, 1, 1) | bp(1, 2, 1) | bp(2, 3, 1)) + "nop\n x: nop\n nop", "")
debug("sticky", "DS 11.5: the processor never clears DR6", "movl $0x4008, %eax\n movl %eax, %dr6\n" + dr(dr0=0xC00, dr7=bp(0, 1, 1)) + "movb %al, 0xC00\n y: nop", "1:y 0x4009")
debug("fault-after-data", "GUIDE table 8: no trap for an instruction that faults", dr(dr0=0xC00, dr7=bp(0, 3, 2)) +
      "movw $h, 13 * 4\n movw $0xC00, %si\n movw $0xFFFF, %di\n cld\n x: movsw\n y: nop\n nop", "0x6D", extra="h: say $0x6D\n popw %ax\n popw %bx\n pushw %bx\n pushw $y\n iretw")
debug("fault-after-data-group", "GUIDE table 8", "movl $0x10000, 0xC00\n movw $0, 0xC04\n" + dr(dr0=0xC00, dr7=bp(0, 3, 2)) +
      "movw $h, 13 * 4\n x: ljmpl *0xC00\n y: nop\n nop", "0x6D", extra="h: say $0x6D\n popw %ax\n popw %bx\n pushw %bx\n pushw $y\n iretw")
debug("tf.fault", "GUIDE table 8", "movw $h, 6 * 4\n pushw $0x100\n popfw\n x: ud2\n y: nop\n nop", "0x66", extra="h: say $0x66\n popw %ax\n popw %bx\n popw %cx\n pushw $0\n pushw %bx\n pushw $y\n iretw")
debug("rf", "PRM 11.3.1.1", "movw $h1, 4\n" + dr(dr0="x", dr7=1) + "movw $2, %cx\n 1: nop\n x: incw %bx\n loop 1b", "1 1", extra="""
h1: say $1
    popw %ax
    popw %si
    popw %di
    movzwl %di, %edi
    orl $0x10000, %edi
    pushl %edi
    pushw $0
    pushw %si
    pushw $0
    pushw %ax
    iretl""")
debug("io.no-de", "DS 11.5: needs DE", dr(dr0=0x42, dr7=bp(0, 2, 1)) + "outb %al, $0x42\n inb $0x42, %al\n nop", "")
debug("io.data-kind", "DS table 41", IOBP + dr(dr0=0x40, dr1=0x40, dr2=0x40, dr7=bp(0, 1, 1) | bp(1, 3, 1) | bp(2, 0, 1)) + "outb %al, $0x40\n inb $0x40, %al\n nop", "")
debug("memory.not-io", "DS table 41", dr(dr0=0x40, dr7=bp(0, 3, 1)) + "outb %al, $0x40\n inb $0x40, %al\n nop", "")
debug("gd", D11, "movb $1, 0xB10\n movl $0x2000, %eax\n movl %eax, %dr7\n x: movl %dr0, %ecx\n say %dr7", "1:x 0x2000 0x400")
debug("gd.write", D11, "movb $1, 0xB10\n movl $0x2000, %eax\n movl %eax, %dr7\n x: movl %eax, %dr3\n nop", "1:x 0x2000")
debug("gd.cleared", D11 + ": by any debug exception", dr(dr0=0xC00, dr7=0x2000 | bp(0, 1, 1)) + "movb %al, 0xC00\n y: nop\n movl %dr7, %eax\n outl %eax, $0x80", "1:y 1 0x100401".replace("0x100401", hex(0x400 | bp(0, 1, 1))))
debug("bits", "A68", "movl $0xFFFFFFFF, %eax\n movl %eax, %dr6\n say %dr6\n movl $0, %eax\n movl %eax, %dr6\n say %dr6\n movl $0xD800, %eax\n movl %eax, %dr7\n say %dr7", "0xFFFFEFFF 0xFFFF0FF0 0x400")
debug("dr4.alias", "DS table 41", "movl $0, %eax\n movl %eax, %dr6\n .byte 0x0F, 0x21, 0xE0\n outl %eax, $0x80\n .byte 0x0F, 0x21, 0xE8\n outl %eax, $0x80", "0xFFFF0FF0 0x400")
debug("dr5.de", "DS table 41: exception 6", IOBP + "movw $h, 24\n x: .byte 0x0F, 0x21, 0xE8\n nop", "0x66", extra="h: say $0x66\n popw %ax\n addw $3, %ax\n pushw %ax\n iretw")

# An SMI# that traps an I/O instruction comes before its debug trap (DS 10.8, 10.9)
for again in (0, 1):
    debug("smi-io" + ".again" * again, "DS 10.8", IOBP + dr(dr0=0x40, dr7=bp(0, 2, 1)) + "movb $0, 0xB20\n outb %al, $0x40\n y: nop", "S 5 s 1:y 1", latency=(8, 12),
          pins=[("smi", "w", 0x40, 0, 4)], smm=MAP + "say $5\n" + ("movw $0xFF, (%ebx)\n" if again else "") + "rsm\n",
          check=lambda got, n, m, w, again=again: None if sum(x[:2] == ["o", "40"] for x in w) == 1 + again else "cycles")
debug("smi-io.dr", "DS 10.8: DR6 and DR7 are saved", IOBP + dr(dr0=0x40, dr7=bp(0, 2, 1)) + "outb %al, $0x40\n y: nop\n say %dr7", "S 0x400 0xFFFF0FF0 s 1:y 1 0x20401", latency=(8, 12),
      pins=[("smi", "w", 0x40, 0, 4)], smm="say %dr7\n say %dr6\n movl $0xFFFFFFFF, %eax\n movl %eax, %dr6\n rsm\n") 
rule("smm.no-traps", "DS table 33: TF = 0, DR7 = 400h", DEBUG + dr(dr0=0xC00, dr7=bp(0, 1, 1)) + "go\n movw $400, %cx\n w: loop w\n pushw $0\n popfw\n say $1", "S 5 s 1", [("smi", 20, 4)],
     smm="say $5\n movb %al, 0xC00\n rsm\n", extra=HD)

# ---- x87 errors, FERR# and IGNNE# ----------------------------------------------------------------
UNMASK = "fninit\n movw $0x37B, 0xC00\n fldcw 0xC00\n fldz\n fld1\n"      # ZE
ZERO_DIVIDE = UNMASK + "fdiv %st(1), %st\n"
NE = "movl %cr0, %eax\n orb $0x20, %al\n movl %eax, %cr0\n"
CLEAN = "fninit\n fnstenv 0xC20\n fnsave 0xC40\n"
IGNORE = ("ignne", "start", 0, 0, 100000)
WAITING = ("fwait", "fld1", "fnop", "fldz", "fsts 0xD00", "fildl 0xC00", "fstpt 0xD00", "fistps 0xD00", "fbstp 0xD00", "fldcw 0xC00", "fadd %st(1)",
           "fxam", "fincstp", "ffree %st(3)", "fldenv 0xC20", "frstor 0xC40", "fsin", "fptan",
           # MMX instructions wait too (DS 9.3)
           "emms", "movq %mm0, %mm1", "paddb 0xC00, %mm2", "pmullw %mm1, %mm3", "movd %mm0, 0xD00", "movq %mm3, 0xD00", "movd %eax, %mm4", "movd %mm5, %ebx")
NOT_WAITING = ("fnstsw %ax", "fnstsw 0xD00", "fnstcw 0xD00", "fnstenv 0xD00", "fnsave 0xD00", "fnclex", "fninit")
def waited(got, names, m, w):                           # FLDENV and FRSTOR end the error themselves
    return None if [x for x in got if x != "e"][:3] == [1, "E", 2] else "got %s" % got


for i, op in enumerate(WAITING):
    # The integer instructions behind the error run; the next x87 instruction makes FERR# fall and waits
    rule("ferr.wait.%s" % op.replace(" ", "-"), "DS 5.21, 5.27", CLEAN + ZERO_DIVIDE + "say $1\n go\n %s\n say $2" % op, None, [("ignne", 90, 9000)], seeds=2, limit=0x200,
         check=waited)
    rule("ferr.ignored.%s" % op.replace(" ", "-"), "DS 5.27: IGNNE# is low", CLEAN + ZERO_DIVIDE + "say $1\n %s\n say $2" % op, None, [IGNORE], seeds=2, limit=0x200,
         check=waited)
    rule("ferr.exception.%s" % op.replace(" ", "-"), "DS 9.1: CR0.NE = 1, whatever IGNNE# is", "movw $h, 16 * 4\n" + CLEAN + NE + ZERO_DIVIDE + "say $1\n x: %s\n say $2" % op, "1 E 16:x e",
         [IGNORE] * (i & 1), seeds=2, limit=0x200, extra=".org 0x9400\n h: pushl %eax\n pushw %bp\n movw %sp, %bp\n movzwl 6(%bp), %eax\n orl $0x100000, %eax\n outl %eax, $0x80\n fnclex\n done")
for op in NOT_WAITING:
    rule("ferr.none.%s" % op.replace(" ", "-"), "DS 5.21: these do not wait", ZERO_DIVIDE + "%s\n movw $100, %%cx\n 1: loop 1b\n say $2" % op, "2", seeds=2)
rule("ferr.frozen", "DS 5.27", ZERO_DIVIDE + "say $1\n fwait\n say $2", "1 E hang", seeds=0, limit=0x100)
rule("ferr.integer", "DS 5.21: other instructions do not wait", ZERO_DIVIDE + "say $1\n movw $300, %cx\n 1: loop 1b\n say $2", "1 2")
rule("ferr.masked", "PRM ch. 16", "fninit\n fldz\n fld1\n fdiv %st(1), %st\n fwait\n say $1\n fnstsw %ax\n movzwl %ax, %eax\n outl %eax, $0x80", "1 0x3004")
for name, op in (("fnclex", "fnclex"), ("fninit", "fninit"), ("fnsave", "fnsave 0xD00"), ("fnstenv", "fnstenv 0xD00"), ("fldenv", "fldenv 0xC20"), ("frstor", "frstor 0xC40"),
                 ("fldcw", "fldcw 0xC02")):
    rule("ferr.ends.%s" % name, "DS 5.21", CLEAN + "movw $0x37F, 0xC02\n" + ZERO_DIVIDE + "fwait\n say $1\n %s\n say $2\n fwait\n say $3" % op, "E 1 e 2 3", [IGNORE])
rule("ferr.stays", "DS 5.21: another exception is masked", "movw $0x37A, 0xC02\n" + ZERO_DIVIDE + "fwait\n fldcw 0xC02\n say $1\n fld1\n say $2\n fnclex", "E 1 2 e", [IGNORE])
rule("ferr.fldcw", "PRM ch. 16: FLDCW unmasks an exception that has been", "movw $0x37B, 0xC02\n fninit\n fldz\n fld1\n fdiv %st(1), %st\n fldcw 0xC02\n say $1\n fwait\n say $2\n fnclex", "1 E 2 e", [IGNORE])
rule("ferr.fldenv", "PRM ch. 16: so does FLDENV", "fninit\n fldz\n fld1\n fdiv %st(1), %st\n fnstenv 0xC20\n movw $0x37B, 0xC20\n fnclex\n fldenv 0xC20\n say $1\n fld1\n say $2\n fnclex", "1 E 2 e", [IGNORE])
rule("ferr.cancelled", "DS 5.21: FERR# does not follow an FLDCW behind a fault", "movw $h, 13 * 4\n movw $0x37F, 0xC02\n movl $0x3FF, %ebx\n" + ZERO_DIVIDE +
     "fwait\n movw $300, %cx\n 1: loop 1b\n say $1\n" + "imull $3, %ebx, %ebx\n" * 6 + "movl 0x9ED7(%bx), %eax\n fldcw 0xC02\n say $2", "E 1 13", [IGNORE], extra="h: say $13\n done")
for i, setup in enumerate(("", "flds 0xC02\n fstp %st(0)\n")):
    rule("ferr.fldcw-fault.%d" % i, "DS 5.21: FERR# does not follow an FLDCW that faults", "movw $h, 13 * 4\n movl $0x037F037F, 0xC02\n" + ZERO_DIVIDE + "fwait\n" + setup + "say $1\n fldcw 0xFFFF\n say $2",
         "E 1 13", [IGNORE], extra="h: say $13\n done")
for load, save in ("fldenv 0xC20", "fnstenv 0xC20"), ("frstor 0xC40", "fnsave 0xC40"):
    for op in "fwait", "fld1", "fstps 0xD00":
        for ne in ("", NE):
            # The error comes with the image, and the next instruction has to see it
            rule("ferr.%s-next.%s%s" % (load.split()[0], op.split()[0], ".ne" if ne else ""), "PRM ch. 16", "movw $h, 16 * 4\n" + ne + "fninit\n fldz\n fld1\n fdiv %st(1), %st\n " + save +
                 "\n movw $0x37B, " + save.split()[1] + "\n fninit\n " + load + "\n x: " + op + "\n fnclex\n say $1", "E 16 e" if ne else "E e 1", [IGNORE], extra="h: say $16\n fnclex\n done")
for op in "fnclex", "fninit", "fnstenv 0xD00", "fnsave 0xD00":
    for n in range(4):
        rule("ferr.cleared.%s.%d" % (op.split()[0], n), "DS 5.21: no error is left at the waiting instruction", ZERO_DIVIDE + "%s\n" % op + "nop\n" * n + "fwait\n fld1\n say $1", "1", seeds=2)
rule("ferr.again", "DS 5.21", ZERO_DIVIDE + "fwait\n fnclex\n say $1\n fdiv %st(1), %st\n say $2\n fwait\n fnclex\n say $3", "E e 1 2 E e 3", [IGNORE])
# What ends the wait
HANDLER = "h: pushl %eax\n pushw %bp\n movw %sp, %bp\n movzwl 6(%bp), %eax\n outl %eax, $0x80\n popw %bp\n popl %eax\n fnclex\n iretw"
rule("ferr.intr", "DS 5.27: INTR", "movw $h, 0x15 * 4\n sti\n" + ZERO_DIVIDE + "go\n w: fwait\n say $1", "E A w e 1", [("intr", 90, 9000)], extra=HANDLER)
rule("ferr.nmi", "DS 5.27: NMI", "movw $h, 2 * 4\n" + ZERO_DIVIDE + "go\n w: fld1\n say $1", "E w e 1", [("nmi", 90, 4)], extra=HANDLER)
rule("ferr.masked-intr", "PRM: IF = 0", ZERO_DIVIDE + "go\n w: fld1\n say $1", "E 1", [("intr", 90, 9000), ("ignne", 400, 9000)])
rule("ferr.smi", "DS 5.27: SMI#", ZERO_DIVIDE + "go\n w: fld1\n say $1", None, [("smi", 90, 4)], smm="say $5\n fnclex\n say $6\n rsm\n",
     check=lambda got, n, m, w: None if got == ["E", "S", 5, "e", 6, "s", 1] else "got %s" % got)
rule("ferr.smi-back", "DS 5.27: after RSM the instruction waits again", ZERO_DIVIDE + "go\n w: fld1\n say $1", "E S 5 s 1", [("smi", 90, 4), ("ignne", 1500, 9000)], smm="say $5\n rsm\n")
rule("ferr.init", "DS 5.27, 7.4: INIT, which keeps the x87 registers", BIG + AT_RESET + ZERO_DIVIDE + "go\n fwait\n say $1", "E 0xB084 0x37B e 9", [("init", 90, 4)],
     extra=GDT + "init: movw $0x7000, %sp\n fnstsw 0xD00\n fnstcw 0xD04\n movzwl 0xD00, %eax\n outl %eax, $0x80\n movzwl 0xD04, %eax\n outl %eax, $0x80\n fnclex\n say $9\n done")
rule("ferr.flush", "DS 5.22: FLUSH# in the wait", ZERO_DIVIDE + "go\n fwait\n say $1", "E F 1", [("flush", 90, 4), ("ignne", 600, 9000)])
rule("ferr.stpclk", "DS 12.2: STPCLK# in the wait", ZERO_DIVIDE + "go\n fwait\n say $1", "E G 1", [("stpclk", 90, 60), ("ignne", 600, 9000)])
rule("ferr.wrong-way", "DS 5.21: an instruction that is not reached does nothing", ZERO_DIVIDE + "movw $40, %cx\n 1: decw %cx\n jz 2f\n jmp 1b\n fwait\n 2: say $1\n fnclex", "1")
VECTOR = "h: say $%d\n done"
rule("mf.before-gp", "A92", "movw $h, 16 * 4\n movw $g, 13 * 4\n" + NE + ZERO_DIVIDE + "fldl 0xFFFC\n say $1", "E 16", extra="h: say $16\n done\n g: say $13\n done")
# Exception 7: MP is 2, EM 4 and TS 8 in CR0; each with an x87 instruction and WAIT
for bits in range(8):
    for op in ("fwait", "fld1", "fnstsw %ax", "fninit"):
        cr0 = bits << 1
        missing = (cr0 & 0xA) == 0xA if op == "fwait" else cr0 & 0xC
        rule("nm.%x.%s" % (cr0, op.split()[0]), "PRM: CR0.MP, EM and TS", "movw $h, 7 * 4\n movl %%cr0, %%eax\n orb $%d, %%al\n movl %%eax, %%cr0\n %s\n say $1" % (cr0, op), "7" if missing else "1",
             seeds=1, extra=VECTOR % 7)
rule("nm.first", "PRM: exception 7 comes before 16", "movw $h, 7 * 4\n" + NE + ZERO_DIVIDE + "movl %cr0, %eax\n orb $4, %al\n movl %eax, %cr0\n fld1\n say $1", "7", extra=VECTOR % 7)
# Encodings that the data sheet does not list
UNLISTED = ("d9d1", "d9d8", "d9e2", "d9e7", "d9ef", "dac0", "dae8", "daea", "dbc0", "dbe5", "dbe8", "dbf0", "dcd0", "dcd8", "ddc8", "ddf0", "ddff", "ded0", "ded8",
            "deda", "dfc0", "dfc8", "dfd0", "dfd8", "dfe1", "dfe8", "dff0", "d90e000c", "db0e000c", "db26000c", "db36000c", "dd0e000c", "dd2e000c", "df0e000c")
for b in UNLISTED:
    rule("esc.invalid.%s" % b, "DS table 11, A93", "movw $h, 6 * 4\n .byte %s\n say $1" % ", ".join("0x" + b[i:i + 2] for i in range(0, len(b), 2)), "6", seeds=0, extra=VECTOR % 6)
# FENI, FDISI and FSETPM: no operation, no wait, but exception 7 as for all of them. Real software runs FSETPM
for b in "e0", "e1", "e4":
    rule("esc.nop.db%s" % b, "PRM: 8087 and 287 instructions that later processors ignore; A93", "movw $h, 6 * 4\n fninit\n fld1\n x: fld1\n .byte 0xDB, 0x%s\n fnstenv 0xC20\n movzwl 0xC22, %%eax\n outl %%eax, $0x80\n movzwl 0xC26, %%eax\n outl %%eax, $0x80" % b,
         None, extra=VECTOR % 6, seeds=1, check=lambda got, n, m, w: None if got == [0x3000, n["x"] & 0xFFFF] else "got %s" % got)
    rule("esc.nop-nowait.db%s" % b, "PRM: no wait for a pending exception", NE + "movw $h, 16 * 4\n " + ZERO_DIVIDE + ".byte 0xDB, 0x%s\n say $1" % b, "1", extra=VECTOR % 16, seeds=1)
    rule("esc.nop-em.db%s" % b, "PRM: CR0.EM", "movw $h, 7 * 4\n movl %%cr0, %%eax\n orb $4, %%al\n movl %%eax, %%cr0\n .byte 0xDB, 0x%s\n say $1" % b, "7", extra=VECTOR % 7, seeds=1)
OTHERS = "movw $u, 6 * 4\n movw $h, 7 * 4\n movw $e, 16 * 4\n"
rule("esc.invalid-after-7", "PRM ch. 14", OTHERS + "movl %cr0, %eax\n orb $4, %al\n movl %eax, %cr0\n .byte 0xDF, 0xE1\n say $1", "7", extra="u: say $6\n done\n e: say $16\n done\n" + VECTOR % 7)
rule("esc.invalid-after-16", "PRM ch. 14", OTHERS + NE + ZERO_DIVIDE + ".byte 0xDF, 0xE1\n say $1", "E 16", extra="u: say $6\n done\n e: say $16\n done\n" + VECTOR % 7)
# Registers after RESET, and the four formats of the environment
WORDS = "movw $0xC20, %%si\n movw $%d, %%cx\n 1: movzwl (%%si), %%eax\n outl %%eax, $0x80\n addw $2, %%si\n loop 1b\n"
rule("reset", "DS table 26", "data32 fnstenv 0xC20\n" + WORDS % 14, "0x40 0xFFFF 0 0xFFFF 0x5555 0xFFFF 0 0xFFFF 0 0 0 0xFFFF 0 0", seeds=1)
SEGMENTS = "fninit\n movw $0x9230, %ax\n movw %ax, %es\n ljmp $0x700, $1f - 0x7000\n 1: x: fildl %es:0x1234\n"
rule("env.real16", "PRM ch. 15", SEGMENTS + "fnstenv 0xC20\n" + WORDS % 7, None, check=lambda got, n, m, w: None if got ==
     [0x37F, 0x3800, 0x3FFF, n["x"] & 0xFFFF, (n["x"] >> 16) << 12 | 0x306, 0x3534, 0x9000] else "got %s" % [x if isinstance(x, str) else "%x" % x for x in got])
rule("env.real32", "PRM ch. 15", SEGMENTS + "data32 fnstenv 0xC20\n" + WORDS % 14, None, check=lambda got, n, m, w: None if got ==
     [0x37F, 0xFFFF, 0x3800, 0xFFFF, 0x3FFF, 0xFFFF, n["x"] & 0xFFFF, 0xFFFF, 0x306, 0, 0x3534, 0xFFFF, 0x9000, 0] else "got %s" % [x if isinstance(x, str) else "%x" % x for x in got])
rule("env.real-load", "PRM ch. 15: what one format has saved the other shows", SEGMENTS + "fnstenv 0xC80\n fninit\n fldenv 0xC80\n data32 fnstenv 0xCA0\n fninit\n data32 fldenv 0xCA0\n fnstenv 0xC20\n" + WORDS % 7, None,
     check=lambda got, n, m, w: None if got == [0x37F, 0x3800, 0x3FFF, n["x"] & 0xFFFF, 0x306, 0x3534, 0x9000] else "got %s" % [x if isinstance(x, str) else "%x" % x for x in got])
rule("env.real-high", "PRM ch. 15: linear addresses of 32 bits", "fninit\n data32 fldenv img\n data32 fnstenv 0xC20\n" + WORDS % 14, "0x37F 0xFFFF 0 0xFFFF 0xFFFF 0xFFFF 0x1234 0xFFFF 0xD306 0xABC 0x5678 0xFFFF 0x6000 0x987",
     extra=".org 0x9800\n img: .long 0x037F, 0, 0xFFFF, 0x1234, 0x0ABCD306, 0x5678, 0x09876000")
for op in ("fld1", "fptan", "fxtract", "fsincos", "fsin", "fadd %st(1)", "fxch", "fldt src", "fbld src", "fstpt 0xD00", "fbstp 0xD00", "fstps 0xD00", "fistps 0xD00", "fnop", "ffree %st(3)", "ftst", "fcompp"):
    address = 0 if len(op.split()) < 2 or op.split()[1][0] == "%" else "src" if "src" in op else 0xD00
    rule("env.pointer.%s" % op.split()[0], "PRM ch. 15", "fninit\n fld1\n fld1\n x: %s\n fnstenv 0xC20\n movzwl 0xC26, %%eax\n outl %%eax, $0x80\n movzwl 0xC2A, %%eax\n outl %%eax, $0x80" % op,
         None, extra=".org 0x9800\n src: .fill 10, 1, 0", check=lambda got, n, m, w, a=address: None if got == [n["x"], n.get(a, a)] else "got %s" % got, seeds=1)
# A store to code that is already in the pipeline, for each kind of store
for op, load, n in (("fsts", "flds", 4), ("fstl", "fldl", 8), ("fstpt", "fldt", 10), ("fistpl", "fildl", 4), ("fistpll", "fildll", 8), ("fbstp", "fbld", 10), ("fists", "filds", 2),
                    ("fnstenv", None, 14), ("fnsave", None, 94)):
    new = b"\x42" * 8 + b"\x04\x00" if op == "fbstp" else b"\x42" * n        # INC DX; as packed digits, and then ADD AL, 0
    if load:
        code = "%s src\n xorw %%dx, %%dx\n %s t\n t: .fill %d, 1, 0x90\n movzwl %%dx, %%eax\n outl %%eax, $0x80\n" % (load, op, n)
        want = hex(n if op != "fbstp" else 8)
        extra = ".org 0x9400\n src: .byte %s" % ", ".join("0x%02x" % b for b in new)
        rule("smc." + op, "DS 8.10: a store to code", "fninit\n" + code, want, extra=extra, seeds=3)
    else:                                               # what it writes begins with 7F 03: JNLE +3
        rule("smc." + op, "DS 8.10: a store to code", "fninit\n cmpw %%ax, %%ax\n jmp 1f\n 1: %s t\n t: jmp 3f\n .fill %d, 1, 0x90\n 3: say $1" % (op, n), None, seeds=3, extra="movw $1, %ax",
             check=lambda got, n, m, w: None if 1 not in got[:1] else "ran the old code", limit=0x40)
# An access that faults only at its end: no byte and no x87 register has changed
def untouched(got, names, m, w):
    if got[:1] != [13 << 16 | names["x"]]:
        return "got %s" % got
    if m[0xFF00:0x10000] != b"\x5A" * 256:
        return "memory at the operand has changed"
    return None if m[0xC20:0xC90] == m[0xCA0:0xD10] else "x87 registers have changed: %s, %s" % (m[0xC20:0xC90].hex(), m[0xCA0:0xD10].hex())


for op, size in (("fnstenv", 14), ("data32 fnstenv", 28), ("fnsave", 94), ("data32 fnsave", 108), ("fldenv", 14), ("data32 fldenv", 28), ("frstor", 94), ("data32 frstor", 108),
                 ("fstpt", 10), ("fldt", 10), ("fbstp", 10), ("fbld", 10), ("fstpl", 8), ("fstl", 8), ("fldl", 8), ("fistpll", 8), ("fildll", 8), ("fsts", 4), ("fadds", 4), ("fnstcw", 2), ("fldcw", 2), ("fnstsw", 2)):
    for over in sorted({1, max(size - 8, 1), max(size - 4, 1), size - 1, size // 2, 8 if size > 80 else 1, 40 if size > 80 else 1}):
        rule("fpu.fault.%s.%d" % (op.replace(" ", "-"), over), "PRM: a fault can be repeated", "movw $h, 13 * 4\n movw $0xFF00, %%di\n movw $64, %%cx\n movl $0x5A5A5A5A, %%eax\n cld\n rep stosl\n"
             "movw $0xB7F, 0xC00\n fninit\n fldcw 0xC00\n fld1\n fldpi\n fldz\n fdivr %%st(1), %%st\n fnsave 0xC20\n frstor 0xC20\n x: %s 0x%x\n say $1" % (op, 0x10000 - size + over), None,
             extra="h: popw %ax\n movzwl %ax, %eax\n orl $0xD0000, %eax\n outl %eax, $0x80\n fnsave 0xCA0\n done", seeds=1, check=untouched)
# A load that missed the caches and has let another one pass ends while the unit's window is full
for n in range(4, 13):
    rule("fpu.full.%d" % n, "24 operations, a window of eight", "movl %cr0, %eax\n andl $0x9FFFFFFF, %eax\n movl %eax, %cr0\n movl 0xD20, %ebx\n fninit\n fld1\n" + "fcos\n" * n + "fldl src\n movl 0xD20, %ebx\n fstpl 0xD00\n movl 0xD00, %eax\n outl %eax, $0x80\n movl 0xD04, %eax\n outl %eax, $0x80",
         "0x89ABCDE%X 0x4012345%X" % (n, n), extra=".org 0x9800\n src: .long 0x89ABCDE%X, 0x4012345%X" % (n, n))      # not what the one before has left
# Data breakpoints look at all bytes of an operand
for op, a in (("fldl 0xD00", 0xD04), ("fstl 0xD00", 0xD04), ("fldt 0xD00", 0xD08), ("fstpt 0xD00", 0xD08), ("fnstenv 0xD00", 0xD0C), ("fsts 0xD00", 0xD00), ("fldt 0xD00", 0xD00)):
    rule("db.%s.%x" % (op.split()[0], a), "PRM ch. 12", DEBUG + "fninit\n fldz\n" + dr(dr0=a, dr7=bp(0, 3, 0)) + "x: %s\n y: say $1" % op, None, extra=HD,
         check=lambda got, n, m, w: None if 0x10000 | n["y"] in got[:3] else "got %s" % got)

# ---- MMX -------------------------------------------------------------------------------------
# What the instructions compute, and the state they leave, is compared with the host (test_x87.py --mmx)
MMX = ("emms", "movq %mm1, %mm2", "movq 0xC00, %mm1", "movq %mm1, 0xD00", "movd %eax, %mm1", "movd %mm1, %eax", "movd 0xC00, %mm1", "movd %mm1, 0xD00",
       "paddb %mm1, %mm2", "paddb 0xC00, %mm2", "psllw $3, %mm1", "pmaddwd %mm3, %mm4", "punpcklbw 0xC00, %mm5")
for bits, want in (2, "6"), (4, "7"), (6, "6"):                 # CR0.EM, TS, both
    for i, op in enumerate(MMX):
        rule("mmx.cr0-%x.%d" % (bits << 1, i), "PRM: exception 6 with CR0.EM, else 7 with CR0.TS", "movw $u, 6 * 4\n movw $h, 7 * 4\n movl %%cr0, %%eax\n orb $%d, %%al\n movl %%eax, %%cr0\n %s\n say $1" % (bits << 1, op),
             want, seeds=1, extra="u: say $6\n done\n" + VECTOR % 7)
rule("mmx.ts-before-error", "PRM: exception 7 comes before 16", "movw $h, 7 * 4\n" + NE + ZERO_DIVIDE + "movl %cr0, %eax\n orb $8, %al\n movl %eax, %cr0\n movq %mm0, %mm1\n say $1", "7", extra=VECTOR % 7)
# What the data sheet does not list: shifts with another reg field or a memory operand, PSRAQ (C5)
for b in ("0f71c001", "0f71d801", "0f71f801", "0f72c001", "0f73e001", "0f73c001", "0f7116000c01", "0f7236000c01", "0fe3c1", "0fd4c1", "0ffbc1"):
    code = ", ".join("0x" + b[i:i + 2] for i in range(0, len(b), 2))
    rule("mmx.invalid.%s" % b, "DS table 12, C5", "movw $h, 6 * 4\n .byte %s\n say $1" % code, "6", seeds=1, extra=VECTOR % 6)
    rule("mmx.invalid-ts.%s" % b, "PRM: an invalid opcode is found before CR0.TS", "movw $u, 6 * 4\n movw $h, 7 * 4\n movl %%cr0, %%eax\n orb $8, %%al\n movl %%eax, %%cr0\n .byte %s\n say $1" % code,
         "6", seeds=1, extra="u: say $6\n done\n" + VECTOR % 7)
for i, op in enumerate(("paddb %mm1, %mm2", "movq 0xC00, %mm1", "movq %mm1, 0xD00", "emms")):
    rule("mmx.lock.%d" % i, "PRM: LOCK", "movw $h, 6 * 4\n .byte 0xF0\n %s\n say $1" % op, "6", seeds=1, extra=VECTOR % 6)
# RESET clears the registers (DS table 26); EMMS leaves all empty and TOS 0 (DS 9.3, PRM)
rule("mmx.reset", "DS table 26", "movq %mm3, 0xD00\n say 0xD00\n say 0xD04", "0 0", seeds=1)
rule("mmx.emms", "PRM: EMMS", "fninit\n fld1\n fld1\n emms\n fnstenv 0xC20\n movzwl 0xC22, %eax\n andl $0x3800, %eax\n outl %eax, $0x80\n movzwl 0xC24, %eax\n outl %eax, $0x80", "0 0xFFFF")
rule("mmx.tags", "DS 9.3, PRM: TOS 0 and all registers valid", "fninit\n fld1\n movq %mm2, %mm2\n fnstenv 0xC20\n movzwl 0xC22, %eax\n andl $0x3800, %eax\n outl %eax, $0x80\n movzwl 0xC24, %eax\n testw $0x5555, %ax\n setz %al\n movzbl %al, %eax\n outl %eax, $0x80\n fld1\n fnstsw %ax\n andl $0x241, %eax\n outl %eax, $0x80",
     None, check=lambda got, n, m, w: None if got[0] == 0 and got[2] == 0x241 else "got %s" % got)
# x87 instructions on a way that was predicted wrongly are taken back before MMX reads the registers
for n in (1, 3, 6):
    for i, op in enumerate(("fld1", "fldpi\n fsqrt\n fld1")):
        rule("mmx.wrong-way.%d.%d" % (n, i), "registers are shared (DS 9.3)", "fninit\n movq src, %mm7\n movq src, %mm0\n movq src, %mm5\n emms\n movw $20, %cx\n 1: " + (op + "\n") * n + " fstp %st(0)\n" * n * (1 + i) +
             " decw %cx\n jz 2f\n jmp 1b\n " + (op + "\n") * n + " 2: emms\n movw $20, %cx\n 3: fldz\n fstp %st(0)\n decw %cx\n jnz 3b\n" +
             " movw $1, %cx\n decw %cx\n jz 4f\n" + (op + "\n") * n + " 4: movq %mm7, 0xD00\n movq %mm0, 0xD08\n movq %mm5, 0xD10\n say 0xD00\n say 0xD0C\n say 0xD10", None, seeds=20,
             extra=".org 0x9800\n src: .long 0x11223344, 0x55667788", check=lambda got, n, m, w: None if len(got) == 3 else "got %s" % got)
# The same, when the branch retires late, behind stores that wait for the bus: the MMX instruction on the right
# path is then in the decoders in the clock in which the x87 instructions behind the branch are discarded
for n in range(8):
    stores = "".join(" movl %%eax, 0x%x\n" % (0x5000 + 0x40 * i) for i in range(n))
    rule("mmx.kill.%d" % n, "registers are shared (DS 9.3)", "fninit\n movq src, %mm7\n movw $40, %cx\n xorw %dx, %dx\n 1:" + stores +
         " testw %dx, %dx\n jz 2f\n fld1\n fld1\n fld1\n 2: movq %mm7, %mm1\n movq %mm1, 0xD00\n movl 0xD00, %eax\n cmpl $0x11223344, %eax\n jne 3f\n"
         " movw $8, %si\n 4: decw %si\n jnz 4b\n decw %cx\n jnz 1b\n 3: say 0xD00\n say 0xD04", "0x11223344 0x55667788", seeds=12,
         extra=".org 0x9800\n src: .long 0x11223344, 0x55667788", limit=0x10000)
rule("mmx.init", "DS 7.4: INIT keeps the MMX registers", BIG + AT_RESET + "movl $0x5AC3, %eax\n movd %eax, %mm6\n go\n spin\n say $1", "0x5AC3 9", [("init", 90, 4)],
     extra=GDT + "init: movw $0x7000, %sp\n movd %mm6, %eax\n outl %eax, $0x80\n say $9\n done")
# A store to code that is already in the pipeline
rule("smc.movq", "DS 8.10: a store to code", "movq src, %mm0\n xorw %dx, %dx\n movq %mm0, t\n t: .fill 8, 1, 0x90\n movzwl %dx, %eax\n outl %eax, $0x80\n", "8", extra=".org 0x9400\n src: .fill 8, 1, 0x42", seeds=3)
rule("smc.movd", "DS 8.10: a store to code", "movd src, %mm0\n xorw %dx, %dx\n movd %mm0, t\n t: .fill 4, 1, 0x90\n movzwl %dx, %eax\n outl %eax, $0x80\n", "4", extra=".org 0x9400\n src: .fill 4, 1, 0x42", seeds=3)
# An access that faults only at its end: no byte, register or tag has changed
for k, (op, size) in enumerate((("movq %mm1, 0x{:x}", 8), ("movq 0x{:x}, %mm1", 8), ("movd %mm1, 0x{:x}", 4), ("movd 0x{:x}, %mm1", 4), ("paddb 0x{:x}, %mm1", 8),
                                ("punpcklbw 0x{:x}, %mm1", 4), ("punpckhbw 0x{:x}, %mm1", 8))):
    for over in sorted({1, size - 1, size // 2}):
        rule("mmx.fault.%d.%d" % (k, over), "PRM: a fault can be repeated", "movw $h, 13 * 4\n movw $0xFF00, %%di\n movw $64, %%cx\n movl $0x5A5A5A5A, %%eax\n cld\n rep stosl\n"
             "fninit\n fld1\n fldpi\n fldz\n fnsave 0xC20\n frstor 0xC20\n x: %s\n say $1" % op.format(0x10000 - size + over), None,
             extra="h: popw %ax\n movzwl %ax, %eax\n orl $0xD0000, %eax\n outl %eax, $0x80\n fnsave 0xCA0\n done", seeds=1, check=untouched)
# PUNPCKL reads four bytes only, so it may end at the limit
rule("mmx.punpckl-limit", "OPT table 7: mem32", "movw $h, 13 * 4\n punpcklbw 0xFFFC, %mm1\n punpcklwd 0xFFFC, %mm1\n punpckldq 0xFFFC, %mm1\n say $1", "1", seeds=1, extra=VECTOR % 13)
for op, a in (("movq 0xD00, %mm0", 0xD04), ("movq %mm0, 0xD00", 0xD07), ("movd 0xD00, %mm0", 0xD02)):
    rule("db.%s.%x" % (op.split()[0], a), "PRM ch. 12", DEBUG + "fninit\n" + dr(dr0=a, dr7=bp(0, 3, 0)) + "x: %s\n y: say $1" % op, None, extra=HD,
         check=lambda got, n, m, w: None if 0x10000 | n["y"] in got[:3] else "got %s" % got)

# ---- CPUID, model-specific registers -------------------------------------------------------------
NAME = (b"AMD-K6tm w/ multimedia extensions", b"AMD-K6(tm) 3D processor", b"AMD-K6(tm)-2 Processor")[GEN].ljust(48, b"\0")
CPUID = {0: (1, 0x68747541, 0x444D4163, 0x69746E65), 1: (SIGNATURE, 0, 0, (0x008001BF, 0x008001BF, 0x008021BF)[GEN]), 0x80000000: (0x80000005, 0, 0, 0), 0x80000001: (SIGNATURE + 0x100, 0, 0, (0x008005BF, 0x808009BF, 0x808029BF)[GEN]),
         0x80000005: (0, 0x02800140, 0x20020220, 0x20020220), 2: (0, 0, 0, 0), 0x80000006: (0, 0, 0, 0)}
for i in range(3):
    CPUID[0x80000002 + i] = struct.unpack("<4I", NAME[16 * i:16 * i + 16])
for n, want in CPUID.items():
    rule("cpuid.%x" % n, "ID table 19, A77", "movl $%d, %%eax\n movl $-1, %%ebx\n cpuid\n outl %%eax, $0x80\n say %%ebx\n say %%ecx\n say %%edx" % n, [hex(x) for x in want], seeds=1)
rule("cpuid.id-flag", "PRM: bit ID can change", "pushfl\n popl %eax\n xorl $0x200000, %eax\n pushl %eax\n popfl\n pushfl\n popl %ebx\n andl $0x200000, %ebx\n say %ebx", "0x200000")
for name, n, write, read in (("mcar", 0, (0x12345678, 0x9ABCDEF0), (0x12345678, 0x9ABCDEF0)), ("mctr", 1, (0xFFFFFFFF, 0xFFFFFFFF), (0x1F, 0)),
                             ("tr12", 14, (0xFFFFFFFF, 0xFFFFFFFF), (8, 0)), ("whcr", 0xC0000082, (0xFFFFFFFF, 0xFFFFFFFF), (0xFFC10000 if GEN == 2 else 0x1FF, 0))):
    rule("msr." + name, "DS table 5, A76", "msr %d\n movl $%d, %%eax\n movl $%d, %%edx\n wrmsr\n movl $0, %%eax\n movl $-2, %%edx\n rdmsr\n outl %%eax, $0x80\n say %%edx" % ((n,) + write), [hex(x) for x in read], seeds=1)
rule("msr.tsc", "DS table 5", "msr 0x10\n movl $0xFFFFFFF0, %eax\n movl $6, %edx\n wrmsr\n movw $50, %cx\n 1: loop 1b\n rdtsc\n movl %eax, %ebx\n say %edx\n msr 0x10\n rdmsr\n subl %ebx, %eax\n seta %al\n movzbl %al, %eax\n outl %eax, $0x80\n say %edx", "7 1 7", seeds=1)
for what, op in ("rdmsr", "rdmsr"), ("wrmsr", "wrmsr"):
    for n in (2, 13, 15, 17, *((0xC0000080, 0xC0000081) if GEN == 0 else ()), 0xC0000083, 0xC0000084, 0xC0000086, 0xC0000089, *((0xC0000085, 0xC0000087, 0xC0000088) if GEN < 2 else ())):
        rule("msr.%s-%x" % (what, n), "DS table 5: exception 13", "movw $h, 13 * 4\n msr %d\n x: %s\n say $1" % (n, op), "x", seeds=1, extra="h: popw %ax\n movzwl %ax, %eax\n outl %eax, $0x80\n done")

def main():
    verbose = "-v" in sys.argv
    names = [a for a in sys.argv[2:] if a[0] != "-"]
    rules = [r for r in RULES if not names or r["name"] in names or any(n[-1] == "*" and r["name"].startswith(n[:-1]) for n in names)]
    with tempfile.TemporaryDirectory() as work, ThreadPoolExecutor(4) as pool:
        built = list(pool.map(lambda x: build(work, *x), enumerate(rules)))
        runs = []
        for i, r in enumerate(rules):
            if r["latency"]:
                runs += [(i, IDEAL | n << 16, 1) for n in r["latency"]]
            else:
                runs += [(i, IDEAL, 1)] + [(i, 0, s) for s in range(1, r["seeds"] + 1)]
        parts = [runs[i::4] for i in range(4)]
        done = list(pool.map(lambda p: simulate([text(rules[i], built[i][0], f, s) for i, f, s in p])[0] if p else [], parts))
    wrong = {}
    for part, results in zip(parts, done):
        for (i, flags, seed), lines in zip(part, results):
            r, (image, labels) = rules[i], built[i]
            got, message = seen(lines), None
            if r["want"] is not None and got != resolve(r["want"], labels):
                show = lambda x: " ".join("%x" % t if isinstance(t, int) else t for t in x)
                message = "want %s, got %s" % (show(resolve(r["want"], labels)), show(got))
            if not message and r["check"]:
                message = r["check"](got, labels, memory(image, lines), lines)
            if message and i not in wrong:
                wrong[i] = "%s (flags %x, seed %d): %s <%s>" % (r["name"], flags, seed, message, r["source"])
            if message and verbose:
                for w in lines:
                    if w[0] != "m":
                        print("  ", " ".join(w))
    for i in sorted(wrong):
        print(wrong[i])
    print("pins: %d rules in %d programs, %d wrong" % (len(rules), len(runs), len(wrong)))
    print("FAIL" if wrong else "PASS")
    return int(bool(wrong))


if __name__ == "__main__":
    sys.exit(main())
