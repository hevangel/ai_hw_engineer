; Access descriptors, rights and inspection [171860-004 pp.10-63, 10-64, 10-68 to 10-71, 10-78, 10-79]. Every
; check comes before the first store. FAULT_SEL holds the access selector that a fault of the operator
; itself names. At entry W0 holds operand 1 and W2 operand 2, except the last one.

        .entry COPY_AD 10-68 read
        GET   W2 2
        SEL   W8 W0 0
copy:   COP   W8                        ; Set Copied comes before the store
        JMP   store_ad

        .entry NULL_AD 10-68 read
        GET   W2 1
        LIT   W8 0
        JMP   store_ad

        .entry MOV_TO_EDV 10-79 read
        GET   W2 2
        LIT   W9 1
        MOV   W8 W0
        BIC   W8 W9                     ; never a valid descriptor
        JMP   store_ad

        .entry COPY_PRCS_GLOBALS 10-86 read
        GET   W2 1
        LD    W8 4 S4 AP 4
        JMP   copy

; Store AD [p.10-63]: the AD in W8 goes to the place that access selector W2 names.
store_ad: WRS W2 FAULT_SEL
        SEL   W9 W2 1
        TBIT  W8 0
        BC    F old_ad                  ; a null AD has no level
        TBIT  W8 17
        BC    T old_ad                  ; Unchecked Copy Rights
        RES   S8 W8 0 0 0
        LVL   W10 S8
        SLVL  W11
        TLTU  W11 W10
        FAULT T Level
old_ad: TBIT  W9 0
        BC    F put_ad
        TBIT  W9 16
        FAULT F Destination_Delete_Rights
put_ad: TBIT  W8 0
        BC    F put_word                ; without the valid bit the word is data and stays as it is
        LIT   W12 0
        LITH  W12 1                     ; Delete Rights is bit 16
        OR    W8 W12
put_word: ST  W8 4 S0 SLOT 0
        END

        .entry RESTRICT_RIGHTS 10-70 read
        GET   W2 2
        SEL   W8 W2 1
        TBIT  W8 0
        BC    F no_change
        TBIT  W8 16
        BC    F no_change
        LIT   W9 14                     ; type rights, bits 3:1
        LITH  W9 15                     ; bits 19:16
        AND   W9 W0
        BIC   W8 W9
        JMP   put_word
no_change: END

        .entry AMPLIFY_RIGHTS 10-69 read
        GET   W2 2
        SEL   W8 W2 1
        TBIT  W8 0
        BC    F no_change
        MOV   W7 W8                     ; the AD to be amplified
        SEL   W9 W0 0
        RES   S8 W9 1 14 0              ; type control object
        TBIT  W9 2
        WRS   W0 FAULT_SEL
        FAULT F TCO_Type_Rights
        WRS   W2 FAULT_SEL
        LD    W6 4 S8 DP 0
        TBIT  W6 4
        BC    F amplify                 ; no type test
        RES   S9 W8 0 0 0
        ODR   S10 W8
        LD    W9 1 S10 DP 8
        EXT   W10 W6 8 8
        TEQ   W9 W10
        FAULT F Type
        TBIT  W6 0
        BC    F amplify                 ; not a dynamic type of the user
        CALL  base_of
        LD    W9 4 S10 DP 12            ; the type definition object of the object ...
        LD    W10 4 S8 AP 0             ; ... and the one that is asked for
        XOR   W9 W10
        LIT16 W10 0xFFF1                ; both indices and the valid bit (B49)
        LITH  W10 0xFFF0
        AND   W9 W10
        TZ    W9
        FAULT F Type
amplify: SEL  W9 W2 1
        LIT   W9 14
        LITH  W9 15
        AND   W6 W9
        LDL   W9 4 S0 SLOT 0
        TEQ   W9 W7
        BC    F race
        OR    W9 W6
        STU   W9 4 S0 SLOT 0
        END
race:   STU   W9 4 S0 SLOT 0            ; end the read-modify-write unchanged
        FAULT AL Race_Condition

        .entry RETRIEVE_TYPE_DEF 10-71 read
        GET   W2 2
        WRS   W0 FAULT_SEL
        SEL   W8 W0 0
        TBIT  W8 0
        FAULT F Source_AD_Validity
        RES   S8 W8 0 0 0
        ODR   S10 W8
        LD    W9 1 S10 DP 8
        EXT   W9 W9 0 5                 ; the system type
        TZ    W9
        BC    T generic
        CALL  base_of
        LD    W8 4 S10 DP 12
        JMP   copy
generic: LD   W8 4 S5 AP 10             ; from the processor object
        JMP   copy

; S10 := descriptor of the object of AD W8; for a refinement that of the base object. Then W8 is an AD for
; the base object with the same rights. W14 := offset of the access part in the base object.
base_of: ODR  S10 W8
        LD    W9 4 S10 DP 0
        EXT   W15 W9 0 2
        LIT   W14 2                     ; refinement descriptor
        TEQ   W15 W14
        LIT   W14 0
        BC    F is_base
        LD    W14 2 S10 DP 12
        EXT   W15 W9 4 12
        INS   W8 W15 4 12
        EXT   W15 W9 20 12
        INS   W8 W15 20 12
        ODR   S10 W8
is_base: RET

        .entry INSPECT_AD 10-78
        .entry MOV_FM_EDV 10-79
        SEL   W8 W0 0
        PUT   W8 2
        END

        .entry EQL_ACCESS 10-79
        SEL   W8 W0 0
        SEL   W9 W2 0
        LIT   W10 1
        TBIT  W8 0
        BC    F compare
        LIT16 W10 0xFFF1                ; a valid AD: the same object too
        LITH  W10 0xFFF0
compare: XOR  W9 W8
        AND   W9 W10
        LIT   W10 1
        TZ    W9
        BC    T equal
        LIT   W10 0
equal:  PUT   W10 3
        END

        .entry INSPECT_OBJ 10-78 read
        GET   W2 2                      ; access selector, displacement
        WRS   W0 FAULT_SEL
        SEL   W8 W0 0
        TBIT  W8 0
        FAULT F Access_Path_Object_Descriptor_Validity_Faults
        ODR   S10 W8
        LD    W9 4 S10 DP 0
        TBIT  W9 2
        FAULT F Access_Path_Object_Descriptor_Validity_Faults
        LD    W10 4 S10 DP 4
        LD    R 8 S10 DP 8
        EXT   W3 W2 16 16
        SEL   W11 W2 0
        RES   S9 W11 0 0 0
        WRS   W2 FAULT_SEL
        WRS   W3 FAULT_DISP
        TBIT  W11 19
        FAULT F 0x60E0                  ; write rights, access environment
        DLEN  W12 S9
        LIT   W13 20
        ADD   W13 W3
        TLTU  W12 W13
        FAULT T 0x6080                  ; beyond the end
        LIT   W13 4
        STX   W8 4 S9 DP W3
        ADD   W3 W13
        STX   W9 4 S9 DP W3
        ADD   W3 W13
        STX   W10 4 S9 DP W3
        ADD   W3 W13
        STX   R 8 S9 DP W3
        END
