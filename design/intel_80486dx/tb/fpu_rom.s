# Numeric errors (vector 16, FERR#, IGNNE#) and x87 pointers on the pipeline.
# Expected values: Intel i486 Programmer's Reference Manual, chapters 15 to 17,
# and 387 Programmer's Reference Manual figures 2-6 and 2-7.
# Port 90h: bit 0 drives IGNNE#, bit 1 routes FERR# to interrupt 75h.
# Word 7F0h holds the number of the check in progress. HLT at "stop" is a pass.
.code16
.global reset_entry, stop
.macro check id
    movw $\id, 0x7f0
.endm
.macro expect16 where, value
    cmpw $\value, \where
    jne bad
.endm
reset_entry:
    cli
    xorw %ax, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movw $0x7c0, %sp
    movw $mf_real, 0x40             # vector 16
    movw $0xf000, 0x42
    movw $nm_real, 0x1c             # vector 7
    movw $0xf000, 0x1e
    movw $irq_real, 0x1d4           # vector 75h
    movw $0xf000, 0x1d6
    movb $1, %al
    outb %al, $0x90
    movl %cr0, %eax
    orl $0x20, %eax                 # NE
    movl %eax, %cr0
    fninit

# Real-mode pointers are linear addresses, with segment overrides.
    check 1
    movw $0x123, %ax
    movw %ax, %fs
    movl $0x3f800000, 0x1274        # 0123:0044
real_ip:
    flds %fs:0x44
    fnstenv 0x600
    expect16 0x606, real_ip
    expect16 0x608, 0xf106          # IP 19:16 = F, opcode D9 06
    expect16 0x60a, 0x1274
    expect16 0x60c, 0x0000
    check 2
    fninit
code_ip:
    flds %cs:const_two
    fnstenv 0x600
    expect16 0x606, code_ip
    expect16 0x60a, const_two
    expect16 0x60c, 0xf000

# NE set: FWAIT and waiting ESC forms raise vector 16; the others do not.
    check 3
    xorw %bp, %bp
    fninit
    fldcw %cs:cw_zero_divide        # ZM clear
    fld1
    fldz
    fdivrp %st, %st(1)              # 1/0, or 0/1 by assembler dialect
    fnstsw %ax
    testw $4, %ax
    jnz 1f
    fninit
    fldcw %cs:cw_zero_divide
    fldz
    fld1
    fdivrp %st, %st(1)
    fnstsw %ax
    testw $4, %ax
    jz bad
1:  testw $0x8080, %ax
    jz bad
    fnstcw 0x610
    fnstsw 0x612
    fnstenv 0x600                   # masks every exception
    cmpw $0, %bp
    jne bad
    fwait
    cmpw $0, %bp
    jne bad
    fldenv 0x600                    # restores the pending error
    movw $mf_wait, 0x7f2
mf_wait:
    fwait
    cmpw $1, %bp
    jne bad
    check 4
    call raise_zero_divide
    movw $mf_esc, 0x7f2
mf_esc:
    fld1
    cmpw $2, %bp
    jne bad
    check 5                         # the store waits for the handler
    call raise_zero_divide
    movw $0x5555, 0x620
    movw $mf_store, 0x7f2
mf_store:
    fistps 0x620
    cmpw $3, %bp
    jne bad

# A store that raises an unmasked exception leaves memory and stack alone.
    check 6
    fninit
    fldcw %cs:cw_invalid            # IM clear
    fldl %cs:const_big
    movw $0x5555, 0x620
    fistps 0x620
    expect16 0x620, 0x5555
    fnstsw %ax
    andw $0x38c1, %ax
    cmpw $0x3881, %ax
    jne bad
    fnclex
    fnstsw %ax
    testw $0x80ff, %ax
    jnz bad

# TS has priority: #NM first, then vector 16 on the retry.
    check 7
    call raise_zero_divide
    movw $mf_nm, 0x7f2
    movw $0, 0x7f4
    movl %cr0, %eax
    orl $8, %eax
    movl %eax, %cr0
mf_nm:
    fld1
    expect16 0x7f4, 1
    cmpw $4, %bp
    jne bad

# NE clear: IGNNE# low runs the instruction; high holds it for the interrupt.
    check 8
    movl %cr0, %eax
    andl $~0x20, %eax
    movl %eax, %cr0
    movb $0, %al
    outb %al, $0x90
    call raise_zero_divide
    fwait
    fld1
    cmpw $4, %bp
    jne bad
    fnstsw %ax
    testw $0x80, %ax
    jz bad
    check 9
    fninit
    movb $3, %al
    outb %al, $0x90
    movw $0, 0x7f6
    call raise_zero_divide
    movw $held, 0x7f2
    sti
held:
    fld1
    cli
    expect16 0x7f6, 1
    check 10
    call raise_zero_divide
    movw $held_wait, 0x7f2
    sti
    nop
held_wait:
    fwait
    cli
    cmpw $2, 0x7f6
    jb bad
    movb $1, %al
    outb %al, $0x90
    movl %cr0, %eax
    orl $0x20, %eax
    movl %eax, %cr0

# Protected mode: selectors and offsets, never the segment base.
    check 11
    movl $0x3f800000, 0x1344        # base 1300h, offset 44h
    movl $0x00001300, 0x2004        # TSS: ESP0, SS0
    movl $0x10, 0x2008
    movl $0x006800ff, 0x2064
    movw $gdt, %si                  # LTR writes the busy bit: use RAM
    movw $0x3000, %di
    movw $20, %cx
    rep movsw %cs:(%si), %es:(%di)
    lgdtl %cs:gdt_pointer
    lidtl %cs:idt_pointer
    movl %cr0, %eax
    orl $1, %eax
    movl %eax, %cr0
    ljmpl $8, $protected
.code32
protected:
    movw $0x10, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movl $0x7c0, %esp
    movw $0x18, %ax
    movw %ax, %fs
    fninit
prot_ip:
    flds %fs:0x44
    fnstenv 0x600
    cmpl $prot_ip, 0x60c
    jne bad32
    cmpl $0x01050008, 0x610         # opcode D9 05, CS
    jne bad32
    cmpl $0x44, 0x614
    jne bad32
    cmpw $0x18, 0x618
    jne bad32
    fstps 0x620
    cmpl $0x3f800000, 0x620
    jne bad32
    movw $12, 0x7f0
    fninit
prot_cs:
    flds %cs:const_two
    fnstenv 0x600
    cmpl $const_two, 0x614
    jne bad32
    cmpw $8, 0x618
    jne bad32
    flds (%esp)                     # SS by default
    fnstenv 0x600
    cmpw $0x10, 0x618
    jne bad32
    fninit                          # 16-bit image
    data16 fnstenv 0x600
    fninit
prot_16:
    flds %fs:0x44
    data16 fnstenv 0x600
    cmpw $prot_16, 0x606
    jne bad32
    cmpw $8, 0x608
    jne bad32
    cmpw $0x44, 0x60a
    jne bad32
    cmpw $0x18, 0x60c
    jne bad32

    movw $13, 0x7f0                 # vector 16 through the IDT
    fninit
    fldcw %cs:cw_zero_divide
    fld1
    fdivl %cs:const_zero
    movl $prot_mf, 0x7f8
prot_mf:
    fwait
    cmpw $5, %bp
    jne bad32

    movw $14, 0x7f0                 # virtual-8086 mode: linear again
    movw $0x20, %ax
    ltr %ax
    pushl $0                        # GS, FS, DS, ES
    pushl $0x123
    pushl $0
    pushl $0
    pushl $0                        # SS:SP
    pushl $0x7a0
    pushl $0x23002                  # VM, IOPL 3
    pushl $0xf000
    pushl $v86_code
    iretl
.code16
v86_code:
    fninit
v86_ip:
    flds %fs:0x44
    fnstenv 0x600
    hlt                             # #GP returns to ring 0

.code32
gp_protected:
    movw $0x10, %ax
    movw %ax, %ds
    cmpw $14, 0x7f0
    jne bad32
    cmpw $v86_ip, 0x606
    jne bad32
    cmpw $0xf106, 0x608
    jne bad32
    cmpw $0x1274, 0x60a
    jne bad32
    cmpw $0, 0x60c
    jne bad32
stop:
    hlt
bad32:
    hlt

mf_protected:
    movl (%esp), %eax
    cmpl 0x7f8, %eax
    jne bad32
    cmpl $8, 4(%esp)
    jne bad32
    fnclex
    incl %ebp
    iretl

.code16
bad:
    hlt

raise_zero_divide:                  # leaves ZE pending with ZM clear
    fninit
    fldcw %cs:cw_zero_divide
    fld1
    fdivs %cs:const_zero
    ret

mf_real:
    pushw %bp
    movw %sp, %bp
    pushw %ax
    movw 2(%bp), %ax
    cmpw 0x7f2, %ax
    jne bad
    cmpw $0xf000, 4(%bp)
    jne bad
    popw %ax
    popw %bp
    fnclex
    incw %bp
    iret

nm_real:
    clts
    incw 0x7f4
    iret

irq_real:
    pushw %bp
    movw %sp, %bp
    pushw %ax
    movw 2(%bp), %ax
    cmpw 0x7f2, %ax
    jne bad
    popw %ax
    popw %bp
    fnclex
    incw 0x7f6
    iret

.p2align 3
const_zero:      .quad 0
const_big:       .double 1e6
const_two:       .float 2.0
cw_zero_divide:  .word 0x037b
cw_invalid:      .word 0x037e
.p2align 3
gdt:
    .quad 0
    .long 0x0000ffff, 0x00cf9a0f    # 08: code, base F0000h
    .long 0x0000ffff, 0x00cf9200    # 10: data
    .long 0x1300ffff, 0x00cf9200    # 18: data, base 1300h
    .long 0x20000067, 0x00008900    # 20: TSS
gdt_pointer:
    .word 39
    .long 0x3000
.p2align 3
idt:
    .fill 13, 8, 0
    .word gp_protected, 8, 0xee00, 0
    .fill 2, 8, 0
    .word mf_protected, 8, 0x8e00, 0
idt_pointer:
    .word . - idt - 1
    .long 0xf0000 + idt
