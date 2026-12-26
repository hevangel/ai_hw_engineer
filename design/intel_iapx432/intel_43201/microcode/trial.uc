; Trial microprogram for operators of stage 8: shows that the microinstructions suffice. Not in the ROM.
; Page numbers refer to 171860-004. At entry W0 holds operand 1 and W2 operand 2, except the last one.

; Common start of the lock operators: S8 is the object, W5 the lock word of this process.
find_lock:
        SEL   W8 W0 0
        TBIT  W8 0
        FAULT F Access_Descriptor_Validity
        TBIT  W8 18
        FAULT F Source_Representation_Rights
        TBIT  W8 19
        FAULT F Source_Representation_Rights
        RES   S8 W8 0 0 1
        RDS   W5 PRCS_ID
        LIT   W6 2                      ; long-term software lock
        OR    W5 W6
        RET

        .entry LOCK_OBJ 10-80
        CALL  find_lock
        LIT   W7 32                     ; retries [10-63]
        LIT   W10 1
lock_try:
        LDLX  W6 2 S8 DP W2
        EXT   W9 W6 0 2
        TZ    W9
        BC    T lock_free
        STUX  W6 2 S8 DP W2             ; end the read-modify-write unchanged
        TZ    W7
        BC    T lock_failed
        SUB   W7 W10
        WAIT  75                        ; 300 clocks
        JMP   lock_try
lock_free:
        STUX  W5 2 S8 DP W2
        PUT   W10 3
        END
lock_failed:
        LIT   W10 0
        PUT   W10 3
        END

        .entry UNLOCK_OBJ 10-80
        GET   W2 2
        CALL  find_lock
        LDLX  W6 2 S8 DP W2
        TEQ   W6 W5
        BC    F unlock_bad
        LIT   W6 0
        STUX  W6 2 S8 DP W2
        END
unlock_bad:
        STUX  W6 2 S8 DP W2
        FAULT AL Object_Lock_ID/Type

        .entry INDIV_ADD_SO 10-81
        GETL  W6 2
        MOV   W7 W6
        ADD   W7 W0
        PUTU  W7 2
        PUSH  W6 2
        END

        .entry INDIV_ADD_O 10-81
        GETL  W6 2
        MOV   W7 W6
        ADD   W7 W0
        PUTU  W7 2
        PUSH  W6 4
        END
