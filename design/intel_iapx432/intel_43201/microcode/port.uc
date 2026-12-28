; The conditional and surrogate port operators with the port sub-operators [171860-004 pp.9-50 to 9-58, 10-89
; to 10-98]. Deadline and delay ports need the processor clock of stage 10 and stop the processor.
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
        LIT   W8 3                      ; empty: whoever waits is a receiver (43202 ledger B69)
        TEQ   W0 W8
        BC    F p_r_empty
        LD    W8 2 S9 DP 2              ; the surrogate waits
        LIT   W9 12
        BIC   W8 W9
        ST    W8 2 S9 DP 2
        CALL  p_enqueue_carrier
p_r_empty: LIT W8 0
        ST    W8 2 S8 DP 0
        JMP   p_finish
p_r_message: CALL p_dequeue
        LIT   W9 1
        TEQ   W0 W9
        BC    F p_r_keep
        MOV   W2 W4                     ; for the context of a conditional receive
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

p_finish: LIT W8 2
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
; S8 := the port of access selector W8, with the type right W9 (1 send, 2 receive). W7: its AD.
p_port: SEL   W7 W8 0
        WRS   W8 FAULT_SEL
        TBIT  W7 0
        FAULT F Access_Descriptor_Validity
        LIT   W10 1
        TEQ   W9 W10
        BC    F p_p_receive
        TBIT  W7 1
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
p_enqueue: LD W8 2 S8 DP 2
        EXT   W8 W8 0 2
        LIT   W9 2
        TLTU  W8 W9
        BC    T p_eq_kind
        STOP
p_eq_kind: MOV W14 W8                  ; the discipline
        LD    W12 2 S8 DP 4             ; the free entry
        LDX   W8 2 S8 DP W12
        ST    W8 2 S8 DP 4
        COP   W4
        EXT   W13 W12 3 13
        CALL  p_delete_message
        STX   W8 4 S8 AP W13
        LIT   W13 0                     ; the entry before
        LD    W15 2 S8 DP 6             ; the entry behind
        TZ    W14
        BC    F p_eq_priority
        LD    W13 2 S8 DP 8
        LIT   W15 0
        JMP   p_eq_link
p_eq_priority: EXT W9 W5 16 16
p_eq_search: TZ W15
        BC    T p_eq_value
        MOV   W8 W15
        LIT   W10 4
        ADD   W8 W10
        LDX   W8 2 S8 DP W8
        TLTU  W8 W9
        BC    T p_eq_value
        MOV   W13 W15
        LDX   W15 2 S8 DP W13
        JMP   p_eq_search
p_eq_value: MOV W8 W12
        LIT   W10 2
        ADD   W8 W10
        STX   W5 4 S8 DP W8
p_eq_link: STX W15 2 S8 DP W12
        TZ    W13
        BC    F p_eq_behind
        LIT   W13 6
p_eq_behind: STX W12 2 S8 DP W13
        TZ    W15
        BC    F p_eq_done
        ST    W12 2 S8 DP 8
p_eq_done: RET

; Dequeue Message [p.10-89]: W4 := the message at the head of the queue of S8.
p_dequeue: LD W8 2 S8 DP 2
        EXT   W8 W8 0 2
        LIT   W9 2
        TLTU  W8 W9
        BC    T p_dm_kind
        STOP
p_dm_kind: LD W12 2 S8 DP 6
        EXT   W13 W12 3 13
        LDX   W4 4 S8 AP W13
        LDX   W15 2 S8 DP W12
        ST    W15 2 S8 DP 6
        TZ    W15
        BC    F p_dm_more
        ST    W15 2 S8 DP 8
p_dm_more: LD W8 2 S8 DP 4
        STX   W8 2 S8 DP W12
        ST    W12 2 S8 DP 4
        LIT   W8 0
        STX   W8 4 S8 AP W13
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
