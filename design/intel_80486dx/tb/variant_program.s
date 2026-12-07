.code16
.text
.global _start
_start:
    xorw %ax, %ax
    movw %ax, %ds
    movw %ax, %ss
    movw $0x0800, %sp
    movl %edx, 0x100
    movw $ud_handler, 0x18
    movw $0xf000, 0x1a
    movw $nm_handler, 0x1c
    movw $0xf000, 0x1e

    pushfl
    popl %eax
    xorl $0x200000, %eax
    pushl %eax
    popfl
    pushfl
    popl %eax
    movl %eax, 0x104
cpuid_fault:
    cpuid
    movl $0x11223344, %eax
    bswap %eax
    movl %eax, 0x108

    movl %cr0, %eax
    andl $~0x10, %eax
    movl %eax, %cr0
    movl %cr0, %eax
    movl %eax, 0x10c
    orl $0x0a, %eax
    movl %eax, %cr0
wait_fault:
    fwait
    andl $~0x0a, %eax
    movl %eax, %cr0

    cmpl $0x420, 0x100
    jne dx_x87

    fninit
    movl $0x12340000, %eax
    fnstsw %ax
    movl %eax, 0x128
    fnstsw 0x12c
    fnstcw 0x12e
    movl %cr0, %eax
    orl $4, %eax
    movl %eax, %cr0
sx_fault:
    flds 0x124
    jmp done
dx_x87:
    fninit
    fld1
    fstps 0x120
done:
    /* Probe both sides of the A-step CMPXCHG opcode change. */
    movw $0x1234, %ax
    movw $0x5678, %bx
    movw %ax, %cx
    .byte 0x0f, 0xa6, 0xd9       /* CMPXCHG CL, BL (A-step) */
    movb %cl, 0x130
    movw %ax, %cx
legacy_word:
    .byte 0x0f, 0xa7, 0xd9       /* CMPXCHG CX, BX (A-step) */
    movw %cx, 0x132
    movw %ax, %cx
    .byte 0x0f, 0xb0, 0xd9       /* CMPXCHG CL, BL */
    movb %cl, 0x134
    movw %ax, %cx
revised_word:
    .byte 0x0f, 0xb1, 0xd9       /* CMPXCHG CX, BX */
    movw %cx, 0x136

    movw %ax, 0x140
    cmpl $0x400, 0x100
    jne revised_lock
    .byte 0xf0, 0x0f, 0xa7, 0x1e /* LOCK CMPXCHG word [0140h], BX */
    .word 0x140
    jmp finish
revised_lock:
    lock cmpxchgw %bx, 0x140
finish:
    fwait
    hlt
after_halt:

ud_handler:
    pushw %bp
    movw %sp, %bp
    pushw %ax
    movw 2(%bp), %ax
    cmpw $cpuid_fault, %ax
    jne ud_cmpxchg
    movw %ax, 0x110
    incw 0x112
    addw $2, 2(%bp)
    jmp ud_return
ud_cmpxchg:
    movw %ax, 0x138
    incw 0x13a
    addw $3, 2(%bp)
ud_return:
    popw %ax
    popw %bp
    iret

nm_handler:
    pushw %bp
    movw %sp, %bp
    pushw %ax
    movw 2(%bp), %ax
    cmpw $wait_fault, %ax
    jne nm_esc
    movw %ax, 0x114
    incw 0x116
    incw 2(%bp)
    jmp nm_return
nm_esc:
    movw %ax, 0x118
    incw 0x11a
    addw $4, 2(%bp)
nm_return:
    popw %ax
    popw %bp
    iret
