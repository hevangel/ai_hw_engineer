"""32-bit cases: (name, setup+entry, body code, expected, source). `body` runs in ring 3,
V86 or ring 0. Expected keys: vec, err (hex; vec None = no exception), mark, ivt, io,
and mNNN = memory word at NNN. All expectations come from the i486 Programmer's
Reference Manual (1990) sections named in the last field."""
C = []
def add(name, entry, body, src, only=None, xfail="", **exp):
    C.append(dict(name=name, entry=entry, body=body, src=src, only=only, exp=exp, note=xfail))
R3 = "ring3\n"
R3I = "ring3 efl=0x3002\n"
V0 = "v86\n"
V3 = "v86 efl=0x23002\n"
def r3(n, code, src, entry=R3, **e): add(n, entry, "body:\n" + code + "\ndone3", src, **e)
def v(n, code, src, entry=V0, **e): add(n, entry, ".code16\nbody:\n" + code + "\ndonev", src, **e)
def r0(n, code, src, **e): add(n, "", "body:\n" + code + "\ndone0", src, **e)
GP = dict(vec=0xd, err=0, mark=0)
OK3 = dict(vec=0x30, mark=1)
OKV = dict(vec=0xd, err=0, mark=1)          # the closing HLT always faults in V86
UD = dict(vec=6, mark=0)
OK0 = dict(vec=None, mark=1)
# --- controls
r3("ctl.ring3-entry-and-int", "nop", "control", **OK3, m510=0x1b, m51c=0x23, m518=0x7f00, m524=8)
v("ctl.v86-entry", "nop", "control", **OKV, m520=0, m524=8)
r0("ctl.ring0", "nop", "control", **OK0)
# --- privileged instructions at CPL 3 (6.6.1: #GP(0) unless CPL = 0)
S = "486 PRM 6.6.1"
for n, c in [("hlt", "hlt"), ("mov-r-cr0", "movl %cr0,%eax"), ("mov-cr0-r", "movl $0x11,%eax; movl %eax,%cr0"),
             ("mov-r-cr2", "movl %cr2,%eax"), ("mov-cr3-r", "xorl %eax,%eax; movl %eax,%cr3"),
             ("lgdt", "lgdt gdtr"), ("lidt", "lidt idtr"), ("lmsw", "movl $1,%eax; lmsw %ax"), ("clts", "clts"),
             ("lldt", "movl $0x50,%eax; lldt %ax"), ("ltr", "movl $0x38,%eax; ltr %ax"),
             ("mov-r-dr7", "movl %dr7,%eax"), ("mov-dr0-r", "xorl %eax,%eax; movl %eax,%dr0")]:
    r3("cpl3." + n, c, S, **GP)
for n, c in [("invd", "invd"), ("wbinvd", "wbinvd"), ("invlpg", "invlpg 0x7000")]:
    r3("cpl3." + n, c, S, only="486", **GP)
r3("cpl3.unprivileged-reads", "smsw %ax; sgdt 0x7000; sidt 0x7008; sldt %bx; movl %ebx,0x540; str %bx; movl %ebx,0x544",
   "486 PRM SGDT/SIDT/SLDT/STR/SMSW: no privilege check", **OK3)
# --- IOPL
S = "486 PRM 8.3.1, CLI/STI"
r3("iopl0.cli", "cli", S, **GP); r3("iopl0.sti", "sti", S, **GP)
r3("iopl3.cli-sti", "sti; cli", S, entry=R3I, **OK3)
r3("iopl0.popf-raises-iopl", "pushl $0x3202; popf; pushf; popl %eax; andl $0x3200,%eax; movl %eax,0x540",
   "486 PRM 8.3.1: POPF changes IOPL only at CPL 0 and IF only if CPL <= IOPL", **OK3, m540=0)
r3("iopl0.iret-raises-iopl", "pushl $0x3202; pushl $0x1b; pushl $1f; iret; 1: pushf; popl %eax; andl $0x3200,%eax; movl %eax,0x540",
   "486 PRM IRET: same rule as POPF", **OK3, m540=0)
r3("iopl3.popf-drops-if-only", "pushl $0x0002; popf; pushf; popl %eax; andl $0x3200,%eax; movl %eax,0x540",
   "486 PRM 8.3.1: IOPL stays 3 at CPL 3", entry="ring3 efl=0x3202\n", **OK3, m540=0x3000)
S = "486 PRM 8.3.2 I/O permission bit map"
r3("io.allowed", "inb $0x40,%al; outb %al,$0x41", S, **OK3, io=2)
r3("io.denied", "outb %al,$0x80", S, **GP, io=0)
r3("io.word-straddles-denied", "inw $0x7f,%ax", S, **GP, io=0)
r3("io.beyond-map", "movl $0x100,%edx; inb %dx,%al", S, **GP, io=0)
r3("io.map-last-byte-needs-following-byte", "inb $0xf8,%al", S + ": the processor reads two bytes for every access", **GP, io=0)
r3("io.iopl3-skips-map", "outb %al,$0x80", S, entry=R3I, **OK3, io=1)
r3("io.string-denied", "movl $0x80,%edx; movl $0x7000,%edi; insb", S, **GP, io=0)
r3("chain.popf-then-port", "pushl $0x3002; popf; outb %al,$0x80", "486 PRM 8.3: ring 3 cannot grant itself I/O", **GP, io=0)
# --- segment protection
S = "486 PRM 6.2.1/6.2.2"
r3("seg.write-read-only-data", "movl $0x5b,%eax; movw %ax,%ds; movl $1,0x7000", S, **GP)
r3("seg.write-code", "movl $1,%cs:0x7000", S, **GP)
r3("seg.read-execute-only", "movl %cs:0x7000,%eax", S, entry="ring3\n", **OK3)
r3("seg.limit-read", "movl $0x63,%eax; movw %ax,%ds; movl 0x1000,%eax", S, **GP)
r3("seg.limit-straddle", "movl $0x63,%eax; movw %ax,%ds; movl 0xffe,%eax", S, **GP)
r3("seg.expand-down-below-limit", "movl $0x83,%eax; movw %ax,%ds; movl 0x800,%eax", S, **GP)
r3("seg.expand-down-valid", "movl $0x83,%eax; movw %ax,%ds; movl 0x7000,%eax", S, **OK3)
r3("seg.null-ds-use", "xorl %eax,%eax; movw %ax,%ds; movl 0x7000,%eax", S, **GP)
r3("seg.stack-limit", "movl $0x63,%eax; movw %ax,%ss; movl $0x2000,%esp; pushl $1", S + ": #SS(0)", vec=0xc, err=0, mark=0)
r3("seg.code-limit-jmp-far", "ljmp $0x93,$0x1800", "486 PRM JMP: #GP(0) if offset beyond the limit", **GP)
r3("seg.load-dpl0-into-ds", "movl $0x10,%eax; movw %ax,%ds", "486 PRM 6.3: #GP(selector)", vec=0xd, err=0x10, mark=0)
r3("seg.load-dpl0-into-ss", "movl $0x10,%eax; movw %ax,%ss", "486 PRM MOV: #GP(selector)", vec=0xd, err=0x10, mark=0)
r3("seg.load-null-ss", "xorl %eax,%eax; movw %ax,%ss", "486 PRM MOV: #GP(0)", **GP)
r3("seg.load-gate-into-ds", "movl $0x73,%eax; movw %ax,%ds", "486 PRM MOV: #GP(selector)", vec=0xd, err=0x70, mark=0)
r3("seg.load-beyond-gdt", "movl $0x203,%eax; movw %ax,%ds", "486 PRM MOV: #GP(selector)", vec=0xd, err=0x200, mark=0)
r3("seg.load-exec-only-into-ds", "movl $0xa3,%eax; movw %ax,%ds", "486 PRM MOV: #GP(selector)", vec=0xd, err=0xa0, mark=0)
r3("seg.load-not-present", "movl $0x6b,%eax; movw %ax,%ds", "486 PRM MOV: #NP(selector)", vec=0xb, err=0x68, mark=0)
# --- control transfers
r3("xfer.call-gate-to-ring0", "pushl $0x1111; pushl $0x2222; lcall $0x73,$0", "486 PRM 6.5.1",
   **OK3, m540=8, m544=0x2222, m548=0x1111, m54c=0x23)
r3("xfer.call-gate-dpl0", "lcall $0x7b,$0", "486 PRM CALL: #GP(selector)", vec=0xd, err=0x78, mark=0)
r3("xfer.call-ring0-code", "lcall $0x08,$body", "486 PRM CALL: #GP(selector)", vec=0xd, err=8, mark=0)
r3("xfer.jmp-ring0-code", "ljmp $0x08,$body", "486 PRM JMP: #GP(selector)", vec=0xd, err=8, mark=0)
r3("xfer.call-data-selector", "lcall $0x23,$0", "486 PRM CALL: #GP(selector)", vec=0xd, err=0x20, mark=0)
r3("xfer.conforming-keeps-cpl", "lcall $0x8b,$conf", "486 PRM 6.4: CPL stays 3", **OK3, m540=0x8b)
r3("xfer.int-gate-dpl0", "int $0x31", "486 PRM INT: #GP(vector*8+2)", vec=0xd, err=0x31*8+2, mark=0)
r3("xfer.int-beyond-idt", "int $0x80", "486 PRM INT: #GP(vector*8+2)", vec=0xd, err=0x80*8+2, mark=0)
r3("xfer.retf-to-ring0", "pushl $0x08; pushl $body; lret", "486 PRM RET: #GP(selector)", vec=0xd, err=8, mark=0)
r3("xfer.iret-to-ring0", "pushl $2; pushl $0x08; pushl $body; iret", "486 PRM IRET: #GP(selector)", vec=0xd, err=8, mark=0)
r3("xfer.iret-vm-image-at-cpl3", "pushl $0x20002; pushl $0x1b; pushl $1f; iret; 1: pushf; popl %eax; andl $0x20000,%eax; movl %eax,0x540",
   "486 PRM IRET: VM changes only at CPL 0", **OK3, m540=0)
r3("xfer.popf-vm", "pushl $0x20002; popf; pushf; popl %eax; andl $0x20000,%eax; movl %eax,0x540", "486 PRM POPF: VM unchanged", **OK3, m540=0)
D0 = "ring3 ds=0x10\n"
r3("xfer.iret-outer-nulls-ds", "movl %ds,%eax; movl %eax,%ss:0x540; movl 0x7000,%eax", "486 PRM IRET: DS/ES with DPL < CPL become null", entry=D0, **GP, m540=0)
add("xfer.retf-outer-nulls-ds", "pushl $0x23; pushl $0x7f00; pushl $0x1b; pushl $body; lret\n",
    "body: movl %ds,%eax; movl %eax,%ss:0x540; movl 0x7000,%eax\ndone3", "486 PRM RET: DS/ES with DPL < CPL become null", **GP, m540=0)
# --- LAR/LSL/VERR/ARPL
S = "486 PRM 6.7"
r3("ptr.lar-lsl-hidden-dpl0", "movl $0x10,%eax; lar %eax,%ebx; setz 0x540; lsl %eax,%ebx; setz 0x544; verr %ax; setz 0x548; movl $0x5b,%eax; verw %ax; setz 0x54c; verr %ax; setz 0x550",
   S, **OK3, m540=0, m544=0, m548=0, m54c=0, m550=1)
r3("ptr.arpl", "movw $0x10,%ax; movw $0x1b,%bx; arpl %bx,%ax; movzwl %ax,%eax; movl %eax,0x540", S, **OK3, m540=0x13)
# --- paging
P = "486 PRM 6.8 page-level protection, 9.9.14 error code"
def pg(n, code, src=P, entry=R3, **e): add(n, entry, "body:\n" + code + "\ndone3", src, **e); C[-1]["paging"] = 1
def pg0(n, code, src=P, **e): r0(n, code, src, **e); C[-1]["paging"] = 1
pg("page.control", "movl 0x7000,%eax", **OK3)
pg("page.user-reads-supervisor", "movl 0x9100,%eax", vec=0xe, err=5, mark=0, m528=0x9100)
pg("page.user-writes-supervisor", "movl $1,0x9100", vec=0xe, err=7, mark=0, m528=0x9100)
pg("page.user-writes-read-only", "movl $1,0xa100", vec=0xe, err=7, mark=0, m528=0xa100)
pg("page.user-push-supervisor", "movl $0x9100,%esp; pushl $0x55", vec=0xe, err=7, mark=0, m90fc=0)
pg("page.user-far-call-pushes-supervisor", "movl $0x9100,%esp; lcall $0x1b,$1f; 1:", vec=0xe, err=7, mark=0, m90f8=0, m90fc=0)
pg("page.user-int-same-ring-pushes-supervisor", "movl $0x9100,%esp; int $0x32", vec=0xe, err=7, mark=0, m90f4=0, m90fc=0)
pg("page.user-pusha-supervisor", "movl $0x9100,%esp; pusha", vec=0xe, err=7, mark=0, m90fc=0)
pg0("page.kernel-writes-read-only-wp0", "movl $0x77,0xa100", **OK0, ma100=0x77)
pg0("page.kernel-writes-read-only-wp1", "movl %cr0,%eax; orl $0x10000,%eax; movl %eax,%cr0; movl $0x77,0xa100", "486 PRM 6.8.3 CR0.WP", only="486", vec=0xe, err=3, mark=0)
r3("ac.user-misaligned", "movl %fs:0x7001,%eax", "486 PRM 9.9.16: #AC when AM = 1, AC = 1, CPL 3", only="486",
   entry="movl %cr0,%eax; orl $0x40000,%eax; movl %eax,%cr0; movl $0x23,%eax; movw %ax,%fs\nring3 efl=0x40002\n", vec=0x11, err=0, mark=0)
r0("ac.ring0-never", "movl %cr0,%eax; orl $0x40000,%eax; movl %eax,%cr0; pushl $0x40002; popf; movl 0x7001,%eax", "486 PRM 9.9.16: only at CPL 3", only="486", **OK0)
# --- V86
S = "486 PRM 23.4"
for n, c in [("cli", "cli"), ("sti", "sti"), ("pushf", "pushfw"), ("popf", "popfw"), ("int-n", "int $0x30"), ("iret", "iretw")]:
    v("v86.iopl0-" + n, c, S + ": IOPL-sensitive, #GP(0)", **GP, ivt=0)
for n, c in [("hlt", "hlt"), ("mov-r-cr0", "movl %cr0,%eax"), ("clts", "clts"), ("lgdt", "data32 lgdt gdtr"), ("lmsw", "lmsw %ax"), ("mov-r-dr7", "movl %dr7,%eax")]:
    v("v86.iopl3-" + n, c, "486 PRM 23.1: V86 runs at CPL 3, #GP(0)", entry=V3, **GP)
for n, c in [("lldt", "lldt %ax"), ("ltr", "ltr %ax"), ("sldt", "sldt %ax"), ("str", "str %ax"), ("lar", "larw %ax,%bx"), ("lsl", "lslw %ax,%bx"), ("verr", "verr %ax"), ("arpl", "arpl %ax,%bx")]:
    v("v86.ud-" + n, c, "486 PRM 23.1/instruction pages: #UD in V86", **UD)
v("v86.iopl0-int3", "int3", "486 PRM 23.4: INT3 is not IOPL-sensitive", vec=3, mark=0, ivt=0)
v("v86.iopl0-into", "movb $0x7f,%al; incb %al; into", "486 PRM 23.4: INTO is not IOPL-sensitive", vec=4, mark=0, ivt=0)
v("v86.iopl3-int-n-uses-idt", "int $0x30", "486 PRM 23.3.2: INT n goes through the protected-mode IDT to ring 0", entry=V3, vec=0x30, mark=0, ivt=0)
v("v86.iopl3-int-n-gate-dpl0", "int $0x31", "486 PRM INT: gate DPL is checked, V86 is CPL 3", entry=V3, vec=0xd, err=0x31*8+2, mark=0, ivt=0)
v("v86.int-to-handler-not-ring0", "int $0x34", "486 PRM INT: #GP(CS selector) if the V86 handler DPL is not 0", entry=V3, vec=0xd, err=0x18, mark=0, ivt=0)
v("v86.iopl3-pushf-shows-iopl", "pushfw; popw %ax; andw $0x3000,%ax; movw %ax,0x540", S, entry=V3, **OKV, m540=0x3000)
v("v86.iopl3-popf-keeps-iopl", "pushw $2; popfw; pushfw; popw %ax; andw $0x3000,%ax; movw %ax,0x540", S, entry=V3, **OKV, m540=0x3000)
v("v86.io-allowed-iopl0", "inb $0x40,%al", "486 PRM 23.5.1: only the bit map counts", **OKV, io=1)
v("v86.io-denied-iopl3", "inb $0x80,%al", "486 PRM 23.5.1: only the bit map counts", entry=V3, **GP, io=0)
v("v86.offset-over-ffff", "movl $0x10000,%ebx; movw (%ebx),%ax", "486 PRM 23.1: 64K segments, #GP", **GP)
v("v86.word-at-ffff", "movw 0xffff,%ax", "486 PRM 23.1: 64K segments, #GP", **GP)
v("v86.frame", "movw $0x111,%ax; movw %ax,%ds; movw $0x222,%ax; movw %ax,%es; movw $0x333,%ax; movw %ax,%fs; movw $0x444,%ax; movw %ax,%gs; hlt",
   "486 PRM figure 23-3", **GP, m6ffc=0x444, m6ff8=0x333, m6ff4=0x111, m6ff0=0x222, m6fec=0, m6fe8=0x7f00, m520=0)
r0("v86.iretd-eip-over-ffff", "pushl $0; pushl $0; pushl $0; pushl $0; pushl $0; pushl $0x7f00; pushl $0x20002; pushl $0; pushl $0x18000; iret",
   "486 PRM IRET, stack return to V86: instruction pointer not within limits, #GP(0)", vec=0xd, err=0, mark=0, m510=8)
# --- double fault, shutdown
r0("df.gp-with-bad-gate", "movw $0,0x186d; movb $0,0x186d; movl $0x200,%eax; movw %ax,%ds", "486 PRM 9.9.8: #GP then #NP is #DF(0)", vec=8, err=0, mark=0)
r0("df.triple-fault", "movb $0,0x186d; movb $0,0x1845; movl $0x200,%eax; movw %ax,%ds", "486 PRM 9.9.8: shutdown", vec=None, mark=0, end="STOP")
# --- tasks. Task B body is `task_b`, V86 task body is `task_v`.
TB = "movl $0x08,tb_cs; movl $0x10,tb_ss; movl $0x10,tb_ds; movl $0x10,tb_es; movl $0x6b00,tb_esp;"
r0("task.jmp-to-ring3", "ljmp $0x38,$0; task_b: movl %ds,%eax; movl %eax,0x540; done3; body2:", "486 PRM 7.5", **OK3, m540=0x23, m510=0x1b)
r3("task.jmp-dpl0-tss-from-ring3", "ljmp $0x38,$0", "486 PRM JMP: #GP(selector)", vec=0xd, err=0x38, mark=0)
r3("task.call-gate-from-ring3", "lcall $0x9b,$0; task_b=.", "486 PRM 7.4 task gate DPL 3 is usable", **OK3)
C[-1]["body"] = "body: lcall $0x9b,$0\n movl $1,%ss:0x540; done3\n task_b: iret"; C[-1]["exp"]["m540"] = 1
r3("task.int-gate-and-iret", "", "486 PRM 7.4/7.6", **OK3, m540=1)
C[-1]["body"] = "body: int $0x33\n movl $1,%ss:0x540; done3\n task_b: iret"
r0("task.nested-iret-at-ring0", TB + "lcall $0x38,$0; movl $1,0x540; movb 0x103d,%al; movzbl %al,%eax; movl %eax,0x544; done0; task_b: iret",
   "486 PRM 7.6: returns, TSS B available again", **OK0, m540=1, m544=0x89)
r0("task.jmp-busy", "movb $0x8b,0x103d; ljmp $0x38,$0", "486 PRM JMP: #GP(selector) busy TSS", vec=0xd, err=0x38, mark=0)
r0("task.bad-ldt", "movl $0x10,tb_ldt; ljmp $0x38,$0; task_b:", "486 PRM table 7-1: #TS(LDT)", vec=0xa, err=0x10, mark=0)
r0("task.ss-rpl-mismatch", "movl $0x10,tb_ss; ljmp $0x38,$0; task_b:", "486 PRM table 7-1: #TS(SS)", vec=0xa, err=0x10, mark=0)
r0("task.t-bit", TB + "movw $1,tb_t; ljmp $0x38,$0; task_b: nop", "486 PRM 11.3.1.5: debug trap before the first instruction", vec=1, mark=0, **{"m50c": "task_b"})
NPB = ("movl $hook,%ss:HOOK; movl $0x6b,tb_ds; ljmp $0x38,$0\n"
       "hook: movb $0xf3,%ss:0x106d; pushl %ds; movl $0x10,%eax; movw %ax,%ds; movl $1,0x544; popl %ds; addl $4,%esp; addl $-4,%esp; iret\n"
       "task_b: movl %ds,%eax; movl %eax,%ss:0x540\n done3")
r0("task.demand-loaded-ds-handler", "", "486 PRM table 7-1 and 9.9.11: #NP, handler repairs and resumes", vec=0xb, err=0x68, mark=1, m544=1, end="HALT")
C[-1]["body"] = "body: " + NPB
r0("task.v86-task-loads-ldt", "movl $hook,%ss:HOOK; ljmp $0x40,$0\n hook: movl $4,%eax; movw %ax,%es; movl %es:0,%eax; movl %eax,%ss:0x544; sldt %ax; movzwl %ax,%eax; movl %eax,%ss:0x548; done0\n .code16\n task_v: hlt\n.code32",
   "486 PRM 7.5 step 5: LDTR is loaded for every task", vec=0xd, err=0, mark=1, m544=0xbbbbbbbb, m548=0x50)
r0("task.dr7-local-bits-cleared", TB + "movl $1f,%eax; movl %eax,%dr0; movl $0x101,%eax; movl %eax,%dr7; ljmp $0x38,$0; task_b: movl %dr7,%eax; andl $0x55,%eax; movl %eax,0x540; 1: nop",
   "486 PRM 11.2.2: local enables are cleared by every task switch", **OK0, m540=0)
r0("task.dr7-global-bit-survives", TB + "movl $1f,%eax; movl %eax,%dr0; movl $0x202,%eax; movl %eax,%dr7; ljmp $0x38,$0; task_b: nop; 1: nop",
   "486 PRM 11.2.2: control", vec=1, mark=0)
r0("task.jmp-clears-nt", TB + "movl $0x4002,tb_efl; ljmp $0x38,$0; task_b: pushf; popl %eax; andl $0x4000,%eax; movl %eax,0x540",
   "486 PRM table 7-2 (open question: later Intel text loads NT from the TSS)", **OK0, m540=0)

# --- second batch: inner stacks, stack faults, debug, implicit supervisor accesses
S = "486 PRM CALL/INT, inner stack from the TSS"
T0 = "movl %s,0x2008; "
for n, sel, vec, err in [("null", 0, 10, 0), ("rpl3", 0x13, 10, 0x10), ("dpl3", 0x20, 10, 0x20), ("not-present", 0xa8, 12, 0xa8), ("code", 0x08, 10, 8), ("beyond-gdt", 0x200, 10, 0x200)]:
    add("inner.call-gate-ss0-" + n, "movl $%#x,0x2008; movw $0xe500,0x1806; movw $0xe500,0x%x; movw $0x38,0x%x\nring3\n" % (sel, 0x1804 + 8*vec, 0x1802 + 8*vec),
        "body: pushl $1; pushl $2; lcall $0x73,$0; hlt\ntask_b: popl %eax; movl %eax,0x540; " + "done3", S + ": #TS or #SS(selector), here taken by a task gate", vec=0x30, mark=1, m540=err)
r3("inner.call-gate-null-target", "lcall $0xb3,$0", "486 PRM CALL: #GP(0)", **GP)
r3("inner.call-gate-not-present", "lcall $0xc3,$0", "486 PRM CALL: #NP(gate)", vec=11, err=0xc0, mark=0)
r3("inner.call-gate-to-ring3", "lcall $0xbb,$0", "486 PRM CALL: no stack switch", **OK3, m540=1)
r3("inner.jmp-gate-to-ring0", "ljmp $0x73,$0", "486 PRM JMP: #GP(code selector)", vec=0xd, err=8, mark=0)
r3("inner.int-gate-not-present", "int $0x37", "486 PRM INT: #NP(vector*8+2)", vec=11, err=0x37*8+2, mark=0)
r3("inner.int-round-trip", "movl $0x1234,%ebx; int $0x35; movl %esp,%eax; movl %eax,0x540; movl %ss,%eax; movl %eax,0x544", "486 PRM INT/IRET", **OK3, m540=0x7f00, m544=0x23)
r3("inner.int-286-gate", "int $0x36", "486 PRM INT: 16-bit gate pushes five words", **OK3, m540=0x6ff6, m548=0x7f00)
r3("ret.outer-ss-dpl-mismatch", "nop", "control", **OK3)
for n, ss, vec, err in [("rpl", 0x20, 13, 0x20), ("dpl", 0x13, 13, 0x10), ("null", 0, 13, 0), ("not-present", 0x6b, 12, 0x68)]:
    add("ret.iret-outer-ss-" + n, "", "body: pushl $%#x; pushl $0x7f00; pushl $2; pushl $0x1b; pushl $body; iret\ndone0" % ss, "486 PRM IRET, outer SS checks", vec=vec, err=err, mark=0, m510=8)
add("ret.retf-outer-cs-not-present", "movb $0x7b,0x101d", "body: pushl $0x23; pushl $0x7f00; pushl $0x1b; pushl $body; lret\ndone0", "486 PRM RET: #NP(CS)", vec=11, err=0x18, mark=0, m510=8)
r3("lss.loads-both", "movl $0x7e00,0x7000; movl $0x23,0x7004; lss 0x7000,%esp; movl %esp,0x540", "486 PRM LSS", **OK3, m540=0x7e00)
r3("lds.privileged-selector", "movl $0,0x7000; movl $0x10,0x7004; lds 0x7000,%eax", "486 PRM LDS: #GP(selector)", vec=0xd, err=0x10, mark=0)
r3("dbg.tf-traps-user", "pushl $0x102; popf; nop; nop", "486 PRM 11.3.1.4 single step", vec=1, mark=0, m510=0x1b)
r0("dbg.gd-blocks-mov-dr", "movl $0x2000,%eax; movl %eax,%dr7; movl %dr0,%eax", "486 PRM 11.3.1.3 general-detect fault", vec=1, mark=0)
SUP = "movl $0x%x003,0x%x; movl $0x4000,%%eax; movl %%eax,%%cr3\n"
for n, page, code, e in [("gdt", 1, "movl $0x23,%eax; movw %ax,%es", OK3), ("tss-and-stack", 2, "int $0x35", OK3), ("tss-io-map", 2, "inb $0x40,%al", OK3)]:
    pg("page.system-table-supervisor-" + n, code, "486 PRM 6.8.3: descriptor-table and inner-stack accesses run at supervisor level", entry=SUP % (page, 0x5000 + 4*page) + "ring3\n", **e)
pg("page.user-reads-gdt-directly", "movl 0x1008,%eax", entry=SUP % (1, 0x5004) + "ring3\n", vec=0xe, err=5, mark=0, m528=0x1008)
pg("page.user-pde-supervisor", "nop", "486 PRM 6.8.2: both levels combine", entry="movl $0x5003,0x4000; movl $0x4000,%eax; movl %eax,%cr3\nring3\n", vec=0xe, err=5, mark=0)
pg("page.v86-reads-supervisor", "", "486 PRM 6.8: V86 is user level", vec=0xe, err=5, mark=0, m528=0x9100)
C[-1].update(entry=V0, body=".code16\nbody: movw 0x9100,%ax\ndonev")
v("v86.iopl3-iret", "pushw $0x3202; pushw $0; pushw $1f; iretw; 1: pushfw; popw %ax; andw $0x3200,%ax; movw %ax,0x540", "486 PRM IRET in V86", entry=V3, **OKV, m540=0x3200)
v("v86.iopl3-cli-sti", "sti; pushfw; popw %ax; andw $0x200,%ax; movw %ax,0x540; cli", "486 PRM 23.4.2", entry=V3, **OKV, m540=0x200)
v("v86.iopl3-int3", "int3", "486 PRM INT: gate DPL 3", entry=V3, vec=3, mark=0, ivt=0)
v("v86.iopl3-int-round-trip", "movw $0x111,%ax; movw %ax,%es; int $0x35; movw %es,%ax; movw %ax,0x540", "486 PRM 23.3.2", entry=V3, **OKV, m540=0x111)
v("v86.gp-round-trip", "movw $0x222,%ax; movw %ax,%fs; cli; movw %fs,%ax; movw %ax,0x540", "486 PRM 23.4: monitor skips the instruction and returns",
  entry="movl $hk,%ss:HOOK\nv86\nhk: movl $0,%ss:0x500; movl $0,%ss:HOOK; incl (%esp); iret\n", **OKV, m540=0x222)
v("v86.far-jmp-real-style", "ljmp $0x800,$1f-0x8000; 1: movw %cs,%ax; movw %ax,%ss:0x540; movw $1,%ss:MARK; hlt", "486 PRM 23.1.2: no descriptors", **OKV, m540=0x800)
for n, c in [("invd", "invd"), ("wbinvd", "wbinvd"), ("invlpg", "invlpg 0x7000")]:
    v("v86.iopl3-" + n, c, "486 PRM 23.6 item 18", entry=V3, only="486", **GP)
v("v86.lock-iopl0", "lock incw 0x7000", "486 PRM LOCK: not IOPL-sensitive on the 386/486", **OKV)

# End to end: all system tables and kernel pages are supervisor pages; ring 3 tries to reach ring 0.
KP = "movl $0x1003,0x5004; movl $0x2003,0x5008; movl $0x6003,0x5018; movl $0x4000,%eax; movl %eax,%cr3\nring3\n"
pg("chain.ring3-lidt-to-ring0", """movl $payload,%eax; movw %ax,0x7800; movw $8,0x7802; movl $0x0000ee00,0x7804
 movw $7,0x7810; movl $0x7800,0x7812; lidt 0x7810; int $0
 payload: movl %cs,%eax; movl %eax,%ss:0x540; hlt""", "486 PRM 6.6.1: LIDT at CPL 3 is #GP(0)", entry=KP, vec=0xd, err=0, mark=0, m540=0)
# --- added with the Pentium P5 audit; every 32-bit core must pass them. PM = Intel 241430-004
S = "PM 12.8.3; 486 PRM 6.8"
pg("page.user-lret-reads-supervisor", "movl $0x9100,%esp; lret", S, entry="movl $1f,%ss:0x9100; movl $0x1b,%ss:0x9104; jmp 2f; 1: movl $1,%ss:0x540; int $0x30; 2:\nring3\n", vec=14, err=5, m540=0)
pg("page.user-iret-reads-supervisor", "movl $0x9100,%esp; iret", S, entry="movl $1f,%ss:0x9100; movl $0x1b,%ss:0x9104; movl $2,%ss:0x9108; jmp 2f; 1: movl $1,%ss:0x540; int $0x30; 2:\nring3\n", vec=14, err=5, m540=0)
pg("page.user-near-ret-reads-supervisor", "movl $0x9100,%esp; ret", S + " (control)", vec=14, err=5, mark=0)
pg("page.call-gate-copies-supervisor-parameters", "movl $0x9100,%esp; lcall $0x73,$0", S + ": the caller's stack is not an inner stack", entry="movl $0x5ec4e7,%ss:0x9100\nring3\n", vec=14, err=5, m544=0)
r0("task.ldt-granularity", "movl $0x31000000,0x1050; movl $0x00808200,0x1054; movl $8,tb_cs; movl $0x10,tb_ss; movl $4,tb_ds; ljmp $0x38,$0; task_b: movl 0,%eax; movl %eax,%ss:0x540; int $0x30",
   "PM 12.2: G scales the limit of every segment descriptor", vec=0x30, m540=0xbbbbbbbb)
v("v86.instruction-crosses-64k", "nop", "PM 9.4: executing past the end of CS is vector 13", entry="movb $0xb0,%ss:0xffff; movb $0x55,%ss:0x10000; movb $0xf4,%ss:0x10001; pushl $0; pushl $0; pushl $0; pushl $0; pushl $0; pushl $0x7f00; pushl $0x20002; pushl $0; pushl $0xffff; iret\n", vec=13, err=0, m50c=0xffff)
