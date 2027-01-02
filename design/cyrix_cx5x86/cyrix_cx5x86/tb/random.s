# Wrapper for a random program: the same body runs as a Linux process and on the
# RTL. The body uses only the buffer, so no address reaches the compared state.
.if NATIVE
.set BASE, 0
.code32
.globl _start
.text
_start:
.else
.set BASE, 0xf0000
.include "boot.inc"
program:
.macro cfg_write index, value
    movb $\index, %al
    outb %al, $0x22
    movb $\value, %al
    outb %al, $0x23
.endm
    cfg_write 0xc3, 0x10           # MAPEN
    cfg_write 0x20, PREDICT
.if WRITEBACK
    cfg_write 0xc2, 0x02           # USE_WBAK
    movl %cr0, %eax
    orl $0x20000000, %eax          # NW: write-back
    movl %eax, %cr0
.endif
.if PAGING
    movl $0x61007, 0x60000
    movl $0, %ecx
1:  movl %ecx, %eax
    shll $12, %eax
    orl $7, %eax
    movl %eax, 0x61000(,%ecx,4)
    incl %ecx
    cmpl $1024, %ecx
    jne 1b
    movl $0x60000, %eax
    movl %eax, %cr3
    movl %cr0, %eax
    orl $0x80000000, %eax
    movl %eax, %cr0
.endif
.endif
# Fill the buffer and set the flags to a known state.
    movl $0, %ecx
1:
.if NATIVE
    movl initial(,%ecx,4), %eax
.else
    movl 0xf0000 + initial(,%ecx,4), %eax
.endif
    movl %eax, buf(,%ecx,4)
    movl %eax, buf+1024(,%ecx,4)
    movl %eax, buf+2048(,%ecx,4)
    movl $0, buf+3072(,%ecx,4)
    incl %ecx
    cmpl $256, %ecx
    jne 1b
    cld
    xorl %ebp, %ebp
.if NATIVE == 0
.if TIMER
    movl $TIMER, %eax
    outl %eax, $0xec
    sti
.endif
.endif
    addl $0, %ebp
.include "body.inc"
finish:
.if NATIVE
    movl %eax, result+0
    movl %ebx, result+4
    movl %ecx, result+8
    movl %edx, result+12
    movl %esi, result+16
    movl %edi, result+20
.else
    cli
    outl %eax, $0xe9
    movl %ebx, %eax
    outl %eax, $0xe9
    movl %ecx, %eax
    outl %eax, $0xe9
    movl %edx, %eax
    outl %eax, $0xe9
    movl %esi, %eax
    outl %eax, $0xe9
    movl %edi, %eax
    outl %eax, $0xe9
.endif
# Code addresses differ between the two builds, so the scratch words the body
# used for them are already back to zero.
.if NATIVE
    movl $0, %ecx
2:  movl buf(,%ecx,4), %eax
    movl %eax, result+24(,%ecx,4)
    incl %ecx
    cmpl $1024, %ecx
    jne 2b
    movl $4, %eax
    movl $1, %ebx
    movl $result, %ecx
    movl $24 + 4096, %edx
    int $0x80
    movl $1, %eax
    xorl %ebx, %ebx
    int $0x80
.else
    movl $0, %ecx
2:  movl buf(,%ecx,4), %eax
    outl %eax, $0xe9
    incl %ecx
    cmpl $1024, %ecx
    jne 2b
    xorl %eax, %eax
    outl %eax, $0xec
    outl %eax, $0xf4
    hlt
.endif
initial:
.include "data.inc"
.if NATIVE
.bss
.align 4096
buf:    .skip 4096
result: .skip 24 + 4096
passes: .skip 4
.else
.set buf, 0x20000
.set passes, 0x21000
.endif
