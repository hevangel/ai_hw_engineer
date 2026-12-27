"""Protection features that only the Pentium has. Sources: Intel 241430-004 (PM);
CR4.VME and PVI are in the withheld Appendix H, so those follow Intel SDM volume 3. Base image: base32.s."""
C = []
def add(n, entry, body, src, **e): C.append(dict(name=n, entry=entry, body=body, src=src, only=None, exp=e, paging="page" in n or None))
def r0(n, code, src, **e): add(n, "", "body:\n" + code + "\ndone0", src, **e)
def r3(n, code, src, entry="", efl=2, **e): add(n, entry + "\nring3 efl=%d\n" % efl, "body:\n" + code + "\ndone3", src, **e)
def v(n, code, src, entry="", efl=0x20002, **e): add(n, entry + "\nv86 efl=%d\n" % efl, ".code16\nbody:\n" + code + "\ndonev", src, **e)
GP = dict(vec=13, err=0, mark=0); UD = dict(vec=6, mark=0); OK3 = dict(vec=0x30, mark=1); OK0 = dict(vec=None, mark=1); OKV = dict(vec=13, err=0, mark=1)
CR4 = lambda b: "movl %%cr4,%%eax; orl $%d,%%eax; movl %%eax,%%cr4\n" % b
# --- privileged and CR4-controlled instructions new in the Pentium
S = "PM 25 (instruction pages)"
r3("p5.rdmsr-ring3", "xorl %ecx,%ecx; rdmsr", S, **GP); r3("p5.wrmsr-ring3", "movl $0x10,%ecx; wrmsr", S, **GP)
r3("p5.mov-cr4-ring3", "movl %cr4,%eax", S, **GP); r3("p5.rdtsc-ring3", "rdtsc", S, **OK3)
r3("p5.rdtsc-tsd-ring3", "rdtsc", S, entry=CR4(4), **GP); r0("p5.rdtsc-tsd-ring0", CR4(4) + "rdtsc", S, **OK0)
v("p5.rdmsr-v86", "rdmsr", S, **GP); v("p5.rdtsc-tsd-v86", "rdtsc", S, entry=CR4(4), **GP)
r0("p5.rsm-outside-smm", "rsm", S, **UD); r3("p5.rsm-ring3", "rsm", S, **UD)
r0("p5.cr4-reserved", "movl $0x80,%eax; movl %eax,%cr4", S, **GP); r0("p5.rdmsr-bad-index", "movl $0x7f,%ecx; rdmsr", S, **GP)
r0("p5.cr0-pg-without-pe", "movl $0x80000010,%eax; movl %eax,%cr0", S, **GP)
r0("p5.dr4-with-de", CR4(8) + "movl %dr4,%eax", "PM 17.2 CR4.DE", **UD); r0("p5.dr4-without-de", "movl %dr4,%eax", "PM 17.2", **OK0)
# --- 4 MB pages keep the same protection
BIG = lambda pde: CR4(16) + "movl $%d,0x4000; movl $0x4000,%%eax; movl %%eax,%%cr3\n" % pde
S = "PM 11.3.3, 12.8"
r3("page.4mb-supervisor", "nop", S, entry=BIG(0x83), vec=14, err=5, mark=0); r3("page.4mb-user", "movl $1,0x9100", S, entry=BIG(0x87), **OK3)
r3("page.4mb-read-only", "movl $1,0x9100", S, entry=BIG(0x85), vec=14, err=7, mark=0)
# --- V86 extensions and protected-mode virtual interrupts
S = "SDM vol. 3, 20.3 (VME)"; IOB = "movw $0x88,0x2066; movb $%d,0x206e\n"       # redirection map at 68h, byte 6 = vectors 30h-37h
v("vme.int-redirected", "int $0x30; hlt", S, entry=CR4(1) + IOB % 0, ivt=1, vec=13)
v("vme.int-not-redirected-iopl0", "int $0x30", S, entry=CR4(1) + IOB % 1, **GP)
v("vme.int-not-redirected-iopl3", "int $0x30", S, entry=CR4(1) + IOB % 1, efl=0x23002, vec=0x30, ivt=0, mark=0)
v("vme.cli-sti-virtual", "sti; pushf; popw %ax; andw $0x3200,%ax; movw %ax,%cs:0x540; cli; pushf; popw %ax; andw $0x3200,%ax; movw %ax,%cs:0x544", S, entry=CR4(1), m540=0x3200, m544=0x3000, **OKV)
v("vme.sti-with-vip", "sti", S, entry=CR4(1), efl=0x120002, **GP)
v("vme.pushfd-iopl0", "pushfl", S, entry=CR4(1), **GP); v("vme.popf-tf", "pushw $0x100; popfw", S, entry=CR4(1), **GP)
v("vme.popf-cannot-set-if", "pushw $0x200; popfw; hlt", S, entry=CR4(1), vec=13, m514=0xa0002)
S = "SDM vol. 3, 20.4 (PVI)"
r3("pvi.cli-sti", "sti; int $0x30", S, entry=CR4(2), vec=0x30, m514=0x80002); r3("pvi.sti-with-vip", "sti", S, entry=CR4(2), efl=0x100002, **GP)
r3("pvi.popf-keeps-if", "pushl $0x202; popf; int $0x30", S, entry=CR4(2), vec=0x30, m514=2)
# --- found by reading
r0("task.bad-ldt-task-gate", "movl $0x10,tb_ldt; movl $0x400000,0x1850; movl $0x8500,0x1854; movl $h,0x2820; movl $0x2,0x2824; movl $0x08,0x284c; movl $0x10,0x2848; movl $0x10,0x2850; movl $0x10,0x2854; movl $0,0x2858; movl $0,0x285c; movl $0x6800,0x2838; movl $0,0x2860; ljmp $0x38,$0; h: popl %eax; movl %eax,%ss:0x540; hlt; task_b:",
   "PM 14.9.10: a #TS handler is a task called through a task gate", vec=None, m540=0x10)
r0("task.vif-vip-loaded", "orl $0x180000,tb_efl; ljmp $0x38,$0; task_b: int $0x30", "SDM vol. 3, 20.3: VIF and VIP are EFLAGS bits held in the TSS image", vec=0x30, m514=0x180002)
