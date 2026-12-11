; Traps on the 11/20 (compared with SIMH): odd address, reserved and
; JMP-register (vector 4), illegal (10), BPT/trace (14), IOT (20), EMT (30),
; TRAP (34), yellow-zone stack (4), trace through RTI, odd PC fetch.
        . = 4
        .word   T4, 340
        .word   T10, 341
        .word   T14, 342
        .word   T20, 343
        . = 30
        .word   T30, 344
        .word   T34, 345
        . = 1000
START:  MOV     #1000, SP
        CLR     R5                      ; R5 counts traps
        MOV     #3001, R0
        MOV     #N1, RES
        TST     (R0)                    ; odd address
N1:     MOV     #N2, RES
        JMP     R1                      ; reserved on the 11/20
N2:     MOV     #N3, RES
        JSR     PC, R2
N3:     .word   6                       ; RTT: reserved on the 11/20
        .word   106700                  ; MFPS: reserved
        .word   75040                   ; FADD: reserved
        BPT
        IOT
        EMT     123
        TRAP    321
        MOV     #N4, RES
        MOV     #3001, PC               ; jump to an odd address: fetch traps
N4:     MOV     #24, @#177776           ; T bit with an explicit PSW write
        INC     R3
        DEC     R3
        CLR     @#177776
        MOV     #20, -(SP)              ; trace through RTI
        MOV     #N5, -(SP)
        RTI
N5:     INC     R4
        CLR     @#177776
        MOV     SP, R1                  ; yellow zone: SP below 400
        MOV     #N6, RES
        MOV     #402, SP
        MOV     R0, -(SP)               ; stack at 400: no trap yet
        MOV     R0, -(SP)               ; 376: yellow-zone trap after the push
N6:     MOV     R1, SP
        MOV     #N7, RES
        MOV     #370, SP
        JSR     PC, SUB                 ; JSR push below 400
N7:     MOV     R1, SP
        RESET
        MOV     R5, R0
        HALT
SUB:    RTS     PC
; Handlers: count, remember the PSW, and for vector 4 resume at RES.
T4:     INC     R5
        MOV     @#177776, R2
        MOV     RES, (SP)
        MOV     #1000, SP
        SUB     #4, SP
        MOV     RES, (SP)
        CLR     2(SP)
        RTI
T10:    INC     R5
        RTI
T14:    INC     R5
        INC     TRC
        RTI
T20:    INC     R5
        RTI
T30:    INC     R5
        RTI
T34:    INC     R5
        RTI
RES:    .word   0
TRC:    .word   0
        .end    START
