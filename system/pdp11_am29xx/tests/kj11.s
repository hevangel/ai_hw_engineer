; KJ11-A stack limit register on the 11/40 build (oracle.py --kj11, SIMH's
; 11/45 as the oracle): the register's read and write (high byte only, the
; even byte ignored, the odd byte into the high byte), the yellow zone
; below limit + 400 for -(SP) pushes, JSR and a trap push, the trap taken
; after the instruction, no second trap while the yellow trap pushes, and
; RESET clearing the limit; the red zone below limit + 340 for -(SP)
; and JSR (no write, SP = 4, PC and PSW at 0 and 2). Records go to RES through R4; R5 counts yellow traps.
SLR     = 177774

        . = 4
        .word   YEL, 0
        . = 34
        .word   TRP, 0

        . = 1000
START:  MOV     #776, SP
        MOV     #RES, R4
        MOV     @#SLR, (R4)+            ; 000000 after power-up
        MOV     #12345, @#SLR
        MOV     @#SLR, (R4)+            ; 012000: the high byte only
        MOVB    #1, @#SLR               ; even byte: ignored
        MOV     @#SLR, (R4)+            ; 012000
        MOVB    #3, @#SLR+1             ; odd byte: the limit
        MOV     @#SLR, (R4)+            ; 001400
        MOVB    @#SLR+1, (R4)+          ; 003
        MOVB    @#SLR, (R4)+            ; 000
        ; Limit 010000: yellow below 010400.
        MOV     #10000, @#SLR
        MOV     #10410, SP
        MOV     #1, -(SP)               ; 010406
        MOV     #2, -(SP)               ; 010404
        MOV     #3, -(SP)               ; 010402
        MOV     #4, -(SP)               ; 010400: still above the zone
        MOV     R5, (R4)+               ; no trap yet
        MOV     #5, -(SP)               ; 010376: yellow, trap after it
        MOV     R5, (R4)+               ; 1
        MOV     SP, (R4)+               ; 010376
        MOV     #10402, SP
        JSR     PC, SUB                 ; pushes to 010400: no trap
        MOV     R5, (R4)+               ; 1
        MOV     #10400, SP
        JSR     PC, SUB                 ; pushes to 010376: trap
        MOV     R5, (R4)+               ; 2
        MOV     #10404, SP
        TRAP    0                       ; pushes to 010400: no yellow trap
        MOV     R5, (R4)+               ; 2
        MOV     #10402, SP
        TRAP    0                       ; pushes to 010376: yellow trap too
        MOV     R5, (R4)+               ; 3
        MOV     R3, (R4)+               ; 2 TRAPs
        ; Raise the limit under the stack: the next push traps.
        MOV     #10600, SP
        MOV     #10300, @#SLR           ; limit 010000 again (low byte dropped)
        MOVB    #4, @#SLR+1             ; limit 002000: yellow below 002400
        MOV     #6, -(SP)
        MOV     R5, (R4)+               ; 3
        MOVB    #20, @#SLR+1            ; limit 010000: yellow below 010400
        MOV     #10500, SP
        MOV     #7, -(SP)               ; 010476: no trap
        MOV     R5, (R4)+               ; 3
        MOVB    #21, @#SLR+1            ; limit 010400: yellow below 011000
        MOV     #10760, SP              ; (red zone below 010740)
        MOV     #8., -(SP)              ; 010756: trap
        MOV     R5, (R4)+               ; 4
        MOV     @#SLR, (R4)+            ; 010400
        ; Red zone (below limit + 340): the write is not made, SP becomes 4
        ; and the old PC and PSW go to 0 and 2.
        MOVB    #20, @#SLR+1            ; limit 010000: red below 010340
        MOV     #10342, SP
        MOV     #10, -(SP)              ; 010340: yellow only
        MOV     R5, (R4)+               ; 5
        MOV     #10340, SP
        MOV     #11, -(SP)              ; 010336: red
        MOV     R5, (R4)+               ; 6 (handler recorded SP = 0)
        MOV     SP, (R4)+               ; 4 after the RTI
        MOV     @#0, (R4)+              ; the PC after the MOV
        MOV     @#10336, (R4)+          ; 0: not written
        MOV     #10340, SP
        JSR     PC, SUB                 ; push to 010336: red
        MOV     R5, (R4)+               ; 7
        MOV     @#0, (R4)+              ; the PC after the JSR
        RESET
        MOV     @#SLR, (R4)+            ; 000000
        MOV     #10400, SP
        MOV     #9., -(SP)              ; no trap with the limit at 0
        MOV     R5, (R4)+               ; 4
        MOV     #776, SP
        MOV     #RES, R0
        HALT

SUB:    RTS     PC

YEL:    INC     R5
        MOV     SP, (R4)+               ; SP after the trap push
        RTI

TRP:    INC     R3
        RTI

        . = 4000
RES:    .blkw   100
        .end    START
