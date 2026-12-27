; KE11-A extended arithmetic element against SIMH: every operation over
; corner-case operands. Each table entry is: register offset of the
; operation (0 DIV, 6 MUL, 12 NOR, 14 LSH, 16 ASH), AC, MQ, operand. The
; result AC, MQ and SR/SC are stored at RES, three words per entry. A
; second pass repeats the DIV, MUL, LSH and ASH entries as byte writes.
KE      = 177300
        . = 1000
START:  MOV     #776, SP
        MOV     #TAB, R1
        MOV     #RES, R2
LOOP:   CMP     R1, #TABEND
        BHIS    PASS2
        MOV     (R1)+, R3               ; operation register offset
        MOV     2(R1), @#KE+4           ; MQ (sets AC to its sign)
        MOV     (R1), @#KE+2            ; AC
        ADD     #KE, R3
        MOV     4(R1), (R3)             ; start the operation
        ADD     #6, R1
        MOV     @#KE+2, (R2)+
        MOV     @#KE+4, (R2)+
        MOV     @#KE+10, (R2)+
        BR      LOOP
PASS2:  MOV     #TAB, R1
LOOP2:  CMP     R1, #TABEND
        BHIS    DONE
        MOV     (R1)+, R3
        CMP     R3, #12                 ; NOR takes no operand
        BEQ     SKIP
        MOV     2(R1), @#KE+4
        MOV     (R1), @#KE+2
        ADD     #KE, R3
        MOVB    4(R1), (R3)             ; byte write: operand sign-extended
        MOV     @#KE+2, (R2)+
        MOV     @#KE+4, (R2)+
        MOV     @#KE+10, (R2)+
SKIP:   ADD     #6, R1
        BR      LOOP2
DONE:   MOV     @#KE+12, R4             ; SC alone
        HALT

TAB:    ; DIV: signs, remainders, quotient overflow, divide fails, by zero
        .word   0, 0, 7, 2
        .word   0, 0, 177771, 2
        .word   0, 177777, 177771, 2
        .word   0, 0, 7, 177776
        .word   0, 177777, 177771, 177776
        .word   0, 0, 100000, 1
        .word   0, 177777, 100000, 1
        .word   0, 177777, 100000, 177777
        .word   0, 1, 0, 2
        .word   0, 0, 177777, 1
        .word   0, 77777, 177777, 100000
        .word   0, 100000, 0, 177777
        .word   0, 100000, 0, 100000
        .word   0, 3, 0, 2
        .word   0, 177775, 0, 2
        .word   0, 1234, 5670, 0
        .word   0, 12, 34567, 4321
        .word   0, 177765, 43211, 4321
        .word   0, 12, 34567, 173457
        .word   0, 7, 177777, 10
        .word   0, 177770, 1, 10
        ; MUL
        .word   6, 0, 3, 5
        .word   6, 0, 177775, 5
        .word   6, 177777, 177775, 177773
        .word   6, 177777, 100000, 100000
        .word   6, 0, 77777, 77777
        .word   6, 177777, 100000, 77777
        .word   6, 0, 0, 123
        .word   6, 0, 1234, 4321
        ; NOR
        .word   12, 0, 1, 0
        .word   12, 0, 0, 0
        .word   12, 140000, 0, 0
        .word   12, 177777, 177777, 0
        .word   12, 177777, 0, 0
        .word   12, 7, 123456, 0
        .word   12, 177770, 1, 0
        .word   12, 40000, 0, 0
        ; LSH: left, right, 32, overflow
        .word   14, 0, 1, 1
        .word   14, 0, 1, 37
        .word   14, 40000, 0, 1
        .word   14, 100000, 0, 1
        .word   14, 125252, 52525, 3
        .word   14, 100000, 1, 77
        .word   14, 100000, 1, 40
        .word   14, 125252, 52525, 41
        .word   14, 177777, 177777, 0
        ; ASH
        .word   16, 0, 1, 1
        .word   16, 0, 1, 36
        .word   16, 40000, 0, 1
        .word   16, 177777, 177777, 1
        .word   16, 140000, 0, 1
        .word   16, 100000, 1, 77
        .word   16, 100000, 1, 40
        .word   16, 125252, 52525, 41
        .word   16, 37777, 177777, 2
        .word   16, 0, 0, 0
TABEND:
        . = 20000
RES:    .word   0
        .end    START
