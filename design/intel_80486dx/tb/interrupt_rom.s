.code16
.global reset_entry, after_interrupt, handler, stop, finished
reset_entry:
    cli
    xorw %ax, %ax
    movw %ax, %ss
    movw $0x80, %sp
    movw $handler, 0x60
    movw $0xf000, 0x62
    sti
    int $0x18
after_interrupt:
    movw 0x200, %ax
stop:
    hlt
finished:

handler:
    pushfw
    popw %ax
    movw %ax, 0x200
    iret
