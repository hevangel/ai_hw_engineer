.code16
cg_target:                              # two word parameters
    movw %cs, %ss:0x540
    movw %sp, %bp
    movw 4(%bp), %ax; movw %ax, %ss:0x544
    movw 6(%bp), %ax; movw %ax, %ss:0x548
    movw 10(%bp), %ax; movw %ax, %ss:0x54c
    lret $4
conf: movw %cs, %ss:0x540
    lret
trap_iret: iret
cg_same: movw $1, %ss:0x540
    lret
