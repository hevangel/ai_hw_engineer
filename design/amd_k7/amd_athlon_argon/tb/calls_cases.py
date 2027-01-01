"""Protection cases for what the K7 has beyond the cases that all x86 cores of the repository share: SYSCALL and SYSRET,
SYSENTER and SYSEXIT, their registers, paging with PAE and its PDPTEs, and alignment checks.

Format and environment are those of design/i486_reference/tb/privilege (base32.s). Sources: SYS is AMD 21086 (SYSCALL and SYSRET),
SEI Intel 243191 (SYSENTER, SYSEXIT), PRM Intel 243192; A.. are assumptions of ../spec/spec.md. `alone`: why QEMU, which runs the
other cases too, is not asked.
"""
C = []
GP, UD = dict(vec=0xD, err=0, mark=0), dict(vec=6, mark=0)
OK0, OK3 = dict(vec=None, mark=1), dict(vec=0x30, mark=1)


def add(name, src, entry, body, alone="", **exp):
    if "sys:" not in body:
        body += "\n.code32\nsys: ud2"
    C.append(dict(name=name, entry=entry, body=body, src=src, only=None, exp=exp, note="", alone=alone))


def r0(name, src, code, alone="", **exp):
    add(name, src, "", "body:\n" + code + "\ndone0", alone, **exp)


def r3(name, src, setup, code, efl=2, alone="", tail="", **exp):
    add(name, src, setup + "\nring3 efl=%#x\n" % efl, "body:\n" + code + "\ndone3\n" + tail, alone, **exp)


def v86(name, src, setup, code, efl=0x20002, alone="", tail="", **exp):
    add(name, src, setup + "\nv86 efl=%#x\n" % efl, ".code16\nbody:\n" + code + "\ndonev\n.code32\n" + tail, alone, **exp)


def msr(number, low, high=0):
    return "movl $%#x,%%ecx; movl $%s,%%eax; movl $%#x,%%edx; wrmsr\n" % (number, low, high)


SCE = msr(0xC0000080, 1)
STAR = msr(0xC0000081, "sys", 0x00180008)
CALL = SCE + STAR
ENTER = msr(0x174, 8) + msr(0x175, 0x6E00) + msr(0x176, "sys")
# What the first instructions behind a transfer see. MOV from CR0 needs level 0
SEE = "movl %eax,%ss:0x550; movl %cs,%eax; movl %eax,%ss:0x540; movl %ss,%eax; movl %eax,%ss:0x544; movl %ecx,%ss:0x548; " \
      "movl %esp,%ss:0x530; pushf; popl %eax; movl %eax,%ss:0x54c; "
SYS0 = "sys: " + SEE + "movl %cr0,%eax; done0\n"

# ---- SYSCALL and SYSRET ----
S = "SYS, SYSCALL"
FL = "movb $1,%al; testb %al,%al; "                # only bit 1 of the flags is 1
r3("call.syscall", S, CALL, "movl $0x1234567,%eax; syscall; back: nop", efl=0x3202, tail=SYS0,
   **OK0, m540=8, m544=0x10, m548="back", m54c=0x3002, m530=0x7F00, m550=0x1234567)
r3("call.syscall-keeps-other-flags", S, CALL, "stc; syscall; back: nop", efl=0x40AD6, tail=SYS0, **OK0, m548="back", m54c=0x408D7)
r3("call.syscall-without-sce", S, STAR, "syscall", tail=SYS0, **UD)
r3("call.syscall-reads-no-descriptor", S + ": no checks", SCE + msr(0xC0000081, "sys", 0x00180060), "syscall; back: nop",
   tail="sys: movl $0x55,%ss:0x12000; " + SEE + "done0\n", **OK0, m540=0x60, m544=0x68, m12000=0x55)
v86("call.syscall-from-v86", S, CALL, "syscall; back: nop", efl=0x23202, tail=SYS0, **OK0, m540=8, m544=0x10, m548="back", m54c=0x3002)
r0("call.syscall-ring0", S, CALL + FL + "sti; syscall; back: ud2\n" + SYS0, **OK0, m540=8, m544=0x10, m548="back", m54c=2)
S = "SYS, SYSRET"
USER = "body: " + SEE + "done3\n"
for name, setup in ("", ""), ("-interrupts-were-on", "sti; "):
    add("call.sysret" + name, S, CALL, FL + setup + "stc; movl $body,%ecx; sysret\n" + USER, "", **OK3, m540=0x1B, m544=0x23, m548="body", m54c=0x203, m530=0x7000)
add("call.sysret-is-level-3", S, CALL, "movl $body,%ecx; sysret\nbody: movl %cr0,%eax; done3", "", **GP, m510=0x1B, m50c="body")
add("call.sysret-iopl-counts", S, CALL, "movl $body,%ecx; sysret\nbody: cli; done3", "", **GP, m510=0x1B, m50c="body")
add("call.sysret-code-is-flat", S + ": base 0, 4 GB", SCE + msr(0xC0000081, 0, 0x00900008), "movl $body,%ecx; sysret\nbody: " + SEE + "done3", "",
    **OK3, m540=0x93, m544=0x9B)
r0("call.sysret-without-sce", S, STAR + "movl $body,%ecx; sysret", **UD)
r3("call.sysret-ring3", S, CALL, "movl $body,%ecx; sysret", **GP)
r3("call.sysret-ring3-without-sce", S + ": SCE comes first", "", "sysret", alone="QEMU looks at the level first", **UD)
v86("call.sysret-v86", S, CALL, "sysretl", **GP)
r3("call.round-trip", "SYS", CALL, "movl $50,%ebx; xorl %edi,%edi\n1: syscall; incl %edi; decl %ebx; jnz 1b; movl %edi,%ss:0x544", efl=0x202,
   tail="sys: pushl %ecx; incl %ss:0x540; popl %ecx; sysret\n", **OK3, m540=50, m544=50, m514=0x246)

# ---- SYSENTER and SYSEXIT ----
S = "SEI, SYSENTER"
SEES = "sys: movl %esp,%ebx; " + SEE + "movl %cr0,%eax; done0\n"
r3("call.sysenter", S, ENTER, "movl $0x77,%ecx; stc; sysenter", efl=0x3202, tail=SEES, **OK0, m540=8, m544=0x10, m548=0x77, m530=0x6E00, m54c=0x3003)
v86("call.sysenter-from-v86", S, ENTER, "sysenter", efl=0x23202, tail=SEES, **OK0, m540=8, m544=0x10, m530=0x6E00, m54c=0x3002)
r0("call.sysenter-ring0", S, ENTER + FL + "sti; sysenter; ud2\n" + SEES, **OK0, m540=8, m544=0x10, m530=0x6E00, m54c=2)
r3("call.sysenter-rpl-is-0", S, ENTER + msr(0x174, 0xB), "sysenter", tail=SEES, **OK0, m540=8, m544=0x10)
r3("call.sysenter-reads-no-descriptor", S, ENTER + msr(0x174, 0x60), "sysenter", tail="sys: movl $0x55,%ss:0x12000; " + SEE + "done0\n",
   **OK0, m540=0x60, m544=0x68, m12000=0x55)
for name, value in ("0", 0), ("3", 3), ("10000h", 0x10000):
    for level in 3, 0:
        code = ENTER + msr(0x174, value)
        add("call.sysenter-ring%d-cs-is-%s" % (level, name), S + ": #GP(0) if CS_MSR[15:2] is 0", code + ("\nring3\n" if level else ""),
            "body: sysenter; done0\nsys: done0", "QEMU looks at the whole register" if value else "", **GP)
S = "SEI, SYSEXIT"
OUT = "movl $body,%edx; movl $0x7d00,%ecx; sysexit\n"
for name, setup, flags in ("", "", 3), ("-interrupts-stay-on", "sti; ", 0x203):
    add("call.sysexit" + name, S, ENTER, FL + setup + "stc; " + OUT + USER, "", **OK3, m540=0x1B, m544=0x23, m530=0x7D00, m548=0x7D00, m54c=flags)
add("call.sysexit-is-level-3", S, ENTER, OUT + "body: movl %cr0,%eax; done3", "", **GP, m510=0x1B, m50c="body")
add("call.sysexit-reads-no-descriptor", S, ENTER + msr(0x174, 0x80), OUT + "body: movl $0x55,%ss:0x12000; " + SEE + "done3", "",
    **OK3, m540=0x93, m544=0x9B, m12000=0x55)
r3("call.sysexit-ring3", S, ENTER, OUT, **GP)
v86("call.sysexit-v86", S, ENTER, "sysexit", **GP)
r0("call.sysexit-cs-is-0", S, "movl $body,%edx; sysexit", **GP)
REAL = "movl $gp16,0x34; lidt idt0; ljmp $0x28,$1f\n.code16\n1: movw $0x10,%%ax; movw %%ax,%%ss; movw %%ax,%%ds; movl %%cr0,%%eax; andl $0xfffffffe,%%eax; " \
       "movl %%eax,%%cr0; ljmp $0,$2f\n2: xorw %%ax,%%ax; movw %%ax,%%ss; movw %%ax,%%ds; bad: %s; movw $2,0x544; hlt; jmp .\n" \
       "gp16: popw 0x540; movw $1,0x53c; hlt; jmp .\nidt0: .word 0x3ff; .long 0\n.code32"
for name in "sysenter", "sysexit":
    r0("call.%s-real-mode" % name, "SEI: #GP(0) if CR0.PE is 0", ENTER + REAL % name, **OK0, m540="bad", m544=0)

# ---- Registers ----
S = "SYS; SEI; PRM, RDMSR and WRMSR"
READ = "movl $%#x,%%ecx; movl $0x99,%%eax; movl $0x99,%%edx; rdmsr; movl %%eax,0x540; movl %%edx,0x544"
for number, low, high in (0xC0000080, 1, 0), (0xC0000081, 0x89ABCDEF, 0x1234567), (0x174, 0x1234, 0), (0x175, 0xFEDCBA98, 0), (0x176, 0x87654321, 0):
    r0("msr.%x" % number, S, msr(number, "%#x" % low, high) + READ % number, **OK0, m540=low, m544=high)
    r3("msr.%x-ring3-read" % number, S, "", READ % number, **GP)
    r3("msr.%x-ring3-write" % number, S, "", msr(number, 0), **GP)
r0("msr.efer-after-reset", S, READ % 0xC0000080, **OK0, m540=0, m544=0)
for name, low, high in ("bit-1", 3, 0), ("bit-8", 0x101, 0), ("bit-31", 0x80000001, 0), ("bit-32", 1, 1):
    r0("msr.efer-reserved-" + name, "SYS: other bits are reserved", "movl $hk,HOOK\n" + msr(0xC0000080, "%#x" % low, high) +
       "hk: addl $4,%esp; " + READ % 0xC0000080, "QEMU ignores these bits", vec=0xD, err=0, mark=1, m540=0)
for number in 0xC0000082, 0x173, 0x177, 0x80000080:
    r0("msr.%x-read" % number, "PRM: #GP(0)", READ % number, "QEMU has more registers or returns 0", **GP)
    r0("msr.%x-write" % number, "PRM: #GP(0)", msr(number, 0), "QEMU ignores it", **GP)

# ---- PAE. PDPT at C000h, a second one at C020h, directory D000h, table E000h: the first megabyte is mapped to itself, 90000h to 11000h ----
TABLES = """jmp 1f
.org 0xc000; .quad 0xd001
.org 0xc020; .quad 0xd001
.org 0xd000; .quad 0xe007, 0x87
.org 0xe000; .set p, 0
.rept 256; .quad p << 12 | 7; .set p, p + 1; .endr
1: movl $0x11007,0xe480; movl $0x9003,0xe048; movl $0xa005,0xe050; movl $0,0xe488
"""
PAE = "movl $0x20,%eax; movl %eax,%cr4; "
CR3 = "movl $0xc000,%eax; movl %eax,%cr3; "
PG = "movl %cr0,%eax; orl $0x80000000,%eax; movl %eax,%cr0; jmp 9f; 9: "
ON = TABLES + PAE + CR3 + PG
LOAD = "movl %s,%%eax; movl %%eax,0x540; "
S = "PRM 3.8"
r0("pae.on", S, ON + LOAD % "0x90000", **OK0, m540=0xAAAAAAAA)
r0("pae.2mb", S, ON + LOAD % "0x211000", **OK0, m540=0xAAAAAAAA)
r0("pae.second-gigabyte", S, "movl $0xd001,0xc008; " + ON + LOAD % "0x40011000", **OK0, m540=0xAAAAAAAA)
r0("pae.pdpte-not-present", S, ON + LOAD % "0x40011000", vec=0xE, err=0, mark=0, m528=0x40011000)
r0("pae.pte-not-present", S, ON + LOAD % "0x91234", vec=0xE, err=0, mark=0, m528=0x91234)
r3("pae.user-reads", S, ON, "movl %ss:0x90000,%eax; movl %eax,%ss:0x540", **OK3, m540=0xAAAAAAAA)
r3("pae.user-reads-supervisor-page", S, ON, "movl %ss:0x9000,%eax", vec=0xE, err=5, mark=0, m528=0x9000)
r3("pae.user-writes-read-only", S, ON, "movl %eax,%ss:0xa010", vec=0xE, err=7, mark=0, m528=0xA010)
r3("pae.user-loads-segment", S + "; the GDT is read with the rights of the supervisor", ON +
   "movl $0x1003,0xe008; movl $0x9003,0xe048; movl %cr3,%eax; movl %eax,%cr3; ", "movl $0x23,%eax; movw %ax,%es; movl %es:0x90000,%eax; movl %eax,%ss:0x540",
   **OK3, m540=0xAAAAAAAA)
HOOK = "movl $hk,HOOK; "
AFTER = "hk: movl %cr0,%eax; shrl $31,%eax; movl %eax,0x540; movl %cr3,%eax; movl %eax,0x544; movl %cr4,%eax; movl %eax,0x548"
ALONE = "QEMU has no PDPTE registers"
for bit in 1, 2, 5, 6, 7, 8, 36, 63:
    bad = "movl $%#x,0xc010; movl $%#x,0xc014; " % (1 | 1 << bit & 0xFFFFFFFF, 1 << bit >> 32)
    r0("pae.pdpte-reserved-bit-%d" % bit, "PRM 3.8.1 and 5.12, #GP; A95", HOOK + bad + ON + "\nud2\n" + AFTER, ALONE,
       vec=0xD, err=0, mark=1, m540=0, m544=0xC000, m548=0x20)
r0("pae.pdpte-reserved-not-present", "PRM figure 3-18: bits of an entry that is not present are available", "movl $0x1e6,0xc010; " + ON, **OK0)
r0("pae.pdpte-available-bits", "PRM figure 3-21", "movl $0xde19,0xc000; " + ON + LOAD % "0x90000", **OK0, m540=0xAAAAAAAA)
bad = "movl $0xd003,0xc020; movl $0xc020,%eax; movl %eax,%cr3; "
r0("pae.cr3-with-bad-pdpte", "PRM 5.12, #GP; A95", HOOK + ON + bad + "ud2\n" + AFTER, ALONE, vec=0xD, err=0, mark=1, m540=1, m544=0xC000)
r0("pae.cr3-bad-leaves-the-old-ones", "A95", "movl $hk,HOOK; movl $0xd001,0xc008; " + ON + "movl $0,0xc028; " + bad + "ud2\nhk: " + LOAD % "0x40011000", ALONE,
   vec=0xD, err=0, mark=1, m540=0xAAAAAAAA)
r0("pae.pdptes-are-registers", "PRM 3.8.1: loaded with CR3", "movl $hk,HOOK; " + ON + "movl $0xd001,0xc008; " + LOAD % "0x40011000" + "ud2\n"
   "hk: movl %cr3,%eax; movl %eax,%cr3; " + LOAD % "0x40011000", ALONE, vec=0xE, err=0, mark=1, m540=0xAAAAAAAA)
# The same tables read as 32-bit ones: directory C000h, table D000h, page 0 is at E000h. The four PDPTEs are at C020h, which 32-bit paging
# ignores: it would set the accessed bits of the entries that it uses, and they are reserved in PDPTEs
OLD = TABLES.replace(".quad 0xe007, 0x87\n", ".quad 0xe007; .set p, 2; .rept 254; .long p << 12 | 7; .set p, p + 1; .endr\n") + CR3.replace("c000", "c020") + PG
r0("pae.cr4-while-paging", "A95", OLD + PAE + "jmp 3f; 3: " + LOAD % "0x90000", **OK0, m540=0xAAAAAAAA)
r0("pae.task-switch-loads-pdptes", "PRM 6.2.1: CR3 of the task", ON + "movl $0xd001,0xc028; movl $0xc020,0x241c; ljmp $0x38,$0\n"
   "task_b: movl 0x40011000,%eax; movl %eax,0x540; movl $1,MARK; cli", vec=0xD, err=0, mark=1, m540=0xAAAAAAAA)

# ---- Alignment ----
AM = "movl %cr0,%eax; orl $0x40000,%eax; movl %eax,%cr0\n"
S, AC = "PRM 5.12, #AC", dict(vec=0x11, err=0, mark=0, alone="QEMU 8.2 does not check alignment")
for name, code, exp in (
        ("word-odd", "movw %ss:0x7001,%ax", AC), ("word-even", "movw %ss:0x7002,%ax", OK3), ("byte", "movb %ss:0x7003,%al", OK3),
        ("dword-2", "movl %ss:0x7002,%eax", AC), ("dword-4", "movl %ss:0x7004,%eax", OK3), ("write", "movl %eax,%ss:0x7002", AC),
        ("read-write", "incw %ss:0x7001", AC), ("push", "subl $2,%esp; pushl %eax", AC), ("pop", "subl $2,%esp; popl %eax", AC),
        ("string", "movl $0x7000,%esi; movl $0x7102,%edi; movl $3,%ecx; cld; rep movsl", AC), ("lea", "leal 0x7001,%eax", OK3)):
    r3("ac." + name, S, AM, code, efl=0x40002, **exp)
r3("ac.am-off", S, "", "movl %ss:0x7001,%eax", efl=0x40002, **OK3)
r3("ac.flag-off", S, AM, "movl %ss:0x7001,%eax", **OK3)
r3("ac.popf-turns-it-on", S, AM, "pushl $0x40002; popf; bad: movl %ss:0x7001,%eax", **AC, m50c="bad")
v86("ac.v86", S + ", level 3", AM, "movl %cs:0x7001,%eax", efl=0x60002, **AC)
r3("ac.handler-has-an-odd-stack", S + ": level 0", AM + "movl $0x6ff1,0x2004; ", "nop", efl=0x40002, **OK3)
r3("ac.odd-gdt", S + ": tables are read as level 0", AM + "movl $0x1000,%esi; movl $0x10801,%edi; movl $0xd0,%ecx; cld; rep movsb; lgdt gdt1; jmp 1f\n"
   "gdt1: .word 0xcf; .long 0x10801\n1: ", "movl $0x23,%eax; movw %ax,%es; movw %es:0x7000,%ax", efl=0x40002, **OK3)
r3("ac.before-page-fault", "A80", AM + ON, "movl %ss:0x91001,%eax", efl=0x40002, **AC)

# ---- Two task state segments and the GDT 256 KB apart: three lines of one set of the L2 (specification 9.10, A98) ----
add("task.three-lines-of-one-set", "PRM 6.3", """cld; movl $0x1000,%esi; movl $0x80000,%edi; movl $0x34,%ecx; rep movsl
movl $0x2000,%esi; movl $0x40000,%edi; movl $0x22,%ecx; rep movsl; movl $0x2400,%esi; movl $0xc0000,%edi; movl $0x1a,%ecx; rep movsl
movw $0,0x80032; movb $4,0x80034; movb $0x89,0x80035; movw $0,0x8003a; movb $12,0x8003c; lgdt gdt1; movl $0x30,%eax; ltr %ax; jmp body
gdt1: .word 0xcf; .long 0x80000""", "body: ljmp $0x38,$0\ntask_b: movl $7,%ss:0x540; done3", **OK3, m540=7)

# ---- Every type and level of a descriptor with every level of a selector, for a program at level 0 and 3: 512 results per program.
# GDT at 80000h; entries 20h to 9Fh: S and type, then DPL. Results at 12800h ----


def right(op, access, rpl, cpl):
    """What Intel's rules (PRM 4.4 to 4.10; volume 2, LAR, LSL, VERR, MOV, JMP) say: 0 or the value, or an exception as vector << 16 | code"""
    s, kind, dpl, need = access >> 4 & 1, access & 15, access >> 5 & 3, max(rpl, cpl)
    code, bit2, bit1 = s and kind & 8, kind & 4, kind & 2
    conforming = code and bit2
    visible = conforming or dpl >= need
    if op == "verr":
        return int(bool(s and (not code or bit1) and visible))
    if op == "verw":
        return int(bool(s and not code and bit1 and visible))
    if op in ("lar", "lsl"):
        ok = visible and (s or kind in ((1, 2, 3, 4, 5, 9, 11, 12) if op == "lar" else (1, 2, 3, 9, 11)))
        return (0xC00000 | access << 8 if op == "lar" else 0xFFFFFFFF) if ok else 1
    if op == "ds":
        return bool(s and (not code or bit1) and visible)
    if op == "ss":
        return bool(s and not code and bit1 and dpl == rpl == cpl)
    return bool(code and (dpl <= cpl if conforming else dpl == cpl and rpl <= cpl))       # jmp


OPS = {"verr": "verr %si; setz %al; movzbl %al,%eax", "verw": "verw %si; setz %al; movzbl %al,%eax",
       "lar": "movl $1,%eax; larl %esi,%ecx; jnz 3f; movl %ecx,%eax; 3:", "lsl": "movl $1,%eax; lsll %esi,%ecx; jnz 3f; movl %ecx,%eax; 3:",
       "ds": "movl $3f,%ebx; movw %si,%ds; xorl %eax,%eax; 3:",
       "ss": "movl $3f,%ebx; movw %si,%ss; movw %bp,%ss; xorl %eax,%eax; 3:",
       "jmp": "movl $3f,%ebx; movw %si,%ss:0x564; ljmp *%ss:0x560; there: ljmp *%ss:0x568; back: xorl %eax,%eax; 3:"}
TABLE = """cld; movl $0x1000,%%esi; movl $0x80000,%%edi; movl $0x34,%%ecx; rep movsl
movl $0x80100,%%edi; xorl %%ecx,%%ecx
1: movl $0xffff,(%%edi); movl %%ecx,%%eax; shrl $2,%%eax; movl %%ecx,%%edx; andl $3,%%edx; shll $5,%%edx; orl %%edx,%%eax; orb $0x80,%%al
%s
shll $8,%%eax; orl $0xcf0000,%%eax; movl %%eax,4(%%edi); addl $8,%%edi; incl %%ecx; cmpl $128,%%ecx; jb 1b
lgdt gdt1; movl $hk,HOOK; %s; jmp 4f; gdt1: .word 0x4ff; .long 0x80000
hk: movl %%ss:0x504,%%eax; shll $16,%%eax; orl %%ss:0x508,%%eax; movl $0,%%ss:0x500; movl %%ebx,(%%esp); iret
4:
"""
# JMP to gates and task state segments: only those that level 3 may not use; the others would lead somewhere else
SKIP = "".join("cmpb $%#x,%%dl; je 6f; " % x for x in (1, 4, 5, 9, 12))
for op, code in OPS.items():
    for cpl in 0, 3:
        exp = dict(vec=None, mark=1) if cpl == 0 else dict(vec=0x30, mark=1)
        for i in range(512):
            access, rpl = 0x80 | i >> 4 | (i >> 2 & 3) << 5, i & 3
            if op == "jmp" and access & 31 in (1, 4, 5, 9, 12) and (cpl == 0 or access >> 5 & 3 == 3):
                access &= 0xE0
            x = right(op, access, rpl, cpl)
            if op in ("ds", "ss", "jmp"):
                x = 0 if x else 0xD << 16 | 0x100 + (i >> 2 << 3)
            exp["m%x" % (0x12800 + 4 * i)] = x
        setup = TABLE % ("movb %al,%dl; andb $0x1f,%dl; " + SKIP + "jmp 7f; 6: "
                         + ("movb %al,%dl; andb $0x60,%dl; cmpb $0x60,%dl; jne 7f; " if cpl else "") + "andb $0xe0,%al; 7:" if op == "jmp" else "",
                         "movl $there,0x560; movl $back,0x568; movw $%#x,0x56c" % (0x1B if cpl else 8) if op == "jmp" else "nop")
        loop = "body: movl %ss,%ebp; movl $0x100,%esi; movl $0x12800,%edi\n1: " + code + "\nmovl %eax,%ss:(%edi); addl $4,%edi; incl %esi; " \
            "testl $4,%esi; jz 2f; addl $4,%esi; 2: cmpl $0x500,%esi; jb 1b; movl $0,%ss:HOOK\n"
        add("table.%s-level-%d" % (op, cpl), "PRM 4.4 to 4.10", setup + ("ring3\n" if cpl else ""), loop + ("done3" if cpl else "done0"), **exp)
QUIRK = "QEMU leaves the level of the descriptor in CS"
r3("gate.call-to-conforming-code", "PRM 4.8.4: conforming code runs at the level of the caller; A85", "movw $conf3,0x10b8; movw $0x88,0x10ba", "lcall $0xb8,$0",
   tail="conf3: movl %cs,%eax; movl %eax,%ss:0x540; movl %ss,%eax; movl %eax,%ss:0x544; lret\n", alone=QUIRK, **OK3, m540=0x8B, m544=0x23)
r3("gate.conforming-code-stays-level-3", "PRM 4.8.4", "movw $conf3,0x10b8; movw $0x88,0x10ba", "lcall $0xb8,$0", tail="conf3: movl %cr0,%eax; done3\n", alone=QUIRK, **GP, m510=0x8B)
v86("gate.int-from-v86-to-conforming-code", "PRM 16.3.1.1: #GP(selector) if the handler is not level 0 or is conforming", "movw $0x88,0x1982", "int $0x30", efl=0x23002,
    vec=0xD, err=0x88, mark=0, m510=0)
for what, access in ("tss32", 0x89), ("tss16", 0x81), ("task-gate", 0x85), ("call-gate", 0x8C):
    for op in "ljmp", "lcall":
        for dpl, rpl in (0, 3), (1, 2):
            r0("level.%s-to-%s-dpl-%d-rpl-%d" % (op, what, dpl, rpl), "PRM 4.8, 6.3: the DPL must not be below CPL or RPL",
               "movl $0x67,0x10b8; movl $%#x,0x10bc; %s $%#x,$0" % (access << 8 | dpl << 13, op, 0xB8 | rpl), vec=0xD, err=0xB8, mark=0)

# ---- A fault after a task switch, when the old task can no longer be started again (specification 8.11). The error code goes to the new stack ----
TO_TASK = "movl $0xc000,0x241c; movl $0x380000,0x1868; movl $0x8500,0x186c; movl $%#x,0x2438; "
r3("task.error-code-on-its-stack", "PRM 6.4, 7.12", ON + TO_TASK % 0x92800, "movl $0x10,%eax; movw %ax,%ds",
   tail="task_b: popl %eax; movl %eax,%ss:0x540; movl %esp,%ss:0x544; done3\n", **OK3, m540=0x10, m544=0x92800)
r3("task.error-code-on-an-absent-page", "PRM 6.3: the fault belongs to the new task; A99", ON + TO_TASK % 0x91800, "movl $0x10,%eax; movw %ax,%ds", tail="task_b: done3\n",
   vec=0xE, err=6, mark=0, m528=0x917FC, m50c="task_b", m510=0x1B, alone="A99: QEMU pushes as supervisor")

for op in "ljmp", "lcall":
    for what, access in ("tss32", 0x89), ("tss16", 0x81):
        r0("task.%s-to-%s-in-the-ldt" % (op, what), "SDM volume 3, 7.2.2: a task state segment is only described in the GDT",
           "movl $0x24000067,0x3010; movl $%#x,0x3014; %s $0x14,$0" % (access << 8, op), alone="QEMU 8.2 switches", vec=0xD, err=0x14, mark=0)
