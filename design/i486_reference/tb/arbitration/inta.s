# Waits for an interrupt with IF set. The 80286 bench counts the Ti states between the INTA cycles.
    .intel_syntax noprefix
    .code16
    .arch i286
    .globl _start
_start:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, 0x7000
    sti
1:  nop
    jmp 1b
