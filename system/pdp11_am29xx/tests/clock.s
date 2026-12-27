; KW11-L line clock (vector 100, priority 6): count 5 ticks while WAITing,
; then halt. Raising the priority to 6 holds the clock off.
        . = 100
        .word   CLKISR, 300
        . = 1000
START:  MOV     #776, SP
        MOV     #300, @#177776          ; priority 6: clock request held off
        MOV     #100, @#177546          ; clock interrupt enable
        MOV     #1000, R1
1$:     DEC     R1                      ; let ticks arrive while blocked
        BNE     1$
        TST     TICKS
        BNE     BAD
        CLR     @#177776                ; priority 0: the pending tick enters
LOOP:   CMP     TICKS, #5
        BHIS    FIN
        WAIT
        BR      LOOP
FIN:    CLR     @#177546
        MOV     TICKS, R0
        HALT
BAD:    MOV     #-1, R0
        HALT
CLKISR: INC     TICKS
        RTI
TICKS:  .word   0
        .end    START
