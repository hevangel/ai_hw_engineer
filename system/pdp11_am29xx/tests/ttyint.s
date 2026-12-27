; Interrupt-driven console output with WAIT (KL11 transmitter, vector 64).
        . = 64
        .word   TTOISR, 200             ; new PSW: priority 4
        . = 1000
START:  MOV     #776, SP
        MOV     #MSG, R1
        MOV     #100, @#177564          ; transmitter interrupt enable
LOOP:   TST     FLAG
        BNE     FIN
        WAIT
        BR      LOOP
FIN:    MOV     @#177564, R2
        HALT
TTOISR: MOVB    (R1)+, R0
        BEQ     DONE
        MOVB    R0, @#177566
        INC     COUNT
        RTI
DONE:   CLR     @#177564
        INC     FLAG
        RTI
FLAG:   .word   0
COUNT:  .word   0
MSG:    .ascii  /HELLO, PDP-11/
        .byte   15, 12, 0
        .even
        .end    START
