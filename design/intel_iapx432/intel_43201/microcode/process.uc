; Operators on the process that use no port [171860-004 pp.10-100, 10-101, 12-34].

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

; Without the timers of stage 10 no time is used in the service period (B67).
        .entry READ_PRCS_CLOCK 10-101
        LD    W8 4 S4 DP 22
        PUT   W8 1
        END
