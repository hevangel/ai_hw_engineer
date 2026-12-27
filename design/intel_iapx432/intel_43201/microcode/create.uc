; CREATE OBJECT, CREATE TYPED OBJECT and the refinement operators [171860-004 pp.9-13 to 9-23, 9-59 to 9-68,
; 10-63, 10-64, 10-72 to 10-77, 12-4]. Every check comes before the first store (43202 ledger B46, B60 to B64).
; W0: access selector of the SRO, 0 for the stack. W2: that of the destination in bits 31:16. W6: object type,
; with bit 16 for a typed refinement. S8 TCO or source, S9 level check, S10 SRO, S11 header of the object table,
; S12 new entry, S13 free 8 bytes, S14 storage claim, S15 physical storage object.

        .entry CREATE_OBJ 10-76 read
        GET   W4 3                      ; lengths
        LIT   W8 0
        INS   W8 W2 16 16
        MOV   W2 W8
        LIT   W6 0
        LIT   W7 0                      ; no defining type
        JMP   object

        .entry CREATE_TYPED_OBJ 10-77 read
        GET   W4 3
        EXT   W9 W2 0 16
        SEL   W8 W9 0
        TBIT  W8 0
        BC    F q8
        ODR   S8 W8
        LD    W9 1 S8 DP 0
        EXT   W9 W9 0 3
        LIT   W15 6                     ; a valid refinement descriptor
        TEQ   W9 W15
        BC    F q8
        CALL  not_storage
q8:    RES   S8 W8 1 14 0
        EXT   W9 W2 0 16
        WRS   W9 FAULT_SEL
        TBIT  W8 1
        FAULT F TCO_Type_Rights
        LD    W7 4 S8 AP 0              ; the defining type
        LD    W6 1 S8 DP 1
        COP   W7

; W4: lengths, W7: AD of the defining type. W1: AD of the SRO, W3: new AD, W5: level, W10: bytes with the
; 8 of the prefix, W11: first and last block, W12: block, W13: block at the start, bit 16: there is a claim.
object: CALL  od_alloc
        TBIT  W7 0
        BC    F typed_ok
        TBIT  W7 17
        BC    T typed_ok
        RES   S9 W7 0 0 0
        LVL   W8 S9
        EXT   W9 W2 0 16
        WRS   W9 FAULT_SEL
        TLTU  W5 W8
        FAULT T Level
typed_ok: CALL dest_check
        CALL  sizes
        LIT   W15 7
        ADD   W8 W15
        BIC   W8 W15
        MOV   W10 W9
        ADD   W10 W15
        BIC   W10 W15
        ADD   W10 W8
        LIT   W8 8
        ADD   W10 W8
        LD    W8 4 S10 AP 0
        TBIT  W8 0
        BC    F q15
        ODR   S15 W8
        LD    W9 1 S15 DP 0
        EXT   W9 W9 0 3
        LIT   W15 6                     ; a valid refinement descriptor
        TEQ   W9 W15
        BC    F q15
        CALL  not_storage
q15:    RES   S15 W8 1 10 0
        LD    W8 4 S10 AP 2
        LIT   W13 0
        TBIT  W8 0
        BC    F no_claim
        TBIT  W8 0
        BC    F q14
        ODR   S14 W8
        LD    W9 1 S14 DP 0
        EXT   W9 W9 0 3
        LIT   W15 6                     ; a valid refinement descriptor
        TEQ   W9 W15
        BC    F q14
        CALL  not_storage
q14:    RES   S14 W8 1 11 0
        LITH  W13 1
no_claim: CALL lock_pso
        TBIT  W13 16
        BC    F blocks
        LD    W8 4 S14 DP 0
        TLTU  W8 W10
        BC    F near1
        JMP   claim_short
near1:
blocks: LD    W8 2 S15 DP 2
        EXT   W11 W8 0 12
        LD    W8 2 S15 DP 4
        EXT   W12 W8 0 12
        DLEN  W14 S15
        MOV   W15 W11
find:   TZ    W15                       ; the last block
        BC    F near2
        JMP   bad_index
near2:
        LIT   W9 0
        INS   W9 W15 4 13
        LIT   W8 16
        ADD   W8 W9
        TLTU  W14 W8
        BC    F near3
        JMP   bad_index
near3:
        LIT   W8 8
        ADD   W9 W8
        LDX   W8 2 S15 DP W9
        TBIT  W8 0
        BC    T found
        LIT   W8 1
        ADD   W15 W8
        JMP   find
found:  TLTU  W12 W11
        BC    F near4
        JMP   bad_index
near4:
        TLTU  W15 W12
        BC    F near5
        JMP   bad_index
near5:
        INS   W11 W15 16 16
        INS   W13 W12 0 16
search: LIT   W9 0                      ; rotating first fit
        INS   W9 W12 4 13
        LDX   W14 4 S15 DP W9
        LIT   W8 4
        ADD   W9 W8
        LDX   W15 4 S15 DP W9
        TLTU  W15 W14
        BC    T next
        LIT   W8 0                      ; a block that ends beyond the address space is not used (B65)
        LITH  W8 0x100
        TLTU  W8 W15
        BC    T next
        MOV   W8 W15
        SUB   W8 W14
        TLTU  W8 W10
        BC    F fits
next:   EXT   W8 W11 16 16
        TEQ   W12 W8
        BC    F one_on
        EXT   W12 W11 0 16
        JMP   round
one_on: LIT   W8 1
        ADD   W12 W8
round:  EXT   W8 W13 0 16
        TEQ   W12 W8
        BC    F near6
        JMP   fragmented
near6:
        JMP   search
fits:   LIT   W9 0
        INS   W9 W12 4 13
        LIT   W8 8
        ADD   W9 W8
        LDX   W8 2 S15 DP W9
        TBIT  W8 1
        BC    F start
        LIT16 W8 2312                   ; 2304 bytes and the prefix (B21)
        TLTU  W8 W10
        BC    F near7
        JMP   too_large
near7:
start:  TZ    W0                        ; W14: first byte of the segment
        BC    F start_heap
        MOV   W14 W15
        SUB   W14 W10
start_heap: TZ W0
        BC    T take_stack
        LD    W8 4 S12 DP 0
        EXT   W15 W8 20 12              ; the free entry behind the new one
        LDL   W8 4 S11 DP 0
        EXT   W1 W8 20 12
        EXT   W9 W3 4 12
        TEQ   W1 W9
        BC    F alloc_race
        INS   W8 W15 20 12
        STU   W8 4 S11 DP 0
        JMP   taken
alloc_race: STU W8 4 S11 DP 0         ; as it was (B61)
        LIT   W8 0
        ST    W8 2 S15 DP 0
        WRS   W0 FAULT_SEL
        FAULT AL Race_Condition
take_stack: LD W8 4 S11 DP 0
        EXT   W9 W3 4 12
        INS   W8 W9 20 12
        ST    W8 4 S11 DP 0
taken:  LIT   W9 0
        INS   W9 W12 4 13
        TZ    W0
        BC    T block_stack
        MOV   W8 W14
        ADD   W8 W10
        STX   W8 4 S15 DP W9
        JMP   block_done
block_stack: LIT W8 4
        ADD   W9 W8
        STX   W14 4 S15 DP W9
block_done: ST W12 2 S15 DP 4
        TBIT  W13 16
        BC    F unclaimed
        LDL   W8 4 S14 DP 0
        SUB   W8 W10
        STU   W8 4 S14 DP 0
unclaimed: LIT W8 0
        ST    W8 2 S15 DP 0
        PHYS  S13 W14
        ST    W3 4 S13 DP 0             ; the segment prefix
        LIT   W9 8
        ADD   W9 W14
        MOV   W12 W14
        ADD   W12 W10
clear:  TLTU  W9 W12                    ; R is 0
        BC    F cleared
        PHYS  S13 W9
        ST    R 8 S13 DP 0
        LIT   W15 8
        ADD   W9 W15
        JMP   clear
cleared: CALL sizes
        LIT   W15 7
        MOV   W12 W9
        ADD   W12 W15
        BIC   W12 W15
        ADD   W12 W14
        LIT   W15 8
        ADD   W12 W15                   ; the fence
        LIT   W15 0xD7
        TZ    W8
        BC    T flags
        LIT   W15 0xDF
flags:  INS   W15 W12 8 24
        LIT   W12 1
        TZ    W8
        BC    T no_dp
        SUB   W8 W12
no_dp:  TZ    W9
        BC    T no_ap
        SUB   W9 W12
no_ap:  INS   W8 W9 16 16
        LIT16 W9 0x100                  ; Copied
        OR    W9 W6
        INS   W9 W5 16 16
        LIT   W12 0
        LITH  W12 1                     ; Completed
        OR    W7 W12
        ST    W7 4 S12 DP 12
        ST    W9 4 S12 DP 8
        ST    W8 4 S12 DP 4
        ST    W15 4 S12 DP 0
        LIT   W15 0
        LITH  W15 1                     ; Delete Rights
        MOV   W8 W3
        OR    W8 W15
        ST    W8 4 S0 SLOT 0
        TZ    W0
        BC    F made
        BIC   W8 W15                    ; the tops of the stacks
        ST    W8 4 S0 AP 10
        ST    W8 4 S0 AP 11
made:   FLUSH 1
        END

claim_short: CALL refuse
        FAULT AL Storage_Claim_Underflow
fragmented: CALL refuse
        FAULT AL Storage_Block_Fragmentation
too_large: CALL refuse
        FAULT AL Clear_Memory_Size
bad_index: LIT W8 0
        ST    W8 2 S15 DP 0
        WRS   W0 FAULT_SEL
        FAULT AL Storage_Block_Index_Overflow

; A fault that software can repair: unlock, and say in the Allocation Fault Area what to repeat.
refuse: LIT   W8 0
        ST    W8 2 S15 DP 0
repair: EXT   W9 W2 16 16
        ST    W1 4 S4 DP 8
        ST    W9 2 S4 DP 12
        WRS   W0 FAULT_SEL
        RET

; W8: data bytes, W9: access bytes, from the lengths in W4.
sizes:  LIT   W8 0
        TBIT  W4 16
        BC    F sized_dp
        EXT   W8 W4 0 16
        LIT   W9 1
        ADD   W8 W9
sized_dp: EXT W9 W4 17 15
        TZ    W9
        BC    T sized
        ADD   W9 W9
        LIT   W15 2
        ADD   W9 W15
sized:  RET

; Object Locking [p.10-63] of S15 by the processor, as at RETURN.
lock_pso: WRS W0 FAULT_SEL
        LD    W8 2 S5 DP 2
        LIT   W9 0xFF
        BIC   W8 W9
        LIT   W9 1
        OR    W8 W9
        LIT   W12 32
lock_again: LDL W9 2 S15 DP 0
        EXT   W15 W9 0 2
        TZ    W15
        BC    T lock_got
        STU   W9 2 S15 DP 0
        TZ    W12
        FAULT T PSO_Lock
        LIT   W15 1
        SUB   W12 W15
        WAIT  75
        JMP   lock_again
lock_got: STU W8 2 S15 DP 0
        RET

; W8: AD of a system object that has a refinement descriptor. The fault names its indices.
not_storage: EXT W9 W8 4 12
        WRS   W9 FAULT_SEL
        EXT   W9 W8 20 12
        WRS   W9 FAULT_DISP
        FAULT AL 0x0057

; OD Allocation [p.10-64], every check and no store. S10: the SRO; the process has the same three ADs and level.
od_alloc: TZ  W0
        BC    T own_sro
        SEL   W8 W0 0
        WRS   W0 FAULT_SEL
        TBIT  W8 0
        FAULT F Access_Descriptor_Validity
        MOV   W1 W8
        TBIT  W8 1
        FAULT F SRO_Type_Rights
        TBIT  W8 0
        BC    F q10
        ODR   S10 W8
        LD    W9 1 S10 DP 0
        EXT   W9 W9 0 3
        LIT   W15 6                     ; a valid refinement descriptor
        TEQ   W9 W15
        BC    F q10
        CALL  not_storage
q10:    RES   S10 W8 1 9 0
        JMP   header
own_sro: MOVS S10 S4
        LIT   W1 0
header: LD    W8 4 S10 AP 1
        ODR   S11 W8
        LD    W10 4 S11 DP 0
        EXT   W9 W10 0 6
        LIT   W15 4                     ; a header, of a heap table ...
        TZ    W0
        BC    F kind_known
        LIT   W15 36                    ; ... or of a stack table
kind_known: TEQ W9 W15
        BC    T is_header
        EXT   W9 W8 4 12
        WRS   W9 FAULT_SEL
        EXT   W9 W8 20 12
        WRS   W9 FAULT_DISP
        FAULT AL 0x0044
is_header: EXT W14 W10 20 12
        TZ    W0
        BC    T stack_index
        TZ    W14
        BC    T exhausted
        JMP   level
stack_index: LD W9 4 S11 DP 4
        EXT   W9 W9 4 12
        TLTU  W14 W9
        BC    F exhausted
        LIT   W9 1
        ADD   W14 W9
level:  LD    W5 2 S10 DP 2
        EXT   W9 W8 20 12
        LIT16 W3 0x000F                 ; all rights, valid
        LITH  W3 0x000F
        INS   W3 W9 20 12
        INS   W3 W14 4 12
        TZ    W5
        BC    T ad_done
        LIT   W9 0
        INS   W3 W9 17 1                ; Unchecked Copy Rights at level 0 only
ad_done: ODR  S12 W3
        TZ    W0
        BC    T od_done
        LD    W9 4 S12 DP 0
        EXT   W9 W9 0 5
        TZ    W9
        BC    T od_done
        EXT   W9 W3 4 12
        WRS   W9 FAULT_SEL
        EXT   W9 W3 20 12
        WRS   W9 FAULT_DISP
        FAULT AL 0x0040
od_done: RET
exhausted: CALL repair
        FAULT AL Object_Descriptor_Exhaustion

; The checks of Store AD [p.10-63] for the destination, at the level W5.
dest_check: EXT W9 W2 16 16
        SEL   W8 W9 1
        WRS   W9 FAULT_SEL
        TZ    W5
        BC    T any_level
        SLVL  W15
        TLTU  W15 W5
        FAULT T Level
any_level: TBIT W8 0
        BC    F dest_ok
        TBIT  W8 16
        FAULT F Destination_Delete_Rights
dest_ok: RET

        .entry CREATE_RFN 10-72 read
        GET   W4 3                      ; lengths and offsets, W4 and W5
        EXT   W14 W2 16 16              ; the source
        LIT   W8 0
        INS   W8 W2 16 16
        MOV   W2 W8
        LIT   W6 0
        JMP   refine

        .entry CREATE_TYPED_RFN 10-74 read
        GET   W4 2
        EXT   W9 W0 0 16
        SEL   W8 W9 0
        TBIT  W8 0
        BC    F r8
        ODR   S8 W8
        LD    W9 1 S8 DP 0
        EXT   W9 W9 0 3
        LIT   W15 6                     ; a valid refinement descriptor
        TEQ   W9 W15
        BC    F r8
        CALL  not_storage
r8:    RES   S8 W8 1 14 0
        EXT   W9 W0 0 16
        WRS   W9 FAULT_SEL
        TBIT  W8 3
        FAULT F TCO_Type_Rights
        LD    W6 1 S8 DP 1
        LIT   W9 0
        LITH  W9 1
        OR    W6 W9
        EXT   W14 W1 16 16
        LIT   W2 0
        INS   W2 W1 16 16
        EXT   W0 W0 16 16

; W14: access selector of the source. W7: its AD. W1: base indices, W3: offsets, W12, W13: lengths.
refine: SEL   W8 W14 0
        WRS   W14 FAULT_SEL
        TBIT  W8 0
        FAULT F Source_AD_Validity
        COP   W8
        MOV   W7 W8
        ODR   S8 W7
        LD    W10 4 S8 DP 0
        LIT   W9 6                      ; a storage or refinement descriptor, valid
        MOV   W15 W10
        AND   W15 W9
        TEQ   W15 W9
        BC    T c_segment
        EXT   W9 W7 4 12
        WRS   W9 FAULT_SEL
        EXT   W9 W7 20 12
        WRS   W9 FAULT_DISP
        FAULT AL 0x0046
c_segment: LD   W11 4 S8 DP 4
        LIT   W12 0
        TBIT  W10 3
        BC    F data_known
        EXT   W12 W11 0 16
        LIT   W9 1
        ADD   W12 W9
data_known: TBIT W10 0
        BC    F of_refinement
        LIT16 W1 0xFFF0
        LITH  W1 0xFFF0
        AND   W1 W7
        LIT   W3 0
        EXT   W13 W11 16 16
        JMP   access_length
of_refinement: LD W15 4 S8 DP 12
        LIT16 W1 0xFFF0
        LITH  W1 0xFFF0
        AND   W1 W10
        EXT   W3 W11 16 16              ; data offset
        INS   W3 W15 16 16              ; access offset above it
        EXT   W13 W15 16 16
access_length: LIT W9 2
        TLTU  W9 W13
        BC    T has_access
        LIT   W13 0
        JMP   type_check
has_access: LIT W9 1
        ADD   W13 W9
type_check: TBIT W6 16
        BC    F extent
        LD    W9 1 S8 DP 8
        EXT   W15 W6 0 8
        TEQ   W9 W15
        FAULT F Type
extent: LIT   W9 0                      ; W9: new data length, W10, W11: offsets, W15: new access length
        TBIT  W4 0
        BC    F new_dp
        EXT   W9 W5 0 16
        LIT   W8 1
        ADD   W9 W8
new_dp: EXT   W10 W5 16 16
        EXT   W11 W4 16 16
        EXT   W15 W4 1 15
        TZ    W15
        BC    T new_ap
        ADD   W15 W15
        LIT   W8 2
        ADD   W15 W8
new_ap: EXT   W8 W11 0 2
        TZ    W8
        FAULT F Offset_and_Length_Compatibility
        LIT   W4 0
        LITH  W4 1
        MOV   W8 W11
        ADD   W8 W15
        TLTU  W4 W8
        FAULT T Offset_and_Length_Compatibility
        TZ    W9
        BC    T inside
        MOV   W8 W10
        ADD   W8 W9
        TLTU  W4 W8
        FAULT T Offset_and_Length_Compatibility
        TLTU  W12 W8
        FAULT T Refinement_Overflow
inside: MOV   W8 W11
        ADD   W8 W15
        TLTU  W13 W8
        FAULT T Refinement_Overflow
        LIT   W12 6                     ; the new descriptor: W12, W13 and, at the top, W11
        TZ    W9
        BC    T word0
        LIT   W12 14
word0:  OR    W12 W1
        EXT   W8 W3 0 16
        ADD   W8 W10
        LIT   W13 0
        TZ    W9
        BC    T word1
        MOV   W13 W9
        LIT   W4 1
        SUB   W13 W4
word1:  INS   W13 W8 16 16
        EXT   W8 W3 16 16
        ADD   W8 W11
        LIT   W11 0
        INS   W11 W8 0 16
        TZ    W15
        BC    T word3
        LIT   W4 1
        SUB   W15 W4
        INS   W11 W15 16 16
word3:  MOV   W4 W14
        CALL  od_alloc
        TBIT  W7 17
        BC    T level_ok
        RES   S9 W7 0 0 0
        LVL   W8 S9
        WRS   W4 FAULT_SEL
        TLTU  W5 W8
        FAULT T Level
level_ok: CALL dest_check
        LIT   W9 14                     ; read, write and type rights of the source
        LITH  W9 12
        BIC   W3 W9
        AND   W9 W7
        OR    W3 W9
        TZ    W0
        BC    T rfn_stack
        LD    W8 4 S12 DP 0
        EXT   W15 W8 20 12
        LDL   W8 4 S11 DP 0
        EXT   W1 W8 20 12
        EXT   W9 W3 4 12
        TEQ   W1 W9
        BC    F rfn_race
        INS   W8 W15 20 12
        STU   W8 4 S11 DP 0
        JMP   rfn_taken
rfn_race: STU W8 4 S11 DP 0
        WRS   W0 FAULT_SEL
        FAULT AL Race_Condition
rfn_stack: LD W8 4 S11 DP 0
        EXT   W9 W3 4 12
        INS   W8 W9 20 12
        ST    W8 4 S11 DP 0
rfn_taken: LIT16 W9 0x100
        INS   W9 W6 0 8
        INS   W9 W5 16 16
        ST    W11 4 S12 DP 12
        ST    W9 4 S12 DP 8
        ST    W13 4 S12 DP 4
        ST    W12 4 S12 DP 0
        LIT   W15 0
        LITH  W15 1
        MOV   W8 W3
        OR    W8 W15
        ST    W8 4 S0 SLOT 0
        TZ    W0
        BC    F rfn_made
        BIC   W8 W15
        ST    W8 4 S0 AP 10
rfn_made: FLUSH 1
        END
