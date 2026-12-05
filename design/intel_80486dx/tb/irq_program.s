.code16
.text
    movw $0x1f0, %sp
    sti
    nop
    movl %cr0, %eax
    andl $0x9fffffff, %eax
    movl %eax, %cr0
    movw 0x140, %ax                 /* Prime the cache before the external snoop. */
    movw 0x140, %cx                 /* See the DMA replacement. */
    hlt
.org 0x40
    movw $0x1234, %bx
    iret
