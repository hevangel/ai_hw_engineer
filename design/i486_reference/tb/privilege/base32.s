# Common 32-bit protected-mode environment for the privilege probes. The image
# loads at linear 0. cases.py appends one test body (labels: test0, body).
.set MARK, 0x53c        # 1 when the body ran to its end
.set IVT_HIT, 0x534     # 1 when an 8086-style vector was used
.set HOOK, 0x538        # ring-0 continuation after the first exception
.macro desc base, limit, access, flags
    .word (\limit) & 0xffff, (\base) & 0xffff
    .byte ((\base) >> 16) & 0xff, \access, ((\flags) << 4) | (((\limit) >> 16) & 15), (\base) >> 24
.endm
.macro gate sel, off, access, n=0
    .word \off, \sel
    .byte \n, \access
    .word 0
.endm
.text
.org 0xc0                               # vector 30h of the 8086 table
    .word ivt_handler, 0
.org 0x1000                             # GDT
    .quad 0
    desc 0, 0xfffff, 0x9b, 0xc          # 08 code, ring 0
    desc 0, 0xfffff, 0x93, 0xc          # 10 data, ring 0
    desc 0, 0xfffff, 0xfb, 0xc          # 18 code, ring 3
    desc 0, 0xfffff, 0xf3, 0xc          # 20 data, ring 3
    desc 0, 0xffff, 0x9b, 0x0           # 28 16-bit code, ring 0
    desc 0x2000, 0x87, 0x89, 0          # 30 TSS A
    desc 0x2400, 0x67, 0x89, 0          # 38 TSS B
    desc 0x2800, 0x67, 0x89, 0          # 40 TSS V (VM = 1)
    desc 0x3000, 0x1f, 0x82, 0          # 48 LDT A
    desc 0x3100, 0x1f, 0x82, 0          # 50 LDT B
    desc 0, 0xfffff, 0xf1, 0xc          # 58 read-only data, ring 3
    desc 0, 0x0fff, 0xf3, 0x4           # 60 data, ring 3, limit 0FFFh
gd68: desc 0, 0xfffff, 0x73, 0xc        # 68 data, ring 3, not present
    gate 0x08, cg_target, 0xec, 2       # 70 call gate, DPL 3
    gate 0x08, cg_target, 0x8c, 2       # 78 call gate, DPL 0
    desc 0, 0x0fff, 0xf7, 0x4           # 80 expand-down data, ring 3
    desc 0, 0xfffff, 0x9f, 0xc          # 88 conforming code, DPL 0
    desc 0, 0x0fff, 0xfb, 0x4           # 90 code, ring 3, limit 0FFFh
    gate 0x38, 0, 0xe5                  # 98 task gate, DPL 3 -> TSS B
    desc 0, 0xfffff, 0xf9, 0xc          # a0 execute-only code, ring 3
    desc 0, 0xfffff, 0x13, 0xc          # a8 data, ring 0, not present
    gate 0x00, 0, 0xec                  # b0 call gate, null target
    gate 0x18, cg_same, 0xec            # b8 call gate to ring 3
    gate 0x08, cg_target, 0x6c          # c0 call gate, not present
    desc 0, 0x0fff, 0x93, 0x4           # c8 data, ring 0, limit 0FFFh
gdt_end:
.org 0x1800                             # IDT
    .irp v,0,1,2; gate 0x08, exc_\v, 0x8e; .endr
    .irp v,3,4,5; gate 0x08, exc_\v, 0xee; .endr
    .irp v,6,7,8,9,10,11,12,13,14,15,16,17; gate 0x08, exc_\v, 0x8e; .endr
    .rept 30
    gate 0x08, exc_15, 0x8e
    .endr
    gate 0x08, exc_48, 0xee             # 30h the end of a ring-3 body
    gate 0x08, exc_49, 0x8e             # 31h DPL 0
    gate 0x18, ring3_int, 0xee          # 32h same-ring gate to ring 3
    gate 0x38, 0, 0xe5                  # 33h task gate -> TSS B
    gate 0x18, exc_48, 0xee             # 34h handler not at ring 0
    gate 0x08, trap_iret, 0xef          # 35h trap gate, returns
    gate 0x08, int16_target, 0xe6       # 36h 80286 interrupt gate
    gate 0x08, exc_48, 0x6e             # 37h not present
idt_end:
.org 0x2000                             # TSS A, I/O map at 68h
    .long 0, 0x7000, 0x10
    .org 0x2060; .long 0x48
    .org 0x2064; .word 0, 0x68
    .byte 0,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,0       # ports 00-7F allowed
    .byte 0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff, 0xff,0xff,0xff,0xff,0xff,0xff,0xff # 80-F7 denied
    .byte 0                             # F8-FF allowed, last byte of the TSS
.org 0x2400                             # TSS B
    .long 0, 0x6c00, 0x10
    .org 0x241c; .long 0x4000           # CR3
    .org 0x2420
tb_eip: .long task_b
tb_efl: .long 2
    .long 0,0,0,0
tb_esp: .long 0x7e00
    .long 0,0,0
tb_es: .long 0x23
tb_cs: .long 0x1b
tb_ss: .long 0x23
tb_ds: .long 0x23
    .long 0x23, 0x23
tb_ldt: .long 0x50
tb_t: .word 0, 0x68
.org 0x2800                             # TSS V
    .long 0, 0x6800, 0x10
    .org 0x281c; .long 0x4000
    .long task_v, 0x20002
    .long 0,0,0,0, 0x7c00, 0,0,0
    .long 0,0,0,0,0,0
    .long 0x50
    .word 0, 0x68
.org 0x3000                             # LDT A
    desc 0x11000, 0xfff, 0x93, 4
.org 0x3100                             # LDT B
    desc 0x12000, 0xfff, 0x93, 4
.org 0x4000                             # page directory
    .long 0x5007
.org 0x5000                             # identity map of 1 MB
    .set p, 0
    .rept 256
    .if p == 9
    .long p << 12 | 3                   # 9000h supervisor
    .elseif p == 10
    .long p << 12 | 5                   # A000h user, read-only
    .else
    .long p << 12 | 7
    .endif
    .set p, p + 1
    .endr
.org 0x8000
.code16
start:
    cli
    xorw %ax, %ax
    movw %ax, %ds
    data32 lgdt gdtr
    data32 lidt idtr
    movl %cr0, %eax
    orl $1, %eax
    movl %eax, %cr0
    ljmpl $0x08, $start32
gdtr: .word gdt_end - 0x1001; .long 0x1000
idtr: .word idt_end - 0x1801; .long 0x1800
.code32
start32:
    movw $0x10, %ax
    movw %ax, %ss
    movw %ax, %ds
    movw %ax, %es
    movl $0x7000, %esp
.ifndef NOTR
    movl $0x48, %eax
    lldt %ax
    movl $0x30, %eax
    ltr %ax
.endif
    movl $0xaaaaaaaa, 0x11000
    movl $0xbbbbbbbb, 0x12000
.ifdef PAGING
    movl $0x4000, %eax
    movl %eax, %cr3
    movl %cr0, %eax
    orl $0x80000000, %eax
    movl %eax, %cr0
    jmp 1f
1:
.endif
    jmp test0
.macro ring3 efl=2, esp=0x7f00, ds=0x23
    movl $\ds, %eax
    movw %ax, %ds
    movw %ax, %es
    pushl $0x23
    pushl $\esp
    pushl $\efl
    pushl $0x1b
    pushl $body
    iret
.endm
.macro v86 efl=0x20002, eip=body
    pushl $0; pushl $0; pushl $0; pushl $0
    pushl $0
    pushl $0x7f00
    pushl $\efl
    pushl $0
    pushl $\eip
    iret
.endm
.macro done3
    movl $1, %ss:MARK
    int $0x30
.endm
.macro donev
    movw $1, %cs:MARK
    hlt
.endm
.macro done0
    movl $1, %ss:MARK
    hlt
    jmp .
.endm
.irp v,0,1,2,3,4,5,6,7,9,15,16,48,49
exc_\v: pushl $0xffff
    pushl $\v
    jmp common
.endr
.irp v,8,10,11,12,13,14,17
exc_\v: pushl $\v
    jmp common
.endr
common:                                 # frame: vec err eip cs efl esp ss es ds fs gs
    cmpl $0, %ss:0x500
    je 3f
    popl %ss:0x554                      # second exception: vector, error code, EIP
    popl %ss:0x558
    popl %ss:0x55c
    jmp 2f
3:  movl $1, %ss:0x500
    popl %ss:0x504                      # vector
    popl %ss:0x508                      # error code
    pushl %eax
    movl 4(%esp), %eax;  movl %eax, %ss:0x50c   # EIP
    movl 8(%esp), %eax;  movl %eax, %ss:0x510   # CS
    movl 12(%esp), %eax; movl %eax, %ss:0x514   # EFLAGS
    movl 16(%esp), %eax; movl %eax, %ss:0x518   # outer ESP
    movl 20(%esp), %eax; movl %eax, %ss:0x51c   # outer SS
    movl %ds, %eax;      movl %eax, %ss:0x520   # DS in the handler
    movl %cs, %eax;      movl %eax, %ss:0x524
    movl %cr2, %eax;     movl %eax, %ss:0x528
    leal 4(%esp), %eax;  movl %eax, %ss:0x52c   # handler ESP
    popl %eax
    cmpl $0, %ss:HOOK
    je 2f
    jmp *%ss:HOOK
2:  hlt
    jmp .
.code16
ivt_handler:
    movw $1, %cs:IVT_HIT
    hlt
.code32
