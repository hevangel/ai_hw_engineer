# 64 KiB real-mode diagnostic ROM. The reset CS base is high until LJMP.
.code16
.global _start
_start:
    mov %dx,%bp
    xor %ax,%ax
    mov %ax,%ds
    mov %ax,%ss
    mov $0x7000,%sp
    mov $0xb800,%ax
    mov %ax,%es
    movl $0x12345678,0x500
    movl 0x500,%eax
    addl $0x11111111,%eax
    cmpl $0x23456789,%eax
    jne failed
    mov $0xf000,%ax
    mov %ax,%ds
    mov $title,%si
    mov $0,%di
    call puts
    mov %bp,%bx
    mov $4,%cx
hex:
    rol $4,%bx
    mov %bl,%al
    and $15,%al
    cmp $10,%al
    jb digit
    add $7,%al
digit:
    add $48,%al
    call emit
    dec %cx
    jnz hex
    mov $480,%di
    mov $ram,%si
    call puts
    # Mode 0, Port A output wired to Port B input.
    mov $0x303,%dx
    mov $0x82,%al
    out %al,%dx
    mov $0x300,%dx
    mov $0x5a,%al
    out %al,%dx
    inc %dx
    in %dx,%al
    mov $empty,%si
    cmp $0x5a,%al
    jne show_ppi
    mov $loopback,%si
show_ppi:
    call puts
    mov $800,%di
    mov $sound,%si
    call puts
    mov $0x388,%dx
    in %dx,%al
    mov $empty,%si
    cmp $0xff,%al
    je show_sound
    mov $adlib,%si
show_sound:
    call puts
    mov $1120,%di
    mov $prompt,%si
    call puts
poll:
    in $0x64,%al
    test $1,%al
    jz poll
    in $0x60,%al
    cmp $13,%al
    je home
    call emit
    cmp $4000,%di
    jb poll
home:
    mov $1280,%di
    jmp poll
puts:
    mov (%si),%al
    inc %si
    test %al,%al
    jz done
    call emit
    jmp puts
emit:
    mov $7,%ah
    mov %ax,%es:(%di)
    add $2,%di
done:
    ret
failed:
    movw $0x0746,%es:0
    hlt
title: .asciz "  x86 RTL    /    Reset DX = 0x"
ram: .asciz "  RAM + ALU    PASS                ISA 0300h    "
sound: .asciz "  ISA 0388h    "
empty: .asciz "Empty"
loopback: .asciz "8255 loopback PASS"
adlib: .asciz "AdLib OPL2"
prompt: .asciz "  Keyboard test > "
.org 0xfff0
    ljmp $0xf000,$_start
.org 65536
