/* Reset ROM for the Linux 1.2 protected-mode boot handoff. */
.code16
.section .text
.org 0xe000
start:
    cli
    /* Match the Linux 1.2 setup handoff: IRQ vectors 20h through 2fh. */
    movb $0x11, %al
    outb %al, $0x20
    outb %al, $0xa0
    movb $0x20, %al
    outb %al, $0x21
    movb $0x28, %al
    outb %al, $0xa1
    movb $0x04, %al
    outb %al, $0x21
    movb $0x02, %al
    outb %al, $0xa1
    movb $0x01, %al
    outb %al, $0x21
    outb %al, $0xa1
    movb $0xff, %al
    outb %al, $0xa1
    movb $0xfb, %al
    outb %al, $0x21
.ifdef CYRIX
    /* BIOS-style cache setup: 640K-1M non-cacheable (CCR0.NC1) and release
       the 4 GByte reset region (NCR1 size at index C6h). */
    movb $0xc0, %al
    outb %al, $0x22
    movb $0x02, %al
    outb %al, $0x23
    movb $0xc6, %al
    outb %al, $0x22
    movb $0x00, %al
    outb %al, $0x23
.endif
    xorw %ax, %ax
    movw %ax, %ds
    data32 lgdt %cs:gdt_descriptor
    movl %cr0, %eax
    orl $1, %eax
    movl %eax, %cr0
    ljmpl $0x10, $0x100000

.balign 8
gdt:
    .quad 0, 0, 0x00cf9a000000ffff, 0x00cf92000000ffff
gdt_end:
gdt_descriptor:
    .word gdt_end - gdt - 1
    .long 0xf0000 + gdt

.org 0xfff0
    ljmp $0xf000, $0xe000
.org 0x10000
