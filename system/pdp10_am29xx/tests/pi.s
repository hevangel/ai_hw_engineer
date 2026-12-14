; Interrupt-driven console output: the CTY on PI channel 1. The handler
; sends the next character from a byte pointer; the main loop waits for
; the NUL. Exercises CONO/DATAO/CONSZ, JSR at 42, JEN dismiss and the PI
; hold/restore sequence.
;
; The program first idles for 2000 loop passes: SIMH's first device event
; after "step" lands up to ~80 counts late while its event queue settles
; (see report/final_report.md), and the RTL matches it from then on.
        LOC 42
        JSR TTYINT
        LOC 1000
START GO
GO:     MOVEI 7,2000.
        SOJG 7,.
        CONO PI,10000           ; clear the PI system
        CONO TTY,0
        MOVE 1,MSGP
        MOVEM 1,CPTR
        CONO PI,2300            ; channel 1 on, PI on
        CONO TTY,1              ; CTY on channel 1
        ILDB 2,CPTR
        DATAO TTY,2             ; first character
WAIT:   SKIPN DONE
        JRST WAIT
        CONSZ TTY,20            ; output busy?
        JRST .-1
        CONO PI,10000
        HALT .
TTYINT: 0
        MOVEM 2,SAV2
        ILDB 2,CPTR
        JUMPE 2,FIN
        DATAO TTY,2
        JRST RET
FIN:    CONO TTY,200            ; clear output done
        SETOM DONE
RET:    MOVE 2,SAV2
        JEN @TTYINT
SAV2:   0
DONE:   0
CPTR:    0
MSGP:   POINT 7,MSG
MSG:    442224,,106424
        0,,0            ; "HI!" CR LF NUL
