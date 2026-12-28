/* Early board initialisation for the simulated AMD-640 board, the job a board
   maker's boot block does before the generic BIOS. tb_p5 places it in an unused
   area of the BIOS image at F000:A000 and points the reset vector at it.
   Register use follows data sheets 21090C and 21095B. */
        .code16
        .text
        .globl start

        .macro cfgw dev, fn, reg, val
        movl $(0x80000000 | (\dev << 11) | (\fn << 8) | (\reg & 0xfc)), %eax
        movw $0xcf8, %dx
        outl %eax, %dx
        movw $(0xcfc + (\reg & 3)), %dx
        movb $\val, %al
        outb %al, %dx
        .endm
        .macro cmos reg, val
        movb $\reg, %al
        outb %al, $0x70
        movb $\val, %al
        outb %al, $0x71
        .endm

start:
        cli
        /* one 16 MB bank */
        cfgw 0, 0, 0x5a, 4
        cfgw 0, 0, 0x5b, 4
        cfgw 0, 0, 0x5c, 4
        cfgw 0, 0, 0x5d, 4
        cfgw 0, 0, 0x5e, 4
        cfgw 0, 0, 0x5f, 4
        /* 256 KB write-back L2 */
        cfgw 0, 0, 0x51, 0x00
        cfgw 0, 0, 0x52, 0x12           /* and F0000h cacheable */
        cfgw 0, 0, 0x50, 0x80
        /* shadow the BIOS: writes to DRAM, copy, then read DRAM, protected */
        cfgw 0, 0, 0x63, 0x10
        movw $0xf000, %ax
        movw %ax, %ds
        movw %ax, %es
        xorw %si, %si
        xorw %di, %di
        movw $0x4000, %cx
        cld
        rep movsl
        cfgw 0, 0, 0x63, 0x20
        /* the AMD-645: primary IDE channel */
        cfgw 7, 1, 0x40, 0x02
        cfgw 7, 1, 0x04, 0x05
        /* CMOS: 640 KB base, 15 MB extended, boot from the hard disk */
        cmos 0x15, 0x80
        cmos 0x16, 0x02
        cmos 0x17, 0x00
        cmos 0x18, 0x3c
        cmos 0x30, 0x00
        cmos 0x31, 0x3c
        cmos 0x34, 0x00
        cmos 0x35, 0x00
        cmos 0x3d, 0x02
        /* processor caches on */
        movl %cr0, %eax
        andl $0x9fffffff, %eax
        movl %eax, %cr0
        wbinvd
        ljmp $0xf000, $0xe05b
