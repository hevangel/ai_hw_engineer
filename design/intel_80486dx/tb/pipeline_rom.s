.code16
.text
.global _start
_start:
    movw $0x11, %ax
    movw $0x22, %cx
    movw $0x44, %dx
warm_nops:
    .rept 12
    nop
    .endr
after_nops:
    .rept 4
    addw %ax, %cx
    .endr
after_adds:
    movw $0x120, %bx
    movw (%bx), %ax
    addw %ax, %cx
    xorw %dx, %dx
    movw %cx, 2(%bx)
    jmp target
    movw $0xbad, %ax
    ud2
    .balign 4
    .byte 0xcc
target:
    movl $0x12345678, %edi
    movl %edi, %esi
    movw %ax, 2(%bx)
    movw %cx, 2(%bx)
    movw %dx, 2(%bx)
    movw %bx, 2(%bx)
    movw %si, 2(%bx)
    movw 2(%bx), %ax
halt:
    hlt
