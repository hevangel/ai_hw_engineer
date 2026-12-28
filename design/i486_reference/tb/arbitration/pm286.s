# Accessed bit probe for the 80286. Protected mode, ring 0. The CPU keeps loading ES from
# descriptor 18h while the second master clears its A bit and counts in its DPL.
    .intel_syntax noprefix
    .code16
    .arch i286
    .set COUNT, 0x5304
    .set GDT, 0xa000
    .set PTAB, 0xc000
    .globl _start
_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    cld
    mov byte ptr ds:[PTAB], 0      # no page table: the master leaves it alone
    mov si, offset gdt
    mov di, offset GDT
    mov cx, 0x20
    rep movsb
    lgdt gdtr
    mov ax, 1
    lmsw ax
    ljmp 8, offset protected
protected:
    mov ax, 0x10
    mov ds, ax
    mov ss, ax
    mov dx, 0x18
    mov cx, offset N
1:  mov es, dx
    lar ax, dx
    inc word ptr ds:[COUNT]
    loop 1b
2:  hlt
    jmp 2b
gdtr:
    .word 0x1f
    .long GDT
    .balign 8
gdt:
    .quad 0
    .word 0xffff, 0, 0x9b00, 0
    .word 0xffff, 0, 0x9300, 0
    .word 0xffff, 0, 0x9200, 0
