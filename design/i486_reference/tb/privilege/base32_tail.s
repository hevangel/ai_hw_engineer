cg_target:                              # call gate target, two dword parameters
    movl %cs, %eax;      movl %eax, %ss:0x540
    movl 8(%esp), %eax;  movl %eax, %ss:0x544
    movl 12(%esp), %eax; movl %eax, %ss:0x548
    movl 20(%esp), %eax; movl %eax, %ss:0x54c
    lret $8
conf:                                   # conforming code
    movl %cs, %eax; movl %eax, %ss:0x540
    lret
ring3_int: iret
trap_iret: iret
int16_target:                           # 16-bit frame: IP CS FLAGS SP SS
    movl %esp, %ss:0x540
    movw (%esp), %ax; movzwl %ax, %eax; movl %eax, %ss:0x544
    movw 6(%esp), %ax; movzwl %ax, %eax; movl %eax, %ss:0x548
    iretw
cg_same: movl $1, %ss:0x540
    lret
