/* L1 coherency check for amd640_socket7: cache a line, let ISA DMA overwrite
   it in DRAM, read it again. 64 KB ROM image, real mode. Prints "SNOOP PASS"
   or "SNOOP FAIL" on port 402h and halts. */
        .code16
        .text
        .globl start
start:
        cli
        movl %cr0, %eax
        andl $0x9fffffff, %eax          /* caches on */
        movl %eax, %cr0
        wbinvd
        movw $0x2000, %ax
        movw %ax, %ds
        movl $0x11111111, 0
        movl 0, %eax                    /* line filled into the L1 */
        movl 0, %ebx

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
wait:   inb $0x08, %al
        testb $0x02, %al                /* terminal count */
        jz wait
        movw $64, %cx
pause:  loop pause

        movl 0, %eax
        movw $pass, %si
        cmpl $0x5a5a5a5a, %eax
        je say
        movw $fail, %si
say:    movw $0x402, %dx
next:   movb %cs:(%si), %al
        incw %si
        testb %al, %al
        jz done
        outb %al, %dx
        jmp next
done:   cli
        hlt

pass:   .asciz "SNOOP PASS\n"
fail:   .asciz "SNOOP FAIL\n"

        .org 0xfff0                     /* reset vector */
        ljmp $0xf000, $start
        .org 0x10000
