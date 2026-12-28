# Processor-extension transfers of the 80286. Each ESC gives the 80287 in the bench an
# operand, at even and odd addresses, to load and to store (+pe).
    .intel_syntax noprefix
    .code16
    .arch i286
    .arch .287
    .set COUNT, 0x5304
    .globl _start
_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    mov cx, offset N
1:  fld qword ptr ds:[0x5400]
    call spin
    fstp qword ptr ds:[0x5411]
    call spin
    fld qword ptr ds:[0x5421]
    call spin
    fstp qword ptr ds:[0x5430]
    call spin
    inc word ptr ds:[COUNT]
    loop 1b
2:  hlt
    jmp 2b
spin:                              # requests are served between these instructions
    mov dx, 12
3:  inc bx
    dec dx
    jnz 3b
    ret
