; LP10 line printer (device 124). The printer mechanism (132 columns,
; 66-line form, carriage-control codes) is the host's, as in SIMH, and the
; oracle compares the printed file byte for byte.
;  1. CONO LPT,2000 clears the printer; wait for DONE.
;  2. Polled output of an ASCIZ text: tabs, CR/LF, form feed, the DEL
;     escape, a line longer than 132 columns, the vertical skip codes
;     013, 020-023, and characters the printer ignores.
;  3. A DATAO while BUSY is dropped.
;  4. A clear in the middle of a line.
;  5. Interrupt-driven output on PI channel 3: CONO LPT,103 sets DONE with
;     PIA 3, so the first interrupt comes at once; the handler sends a
;     word per interrupt and turns the printer's PIA off when done.
;  6. CONI and DATAI (always 0).
        LOC 46
        JSR LPINT
        LOC 1000
START GO
GO:     CONO PI,10000
        CONO LPT,2000           ; clear
        PUSHJ 17,WAITD
        MOVE 2,MSGP
L1:     DATAO LPT,(2)
        PUSHJ 17,WAITD
        AOBJN 2,L1
        ; DATAO while busy: the second word is dropped
        DATAO LPT,BW1
        DATAO LPT,BW2
        PUSHJ 17,WAITD
        ; clear part way through a line
        DATAO LPT,BW1
        PUSHJ 17,WAITD
        CONO LPT,2000
        CONI LPT,ST0
        PUSHJ 17,WAITD
        ; by interrupt on channel 3
        MOVE 1,MSG2P
        MOVEM 1,IPTR
        CONO PI,2220            ; channel 3 on, PI on
        CONO LPT,103            ; DONE, PIA 3: interrupt now
W1:     SKIPN FLAG
        JRST W1
        CONO PI,10000
        CONI LPT,ST1
        DATAI LPT,DI1
        HALT .
WAITD:  CONSO LPT,100
        JRST WAITD
        POPJ 17,
LPINT:  0
        MOVEM 1,SAV1
        SKIPL 1,IPTR
        JRST LPEND
        DATAO LPT,(1)
        AOBJN 1,.+1
        MOVEM 1,IPTR
        JRST LPX
LPEND:  CONO LPT,0
        SETOM FLAG
LPX:    MOVE 1,SAV1
        JEN @LPINT
SAV1:   0
MSGP:   -NMSG,,MSG
MSG2P:  -NMSG2,,MSG2
IPTR:   0
FLAG:   0
ST0:    0
ST1:    0
DI1:    0
BW1:    ASCII "ABCDE"
BW2:    ASCII "FGHIJ"
MSG:    ASCIZ "LP10 test\r\n\tone tab\tand\ttwo\r\nA\177\011B\177CD\001\002\033E\r\n"
        ASCIZ "012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890\r\n"
        ASCIZ "trailing spaces      \r\noverprint\rOVER\r\n\fnew page\r\n"
        ASCIZ "vt\013half\020even\021triple\022one\023done\r\n"
NMSG=.-MSG
MSG2:   ASCIZ "Printed by interrupt on channel 3.\r\n\f"
NMSG2=.-MSG2
