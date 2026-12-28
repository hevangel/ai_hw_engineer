; Console address switches: run with the address switches at 2000 (TGT)
; and one setting of the address condition switches each time (see
; scripts/run_all.sh): data fetch, write or instruction fetch with ADDRESS
; BREAK, or every kind with ADDRESS STOP.
;
; Each case clears the address-break flag (CONO APR 40000), makes one kind
; of reference to TGT, then CHK logs APR CONI bit 14 (40000) in LOG. A
; read-modify-write instruction's read counts as a write (SIMH Mem_read
; with its modify argument). The last case takes the flag as an APR
; interrupt on channel 5. With ADDRESS STOP every referencing instruction
; stops the machine after it ends (the byte pass one of ILDB before its
; second pass); the run continues each stop.
        LOC 52
        JSR APRINT
        LOC 1000
START GO
GO:     CONO PI,10000
        MOVE 15,LOGP            ; AOBJN pointer into LOG
        MOVEI 4,STK-1           ; push-down pointer
        MOVEI 1,123
; 1-4: plain reads and writes
        CONO APR,40000
        MOVE 1,TGT              ; data fetch
        JSP 17,CHK
        MOVEM 1,TGT             ; write
        JSP 17,CHK
        ADD 1,TGT               ; data fetch
        JSP 17,CHK
        ADDM 1,TGT              ; modify: write only
        JSP 17,CHK
; 5-10: skip, exchange, half words, test
        AOS TGT                 ; modify
        JSP 17,CHK
        SKIPE TGT               ; data fetch
        JFCL
        JSP 17,CHK
        EXCH 1,TGT              ; data fetch and write
        JSP 17,CHK
        HRRM 1,TGT              ; modify
        JSP 17,CHK
        HLL 1,TGT               ; data fetch
        JSP 17,CHK
        TDNE 1,TGT              ; data fetch
        JFCL
        JSP 17,CHK
; 11-12: TGT as an indirect word; TGT through an index register
        MOVEI 1,DATW
        MOVEM 1,TGT
        CONO APR,40000
        MOVE 1,@TGT             ; data fetch of the indirect word
        JSP 17,CHK
        MOVEI 2,TGT
        MOVE 1,(2)              ; data fetch
        JSP 17,CHK
; 13-14: instruction fetch at TGT
        MOVE 1,IMOVI
        MOVEM 1,TGT
        CONO APR,40000
        XCT TGT                 ; instruction fetch
        JSP 17,CHK
        MOVE 1,IJRST
        MOVEM 1,TGT
        CONO APR,40000
        JRST TGT                ; instruction fetch (TGT jumps back)
BACK:   JSP 17,CHK
; 15-19: byte pointers at TGT and bytes in TGT
        MOVE 1,BPW
        MOVEM 1,TGT
        CONO APR,40000
        ILDB 1,TGT              ; modify read of the pointer, then write
        JSP 17,CHK
        LDB 1,TGT               ; data fetch of the pointer
        JSP 17,CHK
        IBP TGT                 ; data fetch and write
        JSP 17,CHK
        MOVEI 1,17
        DPB 1,BPT               ; modify read of TGT, then write
        JSP 17,CHK
        LDB 1,BPT               ; data fetch
        JSP 17,CHK
; 20-25: stack, block transfer, self modes, floating point, CONI
        PUSH 4,TGT              ; data fetch
        JSP 17,CHK
        POP 4,TGT               ; write
        JSP 17,CHK
        MOVE 3,BLTS
        BLT 3,DATW+3            ; data fetch (TGT is the first source word)
        JSP 17,CHK
        MOVES 1,TGT             ; modify
        JSP 17,CHK
        FADM 1,TGT              ; modify
        JSP 17,CHK
        CONI PI,TGT             ; write
        JSP 17,CHK
; 26: the break as an APR interrupt on channel 5
        MOVE 1,IEXCH
        MOVEM 1,TGT
        CONO APR,40005          ; clear the flag, APR on channel 5
        CONO PI,2204            ; channel 5 on, PI on
        XCT TGT                 ; instruction fetch, then EXCH: read and write
        MOVEI 1,1
        MOVEI 1,2
        CONO PI,10000
        CONO APR,40000
        MOVEM 15,LEND
        HALT .

; CONSZ, not CONI: CONI APR would also show SIMH's line clock flag, which
; runs on SIMH's own timer.
CHK:    MOVEI 16,0
        CONSZ APR,40000
        MOVEI 16,1
        MOVEM 16,(15)
        AOBJN 15,.+1
        CONO APR,40000
        JRST (17)

APRINT: 0
        MOVEI 16,0
        CONSZ APR,40000
        MOVEI 16,1
        MOVEM 16,ISTAT
        AOS NINT
        CONO APR,40000          ; clear the flag (and the channel)
        JEN @APRINT

LOGP:   -40,,LOG
IMOVI:  MOVEI 3,7
IJRST:  JRST BACK
IEXCH:  EXCH 1,TGT
BPW:    POINT 6,DATW,5
BPT:    POINT 6,TGT,11
BLTS:   TGT,,DATW
ISTAT:  0
NINT:   0
LEND:   0
DATW:   112233,,445566
        0
        0
        0
STK:    0
        0
        0
        0

        LOC 2000
TGT:    0
        0

        LOC 3000
LOG:    0
