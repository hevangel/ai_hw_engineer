; RP10 disk on the DF10 data channel, an RP03 pack on drive 0 (made by
; scripts/mkdisk.py; run with --dp and --memk 64, see scripts/run_all.sh).
; Every operation ends with an interrupt on channel 4; the handler logs
; CONI and DATAI DP, clears the drive's attention and DONE, and sets DONEF.
;
; The ICWA is 100: word 100 jumps to the channel program of the operation
; and the channel stores its final control word in 101.
;   attention at start, seek to cylinder 5, write 192 words (a full sector
;   and a short one, zero-filled) from a program with a jump, read them
;   back with 8 words skipped, a search error (wrong cylinder), a sector
;   error, a drive with no pack, DATAO while busy (ILLEGAL COMMAND), a
;   stop by CONO, a store of the control word by CONO, a missing-core
;   address (NXM), recalibrate, a long seek past cylinder 256, read and
;   write across the end of the cylinder, write header (ILLEGAL WRITE).
        LOC 50
        JSR DPINT
        LOC 1000
START GO
GO:     CONO PI,10000
        MOVSI 1,-400            ; fill 4000-4377: 777000+n,,3n
        HRRZ 2,1
        IMULI 2,3
        HRLI 2,777000(1)
        MOVEM 2,WB1(1)
        AOBJN 1,.-4
        MOVE 14,ILOGP           ; interrupt log
        MOVE 15,LOGP            ; main log
        MOVE 17,PDLP            ; stack
        CONI DP,(15)
        AOBJN 15,.+1
        DATAI DP,(15)
        AOBJN 15,.+1
        CONO PI,2210            ; channel 4 on, PI on
        CONO DP,14              ; PIA 4: the attention from the pack interrupts
        PUSHJ 17,WAITD
; seek to cylinder 5
        DATAO DP,SEEK5
        PUSHJ 17,WAITD
; write 192 words at cylinder 5, surface 1, sector 2
        MOVEI 1,CWW
        MOVEM 1,100
        DATAO DP,WR5
        PUSHJ 17,WAITD
        PUSHJ 17,LOGCW
; read them back, the first 8 words skipped
        MOVEI 1,CWR
        MOVEM 1,100
        DATAO DP,RD5
        PUSHJ 17,WAITD
        PUSHJ 17,LOGCW
; search error: cylinder 6 without a seek
        DATAO DP,RD6
        PUSHJ 17,WAITD
; sector error: sector 12
        DATAO DP,RDS12
        PUSHJ 17,WAITD
; no pack on drive 1
        DATAO DP,RDU1
        PUSHJ 17,WAITD
; DATAO while the channel is busy
        MOVEI 1,CWS
        MOVEM 1,100
        DATAO DP,RD5
        DATAO DP,RD6            ; ILLEGAL COMMAND, ignored
        CONI DP,(15)
        AOBJN 15,.+1
        PUSHJ 17,WAITD
        PUSHJ 17,LOGCW
; stop the channel in the middle of a transfer
        MOVEI 1,CWL
        MOVEM 1,100
        DATAO DP,RD5
        MOVEI 2,400
        SOJG 2,.
        CONO DP,24              ; stop (and PIA 4)
        PUSHJ 17,WAITD
        PUSHJ 17,LOGCW
        CONO DP,44              ; store the control word
        CONI DP,(15)
        AOBJN 15,.+1
        PUSHJ 17,LOGCW
        CONO DP,14
; core that is not there
        MOVEI 1,CWN
        MOVEM 1,100
        DATAO DP,RD5
        PUSHJ 17,WAITD
        PUSHJ 17,LOGCW
; recalibrate, then a long seek
        DATAO DP,RECAL
        PUSHJ 17,WAITD
        DATAO DP,SK300
        PUSHJ 17,WAITD
        DATAI DP,(15)
        AOBJN 15,.+1
        DATAO DP,RECAL
        PUSHJ 17,WAITD
; across the end of cylinder 0: read two sectors from the last one
        MOVEI 1,CWE
        MOVEM 1,100
        DATAO DP,RDEC
        PUSHJ 17,WAITD
        PUSHJ 17,LOGCW
; and write two
        MOVEI 1,CWE2
        MOVEM 1,100
        DATAO DP,WREC
        PUSHJ 17,WAITD
        PUSHJ 17,LOGCW
; read sector 0 of cylinder 0
        MOVEI 1,CW0
        MOVEM 1,100
        DATAO DP,RD0
        PUSHJ 17,WAITD
        PUSHJ 17,LOGCW
; write header: headers are off
        DATAO DP,WH0
        PUSHJ 17,WAITD
        DATAO DP,NOOP
        CONO PI,10000
        MOVEM 14,ILEND
        MOVEM 15,LEND
        HALT .

; Wait for the interrupt handler.
WAITD:  SKIPN DONEF
        JRST .-1
        SETZM DONEF
        POPJ 17,

; Log the control word the channel stored.
LOGCW:  MOVE 1,101
        MOVEM 1,(15)
        AOBJN 15,.+1
        SETZM 101
        POPJ 17,

DPINT:  0
        CONI DP,(14)
        AOBJN 14,.+1
        DATAI DP,(14)
        AOBJN 14,.+1
        DATAO DP,CLR0           ; clear drive 0's attention (and DONE)
        CONO DP,14              ; PIA 4, clear DONE
        SETOM DONEF
        JEN @DPINT

SEEK5:  400120,,0
WR5:    100120,,420100
RD5:    120,,420100
RD6:    140,,420100
RDS12:  120,,540100
RDU1:   10120,,100
CLR0:   500000,,400
RECAL:  700000,,0
SK300:  401300,,200000
RDEC:   11,,510100
WREC:   100011,,510100
RD0:    0,,100
WH0:    300000,,100
NOOP:   600000,,0

; Channel programs.
CWW:    777700,,WB1-1           ; 64 words
        0,,CWW2                 ; jump
CWW2:   777600,,WB2-1           ; 128 words
        0
CWR:    777770,,0               ; skip 8
        777570,,RB1-1           ; 136
        777700,,RB2-1           ; 64: ends inside the second sector
        0
CWS:    777600,,RB3-1           ; one sector
        0
CWL:    777000,,RB4-1           ; 512 words, stopped early
        0
CWN:    777774,,177777          ; 4 words at 200000, past 64K
        0
CWE:    777400,,RB4-1           ; 256 words from the last sector
        0
CWE2:   777400,,WB1-1           ; 256 words to the last sector
        0
CW0:    777600,,RB3-1
        0

DONEF:  0
ILEND:  0
LEND:   0
ILOGP:  -100,,ILOG
LOGP:   -100,,LOG
PDLP:   -20,,PDL-1
PDL:    BLOCK 20

; Buffers (compared with --check): the write buffer WB1-WB2 (4000-4377)
; is filled at the start; ILOG/LOG 3000-3177; read buffers 5000-6777.
        LOC 3000
ILOG:   BLOCK 100
LOG:    BLOCK 100
        LOC 4000
WB1:    BLOCK 100
WB2:    BLOCK 200
        LOC 5000
RB1:    BLOCK 210
RB2:    BLOCK 100
        LOC 5400
RB3:    BLOCK 200
        LOC 6000
RB4:    BLOCK 1000
