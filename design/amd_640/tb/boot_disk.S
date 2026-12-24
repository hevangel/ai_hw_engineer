/* Boot disk for the simulated board: a master boot record that loads a second
   part through the BIOS, checks it, writes it elsewhere, reads it back and
   compares. Prints "DISK BOOT PASS" on the screen and on port 402h. */
        .code16
        .text
        .globl start
start:
        cli
        xorw %ax, %ax
        movw %ax, %ds
        movw %ax, %es
        movw %ax, %ss
        movw $0x7c00, %sp
        sti
        movw $hello, %si
        call say
        /* sectors 2..9 (cylinder 0, head 0) to 8000h */
        movw $0x0208, %ax
        movw $0x8000, %bx
        call io
        /* each 16-bit word i of that block holds i */
        movw $0x8000, %si
        xorw %bx, %bx
        movw $2048, %cx
chk:    lodsw
        cmpw %bx, %ax
        jne bad
        incw %bx
        loop chk
        /* write them to cylinder 2, head 3, sector 1, and read them back */
        movw $0x0308, %ax
        movw $0x8000, %bx
        movw $0x0201, %cx
        movb $3, %dh
        call io_at
        movw $0x0208, %ax
        movw $0xa000, %bx
        call io_at
        movw $0x8000, %si
        movw $0xa000, %di
        movw $2048, %cx
        repe cmpsw
        jne bad
        movw $pass, %si
        call say
stop:   cli
        hlt
bad:    movw $fail, %si
        call say
        jmp stop

io:     movw $0x0002, %cx
        movb $0, %dh
io_at:  movb $0x80, %dl
        int $0x13
        jc bad
        ret

say:    lodsb
        testb %al, %al
        jz said
        movw $0x402, %dx
        outb %al, %dx
        movb $0x0e, %ah
        movw $7, %bx
        int $0x10
        jmp say
said:   ret

hello:  .asciz "DISK BOOT\r\n"
pass:   .asciz "DISK BOOT PASS\r\n"
fail:   .asciz "DISK BOOT FAIL\r\n"

        .org 510
        .word 0xaa55
