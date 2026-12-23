"""80286 cases, 16-bit. Sources: Intel 80286 and 80287 Programmer's Reference Manual
(210498-005), sections and Appendix B pseudocode."""
C = []
def add(name, entry, body, src, only=None, **exp): C.append(dict(name=name, entry=entry, body=body, src=src, only=only, exp=exp))
def r3(n, code, src, entry="ring3\n", only=None, **e): add(n, entry, "body:\n" + code + "\ndone3", src, only, **e)
def r0(n, code, src, only=None, **e): add(n, "", "body:\n" + code + "\ndone0", src, only, **e)
GP = dict(vec=0xd, err=0, mark=0); OK3 = dict(vec=0x30, mark=1); OK0 = dict(vec=None, mark=1)
R3I = "ring3 fl=0x3002\n"
r3("ctl.ring3-entry-and-int", "nop", "control", **OK3, m510=0x1b, m51c=0x23, m518=0x7f00, m524=8)
S = "286 PRM 10.3"
for n, c in [("hlt", "hlt"), ("lgdt", "lgdt gdtr"), ("lidt", "lidt idtr"), ("lmsw", "movw $1,%ax; lmsw %ax"), ("clts", "clts"),
             ("lldt", "movw $0x50,%ax; lldt %ax"), ("ltr", "movw $0x38,%ax; ltr %ax")]: r3("cpl3." + n, c, S, **GP)
r3("cpl3.loadall", ".byte 0x0f,0x05", "Intel LOADALL note: CPL 0 only", only="286", **GP)
r3("cpl3.unprivileged-reads", "smsw %ax; sgdt 0x7000; sidt 0x7008; sldt %bx; movw %bx,0x540; str %bx; movw %bx,0x544", S, **OK3, m540=0x48, m544=0x30)
r3("iopl0.cli", "cli", S, **GP); r3("iopl0.sti", "sti", S, **GP)
r3("iopl0.in", "inb $0x40,%al", S, only="286", **GP, io=0); r3("iopl0.out", "outb %al,$0x40", S, only="286", **GP, io=0)
r3("iopl0.outs", "movw $0x7000,%si; movw $0x40,%dx; outsb", S, only="286", **GP, io=0)
r3("iopl0.lock", "lock incw 0x7000", S + ": LOCK is trusted on the 286", only="286", **GP)
r3("iopl3.cli-sti-in-lock", "sti; cli; inb $0x40,%al; lock incw 0x7000", S, entry=R3I, **OK3, io=1)
r3("iopl0.popf", "pushw $0x3202; popf; pushf; popw %ax; andw $0x3200,%ax; movw %ax,0x540", S, **OK3, m540=0)
r3("iopl0.iret", "pushw $0x3202; pushw $0x1b; pushw $1f; iret; 1: pushf; popw %ax; andw $0x3200,%ax; movw %ax,0x540", S, **OK3, m540=0)
r3("iopl3.popf", "pushw $0x0202; popf; pushf; popw %ax; andw $0x3200,%ax; movw %ax,0x540", S, entry=R3I, **OK3, m540=0x3200)
S = "286 PRM 7.2/7.4"
r3("seg.write-read-only-data", "movw $0x5b,%ax; movw %ax,%ds; movw $1,0x7000", S, **GP)
r3("seg.write-code", "movw $1,%cs:0x7000", S, **GP)
r3("seg.limit-read", "movw $0x63,%ax; movw %ax,%ds; movw 0x1000,%ax", S, **GP)
r3("seg.limit-straddle", "movw $0x63,%ax; movw %ax,%ds; movw 0xfff,%ax", S, **GP)
r3("seg.expand-down-below-limit", "movw $0x83,%ax; movw %ax,%ds; movw 0x800,%ax", S, **GP)
r3("seg.expand-down-valid", "movw $0x83,%ax; movw %ax,%ds; movw 0x7000,%ax", S, **OK3)
r3("seg.null-ds-use", "xorw %ax,%ax; movw %ax,%ds; movw 0x7000,%ax", S, **GP)
r3("seg.stack-limit", "movw $0x63,%ax; movw %ax,%ss; movw $0x2000,%sp; pushw $1", S, vec=12, err=0, mark=0)
r3("seg.code-limit-jmp-far", "ljmp $0x93,$0x1800", S, **GP)
B = "286 PRM App. B"
for n, sel, vec, err in [("dpl0-into-ds", 0x10, 13, 0x10), ("gate-into-ds", 0x73, 13, 0x70), ("beyond-gdt", 0x203, 13, 0x200), ("exec-only-into-ds", 0xa3, 13, 0xa0), ("not-present", 0x6b, 11, 0x68)]:
    r3("seg.load-" + n, "movw $%#x,%%ax; movw %%ax,%%ds" % sel, B, vec=vec, err=err, mark=0)
for n, sel, vec, err in [("dpl0", 0x10, 13, 0x10), ("null", 0, 13, 0), ("rpl0", 0x20, 13, 0x20), ("read-only", 0x5b, 13, 0x58), ("not-present", 0x6b, 12, 0x68)]:
    r3("seg.load-ss-" + n, "movw $%#x,%%ax; movw %%ax,%%ss" % sel, B, vec=vec, err=err, mark=0)
r3("xfer.call-gate-to-ring0", "pushw $0x1111; pushw $0x2222; lcall $0x73,$0", B, **OK3, m540=8, m544=0x2222, m548=0x1111, m54c=0x23)
for n, c, vec, err in [("call-gate-dpl0", "lcall $0x7b,$0", 13, 0x78), ("call-ring0-code", "lcall $0x08,$body", 13, 8), ("jmp-ring0-code", "ljmp $0x08,$body", 13, 8),
    ("call-data-selector", "lcall $0x23,$0", 13, 0x20), ("int-gate-dpl0", "int $0x31", 13, 0x31*8+2), ("int-beyond-idt", "int $0x80", 13, 0x80*8+2),
    ("int-gate-not-present", "int $0x37", 11, 0x37*8+2), ("retf-to-ring0", "pushw $8; pushw $body; lret", 13, 8), ("iret-to-ring0", "pushw $2; pushw $8; pushw $body; iret", 13, 8),
    ("gate-null-target", "lcall $0xb3,$0", 13, 0), ("gate-not-present", "lcall $0xc3,$0", 11, 0xc0), ("jmp-gate-to-ring0", "ljmp $0x73,$0", 13, 8), ("jmp-tss-dpl0", "ljmp $0x38,$0", 13, 0x38)]:
    r3("xfer." + n, c, B, vec=vec, err=err, mark=0)
r3("xfer.conforming-keeps-cpl", "lcall $0x8b,$conf", "286 PRM 11.2", **OK3, m540=0x8b)
r3("xfer.gate-to-ring3", "lcall $0xbb,$0", B, **OK3, m540=1)
r3("xfer.int-round-trip", "int $0x35; movw %sp,0x540; movw %ss,0x544", B, **OK3, m540=0x7f00, m544=0x23)
r3("xfer.iret-outer-nulls-ds", "movw %ds,%ss:0x540; movw 0x7000,%ax", B, entry="ring3 ds=0x10\n", **GP, m540=0)
add("xfer.retf-outer-nulls-ds", "pushw $0x23; pushw $0x7f00; pushw $0x1b; pushw $body; lret\n", "body: movw %ds,%ss:0x540; movw 0x7000,%ax\ndone3", B, **GP, m540=0)
for n, ss, vec, err in [("rpl", 0x20, 13, 0x20), ("dpl", 0x13, 13, 0x10), ("null", 0, 13, 0), ("not-present", 0x6b, 12, 0x68)]:
    add("ret.iret-outer-ss-" + n, "", "body: pushw $%#x; pushw $0x7f00; pushw $2; pushw $0x1b; pushw $body; iret\ndone0" % ss, B, vec=vec, err=err, mark=0, m510=8)
for n, sel, vec, err in [("null", 0, 10, 0), ("rpl3", 0x13, 10, 0x10), ("dpl3", 0x20, 10, 0x20), ("not-present", 0xa8, 12, 0xa8), ("code", 0x08, 10, 8), ("beyond-gdt", 0x200, 10, 0x200)]:
    add("inner.ss0-" + n, "movw $%#x,0x2004; movw $0xe500,0x%x; movw $0x38,0x%x\nring3\n" % (sel, 0x1804 + 8*vec, 0x1802 + 8*vec),
        "body: pushw $1; pushw $2; lcall $0x73,$0; hlt\ntask_b: popw %ax; movw %ax,0x540; done3", B + " CALL, taken by a task gate", vec=0x30, mark=1, m540=err)
r3("ptr.lar-lsl-verr", "movw $0x10,%ax; lar %ax,%bx; pushf; popw 0x540; andw $0x40,0x540; movw $0x5b,%ax; verw %ax; pushf; popw 0x544; andw $0x40,0x544; verr %ax; pushf; popw 0x548; andw $0x40,0x548", "286 PRM 11.3", **OK3, m540=0, m544=0, m548=0x40)
r3("ptr.arpl", "movw $0x10,%ax; movw $0x1b,%bx; arpl %bx,%ax; movw %ax,0x540", "286 PRM 7.4.4", **OK3, m540=0x13)
r3("dbg.tf-traps-user", "pushw $0x102; popf; nop; nop", "286 PRM 9.7.1", vec=1, mark=0, m510=0x1b)
r0("df.gp-with-bad-gate", "movb $0,0x186d; movw $0x200,%ax; movw %ax,%ds", "286 PRM 9.6.2", vec=8, err=0, mark=0)
r0("df.triple-fault", "movb $0,0x186d; movb $0,0x1845; movw $0x200,%ax; movw %ax,%ds", "286 PRM 9.6.2: shutdown", vec=None, mark=0, end="STOP")
TB = "movw $0x08,tb_cs; movw $0x10,tb_ss; movw $0x10,tb_ds; movw $0x10,tb_es; movw $0x6b00,tb_sp;"
T = "286 PRM 8.3-8.5"
r0("task.jmp-to-ring3", "ljmp $0x38,$0; task_b: movw %ds,0x540; done3; body2:", T, **OK3, m540=0x23, m510=0x1b)
r3("task.call-gate-from-ring3", "", T, **OK3, m540=1); C[-1]["body"] = "body: lcall $0x9b,$0; movw $1,%ss:0x540; done3\n task_b: iret"
r3("task.int-gate-and-iret", "", T, **OK3, m540=1); C[-1]["body"] = "body: int $0x33; movw $1,%ss:0x540; done3\n task_b: iret"
r0("task.nested-iret", TB + "lcall $0x38,$0; movw $1,0x540; movb 0x103d,%al; xorb %ah,%ah; movw %ax,0x544; done0; task_b: iret", T, **OK0, m540=1, m544=0x81)
r0("task.jmp-busy", "movb $0x83,0x103d; ljmp $0x38,$0", T, vec=13, err=0x38, mark=0)
r0("task.bad-ldt", "movw $0x10,tb_ldt; ljmp $0x38,$0; task_b:", T, vec=10, err=0x10, mark=0)
LD = "movw $4,%ax; movw %ax,%es;"
r0("task.ldt-switched", TB + LD + "movw $0x5555,%es:0; movw $0x50,%ax; lldt %ax;" + LD + "movw $0x7777,%es:0; movw $0x48,%ax; lldt %ax; ljmp $0x38,$0; task_b: " + LD + "movw %es:0,%ax; movw %ax,0x540", T, **OK0, m540=0x7777)
r0("task.demand-loaded-ds-handler", "", "286 PRM table 8-1: #NP, handler repairs and resumes", vec=11, err=0x68, mark=1, m544=1)
C[-1]["body"] = ("body: movw $hook,%ss:HOOK; movw $0x6b,tb_ds; ljmp $0x38,$0\nhook: movb $0xf3,%ss:0x106d; pushw %ds; movw $0x10,%ax; movw %ax,%ds; movw $1,0x544; popw %ds; iret\n"
                 "task_b: movw %ds,%ss:0x540\n done3")
A = "286 PRM table 9-5 and App. B SWITCH_TASKS: #TS (table 8-1 of the same manual disagrees; open question)"
r0("task.ss-rpl-mismatch", "movw $0x10,tb_ss; ljmp $0x38,$0; task_b:", A, vec=10, err=0x10, mark=0)
r0("task.ss-read-only", "movw $0x5b,tb_ss; ljmp $0x38,$0; task_b:", A, vec=10, err=0x58, mark=0)
r0("task.ds-dpl0-in-ring3-task", "movw $0x10,tb_ds; ljmp $0x38,$0; task_b:", A, vec=10, err=0x10, mark=0)
r0("task.jmp-clears-nt", TB + "movw $0x4002,tb_fl; ljmp $0x38,$0; task_b: pushf; popw %ax; andw $0x4000,%ax; movw %ax,0x540", "286 PRM table 8-2", only="286", **OK0, m540=0)
