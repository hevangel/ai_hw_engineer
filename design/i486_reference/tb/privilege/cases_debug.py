"""Cases beyond the 2026-12-22 protection audit: debug traps, x87 operands, near branch
limits, exception delivery and the less common 486 system instructions. Same format as
cases32.py. Expectations come from the i486 Programmer's Reference Manual (1990)."""
import cases32 as base
C = []
base.C = C      # the helpers of cases32 append here
from cases32 import r3, v, r0, add, GP, OK0, OK3, UD, R3
AC = "ring3 efl=0x40002\n"
SET_AM = "movl %cr0,%eax; orl $0x40000,%eax; movl %eax,%cr0\n"
DR6 = "\nhlt\nhook: movl %dr6,%eax; andl $0xe00f,%eax; movl %eax,0x540; hlt\n"
# --- debug exceptions (chapter 11)
S = "486 PRM 11.3.1.2 data breakpoint: trap after the access"
r0("dbg.data-write", "movl $hook,0x538; movl $0x7000,%eax; movl %eax,%dr0; movl $0xd0001,%eax; movl %eax,%dr7; movl 0x7000,%ecx; movl $1,0x7000\nafter: nop" + DR6,
   S, vec=1, m50c="after", m540=1, mark=0)
r0("dbg.data-overlap", "movl $hook,0x538; movl $0x7103,%eax; movl %eax,%dr1; movl $0x300008,%eax; movl %eax,%dr7; movl 0x7100,%ecx\nafter: nop" + DR6,
   S, vec=1, m50c="after", m540=2, mark=0)
r0("dbg.data-miss", "movl $0x7004,%eax; movl %eax,%dr0; movl $0xf0001,%eax; movl %eax,%dr7; movl 0x7000,%ecx", S, **OK0)
r0("dbg.push", "movl $hook,0x538; movl $0x6ffc,%eax; movl %eax,%dr3; movl $0xd0000080,%eax; movl %eax,%dr7; pushl $5\nafter: nop" + DR6,
   S, vec=1, m50c="after", m540=8, mark=0)
S = "486 PRM 11.3.1.1 instruction breakpoint: fault before the instruction"
r0("dbg.code", "movl $hook,0x538; movl $target,%eax; movl %eax,%dr2; movl $0x20,%eax; movl %eax,%dr7; nop\ntarget: movl $7,0x544" + DR6,
   S, vec=1, m50c="target", m540=4, m544=0, mark=0)
r0("dbg.code-resume", "movl $hook,0x538; movl $target,%eax; movl %eax,%dr2; movl $0x20,%eax; movl %eax,%dr7; nop\ntarget: movl $7,0x544\nmovl $1,%ss:MARK\nhlt\n"
   "hook: orl $0x10000,8(%esp); iret\n", S + "; RF suppresses it once", vec=1, m50c="target", m544=7, mark=1)
r0("dbg.step-string", "movl $hook,0x538; movl $3,%ecx; movl $0x7000,%esi; movl $0x7100,%edi; pushl $0x102; popf\nstring: rep movsb; nop\n"
   "hook: movl %ecx,0x544; movl %dr6,%eax; andl $0xe00f,%eax; movl %eax,0x540; hlt",
   "486 PRM 11.3.1.4: a repeated string traps after each iteration", vec=1, m50c="string", m540=0x4000, m544=2)
r0("dbg.step-dr6", "movl $hook,0x538; pushl $0x102; popf; nop\nafter: nop" + DR6, "486 PRM 11.3.1.4", vec=1, m50c="after", m540=0x4000, mark=0)
# --- x87 operands are checked before the instruction starts
S = "486 PRM chapter 9: segment and page faults on numeric operands"
r3("x87.limit", "fninit; movl $0x63,%eax; movw %ax,%ds; fldl 0xffc", S, **GP)
r3("x87.page-read", "fninit\nload: flds 0x9000", S, paging=1, vec=0xe, err=5, mark=0, m50c="load", m528=0x9000)
r3("x87.page-split-store", "fninit; fld1\nstore: fstpl 0x8ffc", S + ": nothing is written", paging=1, vec=0xe, err=7, mark=0, m50c="store", m8ffc=0)
r3("x87.read-only-store", "fninit; fld1; movl $0x5b,%eax; movw %ax,%ds; fstps 0x7000", S, **GP)
r3("x87.unaligned", "fninit; fldl %fs:0x7004", "486 PRM table 9-6: 64-bit real needs 8-byte alignment", entry=SET_AM + "movl $0x23,%eax; movw %ax,%fs\n" + AC, only="486", vec=0x11, err=0, mark=0)
# --- near branches beyond the code segment
S = "486 PRM JMP/CALL/RET/Jcc: #GP(0) if the offset is beyond the CS limit"
v("limit.jmp", "movl $0x10000,%eax\nbranch: jmpl *%eax", S, vec=0xd, err=0, mark=0, m50c="branch")
v("limit.call", "movl $0x10000,%eax\nbranch: calll *%eax", S, vec=0xd, err=0, mark=0, m50c="branch", m518=0x7f00)
v("limit.ret", "pushl $0x10000\nbranch: retl", S, vec=0xd, err=0, mark=0, m50c="branch", m518=0x7efc)
v("limit.jcc", "xorw %ax,%ax\nbranch: .byte 0x66,0x0f,0x84; .long 0x10000", S, vec=0xd, err=0, mark=0, m50c="branch")
# --- exception delivery
r3("exc.divide", "xorl %ecx,%ecx; movl $1,%eax; xorl %edx,%edx\ndivide: divl %ecx", "486 PRM 9.9.1", vec=0, mark=0, m50c="divide")
r3("exc.divide-overflow", "movl $2,%ecx; xorl %eax,%eax; movl $2,%edx\ndivide: divl %ecx", "486 PRM 9.9.1", vec=0, mark=0, m50c="divide")
r0("exc.shutdown", "pushl $0; pushw $0; lidt (%esp); ud2", "486 PRM 9.9.8: a fault during #DF shuts down", vec=None, mark=0, end="STOP")
r3("exc.into-clear", "xorl %eax,%eax; into", "486 PRM INTO", **OK3)
r3("exc.into-set", "movb $0x7f,%al; incb %al; into\nafter: nop", "486 PRM INTO", vec=4, mark=0, m50c="after")
r3("exc.task-gate-error-code", "movl $0x203,%eax\nfault: movw %ax,%ds\n.set tail, 0\ndone3\ntask_b: popl 0x540; movl 0x2020,%eax; movl %eax,0x544",
   "486 PRM 9.7: the error code goes to the new task's stack", entry="movl $0x380000,0x1868; movl $0xe500,0x186c\n" + R3, vec=0x30, m540=0x200, m544="fault")
# --- 486 system instructions
r3("sys.arpl-memory", "movl $0xffff0010,0x7000; movl $3,%eax; arpl %ax,0x7000; setz 0x544; movl 0x7000,%ecx; movl %ecx,0x540", "486 PRM ARPL", **OK3, m540=0xffff0013, m544=1)
r3("sys.arpl-unchanged", "movl $0x5b,%ecx; movw %cx,%ds; movl $0x13,%ss:0x7000; movl $1,%eax; arpl %ax,%ss:0x7000; setz %ss:0x544", "486 PRM ARPL", **OK3, m544=0)
r3("sys.lock-register", ".byte 0xf0; incl %eax", "486 PRM LOCK: #UD without a memory destination", **UD)
r3("sys.lock-load", ".byte 0xf0; movl 0x7000,%eax", "486 PRM LOCK: #UD for an instruction it does not support", **UD)
r0("sys.invlpg-register", ".byte 0x0f,0x01,0xf8", "486 PRM INVLPG", only="486", **UD)
r0("sys.cache", "movl $5,0x7000; wbinvd; invd; invlpg 0x7000; cmpl $5,0x7000; setz 0x540", "486 PRM INVD, WBINVD, INVLPG", only="486", **OK0, m540=1)
r0("sys.cr0-pg-without-pe", "movl $0x80000010,%eax\nbad: movl %eax,%cr0", "486 PRM MOV CR0: #GP(0)", only="486", vec=0xd, err=0, mark=0, m50c="bad")
for c in C:
    if c["exp"].pop("paging", 0): c["paging"] = 1
