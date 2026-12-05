.code16
.text
    movl %cr0, %eax
    andl $0x9fffffff, %eax
    movl %eax, %cr0
    movl $0x11223344, %eax
    bswap %eax
    movl $7, %ecx
    xaddl %ecx, %eax
    movl %eax, 0x103
    movl 0x103, %ebx
    lock xaddb %cl, 0x103
    movb $0x29, %al
    movb $0xaa, %dl
    cmpxchgb %dl, 0x103
    movb $0x55, %al
    cmpxchgb %dl, 0x103
    movb 0x103, %bl
    invd
    wbinvd
    fninit
    fld1
    fld1
    faddp
    fstpl 0x10b
    fnstsw %ax
    movw $0x037e, 0x116
    fldcw 0x116
    fldz
    fldz
    fdivp
    fwait
    fnclex
    movl $0x11223344, 0x180
    movl 0x180, %edi
    movw $0xffff, %ax
    movw %ax, %ds
    movl 0x190, %edx                /* A20 enabled: physical 0x100180. */
    movl 0x190, %ebp                /* A20 masked: cached physical 0x180. */
    xorw %ax, %ax
    movw %ax, %ds
    hlt
