; Completion timing of a 100-count wait against SIMH: SIMH ends the wait
; after the 100th instruction following the write, so a poll in that
; instruction still sees DONE clear. Teleprinter polls with a three- and a
; four-instruction loop (the two land on different sides of the edge).
; Poll counts go to 4000 (expected 042, 042, 042, 032).
        . = 1000
START:  MOV     #776, SP
        MOV     #4000, R4
        MOV     #15, R0
        CALL1 = .
        MOVB    R0, @#177566
        CLR     R2
1$:     INC     R2
        TSTB    @#177564
        BPL     1$
        MOV     R2, (R4)+
        MOVB    #101, @#177566
        CLR     R2
2$:     INC     R2
        TSTB    @#177564
        BPL     2$
        MOV     R2, (R4)+
        MOVB    R0, @#177566
        CLR     R2
3$:     INC     R2
        TSTB    @#177564
        BPL     3$
        MOV     R2, (R4)+
        NOP
        NOP
        MOVB    R0, @#177566
        CLR     R2
4$:     INC     R2
        NOP
        TSTB    @#177564
        BPL     4$
        MOV     R2, (R4)+
        HALT
        .end START
