"""Rules for CPUID, model-specific registers, counters, machine check, WBINVD and INVD (specification 8.17 and 8.18); see test_events.py.

Values come from the ID, DS and OPT tables and, for the architectural parts, volume 3 of 243192. What a counter has to show follows from the program.
"""
NO_L2, FLIPS = 0x4000000, 0x8000000
# A handler that goes on behind an instruction of two bytes
SKIP = "h: pushl %eax\n pushw %bp\n movw %sp, %bp\n addw $2, 6(%bp)\n movl $0xD, %eax\n outl %eax, $0x80\n popw %bp\n popl %eax\n iretw\n"
USE = "movw $h, 13 * 4\n"


def wr(n, v):
    return "movl $%d, %%ecx\n movl $%d, %%eax\n movl $%d, %%edx\n wrmsr\n" % (n, v & 0xFFFFFFFF, v >> 32)


def rd(n):
    return "movl $%d, %%ecx\n movl $0x77, %%eax\n movl $0x88, %%edx\n rdmsr\n outl %%eax, $0x80\n say %%edx\n" % n


def halves(v):
    return [hex(v & 0xFFFFFFFF), hex(v >> 32)]


BAD = [13]                                      # exception 13; the registers keep what they had
ONES = (1 << 64) - 1


def cpuid(rule):
    zero = (0, 0, 0, 0)
    table = {0: (1, 0x68747541, 0x444D4163, 0x69746E65), 1: (0x612, 0, 0, 0x0081F9FF), 0x80000000: (0x80000006, 0, 0, 0), 0x80000001: (0x712, 0, 0, 0xC0C1F9FF),
             0x80000002: (0x2D444D41, 0x7428374B, 0x5020296D, 0x65636F72), 0x80000003: (0x726F7373, 0, 0, 0), 0x80000004: zero,
             0x80000005: (0x0408FF08, 0xFF18FF10, 0x40020140, 0x40020140), 0x80000006: (0, 0x41004100, 0x02002140, 0),
             2: zero, 3: zero, 0x7FFFFFFF: zero, 0x80000007: zero, 0xFFFFFFFF: zero}
    assert b"".join(x.to_bytes(4, "little") for n in (2, 3, 4) for x in table[0x80000000 + n]).rstrip(b"\0") == b"AMD-K7(tm) Processor"
    for n, want in table.items():
        rule("cpuid.%x" % n, "ID table 19, A109", "movl $%d, %%eax\n movl $-1, %%ebx\n movl $-1, %%ecx\n movl $-1, %%edx\n cpuid\n outl %%eax, $0x80\n say %%ebx\n say %%ecx\n say %%edx" % n,
             [hex(x) for x in want], seeds=1)


def registers(rule):
    def msr(name, source, steps, **more):
        """steps: (number, value to write or None, what comes back or BAD)"""
        code, want = USE, []
        for n, v, back in steps:
            if v is not None:
                code += wr(n, v)
                if back is BAD:
                    want.append("0xD")
                    continue
            code += rd(n)
            want += ["0xD", "0x77", "0x88"] if back is BAD else halves(back)
        rule("msr." + name, source, code, want, seeds=1, extra=SKIP, **more)

    for n in (0x2, 0xF, 0x11, 0x178, 0x17C, 0x1FF, 0x210, 0x24F, 0x251, 0x257, 0x25A, 0x267, 0x270, 0x276, 0x278, 0x2FE, 0x300, 0x3FF, 0x410,
              0xC000007F, 0xC0000082, 0xC0000083, 0xC0000085, 0xC000FFFF, 0xC0010008, 0xC0010116, 0xFFFFFFFF):
        msr("unknown-%x" % n, "243192: exception 13", [(n, None, BAD), (n, 0, BAD)])
    msr("mtrrcap", "OPT: 8 ranges, fixed ones, write combining", [(0xFE, None, 0x508), (0xFE, 0, BAD), (0xFE, None, 0x508)])
    for i in range(8):
        n = 0x200 + 2 * i
        msr("mtrr-base-%d" % i, "OPT table 18, p. 257", [(n, 0xF12345000 | 6, 0xF12345000 | 6), (n, 0x1000000000, BAD), (n, 0x800, BAD), (n, 0x100, BAD), (n, 2, BAD), (n, 3, BAD), (n, 7, BAD),
                                                         (n, 8, BAD), (n, None, 0xF12345000 | 6), (n, 0, 0)])
        msr("mtrr-mask-%d" % i, "OPT table 18, p. 257", [(n + 1, 0xFEDCBA800, 0xFEDCBA800), (n + 1, 0x8000000000000000, BAD), (n + 1, 0x400, BAD), (n + 1, 1, BAD), (n + 1, None, 0xFEDCBA800), (n + 1, 0, 0)])
    for n in (0x250, 0x258, 0x259, *range(0x268, 0x270)):
        msr("mtrr-fixed-%x" % n, "OPT table 17, A40", [(0xC0010010, 0x140000, 0x140000), (n, None, 0x0606060606060606), (0xC0010010, 0x1C0000, 0x1C0000), (n, None, 0x1E1E1E1E1E1E1E1E), (n, 0x1E1D1C1918160E1E, 0x1E1D1C1918160E1E),
                                                      (n, 0x1E1E1E021E1E1E1E, BAD), (n, 0x3E1E1E1E1E1E1E1E, BAD), (n, None, 0x1E1D1C1918160E1E), (0xC0010010, 0x140000, 0x140000),
                                                      (n, None, 0x0605040100060606), (n, 0x0000000000000006, 0x6), (n, 0x1E1E1E1E1E1E1E1E, 0x0606060606060606)][:4 if n in (0x268, 0x258, 0x250) else None])
    msr("mtrr-default", "OPT table 18", [(0x2FF, None, 0xC06), (0x2FF, 0x1000, BAD), (0x2FF, 0xC0E, BAD), (0x2FF, 0xC02, BAD), (0x2FF, 0xE06, BAD), (0x2FF, 0xC04, 0xC04), (0x2FF, 0x800, 0x800)])
    msr("pat", "OPT fig. 15, p. 251", [(0x277, None, 0x0007040600070406), (0x277, 0x0706050401000706, 0x0706050401000706), (0x277, 2, BAD), (0x277, 3 << 32, BAD), (0x277, 8, BAD), (0x277, 1 << 63, BAD),
                                       (0x277, None, 0x0706050401000706)])
    msr("sysenter", "SDM", [(0x174, 0x12345678, 0x5678), (0x175, 0xFEDCBA98, 0xFEDCBA98), (0x176, 0x0BADCAFE, 0x0BADCAFE)])
    # Machine check: 243192 volume 3, chapter 13; DS: four banks
    msr("mcg", "243192, A7", [(0x179, None, 0x104), (0x179, 0x104, BAD), (0x17A, None, 0), (0x17A, 7, 7), (0x17A, 8, BAD), (0x17A, 1 << 32, BAD), (0x17A, 0, 0), (0x17B, None, 0), (0x17B, 0xF, 0xF)])
    for b in range(4):
        n = 0x400 + 4 * b
        msr("mc%d" % b, "243192, A7: only 0 may be written to the status", [(n, None, 0), (n + 1, None, 0), (n + 1, 0, 0), (n + 1, 1, BAD), (n + 1, 1 << 63, BAD), (n + 2, None, 0), (n + 3, None, 0),
                                                                             (n, ONES, 3 if b == 2 else 0)])
    for i in range(4):
        msr("perf-%d" % i, "OPT fig. 11, A110, A115", [(0xC0010000 + i, None, 0), (0xC0010000 + i, 0xFF9F55AA & ~(1 << 22), 0xFF9F55AA & ~(1 << 22)), (0xC0010000 + i, 0, 0),
                                                       (0xC0010004 + i, 0xFFFF812345678ABC, 0x812345678ABC), (0xC0010004 + i, 5, 5)])


def times(rule, more):
    rule("tsc.hlt", "DS table 2, 8.17: counts in Halt", "rdtsc\n movl %eax, %ebx\n go\n hlt\n n: rdtsc\n subl %ebx, %eax\n outl %eax, $0x80", None, [("nmi", 3000, 4)],
         check=lambda got, n, m, w: None if got[0] == "H" and 2900 < got[2] < (9000 if more else 3600) else "got %s" % got, seeds=2)
    rule("tsc.serial", "243192: grows", "rdtsc\n movl %eax, %ebx\n movl %edx, %esi\n movw $100, %cx\n xorl %edi, %edi\n 1: rdtsc\n cmpl %ebx, %eax\n adcl $0, %edi\n movl %eax, %ebx\n loop 1b\n say %edi\n say %esi", "0 0")


def tsc_halves(rule):
    """The low half wraps while the counter is read, in some of 64 tries: both halves are from one clock"""
    rule("tsc.carry", "243192: 64 bits at once", """
        xorl %edi, %edi
        xorl %ebp, %ebp
        movl $64, %esi
    1:  movl $0x10, %ecx
        movl $4, %edx
        xorl %eax, %eax
        subl %esi, %eax
        wrmsr
        rdtsc
        cmpl $4, %edx
        je 2f
        incl %ebp
        testl %eax, %eax
        jns 3f
        incl %edi
        jmp 3f
    2:  testl %eax, %eax
        js 3f
        incl %edi
    3:  decl %esi
        jnz 1b
        say %edi
        say %ebp""", None, check=lambda got, n, m, w: None if got[0] == 0 and 0 < got[1] < 62 else "got %s: wrong ones, behind the carry" % got)


def counters(rule, bus):
    EN = 1 << 22 | 1 << 17
    PREPARE = "movl $0x20000, %esi\n movl $8, %eax\n"

    def read(i, to):
        return "movl $%d, %%ecx\n cpuid_\n rdpmc\n movl %%eax, %s\n" % (i, to)

    def counts(name, source, event, loop, want, n=(40, 140), before="", flags=EN, slack=0, **more):
        """The same loop with two counts: the difference belongs to the loop"""
        code = ".macro cpuid_\n pushal\n cpuid\n popal\n .endm\n" + before + wr(0xC0010001, flags | event)
        for k, count in enumerate(n):
            code += read(1, "0xC00") + "movl $%d, %%ecx\n %s" % (count, loop.replace("@", str(7 + k))) + read(1, "0xC04") + "movl 0xC04, %eax\n subl 0xC00, %eax\n outl %eax, $0x80\n"
        d = want * (n[1] - n[0])
        rule("perf." + name, source, code, None, seeds=2, check=lambda got, x, m, w: None if len(got) == 2 and abs((got[1] - got[0]) - d) <= slack else "got %s, want a difference of %d" % (got, d), **more)

    T = "OPT rev. D table 26"
    LOOP = "@: incl %eax\n incl %ebx\n decl %ecx\n jnz @b\n"
    counts("instructions", T, 0xC0, LOOP, 4)
    counts("operations", T, 0xC1, LOOP, 4)
    counts("branches", T, 0xC2, LOOP, 1)
    counts("mispredicted", T + "; the bench predicts no branch", 0xC3, LOOP, 1)
    counts("taken", T, 0xC4, LOOP, 1)
    counts("taken-mispredicted", T, 0xC5, LOOP, 1)
    counts("not-taken", T, 0xC4, "@: testl %ecx, %ecx\n jz 1f\n 1: decl %ecx\n jnz @b\n", 1)
    counts("far", T, 0xC6, "@: pushl %ecx\n ljmp $0, $1f\n 1: popl %ecx\n decl %ecx\n jnz @b\n", 1)
    counts("segments", T, 0x20 | 0x01 << 8, "movw %ds, %dx\n @: movw %dx, %es\n decl %ecx\n jnz @b\n", 1)
    counts("segments-other", T, 0x20 | 0x3E << 8, "movw %ds, %dx\n @: movw %dx, %es\n decl %ecx\n jnz @b\n", 0)
    counts("loads", T, 0x40, "@: movl 0xD00, %eax\n movl 0xD04, %ebx\n decl %ecx\n jnz @b\n", 2, slack=30 if bus else 8)          # a load that waits for a line asks again
    counts("misaligned", T, 0x47, "@: movl 0xD06, %eax\n decl %ecx\n jnz @b\n", 1, slack=8)
    counts("misaligned-none", T, 0x47, "@: movl 0xD04, %eax\n decl %ecx\n jnz @b\n", 0)
    BIG = "movw $0x2000, %ax\n movw %ax, %fs\n xorl %esi, %esi\n"
    counts("misses", T, 0x41, "@: movl %fs:(%esi), %eax\n addl $64, %esi\n decl %ecx\n jnz @b\n", 1, before=BIG, slack=2)
    counts("dram", T, 0x64, "@: movl %fs:(%esi), %eax\n addl $64, %esi\n decl %ecx\n jnz @b\n", 1, before=BIG, slack=5)
    counts("refills-system", T, 0x43 | 0x1F << 8, "@: movl %fs:(%esi), %eax\n addl $64, %esi\n decl %ecx\n jnz @b\n", 1, before=BIG, slack=2)
    counts("refills-l2-none", T, 0x42 | 0x1F << 8, "@: movl %fs:(%esi), %eax\n addl $64, %esi\n decl %ecx\n jnz @b\n", 0, before=BIG)
    counts("serialize", T, 0xC0, "@: movl %cr2, %eax\n decl %ecx\n jnz @b\n", 3)
    counts("instructions-faults", T + ": with exceptions", 0xC0, "@: .byte 0x0F, 0x0B\n decl %ecx\n jnz @b\n", 6, n=(4, 10), before="movw $hi, 6 * 4\n jmp 9f\n hi: movw %sp, %bp\n addw $2, (%bp)\n iretw\n 9:\n")
    counts("user-only", "OPT: USR and OS", 0xC0, LOOP, 0, flags=1 << 22 | 1 << 16)
    counts("disabled", "OPT: EN", 0xC0, LOOP, 0, flags=1 << 17)
    counts("nothing", "OPT: reserved", 0xFF, LOOP, 0)
    counts("smc", T, 0x21, "@: movb $0x90, 1f\n 1: nop\n movb $0x90, 1b\n decl %ecx\n jnz @b\n", 2, slack=2 * 100)
    counts("exceptions", T, 0xC2, "@: int $5\n decl %ecx\n jnz @b\n", 3, n=(4, 10), before="movw $hi, 5 * 4\n jmp 9f\n hi: iretw\n 9:\n", slack=0)
    counts("masked", T + "; once per clock with IF = 0", 0xCD, LOOP, 0, before="sti\n")
    counts("breakpoints", T, 0xDD, "@: movl 0xD00, %eax\n decl %ecx\n jnz @b\n", 1, n=(3, 9), before="movw $hi, 1 * 4\n jmp 9f\n hi: iretw\n 9:\n movl $0xD00, %eax\n movl %eax, %dr1\n movl $0x00F00008, %eax\n movl %eax, %dr7\n")
    counts("breakpoints-other", T, 0xDC, "@: movl 0xD00, %eax\n decl %ecx\n jnz @b\n", 0, n=(3, 9), before="movw $hi, 1 * 4\n jmp 9f\n hi: iretw\n 9:\n movl $0xD00, %eax\n movl %eax, %dr1\n movl $0x00F00008, %eax\n movl %eax, %dr7\n")
    # Mask, invert and edge, with clocks: an enabled counter of clocks that are running counts each (mask 1), none (mask 2), each (mask 2 inverted), once (edge)
    CLOCKS = "cpuid_\n rdtsc\n movl %eax, %ebx\n movl $2, %ecx\n rdpmc\n movl %eax, %esi\n movw $300, %cx\n 1: loop 1b\n rdtsc\n movl %eax, %edi\n movl $2, %ecx\n rdpmc\n subl %esi, %eax\n subl %ebx, %edi\n outl %eax, $0x80\n say %edi"
    for name, bits, test in (("clocks", 0, lambda c, t: abs(c - t) < 40), ("clocks-mask-1", 1 << 24, lambda c, t: abs(c - t) < 40), ("clocks-mask-2", 2 << 24, lambda c, t: c == 0),
                             ("clocks-inverted", 2 << 24 | 1 << 23, lambda c, t: abs(c - t) < 40), ("clocks-edge", 1 << 18, lambda c, t: c == 0)):
        rule("perf." + name, "OPT: counter mask, INV, E", ".macro cpuid_\n pushal\n cpuid\n popal\n .endm\n" + wr(0xC0010002, EN | 0x76 | bits) + CLOCKS, None, seeds=2,
             check=lambda got, n, m, w, test=test: None if len(got) == 2 and test(*got) else "got %s" % got)
    rule("perf.hlt", T + ": 76h, clocks without Halt", wr(0xC0010000, EN | 0x76) + "xorl %ecx, %ecx\n rdpmc\n movl %eax, %ebx\n go\n hlt\n xorl %ecx, %ecx\n rdpmc\n subl %ebx, %eax\n outl %eax, $0x80", None,
         [("nmi", 5000, 4)], check=lambda got, n, m, w: None if got[0] == "H" and got[2] < 2500 else "got %s" % got, seeds=2)
    rule("perf.edge", "OPT: E counts how often a condition begins", wr(0xC0010000, EN | 1 << 18 | 0x76) + "go\n hlt\n xorl %ecx, %ecx\n rdpmc\n outl %eax, $0x80", None, [("nmi", 2000, 4)],
         check=lambda got, n, m, w: None if got[0] == "H" and got[2] == 2 else "got %s" % got, seeds=2)
    rule("perf.intr", T + ": CFh", wr(0xC0010003, EN | 0xCF) + "sti\n go\n spin\n movl $3, %ecx\n rdpmc\n outl %eax, $0x80", "A 21:w 1", [("intr", 20, 9000)])
    rule("perf.carry", "OPT: 48 bits", wr(0xC0010000, EN | 0xC0) + wr(0xC0010004, 0xFFFFFFFFFFFF) + "nop\n nop\n" + "movl $0xC0010004, %ecx\n rdmsr\n say %edx", "0", seeds=2)
    rule("perf.rdpmc-4", "243192: exception 13", USE + "movl $4, %ecx\n rdpmc\n say $1\n movl $0x80000000, %ecx\n rdpmc\n say $2", "0xD 1 0xD 2", extra=SKIP, seeds=1)


def levels(pm, pmx, LEVEL0, END):
    """RDPMC and CR4.PCE; what is for level 0"""
    PCE = [("    movl %cr0, %eax\n    orl $0x80000000, %eax\n", "    movl $0x100, %eax\n    movl %eax, %cr4\n    movl %cr0, %eax\n    orl $0x80000000, %eax\n")]
    fault = lambda got, n, m, w: None if got[:1] == [13 << 16] else "got %s" % got[:4]
    for name, pmode, tables, want in (("level3-off", [], [], None), ("level3-on", PCE, [], "1"), ("level0-off", LEVEL0, [], "1")):
        pmx("pce." + name, "OPT: CR4.PCE", "movl $0, %ecx\n rdpmc\n say $1\n" + END, want, pmode, tables, seeds=1, limit=0x100, check=None if want else fault)
    for name in ("wbinvd", "invd"):
        pm("level3." + name, "243192: exception 13 at level 3", name + "\n say $1\n", None, seeds=1, limit=0x100, check=lambda got, n, m, w: None if got[:1] == [13 << 16] and not {"W", "I"} & set(got) else "got %s" % got[:4])


def flushes(rule):
    BIG = "movw $0x2000, %ax\n movw %ax, %fs\n"
    FILL = BIG + "xorw %si, %si\n movl $0x11223344, %eax\n 1: movl %eax, %fs:(%si)\n addw $64, %si\n cmpw $0x2000, %si\n jne 1b\n"
    LOOK = "xorw %si, %si\n xorl %ebx, %ebx\n 1: cmpl $0xA5A5A5A5, %fs:(%si)\n jne 2f\n incl %ebx\n 2: addw $64, %si\n cmpw $0x1000, %si\n jne 1b\n say %ebx\n"
    for off, name in (0, "l2"), (NO_L2, "no-l2"):
        rule("wbinvd.%s" % name, "243192; 8.18", FILL + "wbinvd\n outb %al, $0x9A\n" + LOOK + "say %fs:0x1040", "W 64 0x11223344", flags=off, seeds=3)
        # Lines of the last sets leave at last, and are still in the bus unit when the special cycle gets there
        rule("wbinvd.%s-last" % name, "8.18: memory has everything before the special cycle", "movw $0x3000, %ax\n movw %ax, %fs\n movw $0xFC00, %si\n 1: movl %esi, %fs:(%si)\n addw $64, %si\n jnz 1b\n wbinvd\n say $1", "W 1", flags=off, seeds=6)
        rule("wbinvd.%s-control" % name, "without it the caches keep the lines", FILL + "outb %al, $0x9B\n" + LOOK + "say %fs:0x1040", "0 0x11223344", flags=off, seeds=1)
        rule("invd.%s" % name, "243192; 8.18: nothing is written", BIG + "movl $0x55555555, %fs:0x40\n wbinvd\n movl $0x66666666, %fs:0x40\n movl $0x77777777, %fs:0x3040\n invd\n say %fs:0x40\n say %fs:0x3040",
             "W I 0x55555555 0", flags=off, seeds=3)
        rule("wbinvd.%s-twice" % name, "8.18", FILL + "wbinvd\n wbinvd\n movl $7, %fs:0\n wbinvd\n say %fs:0", "W W W 7", flags=off, seeds=1)
        # Code in the I-cache: the device writes INC BX (43h) ... here A5h (MOVSW) over it
        rule("wbinvd.%s-code" % name, "8.18: the I-cache, too", BIG + "movb $0xCB, %fs:0\n lcall $0x2000, $0\n wbinvd\n movb $0x43, %fs:0\n movb $0xCB, %fs:1\n xorl %ebx, %ebx\n lcall $0x2000, $0\n lcall $0x2000, $0\n say %ebx", "W 2",
             flags=off, seeds=2)
    rule("wbinvd.intr", "8.18: an interrupt waits", FILL + "sti\n go\n wbinvd\n n: say $1", None, [("intr", 200, 60000)],
         check=lambda got, n, m, w: None if got[0] == "W" and got[1] == "A" and got[2] == (21 << 16 | n["n"]) and got[3] == 1 else "got %s" % got, seeds=2)


def machine_check(rule, pmx, bus):
    ON = wr(0x17B, 0xF) + wr(0x408, 3) + "movl $0x40, %eax\n movl %eax, %cr4\n"
    BIG = "movw $0x2000, %ax\n movw %ax, %fs\n"
    # 96 KB are more than the D-cache: the second round comes from the L2
    SWEEP = ("3: movw $0x2000, %ax\n 2: movw %ax, %fs\n xorw %si, %si\n 1: movl %fs:(%si), %ebx\n addw $64, %si\n cmpw $0x8000, %si\n jne 1b\n addw $0x800, %ax\n cmpw $0x3800, %ax\n jne 2b\n")
    HAND = "hm: movw $0x7000, %sp\n" + rd(0x17A) + "movl $0x409, %ecx\n rdmsr\n andl $0xFFFF, %eax\n outl %eax, $0x80\n andl $0xBFFFFFFF, %edx\n say %edx\n done"
    H = "movw $hm, 18 * 4\n"
    LATE = "movw $3000, %cx\n 1: loop 1b\n"
    L2 = ("0x10A", "l2", 0)
    for code, name, flags in (L2, ("0x800", "bus", NO_L2)) if bus else (L2,):
        two, one = [("two", 300, 20000)], [("one", 300, 2000)]
        status = lambda pin_bits: [code, hex(pin_bits)]
        rule("mc.%s-two" % name, "243192 ch. 13: exception 18", H + ON + SWEEP + "go\n" + SWEEP + LATE + "say $0xBAD", ["4", "0"] + status(0xB2000000), two, extra=HAND, flags=flags, seeds=2)
        rule("mc.%s-two-off" % name, "243192 ch. 13: MCE = 0 is a shutdown", H + ON + "xorl %eax, %eax\n movl %eax, %cr4\n" + SWEEP + "go\n" + SWEEP + LATE + "say $0xBAD", "D", two, extra=HAND, flags=flags, seeds=2)
        rule("mc.%s-two-again" % name, "243192 ch. 13: MCIP is 1", H + ON + wr(0x17A, 4) + SWEEP + "go\n" + SWEEP + LATE + "say $0xBAD", "D", two, extra=HAND, flags=flags, seeds=2)
        rule("mc.%s-not-enabled" % name, "243192 ch. 13: only the log", H + ON + wr(0x408, 0) + SWEEP + "go\n" + SWEEP + LATE + rd(0x17A) + "movl $0x409, %ecx\n rdmsr\n andl $0xFFFF, %eax\n outl %eax, $0x80\n andl $0xBFFFFFFF, %edx\n say %edx\n",
             ["0", "0"] + status(0xA2000000), two, extra=HAND, flags=flags, seeds=2)
        rule("mc.%s-bank-off" % name, "243192 ch. 13: MCG_CTL", H + ON + wr(0x17B, 0xB) + SWEEP + "go\n" + SWEEP + LATE + "say $1", "1", two, extra=HAND, flags=flags, seeds=1)
        rule("mc.%s-one" % name, "243192 ch. 13: corrected, no exception", H + ON + SWEEP + "go\n" + SWEEP + LATE + "movl $0x409, %ecx\n rdmsr\n andl $0xFFFF, %eax\n outl %eax, $0x80\n andl $0xBFFFFFFF, %edx\n say %edx\n"
             + wr(0x408, 0), status(0x90000000), one, extra=HAND, flags=flags, seeds=2)
    rule("mc.clear", "243192 ch. 13: 0 clears the status", H + ON + SWEEP + "go\n" + SWEEP + "outb %al, $0x91\n" + LATE + wr(0x409, 0) + rd(0x409), "0 0", [("one", 20, 0), ("one", "w", 0x91, 1, 1)], extra=HAND, seeds=1)


def init(rule, BIG, AT_RESET, GDT):
    """INIT# keeps the caches and these registers"""
    regs = (0x10, 5 << 32), (0x200, 0xF12345006), (0x277, 0x0706050401000706), (0x408, 3), (0x17B, 15), (0x17A, 1), (0x175, 0x12345678), (0xC0000080, 1), (0xC0000081, 0x1111222233334444), (0xC0010000, 0x8700C0), (0xC0010004, 77), \
        (0xC0010010, 0x1C0000)
    code = "".join(wr(n, v) for n, v in regs)
    want = ["0x10", "0xABCD", "5"] + [x for n, v in regs[1:] for x in halves(v)]
    rule("init.keeps", "DS table 10; 8.14", BIG + AT_RESET + code + "movl $0xABCD, 0xB40\n go\n spin\n say $1", want, [("init", 20, 4)], limit=0x8000, seeds=2,
         extra=GDT + "init:\n say %cr0\n say 0xB40\n movl $0x10, %ecx\n rdmsr\n say %edx\n" + "".join(rd(n) for n, v in regs[1:]) + "done")


def saved_flags(rule):
    """RSM brings all flags back, also those that only PUSHF shows. Found by SMI# at random in test_real.py"""
    for name, before, want in (("df", "std", 0x402), ("df-cf", "std\n stc", 0x403), ("none", "cld\n clc", 2), ("iopl-nt", "pushw $0x7402\n popfw", 0x7402)):
        rule("rsm.flags-" + name, "PRM table 31", "pushw $2\n popfw\n %s\n go\n spin\n pushfw\n popw %%ax\n movzwl %%ax, %%eax\n cld\n say %%eax" % before, "S s %#x" % want,
             [("smi", 20, 4)], smm="xorl %eax, %eax\n rsm\n")

    # It does not check EIP: the fetch faults, in the program. Found in the same way after an instruction that ends at FFFFh
    for eip in 0x10000, 0x12345678:
        rule("rsm.eip-%x" % eip, "8.16; GUIDE: RSM knows no fault", "movw $gp, 13 * 4\n go\n spin\n say $0xBAD", "S s %#x" % (eip & 0xFFFF), [("smi", 20, 4)], extra="gp: popw %ax\n movzwl %ax, %eax\n say %eax\n done",
             smm="movl $0x3FF00, %%ebx\n movl $%#x, 0xF0(%%ebx)\n rsm\n" % eip)


def halt_again(rule):
    """The second SMI# is there before RSM has gone back to Halt: that one came out of Halt too. Found by SMI# at random in test_prot.py"""
    SMM = "say $5\n outb %al, $0x98\n movw $400, %cx\n loop .\n movl $0x3FF00, %ebx\n movzwl 2(%ebx), %eax\n outl %eax, $0x80\n rsm\n"
    rule("hlt.smi-twice", "DS 10.6", "go\n hlt\n n: say $1", "H S 5 1 s S 5 1 s H 2:n 1", [("smi", 40, 4), ("smi", "w", 0x98, 10, 4), ("nmi", 6000, 4)], smm=SMM)


def locks(rule, bus):
    """LOCK and XCHG while another processor adds to the same words, each one time in each round"""
    N = 1500
    END = "outb %al, $0x9C\n movw $3000, %cx\n 1: loop 1b\n"
    for flag, x, name in ((0x10000000, 0xE000, "line"), (0x40000000, 0xE03E, "two-lines")):
        def race(op, code, mine, before="", lock=True, **more):
            """mine: what the program adds to both words"""
            def check(got, n, m, w):
                lo, hi, rounds = got[-1] & 0xFFFF, got[-1] >> 16, got[-2]
                other = rounds + mine
                # Without LOCK something has to be lost, or the test would show nothing
                good = lo == other and hi == other if lock else lo < other or hi < other
                return None if rounds > 20 and good else "got %s, %d rounds, want %d" % ([lo, hi], rounds, other)
            rule("lock.%s-%s" % (op, name), "PRM LOCK; 9.11", "movw $0x2000, %%ax\n movw %%ax, %%fs\n xorl %%ebp, %%ebp\n %s movl $%d, %%edi\n 3: %s decl %%edi\n jnz 3b\n %s say %%fs:0xF000\n addl %%fs:%#x, %%ebp\n say %%ebp\n"
                 % (before, N, code.replace("X", "%%fs:%#x" % x).replace("%%", "%"), END, x), None, flags=flag, seeds=4, check=check, **more)
        if not bus:
            continue
        race("none", "addl $0x10001, X\n", N, lock=False)
        race("add", "lock addl $0x10001, X\n", N)
        race("sub", "lock subl $0xFFFEFFFF, X\n", N)
        race("xadd", "movl $0x10001, %eax\n lock xaddl %eax, X\n", N)
        race("cmpxchg", "movl X, %eax\n 4: leal 0x10001(%eax), %ebx\n lock cmpxchgl %ebx, X\n jnz 4b\n", N)
        race("xchg", "xorl %eax, %eax\n xchgl %eax, X\n addl %eax, %ebp\n", 0)                        # takes what is there
        race("bits", "lock btsl $31, X\n lock btrl $31, X\n lock btcl $15, X\n lock btcl $15, X\n", 0)
        race("bits-reg", "movl $31, %eax\n lock btsl %eax, X\n lock btrl %eax, X\n lock btcl %eax, X\n lock btcl %eax, X\n", 0)
        race("inc", "lock incw X\n lock addw $1, %fs:0xE002\n", N) if name == "line" else None
        if name == "line":                      # ASSUMPTION A117: not in two lines
            race("cmpxchg8b", "movl X, %eax\n movl %fs:0xE004, %edx\n 4: leal 0x10001(%eax), %ebx\n movl %edx, %ecx\n lock cmpxchg8b X\n jnz 4b\n", N)
        else:                                   # the second four bytes are in both lines, and they are what counts
            race("cmpxchg8b", "movl %fs:0xE03A, %eax\n movl X, %edx\n 4: movl %eax, %ebx\n leal 0x10001(%edx), %ecx\n lock cmpxchg8b %fs:0xE03A\n jnz 4b\n", N)
