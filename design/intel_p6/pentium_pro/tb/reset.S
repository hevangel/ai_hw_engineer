/* A ROM for the package bench. The reset alias is mapped by the bus agent. */
.intel_syntax noprefix
.code16
.section .text
.org 0x500
gdtr:
    .word 23
    .long gdt
gdt:
    .quad 0, 0x00cf9b000000ffff, 0x00cf93000000ffff
.org 0xf0000
start:
    cmp edx, 0x617
    jne fail
    mov ax, cs
    cmp ax, 0xf000
    jne fail
    mov eax, cr0
    cmp eax, 0x60000010
    jne fail
    mov al, 0x51
    out 0x80, al
.ifdef ATOMIC
    /* Caches still disabled. Each dword spans two package transfers.
       The agent writes a new value before granting each request. */
    mov eax, 0xcafef00d
    xchg dword ptr [0x601e], eax
    cmp eax, 0x01234567
    jne fail
    lock add dword ptr [0x601e], 1
.endif
    lgdt [0x500]
    mov ecx, 0x2ff
    rdmsr
    or eax, edx
    jnz fail
    mov eax, 0x806
    wrmsr
    mov eax, 0x11
    mov cr0, eax
    .byte 0x66,0xea
    .long protected
    .word 8
fail:
    hlt
.code32
.org 0xf0100
protected:
    mov ax, 16
    mov ds, ax
    mov ss, ax
    mov esp, 0x8000
    mov eax, 0x12345678
    push eax
    pop ebx
    cmp ebx, eax
    jne stop
    mov dx, 0x1234
    out dx, eax
    xor eax, eax
    in eax, dx
    cmp eax, 0x89abcdef
    jne stop
    mov al, 0xa5
    out 0x80, al
stop:
    hlt
.org 0xffff0
.code16
    ljmp 0xf000, 0
.org 0x100000
