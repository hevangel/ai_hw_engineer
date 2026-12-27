# 80286 protected-mode environment: 16-bit code, 286 gates and TSS. See base32.s.
.set MARK, 0x53c
.set HOOK, 0x538
.macro desc base, limit, access
    .word \limit, (\base) & 0xffff
    .byte (\base) >> 16, \access
    .word 0
.endm
.macro gate sel, off, access, n=0
    .word \off, \sel
    .byte \n, \access
    .word 0
.endm
.text
.code16
.org 0x1000                             # GDT, same selectors as base32.s
    .quad 0
    desc 0, 0xffff, 0x9b                # 08 code, ring 0
    desc 0, 0xffff, 0x93                # 10 data, ring 0
    desc 0, 0xffff, 0xfb                # 18 code, ring 3
    desc 0, 0xffff, 0xf3                # 20 data, ring 3
    desc 0, 0xffff, 0x9b                # 28
    desc 0x2000, 0x2b, 0x81             # 30 TSS A
    desc 0x2400, 0x2b, 0x81             # 38 TSS B
    desc 0x2800, 0x2b, 0x81             # 40
    desc 0x3000, 0x1f, 0x82             # 48 LDT A
    desc 0x3100, 0x1f, 0x82             # 50 LDT B
    desc 0, 0xffff, 0xf1                # 58 read-only data, ring 3
    desc 0, 0x0fff, 0xf3                # 60 data, ring 3, limit 0FFFh
    desc 0, 0xffff, 0x73                # 68 data, ring 3, not present
    gate 0x08, cg_target, 0xe4, 2       # 70 call gate, DPL 3
    gate 0x08, cg_target, 0x84, 2       # 78 call gate, DPL 0
    desc 0, 0x0fff, 0xf7                # 80 expand-down data, ring 3
    desc 0, 0xffff, 0x9f                # 88 conforming code, DPL 0
    desc 0, 0x0fff, 0xfb                # 90 code, ring 3, limit 0FFFh
    gate 0x38, 0, 0xe5                  # 98 task gate, DPL 3 -> TSS B
    desc 0, 0xffff, 0xf9                # a0 execute-only code, ring 3
    desc 0, 0xffff, 0x13                # a8 data, ring 0, not present
    gate 0x00, 0, 0xe4                  # b0 call gate, null target
    gate 0x18, cg_same, 0xe4            # b8 call gate to ring 3
    gate 0x08, cg_target, 0x64          # c0 call gate, not present
gdt_end:
.org 0x1800                             # IDT
    .irp v,0,1,2; gate 0x08, exc_\v, 0x86; .endr
    .irp v,3,4,5; gate 0x08, exc_\v, 0xe6; .endr
    .irp v,6,7,8,9,10,11,12,13,14,15,16,17; gate 0x08, exc_\v, 0x86; .endr
    .rept 30
    gate 0x08, exc_15, 0x86
    .endr
    gate 0x08, exc_48, 0xe6             # 30h
    gate 0x08, exc_49, 0x86             # 31h DPL 0
    gate 0x18, trap_iret, 0xe6          # 32h
    gate 0x38, 0, 0xe5                  # 33h task gate -> TSS B
    gate 0x18, exc_48, 0xe6             # 34h
    gate 0x08, trap_iret, 0xe7          # 35h trap gate, returns
    gate 0x08, exc_48, 0xe6             # 36h
    gate 0x08, exc_48, 0x66             # 37h not present
idt_end:
.org 0x2000                             # TSS A
    .word 0, 0x7000, 0x10
    .org 0x202a; .word 0x48
.org 0x2400                             # TSS B
    .word 0, 0x6c00, 0x10, 0, 0, 0, 0
tb_ip: .word task_b
tb_fl: .word 2
    .word 0, 0, 0, 0
tb_sp: .word 0x7e00
    .word 0, 0, 0
tb_es: .word 0x23
tb_cs: .word 0x1b
tb_ss: .word 0x23
tb_ds: .word 0x23
tb_ldt: .word 0x50
.org 0x3000
    desc 0x11000, 0xfff, 0x93
.org 0x3100
    desc 0x12000, 0xfff, 0x93
.org 0x8000
start:
    cli
    xorw %ax, %ax
    movw %ax, %ds
    lgdt gdtr
    lidt idtr
    smsw %ax
    orw $1, %ax
    lmsw %ax
    ljmp $0x08, $start16
gdtr: .word gdt_end - 0x1001; .long 0x1000
idtr: .word idt_end - 0x1801; .long 0x1800
start16:
    movw $0x10, %ax
    movw %ax, %ss
    movw %ax, %ds
    movw %ax, %es
    movw $0x7000, %sp
    movw $0x48, %ax
    lldt %ax
    movw $0x30, %ax
    ltr %ax
    jmp test0
.macro ring3 fl=2, sp=0x7f00, ds=0x23
    movw $\ds, %ax
    movw %ax, %ds
    movw %ax, %es
    pushw $0x23
    pushw $\sp
    pushw $\fl
    pushw $0x1b
    pushw $body
    iret
.endm
.macro done3
    movw $1, %ss:MARK
    int $0x30
.endm
.macro done0
    movw $1, %ss:MARK
    hlt
    jmp .
.endm
.irp v,0,1,2,3,4,5,6,7,9,15,16,48,49
exc_\v: pushw $0xffff
    pushw $\v
    jmp common
.endr
.irp v,8,10,11,12,13,14,17
exc_\v: pushw $\v
    jmp common
.endr
common:
    cmpw $0, %ss:0x500
    je 3f
    popw %ss:0x554
    popw %ss:0x558
    popw %ss:0x55c
    jmp 2f
3:  movw $1, %ss:0x500
    popw %ss:0x504
    popw %ss:0x508
    pushw %bp
    pushw %ax
    movw %sp, %bp
    movw 4(%bp), %ax;  movw %ax, %ss:0x50c
    movw 6(%bp), %ax;  movw %ax, %ss:0x510
    movw 8(%bp), %ax;  movw %ax, %ss:0x514
    movw 10(%bp), %ax; movw %ax, %ss:0x518
    movw 12(%bp), %ax; movw %ax, %ss:0x51c
    movw %ds, %ax;     movw %ax, %ss:0x520
    movw %cs, %ax;     movw %ax, %ss:0x524
    popw %ax
    popw %bp
    cmpw $0, %ss:HOOK
    je 2f
    jmp *%ss:HOOK
2:  hlt
    jmp .
