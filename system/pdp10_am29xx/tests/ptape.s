; Paper tape reader and punch. The program comes in by READ IN from a
; RIM10 block at the front of the tape (scripts/mkptape.py); the rest of the
; tape holds one spare binary word, 12 ASCII frames and four binary words,
; with blank frames among the binary ones (binary mode skips frames without
; the eighth hole).
;  0. READ IN leaves a binary read in progress (SIMH ptr_boot); it takes the
;     spare word, so the first ASCII read starts from a DONE reader.
;  1. ASCII: poll the reader frame by frame and punch each frame.
;  2. Binary by interrupt: BLKI on PI channel 2 fills BUF; when the pointer
;     counts out the second interrupt word ends the transfer.
;  3. Punch the four words in binary mode, six frames each.
;  4. Read past the end of the tape: DONE comes with the TAPE flag clear.
;  5. DATAI while the reader is not DONE leaves 0,,E.
        LOC 17
        123456,,654321          ; read in to fast memory
        LOC 44
        BLKI PTR,PTRP
        JSR EOB
        LOC 1000
START GO
GO:     CONO PI,10000
        CONO PTP,0
        CONO PTR,20             ; read, ASCII, no interrupt
        MOVEI 5,TXT
        MOVEI 6,12.
A1:     CONSO PTR,10
        JRST A1
        DATAI PTR,1
        MOVEM 1,(5)
P1:     CONSZ PTP,20
        JRST P1
        DATAO PTP,1
        ADDI 5,1
        SOJG 6,A1
        ; binary by interrupt
        CONO PTR,62             ; read, binary, channel 2
        CONO PI,2240            ; channel 2 on, PI on
W1:     SKIPN FLAG
        JRST W1
        ; punch BUF in binary
P2W:    CONSZ PTP,20
        JRST P2W
        CONO PTP,40
        MOVSI 7,-4
B1:     MOVE 1,BUF(7)
        MOVEI 6,6
B2:     ROT 1,6
P2:     CONSZ PTP,20
        JRST P2
        DATAO PTP,1
        SOJG 6,B2
        AOBJN 7,B1
P3:     CONSZ PTP,20
        JRST P3
        ; read past the end of the tape
        CONO PI,10000
        CONO PTR,60
E1:     CONSO PTR,10
        JRST E1
        CONI PTR,ST1
        DATAI PTR,EW
        ; DATAI with DONE clear
        DATAI PTR,NOTD
        CONI PTR,ST2
        CONI PTP,ST3
        HALT .
EOB:    0
        CONO PTR,0
        SETOM FLAG
        JEN @EOB
PTRP:   -4,,BUF-1
FLAG:   0
ST1:    0
ST2:    0
ST3:    0
EW:     0
NOTD:   0
BUF:    BLOCK 4
TXT:    BLOCK 12.
