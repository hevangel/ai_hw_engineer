# Busy bit probe for the 80286. Protected mode, ring 0. Every step sets or clears the Busy
# bit of descriptor 18h while the second master counts in its DPL (+tss). The first loop
# uses JMP, CALL and IRET. The second uses a task gate, INT, LTR and JMP.
    .intel_syntax noprefix
    .code16
    .arch i286
    .set COUNT, 0x5304
    .set LEFT, 0x5400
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
    mov byte ptr ds:[PTAB], 0      # no page table: the master leaves it alone
    mov si, offset gdt
    mov di, offset GDT
    mov cx, 0x30
    rep movsb
    mov word ptr ds:[TSS2 + 0x0e], offset second
    mov word ptr ds:[TSS2 + 0x10], 2
    mov word ptr ds:[TSS2 + 0x1a], 0x6f00
    mov ax, 0x10
    mov word ptr ds:[TSS2 + 0x22], ax
    mov word ptr ds:[TSS2 + 0x26], ax
    mov word ptr ds:[TSS2 + 0x28], ax
    mov word ptr ds:[TSS2 + 0x24], 8
    lgdt gdtr
    lidt idtr
    mov ax, 1
    lmsw ax
    ljmp 8, offset protected
protected:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov ax, 0x18
    ltr ax
    mov cx, offset N
1:  ljmp 0x20, 0                   # clears Busy of 18h
    iret                           # entered by CALL, which set it; IRET clears it
    inc word ptr ds:[COUNT]
    loop 1b
    mov word ptr ds:[LEFT], offset N
    mov word ptr ds:[TSS2 + 0x0e], offset third
    ljmp 0x20, 0
    iret                           # entered through the task gate
3:  jmp 3b                         # not reached
second:
    lcall 0x18, 0
    ljmp 0x18, 0                   # sets Busy of 18h again
    jmp second
third:
    int 0                          # task gate: sets Busy of 18h, and its IRET clears it
fourth:
    mov ax, 0x18
    ltr ax                         # sets Busy of 18h
    and byte ptr ds:[GDT + 0x20 + 5], 0xfd      # the master leaves 20h alone
    inc word ptr ds:[COUNT]
    dec word ptr ds:[LEFT]
    jz 2f
    mov word ptr ds:[TSS2 + 0x0e], offset fourth
    ljmp 0x20, 0                   # clears it, and continues at `fourth`
2:  hlt
    jmp 2b
gdtr:
    .word 0x2f
    .long GDT
idtr:
    .word 7
    .long idt
    .balign 8
idt:
    .word 0, 0x18, 0x8500, 0       # task gate to 18h
gdt:
    .quad 0
    .word 0xffff, 0, 0x9b00, 0
    .word 0xffff, 0, 0x9300, 0
    .word 0x2b, TSS1, 0x8100, 0
    .word 0x2b, TSS2, 0x8100, 0
    .quad 0
