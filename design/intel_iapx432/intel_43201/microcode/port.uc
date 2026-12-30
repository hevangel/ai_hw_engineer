; The port operators and process switching, with the port sub-operators [171860-004 pp.9-50 to 9-58, 10-89
; to 10-98]. Deadlines count with the system clock of the processor.
; W0: 0 conditional send, 1 conditional receive, 2 surrogate send, 3 surrogate receive. W1: process status.
; W2: the received message, or the surrogate carrier that is still to be forwarded. W3: lock word. W4: message to send or
; to queue. W5: its queuing value. W6: AD of the current carrier. W7: AD of the port. W11: result.
; W13: selectors of a surrogate operator. W14: 1 while a conditional send itself sends, 2 while a surrogate
; operator is at its first port. S8 port, S9 current carrier, S11 PCO, S12 tail carrier,
; S13 message queue register.

        .entry COND_SEND 10-95
        CALL  p_start
        MOV   W8 W0
        LIT   W0 0
        LIT   W9 1
        CALL  p_port
        SEL   W4 W2 0
        WRS   W2 FAULT_SEL
        TBIT  W4 0
        FAULT F Access_Descriptor_Validity
        RES   S10 W4 0 0 0
        LVL   W8 S10
        LVL   W9 S8
        TLTU  W8 W9
        FAULT T Level
        LIT   W8 0
        WRS   W8 FAULT_SEL
        LIT   W5 0
        LIT   W14 1
        JMP   p_send

        .entry COND_RECEIVE 10-96
        CALL  p_start
        MOV   W8 W0
        LIT   W0 1
        LIT   W9 2
        CALL  p_port
        LIT   W8 0
        WRS   W8 FAULT_SEL
        LIT   W14 0
p_receive: CALL p_lock
        LD    W10 4 S8 AP 0             ; the carrier that waits
        LD    W9 2 S8 DP 6
        TZ    W9
        BC    F p_r_message
p_r_none: LIT W8 1                      ; empty: whoever waits is a receiver (43202 ledger B69)
        TEQ   W0 W8
        BC    T p_r_empty
        LD    W8 2 S9 DP 2              ; the carrier waits
        LIT   W9 12
        BIC   W8 W9
        ST    W8 2 S9 DP 2
        CALL  p_enqueue_carrier
p_r_empty: LIT W8 0
        ST    W8 2 S8 DP 0
        JMP   p_finish
p_r_message: CALL p_dequeue
        TZ    W9
        BC    F p_r_taken
        TBIT  W10 0                     ; a delay port with nothing expired
        BC    F p_r_none
        LIT   W8 1
        TEQ   W0 W8
        BC    T p_r_empty
        STOP                            ; a receiver would wait at a full delay port
p_r_taken: LIT W9 1
        TEQ   W0 W9
        BC    T p_r_context
        LIT   W9 6
        TEQ   W0 W9
        BC    F p_r_keep
p_r_context: MOV W2 W4                  ; for the context of the receiver
p_r_keep: COP  W4
        CALL  p_delete_message
        ST    W8 4 S9 AP 6
        LD    W8 2 S9 DP 2
        LIT   W9 12                     ; message received, unblocked
        OR    W8 W9
        ST    W8 2 S9 DP 2
        CALL  p_done
        TBIT  W10 0
        BC    F p_r_alone
        CALL  p_dequeue_carrier         ; a blocked sender: its message gets the room
        MOV   W6 W10
        LD    W4 4 S9 AP 5
        LD    W5 4 S9 DP 4
        CALL  p_enqueue
        LIT   W8 0
        ST    W8 4 S9 AP 5
        ST    W8 2 S8 DP 0
        LIT   W14 0
        JMP   p_forward
p_r_alone: LIT W8 0
        ST    W8 2 S8 DP 0
        JMP   p_finish

; Send Common [p.10-91]: the message W4 with W5 to the port S8 of AD W7; the current carrier S9 of AD W6.
p_send: CALL  p_lock
        LD    W10 4 S8 AP 0             ; the carrier that waits
        LD    W9 2 S8 DP 6
        TZ    W9
        BC    F p_s_queue
        TBIT  W10 0
        BC    F p_s_queue
        CALL  p_release
        CALL  p_dequeue_carrier
        COP   W4
        CALL  p_delete_message
        ST    W8 4 S9 AP 6
        LD    W8 2 S9 DP 2
        LIT   W9 12                     ; message received, unblocked
        OR    W8 W9
        ST    W8 2 S9 DP 2
        CALL  p_done
        LIT   W8 0
        ST    W8 2 S8 DP 0
        LD    W8 2 S9 DP 2
        EXT   W8 W8 0 2
        MOV   W6 W10
        TZ    W8
        BC    F p_forward
        CALL  p_wake                    ; a processor carrier
        LIT   W8 0
        ST    W8 2 S9 DP 0
        JMP   p_finish
p_s_queue: LD W9 2 S8 DP 4              ; a free entry?
        TZ    W9
        BC    T p_s_full
        CALL  p_enqueue
        CALL  p_release
        CALL  p_done
        LIT   W8 0
        ST    W8 2 S8 DP 0
        JMP   p_finish
p_s_full: TBIT W14 0
        BC    T p_s_unlock              ; conditional: unsuccessful
        COP   W4
        CALL  p_delete_message          ; the sender blocks
        ST    W8 4 S9 AP 5
        ST    W5 4 S9 DP 4
        LD    W8 2 S9 DP 2
        LIT   W9 8                      ; unblocked
        OR    W8 W9
        ST    W8 2 S9 DP 2
        CALL  p_enqueue_carrier
p_s_unlock: LIT W8 0
        ST    W8 2 S8 DP 0
        JMP   p_finish

; Forward Carrier [p.10-90] of the carrier S9 of AD W6.
p_forward: LD W7 4 S9 AP 2              ; the second port
        TBIT  W7 0
        BC    T p_f_port
        LIT   W8 0
        ST    W8 2 S9 DP 0
        JMP   p_finish
p_f_port: RES S8 W7 1 7 0
        ST    W7 4 S9 AP 1
        LIT   W8 0
        ST    W8 4 S9 AP 2
        LD    W4 4 S9 AP 4
        LD    W5 4 S9 DP 8
        LIT   W14 0
        JMP   p_send

p_finish: LIT W8 8
        TEQ   W0 W8
        BC    F c_near0
        JMP   p_d_again
c_near0:
        LIT   W8 4
        TEQ   W0 W8
        BC    F c_near1
        JMP   p_bind_or_idle
c_near1:
        LIT   W8 5
        TEQ   W0 W8
        BC    F c_near2
        JMP   p_sent
c_near2:
        LIT   W8 6
        TEQ   W0 W8
        BC    F c_near3
        JMP   p_received
c_near3:
        LIT   W8 7
        TEQ   W0 W8
        BC    F c_near4
        JMP   p_switch
c_near4:
        LIT   W8 2
        TEQ   W0 W8
        BC    T p_sg_sent
        LIT   W8 3
        TEQ   W0 W8
        BC    T p_sg_received
        TZ    W0
        BC    T p_send_end
        TBIT  W11 0
        BC    F p_status
        COP   W2
        MOV   W4 W2
        CALL  p_delete_message
        ST    W8 4 S0 AP 13             ; the Interprocess Message of the context
        CALL  p_status_word
        PUT   W11 2
        END
p_status: CALL p_status_word
        PUT   W11 2
        END
p_send_end: CALL p_status_word
        PUT   W11 3
        END
; A surrogate is forwarded after a send that did not block and has a second port, and after a receive.
p_sg_sent: TBIT W1 15
        BC    F p_sg_end
        TBIT  W1 14
        BC    T p_sg_end
        JMP   p_sg_forward
p_sg_received: TBIT W11 0
        BC    F p_sg_end
p_sg_forward: TZ W2
        BC    T p_sg_end
        MOV   W6 W2
        LIT   W2 0
        RES   S9 W6 1 8 0
        JMP   p_forward
p_sg_end: CALL p_status_word
        END
p_status_word: ST W1 2 S4 DP 20
        WRS   W1 PRCS_STATUS
        RET

; W6 := AD of the current process carrier, S9 := the carrier. W1: process status without the two bits.
p_start: LD   W6 4 S5 AP 0
        RES   S9 W6 1 8 0
        LIT   W11 0
        RET
; S8 := the port of access selector W8, with the type right W9 (1 send, 2 receive, 3 send process). W7: its AD.
p_port: SEL   W7 W8 0
        WRS   W8 FAULT_SEL
        TBIT  W7 0
        FAULT F Access_Descriptor_Validity
        LIT   W10 1
        TEQ   W9 W10
        BC    F p_p_other
        TBIT  W7 1
        FAULT F 0x0206
        JMP   p_p_resolve
p_p_other: LIT W10 2
        TEQ   W9 W10
        BC    T p_p_receive
        TBIT  W7 3
        FAULT F 0x0206
        JMP   p_p_resolve
p_p_receive: TBIT W7 2
        FAULT F 0x0206
p_p_resolve: RES S8 W7 1 7 0
        LD    W1 2 S4 DP 20
        LIT16 W9 0xC000                 ; first port done, null surrogate destination
        BIC   W1 W9
        RET

; Object Locking of the port [p.10-63] by the processor.
p_lock: LD    W3 2 S5 DP 2
        LIT   W9 0xFF
        BIC   W3 W9
        LIT   W9 1
        OR    W3 W9
        LIT   W12 32
p_lock_try: LDL W9 2 S8 DP 0
        EXT   W15 W9 0 2
        TZ    W15
        BC    T p_lock_free
        STU   W9 2 S8 DP 0
        TZ    W12
        BC    F p_lock_on
        LIT   W15 2
        TEQ   W14 W15
        BC    F p_lock_fail
        LIT   W15 0
        ST    W15 2 S9 DP 0
p_lock_fail: FAULT AL Port_Lock
p_lock_on:
        LIT   W15 1
        SUB   W12 W15
        WAIT  75
        JMP   p_lock_try
p_lock_free: STU W3 2 S8 DP 0
        RET

p_done: LIT16 W8 0x8000                 ; first port done
        OR    W1 W8
        LIT   W11 1
        RET
; The current carrier is unlocked if this port is not the first, or there is no second.
p_release: LIT16 W8 0xC000
        AND   W8 W1
        TZ    W8
        BC    T p_released
        LIT   W8 0
        ST    W8 4 S9 AP 1              ; a released carrier names no port (B70)
        ST    W8 2 S9 DP 0
p_released: RET
; W8 := AD W4 as it is stored: with Delete Rights if it is valid.
p_delete_message: MOV W8 W4
        TBIT  W8 0
        BC    F p_deleted
        LIT   W9 0
        LITH  W9 1
        OR    W8 W9
p_deleted: RET

; Dequeue Carrier [p.10-90]: S9 := the carrier at the head of the queue of S8, W10 := its AD.
p_dequeue_carrier: LD W10 4 S8 AP 0
        RES   S9 W10 1 8 0
        LD    W8 4 S9 AP 0
        ST    W8 4 S8 AP 0
        TBIT  W8 0
        BC    T p_dq_more
        LIT   W9 0
        ST    W9 4 S8 AP 1
p_dq_more: LIT W9 0
        ST    W9 4 S9 AP 0
        ST    W9 4 S9 AP 1
        RET

; Enqueue Message [p.10-89]: W4 with queuing value W5. Entry n at 16 + 8n belongs to AD 2 + n (B9).
p_enqueue: LD W14 2 S8 DP 2
        EXT   W14 W14 0 2                   ; the discipline
        LD    W12 2 S8 DP 4             ; the free entry
        LDX   W8 2 S8 DP W12
        ST    W8 2 S8 DP 4
        COP   W4
        EXT   W13 W12 3 13
        CALL  p_delete_message
        STX   W8 4 S8 AP W13
        LIT   W13 0                     ; the entry before
        TZ    W14
        BC    F p_eq_ordered
        LD    W13 2 S8 DP 8
        LIT   W15 0
        JMP   p_eq_link
p_eq_ordered: LIT W8 2
        TLTU  W14 W8
        BC    T p_eq_search_from
        MOV   W4 W12                    ; the free entry
        CALL  p_age                     ; keeps W4 and W5
        MOV   W12 W4
        LIT   W13 0
p_eq_search_from: LD W15 2 S8 DP 6      ; the entry behind
        EXT   W9 W5 16 16               ; priority; delay ports have none
        LIT   W8 3
        TEQ   W14 W8
        BC    F p_eq_deadline
        LIT   W9 0
p_eq_deadline: EXT W10 W5 0 16          ; the deadline, signed
        TBIT  W10 15
        BC    F p_eq_start
        LITH  W10 0xFFFF
p_eq_start: LIT W5 0                    ; deadlines summed up to the entry behind
p_eq_search: TZ W15
        BC    T p_eq_link
        LIT   W8 0
        LIT   W4 3
        TEQ   W14 W4
        BC    T p_eq_other
        LIT   W4 4
        ADD   W4 W15
        LDX   W8 2 S8 DP W4
p_eq_other: TLTU W8 W9
        BC    F p_eq_not_higher
        CALL  p_eq_sum
        JMP   p_eq_link
p_eq_not_higher: TEQ W8 W9
        BC    F p_eq_advance
        LIT   W4 2
        TLTU  W14 W4
        BC    T p_eq_advance
        CALL  p_eq_sum
        MOV   W4 W10                    ; a shorter deadline goes in front
        SUB   W4 W8
        TBIT  W4 31
        BC    T p_eq_link
        JMP   p_eq_move
p_eq_advance: CALL p_eq_sum
p_eq_move: MOV W5 W8
        MOV   W13 W15
        LDX   W15 2 S8 DP W13
        JMP   p_eq_search
p_eq_link: STX W15 2 S8 DP W12
        MOV   W4 W13
        TZ    W4
        BC    F p_eq_behind
        LIT   W4 6
p_eq_behind: STX W12 2 S8 DP W4
        TZ    W15
        BC    F p_eq_between
        ST    W12 2 S8 DP 8
        JMP   p_eq_value
p_eq_between: LIT W4 2
        TLTU  W14 W4
        BC    T p_eq_value
        SUB   W8 W10                    ; the entry behind: relative to the new one
        LIT   W4 2
        ADD   W4 W15
        STX   W8 2 S8 DP W4
p_eq_value: TZ W14
        BC    T p_eq_done
        SUB   W10 W5
        EXT   W10 W10 0 16
        INS   W10 W9 16 16
        LIT   W4 2
        ADD   W4 W12
        STX   W10 4 S8 DP W4
p_eq_done: RET
; W8 := the sum of the deadlines up to and with the entry W15.
p_eq_sum: LIT W4 2
        ADD   W4 W15
        LDX   W8 2 S8 DP W4
        TBIT  W8 15
        BC    F p_eq_summed
        LITH  W8 0xFFFF
p_eq_summed: ADD W8 W5
        RET

; The deadline of the head entry goes down by the time since the last update (43202 ledger B82).
; W12 := that deadline, signed; 0 for an empty queue. Changes W8, W9, W13 and W15.
p_age:  LD    W8 2 S8 DP 6
        LIT   W12 0
        TZ    W8
        BC    T p_age_time
        RDS   W13 SYS_CLOCK
        LD    W15 2 S8 DP 10
        SUB   W13 W15
        EXT   W13 W13 0 16
        LIT   W9 2
        ADD   W9 W8
        LDX   W12 2 S8 DP W9
        TBIT  W12 15
        BC    F p_age_sub
        LITH  W12 0xFFFF
p_age_sub: SUB W12 W13
        LIT16 W15 0xC000                ; -16384: compared with the sign bits inverted
        LITH  W15 0x7FFF
        LIT   W13 0
        LITH  W13 0x8000
        XOR   W13 W12
        TLTU  W13 W15
        BC    F p_age_store
        LIT16 W12 0xC000
        LITH  W12 0xFFFF
p_age_store: STX W12 2 S8 DP W9
p_age_time: RDS W13 SYS_CLOCK
        ST    W13 2 S8 DP 10
        RET

; Dequeue Message [p.10-89]: W4 := the message at the head of the queue of S8, W9 := 1. A delay port
; whose head entry has time left gives none: W9 := 0. Changes W5, W8, W12 to W15.
p_dequeue: LD W14 2 S8 DP 2
        EXT   W14 W14 0 2
        LIT   W9 2
        TLTU  W14 W9
        BC    T p_dm_kind
        CALL  p_age
        LIT   W9 3
        TEQ   W14 W9
        BC    F p_dm_kind
        TBIT  W12 31
        BC    T p_dm_kind
        TZ    W12
        BC    T p_dm_kind
        LIT   W9 0
        RET
p_dm_kind: LD W12 2 S8 DP 6
        EXT   W13 W12 3 13
        LDX   W4 4 S8 AP W13
        LDX   W15 2 S8 DP W12
        ST    W15 2 S8 DP 6
        TZ    W15
        BC    F p_dm_more
        ST    W15 2 S8 DP 8
        JMP   p_dm_free
p_dm_more: LIT W9 2
        TLTU  W14 W9
        BC    T p_dm_free
        ADD   W9 W12                    ; the next entry is now relative to the one before this
        LDX   W8 2 S8 DP W9
        LIT   W9 2
        ADD   W9 W15
        LDX   W5 2 S8 DP W9
        ADD   W5 W8
        STX   W5 2 S8 DP W9
p_dm_free: LD W8 2 S8 DP 4
        STX   W8 2 S8 DP W12
        ST    W12 2 S8 DP 4
        LIT   W8 0
        STX   W8 4 S8 AP W13
        LIT   W9 1
        RET

; A Wake-Up IPC to the processor that the carrier S9 carries [pp.6-5, 9-33]. A locked or busy processor
; communication object gets none (B69). The message register is at interconnect address 2.
p_wake: LD    W8 4 S9 AP 8
        RES   S11 W8 1 16 0
        LD    W3 2 S5 DP 2
        LIT   W9 0xFF
        BIC   W3 W9
        LIT   W9 1
        OR    W3 W9
        LDL   W9 2 S11 DP 0
        EXT   W15 W9 0 2
        TZ    W15
        BC    T p_w_free
        STU   W9 2 S11 DP 0
        RET
p_w_free: STU W3 2 S11 DP 0
        LD    W8 2 S11 DP 4
        TZ    W8
        BC    F p_w_busy
        LD    W8 2 S11 DP 6
        ST    W8 2 S11 DP 4
        LIT   W8 0
        ST    W8 2 S11 DP 2
        LD    W8 2 S11 DP 8
        LIT   W9 2
        PHYSI S13 W9
        ST    W8 2 S13 ICT 0
p_w_busy: LIT W8 0
        ST    W8 2 S11 DP 0
        RET

; Enqueue Carrier [p.10-90] of the current carrier S9 of AD W6, at the tail of the port S8 of AD W7.
p_enqueue_carrier: LD W8 4 S8 AP 1
        TBIT  W8 0
        BC    F p_ec_first
        RES   S12 W8 1 8 0
        ST    W6 4 S12 AP 0
        JMP   p_ec_tail
p_ec_first: ST W6 4 S8 AP 0
p_ec_tail: ST W6 4 S8 AP 1
        ST    W7 4 S9 AP 1
        RET

        .entry SUR_SEND 10-97 read
        GET   W13 3                     ; second port, surrogate carrier
        CALL  p_start
        MOV   W8 W0
        LIT   W0 2
        LIT   W9 1
        CALL  p_port
        CALL  p_surrogate
        SEL   W4 W2 0                   ; the message
        WRS   W2 FAULT_SEL
        TBIT  W4 0
        FAULT F Access_Descriptor_Validity
        RES   S12 W4 0 0 0
        LVL   W9 S12
        LVL   W15 S8
        TLTU  W9 W15
        FAULT T Level
        MOV   W2 W8                     ; the carrier, to be forwarded
        CALL  p_surrogate_lock
        LD    W5 4 S9 DP 8              ; its second queuing value
        LIT   W14 2
        JMP   p_send

        .entry SUR_RECEIVE 10-98 read
        GET   W13 2
        CALL  p_start
        MOV   W8 W0
        LIT   W0 3
        LIT   W9 2
        CALL  p_port
        CALL  p_surrogate
        MOV   W2 W8
        CALL  p_surrogate_lock
        LIT   W14 2
        JMP   p_receive

; Surrogate Common [p.10-90], the checks (43202 ledger B74). W13: selectors. Leaves S9 the carrier, W8 its
; AD, W10 the AD of the second port.
p_surrogate: EXT W12 W13 16 16
        SEL   W8 W12 0
        WRS   W12 FAULT_SEL
        TBIT  W8 0
        FAULT F 0x0205                  ; surrogate carrier validity
        TBIT  W8 1
        FAULT F 0x0205                  ; surrogate carrier type rights
        CALL  base_of
        RES   S9 W8 1 8 0
        LD    W9 2 S9 DP 2
        EXT   W9 W9 0 2
        LIT   W10 2
        TEQ   W9 W10
        FAULT F 0x0205                  ; not a surrogate carrier
        EXT   W15 W13 0 16
        SEL   W10 W15 0
        TBIT  W10 0
        BC    F p_sg_level
        WRS   W15 FAULT_SEL
        TBIT  W10 1
        FAULT F 0x0207                  ; destination port type rights
        RES   S10 W10 1 7 0
        LVL   W9 S10
        LVL   W15 S8
        TEQ   W9 W15
        FAULT F Level
p_sg_level: WRS W12 FAULT_SEL
        LVL   W9 S9
        LVL   W15 S8
        TEQ   W9 W15
        FAULT F Level
        RET

; Surrogate Common, after the checks: lock the carrier and give it its second port. W6 := its AD (W2).
p_surrogate_lock: LIT W9 0
        WRS   W9 FAULT_SEL
        LD    W3 2 S5 DP 2
        LIT   W9 0xFF
        BIC   W3 W9
        LIT   W9 1
        OR    W3 W9
        LIT   W12 32
p_cl_try: LDL W9 2 S9 DP 0
        EXT   W15 W9 0 2
        TZ    W15
        BC    T p_cl_free
        STU   W9 2 S9 DP 0
        TZ    W12
        FAULT T Carrier_Lock
        LIT   W15 1
        SUB   W12 W15
        WAIT  75
        JMP   p_cl_try
p_cl_free: STU W3 2 S9 DP 0
        LD    W9 4 S9 AP 1              ; it names a port: it waits there
        TBIT  W9 0
        BC    F p_cl_alone
        LIT   W9 0
        ST    W9 2 S9 DP 0
        EXT   W12 W13 16 16
        WRS   W12 FAULT_SEL
        FAULT AL Carrier_Queued
p_cl_alone: TBIT W10 0
        BC    T p_cl_second
        LIT16 W9 0x4000                 ; null surrogate destination
        OR    W1 W9
p_cl_second: ST W10 4 S9 AP 2
        MOV   W6 W2
        RET

        .entry SEND 10-93 read
        GET   W2 2
        CALL  p_start
        MOV   W8 W0
        LIT   W0 5
        LIT   W9 1
        CALL  p_port
        SEL   W4 W2 0
        WRS   W2 FAULT_SEL
        TBIT  W4 0
        FAULT F Access_Descriptor_Validity
        RES   S10 W4 0 0 0
        LVL   W8 S10
        LVL   W9 S8
        TLTU  W8 W9
        FAULT T Level
        LIT   W8 0
        WRS   W8 FAULT_SEL
        LIT   W5 0
        LIT   W14 0
        JMP   p_send

        .entry RECEIVE 10-94 read
        GET   W0 1
        CALL  p_start
        MOV   W8 W0
        LIT   W0 6
        LIT   W9 2
        CALL  p_port
        LIT   W8 0
        WRS   W8 FAULT_SEL
        LIT   W14 0
        JMP   p_receive

        .entry SEND_PRCS 10-100 read
        GET   W0 1
        CALL  p_start
        MOV   W8 W0
        LIT   W0 7
        LIT   W9 3
        CALL  p_port
        LIT   W8 0
        WRS   W8 FAULT_SEL
        LIT16 W9 0xC000                 ; first port done, null surrogate destination
        OR    W1 W9
        ST    W8 4 S9 AP 2
        LD    W5 4 S9 DP 8
        LD    W4 4 S9 AP 4
        LIT   W14 0
        JMP   p_send

        .entry DELAY_PRCS 10-99 read
        GET   W5 1
        EXT   W8 W5 0 16
        TZ    W8
        FAULT T 0x0002                  ; the delay must be positive (43202 ledger B83)
        TBIT  W8 15
        FAULT T 0x0002
        CALL  p_start
        LD    W7 4 S9 AP 2
        LD    W1 2 S4 DP 20             ; its two port bits stay as they are (43202 ledger B83)
        LD    W8 2 S5 DP 2
        EXT   W8 W8 4 2                 ; the dispatching mode
        TZ    W8
        BC    F p_delay_other
        MOV   W12 W7
        LD    W7 4 S5 AP 7              ; normal mode: the delay port
        TBIT  W7 0
        BC    T p_delay_normal
        FAULT AL Access_Descriptor_Validity
p_delay_normal: RES S8 W7 1 7 0
        ST    W12 4 S9 AP 3             ; the second port is put aside
        EXT   W5 W5 0 16
        JMP   p_delay_send
p_delay_other: TBIT W7 0
        BC    T p_delay_second
        FAULT AL Access_Descriptor_Validity
p_delay_second: RES S8 W7 1 7 0
        LD    W5 4 S9 DP 8
p_delay_send: LIT W8 0
        ST    W8 4 S9 AP 2
        LD    W4 4 S9 AP 4
        LIT   W0 7                      ; then the process leaves the processor
        LIT   W11 0
        LIT   W14 0
        JMP   p_send
p_delay_go: LIT W0 7                    ; then the process leaves the processor
        LIT   W11 0
        LIT   W14 0
        TBIT  W7 0
        BC    T p_delay_port
        FAULT AL Access_Descriptor_Validity
p_delay_port: RES S8 W7 1 7 0
        JMP   p_send

; The service period has ended (43202 ledger B84): to the dispatching port, or after the last period to the
; scheduling port.
        .routine TIMEOUT 5-11
        LD    W8 2 S4 DP 16             ; Period Count
        TZ    W8
        BC    F p_to_more
        LD    W7 4 S4 AP 7
        JMP   p_to_go
p_to_more: LD W7 4 S4 AP 6
        LIT16 W9 0xFFFF
        TEQ   W8 W9
        BC    T p_to_go
        LIT   W9 1
        SUB   W8 W9
        ST    W8 2 S4 DP 16
p_to_go: CALL p_start
        LD    W1 2 S4 DP 20
        LIT16 W9 0xC000
        OR    W1 W9
        LIT   W8 0
        ST    W8 4 S9 AP 2
        LD    W5 4 S9 DP 8
        LD    W4 4 S9 AP 4
        JMP   p_delay_go

p_sent: TBIT  W11 0
        BC    F p_switch
        CALL  p_status_word
        END
p_received: TBIT W11 0
        BC    F p_receive_blocks
        COP   W2
        MOV   W4 W2
        CALL  p_delete_message
        ST    W8 4 S0 AP 13
        CALL  p_status_word
        END
p_receive_blocks: LIT W8 0x80           ; waiting for a message
        OR    W1 W8

; Suspension (43202 ledger B77). The context and process caches go to memory. Then S0 is empty, so that a
; fault in selection or binding cannot enter a handler: it stops the processor.
p_switch: FLUSH 4
        RDS   W8 CTX_STATUS
        ST    W8 2 S0 DP 0
        RDS   W8 SP
        ST    W8 2 S0 DP 2
        RDS   W8 DAI
        ST    W8 2 S0 DP 4
        RDS   W8 NEXT_IP
        ST    W8 2 S0 DP 6
        LIT   W8 1                      ; unbound
        OR    W1 W8
        ST    W1 2 S4 DP 20
        RDS   W9 PRCS_CLOCK             ; the time used of the service period
        LD    W8 4 S4 DP 22
        ADD   W8 W9
        ST    W8 4 S4 DP 22
        LIT   W8 0
        ST    W8 2 S4 DP 0
        ST    W8 4 S5 AP 0
        LIT   W9 5                      ; process suspension
        CALL  p_state
        CLR   S0

; Selection: the processor carrier takes the next process carrier from the dispatching port.
p_select: LD W8 2 S5 DP 2
        TBIT  W8 6
        BC    F p_d_running
        STOP                            ; stopped by IPC: stage 10
p_d_running: LD W8 4 S5 AP 7
        TBIT  W8 0
        BC    F p_d_carrier
        RES   S8 W8 1 7 0
        LD    W9 2 S8 DP 6
        TZ    W9
        BC    T p_d_carrier
; The delay port: the carriers whose delay has passed go on to the ports that they had put aside.
        LIT   W14 0
        CALL  p_lock
p_d_serve: CALL p_dequeue
        TZ    W9
        BC    T p_d_served
        MOV   W6 W4
        RES   S9 W6 1 8 0
        LD    W7 4 S9 AP 3
        LIT   W8 0
        ST    W8 4 S9 AP 3
        ST    W7 4 S9 AP 2
        ST    W8 2 S8 DP 0
        LIT16 W1 0x8000
        LIT   W0 8
        LIT   W11 0
        JMP   p_forward
p_d_again: LD W8 4 S5 AP 7
        RES   S8 W8 1 7 0
        LIT   W14 0
        CALL  p_lock
        LD    W9 2 S8 DP 6
        TZ    W9
        BC    F p_d_serve
p_d_served: LIT W8 0
        ST    W8 2 S8 DP 0
p_d_carrier: LD W6 4 S5 AP 4
        LD    W7 4 S5 AP 5
        TBIT  W6 0
        BC    T c_near5
        JMP   p_idle
c_near5:
        TBIT  W7 0
        BC    T c_near6
        JMP   p_idle
c_near6:
        RES   S9 W6 1 8 0
        LD    W8 2 S9 DP 2
        EXT   W9 W8 0 2
        TZ    W9
        BC    T p_d_processor
        STOP
p_d_processor: TBIT W8 2
        BC    T p_bind
        LD    W9 4 S9 AP 1
        TBIT  W9 0
        BC    F c_near7
        JMP   p_idle
c_near7:
        RES   S8 W7 1 7 0
        LIT   W0 4
        LIT   W1 0
        LIT   W11 0
        LIT   W14 0
        JMP   p_receive
p_bind_or_idle: TBIT W11 0
        BC    T near8
        JMP   p_idle
near8:

; Binding. W3: AD of the processor carrier, W2: of the process carrier that it has taken.
p_bind: LD    W3 4 S5 AP 4
        RES   S9 W3 1 8 0
        LD    W2 4 S9 AP 6
        RES   S9 W2 1 8 0
        LD    W8 2 S9 DP 2
        EXT   W8 W8 0 2
        LIT   W9 1
        TEQ   W8 W9
        BC    T p_b_process
        STOP
p_b_process: LD W8 4 S9 AP 7
        RES   S4 W8 1 5 0
        LD    W8 2 S5 DP 2
        LIT   W9 0xFF
        BIC   W8 W9
        LIT   W9 1
        OR    W8 W9
        LD    W9 2 S4 DP 0
        TEQ   W9 W8
        BC    T p_b_locked
        LIT   W12 32
p_b_try: LDL  W9 2 S4 DP 0
        EXT   W15 W9 0 2
        TZ    W15
        BC    T p_b_free
        STU   W9 2 S4 DP 0
        TZ    W12
        BC    F p_b_again
        STOP                            ; process lock fault: processor level
p_b_again: LIT W15 1
        SUB   W12 W15
        WAIT  75
        JMP   p_b_try
p_b_free: STU W8 2 S4 DP 0
p_b_locked: LD W1 2 S4 DP 20
        LD    W7 4 S4 AP 3
        RES   S11 W7 1 4 0
        LD    W10 4 S9 AP 3             ; the saved second port
        LIT   W13 0                     ; 1: the second port is restored
        TBIT  W1 1
        BC    F p_b_unfaulted
        LIT   W13 1
p_b_unfaulted: TBIT W10 0
        BC    F p_b_saved
        LIT   W13 1
p_b_saved: LD W8 2 S9 DP 16             ; Process Fault Restart Area [p.9-58]
        TBIT  W8 0
        BC    F p_b_norestart
        MOV   W1 W8
        LD    W9 2 S9 DP 18
        ST    W9 2 S11 DP 2
        LD    W9 2 S9 DP 20
        ST    W9 2 S11 DP 4
        LD    W9 2 S9 DP 22
        ST    W9 2 S11 DP 6
        LIT   W9 1
        BIC   W8 W9
        ST    W8 2 S9 DP 16
p_b_norestart: TBIT W1 7
        BC    F p_b_status
        LD    W8 2 S9 DP 2
        TBIT  W8 2
        BC    T p_b_message
        STOP
p_b_message: LD W4 4 S9 AP 6           ; the message that the process waited for
        COP   W4
        CALL  p_delete_message
        ST    W8 4 S11 AP 13
        LIT   W8 0
        ST    W8 4 S9 AP 6
        LD    W8 2 S9 DP 2
        LIT   W9 4
        BIC   W8 W9
        ST    W8 2 S9 DP 2
p_b_status: LIT W9 0x81                 ; waiting, unbound
        BIC   W1 W9
        ST    W1 2 S4 DP 20
        WRS   W1 PRCS_STATUS
        TBIT  W13 0
        BC    F p_b_default
        LD    W8 4 S9 AP 3
        ST    W8 4 S9 AP 2
        LIT   W8 0
        ST    W8 4 S9 AP 3
        JMP   p_b_carrier
p_b_default: LD W8 4 S4 AP 6            ; the dispatching port
        ST    W8 4 S9 AP 2
p_b_carrier: RES S13 W3 1 8 0
        LIT   W8 0
        ST    W8 4 S13 AP 6
        LD    W8 2 S13 DP 2
        LIT   W9 4
        BIC   W8 W9
        ST    W8 2 S13 DP 2
        ST    W2 4 S5 AP 0
        LD    W8 2 S4 DP 18             ; the service period begins
        WRS   W8 PRCS_CLOCK
        LIT   W9 4                      ; process execution
        CALL  p_state

; The context of the process: its domain, instruction object and environments, then as at a RETURN.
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
        BC    T p_b_inside
        STOP
p_b_inside: LD W8 4 S11 AP 5
        CLR   S12
        TBIT  W8 0
        BC    F p_b_env2
        RES   S12 W8 0 0 0
p_b_env2: LD  W8 4 S11 AP 6
        CLR   S13
        TBIT  W8 0
        BC    F p_b_env3
        RES   S13 W8 0 0 0
p_b_env3: LD  W8 4 S11 AP 7
        CLR   S14
        TBIT  W8 0
        BC    F p_b_enter
        RES   S14 W8 0 0 0
p_b_enter: MOV W10 W4
        CALL  trace_right
        MOVS  S1 S12
        MOVS  S2 S13
        MOVS  S3 S14
        WRS   W5 CTX_STATUS
        EXT   W5 W5 16 16
        EXT   W13 W6 0 16
        EXT   W6 W6 16 16
        CALL  registers
        END

p_idle: LIT   W9 1
        CALL  p_state
        WAIT  0                         ; nothing to run: until the system clock advances
        JMP   p_select

; Processor state W9 [p.9-31].
p_state: LD   W8 2 S5 DP 2
        INS   W8 W9 0 4
        ST    W8 2 S5 DP 2
        RET
