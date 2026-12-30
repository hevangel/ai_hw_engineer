; Branches [171860-004 pp.7-22, 7-23, 10-65, 10-66]. TARGET is formed from the branch reference before
; the routine starts. Replacing the IP checks the new value; the instruction faults if it cannot be used.

        .entry BR 10-65 flow
branch: RDS   W4 TARGET
        WRS   W4 IP
        END

        .entry BR_T 10-65 read flow
        GET   W0 1
        TBIT  W0 0                      ; only bit 0 of the boolean counts
        BC    T branch
        END

        .entry BR_F 10-65 read flow
        GET   W0 1
        TBIT  W0 0
        BC    F branch
        END

        .entry BR_INDIRECT 10-66 read flow
        GET   W0 1
        WRS   W0 IP
        END

; Branches between instruction objects [171860-004 pp.10-66, 10-67]. Operand 1: domain access index in
; bits 15:0, bit displacement in bits 31:16. The trace event of flow mode [p.12-35] comes from the 43202,
; which has seen the new DAI, before the next instruction.

        .entry BR_ISEG 10-66 read flow
        GET   W0 1
        CALL  segment
        END

        .entry BR_ISEG_WO_TRACE 10-66 read flow
        GET   W0 1
        CALL  segment
        ENDNT

        .entry BR_ISEG_LINK 10-67
        CALL  segment
        RDS   W1 DAI                    ; still the one of this instruction
        RDS   W2 NEXT_IP
        INS   W1 W2 16 16
        PUT   W1 2
        END

        .entry BREAKPOINT 10-67
        RDS   W11 DAI
        RDS   W12 NEXT_IP
        LIT   W7 5
        JMP   event

; Go to the place in W0, with the trace right of its AD as the new trace enable.
segment: EXT  W1 W0 2 14
        LIT   W8 0
        INS   W8 W1 2 14                ; bits 1:0 do not count [p.10-12]
        EXT   W6 W0 16 16
        CALL  open
        RDS   W9 PRCS_STATUS
        EXT   W1 W10 2 1
        INS   W9 W1 6 1
        JMP   status

; Instruction object with domain access index W8, at bit W6. W10 := its AD. Nothing is stored.
open:   LD    W14 4 S0 AP 3             ; the defining domain
        RES   S8 W14 1 2 0
        EXT   W15 W8 2 14
        LDDAI W10 S8 W15
        RES   S6 W10 1 3 0
        WRS   W6 IP
        WRS   W8 DAI                    ; counts from the END on
        RET

; Process status := W9, if it changes.
status: RDS   W1 PRCS_STATUS
        TEQ   W1 W9
        BC    T same
        ST    W9 2 S4 DP 20
        WRS   W9 PRCS_STATUS
same:   RET
