; LP11 line printer against SIMH (oracle.py --lpt): the CSR after reset,
; polled printing (CR and LF take 100 counts, other characters none), the
; interrupt when IE is set with DONE, interrupt-driven printing of a
; second line, a write to the buffer's odd byte (prints the old character),
; and RESET. Records go to RES through R4; the printed text is compared.
LPS     = 177514
LPB     = 177516

        . = 200
        .word   LPINT, 200

        . = 1000
START:  MOV     #776, SP
        MOV     #RES, R4
        MOV     @#LPS, (R4)+            ; 000200 (paper loaded)
        MOV     #MSG1, R1
P1:     MOVB    (R1)+, R0
        BEQ     P3
        MOVB    R0, @#LPB
        MOV     @#LPS, (R4)+            ; DONE already back (no wait)
        CLR     R2
P2:     INC     R2
        TSTB    @#LPS
        BPL     P2
        MOV     R2, (R4)+               ; polls until DONE
        BR      P1
P3:     MOVB    #'X, @#LPB+1            ; odd byte: prints the old character
        TSTB    @#LPS
        BPL     .-4
        MOV     #MSG2, R1               ; interrupt-driven second line
        CLR     R3
        MOV     #100, @#LPS             ; IE with DONE: interrupt now
W:      TST     R3
        BEQ     W
        MOV     @#LPS, (R4)+
        MOV     R3, (R4)+
        RESET
        MOV     @#LPS, (R4)+
        MOV     @#LPB, (R4)+
        MOV     #RES, R0
        HALT

LPINT:  MOVB    (R1)+, R0
        BEQ     LP1
        MOVB    R0, @#LPB
        INC     R5
        RTI
LP1:    CLR     @#LPS
        INC     R3
        RTI

MSG1:   .ascii  /HELLO, LP11/
        .byte   15, 12, 0
MSG2:   .ascii  /SECOND LINE/
        .byte   15, 12, 14, 0
        .even

        . = 4000
RES:    .blkw   100
        .end    START
