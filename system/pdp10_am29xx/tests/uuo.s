; LUUOs (001-037) store at 40 and execute 41; unassigned codes (100-127)
; trap through 60/61; MUUOs (040-077) store at 40 and execute 41 too.
        LOC 40
        0
        JSR LUUOH
        LOC 60
        0
        JSR UNAH
        LOC 1000
START GO
GO:     MOVEI 5,0
        UUO 1 1,123             ; LUUO 1
        UUO 2 2,456(5)
        UUO 17 17,@IND
        UUO 100 0,7             ; unassigned
        UUO 47 0,12             ; MUUO
        MOVEI 1,77
        HALT .
LUUOH:  0
        AOS 5
        MOVE 6,40
        ADDM 6,SUM
        JRST @LUUOH
UNAH:   0
        MOVE 7,60
        AOS 5
        JRST @UNAH
IND:    2000
SUM:    0
