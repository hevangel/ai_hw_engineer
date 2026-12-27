; TC11 DECtape against SIMH. A command table drives the control; after
; each step the program stores the polling count (three instructions a
; pass, so it measures the tape's timing) and TCST, TCCM, TCDT, TCWC, TCBA
; at RES, six words a step. Unit 0 holds a patterned tape, unit 1 a blank
; one (scripts/run_tc11.sh makes both). The steps cover: search forward and
; reverse, read and write forward and reverse (full block, short with the
; zero fill, across two blocks), read all with header words and the
; checksum, write all with the extended-data bits, the select, illegal
; operation, nonexistent memory and block-missed errors, the reverse end
; zone, an interrupt-driven read, a byte write to TCCM, stop selected and
; stop all, switching units while the old unit is at speed (it is sent
; off the reel), and RESET while a unit moves.
TCST    = 177340
TCCM    = 177342
TCWC    = 177344
TCBA    = 177346
TCDT    = 177350
        . = 214
        .word   TCINT, 340
        . = 1000
START:  MOV     #776, SP
        MOV     #RES, R4
        MOV     #STEPS, R1
        MOV     #PAT, R0                ; write pattern: 1000 words
        MOV     #1000., R2
        MOV     #123456, R3
FILL:   MOV     R3, (R0)+
        ADD     #7351, R3
        DEC     R2
        BNE     FILL
NEXT:   MOV     (R1)+, R0               ; opcode
        ASL     R0
        JMP     @DISP(R0)
DISP:   .word   OEND, OCMD, OSEEK, ORALL, OWALL, OIRQ, ORST, OBYTE, ODLY, OWRST

; CMD wc, ba, command: load the registers, write TCCM, wait for DONE or
; ERR.
OCMD:   MOV     (R1)+, @#TCWC
        MOV     (R1)+, @#TCBA
        MOV     (R1)+, @#TCCM
        JSR     PC, WAIT
        JSR     PC, REC
        BR      NEXT

; SEEK block, command, 0: search until TCDT = block (or an error).
OSEEK:  CLR     R3
SEEK1:  INC     R3
        MOV     2(R1), @#TCCM
        JSR     PC, WAIT
        TST     @#TCCM
        BMI     SEEK2
        CMP     @#TCDT, (R1)
        BNE     SEEK1
SEEK2:  MOV     R3, R5                  ; searches made
        ADD     #6, R1
        JSR     PC, REC
        BR      NEXT

; RALL count, buffer, command: read all, storing TCDT and TCST per word;
; then stop the selected unit.
ORALL:  MOV     (R1)+, R3
        MOV     (R1)+, R2
        MOV     (R1)+, @#TCCM
RALL1:  JSR     PC, WAIT
        TST     @#TCCM
        BMI     RALL2
        MOV     @#TCDT, (R2)+
        MOV     @#TCST, (R2)+
        DEC     R3
        BNE     RALL1
RALL2:  JSR     PC, REC
        BIC     #17, @#TCCM
        BIS     #11, @#TCCM             ; stop selected
        JSR     PC, WAIT
        JSR     PC, REC
        JMP     NEXT

; WALL count, buffer, command: write all from the buffer; then stop.
OWALL:  MOV     (R1)+, R3
        MOV     (R1)+, R2
        MOV     (R2)+, @#TCDT
        MOV     (R1)+, @#TCCM
WALL1:  JSR     PC, WAIT
        TST     @#TCCM
        BMI     WALL2
        MOV     (R2)+, @#TCDT
        DEC     R3
        BNE     WALL1
WALL2:  JSR     PC, REC
        BIC     #17, @#TCCM
        BIS     #11, @#TCCM
        JSR     PC, WAIT
        JSR     PC, REC
        JMP     NEXT

; IRQ wc, ba, command (with IE): wait for the interrupt.
OIRQ:   CLR     FLAG
        MOV     (R1)+, @#TCWC
        MOV     (R1)+, @#TCBA
        CLR     R5
        MOV     (R1)+, @#TCCM
IRQ1:   INC     R5
        TST     FLAG
        BEQ     IRQ1
        JSR     PC, REC
        MOV     ICSR, (R4)+
        MOV     #1, @#TCCM              ; stop all, IE off (a TCCM write
        JSR     PC, WAIT                ; with READ left in would restart it)
        JSR     PC, REC
        JMP     NEXT
TCINT:  MOV     @#TCCM, ICSR
        INC     FLAG
        RTI

; RST delay, 0, 0: RESET, record, wait, record (the unit decelerates).
ORST:   RESET
        CLR     R5
        JSR     PC, REC
        MOV     (R1)+, R5
RST1:   DEC     R5
        BNE     RST1
        CMP     (R1)+, (R1)+
        JSR     PC, REC
        JMP     NEXT

; BYTE value, 0, 0: MOVB value to TCCM's low byte, wait.
OBYTE:  MOVB    (R1), @#TCCM        ; (R1)+ would step R1 by one byte
        ADD     #6, R1
        JSR     PC, WAIT
        JSR     PC, REC
        JMP     NEXT

; DLY count, 0, 0: idle for count passes, then record (no wait).
ODLY:   MOV     (R1)+, R5
DLY1:   DEC     R5
        BNE     DLY1
        CMP     (R1)+, (R1)+
        JSR     PC, REC
        JMP     NEXT

; WRST value, 0, 0: write TCST (the extended-data bits).
OWRST:  MOV     (R1)+, @#TCST
        CMP     (R1)+, (R1)+
        JMP     NEXT

OEND:   MOV     #1, @#TCCM              ; stop all
        JSR     PC, WAIT
        JSR     PC, REC
        HALT

WAIT:   CLR     R5
WAIT1:  INC     R5
        BIT     #100200, @#TCCM
        BEQ     WAIT1
        RTS     PC

REC:    MOV     R5, (R4)+
        MOV     @#TCST, (R4)+
        MOV     @#TCCM, (R4)+
        MOV     @#TCDT, (R4)+
        MOV     @#TCWC, (R4)+
        MOV     @#TCBA, (R4)+
        RTS     PC

FLAG:   .word   0
ICSR:   .word   0
NWC     = 0-256.
STEPS:  .word   1, 0, 0, 3                      ; search forward, unit 0
        .word   2, 3., 3, 0                     ; on to block 3
        .word   1, NWC, BUF1, 5                 ; read a block
        .word   1, 0-10., BUF2, 5               ; read 10 words (rest skipped)
        .word   1, 0-300., BUF3, 5              ; read across two blocks
        .word   1, NWC, PAT, 15                 ; write a block
        .word   1, 0-5, PAT+20, 15              ; write 5 words, zero fill
        .word   2, 6., 4003, 0                  ; reverse search to block 6
        .word   1, NWC, BUF4, 4005              ; read a block in reverse
        .word   1, 0-20., PAT+100, 4015         ; write in reverse, zero fill
        .word   2, 10., 3, 0                    ; forward to block 10
        .word   3, 270., RBUF, 7                ; read all: headers and data
        .word   2, 12., 3, 0
        .word   9., 2, 0, 0                     ; extended data bits = 2
        .word   4, 100., PAT+200, 17            ; write all
        .word   9., 0, 0, 0
        .word   2, 11., 4003, 0                 ; back over the write-all block
        .word   3, 300., RBUF2, 4007            ; read all in reverse
        .word   1, 0, 0, 1                      ; stop all
        .word   1, 0, 0, 1403                   ; unit 3: select error
        .word   1, 0, 0, 13                     ; write mark: illegal
        .word   2, 14., 3, 0
        .word   1, 0-4, 160000, 5               ; nonexistent memory
        .word   2, 16., 3, 0
        .word   8., 200., 0, 0                  ; into the data zone
        .word   1, NWC, BUF1, 5                 ; block missed
        .word   2, 20., 3, 0
        .word   5, NWC, BUF5, 105               ; read with interrupt
        .word   7, 3, 0, 0                      ; MOVB search
        .word   1, 0, 0, 403                    ; unit 1 (unit 0 off reel)
        .word   2, 2, 403, 0
        .word   1, NWC, PAT+400, 415            ; write unit 1 block 2
        .word   1, NWC, PAT+1000, 415           ; and block 3
        .word   2, 1, 4403, 0                   ; reverse to block 1
        .word   2, 2, 403, 0                    ; forward to block 2
        .word   1, 0-512., BUF6, 405            ; read both back
        .word   6, 3000., 0, 0                  ; RESET at speed
        .word   1, 0, 0, 4403                   ; reverse search from decel
        .word   2, 0, 4403, 0                   ; down to block 0
        .word   1, 0, 0, 4403                   ; into the reverse end zone
        .word   1, 0, 0, 411                    ; stop selected
        .word   0

        . = 10000
PAT:    .blkw   1000.
BUF1:   .blkw   256.
BUF2:   .blkw   12.
BUF3:   .blkw   300.
BUF4:   .blkw   256.
BUF5:   .blkw   256.
BUF6:   .blkw   512.
RBUF:   .blkw   540.
RBUF2:  .blkw   600.
RES:    .blkw   300.
        .end    START
