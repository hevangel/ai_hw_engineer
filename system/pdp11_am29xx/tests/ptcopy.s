; Paper-tape copy: reader interrupts (vector 70) feed the punch, whose
; interrupts (vector 74) drain a small ring buffer. The program WAITs, and
; stops when the reader reports ERR (end of tape) and the ring is empty.
        . = 70
        .word   RDRISR, 200
        .word   PCHISR, 200
        . = 1000
START:  MOV     #776, SP
        MOV     #101, @#177550          ; reader: interrupt enable and GO
        MOV     #100, @#177554          ; punch: interrupt enable (DONE: at once)
LOOP:   TST     EOT
        BEQ     1$
        CMP     HEAD, TAIL              ; tape ended: wait for the ring to drain
        BNE     1$
        TSTB    @#177554                ; and the last frame to be punched
        BMI     FIN
1$:     WAIT
        BR      LOOP
FIN:    CLR     @#177554
        MOV     COUNT, R0
        HALT
; Reader: an ERR interrupt is the end of the tape.
RDRISR: TST     @#177550
        BPL     1$
        INC     EOT
        CLR     @#177550
        RTI
1$:     MOVB    @#177552, @TAIL
        INC     TAIL
        BIC     #177760, TAIL           ; 16-byte ring at RING
        BIS     #RING, TAIL
        INC     COUNT
        BIS     #1, @#177550            ; GO for the next frame
        TSTB    @#177554                ; punch idle: start it
        BPL     2$
        MOV     #100, @#177554          ; re-enabling with DONE set interrupts
2$:     RTI
; Punch: send the next byte if there is one.
PCHISR: CMP     HEAD, TAIL
        BEQ     1$
        MOVB    @HEAD, @#177556
        INC     HEAD
        BIC     #177760, HEAD
        BIS     #RING, HEAD
        RTI
1$:     CLR     @#177554                ; nothing to punch: interrupts off
        RTI
EOT:    .word   0
COUNT:  .word   0
HEAD:   .word   RING
TAIL:   .word   RING
        . = 2000                        ; RING is 16-byte aligned
RING:   .blkb   16.
        .end    START
