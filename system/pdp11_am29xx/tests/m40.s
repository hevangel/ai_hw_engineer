; The 11/40 instructions and rules of the build with the KT11-D (oracle.py
; --kt11, against SIMH's 11/40 without EIS), management off. Results are
; recorded at RES through R4; R5 counts reserved-instruction traps.
; Covered: SOB (loops, the longest offset, a count reaching zero), SXT
; (both signs, register and memory, codes), XOR (register and every memory
; mode, XOR R,(R)+ and XOR R,-(R)), MARK in DEC's calling sequence, RTT
; against RTI with T set, SWAB clearing V, JMP/JSR through (R)+, the PSW's
; high byte at 177777, an explicit PSW write keeping T clear, and the
; instructions that stay reserved (EIS, FIS, MTPS, MFPS, SPL, MFPT, CSM).
PSW     = 177776
PSWH    = 177777

        . = 10
        .word   RSVH, 0
        . = 14
        .word   TRCH, 0

        . = 1000
START:  MOV     #776, SP
        MOV     #RES, R4
        CLR     R5
; --- SOB
        MOV     #5, R0
        CLR     R1
L1:     ADD     #3, R1
        SOB     R0, L1
        MOV     R1, (R4)+               ; 17
        MOV     R0, (R4)+               ; 0
        MOV     #2, R2
L2:     BR      L2B                     ; the longest offset, 77
        .blkw   75
L2B:    SOB     R2, L2
        MOV     R2, (R4)+
        MOV     #3, R3
        SEC
        SEV
L3:     SOB     R3, L3                  ; codes untouched
        MOV     @#PSW, (R4)+
        MOV     R3, (R4)+
; --- SXT
        SEN
        SEC
        SXT     R0
        MOV     @#PSW, (R4)+
        MOV     R0, (R4)+
        CLN
        SEV
        MOV     #VAR, R1
        SXT     (R1)
        MOV     @#PSW, (R4)+
        MOV     VAR, (R4)+
        SEN
        SXT     @#VAR
        MOV     VAR, (R4)+
; --- XOR
        MOV     #125252, R0
        MOV     #177400, R1
        SEC
        XOR     R0, R1
        MOV     @#PSW, (R4)+
        MOV     R1, (R4)+
        MOV     #TAB, R2
        XOR     R0, (R2)
        XOR     R0, (R2)+
        XOR     R0, @(R2)+
        XOR     R0, -(R2)
        XOR     R0, 2(R2)
        XOR     R0, @4(R2)
        XOR     R0, VAR
        XOR     R0, @#VAR2
        MOV     R2, (R4)+
        MOV     #TAB, R2
        XOR     R2, (R2)+               ; destination first: TAB+2
        MOV     #TAB+6, R3
        XOR     R3, -(R3)               ; TAB+4
        MOV     TAB, (R4)+
        MOV     TAB+2, (R4)+
        MOV     TAB+4, (R4)+
        MOV     TAB+6, (R4)+
        MOV     VAR, (R4)+
        MOV     VAR2, (R4)+
        MOV     #100000, R0
        XOR     R0, R0
        MOV     @#PSW, (R4)+
; --- MARK (DEC's sequence: the callee returns with RTS R5)
        MOV     #12345, R5
        MOV     R5, -(SP)
        MOV     #111, -(SP)
        MOV     #222, -(SP)
        MOV     #006402, -(SP)          ; MARK 2
        MOV     SP, R5
        JSR     PC, SUB
        MOV     R5, (R4)+               ; 12345
        MOV     SP, (R4)+               ; 776
        MOV     R0, (R4)+
        CLR     R5
; --- RTI and RTT with T set: the trace trap comes before or after the
; first instruction
        MOV     #20, -(SP)
        MOV     #T1, -(SP)
        RTI
T1:     INC     R1
        MOV     #20, -(SP)
        MOV     #T2, -(SP)
        RTT
T2:     INC     R1
        NOP
; --- SWAB, JMP/JSR (R)+, the PSW high byte, explicit T
        SEV
        SWAB    R1
        MOV     @#PSW, (R4)+
        MOV     #J1, R1
        JMP     (R1)+
        HALT
J1:     MOV     R1, (R4)+               ; J1+2
        MOV     #J2, R1
        JSR     PC, (R1)+
        BR      J3
J2:     MOV     R1, (R4)+
        RTS     PC
J3:     MOVB    #60, @#PSWH             ; previous mode user
        MOV     @#PSW, (R4)+
        MOVB    @#PSWH, R0
        MOV     R0, (R4)+
        CLRB    @#PSWH
        MOV     #27, @#PSW              ; T stays clear
        MOV     @#PSW, (R4)+
        CLR     @#PSW
; --- still reserved
        .word   070001                  ; MUL
        .word   071001                  ; DIV
        .word   072001                  ; ASH
        .word   073001                  ; ASHC
        .word   075001                  ; FIS FADD
        .word   106400                  ; MTPS
        .word   106700                  ; MFPS
        .word   000230                  ; SPL 0
        .word   000007                  ; MFPT
        .word   007000                  ; CSM
        .word   170000                  ; FPP
        MOV     R5, (R4)+               ; 11
        MOV     #RES, R0
        HALT

SUB:    MOV     2(R5), R0               ; second argument: 111
        ADD     4(R5), R0               ; + 222
        RTS     R5

; Reserved instruction: count, return past it.
RSVH:   INC     R5
        RTI
; Trace: record the PC it interrupted, clear T, return.
TRCH:   MOV     (SP), (R4)+
        MOV     R1, (R4)+
        BIC     #20, 2(SP)
        RTI

        . = 4000
VAR:    .word   0
VAR2:   .word   7
TAB:    .word   1, TAB+4, 3, VAR2
        . = 5000
RES:    .blkw   100
        .end    START
