# Reset in real mode, then flat 32-bit protected mode with an IDT. The image is
# 64 KiB at physical F0000h, which also answers at FFFF0000h.
.section .reset, "ax"
.code16
    ljmp $0xf000, $real_entry
.text
real_entry:
    cli
    movw $0xf000, %ax
    movw %ax, %ds
    lgdtl gdt_pointer
    movl %cr0, %eax
    andl $0x9fffffff, %eax        # CD = NW = 0
    orl  $1, %eax
    movl %eax, %cr0
    .byte 0x66, 0xea
    .long 0xf0000 + flat_entry
    .word 0x08
.align 8
gdt:
    .quad 0
    .quad 0x00cf9b000000ffff      # flat code
    .quad 0x00cf93000000ffff      # flat data
gdt_pointer:
    .word . - gdt - 1
    .long 0xf0000 + gdt
.code32
.set IDT, 0x1000
.set FAULT_VECTOR, 0x0ff0
.set FAULT_RESUME, 0x0ff4
.set IRQ_COUNT, 0x0ff8
flat_entry:
    movw $0x10, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movw %ax, %fs
    movw %ax, %gs
    movl $0x9000, %esp
    # Build gates: every vector reports itself, except the timer at 40h.
    xorl %ecx, %ecx
1:  movl $0xf0000 + trap_stubs, %eax
    movl %ecx, %edx
    shll $4, %edx
    addl %edx, %eax
    cmpl $0x40, %ecx
    jne  2f
    movl $0xf0000 + timer, %eax
2:  movw %ax, IDT(,%ecx,8)
    movw $0x08, IDT+2(,%ecx,8)
    movw $0x8e00, IDT+4(,%ecx,8)
    shrl $16, %eax
    movw %ax, IDT+6(,%ecx,8)
    incl %ecx
    cmpl $65, %ecx
    jne  1b
    movl $0, IRQ_COUNT
    movl $0, FAULT_RESUME
    lidtl 0xf0000 + idt_pointer
    jmp  program
idt_pointer:
    .word 65*8 - 1
    .long IDT
timer:
    incl IRQ_COUNT
    iretl
# Sixteen bytes each.
.balign 16
trap_stubs:
.set vector, 0
.rept 65
    movb $vector, FAULT_VECTOR
    jmp  trap
    .balign 16
.set vector, vector + 1
.endr
trap:
    cmpl $0, FAULT_RESUME
    je   3f
    movl FAULT_RESUME, %esp
    movl $0, FAULT_RESUME
    movl FAULT_RESUME_EIP, %eax
    jmp  *%eax
3:  movzbl FAULT_VECTOR, %eax
    addl $0x1000, %eax
    outl %eax, $0xf4
.set FAULT_RESUME_EIP, 0x0ffc
