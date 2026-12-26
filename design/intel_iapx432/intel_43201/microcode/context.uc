; Environments, CALL and RETURN [171860-004 pp.9-37 to 9-43, 10-83 to 10-88, 12-36, 12-37]. Every check comes
; before the first store. A new context gets its registers S0 to S6 only after the last store.

        .entry ENTER_ENV_1 10-85 read
        CALL  enter
        ST    W10 2 S4 DP 26            ; level of the entered environment, in the process object
        ST    W8 4 S0 AP 5
        MOVS  S1 S9
        END

        .entry ENTER_ENV_2 10-85 read
        CALL  enter
        ST    W10 2 S4 DP 28
        ST    W8 4 S0 AP 6
        MOVS  S2 S9
        END

        .entry ENTER_ENV_3 10-85 read
        CALL  enter
        ST    W10 2 S4 DP 30
        ST    W8 4 S0 AP 7
        MOVS  S3 S9
        END

; ENV Entry [p.10-83]: S9, W8 and W10 are the object, its AD without Delete Rights and its level.
enter:  GET   W0 1
        SEL   W8 W0 0
        CLR   S9
        LIT16 W10 0xFFFF                ; no environment: the highest level
        TBIT  W8 0
        BC    F entered
        COP   W8
        RES   S9 W8 0 0 0
        LVLB  W10 S9
entered: LIT  W9 0
        INS   W8 W9 16 1
        RET

        .entry SET_CTXT_MODE 10-86 read
        GET   W0 1
        ST    W0 2 S0 DP 0
        WRS   W0 CTX_STATUS
        END

        .entry ADJ_SP 10-86 late
        RDS   W8 SP
        TBIT  W0 15
        BC    F positive
        LITH  W0 0xFFFF
positive: ADD W0 W8
        TBIT  W0 31
        FAULT T 0x3880                  ; stack underflow
        TBIT  W0 16
        FAULT T 0x7880                  ; stack overflow
        DLEN  W9 S0
        TLTU  W9 W0
        FAULT T 0x7880
        FLUSH 4                         ; the register belongs to the old place
        WRS   W0 SP
        PUT   W8 2
        END

        .entry CALL 10-87 read
        CALL  link
        SEL   W8 W2 0
        JMP   call

        .entry CALL_THRU_DOMAIN 10-87 read
        CALL  link
        LD    W8 4 S0 AP 3
        RES   S8 W8 1 2 0
        EXT   W9 W2 2 14
        LDDAI W8 S8 W9
        JMP   call

; W0 := AD of the static link. Access selector 4 stands for none.
link:   GET   W2 2
        LIT   W9 4
        TEQ   W0 W9
        BC    T no_link
        SEL   W0 W0 0
        RET
no_link: LIT  W0 0
        RET

; Context Call [pp.10-83, 10-84]. W0: static link, W2: index of the instruction object in bits 31:18,
; W8: AD of the domain. Then W4: AD of the instruction object, W5, W6: its header, W7: AD of the new
; context, W3: local constants, W10, W11: tops of the stacks, W12: level, W13: domain access index.
call:   COP   W8
        RES   S8 W8 1 2 0
        EXT   W9 W2 18 14
        LDDAI W4 S8 W9                  ; inside the refinement (B47)
        RES   S9 W4 1 3 0
        TBIT  W4 1
        FAULT F Instruction_Object_Type_Rights
        LD    W5 4 S9 DP 0
        LD    W6 4 S9 DP 4
        LIT   W9 8
        DLEN  W10 S9
        TLTU  W9 W10
        FAULT F Instruction_Object_Displacement
        LD    W9 4 S4 DP 4              ; sizes of the preallocated contexts
        EXT   W1 W5 0 16
        LIT   W10 15
        TLTU  W1 W10
        FAULT T Context_Parameters_Size_Faults
        EXT   W10 W9 0 16
        TLTU  W10 W1
        FAULT T Context_Parameters_Size_Faults
        EXT   W1 W5 16 16
        LIT   W10 63
        TLTU  W1 W10
        FAULT T Context_Parameters_Size_Faults
        EXT   W10 W9 16 16
        TLTU  W10 W1
        FAULT T Context_Parameters_Size_Faults
        CALL  base_of
        EXT   W9 W2 18 14
        LIT   W10 0
        INS   W10 W9 2 14
        ADD   W10 W14
        EXT   W13 W10 0 16              ; the index in the base domain
        LIT   W9 0
        INS   W8 W9 16 1                ; without Delete Rights
        LIT   W9 1
        INS   W8 W9 19 1                ; with write rights
        RES   S8 W8 1 2 0
        EXT   W9 W6 18 14
        LDDAI W3 S8 W9
        LD    W7 4 S0 AP 9              ; the next preallocated context
        RES   S11 W7 1 4 0
        LD    W10 4 S0 AP 10
        LD    W11 4 S0 AP 11
        LD    W12 2 S4 DP 2

        FLUSH 4
        ODR   S10 W7
        ST    W5 4 S10 DP 4             ; its new lengths
        FLUSH 1                         ; an operand may have used the old ones
        RES   S11 W7 0 0 0
        EXT   W1 W5 16 16
        LIT   W9 1
        ADD   W1 W9
        EXT   W1 W1 2 15                ; number of access descriptors, 16 or more
        LIT   W14 14
        LIT   W15 0
null_ad: STX  W15 4 S11 AP W14
        ADD   W14 W9
        TLTU  W14 W1
        BC    T null_ad
        EXT   W1 W5 0 16                ; last byte of the data part, 15 or more
        LIT   W14 0
zero_8: STX   R 8 S11 DP W14            ; R is 0
        LIT   W15 8
        ADD   W14 W15
        LIT   W15 7
        ADD   W15 W14
        TLTU  W1 W15
        BC    F zero_8
        LIT   W15 0
zero_1: TLTU  W1 W14
        BC    T zeroed
        STX   W15 1 S11 DP W14
        ADD   W14 W9
        JMP   zero_1
zeroed: ST    W8 4 S11 AP 3             ; defining domain
        ST    W3 4 S11 AP 4             ; local constants
        ST    W8 4 S11 AP 5             ; environment 1 is the domain
        ST    W15 4 S11 AP 6
        ST    W15 4 S11 AP 7
        ST    W10 4 S11 AP 10
        ST    W11 4 S11 AP 11
        ST    W0 4 S11 AP 12
        ST    W15 4 S11 AP 13
        RDS   W3 CTX_STATUS
        ST    W3 2 S11 DP 0
        ST    W6 2 S11 DP 2             ; initial stack pointer
        ST    W13 2 S11 DP 4
        LIT   W10 64
        ST    W10 2 S11 DP 6
        ST    W3 2 S0 DP 0
        RDS   W3 SP
        ST    W3 2 S0 DP 2
        RDS   W3 DAI
        ST    W3 2 S0 DP 4
        RDS   W3 NEXT_IP
        ST    W3 2 S0 DP 6
        ADD   W12 W9
        ST    W12 2 S4 DP 2
        ST    W7 4 S4 AP 3
        LVLB  W3 S8
        ST    W3 2 S4 DP 26
        LIT16 W3 0xFFFF
        ST    W3 2 S4 DP 28
        ST    W3 2 S4 DP 30
        MOV   W10 W4
        CALL  trace_right
        MOVS  S1 S8
        CLR   S2
        CLR   S3
        EXT   W5 W6 0 16
        LIT   W6 64
        JMP   switch

; Trace right of the instruction object with AD W10 to the process status [p.9-41].
trace_right: RDS W9 PRCS_STATUS
        EXT   W1 W10 2 1
        INS   W9 W1 6 1
        JMP   status

; The context S11 with the instruction object S9 goes on: stack pointer W5, domain access index W13, IP W6.
switch: CALL  registers
        END
registers: MOVS S0 S11
        MOVS  S6 S9
        WRS   W5 NEW_SP
        WRS   W13 NEW_DAI
        WRS   W6 NEW_IP
        RET

        .entry RET 10-88 read flow
        CALL  traced
        BC    F return_2
        LIT   W7 2
        JMP   before_it
return_2: CALL return
        END

        .entry RET_FAULT 10-88 read flow
        CALL  traced
        BC    F return_3
        LIT   W7 3
        JMP   before_it
return_3: CALL return
        FAULT AL Return                 ; for the handler of the caller

; COND := a trace event comes now. In full mode, and in a new instruction object, it has been.
traced: RDS   W9 PRCS_STATUS
        EXT   W9 W9 4 3
        RDS   W8 QUIET
        INS   W9 W8 3 1
        LIT   W8 6                      ; enabled, flow mode
        TEQ   W9 W8
        RET

; W7: AD of the caller, W5, W6: its data part, W13: domain access index, W4: AD of its instruction object,
; W1 to W3: levels of its environments, in S12 to S14. W11: bit 16, and the block of the PSO that gets back
; storage up to W10. W12: the header of the object table that gets back its entries from W9 on, or 0.
return: LD    W7 4 S0 AP 8
        TBIT  W7 1
        FAULT F Context_Object_Type_Rights
        RES   S11 W7 1 4 0
        LD    W5 4 S11 DP 0
        LD    W6 4 S11 DP 4
        LD    W8 4 S11 AP 3
        RES   S8 W8 1 2 0
        EXT   W9 W6 2 14
        LDDAI W4 S8 W9
        RES   S9 W4 1 3 0
        EXT   W8 W6 19 13
        DLEN  W9 S9
        TLTU  W8 W9
        FAULT F Instruction_Object_Displacement
        LIT16 W1 0xFFFF
        MOV   W2 W1
        MOV   W3 W1
        LD    W8 4 S11 AP 5
        CLR   S12
        TBIT  W8 0
        BC    F second
        RES   S12 W8 0 0 0
        LVLB  W1 S12
second: LD    W8 4 S11 AP 6
        CLR   S13
        TBIT  W8 0
        BC    F third
        RES   S13 W8 0 0 0
        LVLB  W2 S13
third:  LD    W8 4 S11 AP 7
        CLR   S14
        TBIT  W8 0
        BC    F storage
        RES   S14 W8 0 0 0
        LVLB  W3 S14
storage: LIT  W11 0
        LD    W8 4 S0 AP 11
        LD    W9 4 S11 AP 11
        TEQ   W8 W9
        BC    T descriptors
        ODR   S10 W9                    ; the last object that stays
        LD    W8 4 S10 DP 0
        EXT   W14 W8 0 3
        LIT   W15 7
        TEQ   W14 W15
        FAULT F 0x0057                  ; not a storage descriptor
        LD    W14 2 S10 DP 6
        EXT   W10 W8 8 24
        LIT   W8 8                      ; prefix of a segment [p.9-3]
        SUB   W10 W8
        LIT   W15 2
        TLTU  W15 W14
        BC    F no_access
        ADD   W14 W8                    ; access part in units of 8 bytes
        LIT   W15 7
        BIC   W14 W15
        SUB   W10 W14
no_access: LD W8 4 S4 AP 0
        RES   S15 W8 1 10 0
        LD    W8 2 S15 DP 4
        INS   W11 W8 4 12
        LIT   W8 1
        INS   W11 W8 16 1
descriptors: LIT W12 0
        LD    W8 4 S0 AP 10
        LD    W9 4 S11 AP 10
        TEQ   W8 W9
        BC    T checked
        LD    W8 4 S4 AP 1
        ODR   S10 W8
        LD    W12 4 S10 DP 0
        EXT   W14 W12 0 5
        LIT   W15 4                     ; a header entry (B17)
        TEQ   W14 W15
        FAULT F 0x0044
        EXT   W14 W9 4 12
        INS   W12 W14 20 12
checked: LD   W14 2 S4 DP 2

        TZ    W11
        BC    T no_storage
        CALL  lock
        LIT   W8 8
        ADD   W11 W8
        LDX   W9 2 S15 DP W11
        LIT   W8 2
        OR    W9 W8
        LIT   W8 4
        SUB   W11 W8
        STX   W10 4 S15 DP W11
        ADD   W11 W8
        STX   W9 2 S15 DP W11
        LIT   W8 0
        ST    W8 2 S15 DP 0
no_storage: TZ W12
        BC    T no_descriptors
        ST    W12 4 S10 DP 0
no_descriptors: LIT W8 1
        SUB   W14 W8
        ST    W14 2 S4 DP 2
        ST    W7 4 S4 AP 3
        ST    W1 2 S4 DP 26
        ST    W2 2 S4 DP 28
        ST    W3 2 S4 DP 30
        MOV   W10 W4
        CALL  trace_right
        FLUSH 1                         ; the storage of local objects can be used again
        MOVS  S1 S12
        MOVS  S2 S13
        MOVS  S3 S14
        WRS   W5 CTX_STATUS
        EXT   W5 W5 16 16
        EXT   W13 W6 0 16
        EXT   W6 W6 16 16
        JMP   registers

; Object Locking [p.10-63] of S15 by the processor: lock status 01 and the processor ID [p.9-9].
lock:   LD    W8 2 S5 DP 2
        LIT   W9 0xFF
        BIC   W8 W9
        LIT   W9 1
        OR    W8 W9
        LIT   W0 32
try:    LDL   W9 2 S15 DP 0
        EXT   W15 W9 0 2
        TZ    W15
        BC    T free
        STU   W9 2 S15 DP 0             ; as it was
        TZ    W0
        FAULT T PSO_Lock
        LIT   W15 1
        SUB   W0 W15
        WAIT  75                        ; 300 clocks
        JMP   try
free:   STU   W8 2 S15 DP 0
        RET
