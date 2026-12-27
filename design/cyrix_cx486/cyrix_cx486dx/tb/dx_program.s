# Self-checking real-mode ROM for the Cx486DX transaction top.
.code16
.macro report
    outl %eax, $0xe0
.endm
.macro cfg_write index, value
    movb $\index, %al
    outb %al, $0x22
    movb $\value, %al
    outb %al, $0x23
.endm
.macro cfg_read index
    movb $\index, %al
    outb %al, $0x22
    xorl %eax, %eax
    inb $0x23, %al
    report
.endm

.globl _start
_start:
    xorw %ax, %ax
    movw %ax, %ds
    movw %ax, %ss
    movw $0x700, %sp
    movl %edx, %eax             # 1: reset EDX
    report
    movl %cr0, %eax             # 2: reset CR0
    report
    xorw %ax, %ax               # 3: 5/2 leaves the flags alone
    sahf
    movw $5, %ax
    movb $2, %bl
    divb %bl
    lahf
    movzbl %ah, %eax
    report
    movw $ud_handler, 6*4       # 4: CPUID raises #UD
    movw %cs, 6*4+2
    cpuid
    cfg_read 0xfe               # 5: DIR0
    cfg_read 0xff               # 6: DIR1
    cfg_read 0xc0               # 7: reserved on-chip index
    xorl %eax, %eax             # 8: unarmed port 23h is external
    inb $0x23, %al
    report
    cfg_read 0x10               # 9: index outside the on-chip range
    cfg_write 0xc1, 0xff        # 10: CCR1 implemented bits
    cfg_read 0xc1
    cfg_write 0xc2, 0xff        # 11: CCR2
    cfg_read 0xc2
    cfg_write 0xc3, 0x0a        # 12: CCR3
    cfg_read 0xc3
    cfg_write 0xce, 0x12        # 13: SMAR byte
    cfg_read 0xce
    cfg_write 0xfe, 0x00        # 14: DIR0 is read only
    cfg_read 0xfe
    cfg_write 0xc3, 0x01        # 15-18: SMI_LOCK freezes the SMM controls
    cfg_write 0xc1, 0x00
    cfg_read 0xc1
    cfg_write 0xc3, 0x0a
    cfg_read 0xc3
    cfg_write 0xce, 0x34
    cfg_read 0xce
    cfg_read 0xc2
    fninit                      # 19: on-chip FPU
    fld1
    fld1
    faddp
    fstps 0x600
    movl 0x600, %eax
    report
    movl $0x11223344, %eax      # 20
    bswap %eax
    report
    movl $5, 0x604              # 21
    movl $5, %eax
    movl $9, %ebx
    lock cmpxchgl %ebx, 0x604
    movl 0x604, %eax
    report
    movl %cr0, %eax             # 22-24: line fill, hit, stale until INVD
    andl $0x9fffffff, %eax
    movl %eax, %cr0
    movl $0x55667788, 0x800
    movl 0x800, %eax
    movl $0xcafef00d, %eax
    outl %eax, $0xe8            # external master rewrites 800h
    movl 0x800, %eax
    report
    invd
    movl 0x800, %eax
    report
    movl 0x800, %eax
    inw $0xe6, %ax              # line-fill starts seen at 800h
    movzwl %ax, %eax
    report
    movl $0x600dc0de, %eax
    report
    cli
    hlt

ud_handler:
    pushw %bp
    movw %sp, %bp
    movl $0x0d000000, %eax
    report
    addw $2, 2(%bp)
    popw %bp
    iretw

.org 0x1f0
    .byte 0xea
    .word _start, 0xf000
.org 0x200
