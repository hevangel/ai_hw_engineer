/* Protected-mode i486 regression. Link at zero; the reset stub jumps to boot. */
.text
.org 0x1000
    .long 0x201f                    /* PDE: user, writable, PCD+PWT */
.org 0x2000
    .set frame, 0
    .rept 16
    .if frame == 0x6000
    .long frame + 0x17              /* Code fetches stay visible to the testbench. */
    .else
    .long frame + 7
    .endif
    .set frame, frame + 0x1000
    .endr
    .long 0xa017                    /* linear 0x10000, PCD */
    .long 0                         /* linear 0x11000, absent */
.org 0x204c
    .long 0x3017                    /* linear 0x13000, PCD */
    .long 0x700f                    /* linear 0x14000, PWT */
.org 0x2060
    .long 0xb00f                    /* linear 0x18000, PWT */
.org 0x2080
    .long 0xc007                    /* linear 0x20000 */
.org 0x20a0
    .long 0xd007                    /* linear 0x28000 */
.org 0x20c0
    .long 0xe007                    /* linear 0x30000 */
.org 0x20e0
    .long 0xf011                    /* linear 0x38000, supervisor read-only */
.org 0x3fff
    .byte 0xaa
.org 0x4000
    .long 0, 0x9000, 0x10           /* TSS: ESP0, SS0 */
    .zero 90
    .word 104
.org 0x5000
.macro gate vector, handler, attributes=0x8e00
    .org 0x5000 + \vector * 8
    .word \handler, 8, \attributes, 0
.endm
    gate 13, gp_handler
    gate 14, pf_handler
    gate 17, ac_handler
    gate 0x30, finish, 0xee00

.org 0x6000
.code16
boot:
    cli
    lgdt gdt_ptr
    movl %cr0, %eax
    orl $1, %eax
    movl %eax, %cr0
    ljmpl $8, $protected
.code32
protected:
    movw $0x10, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movl $0x9000, %esp
    lidt idt_ptr
    movw $0x28, %ax
    ltr %ax
    movl $0x1010, %eax
    movl %eax, %cr3
    movl $0x80040001, %eax          /* PG, AM, PE; initial WP=0, CD=0 */
    movl %eax, %cr0

    movl $0x76543210, 0x38000       /* Supervisor override with WP=0. */
    cmpl $0x76543210, 0x38000
    jne failed
    orl $0x10000, %eax
    movl %eax, %cr0
    cmpl $0x76543210, 0x38000       /* Cache translation with D=1 and R/W=0. */
    jne failed
wp_fault:
    movl $0xdeadbeef, 0x38000
wp_resume:
    cmpl $0x76543210, 0x38000
    jne failed

    cmpl $0x332211aa, 0x13fff      /* Unaligned read split between two PTEs. */
    jne failed

    movl %cr3, %eax
    movl %eax, %cr3                /* Start the replacement test with empty ways. */
    /* Fill one TLB set. The bus monitor checks exact page-walk counts. */
    cmpl $0xa0a0a0a0, 0x10000
    jne failed
    cmpl $0xb0b0b0b0, 0x18000
    jne failed
    cmpl $0xc0c0c0c0, 0x20000
    jne failed
    cmpl $0xd0d0d0d0, 0x28000
    jne failed
    cmpl $0xa0a0a0a0, 0x10000     /* Touch way holding linear A. */
    jne failed
    cmpl $0xe0e0e0e0, 0x30000     /* Evicts C under tree pseudo-LRU. */
    jne failed
    cmpl $0xd0d0d0d0, 0x28000
    jne failed
    cmpl $0xc0c0c0c0, 0x20000     /* C must walk again. */
    jne failed
    movl $0xe017, 0x2040          /* Change A's PTE behind its translation. */
    cmpl $0xa0a0a0a0, 0x10000
    jne failed
    invlpg 0x10000
    cmpl $0xe0e0e0e0, 0x10000
    jne failed
    cmpl $0xd0d0d0d0, 0x28000     /* INVLPG preserves D. */
    jne failed

    pushl $0x23
    pushl $0x9800
    pushl $0x40002
    pushl $0x1b
    pushl $user_mode
    iret

user_mode:
    movw $0x23, %ax
    movw %ax, %ds
    pushfl
    popl %eax
    testl $0x40000, %eax
    jz failed
    andl $0xfffbffff, %eax
    pushl %eax
    popfl
    movw 0x10001, %ax              /* Unaligned access with AC clear. */
    cmpw $0xe0e0, %ax
    jne failed
    pushfl
    popl %eax
    orl $0x40000, %eax
    pushl %eax
    popfl
ac_word:
    movw 0x10001, %ax
ac_dword:
    movl $0xdeadbeef, 0x10001
pf_before_ac:
    movl 0x10fff, %eax
supervisor_page:
    movl 0x38000, %eax
user_invlpg:
    invlpg 0x10000
user_resume:
    int $0x30

pf_handler:
    movl %cr2, %eax
    cmpl $wp_fault, 4(%esp)
    je wp_handler
    cmpl $supervisor_page, 4(%esp)
    je supervisor_pf_handler
    cmpl $pf_before_ac, 4(%esp)
    jne failed
    cmpl $4, (%esp)                /* Nonpresent user read. */
    jne failed
    cmpl $0x11000, %eax
    jne failed
    movl $supervisor_page, 4(%esp)
    jmp exit_fault
supervisor_pf_handler:
    cmpl $5, (%esp)                /* Present supervisor page, user read. */
    jne failed
    cmpl $0x38000, %eax
    jne failed
    movl $user_invlpg, 4(%esp)
    jmp exit_fault
wp_handler:
    cmpl $3, (%esp)                /* Present supervisor write. */
    jne failed
    cmpl $0x38000, %eax
    jne failed
    movl $wp_resume, 4(%esp)
    jmp exit_fault

ac_handler:
    cmpl $0, (%esp)
    jne failed
    testl $0x40000, 12(%esp)       /* AC in the fault's saved EFLAGS. */
    jz failed
    cmpl $ac_word, 4(%esp)
    je ac_word_seen
    cmpl $ac_dword, 4(%esp)
    jne failed
    movl $pf_before_ac, 4(%esp)
    jmp exit_fault
ac_word_seen:
    movl $ac_dword, 4(%esp)
    jmp exit_fault

gp_handler:
    cmpl $0, (%esp)
    jne failed
    cmpl $user_invlpg, 4(%esp)
    jne failed
    movl $user_resume, 4(%esp)
exit_fault:
    addl $4, %esp
    iret

finish:
    cmpl $0xe0e0e0e0, 0x10000     /* Faulting dword store had no data side effect. */
    jne failed
    movl $0x48660001, 0x7000
    hlt
failed:
    movl $0xdead0000, 0x7000
    hlt
.align 8
gdt:
    .quad 0
    .quad 0x00cf9b000000ffff      /* ring 0 code */
    .quad 0x00cf93000000ffff      /* ring 0 data */
    .quad 0x00cffb000000ffff      /* ring 3 code */
    .quad 0x00cff3000000ffff      /* ring 3 data */
    .quad 0x0000890040000067      /* 32-bit available TSS, base 0x4000 */
gdt_end:
gdt_ptr:
    .word gdt_end - gdt - 1
    .long gdt
idt_ptr:
    .word 0x187
    .long 0x5000
.org 0x7000
    .long 0x00332211
.org 0xa000
    .long 0xa0a0a0a0
.org 0xb000
    .long 0xb0b0b0b0
.org 0xc000
    .long 0xc0c0c0c0
.org 0xd000
    .long 0xd0d0d0d0
.org 0xe000
    .long 0xe0e0e0e0
