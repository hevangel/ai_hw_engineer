; Trial microprogram: shows that the microinstructions suffice for typical object operators.
; Page numbers refer to 171860-004. At entry W0 holds operand 1 and W2 operand 2, except the last one.

        .entry COPY_AD 10-68
        GET   W2 2
        SEL   W8 W0 0
        COP   W8                        ; Set Copied comes before the store
        SEL   W9 W2 1                   ; SLOT is the destination
        CALL  store_ad
        END

        .entry NULL_AD 10-68
        GET   W0 1
        LIT   W8 0
        SEL   W9 W0 1
        CALL  store_ad
        END

; Store AD [10-63]: W8 is the AD, W9 the AD at the destination SLOT.
store_ad:
        TBIT  W8 0
        BC    F delete_check            ; a null AD has no level
        TBIT  W8 17
        BC    T delete_check            ; Unchecked Copy Rights
        RES   S8 W8 0 0 0
        LVL   W10 S8
        SLVL  W11
        TLTU  W11 W10
        FAULT T Level
delete_check:
        TBIT  W9 0
        BC    F store
        TBIT  W9 16
        FAULT F Destination_Delete_Rights
store:
        TBIT  W8 0
        BC    F store_ad_word           ; without the valid bit the word is data and stays as it is
        LIT16 W12 0
        LITH  W12 1                     ; Delete Rights is bit 16
        OR    W8 W12
store_ad_word:
        ST    W8 4 S0 SLOT 0
        RET

        .entry MOV_TO_EDV 10-79
        GET   W2 2
        LIT   W9 1
        MOV   W8 W0
        BIC   W8 W9
        SEL   W9 W2 1
        CALL  store_ad
        END

        .entry INSPECT_AD 10-78
        SEL   W8 W0 0
        PUT   W8 2
        END

        .entry RESTRICT_RIGHTS 10-70
        GET   W2 2
        SEL   W8 W2 1
        TBIT  W8 0
        BC    F restrict_end
        TBIT  W8 16
        BC    F restrict_end
        LIT16 W9 14                     ; type rights, bits 3:1
        LITH  W9 15                     ; bits 19:16
        AND   W9 W0
        BIC   W8 W9
        ST    W8 4 S0 SLOT 0
restrict_end:
        END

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
