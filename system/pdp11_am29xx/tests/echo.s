; Keyboard interrupts (vector 60): echo each character in upper case until
; a period, then print the count and halt. The main program WAITs.
        . = 60
        .word   KBDISR, 200
        . = 1000
START:  MOV     #776, SP
        MOV     #100, @#177560          ; receiver interrupt enable
LOOP:   TST     STOP
        BNE     FIN
        WAIT
        BR      LOOP
FIN:    CLR     @#177560
        MOV     COUNT, R0               ; print the count as one octal digit
        BIC     #177770, R0
        ADD     #'0, R0
        JSR     PC, PUTC
        MOV     COUNT, R5
3$:     TSTB    @#177564                ; let the last character finish
        BPL     3$
        HALT
PUTC:   TSTB    @#177564                ; polled output
        BPL     PUTC
        MOVB    R0, @#177566
        RTS     PC
KBDISR: MOVB    @#177562, R0
        BIC     #177600, R0
        CMPB    R0, #'.
        BNE     1$
        INC     STOP
        RTI
1$:     CMPB    R0, #'a
        BLO     2$
        CMPB    R0, #'z
        BHI     2$
        SUB     #40, R0
2$:     JSR     PC, PUTC
        INC     COUNT
        RTI
STOP:   .word   0
COUNT:  .word   0
        .end    START
