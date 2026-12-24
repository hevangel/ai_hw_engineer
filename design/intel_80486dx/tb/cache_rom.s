.code16
.text
    movl %cr0, %edi
    xorl %eax, %eax
    movl %eax, %cr0
    movw $0x103, %bx
    movl (%bx), %esi
    movl $0xa1b2c3d4, %eax
    movl %eax, (%bx)
    movl (%bx), %edx
    movl 0x12f, %ecx
    movl %eax, 0x150
    movl 0x150, %ebp
    movw $0xf000, %ax
    movw %ax, %ds
    movl 0, %ebx
    hlt
