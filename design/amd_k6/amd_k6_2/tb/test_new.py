#!/usr/bin/env python3
"""What the K6-2 adds to the K6 besides the results of 3DNow! instructions: rules from DS2, 3DN and ID.

usage: GEN=1|2 test_new.py SIMULATOR [-v] [NAME..]          Model 8/[7:0] or 8/[F:8]

The rules in the form of test_pins.py are small programs that write what they see to port 80h; those in the form of
test_core.py give the requests on the bus and the states of lines.
"""
import os
import random
import struct
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../amd_k6/tb"))
sys.dont_write_bytecode = True
import test_core as c                                       # noqa: E402
import test_pins as p                                       # noqa: E402
from test_core import EXC, INV, MOD, PG, SHR, Rule, identity, load, store       # noqa: E402
from test_pins import BIG, GDT, NE, VECTOR, ZERO_DIVIDE, pmx, rule      # noqa: E402

GEN = p.GEN
assert GEN in (1, 2), "GEN=1 or GEN=2"
p.RULES.clear()

# ---- Exceptions of the 3DNow! instructions (3DN table 4) -----------------------------------------
for bits, want in (2, "6"), (4, "7"), (6, "6"):             # CR0.EM, TS, both
    for i, op in enumerate(("femms", "pfadd %mm1, %mm2", "pfmul 0xC00, %mm1", "pavgusb 0xC00, %mm3", "pfrcp %mm1, %mm2")):
        rule("3dnow.cr0-%x.%d" % (bits << 1, i), "3DN table 4", "movw $u, 6 * 4\n movw $h, 7 * 4\n movl %%cr0, %%eax\n orb $%d, %%al\n movl %%eax, %%cr0\n %s\n say $1" % (bits << 1, op),
             want, seeds=1, extra="u: say $6\n done\n" + VECTOR % 7)
    for i, op in enumerate(("prefetch 0xC00", "prefetchw 0xC00")):
        rule("prefetch.cr0-%x.%d" % (bits << 1, i), "3DN: PREFETCH does not depend on EM or TS", "movw $u, 6 * 4\n movw $h, 7 * 4\n movl %%cr0, %%eax\n orb $%d, %%al\n movl %%eax, %%cr0\n %s\n say $1" % (bits << 1, op),
             "1", seeds=1, extra="u: say $6\n done\n" + VECTOR % 7)
for i, op in enumerate(("femms", "pfadd %mm1, %mm2", "pfmul 0xC00, %mm1")):
    rule("3dnow.error.%d" % i, "3DN table 4: a waiting x87 exception", "movw $h, 16 * 4\n" + NE + ZERO_DIVIDE + op + "\n say $1", None, extra=VECTOR % 16,
         check=lambda got, n, m, w: None if 16 in got and 1 not in got else "got %s" % got)
    rule("3dnow.lock.%d" % i, "3DN, PRM: LOCK", "movw $h, 6 * 4\n .byte 0xF0\n %s\n say $1" % op, "6", seeds=1, extra=VECTOR % 6)
for suffix in 0x00, 0x0C, 0x95, 0xBE, 0xFF:
    code = "0x0F, 0x0F, 0xC1, 0x%x" % suffix
    rule("3dnow.suffix.%x" % suffix, "A203", "movw $h, 6 * 4\n .byte %s\n say $1" % code, "6", seeds=1, extra=VECTOR % 6)
    rule("3dnow.suffix-ts.%x" % suffix, "PRM: an invalid opcode is found before CR0.TS", "movw $u, 6 * 4\n movw $h, 7 * 4\n movl %%cr0, %%eax\n orb $8, %%al\n movl %%eax, %%cr0\n .byte %s\n say $1" % code,
         "6", seeds=1, extra="u: say $6\n done\n" + VECTOR % 7)
for over in 1, 4, 7:
    rule("3dnow.fault.%d" % over, "PRM: a fault can be repeated", "movw $h, 13 * 4\n movw $0xFF00, %%di\n movw $64, %%cx\n movl $0x5A5A5A5A, %%eax\n cld\n rep stosl\n"
         "fninit\n fld1\n fldpi\n fldz\n fnsave 0xC20\n frstor 0xC20\n x: pfadd 0x%x, %%mm1\n say $1" % (0x10000 - 8 + over), None,
         extra="h: popw %ax\n movzwl %ax, %eax\n orl $0xD0000, %eax\n outl %eax, $0x80\n fnsave 0xCA0\n done", seeds=1, check=p.untouched)
# PMULHRW: the examples of 3DN
rule("pmulhrw", "3DN: PMULHRW", "movq a, %mm0\n movq b, %mm1\n pmulhrw %mm1, %mm0\n movq %mm0, 0xD00\n say 0xD00\n say 0xD04", "0xF98C1569 0x00003803",
     extra=".org 0x9400\n a: .word 0xD250, 0x5321, 0x7007, 0xFFFF\n b: .word 0x8807, 0xEC22, 0x7FFE, 0xFFFF")
# FEMMS leaves all registers empty and TOS 0, as EMMS does
rule("femms", "3DN: FEMMS", "fninit\n fld1\n fld1\n femms\n fnstenv 0xC20\n movzwl 0xC22, %eax\n andl $0x3800, %eax\n outl %eax, $0x80\n movzwl 0xC24, %eax\n outl %eax, $0x80", "0 0xFFFF")
rule("smc.suffix", "DS2: a store to the suffix byte of an instruction that is in the pipeline", "movq a, %mm0\n movq a, %mm1\n movb $0xB4, x + 3\n x: pfadd %mm1, %mm0\n movd %mm0, %eax\n outl %eax, $0x80",
     "0x41100000", extra=".org 0x9400\n a: .long 0x40400000, 0", seeds=3)     # 3 * 3, not 3 + 3

# ---- PREFETCH has no exceptions (3DN, DS2 7.8) -----------------------------------------------------
for i, op in enumerate(("prefetch 0xFFFD", "prefetchw 0xFFFF", "movl $0x12345678, %eax\n addr32 prefetch (%eax)", "movw $0xFFFF, %bp\n prefetchw 8(%bp)")):
    rule("prefetch.limit.%d" % i, "3DN", "movw $h, 13 * 4\n movw $g, 12 * 4\n %s\n say $1" % op, "1", seeds=2, extra=VECTOR % 13 + "\n g: say $12\n done")
NO_PAGE = " movl $0, page_table + 2048\n movl $0, page_dir + 2044\n"       # for 200000h, 7FC00000h
for i, op in enumerate((NO_PAGE + "prefetch 0x200000", NO_PAGE + "prefetchw 0x7FFFFFF0", "prefetch %fs:0x9400", "prefetchw %es:0")):
    p.pm("prefetch.page.%d" % i, "3DN: no page, beyond a limit, a null selector", op + "\n say $1\n", "1", seeds=3)

# ---- AMD's own program: both versions of the transform of vertices by a matrix (OPT ch. 5) ----------------------
# All numbers are small integers, so that the results are exact and known without a model of the arithmetic. Passes over
# 24, 24 and 16 vertices; the last two find everything in the caches, and their difference is the time of 8 rounds. The offsets
# are those of the comments in OPT, as its names of matrix elements are mixed up. By OPT only decoding limits the better version:
# 14 pairs and 2 clocks for PREFETCHW, if no pair is lost at the end of a cache line. Of five other alignments the worst takes 20
SLOW = """
1:  movq (%ebx), %mm0
    movq %mm0, %mm2
    pfmul (%eax), %mm0
    movq 8(%ebx), %mm1
    movq %mm1, %mm3
    pfmul 8(%eax), %mm1
    movq %mm2, %mm4
    pfmul 0x10(%eax), %mm2
    movq %mm3, %mm5
    pfmul 0x18(%eax), %mm3
    movq %mm4, %mm6
    pfmul 0x20(%eax), %mm4
    movq %mm5, %mm7
    pfmul 0x28(%eax), %mm5
    pfmul 0x30(%eax), %mm6
    pfmul 0x38(%eax), %mm7
    pfadd %mm1, %mm0
    pfadd %mm3, %mm2
    pfadd %mm5, %mm4
    pfadd %mm7, %mm6
    pfacc %mm0, %mm0
    pfacc %mm2, %mm2
    pfacc %mm4, %mm4
    pfacc %mm6, %mm6
    movd %mm0, (%ebx)
    movd %mm2, 4(%ebx)
    movd %mm4, 8(%ebx)
    movd %mm6, 12(%ebx)
    addl $128, %ebx
    cmpl %edx, %ebx
    jbe 1b
"""
FAST = """
1:  prefetchw 128(%ebx)
    movq 0x10(%eax), %mm2
    pfmul %mm6, %mm0
    movq 0x18(%eax), %mm3
    pfmul %mm7, %mm1
    movq 0x20(%eax), %mm4
    pfmul %mm6, %mm2
    movq 0x28(%eax), %mm5
    pfmul %mm7, %mm3
    pfadd %mm1, %mm0
    pfmul %mm6, %mm4
    pfadd %mm3, %mm2
    movq 0x30(%eax), %mm1
    pfmul %mm7, %mm5
    movq 0x38(%eax), %mm3
    addl $128, %ebx
    pfmul %mm6, %mm1
    pfacc %mm2, %mm0
    pfmul %mm7, %mm3
    pfadd %mm5, %mm4
    movq (%ebx), %mm6
    pfadd %mm3, %mm1
    movq 8(%ebx), %mm7
    movq %mm0, -128(%ebx)
    movq (%eax), %mm0
    pfacc %mm1, %mm4
    movq 8(%eax), %mm1
    movq %mm4, -120(%ebx)
    loop 1b
"""
MATRIX = [[1, 2, -1, 3], [0, -2, 1, 1], [2, 1, 1, -3], [1, 0, 2, 1]]
VERTICES = [[(i * 7 + k * 5) % 11 - 5 for k in range(4)] for i in range(24)]
AFTER = VERTICES
for count in 24, 24, 16:
    AFTER = [[sum(m * x for m, x in zip(row, v)) for row in MATRIX] for v in AFTER[:count]] + AFTER[count:]


def transformed(most, least, got, n, m, w):
    want = [struct.unpack("<I", struct.pack("<f", x))[0] for v in AFTER for x in v]
    if got[3:] != want:
        return "got %s, not %s" % (got, want)
    if "-v" in sys.argv:
        print("clocks for 24, 24, 16 vertices:", got[:3])
    return None if least * 8 <= got[1] - got[2] <= most * 8 else "clocks %s" % got[:3]


for name, loop, start, bounds in (("fast", FAST, "movq (%ebx), %mm6\n movq 8(%ebx), %mm7\n movq (%eax), %mm0\n movq 8(%eax), %mm1\n", (16, 16)),
                                  ("slow", SLOW, "", (24, 20))):
    pmx("matrix." + name, "OPT ch. 5", "movl %cr0, %eax\n andl $0x9FFFFFFF, %eax\n movl %eax, %cr0\n movl $3, %ebp\n"
        "2: rdtsc\n movl %eax, %edi\n movl $matrix, %eax\n movl $vertices, %ebx\n movl $24, %ecx\n cmpl $1, %ebp\n jne 4f\n movl $16, %ecx\n4: movl %ecx, %edx\n shll $7, %edx\n leal -128(%ebx, %edx), %edx\n" + start + " jmp 1f\n .balign 32\n .skip 5\n" + loop +
        " rdtsc\n subl %edi, %eax\n outl %eax, $0x80\n decl %ebp\n jnz 2b\n femms\n movl $vertices, %ebx\n movl $24, %ecx\n"
        "3: movl (%ebx), %eax\n outl %eax, $0x80\n movl 4(%ebx), %eax\n outl %eax, $0x80\n movl 8(%ebx), %eax\n outl %eax, $0x80\n movl 12(%ebx), %eax\n outl %eax, $0x80\n"
        " addl $128, %ebx\n loop 3b\n" + p.END, None, [("    iretl\nuser:", "    jmp user\nuser:")], [], latency=(0, 2), check=lambda *a, b=bounds: transformed(*b, *a),
        extra=".balign 128\nmatrix: .float " + ", ".join(str(x) for row in MATRIX for x in row) + "\n.balign 128\nvertices:\n" +
        "".join(" .float %s\n .balign 128\n" % ", ".join(map(str, v)) for v in VERTICES) + " .fill 256, 1, 0\n")

# A locked instruction behind a line fill or PREFETCH of its own line. Its line must not come back between its flush and its
# read, or the write stays in the cache and LOCK# stays low for ever
def locked(got, n, m, w):
    got = [x for x in got if x not in ("W", "I")]
    if got != [2, 2, 1]:
        return "got %s" % got
    ops = [x[1] for x in w if x[0] == "b" and int(x[2], 16) & ~31 == 0x5B60]
    # rL, wL: with LOCK#. BOFF# may repeat the read
    first = ops.index("rL") if "rL" in ops else len(ops)
    return None if "wL" in ops and "W" not in ops and set(ops[first:ops.index("wL")]) == {"rL"} else "cycles %s" % ops


for i, op in enumerate(("movl 0x5B40, %ebx", "prefetch 0x5B60", "prefetchw 0x5B40\n movl 0x7B40, %ebx\n prefetch 0x5B60")):
    for delay in range(0, 12, 2 if i else 1):
        rule("lock.prefetch.%d-%d" % (i, delay), "DS2 5: LOCK#; A210", BIG + "movl %cr0, %eax\n andl $0x9FFFFFFF, %eax\n movl %eax, %cr0\n" + ("msr 0xC0000080\n movl $2, %eax\n movl $0, %edx\n wrmsr\n" if GEN == 2 else "") +
             "movl $1, 0x5B64\n movl $0, 0x5B44\n wbinvd\n movl $1, %%ecx\n movl $1, %%edx\n go\n %s\n %s lock incl 0x5B64\n movl 0x5B64, %%eax\n outl %%eax, $0x80\n wbinvd\n movl 0x5B64, %%eax\n outl %%eax, $0x80\n say $1" %
             (op, "imull %ecx, %edx\n " * delay), None, extra=GDT, seeds=8, flags=0xA0 if delay & 1 else 0x20, check=locked)

# SMI# around a line fill: the other line of the sector has to come before SMIACT# or not at all. The bug this found
# (report) is open for one clock, or for longer while other bus masters
# ask for lines (flag 80h)
def outside(got, n, m, w):
    if got != ["S", "s", 1]:
        return "got %s" % got
    smm = False
    for x in w:
        if x[0] == "y":
            smm = x[1] == "1"
        elif x[0] == "b" and smm and int(x[2], 16) & ~63 in (0x5B40, 0x7B40):
            return "%s of %s with SMIACT#" % (x[1], x[2])


for i, op in enumerate(("movl 0x5B40, %ebx", "prefetch 0x5B40", "prefetchw 0x5B60\n movl 0x7B40, %ebx")):
    for delay in range(6):
        rule("smm.prefetch.%d-%d" % (i, delay), "DS2 5: SMIACT# after all cycles; A210", BIG + "movl %cr0, %eax\n andl $0x9FFFFFFF, %eax\n movl %eax, %cr0\n" + ("msr 0xC0000080\n movl $2, %eax\n movl $0, %edx\n wrmsr\n" if GEN == 2 else "") +
             "go\n nop\n %s\n spin\n say $1" % op, None, [("smi", "BC", (0x5B40, 0x5B40, 0x7B40)[i], delay, 4)], extra=GDT, seeds=8, flags=0xA0, check=outside)

if GEN == 2:
    # ---- Model-specific registers (DS2 3.2 and table 32) -------------------------------------------
    READ = " rdmsr\n outl %eax, $0x80\n say %edx\n"
    WRITE = "movl $%#x, %%eax\n movl $%#x, %%edx\n wrmsr\n"
    for name, n, bits in ("uwccr", 0xC0000085, (0x89ABCDEF, 0x12345678)), ("efer", 0xC0000080, (0xF, 0)):
        rule("msr." + name, "DS2 3.2", "msr %#x\n" % n + READ + WRITE % bits + READ + WRITE % (0, 0) + READ, ["2" if name == "efer" else "0", "0", *map(hex, bits), "0", "0"], seeds=1)
    for bit in (4, 5, 12, 31, 32, 63):
        rule("efer.reserved.%d" % bit, "DS2 3.2: exception 13", "movw $h, 13 * 4\n msr 0xC0000080\n" + WRITE % (1 << bit & 0xFFFFFFFF, 1 << bit >> 32) + "say $1", "13 2 0", seeds=1,
             extra="h: say $13\n" + READ + " done")
    # STEP Ch; the BF pins are 110 in runs without random waits, whatever the ratio of the board is
    rule("msr.psor", "DS2 3.2", "msr 0xC0000087\n rdmsr\n outl %eax, $0x80\n say %edx", None, latency=(0, 1), check=lambda got, n, m, w: None if got == [0x1C6, 0] else "got %s" % got)
    rule("msr.psor-write", "A214", "movw $h, 13 * 4\n msr 0xC0000087\n movl $0, %eax\n movl $0, %edx\n wrmsr\n say $1", "13", seeds=1, extra=VECTOR % 13)
    rule("msr.init", "DS2 6.4: INIT keeps the MSRs", BIG + p.AT_RESET + "msr 0xC0000080\n" + WRITE % (9, 0) + "msr 0xC0000085\n" + WRITE % (0x70001111, 0x60002220) + "msr 0xC0000082\n" + WRITE % (0x400000, 0) + "go\n spin\n say $1",
         "9 0 0x70001111 0x60002220 0x400000 0", [("init", 90, 4)], seeds=2, extra=GDT + "init: movw $0x7000, %sp\n" + "".join("movl $%#x, %%ecx\n" % n + READ for n in (0xC0000080, 0xC0000085, 0xC0000082)) + " done")

    # ---- PFIR (DS2 7.10) ---------------------------------------------------------------------------
    CACHED = "movl %cr0, %eax\n andl $0x9FFFFFFF, %eax\n movl %eax, %cr0\n"
    KIND = lambda w, *a: [(x[1], int(x[2], 16) & ~31) for x in w if x[0] == "b" and int(x[2], 16) & ~31 in a]
    for forget in 0, 1:
        def flushed(got, n, m, w, forget=forget):
            got = [x for x in got if x not in ("W", "I")]
            if got != ([0x11111111] if forget else [0x55667788]) + [0x99AABBCC, 0, 0]:
                return "got %s" % got
            mine, other = KIND(w, 0x5B40), KIND(w, 0x6B40)
            if (("W", 0x5B40) in mine) == bool(forget) or mine.count(("BC", 0x5B40)) != 2:
                return "the page: %s" % mine
            return None if other.count(("BC", 0x6B40)) == 1 and other[-1][0] != "W" else "another page: %s" % other
        rule("pfir.%s" % ("forget" if forget else "write-back"), "DS2 7.10", BIG + CACHED + "movl $0x11111111, 0x5B40\n wbinvd\n movl 0x5B40, %eax\n movl 0x6B40, %eax\n movl $0x55667788, 0x5B40\n movl $0x99AABBCC, 0x6B40\n"
             "msr 0xC0000088\n" + WRITE % (0x5000 | forget, 0) + " say 0x5B40\n say 0x6B40\n rdmsr\n andl $0x100, %eax\n outl %eax, $0x80\n say %edx", None,
             extra=GDT, flags=0x20, latency=(0, 2), check=flushed)
    LEVEL0 = [("    iretl\nuser:", "    jmp user\nuser:")]
    pmx("pfir.no-page", "DS2 7.10: PF is set, no exception", NO_PAGE + "movl $0xC0000088, %ecx\n movl $0x200000, %eax\n movl $0, %edx\n wrmsr\n rdmsr\n andl $0x100, %eax\n outl %eax, $0x80\n"
        " movl $0x5000, %eax\n wrmsr\n rdmsr\n andl $0x100, %eax\n outl %eax, $0x80\n movl %cr2, %eax\n outl %eax, $0x80\n" + p.END, "0x100 0 0", LEVEL0, [], seeds=3)

    # ---- Global pages (ID function 1, C203) -----------------------------------------------------------
    # Page 5 has G set and then goes to 6, whose memory differs. What is read after each step
    def pages(g, pge):
        return ("movl $0x5555, 0x5000\n movl $0x6666, 0x6000\n movl $%#x, %%eax\n movl %%eax, %%cr4\n movl $%#x, page_table + 20\n movl %%cr3, %%eax\n movl %%eax, %%cr3\n movl 0x5000, %%ebx\n"
                " movl $%#x, page_table + 20\n say 0x5000\n movl %%cr3, %%eax\n movl %%eax, %%cr3\n say 0x5000\n" % (pge, 0x5007 | g, 0x6007 | g))
    NEW = "0x6666"
    for name, g, pge, then, want in (("cr3", 0x100, 0x80, "", "0x5555 0x5555"), ("not-set", 0, 0x80, "", "0x5555 " + NEW), ("off", 0x100, 0, "", "0x5555 " + NEW),
                                     ("invlpg", 0x100, 0x80, "invlpg 0x5000\n say 0x5000\n", "0x5555 0x5555 " + NEW),
                                     ("cr4", 0x100, 0x80, "movl $0, %eax\n movl %eax, %cr4\n say 0x5000\n", "0x5555 0x5555 " + NEW)):
        pmx("global." + name, "ID function 1", pages(g, pge) + then + p.END, want, LEVEL0, [], seeds=4)


# ---- The bus and the caches -----------------------------------------------------------------------------
def rules():
    word = lambda a: struct.unpack("<I", c.FILL[a:a + 4])[0]
    X, Y = 0x123400, 0x345600
    P, W, U, A, D = 1, 2, 4, 0x20, 0x40
    ALL = P | W | U | A | D
    on = "G2 0 0\n" if GEN == 2 else ""
    fetch = lambda a, w=0: b"\x0f\x0d" + bytes([5 | w << 3]) + struct.pack("<I", a)
    # Data prefetching (DS2 7.8, A210)
    for a, b in (X, X + 32), (X + 32, X):
        yield Rule("prefetch: the other line of a new sector, %x" % (a & 63), on).step(load(a), ["BC %x" % a, "BC %x" % b], [(a, EXC, 0), (b, EXC, 0)])
    yield Rule("prefetch: not if KEN# was high", on).step(load(X), ["BC %x" % X], ken=[X])
    yield Rule("prefetch: not in an old sector", on).step(load(X), ["BC %x" % X, "BC %x" % (X + 32)], [(X, EXC, 0), (X + 32, INV, 0)], ken=[X + 32]).step(
        load(X + 32), ["BC %x" % (X + 32)], [(X + 32, EXC, 0)])
    yield Rule("prefetch: the other line is in the code cache", on).step(eip=X + 32, lines=[(X + 32, 0, 1)]).step(load(X), ["BC %x" % X], [(X, EXC, 0), (X + 32, 0, 1)])
    yield Rule("prefetch: an inquiry takes the first line", on).step(load(X), ["BC %x" % X, "BC %x" % (X + 32)], [(X + 32, SHR, 0)], wt=[X + 32])
    if GEN == 2:
        yield Rule("prefetch: off without DPE", "G0 0 0\n").step(load(X), ["BC %x" % X], [(X, EXC, 0), (X + 32, INV, 0)])
    # PREFETCH
    for w, name in enumerate(("PREFETCH", "PREFETCHW")):
        yield Rule(name + ": one line, from the addressed quadword", on).step(fetch(X + 16, w), ["BC %x" % (X + 16)], [(X, EXC, 0), (X + 32, INV, 0)], end="v").step(load(X), [], eax=word(X))
        yield Rule(name + ": nothing if the line is there", "G0 0 0\n").step(load(X) + store(X), lines=[(X, MOD, 0)]).step(fetch(X, w), [], [(X, MOD, 0)])
        yield Rule(name + ": not with CR0.CD", on).step(fetch(X, w), [], [(X, INV, 0)], mode=c.CD, end="v")
        yield Rule(name + ": no page, no exception", on).step(fetch(X, w), mode=PG, poke=identity(p123=0), end="v", lines=[(X, INV, 0)])
        yield Rule(name + ": a page that is not cacheable", on).step(fetch(X, w), mode=PG, poke=identity(p123=X & ~0xFFF | ALL | c.PCD), end="v", lines=[(X, INV, 0)])
        yield Rule(name + ": with a walk of the tables", on).step(fetch(X, w), mode=PG, poke=identity(), end="v", lines=[(X, EXC, 0)])
    if GEN < 2:
        return
    # Ranges of 128 Kbytes and more (DS2 8.2). X is in the first one, Y in the second
    low, high = lambda kind: X & ~0x1FFFF | 0x1FFFC | kind, lambda kind: Y & ~0x1FFFF | 0x1FFFC | kind
    G = lambda efer, first, second=0: "G%x %x %x\n" % (efer, second, first)
    for efer in 0, 2:
        yield Rule("UC: reads and writes, efer %x" % efer, G(efer, low(1))).step(load(X), ["r %x" % X], [(X, INV, 0)], eax=word(X)).step(
            store(X), ["w %x" % X], whcr=0xFE).step(store(X + 0x20000), ["BC %x" % (X + 0x20000)], whcr=0xFE)
        yield Rule("WC: reads, efer %x" % efer, G(efer, 0, low(2))).step(load(X), ["r %x" % X], [(X, INV, 0)])
    yield Rule("UC: a write is not merged", G(0, low(1))).step(store(X) + store(X + 4), ["w %x" % X] * 2)
    yield Rule("UC counts where both hit", G(0, low(2), low(1))).step(store(X) + store(X + 4), ["w %x" % X] * 2)
    yield Rule("ranges: a mask of 0 takes all addresses", G(0, 1)).step(load(X) + load(Y), ["r %x" % X, "r %x" % Y])
    yield Rule("ranges: a masked bit", G(0, X & ~0x1FFFF | 0x1FFF8 | 1)).step(load(X ^ 0x20000), ["r %x" % (X ^ 0x20000)]).step(load(X ^ 0x40000), ["BC %x" % (X ^ 0x40000)])
    yield Rule("ranges: PREFETCH does nothing", G(2, low(1), high(2))).step(fetch(X) + fetch(Y), [], [(X, INV, 0), (Y, INV, 0)])
    wc = G(0, low(2))
    byte = lambda a: b"\xc6\x05" + struct.pack("<IB", a, 0x5A)
    yield Rule("WC: two halves", wc).step(store(X) + store(X + 4), pins=["w %x ff 0 0" % X], mem={X: struct.pack("<II", 0x11223344, 0x11223344)})
    line = b"".join(store(X + 4 * i) for i in range(8))
    yield Rule("WC: a line of dwords", wc).step(line, eip=0x5000).step(line, eip=0x5000, bus=["w %x" % (X + 8 * i) for i in range(4)])
    yield Rule("WC: bytes with gaps", wc).step(byte(X + 1) + byte(X + 6) + byte(X + 3), pins=["w %x 4a 0 0" % X])
    yield Rule("WC: a byte that is written twice", wc).step(byte(X) + store(X), pins=["w %x f 0 0" % X], mem={X: struct.pack("<I", 0x11223344)})
    yield Rule("WC: a read of the same bytes", wc).step(store(X) + load(X), ["w %x" % X], eax=0x11223344)
    yield Rule("WC: a read of the same bytes from the bus", wc).step(b"\xb9\x10\0\0\0" + store(X) + b"\xe2\xfe" + load(X), ["w %x" % X, "r %x" % X], eax=0x11223344)
    yield Rule("WC: another kind of memory", wc).step(store(X) + store(Y) + store(X + 4), ["w %x" % X, "w %x" % Y, "w %x" % X])
    yield Rule("WC: a line fill passes", wc).step(b"\x90" * 8 + store(X) + load(Y) + store(X + 4), None, lines=[(Y, EXC, 0)], mem={X: struct.pack("<II", 0x11223344, 0x11223344)})
    yield Rule("WC: a locked sequence", wc).step(store(X) + b"\xf0\xff\x05" + struct.pack("<I", X + 4), ["w %x" % X, "rL %x" % X, "wL %x" % X])
    yield Rule("WC: a line that is in the cache", G(0, 0)).step(load(X), lines=[(X, EXC, 0)])
    # Order (DS2 8.1): EWBE# is high during each write and 40 clocks more. X is outside of the ranges here
    EWBE = 0x4000
    pre = load(X) + b"\x90" * 0x20
    for name, efer, first, waits in (("as the K6", 4, 0, True), ("strict", 0, 0, True), ("GEWBED", 8, 0, False), ("both", 12, 0, False),
                                     ("SEWBED, UC", 4, high(1), False), ("SEWBED, WC", 4, high(2), False), ("strict, UC", 0, high(1), True), ("strict, WC", 0, high(2), True)):
        # With INV = 1 during EWBE#: a write that waited finds the line gone and goes to the bus
        yield Rule("EWBE#: " + name, G(efer, first)).step(pre).step(store(Y) + store(X), lines=[(X, MOD if not waits else INV, 0)] if not waits else (), flags=EWBE,
                                                                       bus=["w %x" % Y] if not waits else None, ask=[("w", Y, X, 1, 12, 1, 0)] if waits else ())


def main():
    names = [a for a in sys.argv[2:] if a[0] != "-"]
    unknown = set(names) - {r["name"] for r in p.RULES}
    if unknown:
        sys.exit("no such rule: " + " ".join(sorted(unknown)))
    wrong = p.main()
    if not names:
        c.rules = rules
        wrong += c.test_rules(random.Random(1), 0)
    print("FAIL" if wrong else "PASS")
    return bool(wrong)


if __name__ == "__main__":
    sys.exit(main())
