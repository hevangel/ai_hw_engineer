; Operators on the process and on processors that use no port [171860-004 pp.10-100 to 10-103, 12-34].

; The access descriptor must name the current process: the one that the current process carrier of the
; processor carries (43202 ledger B66). Refinements of processes are not supported (B63).
        .entry SET_PRCS_MODE 10-100 read
        GET   W2 2
        SEL   W8 W0 0
        WRS   W0 FAULT_SEL
        TBIT  W8 0
        FAULT F Access_Descriptor_Validity
        TBIT  W8 1
        FAULT F 0x0206                  ; process object type rights
        ODR   S8 W8
        LD    W9 1 S8 DP 0
        EXT   W9 W9 0 3
        LIT   W10 6                     ; a valid refinement descriptor
        TEQ   W9 W10
        BC    F mode_kind
        CALL  not_storage
mode_kind: RES S8 W8 1 5 0
        LD    W9 4 S5 AP 0
        RES   S9 W9 0 0 0
        LD    W9 4 S9 AP 7
        XOR   W9 W8
        LIT16 W10 0xFFF0
        LITH  W10 0xFFF0
        AND   W9 W10
        TZ    W9
        FAULT F 0x0208                  ; process object access mismatch
        RDS   W9 PRCS_STATUS
        LIT   W10 0x43                  ; Unbound, Process Faulted and Trace Enable stay
        AND   W9 W10
        BIC   W2 W10
        OR    W9 W2
        CALL  status
        END

        .entry READ_PRCS_CLOCK 10-101
        LD    W8 4 S4 DP 22
        RDS   W9 PRCS_CLOCK             ; the time used of the service period
        ADD   W8 W9
        PUT   W8 1
        END

; SEND TO PROCESSOR [p.10-102]. W0: selector of the processor communication object, W2: message code.
; The object is unlocked before the result is stored (43202 ledger B79).
        .entry SEND_PSOR 10-102
        SEL   W8 W0 0
        WRS   W0 FAULT_SEL
        TBIT  W8 0
        FAULT F Access_Descriptor_Validity
        TBIT  W8 1
        FAULT F 0x0206                  ; PCO type rights
        ODR   S8 W8
        LD    W9 1 S8 DP 0
        EXT   W9 W9 0 3
        LIT   W10 6                     ; a valid refinement descriptor
        TEQ   W9 W10
        BC    F psor_kind
        CALL  not_storage
psor_kind: RES S8 W8 1 16 0
        LIT   W8 0
        WRS   W8 FAULT_SEL
        LD    W3 2 S5 DP 2
        LIT   W9 0xFF
        BIC   W3 W9
        LIT   W9 1
        OR    W3 W9
        LIT   W7 32                     ; retries [p.10-63]
psor_try: LDL W9 2 S8 DP 0
        EXT   W15 W9 0 2
        TZ    W15
        BC    T psor_free
        STU   W9 2 S8 DP 0              ; as it was
        TZ    W7
        BC    T psor_refused
        LIT   W9 1
        SUB   W7 W9
        WAIT  75                        ; 300 clocks
        JMP   psor_try
psor_free: STU W3 2 S8 DP 0
        LD    W9 2 S8 DP 4              ; Response Count
        TZ    W9
        BC    F psor_busy
        LD    W9 2 S8 DP 6
        ST    W9 2 S8 DP 4
        ST    W2 2 S8 DP 2
        LD    W9 2 S8 DP 8              ; Processor ID
        LIT   W11 2                     ; message register
        PHYSI S13 W11
        ST    W9 2 S13 ICT 0
        LIT   W10 1
        JMP   psor_unlock
psor_busy: LIT W10 0
psor_unlock: LIT W9 0
        ST    W9 2 S8 DP 0
        PUT   W10 3
        END
psor_refused: LIT W10 0
        PUT   W10 3
        END

        .entry READ_PSOR_STATUS 10-103
        LD    W8 2 S5 DP 2
        RDS   W9 SYS_CLOCK
        INS   W8 W9 16 16
        PUT   W8 1
        END
