/* L1 coherency check for amd640_socket7, 64 KB ROM image, real mode.
   1. ISA DMA writes four bytes into a line the processor holds modified: the
      line must be written back first and re-read afterwards.
   2. ISA DMA reads eight bytes the processor has only in its cache: the
      device (the bench) must receive "DIRTY!!!".
   Prints "SNOOP PASS" or "SNOOP FAIL" on port 402h and halts. */
        .code16
        .text
        .globl start
start:
        cli
        xorw %ax, %ax
        movw %ax, %ss
        movw $0x7000, %sp
        movl %cr0, %eax
        andl $0x9fffffff, %eax          /* caches on */
        movl %eax, %cr0
        wbinvd
        movw $0x2000, %ax
        movw %ax, %ds
        movl 0, %eax                    /* line filled into the L1 */
        movl $0x11111111, 0             /* exclusive: stays in the cache */
        movl $0x22222222, 4             /* modified */

        movb $0xc0, %al                 /* channel 4: cascade for 0-3 */
        outb %al, $0xd6
        movb $0x00, %al                 /* unmask it */
        outb %al, $0xd4
        outb %al, $0x0c                 /* 8237 byte pointer */
        movb $0x85, %al                 /* block, write to memory, channel 1 */
        outb %al, $0x0b
        movb $0x00, %al
        outb %al, $0x02
        outb %al, $0x02
        movb $0x03, %al                 /* four bytes */
        outb %al, $0x03
        movb $0x00, %al
        outb %al, $0x03
        movb $0x02, %al                 /* page: 20000h */
        outb %al, $0x83
        movb $0x05, %al                 /* software request, channel 1 */
        outb %al, $0x09
        call tc

        movl 0, %eax
        cmpl $0x5a5a5a5a, %eax
        jne bad
        cmpl $0x22222222, 4
        jne bad

        movl 0x40, %eax                 /* fill, then modify twice */
        movl $0x54524944, 0x40
        movl $0x54524944, 0x40          /* "DIRT" */
        movl $0x21212159, 0x44          /* "Y!!!" */
        movb $0x89, %al                 /* block, read memory, channel 1 */
        outb %al, $0x0b
        outb %al, $0x0c
        movb $0x40, %al
        outb %al, $0x02
        movb $0x00, %al
        outb %al, $0x02
        movb $0x07, %al                 /* eight bytes */
        outb %al, $0x03
        movb $0x00, %al
        outb %al, $0x03
        movb $0x05, %al
        outb %al, $0x09
        call tc
        movw $pass, %si
        jmp say
bad:    movw $fail, %si
say:    movw $0x402, %dx
next:   movb %cs:(%si), %al
        incw %si
        testb %al, %al
        jz done
        outb %al, %dx
        jmp next
done:   cli
        hlt

tc:     inb $0x08, %al
        testb $0x02, %al                /* terminal count */
        jz tc
        movw $64, %cx
pause:  loop pause
        ret

pass:   .asciz "SNOOP PASS\n"
fail:   .asciz "SNOOP FAIL\n"

        .org 0xfff0                     /* reset vector */
        ljmp $0xf000, $start
        .org 0x10000
