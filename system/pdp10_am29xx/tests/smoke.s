; Smoke test: move, add, loop, subroutine, stack, byte, halt.
        LOC 1000
START GO
GO:     MOVE 1,A
        ADD 1,B
        MOVEM 1,C
        MOVSI 2,123
        HRRI 2,456
        MOVEI 3,10.
LOOP:   ADDI 4,(3)
        SOJG 3,LOOP
        MOVE 17,PDP
        PUSHJ 17,SUB
        PUSH 17,1
        POP 17,5
        MOVE 6,BP
        LDB 7,BP
        ILDB 10,BP
        DPB 1,BP
        IMULI 4,3
        IDIVI 4,7
        HALT .
SUB:    AOS CNT
        POPJ 17,
A:      123
B:      654321
C:      0
CNT:    0
WORD:   123456,,765432
BP:     POINT 6,WORD,11
PDP:    -10,,STK-1
STK:    BLOCK 10
