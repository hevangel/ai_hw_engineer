; Flags: overflow and carries from ADD/SUB/AOS/MOVN, JFCL tests and clears,
; JSP/JSR save them, JRSTF restores them from a PC word. Also BLT, XCT,
; AOBJN loops, JSA/JRA and the PUSH overflow flag.
        LOC 1000
START GO
GO:     MOVE 1,MAXP
        ADDI 1,1                ; overflow, carry 1
        JSP 2,.+1               ; flags into AC2 left
        JFCL 10,.+2             ; overflow set: jump
        HALT .
        JFCL 17,.+1             ; clear all
        MOVN 3,MAXN             ; overflow
        JOV .+2
        HALT .
        MOVE 4,ONES
        ADDI 4,1                ; carry 0 and 1
        JCRY0 .+2
        HALT .
        JCRY1 .+2
        JRST .+1
        JSR SAVE
        MOVE 5,SAVE             ; PC word with flags
        HLLZ 6,FLGW
        HRRI 6,NEXT
        JRSTF @6                ; restore flags from the word
NEXT:   JSP 7,.+1
        JFCL 17,.+1
        MOVE 10,BLTW
        BLT 10,DST+7
        MOVSI 11,-5
LOOP:   ADDM 11,ACC
        AOBJN 11,LOOP
        XCT XINS
        XCT XJMP
        HALT .
XTGT:   JSA 12,SUBA
        MOVE 13,SAVE
        MOVE 14,PDL
        PUSH 14,1
        PUSH 14,2               ; overflows: pushdown overflow flag
        JFCL 17,.+1
        HALT .
SAVE:   0
        JRST @SAVE
SUBA:   0
        AOS 12
        JRA 12,(12)
MAXP:   377777,,777777
MAXN:   400000,,0
ONES:   777777,,777777
FLGW:   400000,,0               ; overflow
BLTW:   SRC,,DST
SRC:    1
        2
        3
        4
        5
        6
        7
        10
DST:    BLOCK 10
ACC:    0
XINS:   MOVEI 15,321
XJMP:   JRST XTGT
PDL:    777777,,PDLB-1
PDLB:   0
        0
