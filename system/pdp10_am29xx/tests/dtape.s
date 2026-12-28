; TD10 DECtape (DTC 320, DTS 324), unit 0, on a tape from
; scripts/mkdtape.py (word w of block b holds 400000+b,,w). Data requests
; on PI channel 2, job done on channel 3.
;  1. Search forward: the data handler takes each block number; when the
;     search reports job done after block 1, the flag handler switches the
;     function to READ. The transport takes the function at the next mark,
;     the block number at the end of block 1, so the read reports job done
;     there at once with no data (SIMH dt_svc); the read proper starts at
;     block 2.
;  2. Read block 2 by BLKI into RBUF.
;  3. Write block 3 by BLKO from WBUF (job done at its end), then stop.
;  4. Start in reverse with READ: the tape stopped part way into block 5,
;     so the words from there back to the start of the block come in
;     backwards, then job done at the block number.
;  5. Select unit 1, which has no tape: ILLEGAL and SELECT ERROR.
; The waits are an instruction with a 100-level indirect chain, about 200
; counts each, so the trace stays short while the tape moves (SIMH takes 15,000
; counts per word). The oracle compares the tape images too.
        LOC 44
        JSR DATINT
        0
        JSR FLGINT
        LOC 1000
START GO
GO:     CONO PI,10000
        ; build the indirect chain CHAIN -> CHAIN+1 -> ... -> FLAG
        MOVEI 1,CHAIN
        MOVSI 2,-77
CH1:    MOVEI 3,1(1)
        HRLI 3,20
        MOVEM 3,(1)
        ADDI 1,1
        AOBJN 2,CH1
        MOVEI 3,FLAG
        MOVEM 3,(1)
        ; write buffer: 777000+n,,n
        MOVSI 2,-200
WB1:    HRRZ 3,2
        HRLI 3,777000(2)
        MOVEM 3,WBUF(2)
        AOBJN 2,WB1
        SETZM STATE
        CONO PI,2260            ; channels 2 and 3 on, PI on
        CONO DTC,220223         ; select unit 0, forward, search, data 2, flag 3
        CONO DTS,100000         ; job done enable (CONO DTC clears status B)
        CONI DTC,SA0
        CONI DTS,SB0
W1:     SKIPN @CHAIN            ; wait for the write to end
        JRST W1
        SETZM FLAG
        MOVEI 5,2000.           ; let the stop finish (150,000 counts)
W2:     SKIP @CHAIN
        SOJG 5,W2
        CONI DTS,SB1
        ; reverse read
        MOVE 1,IRVP
        MOVEM 1,44
        MOVEI 1,5
        MOVEM 1,STATE
        CONO DTC,100323         ; reverse, read, data 2, flag 3
        CONO DTS,100000
W3:     SKIPN @CHAIN
        JRST W3
        MOVEI 5,2000.
W4:     SKIP @CHAIN
        SOJG 5,W4
        CONI DTC,SA1
        CONI DTS,SB2
        ; unit 1 has no tape
        CONO PI,10000
        CONO DTC,021023
        CONI DTC,SA2
        CONI DTS,SB3
        CONO DTC,010000         ; deselect
        CONI DTC,SA3
        DATAI DTS,DSI           ; no data on DTS: leaves 0,,E
        HALT .

; Data request (channel 2) while searching: the block number.
DATINT: 0
        DATAI DTC,BN
        AOS NBN
        JEN @DATINT

; Job done (channel 3).
FLGINT: 0
        MOVEM 1,SAV1
        CONI DTS,1
        MOVEM 1,@LOGP
        AOS LOGP
        MOVE 1,STATE
        JRST @DISP(1)
DISP:   FS0
        FNEXT
        FS2
        FS3
        FREEN
        FS5
FS0:    MOVE 1,BN               ; searching: after block 1, read
        CAIE 1,1
        JRST FREEN
        MOVE 1,IRDP
        MOVEM 1,44
        MOVE 1,IRDE
        MOVEM 1,45
        CONO DTC,000323         ; read, data 2, flag 3
        JRST FNEXT
FS2:    MOVE 1,IWRP             ; block 2 read: write the next
        MOVEM 1,44
        MOVE 1,IWRE
        MOVEM 1,45
        CONO DTC,000723         ; write data
        JRST FNEXT
FS3:    CONO DTC,400023         ; block 3 written: stop
        SETOM FLAG
        JRST FNEXT
FS5:    CONO DTC,400023         ; reverse read done: stop
        SETOM FLAG
FNEXT:  AOS STATE
FREEN:  CONO DTS,100000
        MOVE 1,SAV1
        JEN @FLGINT

; BLKI/BLKO pointer counted out: the block is transferred.
RDEND:  0
        AOS NRD
        JEN @RDEND
WREND:  0
        AOS NWR
        JEN @WREND

SAV1:   0
STATE:  0
FLAG:   0
BN:     0
NBN:    0
NRD:    0
NWR:    0
SA0:    0
SA1:    0
SA2:    0
SA3:    0
SB0:    0
SB1:    0
SB2:    0
SB3:    0
DSI:    0
IRVP:   BLKI DTC,RVP
IRDP:   BLKI DTC,RDP
IRDE:   JSR RDEND
IWRP:   BLKO DTC,WRP
IWRE:   JSR WREND
LOGP:   LOG
RDP:    -200,,RBUF-1
WRP:    -200,,WBUF-1
RVP:    -300,,RVBUF-1
LOG:    BLOCK 20
CHAIN:  BLOCK 100
RBUF:   BLOCK 200
WBUF:   BLOCK 200
RVBUF:  BLOCK 300
