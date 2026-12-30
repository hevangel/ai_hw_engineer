; Locks, the interconnect, block move and the indivisible operators [171860-004 pp.10-63, 10-80 to 10-82,
; 10-104, 10-105]. Every check comes before the first store. FAULT_SEL holds the access selector that a
; fault of the operator itself names, MEM_SEL the one of a fault of an access through a register.

; S8 := the object of access selector W0, with read and write rights (43202 ledger B55). W5 := the lock
; word of this process: long-term software lock and the process ID [p.9-9].
lockable: SEL  W8 W0 0
        WRS   W0 FAULT_SEL
        WRS   W2 FAULT_DISP
        TBIT  W8 0
        FAULT F Access_Descriptor_Validity
        TBIT  W8 18
        FAULT F Source_Representation_Rights
        TBIT  W8 19
        FAULT F Source_Representation_Rights
        RES   S8 W8 0 0 0
        LD    W5 2 S4 DP 32
        LIT   W6 2
        OR    W5 W6
        WRS   W0 MEM_SEL
        RET

        .entry LOCK_OBJ 10-80
        CALL  lockable
        LIT   W7 32                     ; retries [p.10-63]
        LIT   W10 1
lock_try: LDLX W6 2 S8 DP W2
        EXT   W9 W6 0 2
        TZ    W9
        BC    T lock_free
        STUX  W6 2 S8 DP W2             ; as it was
        TZ    W7
        BC    T lock_failed
        SUB   W7 W10
        WAIT  75                        ; 300 clocks
        JMP   lock_try
lock_free: STUX W5 2 S8 DP W2
        PUT   W10 3
        END
lock_failed: LIT W10 0
        PUT   W10 3
        END

        .entry UNLOCK_OBJ 10-80 read
        GET   W2 2
        CALL  lockable
        LDLX  W6 2 S8 DP W2
        TEQ   W6 W5
        BC    F unlock_bad
        LIT   W6 0
        STUX  W6 2 S8 DP W2
        END
unlock_bad: STUX W6 2 S8 DP W2
        FAULT AL Object_Lock_ID/Type

        .entry MOV_TO_ICT 10-104 read
        GET   W4 3
        SEL   W8 W0 0
        RESI  S8 W8
        WRS   W0 MEM_SEL
        STX   W4 2 S8 ICT W2
        END

        .entry MOV_FM_ICT 10-104
        SEL   W8 W0 0
        RESI  S8 W8
        WRS   W0 MEM_SEL
        LDX   W4 2 S8 ICT W2
        PUT   W4 3
        END

; W0: destination, W2: source, each an access selector and a displacement above it. W4: bytes - 1.
; The region is W4 + 1 bytes rounded up to 8. Its top (W4 >> 3 & 255) + 1 units of 8 bytes move, from
; high displacements down (43202 ledger B20, B56).
        .entry BLK_MOV 10-105 read
        GET   W4 3
        EXT   W9 W4 3 13
        LIT   W10 0
        INS   W10 W9 3 13               ; displacement of the highest unit in the region
        EXT   W12 W0 0 16
        EXT   W13 W0 16 16
        EXT   W14 W2 0 16
        EXT   W15 W2 16 16
        LIT   W6 0
        LITH  W6 1                      ; 0x10000
        LIT   W7 8
        ADD   W7 W10
        MOV   W5 W13                    ; the region ends inside 64K bytes
        ADD   W5 W7
        WRS   W12 FAULT_SEL
        WRS   W13 FAULT_DISP
        TLTU  W6 W5
        FAULT T Overflow
        MOV   W5 W15
        ADD   W5 W7
        WRS   W14 FAULT_SEL
        WRS   W15 FAULT_DISP
        TLTU  W6 W5
        FAULT T Overflow
        SEL   W8 W12 0
        WRS   W12 FAULT_SEL
        WRS   W13 FAULT_DISP
        TBIT  W8 0
        FAULT F Access_Descriptor_Validity
        TBIT  W8 19
        FAULT F 0x60E0                  ; write rights, access environment
        SEL   W9 W14 0
        WRS   W14 FAULT_SEL
        WRS   W15 FAULT_DISP
        TBIT  W9 0
        FAULT F Access_Descriptor_Validity
        TBIT  W9 18
        FAULT F 0x20C0                  ; read rights, access environment
        RES   S9 W8 0 0 0
        RES   S8 W9 0 0 0
        DLEN  W6 S9                     ; room in the destination, before anything is moved
        TZ    W6
        BC    T blk_move                ; no data part: the address unit says so
        MOV   W5 W13
        ADD   W5 W7
        WRS   W12 FAULT_SEL
        WRS   W13 FAULT_DISP
        TLTU  W6 W5
        FAULT T 0x6080
blk_move: EXT  W11 W4 3 8                ; units - 1
        ADD   W13 W10
        ADD   W15 W10
        LIT   W7 8
        LIT   W6 1
blk_unit: WRS  W14 MEM_SEL
        LDX   R 8 S8 DP W15
        WRS   W12 MEM_SEL
        STX   R 8 S9 DP W13
        TZ    W11
        BC    T blk_done
        SUB   W11 W6
        SUB   W13 W7
        SUB   W15 W7
        JMP   blk_unit
blk_done: END

; The indivisible operators: one read-modify-write of the last operand. Its old value goes to the
; operand stack, whose room is checked before the read (43202 ledger B57).
; W5: bytes of the old value on the stack.
room:   RDS   W8 SP
        ADD   W5 W8
        DLEN  W9 S0
        LIT16 W10 0xFFFF
        TLTU  W10 W9
        BC    F room_end
        MOV   W9 W10
room_end: TLTU W9 W5
        BC    F room_ok
        WRS   W8 FAULT_DISP
        FAULT AL 0x7880                 ; stack overflow
room_ok: RET

        .entry INDIV_ADD_SO 10-81 modify
        LIT   W5 2
        CALL  room
        GETL  W6 2
        MOV   W7 W6
        ADD   W7 W0
        PUTU  W7 2
        PUSH  W6 2
        END

        .entry INDIV_ADD_O 10-81 modify
        LIT   W5 4
        CALL  room
        GETL  W6 2
        MOV   W7 W6
        ADD   W7 W0
        PUTU  W7 2
        PUSH  W6 4
        END

        .entry INDIV_INS_SO 10-82 modify
        LIT   W5 2
        CALL  room
        GETL  W6 3
        DATA  INS SO
        PUTUR 3
        PUSH  W6 2
        END

        .entry INDIV_INS_O 10-82 modify
        LIT   W5 4
        CALL  room
        GETL  W6 3
        DATA  INS O
        PUTUR 3
        PUSH  W6 4
        END
