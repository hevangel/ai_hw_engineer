# Busy bit probe. Protected mode, ring 0, no paging, 386 and up. Two tasks jump to each
# other, and the first one also loads TR again. Every step sets or clears the Busy bit of
# descriptor 18h while the second master counts in its DPL (+tss).
    .intel_syntax noprefix
    .code16
    .arch pentium
    .set COUNT, 0x5304
    .set GDT, 0xa000
    .set PTAB, 0xc000
    .set TSS1, 0x6000
    .set TSS2, 0x6100
    .globl _start
_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    cld
    mov byte ptr ds:[PTAB], 0      # no page table here: the master leaves it alone
    mov si, offset gdt
    mov di, offset GDT
    mov cx, 0x28
    rep movsb
    mov dword ptr ds:[TSS2 + 0x20], offset second
    mov dword ptr ds:[TSS2 + 0x24], 2
    mov dword ptr ds:[TSS2 + 0x38], 0x6f00
    mov ax, 0x10
    mov word ptr ds:[TSS2 + 0x48], ax
    mov word ptr ds:[TSS2 + 0x50], ax
    mov word ptr ds:[TSS2 + 0x54], ax
    mov word ptr ds:[TSS2 + 0x4c], 8
    lgdt gdtr
    mov eax, cr0
.if GEN >= 486
    and eax, 0x9fffffff
.endif
    or eax, 1
    mov cr0, eax
    ljmp 8, offset protected
protected:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov ax, 0x18
    ltr ax
    mov cx, offset N
1:  ljmp 0x20, 0
    lock and byte ptr ds:[GDT + 0x18 + 5], 0xfd
    mov ax, 0x18
    ltr ax
    inc word ptr ds:[COUNT]
    loop 1b
.if GEN >= 486
    wbinvd
.endif
2:  hlt
    jmp 2b
second:
    ljmp 0x18, 0
    jmp second
gdtr:
    .word 0x27
    .long GDT
    .balign 8
gdt:
    .quad 0
    .word 0xffff, 0, 0x9b00, 0
    .word 0xffff, 0, 0x9300, 0xf
    .word 0x67, TSS1, 0x8900, 0
    .word 0x67, TSS2, 0x8900, 0
