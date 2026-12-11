; Instructions added after the 11/20 (SOB, SXT, XOR, MARK, RTT, EIS MUL)
; are reserved on the KA11 and trap through 010: R5 counts six traps.
        . = 10
        .word   RSV, 0
        . = 1000
START:  MOV     #776, SP
        CLR     R5
        MOV     #T1, R4
        .word   077001          ; SOB R0,.
T1:     .word   006700          ; SXT R0
        .word   074001          ; XOR R0,R1
        .word   006400          ; MARK 0
        .word   000006          ; RTT
        .word   070001          ; MUL R1,R0
        HALT
RSV:    INC     R5
        RTI
        .end    START
