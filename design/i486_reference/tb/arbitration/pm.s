# Accessed/Dirty probe. Protected mode, ring 0, identity paging, 386 and up.
# The CPU keeps loading ES from descriptor 18h and keeps reading and writing page 20000h.
# The second master keeps clearing the A and D bits, and counts in bits the CPU must not
# change: DPL in the descriptor, AVL (bits 9-11) in the PTE. CROSS = 1 adds a locked
# operand on two pages.
    .intel_syntax noprefix
    .code16
    .arch pentium
    .set COUNT, 0x5304
    .set GDT, 0xa000
    .set PDIR, 0xb000
    .set PTAB, 0xc000
    .globl _start
_start:
    cli
    xor ax, ax
    mov ds, ax
    mov ss, ax
    mov sp, 0x7000
    mov es, ax
    cld
    mov si, offset gdt
    mov di, offset GDT
    mov cx, 0x20
    rep movsb
    lgdt gdtr
    mov edi, offset PDIR
    mov dword ptr [edi], offset PTAB + 7
    mov edi, offset PTAB
    mov eax, 0x67
    mov cx, 256
1:  mov dword ptr [edi], eax
    add edi, 4
    add eax, 0x1000
    loop 1b
    mov eax, offset PDIR
    mov cr3, eax
    mov eax, cr0
.if GEN >= 486
    and eax, 0x9fffffff
.endif
    or eax, 0x80000001
    mov cr0, eax
    ljmp 8, offset protected
protected:
    mov ax, 0x10
    mov ds, ax
    mov ss, ax
    mov dx, 0x18
    mov cx, offset N
2:  mov es, dx
    mov eax, cr3
    mov cr3, eax
    mov ebx, 0x20000
    mov ax, word ptr [ebx]
    mov word ptr [ebx], ax
.if CROSS                          # both lines modified in the cache, then a locked access to both
    mov ebx, 0x30ffe
    mov ax, word ptr [ebx - 14]
    mov ax, word ptr [ebx + 2]     # a write miss does not allocate: read first
    mov word ptr [ebx - 14], ax
    mov word ptr [ebx + 2], ax
    lock inc dword ptr [ebx]
.endif
    inc word ptr ds:[COUNT]
    loop 2b
.if GEN >= 486
    wbinvd
.endif
3:  hlt
    jmp 3b
gdtr:
    .word 0x1f
    .long GDT
    .balign 8
gdt:
    .quad 0
    .word 0xffff, 0, 0x9b00, 0
    .word 0xffff, 0, 0x9300, 0xf
    .word 0xffff, 0, 0x9200, 0xf
