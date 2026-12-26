; Context-level faults and trace events [171860-004 pp.12-1, 12-5 to 12-8, 12-35 to 12-37]. The sequencer
; starts both routines itself. A fault inside FAULT stops the processor (43202 ledger B40).

; W4 is the ID of the faulted operator, or 0. The 43202 has kept the pointers, operands and the place.
        .routine FAULT 12-5
        RDS   W5 FAULT_CODE
        EXT   W6 W5 5 4                 ; the type: 1 to 7 are process-level faults [p.12-10]
        TZ    W6
        BC    F process
        EXT   W6 W5 9 2                 ; the level
        TZ    W6
        BC    T context
        LIT   W7 3
        TEQ   W6 W7
        BC    T halt
process: RDS  W9 PRCS_STATUS
        TBIT  W9 3                      ; fault vector mode: 0 = handled at the context level [p.9-41]
        BC    F context
halt:   STOP                            ; process and processor level: stages 9 and 10

context: LIT  W8 0                      ; the handler: DAI 0, bit 64. First every check
        LIT   W6 64
        CALL  open
        LD    W12 2 S5 DP 2
        LD    W13 4 S4 AP 3
        RDS   W0 DAI
        ST    W0 2 S4 DP 48
        RDS   W0 NEXT_IP
        ST    W0 2 S4 DP 50
        RDS   W0 IP
        ST    W0 2 S4 DP 52
        RDS   W0 POST_SP
        ST    W0 2 S4 DP 54
        RDS   W0 PRE_SP
        ST    W0 2 S4 DP 56
        RDS   W0 FAULT_STATUS
        ST    W0 2 S4 DP 58
        RDS   W9 PRCS_STATUS
        ST    W9 2 S4 DP 60
        ST    W12 2 S4 DP 62
        ST    W4 2 S4 DP 64
        ST    W5 2 S4 DP 66
        RDS   W0 FAULT_SEL
        ST    W0 2 S4 DP 68
        RDS   W0 FAULT_DISP
        ST    W0 2 S4 DP 70
        ST    A 10 S4 DP 76             ; second item: operand 1 (B14)
        TZ    W5
        BC    T before                  ; Domain Error: before the operation
        LIT   W0 4
        TLTU  W5 W0
        BC    F before
        ST    R 10 S4 DP 86             ; overflow, underflow, inexact: the exceptional result
        JMP   faulted
before: ST    B 10 S4 DP 86             ; first item: operand 2
faulted: ST   W13 4 S4 AP 11            ; faulted context
        LIT   W0 1
        INS   W9 W0 2 1                 ; Context Faulted
        EXT   W0 W10 2 1
        INS   W9 W0 6 1                 ; trace enable: the trace right of the handler
        EXT   W0 W9 4 2
        TZ    W0
        BC    T handler
        TBIT  W9 6
        BC    F handler
        LIT   W7 4                      ; trace event 4, before the first instruction of the handler
        CALL  trace_object
        JMP   code
handler: CALL status
        END

; Before an instruction, at the request of the 43202: full mode, or flow mode in a new object.
; Event 1; before a RETURN 2 and before a RETURN AND FAULT 3 (43202 ledger B51).
        .routine TRACE_RET 12-37
        LIT   W7 2
        JMP   before_it
        .routine TRACE_RET_FAULT 12-37
        LIT   W7 3
        JMP   before_it
        .routine TRACE 12-35
        LIT   W7 1
before_it: RDS W11 DAI
        RDS   W12 IP
; Event W7: W11 and W12 say where to resume.
event:  RDS   W9 PRCS_STATUS
        CALL  trace_object
        ST    W11 2 S0 DP 8
        ST    W12 2 S0 DP 10
code:   ST    W7 2 S0 DP 12
        LIT   W0 0
        INS   W9 W0 6 1                 ; never traces itself [p.12-36]
        CALL  status
        END

trace_object: LIT W8 4                  ; DAI 4 is AD 1 of the domain
        LIT   W6 64
        JMP   open
