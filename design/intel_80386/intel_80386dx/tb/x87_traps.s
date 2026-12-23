# Stores that an unmasked x87 exception blocks (387PRM 3.2.5): memory and the
# x87 stack stay as they were, and vector 16 follows at the next WAIT.
# Word 5F0h holds the number of the check in progress, 5F2h the traps taken.
.code16
.global start, pass
.macro blocked id, control, operand, store, words
    movw $\id, 0x5f0
    fninit
    fldt \operand
    fnclex
    fldcw \control
    movw $0x600, %di
    movw $5, %cx
    movw $0x5aa5, %ax
    rep stosw
    movw $wait_\id, 0x5f4
    \store 0x600
wait_\id:
    fwait
    cmpw $\id, 0x5f2
    jne bad
    movw $0x600, %di                # nothing was written
    movw $5, %cx
    movw $0x5aa5, %ax
    repe scasw
    jne bad
    fnstsw %ax                      # still one register on the stack
    andw $0x3800, %ax
    cmpw $0x3800, %ax
    jne bad
.endm
start:
    cli
    xorw %ax, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movw $0x5e0, %sp
    cld
    movw $trap, 0x40
    movw $0, 0x42
    movw $0, 0x5f2
    blocked 1, cw_invalid, big, fistpl
    blocked 2, cw_invalid, big, fistps
    blocked 3, cw_invalid, big, fistpll
    blocked 4, cw_invalid, big, fbstp
    blocked 5, cw_overflow, big, fstps
    blocked 6, cw_overflow, big, fstpl
    blocked 7, cw_underflow, tiny, fsts
    blocked 8, cw_underflow, tiny, fstl

    movw $20, 0x5f0                 # P does not block: the store completes
    fninit
    fldt third
    fldcw cw_precision
    movw $wait_20, 0x5f4
    fstps 0x600
wait_20:
    fwait
    cmpw $9, 0x5f2
    jne bad
    cmpl $0x3eaaaaab, 0x600
    jne bad
    movw $21, 0x5f0                 # masked: the integer indefinite
    fninit
    fldt big
    fistpl 0x600
    fwait
    cmpl $0x80000000, 0x600
    jne bad
    fldl two                        # and the unit still works
    fistpl 0x600
    fwait
    cmpl $2, 0x600
    jne bad
    cmpw $9, 0x5f2
    jne bad
pass:
    hlt
bad:
    hlt
trap:
    pushw %bp
    movw %sp, %bp
    pushw %ax
    movw 2(%bp), %ax
    cmpw 0x5f4, %ax
    jne bad
    incw 0x5f2
    popw %ax
    popw %bp
    fnclex
    iret
.p2align 4
big:    .quad 0x80000000deadbeef
        .word 0x7f00
.p2align 4
tiny:   .quad 0x80000000deadbeef
        .word 0x0040
.p2align 4
third:  .quad 0xaaaaaaaaaaaaaaab
        .word 0x3ffd
two:    .double 2.0
cw_invalid:   .word 0x037e
cw_overflow:  .word 0x0377
cw_underflow: .word 0x036f
cw_precision: .word 0x035f
