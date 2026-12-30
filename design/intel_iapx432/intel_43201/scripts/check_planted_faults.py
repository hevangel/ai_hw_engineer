#!/usr/bin/env python3
"""Plant faults in a copy of the RTL and microprogram, one at a time, and run the program test on each.

check_planted_faults.py [part of a name ...]     all: several minutes on four CPUs. Not part of run_all.sh.
The repository is not changed. The unmodified copy ("control") must pass and every fault must be found, except those
in ELSEWHERE, which the address unit test or the sequencer proof finds. Add the faults of each new stage to the list.
"""
import concurrent.futures as cf
import glob
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
q, e = "intel_43201/src/intel_43201_sequencer.sv", "intel_43202/src/intel_43202_execute.sv"
c, a = "intel_43202/src/intel_43202_context.sv", "intel_43202/src/intel_43202_address.sv"
o, x = "intel_43201/microcode/object.uc", "intel_43201/microcode/context.uc"
g = "intel_43201/microcode/storage.uc"
r = "intel_43201/microcode/create.uc"
z = "intel_43201/microcode/process.uc"
v = "intel_43201/microcode/port.uc"
ELSEWHERE = {"entry last byte", "undecoded operator"}
# name, file, text, text of the faulty version
M = [
    ('control',q,'',''),
    ('copied after store left out',o,"copy:   COP   W8  ","copy:   NOP       "),
    ('unchecked copy',o,"        TBIT  W8 17\n        BC    T old_ad ","        TBIT  W8 18\n        BC    T old_ad "),
    ('level >=',o,"        TLTU  W11 W10\n        FAULT T Level","        TLTU  W10 W11\n        FAULT F Level"),
    ('delete right of old AD',o,"        TBIT  W9 16\n        FAULT F Dest","        TBIT  W9 17\n        FAULT F Dest"),
    ('delete right not set',o,"        OR    W8 W12\n",""),
    ('restrict without delete',o,"        TBIT  W8 16\n        BC    F no_change\n",""),
    ('restrict mask',o,"        LIT   W9 14                     ; type","        LIT   W9 15                     ; type"),
    ('amplify right of TCO',o,"        TBIT  W9 2\n        WRS   W0","        TBIT  W9 1\n        WRS   W0"),
    ('amplify place',o,"        WRS   W0 FAULT_SEL\n        FAULT F TCO","        FAULT F TCO"),
    ('amplify type byte',o,"        EXT   W10 W6 8 8","        EXT   W10 W6 8 5"),
    ('amplify race',o,"        TEQ   W9 W7\n        BC    F race\n","        TEQ   W9 W9\n        BC    F race\n"),
    ('amplify race store',o,"race:   STU   W9","race:   STU   W7"),
    ('dynamic valid bit',o,"        LIT16 W10 0xFFF1                ; both","        LIT16 W10 0xFFF0                ; both"),
    ('generic',o,"        EXT   W9 W9 0 5  ","        EXT   W9 W9 0 8  "),
    ('refinement index',o,"        EXT   W15 W9 4 12\n        INS   W8 W15 4 12\n","" ),
    ('eql rights',o,"        LIT16 W10 0xFFF1                ; a valid","        LIT16 W10 0xFFFF                ; a valid"),
    ('inspect length',o,"        LIT   W13 20","        LIT   W13 16"),
    ('inspect right',o,"        TBIT  W11 19","        TBIT  W11 18"),
    ('inspect OD valid',o,"        TBIT  W9 2\n        FAULT F Acc","        TBIT  W9 0\n        FAULT F Acc"),
    ('enter base level',x,"        LVLB  W10 S9","        LVL   W10 S9"),
    ('enter null level',x,"        LIT16 W10 0xFFFF                ; no env","        LIT   W10 0                     ; no env"),
    ('enter 3 register',x,"        MOVS  S3 S9\n","        MOVS  S2 S9\n"),
    ('mode to memory only',x,"        WRS   W0 CTX_STATUS\n",""),
    ('adj_sp limit',x,"        TLTU  W9 W0\n        FAULT T 0x7880\n",""),
    ('adj_sp spill',x,"        FLUSH 4                         ; the register","        NOP                             ; the register"),
    ('adj_sp sign',x,"        LITH  W0 0xFFFF\n","        LITH  W0 0x7FFF\n"),
    ('call rights',x,"        TBIT  W4 1\n        FAULT F Instr","        TBIT  W4 2\n        FAULT F Instr"),
    ('call header size',x,"        LIT   W9 8\n        DLEN","        LIT   W9 7\n        DLEN"),
    ('call data minimum',x,"        LIT   W10 15\n","        LIT   W10 14\n"),
    ('call access minimum',x,"        LIT   W10 63\n","        LIT   W10 62\n"),
    ('call offset',x,"        ADD   W10 W14\n        EXT   W13","        EXT   W13"),
    ('call write right',x,"        INS   W8 W9 19 1  ","        INS   W8 W9 18 1  "),
    ('call flush',x,"        FLUSH 1                         ; an operand","        NOP                             ; an operand"),
    ('call spill',x,"        FLUSH 4\n        ODR   S10 W7","        ODR   S10 W7"),
    ('call last bytes',x,"zero_1: TLTU  W1 W14","zero_1: TLTU  W14 W1"),
    ('call ADs',x,"null_ad: STX  W15 4 S11 AP W14","null_ad: STX  W15 4 S11 AP W9"),
    ('call saved IP',x,"        RDS   W3 NEXT_IP","        RDS   W3 IP"),
    ('call env 2 left',x,"        CLR   S2\n",""),
    ('call level',x,"        ADD   W12 W9\n",""),
    ('call trace right',x,"        MOV   W10 W4\n        CALL  trace_right\n        MOVS  S1 S8","        MOVS  S1 S8"),
    ('ret level',x,"        SUB   W14 W8\n        ST    W14","        ST    W14"),
    ('ret right',x,"        TBIT  W7 1\n","        TBIT  W7 2\n"),
    ('ret environments',x,"        MOVS  S2 S13\n","        MOVS  S2 S12\n"),
    ('ret prefix',x,"        LIT   W8 8                      ; prefix","        LIT   W8 0                      ; prefix"),
    ('ret dirty',x,"        LIT   W8 2\n        OR    W9 W8","        LIT   W8 1\n        OR    W9 W8"),
    ('ret unlock',x,"        LIT   W8 0\n        ST    W8 2 S15 DP 0\n",""),
    ('ret free index',x,"        INS   W12 W14 20 12","        INS   W12 W14 16 12"),
    ('ret header',x,"        FAULT F 0x0044\n",""),
    ('ret tries',x,"        LIT   W0 32\n","        LIT   W0 31\n"),
    ('ret trace',x,"        RDS   W8 QUIET\n","        LIT   W8 0\n"),
    ('ret flush',x,"        FLUSH 1                         ; the storage","        NOP                             ; the storage"),
    ('ret trace code',x,"        LIT   W7 3\n","        LIT   W7 2\n"),
    ('last fault place stays',e,"if (faulting_q && !end_now && !set_ip) begin","if (faulting_q) begin"),
    ('LITH',e,"word_q[0] ? {ui_i,","1'b0 ? {ui_i,"),
    ('wait',e,"{ui_i[7:0], 2'b00}","{2'b00, ui_i[7:0]}"),
    ('quiet',e,"quiet_q <= ui_i[0];","quiet_q <= 1'b0;"),
    ('half',e,"adr_half   = word_q[10];","adr_half   = 1'b0;"),
    ('entry last byte',a,"op_q == OpEntry ? 4'hF : 4'h9","4'h9"),
    ('entry beyond memory',a,"(op_q == OpCopied || op_q == OpEntry)","(op_q == OpCopied)"),
    ('move without object',a,"                if (!s_valid) valid_q[reg_q] <= 1'b0;\n",""),
    ('base level',a,"part_q == 2'd1 ? {64'd0, s.base_level}","part_q == 2'd1 ? {64'd0, s.level}"),
    ('move marks',a,"built_altered_q  <= altered_q[s_no];","built_altered_q  <= 1'b1;"),
    ('jump of a new IP',c,"jumped_q <= set_flow_i;","jumped_q <= 1'b0;"),
    ('spill empty',c,"if (op_q == OpSpill) begin","if (1'b0) begin"),
    ('undecoded operator',q,"undecoded ? 8'd0 : operator_i","operator_i"),
    ('lock read right',g,"        TBIT  W8 18\n","        TBIT  W8 17\n"),
    ('lock write right',g,"        TBIT  W8 19\n        FAULT F Source","        TBIT  W8 18\n        FAULT F Source"),
    ('lock kind',g,"        LIT   W6 2\n","        LIT   W6 3\n"),
    ('lock free test',g,"        EXT   W9 W6 0 2\n","        EXT   W9 W6 0 1\n"),
    ('lock tries',g,"        LIT   W7 32  ","        LIT   W7 31  "),
    ('lock pause',g,"        WAIT  75  ","        WAIT  60  "),
    ('lock taken value',g,"        STUX  W6 2 S8 DP W2             ; as it was","        STUX  W5 2 S8 DP W2             ; as it was"),
    ('unlock compare',g,"        TEQ   W6 W5\n","        TEQ   W6 W6\n"),
    ('ict value',g,"        STX   W4 2 S8 ICT W2","        STX   W2 2 S8 ICT W2"),
    ('ict place',g,"        LDX   W4 2 S8 ICT W2","        LDX   W4 2 S8 ICT W4"),
    ('ict of any object',e,"step[Resolve] && ext_q[8]","1'b0"),
    ('block units',g,"EXT  W11 W4 3 8","EXT  W11 W4 3 7"),
    ('block 64K',g,"        LITH  W6 1  ","        LITH  W6 2  "),
    ('block source right',g,"        TBIT  W9 18\n","        TBIT  W9 19\n"),
    ('block target right',g,"        TBIT  W8 19\n        FAULT F 0x60E0","        TBIT  W8 18\n        FAULT F 0x60E0"),
    ('block room',g,"        TLTU  W6 W5\n        FAULT T 0x6080\n",""),
    ('block direction',g,"        SUB   W15 W7\n","        ADD   W15 W7\n"),
    ('block selector',g,"blk_unit: WRS  W14 MEM_SEL","blk_unit: WRS  W12 MEM_SEL"),
    ('room of the old value',g,"        ADD   W5 W8\n","        MOV   W5 W8\n"),
    ('add without first half',g,"        GETL  W6 2\n        MOV   W7 W6\n        ADD   W7 W0\n        PUTU  W7 2\n        PUSH  W6 2","        GET   W6 2\n        MOV   W7 W6\n        ADD   W7 W0\n        PUT   W7 2\n        PUSH  W6 2"),
    ('add pushes new',g,"        PUTU  W7 2\n        PUSH  W6 4","        PUTU  W7 2\n        PUSH  W7 4"),
    ('insert old value',e,"if (half_q) r_q <= value; ","if (1'b0) r_q <= value;    "),
    ('push register',e,"w_q[push_q ? word_q[7:4] : word_q[3:0]]","w_q[word_q[3:0]]"),
    ('memory selector stays',e,"quiet_q <= ui_i[0];\n                            mem_sel_q <= 16'd0;","quiet_q <= ui_i[0];"),
    ('create SRO rights',r,'        TBIT  W8 1\n        FAULT F SRO','        TBIT  W8 2\n        FAULT F SRO'),
    ('create TCO right',r,'        TBIT  W8 1\n        FAULT F TCO','        TBIT  W8 3\n        FAULT F TCO'),
    ('refine TCO right',r,'        TBIT  W8 3\n        FAULT F TCO','        TBIT  W8 1\n        FAULT F TCO'),
    ('create header kind',r,'        LIT   W15 36 ','        LIT   W15 4  '),
    ('create end index',r,'        EXT   W9 W9 4 12\n        TLTU  W14 W9','        EXT   W9 W9 5 12\n        TLTU  W14 W9'),
    ('create unchecked copy',r,'        INS   W3 W9 17 1 ','        INS   W3 W9 18 1 '),
    ('create free entry',r,'        EXT   W9 W9 0 5\n        TZ    W9\n        BC    T od_done','        EXT   W9 W9 0 2\n        TZ    W9\n        BC    T od_done'),
    ('create level of target',r,'        TLTU  W15 W5\n        FAULT T Level','        TLTU  W5 W15\n        FAULT T Level'),
    ('create delete right',r,'        TBIT  W8 16\n        FAULT F Destination','        TBIT  W8 17\n        FAULT F Destination'),
    ('create claim size',r,'        TLTU  W8 W10\n        BC    F','        TLTU  W10 W8\n        BC    T'),
    ('create fit',r,'        TLTU  W8 W10\n        BC    F near','        TLTU  W10 W8\n        BC    T near'),
    ('create clear limit',r,'        LIT16 W8 2312 ','        LIT16 W8 2320 '),
    ('create block limit',r,'        LITH  W8 0x100\n','        LITH  W8 0x200\n'),
    ('create stack place',r,'        MOV   W14 W15\n        SUB   W14 W10','        MOV   W14 W15'),
    ('create free list',r,'        EXT   W15 W8 20 12              ; the free','        EXT   W15 W8 16 12              ; the free'),
    ('create claim left',r,'        SUB   W8 W10\n        STU   W8 4 S14','        STU   W8 4 S14'),
    ('create current block',r,'block_done: ST W12 2 S15 DP 4','block_done: ST W11 2 S15 DP 4'),
    ('create prefix',r,'        ST    W3 4 S13 DP 0 ','        ST    W1 4 S13 DP 0 '),
    ('create clear start',r,'        LIT   W9 8\n        ADD   W9 W14','        LIT   W9 16\n        ADD   W9 W14'),
    ('create flags',r,'        LIT   W15 0xD7','        LIT   W15 0x97'),
    ('create copied',r,'        LIT16 W9 0x100                  ; Copied','        LIT16 W9 0x000                  ; Copied'),
    ('create completed',r,'        OR    W7 W12\n',''),
    ('create top of storage',r,'        ST    W8 4 S0 AP 11\n',''),
    ('create top of descriptors',r,'        ST    W8 4 S0 AP 10\nrfn_made','rfn_made'),
    ('create flush',r,'made:   FLUSH 1','made:   NOP    '),
    ('create fault area',r,'        ST    W9 2 S4 DP 12\n',''),
    ('create type copied',r,'        COP   W7\n',''),
    ('rfn source copied',r,'        COP   W8\n        MOV   W7 W8','        MOV   W7 W8'),
    ('rfn source kind',r,'        LIT   W9 6                      ; a storage','        LIT   W9 2                      ; a storage'),
    ('rfn type',r,'        TEQ   W9 W15\n        FAULT F Type','        TEQ   W9 W9\n        FAULT F Type'),
    ('rfn offset multiple',r,'new_ap: EXT   W8 W11 0 2','new_ap: EXT   W8 W11 0 1'),
    ('rfn data overflow',r,'        TLTU  W12 W8\n        FAULT T Refinement','        TLTU  W8 W12\n        FAULT T Refinement'),
    ('rfn data offset',r,'        ADD   W8 W10\n        LIT   W13 0','        LIT   W13 0'),
    ('rfn access offset',r,'        ADD   W8 W11\n        LIT   W11 0','        LIT   W11 0'),
    ('rfn rights',r,'        LITH  W9 12\n','        LITH  W9 8\n'),
    ('get of 8 bytes',e,"step[Fetch] && length_q == 3'd3","step[Fetch] && length_q == 3'd4"),
    ('mode right',z,'        TBIT  W8 1\n','        TBIT  W8 2\n'),
    ('mode object kind',z,'mode_kind: RES S8 W8 1 5 0','mode_kind: RES S8 W8 0 5 0'),
    ('mode current process',z,'        AND   W9 W10\n        TZ    W9\n        FAULT F 0x0208','        AND   W9 W9\n        TZ    W10\n        FAULT T 0x0208'),
    ('mode kept bits',z,'        LIT   W10 0x43 ','        LIT   W10 0x42 '),
    ('mode new bits',z,'        BIC   W2 W10\n',''),
    ('clock field',z,'        LD    W8 4 S4 DP 22','        LD    W8 4 S4 DP 20'),
    ('port send right',v,'        TBIT  W7 1\n        FAULT F 0x0206','        TBIT  W7 2\n        FAULT F 0x0206'),
    ('port receive right',v,'p_p_receive: TBIT W7 2','p_p_receive: TBIT W7 1'),
    ('port status bits',v,'        LIT16 W9 0xC000                 ; first port done, null','        LIT16 W9 0x8000                 ; first port done, null'),
    ('port level',v,'        TLTU  W8 W9\n        FAULT T Level','        TLTU  W9 W8\n        FAULT T Level'),
    ('port lock tries',v,'        LIT   W12 32\np_lock_try','        LIT   W12 31\np_lock_try'),
    ('port lock word',v,'        BIC   W3 W9\n        LIT   W9 1\n        OR    W3 W9\n        LIT   W12','        BIC   W3 W9\n        LIT   W9 2\n        OR    W3 W9\n        LIT   W12'),
    ('port waiter ignored',v,'        TBIT  W10 0\n        BC    F p_s_queue','        TBIT  W10 0\n        BC    T p_s_queue'),
    ('port received bits',v,'        LIT   W9 12                     ; message received, unblocked\n        OR    W8 W9\n        ST    W8 2 S9 DP 2\n        CALL  p_done','        LIT   W9 4                      ; message received, unblocked\n        OR    W8 W9\n        ST    W8 2 S9 DP 2\n        CALL  p_done'),
    ('port processor carrier',v,'        EXT   W8 W8 0 2\n        MOV   W6 W10','        EXT   W8 W8 1 1\n        MOV   W6 W10'),
    ('port blocked bit',v,'        LIT   W9 8                      ; unblocked','        LIT   W9 4                      ; unblocked'),
    ('port blocked value',v,'        ST    W5 4 S9 DP 4','        ST    W4 4 S9 DP 4'),
    ('port tail link',v,'        ST    W6 4 S12 AP 0\n',''),
    ('port queued port',v,'        ST    W7 4 S9 AP 1\n        RET','        RET'),
    ('port second cleared',v,'        ST    W8 4 S9 AP 2\n        LD    W4 4 S9 AP 4','        LD    W4 4 S9 AP 4'),
    ('port forward value',v,'        LD    W5 4 S9 DP 8','        LD    W5 4 S9 DP 4'),
    ('port forward unlock',v,'        BC    T p_f_port\n        LIT   W8 0\n        ST    W8 2 S9 DP 0\n','        BC    T p_f_port\n        LIT   W8 0\n'),
    ('port release',v,'p_release: LIT16 W8 0xC000','p_release: LIT16 W8 0x0000'),
    ('port delete right',v,'        LITH  W9 1\n        OR    W8 W9\np_deleted','        LITH  W9 0\n        OR    W8 W9\np_deleted'),
    ('port copied',v,'        COP   W4\n        CALL  p_delete_message\n        ST    W8 4 S9 AP 6','        CALL  p_delete_message\n        ST    W8 4 S9 AP 6'),
    ('port dequeue tail',v,'        BC    T p_dq_more\n        LIT   W9 0\n        ST    W9 4 S8 AP 1\n','        BC    T p_dq_more\n'),
    ('port dequeue next',v,'        ST    W9 4 S9 AP 0\n',''),
    ('port priority order',v,'p_eq_other: TLTU W8 W9','p_eq_other: TLTU W9 W8'),
    ('port fifo tail',v,'        LD    W13 2 S8 DP 8\n','        LD    W13 2 S8 DP 6\n'),
    ('port queue tail',v,'        ST    W12 2 S8 DP 8\n        JMP   p_eq_value','        JMP   p_eq_value'),
    ('port free list',v,'        ST    W8 2 S8 DP 4\n        COP   W4','        COP   W4'),
    ('port dequeue empties',v,'        BC    F p_dm_more\n        ST    W15 2 S8 DP 8\n','        BC    F p_dm_more\n'),
    ('port entry freed',v,'        STX   W8 4 S8 AP W13\n        LIT   W9 1\n        RET','        LIT   W9 1\n        RET'),
    ('port wake busy',v,'        TZ    W8\n        BC    F p_w_busy','        TZ    W8\n        BC    T p_w_busy'),
    ('port wake count',v,'        LD    W8 2 S11 DP 6\n','        LD    W8 2 S11 DP 4\n'),
    ('port wake code',v,'        ST    W8 2 S11 DP 2\n',''),
    ('port wake address',v,'        LIT   W9 2\n        PHYSI','        LIT   W9 4\n        PHYSI'),
    ('port context message',v,'        ST    W8 4 S0 AP 13             ; the Interprocess','        ST    W8 4 S0 AP 12             ; the Interprocess'),
    ('port sender released',v,'        ST    W8 4 S9 AP 5\n        ST    W8 2 S8 DP 0','        ST    W8 2 S8 DP 0'),
    ('interconnect register',a,"built_q.ict           <= ict_i;","built_q.ict           <= 1'b0;"),
    ('surrogate right',v,'        TBIT  W8 1\n        FAULT F 0x0205                  ; surrogate carrier type','        TBIT  W8 2\n        FAULT F 0x0205                  ; surrogate carrier type'),
    ('surrogate carrier type',v,'        LIT   W10 2\n        TEQ   W9 W10\n        FAULT F 0x0205','        LIT   W10 1\n        TEQ   W9 W10\n        FAULT F 0x0205'),
    ('surrogate second right',v,'        TBIT  W10 1\n        FAULT F 0x0207','        TBIT  W10 2\n        FAULT F 0x0207'),
    ('surrogate second level',v,'        LVL   W9 S10\n        LVL   W15 S8\n        TEQ   W9 W15','        LVL   W9 S10\n        LVL   W15 S8\n        TEQ   W9 W9'),
    ('surrogate level',v,'        LVL   W9 S9\n        LVL   W15 S8\n        TEQ   W9 W15','        LVL   W9 S9\n        LVL   W15 S8\n        TEQ   W9 W9'),
    ('surrogate lock tries',v,'        LIT   W12 32\np_cl_try','        LIT   W12 31\np_cl_try'),
    ('surrogate queued',v,'        TBIT  W9 0\n        BC    F p_cl_alone','        TBIT  W9 1\n        BC    F p_cl_alone'),
    ('surrogate null second',v,'        LIT16 W9 0x4000                 ; null','        LIT16 W9 0x2000                 ; null'),
    ('surrogate second stored',v,'p_cl_second: ST W10 4 S9 AP 2','p_cl_second: ST W8 4 S9 AP 2'),
    ('surrogate send value',v,'        LD    W5 4 S9 DP 8              ; its second','        LD    W5 4 S9 DP 4              ; its second'),
    ('surrogate forward after send',v,'        TBIT  W1 14\n        BC    T p_sg_end','        TBIT  W1 13\n        BC    T p_sg_end'),
    ('surrogate forward after receive',v,'p_sg_received: TBIT W11 0','p_sg_received: TBIT W11 1'),
    ('surrogate waits bits',v,'        LIT   W9 12\n        BIC   W8 W9','        LIT   W9 4\n        BIC   W8 W9'),
    ('surrogate released by port lock',v,'        ST    W15 2 S9 DP 0\np_lock_fail','p_lock_fail'),
    ('released carrier port',v,'        ST    W8 4 S9 AP 1              ; a released','        NOP                             ; a released'),
    ('switch: send process right',v,'        TBIT  W7 3\n','        TBIT  W7 2\n'),
    ('switch: send level',v,'        TLTU  W8 W9\n        FAULT T Level\n        LIT   W8 0\n        WRS   W8 FAULT_SEL\n        LIT   W5 0\n        LIT   W14 0\n        JMP   p_send\n\n        .entry RECEIVE','        TLTU  W9 W8\n        FAULT T Level\n        LIT   W8 0\n        WRS   W8 FAULT_SEL\n        LIT   W5 0\n        LIT   W14 0\n        JMP   p_send\n\n        .entry RECEIVE'),
    ('switch: send process flags',v,'        LIT16 W9 0xC000                 ; first port done, null surrogate destination\n        OR    W1 W9\n        ST    W8 4 S9 AP 2\n        LD    W5','        LIT16 W9 0x8000                 ; first port done, null surrogate destination\n        OR    W1 W9\n        ST    W8 4 S9 AP 2\n        LD    W5'),
    ('switch: send process value',v,'        LD    W5 4 S9 DP 8\n        LD    W4 4 S9 AP 4','        LD    W5 4 S9 DP 4\n        LD    W4 4 S9 AP 4'),
    ('switch: receive message stored',v,'        ST    W8 4 S0 AP 13\n        CALL  p_status_word\n        END\np_receive_blocks','        CALL  p_status_word\n        END\np_receive_blocks'),
    ('switch: receive waiting bit',v,'p_receive_blocks: LIT W8 0x80 ','p_receive_blocks: LIT W8 0x40 '),
    ('switch: switch saved IP',v,'        RDS   W8 NEXT_IP\n        ST    W8 2 S0 DP 6','        RDS   W8 IP\n        ST    W8 2 S0 DP 6'),
    ('switch: switch saved stack pointer',v,'        ST    W8 2 S0 DP 2\n',''),
    ('switch: switch unbound bit',v,'        OR    W1 W8\n        ST    W1 2 S4 DP 20','        ST    W1 2 S4 DP 20'),
    ('switch: switch process unlock',v,'        ST    W8 2 S4 DP 0\n        ST    W8 4 S5 AP 0','        ST    W8 4 S5 AP 0'),
    ('switch: dispatch received bit',v,'p_d_processor: TBIT W8 2','p_d_processor: TBIT W8 3'),
    ('switch: binding process lock',v,'p_b_free: STU W8 2 S4 DP 0','p_b_free: STU W9 2 S4 DP 0'),
    ('switch: binding restart',v,'        TBIT  W8 0\n        BC    F p_b_norestart','        TBIT  W8 1\n        BC    F p_b_norestart'),
    ('switch: binding restart done',v,'        ST    W8 2 S9 DP 16\n',''),
    ('switch: binding message',v,'        ST    W8 4 S11 AP 13\n',''),
    ('switch: binding message taken',v,'        ST    W8 4 S9 AP 6\n        LD    W8 2 S9 DP 2\n        LIT   W9 4','        LD    W8 2 S9 DP 2\n        LIT   W9 4'),
    ('switch: binding status bits',v,'p_b_status: LIT W9 0x81 ','p_b_status: LIT W9 0x01 '),
    ('switch: binding saved port',v,'        LD    W8 4 S9 AP 3\n        ST    W8 4 S9 AP 2\n','        LD    W8 4 S9 AP 3\n'),
    ('switch: binding default port',v,'p_b_default: LD W8 4 S4 AP 6','p_b_default: LD W8 4 S4 AP 5'),
    ('switch: binding processor carrier',v,'        ST    W8 4 S13 AP 6\n',''),
    ('switch: binding current carrier',v,'        ST    W2 4 S5 AP 0\n',''),
    ('switch: binding environments',v,'        MOVS  S1 S12\n        MOVS  S2 S13','        MOVS  S1 S13\n        MOVS  S2 S12'),
    ('switch: binding mode',v,'        WRS   W5 CTX_STATUS\n        EXT   W5 W5 16 16','        EXT   W5 W5 16 16'),
    ('switch: idle state',v,'p_idle: LIT   W9 1','p_idle: LIT   W9 4'),
    ('psor: send right',z,'        TBIT  W8 1\n        FAULT F 0x0206                  ; PCO','        TBIT  W8 2\n        FAULT F 0x0206                  ; PCO'),
    ('psor: object type',z,'psor_kind: RES S8 W8 1 16 0','psor_kind: RES S8 W8 1 0 0'),
    ('psor: lock retries',z,'        LIT   W7 32                     ; retries','        LIT   W7 31                     ; retries'),
    ('psor: busy test',z,'        LD    W9 2 S8 DP 4              ; Response Count','        LD    W9 2 S8 DP 6              ; Response Count'),
    ('psor: response count',z,'        ST    W9 2 S8 DP 4\n',''),
    ('psor: message code',z,'        ST    W2 2 S8 DP 2\n',''),
    ('psor: message register',z,'        LIT   W11 2                     ; message','        LIT   W11 4                     ; message'),
    ('psor: unlock',z,'psor_unlock: LIT W9 0\n        ST    W9 2 S8 DP 0\n','psor_unlock: LIT W9 0\n'),
    ('psor: clock half',z,'        INS   W8 W9 16 16\n','        INS   W8 W9 16 8\n'),
    ('psor: clock long pulse',e,"if (!pclk_ni && pclk_low_q) clock_q <= 16'd0;",'if (!pclk_ni && pclk_low_q) clock_q <= clock_q;'),
    ('psor: clock counts',e,"clock_q <= clock_q + 16'd1;","clock_q <= clock_q + 16'd2;"),
    ('time: delay positive',v,'        EXT   W8 W5 0 16\n        TZ    W8\n        FAULT T 0x0002','        EXT   W8 W5 0 15\n        TZ    W8\n        FAULT T 0x0002'),
    ('time: delay mode',v,'        EXT   W8 W8 4 2                 ; the dispatching mode','        EXT   W8 W8 5 2                 ; the dispatching mode'),
    ('time: delay save port',v,'        ST    W12 4 S9 AP 3             ; the second port is put aside\n',''),
    ('time: delay deadline',v,'        EXT   W5 W5 0 16\n        JMP   p_delay_send','        EXT   W5 W5 0 2\n        JMP   p_delay_send'),
    ('time: delay port restore',v,'        ST    W7 4 S9 AP 2\n        ST    W8 2 S8 DP 0','        ST    W8 2 S8 DP 0'),
    ('time: delay save cleared',v,'        ST    W8 4 S9 AP 3\n        ST    W7 4 S9 AP 2','        ST    W7 4 S9 AP 2'),
    ('time: delay expired',v,'        TZ    W12\n        BC    T p_dm_kind','        TZ    W12\n        BC    F p_dm_kind'),
    ('time: delay again',v,'        BC    F p_d_serve\np_d_served','        BC    T p_d_serve\np_d_served'),
    ('time: age elapsed',v,'        SUB   W13 W15\n','        ADD   W13 W15\n'),
    ('time: age clamp',v,'        BC    F p_age_store\n','        BC    T p_age_store\n'),
    ('time: age time',v,'        ST    W13 2 S8 DP 10\n',''),
    ('time: deadline order',v,'        TBIT  W4 31\n        BC    T p_eq_link','        TBIT  W4 30\n        BC    F p_eq_link'),
    ('time: deadline behind',v,'        SUB   W8 W10                    ; the entry behind','        ADD   W8 W10                    ; the entry behind'),
    ('time: deadline relative',v,'        SUB   W10 W5\n','        NOP\n'),
    ('time: deadline on removal',v,'        ADD   W5 W8\n        STX   W5 2 S8 DP W9','        STX   W5 2 S8 DP W9'),
    ('time: priority at delay port',v,'        BC    F p_eq_deadline\n        LIT   W9 0','        BC    F p_eq_deadline\n        LIT   W9 1'),
    ('time: clock at suspension',v,'        ADD   W8 W9\n        ST    W8 4 S4 DP 22','        ST    W8 4 S4 DP 22'),
    ('time: clock read',z,'        ADD   W8 W9\n        PUT   W8 1','        PUT   W8 1'),
    ('time: period loaded',v,'        LD    W8 2 S4 DP 18 ','        LD    W8 2 S4 DP 16 '),
    ('time: timeout scheduling',v,'        BC    F p_to_more\n        LD    W7 4 S4 AP 7','        BC    F p_to_more\n        LD    W7 4 S4 AP 6'),
    ('time: timeout count',v,'        SUB   W8 W9\n        ST    W8 2 S4 DP 16','        ST    W8 2 S4 DP 16'),
    ('time: timeout endless',v,'        LIT16 W9 0xFFFF\n        TEQ   W8 W9','        LIT16 W9 0xFFFE\n        TEQ   W8 W9'),
    ('time: time up at the limit',e,"used_q != 16'd0 && used_q >= period_q","used_q != 16'd0 && used_q > period_q"),
    ('time: time up before trace',e,'if (time_up && !(trace_next && !ui_i[0])) class_q <= ClTime;','if (time_up) class_q <= ClTime;'),
    ('time: new period clears',e,"{period_q, used_q} <= {w_q[ui_i[7:4]][15:0], 16'd0};",'period_q <= w_q[ui_i[7:4]][15:0];'),
    ('time: idle wakes',v,'        WAIT  0                         ; nothing to run','        WAIT  1                         ; nothing to run'),
]

def one(job):
    (name, path, old, new), work = job
    w = tempfile.mkdtemp(dir=work)
    for chip in ("intel_43201", "intel_43202"):
        for d in ("src", "spec", "scripts", "microcode"):
            if os.path.isdir(f"{ROOT}/{chip}/{d}"):
                shutil.copytree(f"{ROOT}/{chip}/{d}", f"{w}/{chip}/{d}", ignore=shutil.ignore_patterns("__pycache__"))
    if old:
        text = open(f"{w}/{path}").read()
        if old not in text:
            return name, "ERROR: the text to replace is gone"
        open(f"{w}/{path}", "w").write(text.replace(old, new, 1))
    if path.endswith(".uc"):
        r = subprocess.run([sys.executable, f"{w}/intel_43201/scripts/gen_microcode.py"], capture_output=True, text=True)
        if r.returncode:
            return name, "ERROR in the generator: " + (r.stdout + r.stderr)[-200:]
    r = subprocess.run(["verilator", "--binary", "--timing", "-Wno-lint", "--x-initial", "unique", "-CFLAGS", "-O1", "-j", "1",
                        "--output-split", "8000", "--top-module", "tb_intel_gdp_programs", "-Mdir", f"{w}/o",
                        *glob.glob(f"{w}/*/src/*.sv"), f"{ROOT}/intel_43201/tb/tb_intel_gdp_programs.sv"],
                       capture_output=True, text=True)
    if r.returncode:
        return name, "ERROR in the build: " + r.stderr[-300:]
    try:
        out = subprocess.run([f"{w}/o/Vtb_intel_gdp_programs", f"+VECTORS={work}/vectors", "+verilator+seed+1",
                              "+verilator+rand+reset+2"], capture_output=True, text=True, timeout=90).stdout
    except subprocess.TimeoutExpired:
        out = "time limit"
    shutil.rmtree(w)
    return name, "not found" if "TEST PASSED" in out else "found: " + (out.splitlines() or ["no output"])[0][:120]


def main():
    chosen = [m for m in M if m[0] == "control" or not sys.argv[1:] or any(s in m[0] for s in sys.argv[1:])]
    bad = 0
    with tempfile.TemporaryDirectory() as work, cf.ThreadPoolExecutor(4) as pool:
        subprocess.run([sys.executable, f"{ROOT}/intel_43201/scripts/gen_program_vectors.py", f"{work}/vectors", "1", "40000",
                        "8", "4"], check=True, stdout=subprocess.DEVNULL)
        for name, result in pool.map(one, [(m, work) for m in chosen]):
            wrong = result.startswith("ERROR") or (result == "not found") != (name == "control" or name in ELSEWHERE)
            bad += wrong
            print("WRONG" if wrong else "ok   ", name, "|", result, flush=True)
    print(f"{len(chosen) - 1} faults, {bad} not as expected")
    return bool(bad)


if __name__ == "__main__":
    sys.exit(main())
