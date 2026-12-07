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
    jne amd_x87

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
amd_x87:
    fninit
    fld1
    fstps 0x120
done:
    fwait
    hlt
after_halt:

ud_handler:
    pushw %bp
    movw %sp, %bp
    pushw %ax
    movw 2(%bp), %ax
    movw %ax, 0x110
    incw 0x112
    addw $2, 2(%bp)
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
