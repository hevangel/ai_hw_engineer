// Pentium Pro processor core: front end, out-of-order engine, execution
// units and the memory order buffer with the data cache.
//
// Protected-mode exceptions use the IDT. Real-mode code uses the IVT.
// The flat 32-bit test configuration reports exceptions to the bench.
module p6_core
    import p6_pkg::*;
#(parameter bit BP = 1, parameter int DECODERS = 3, parameter int ROB_N = 40, parameter int RS_N = 20, parameter bit INORDER = 0,
  parameter int MSHR = 4, parameter bit FORWARD = 1, parameter bit POWER_ON = 0, parameter int L2_KB = DEFAULT_L2_KB) (
    output logic lock_req,                       // exclusive access until deasserted
    input  logic lock_grant,
    // Non-allocating memory cycle. The agent supplies the addressed bytes
    // and accepts masked writes only in a clock with nc_v and nc_grant.
    output logic nc_v, nc_write,
    output logic [2:0] nc_type,
    output logic [35:5] nc_pa,
    output logic [31:0] nc_be,
    output logic [255:0] nc_wdata,
    input  logic nc_grant,
    input  logic [255:0] nc_rdata,
    input  logic bsp, apic_rst_n, warm, init_pin, init_pending,
    output logic init_done,
    input  logic [3:0] apic_id,
    output logic tx_valid, rx_hit, rx_retry, rx_focus, apic_smi, apic_init,
    output apic_msg_t tx_msg,
    input  logic tx_ready, rr_valid, rx_valid,
    input  logic [1:0] tx_status,
    input  logic [31:0] rr_data,
    input  apic_msg_t rx_msg,
    output logic [7:0] apr,
    output logic [31:0] rx_rdata,
    input  logic bus_error,
    input  logic [35:3] bus_error_pa,
    input  logic [5:0] bus_error_type,
    output logic berr, binit,
    input  logic mc_valid, mc_uc, mc_pcc,
    input  logic [2:0] mc_bank,
    input  logic [35:0] mc_addr,
    input  logic [15:0] mc_code,
    input  logic          clk, rst_n,
    input  sys_t          rst_sys,               // system state after reset
    input  logic [31:0]   rst_eip,
    // Interrupts, see p6_sys
    output logic          l2_flush, cache_wb,
    input  logic          cache_done,
    // A port access remains stable until accepted, after all older stores.
    output logic          io_v, io_write,
    output logic [15:0]   io_port,
    output logic [1:0]    io_size,               // log2(bytes)
    output logic [31:0]   io_wdata,
    input  logic          io_ready,
    input  logic [31:0]   io_rdata,
    input  logic          intr,
    input  logic          inta_ready,            // intr_vec valid on inta && inta_ready
    input  logic [7:0]    intr_vec,
    input  logic          nmi,
    output logic          inta,
    input  logic          ignne_n,               // active-low external x87 error override
    output logic          ferr_n,                // external x87 error when CR0.NE is clear
    output logic          halted,                // stopped by an exception, or HLT with IF clear
    output logic [31:0]   vector, vector_eip,    // bit 9: HLT, bit 8: instruction not implemented yet
    output logic [31:0]   cr2,                   // of a page fault (vector 14)
    output logic [3:0]    pf_err,                // ... its error code {RSVD, U, W, P}
    // Second-level cache: data
    output logic          rq_v,
    output logic [1:0]    rq_id,
    output logic [35:3]   rq_pa,
    output logic          rq_own,
    input  logic          rq_ready,
    input  logic          rs_v,
    input  logic [1:0]    rs_id, rs_chunk,
    input  logic [63:0]   rs_d,
    input  logic          rs_shared,
    output logic          ev_v,
    output logic [35:5]   ev_pa,
    output logic [255:0]  ev_d,
    input  logic          ev_ready,
    input  logic          sn_v, sn_inv,
    input  logic [35:5]   sn_pa,
    output logic          sn_hit, sn_hitm,
    output logic [255:0]  sn_d,
    // ... and instructions
    output logic          irq_v,
    output logic [35:3]   irq_pa,
    input  logic          irq_ready,
    input  logic          irs_v,
    input  logic [1:0]    irs_chunk,
    input  logic [63:0]   irs_d,
    // A line that the instruction cache must give up
    input  logic          iinv_v,
    input  logic [35:5]   iinv_pa
);
    // System state and the sequences of p6_sys
    sys_t sys;
    logic sbusy, sgo, sstop, sm_v, sm_wr, sm_sup, sc_v, sc_wr, sc_ack, sabort, sfl, sinv, sflush, sflush_all, sdf, swe;
    logic [31:0] sgo_la, svec, seip, sm_la, sinv_la, sreg_d, sesp, st0; logic [35:3] sc_pa; logic [7:0] sc_be; logic [63:0] sc_wd;
    logic [31:0] sy_eax, sy_ecx, sy_edx, sy_esi, sy_edi, sy_ebx, sy_ebp;
    logic [1:0] insns, branches, uops;
    logic [31:0] st1; logic sw16; logic [5:0] sfl_d, saf; lreg_t sreg_r; logic [1:0] sev; logic [7:0] sev_vec; logic [31:0] sev_err, sev_eip;
    logic [9:0] code; logic [3:0] ferr; logic [31:0] fcr2;

    // The walker's way into the cache, shared with p6_sys
    logic cw_v, cw_wr, cw_ack; logic [35:3] cw_pa; logic [6:5] cw_set;

    logic [31:0] head_eip, branch_target;
    decode_events_t decoded;
    logic resource_stall, partial_stall, branch_miss, taken_miss;
    logic branch_taken, rep_exit;
    logic hold, shadow, at_boundary, retired, halted_if0;
    logic init_safe, draining, boundary;
    logic stopped; logic [31:0] stop_vec, stop_eip;
    assign halted = stopped || halted_if0;
    assign vector = halted_if0 ? 32'h200 : stop_vec;
    assign vector_eip = halted_if0 ? seip : stop_eip;

    // Restart of the front end
    logic go, dgo, boot; logic [31:0] go_la, dgo_la; rsp_t go_rsp, dgo_rsp;
    logic nuke, refetch, restart, clear, fault, flush;
    fps_t go_fps, fps;                           // x87 stack of the retired instructions
    logic fp_abort, fsw_clex, fsw_init; logic [10:0] fsw;
    assign ferr_n = sys.ne || !(|(fsw[10:5] & ~sys.fcw[5:0]));
    logic [2:0] fsel, fps_top; logic fpwe, fsw_we, fps_we; logic [79:0] fpd, frd; logic [10:0] fsw_d; logic [7:0] fps_empty;
    logic go_df, df;                             // direction flag of the retired instructions

    // Translation and the walker's way into the data cache
    logic it_hit, it_fault; logic [35:12] it_pa;
    logic [1:0] t_hit, t_fault, t_old; logic [1:0][35:12] t_pa; logic t_wake;
    logic w_v, w_hi, w_ack; logic [35:3] w_pa; logic [6:5] w_set; logic [31:0] w_exp; logic [63:0] w_d;
    logic [31:0] i_cr2, d_cr2; logic [3:0] i_err, d_err;
    logic empty, front_empty, fetch_empty, sb_empty;

    logic bp_req, bp_use, bp_hit; logic [31:0] bp_la, bp_tgt; logic [3:0] bp_off; logic [15:0] bp_known;
    rsp_t bp_rsp, bp_rsp_b;
    logic jv; uop_t ju; logic [31:0] jtgt; wb_t [2:0] wb;
    /* verilator lint_off PINCONNECTEMPTY */
    p6_bpu u_bpu (.clk, .rst_n, .req(bp_req), .req_la(bp_la), .hit(bp_hit), .hit_off(bp_off), .hit_tgt(bp_tgt), .known(bp_known), .rsp(bp_rsp), .rsp_b(bp_rsp_b),
        .use_v(bp_use), .up_v(jv), .up_la(sys.base[1] + ju.next - 32'd1),
        .up_tgt(sys.base[1] + (ju.op == X_JIND ? jtgt : ju.imm)), .up_type(ju.bt), .up_taken(wb[1].taken),
        .restart(go || dgo), .restart_rsp(go ? go_rsp : dgo_rsp));

    logic it_v; logic [31:0] it_la; logic ic_v, ic_accept, ic_hit; logic [35:4] ic_pa; logic [127:0] ic_d;
    logic [ROB_N-1:0] code_store;
    logic fetch_wait, cache_hit;
    logic cache_req, data_empty, code_empty;
    assign l2_flush = cache_req && data_empty && code_empty;
    logic [1:0] mm_v, mm_old, mm_hit, mm_fault; logic [1:0][31:0] mm_la;
    mtrr_t mtrr;
    logic cache_disabled;
    logic [4:3] i_attr, ic_attr, w_attr, sys_attr;
    logic [1:0][4:3] d_attr;
    logic [1:0][2:0] data_type;
    logic [2:0] code_type, walk_type, direct_type;
    logic [127:0] cached_code;
    logic direct_load, direct_store, direct_ack, direct_fetch, direct_walk, walk_cached_ack;
    logic [35:5] direct_pa;
    logic [31:0] direct_mask;
    logic [255:0] direct_wdata;
    logic [63:0] cached_walk, direct_word, marked_word;
    logic [31:0] old_entry;
    logic mark;
    for (genvar i = 0; i < 2; i++) begin : g_type
        assign data_type[i] = cache_disabled ? MT_UC : memory_type(mtrr, t_pa[i], d_attr[i]);
    end
    always_ff @(posedge clk) if (sm_v && mm_hit[sm_wr]) sys_attr <= d_attr[sm_wr];
    assign code_type = cache_disabled ? MT_UC : memory_type(mtrr, ic_pa[35:12], ic_attr);
    assign walk_type = cache_disabled ? MT_UC : memory_type(mtrr, cw_pa[35:12], w_v ? w_attr : sys_attr);
    assign direct_fetch = ic_accept && ic_v && !fetch_wait && code_type != MT_WB;
    assign direct_walk = cw_v && walk_type != MT_WB;
    // Retired stores before table walks, then head loads, then fetch.
    // Accessed/dirty updates read the old word and conditionally replace
    // it during the same grant, using the same comparison as the MOB.
    assign nc_v = direct_store || direct_walk || direct_load || direct_fetch;
    assign nc_type = direct_store ? direct_type : direct_walk ? walk_type : direct_load ? direct_type : code_type;
    assign nc_pa = direct_store ? direct_pa : direct_walk ? cw_pa[35:5] : direct_load ? direct_pa : ic_pa[35:5];
    assign nc_be = direct_store ? direct_mask :
                   direct_walk ? 32'(w_v ? 8'hff : sc_be) << {cw_pa[4:3], 3'b0} :
                   direct_load ? direct_mask : ic_pa[4] ? 32'hffff0000 : 32'hffff;
    assign direct_word = nc_rdata[{cw_pa[4:3], 6'b0} +: 64];
    assign old_entry = w_hi ? direct_word[63:32] : direct_word[31:0];
    assign mark = |cw_set && (old_entry & ~32'h60) == (w_exp & ~32'h60);
    assign nc_write = direct_store || (direct_walk && (cw_wr || mark));
    assign marked_word = direct_word | (64'(cw_set) << (w_hi ? 37 : 5));
    assign nc_wdata = direct_store ? direct_wdata :
                       256'(cw_wr ? sc_wd : marked_word) << {cw_pa[4:3], 6'b0};
    assign direct_ack = nc_grant && (direct_store || !direct_walk);
    assign cw_ack = direct_walk ? nc_grant && !direct_store : walk_cached_ack;
    assign w_d = direct_walk ? direct_word : cached_walk;
    assign ic_hit = code_type == MT_WB ? cache_hit && !fetch_wait :
                    direct_fetch && nc_grant && !direct_walk && !direct_load && !direct_store;
    assign ic_d = code_type == MT_WB ? cached_code : nc_rdata[{ic_pa[4], 7'b0} +: 128];
    insn_t [2:0] x; logic [1:0] x_n, x_room;
    p6_fetch #(.BP(BP)) u_fetch (.clk, .rst_n, .d32(sys.cs32), .go(go || dgo), .go_la(go ? go_la : dgo_la), .stop(draining || fault || at_boundary || stopped || (sbusy && !sgo)),
        .bp_req, .bp_use, .bp_la, .bp_hit, .bp_off, .bp_tgt, .bp_known, .bp_rsp, .bp_rsp_b,
        .t_v(it_v), .t_la(it_la), .t_hit(it_hit), .t_fault(it_fault), .t_pa(it_pa), .t_attr(i_attr), .ic_attr, .ic_accept, .ic_v, .ic_pa, .ic_hit, .ic_d, .x, .x_n, .x_room, .empty(fetch_empty));
    p6_icache #(.SETS(IC_SETS)) u_icache (.clk, .rst_n(rst_n || warm), .cache_req, .code_empty, .v(ic_v && !fetch_wait && code_type == MT_WB), .pa(ic_pa), .hit(cache_hit), .d(cached_code), .rq_v(irq_v), .rq_pa(irq_pa), .rq_ready(irq_ready),
        .rs_v(irs_v), .rs_chunk(irs_chunk), .rs_d(irs_d), .inv((sn_v && sn_inv) || iinv_v), .inv_pa(iinv_v ? iinv_pa : sn_pa));

    uop_t [2:0] q; logic [1:0] q_n, q_pop;
    p6_front #(.DECODERS(DECODERS)) u_front (.decoded, .clk, .rst_n, .sys, .x, .x_n, .x_room, .go(draining || go || fault || at_boundary || stopped || sbusy), .go_df, .go_fps, .dgo, .dgo_la, .dgo_rsp,
        .q, .q_n, .q_pop, .empty(front_empty));

    // Engine
    // V3 7.1.2. Serialize on both sides of a locked instruction. Grant
    // covers every microcode line and the entire retired store, including
    // both halves of a split operand. Never wait for grant with older
    // stores outstanding. A cleared instruction cannot strand the lock.
    typedef enum logic [1:0] {NORMAL, ACQUIRE, EXCLUSIVE, RELEASE} lock_state_t;
    lock_state_t lock_state;
    logic [1:0] admit;
    logic descriptor_lock;
    // At a precise boundary, cancel younger work using the normal
    // interrupt clear. Never split a locked or multi-line instruction.
    assign draining = init_pending && init_safe && boundary && lock_state == NORMAL;
    assign init_done = draining && empty && sb_empty && !cw_v && !nc_v && code_empty;
    assign lock_req = descriptor_lock || lock_state != NORMAL;
    always_comb begin
        admit = 0;
        for (int i = 0; i < 3; i++) if (2'(i) < q_n && admit == 2'(i)) begin
            if (!draining && lock_state == NORMAL && !q[i].locked) admit = 2'(i+1);
            if (lock_state == EXCLUSIVE && q[i].locked &&
                (i == 0 || !q[i].first)) admit = 2'(i+1);
        end
    end
    always_ff @(posedge clk) begin
        case (lock_state)
            NORMAL: if (!draining && q_n != 0 && q[0].locked && empty && sb_empty && !sbusy && !clear && !go)
                        lock_state <= ACQUIRE;
            ACQUIRE: if (lock_grant) lock_state <= EXCLUSIVE;
            EXCLUSIVE: for (int i = 0; i < 3; i++)
                if (2'(i) < q_pop && q[i].last) lock_state <= RELEASE;
            RELEASE: if (empty && sb_empty) lock_state <= NORMAL;
        endcase
        if (clear && lock_state != NORMAL) lock_state <= RELEASE;
        if (!rst_n) lock_state <= NORMAL;
    end
    logic [4:0] ready, lb_room, sb_room; iss_t [4:0] iss; tag_t tail, head, restart_tag, nuke_tag;
    logic [1:0] fin_v, fin_fault; tag_t [1:0] fin_tag;
    logic [2:0] rt_v; tag_t [2:0] rt_tag; uop_t [2:0] rt_u;
    p6_ooo #(.ROB_N(ROB_N), .RS_N(RS_N), .INORDER(INORDER), .POWER_ON(POWER_ON)) u_ooo (.warm, .resource_stall, .partial_stall, .branch_miss, .taken_miss, .clk, .rst_n, .code_store, .q, .q_n(admit), .q_pop, .lb_room, .sb_room, .tail, .ready, .iss, .wb,
        .fin_v, .fin_tag, .fin_fault, .hold(hold || draining), .shadow, .head_eip, .branch_taken, .rep_exit, .branch_target, .at_boundary, .int_take(at_boundary), .rt_v, .rt_tag, .rt_u, .nuke, .nuke_tag, .refetch, .boundary, .restart, .clear, .fault, .flush, .restart_tag, .head, .empty,
        .fp_abort, .ignne_n, .fp_ne(sys.ne), .fp_mask(sys.fcw[5:0]), .fsw_clex, .fsw_init, .fsw, .sy_fsel(fsel), .sy_fpwe(fpwe), .sy_fpd(fpd), .sy_frd(frd), .fsw_we, .fsw_d, .sy_we(swe), .sy_w16(sw16), .sy_t1(st1), .sy_r(sreg_r), .sy_d(sreg_d), .sy_fwe(sfl), .sy_f(sfl_d), .sy_eax, .sy_ecx, .sy_edx, .sy_esi, .sy_edi, .sy_ebx, .sy_ebp, .sy_esp(sesp), .sy_t0(st0), .sy_af(saf));
    p6_port0 #(.ROB_N(ROB_N)) u_p0 (.clk, .rst_n, .ready(ready[0]), .iss(iss[0]), .wb(wb[0]), .head, .restart, .clear, .restart_tag, .fcw(sys.fcw));
    p6_port1 u_p1 (.cs_limit(sys.limit[1]), .clk, .rst_n, .ready(ready[1]), .iss(iss[1]), .wb(wb[1]), .target(jtgt), .br(jv), .bu(ju));

    // Address units: two registers, a scale, an offset and the segment base
    iss_t e2, e3, e4;
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [31:0] offset(input iss_t i);
        logic [31:0] ea;
        ea = i.a[31:0] + (i.b[31:0] << i.u.sc) + i.u.imm;
        if (i.u.a16) ea[31:16] = 0;
        return ea;
    endfunction
    function automatic logic [31:0] agu(input iss_t i);
        return sys.base[i.u.seg] + offset(i);
    endfunction
    // Limit and access rights of the segment (V3 4.5). A null segment has none
    function automatic logic violates(input iss_t i, input logic wr);
    /* verilator lint_on UNUSEDSIGNAL */
        return seg_fault(offset(i), sys.limit[i.u.seg], sys.attr[i.u.seg], wr, 8'd1 << i.u.op[1:0]);
    endfunction
    // The effective address is available in M1, but only the oldest
    // surviving instruction may update the x87 environment.
    logic [31:0] fp_addr [ROB_N];
    logic fp_ip_we, fp_dp_we;
    logic [31:0] fp_ip, fp_dp;
    logic [10:0] fp_op;
    logic [2:0] fp_seg;
    always_ff @(posedge clk) begin
        if (e2.v && e2.u.fp_record) fp_addr[e2.tag] <= offset(e2);
        if (e3.v && e3.u.fp_record) fp_addr[e3.tag] <= offset(e3);
    end
    always_comb begin
        fp_ip_we = 0; fp_dp_we = 0; fp_ip = 0; fp_dp = 0; fp_op = 0; fp_seg = 0;
        for (int i = 0; i < 3; i++) if ((rt_v[i] || (i == 0 && fp_abort)) && rt_u[i].fp_record) begin
            if (rt_u[i].last || (i == 0 && fp_abort)) begin
                fp_ip_we = 1; fp_ip = rt_u[i].eip; fp_op = rt_u[i].fp_opcode;
            end
            // The second piece of an 80-bit load/store is at offset + 8.
            if ((rt_u[i].port == P_LD || rt_u[i].port == P_STA) &&
                !(((rt_u[i].fp_opcode[10:8] == 3 && rt_u[i].fp_opcode[3]) ||
                   (rt_u[i].fp_opcode[10:8] == 7 && !rt_u[i].fp_opcode[3])) && rt_u[i].fp_opcode[5] &&
                  rt_u[i].op[1:0] == 1)) begin
                fp_dp_we = 1; fp_dp = fp_addr[rt_tag[i]]; fp_seg = rt_u[i].seg;
            end
        end
    end
    // DR7 LEN encodes the aligned byte mask (00 byte, 01 word,
    // 11 dword). An unaligned access can cross either end of the watch.
    logic [3:0][31:0] dr;
    logic [15:0] data_ctrl;
    logic [3:0] data_enabled, data_match, watched [ROB_N];
    function automatic logic [3:0] watch(input logic [31:0] la, input logic [1:0] sz, input logic wr);
        logic [31:0] mask;
        for (int i = 0; i < 4; i++) begin
            mask = 32'(data_ctrl[4*i+2 +: 2]);
            watch[i] = data_enabled[i] && (wr || data_ctrl[4*i+1]) &&
                       ((dr[i] & ~mask) - la < (32'd1 << sz) || la - (dr[i] & ~mask) <= mask);
        end
    endfunction
    always_ff @(posedge clk) begin
        if (e2.v) watched[e2.tag] <= watch(agu(e2), e2.u.op[1:0], 0);
        if (e3.v) watched[e3.tag] <= watch(agu(e3), e3.u.op[1:0], 1);
    end
    always_comb begin
        data_match = 0;
        for (int i = 0; i < 3; i++) if (rt_v[i] && rt_u[i].port inside {P_LD, P_STA})
            data_match |= watched[rt_tag[i]];
    end
    // V3 4.10.5. Check the linear address. Record #AC only when the
    // complete operand passed the higher-priority segment and page checks.
    logic check_alignment, store_fault;
    logic [ROB_N-1:0] unaligned, ac_fault;
    wb_t load_result;
    function automatic logic misaligned(input logic [31:0] la, input logic [1:0] size);
        return check_alignment && ((la & ((32'd1 << size) - 1)) != 0);
    endfunction
    always_ff @(posedge clk) begin
        if (e2.v) unaligned[e2.tag] <= misaligned(agu(e2), e2.u.op[1:0]);
        if (e3.v) unaligned[e3.tag] <= misaligned(agu(e3), e3.u.op[1:0]);
        if (load_result.v) ac_fault[load_result.tag] <= !load_result.fault && unaligned[load_result.tag];
        if (fin_v[0]) ac_fault[fin_tag[0]] <= !store_fault && unaligned[fin_tag[0]];
        if (!rst_n) begin unaligned <= 0; ac_fault <= 0; end
    end
    always_comb begin
        wb[2] = load_result;
        wb[2].fault = load_result.fault || unaligned[load_result.tag];
    end
    assign fin_fault[0] = store_fault || unaligned[fin_tag[0]];
    logic [ROB_N-1:0] seg_bad;                   // of the memory micro-op with that tag
    always_ff @(posedge clk) begin
        if (e2.v) seg_bad[e2.tag] <= violates(e2, e2.u.rmw);
        if (e3.v) seg_bad[e3.tag] <= violates(e3, 1);
        if (!rst_n) seg_bad <= '0;
    end
    always_ff @(posedge clk) begin
        e2 <= iss[2]; e3 <= iss[3]; e4 <= iss[4];
        if (!rst_n) begin e2.v <= 0; e3.v <= 0; e4.v <= 0; end
    end
    logic t_rmw;
    logic [1:0] t_v; logic [1:0][31:0] t_la;
    assign ready[4] = 1;
    logic apic_en, apic_ready, apic_req, apic_write, apic_dword, pmi;
    logic apic_intr, apic_nmi, extint, sw_enabled, apic_ack, cpu_ack, local_irq, inta_wait;
    logic [7:0] apic_vec;
    logic [35:12] apic_page;
    logic [11:0] apic_addr;
    logic [31:0] apic_wdata, apic_rdata;
    // Legacy INTR/NMI remain directly connected until software enables
    // the APIC. ExtINT alone needs a vector from the external controller.
    assign local_irq = apic_en && sw_enabled && apic_intr && !extint;
    assign apic_ack = cpu_ack && local_irq;
    // Once accepted, an external request owns the response even if
    // INTR falls or the local APIC raises a higher-priority interrupt.
    assign inta = inta_wait || (cpu_ack && !local_irq);
    p6_apic lapic (.clk, .rst_n(apic_rst_n && apic_en), .pmi, .sw_enabled, .init(init_pin), .id_pins(apic_id),
        .req(apic_req), .we(apic_write), .dword(apic_dword), .addr(apic_addr),
        .wdata(apic_wdata), .rdata(apic_rdata), .ready(apic_ready), .lint0(intr), .lint1(nmi),
        .intr(apic_intr), .extint, .vector(apic_vec), .ack(apic_ack), .nmi(apic_nmi),
        .smi(apic_smi), .init_out(apic_init), .tx_valid, .tx_msg, .tx_ready, .tx_status,
        .rr_valid, .rr_data, .rx_valid, .rx_msg, .rx_hit, .rx_retry, .rx_focus, .apr, .rx_rdata);
    p6_mob #(.ROB_N(ROB_N), .MSHR(MSHR), .FORWARD(FORWARD)) u_mob (.data_type, .direct_load, .direct_store, .direct_ack, .direct_inv(nc_grant && nc_write), .direct_inv_pa(nc_pa), .direct_data(nc_rdata),
        .direct_pa, .direct_mask, .direct_wdata, .direct_type, .clk, .rst_n(rst_n || warm), .apic_en, .apic_ready, .apic_page, .apic_req, .apic_write, .apic_dword, .apic_addr, .apic_wdata, .apic_rdata, .cache_req, .cache_wb, .data_empty, .fetch_v(ic_v), .fetch_reset(refetch || sgo), .fetch_line(ic_pa[35:5]), .fetch_wait, .code_store, .al_u(q), .al_n(q_pop), .tail, .lb_room, .sb_room,
        .ld_ready(ready[2]), .sta_ready(ready[3]), .ld_v(e2.v), .ld_tag(e2.tag), .ld_la(agu(e2)), .sta_v(e3.v), .sta_tag(e3.tag), .sta_la(agu(e3)),
        .std_v(e4.v), .std_tag(e4.tag), .std_d(e4.b[63:0]), .t_rmw, .t_v, .t_la, .t_hit, .t_fault,
        .t_pa, .t_wake, .unaligned, .seg_bad, .t_old, .w_v(cw_v && !direct_walk), .w_pa(cw_pa), .w_hi, .w_set(cw_set), .w_exp, .w_ack(walk_cached_ack), .w_d(cached_walk),
        .w_wr(cw_wr), .w_be(sc_be), .w_wd(sc_wd), .ld_wb(load_result), .sta_fin(fin_v[0]), .std_fin(fin_v[1]), .sta_fault(store_fault),
        .sta_ftag(fin_tag[0]), .std_ftag(fin_tag[1]), .rt_v, .rt_tag, .head, .restart, .clear, .restart_tag, .nuke, .nuke_tag, .sb_empty,
        .rq_v, .rq_id, .rq_pa, .rq_own, .rq_ready, .rs_v, .rs_id, .rs_chunk, .rs_d, .rs_shared, .ev_v, .ev_pa, .ev_d, .ev_ready,
        .sn_v, .sn_inv, .sn_pa, .sn_hit, .sn_hitm, .sn_d);
    /* verilator lint_on PINCONNECTEMPTY */
    assign fin_fault[1] = 0;

    // The walker's way into the cache is shared with the system unit; the
    // walker goes first
    assign cw_v = w_v || sc_v;
    assign cw_pa = w_v ? w_pa : sc_pa;
    assign cw_set = w_v ? w_set : 2'b00;
    assign cw_wr = !w_v && sc_v && sc_wr;
    assign w_ack = w_v && cw_ack;
    assign sc_ack = !w_v && sc_v && cw_ack;

    // Instruction fetch is the oldest when nothing is left in the machine.
    // The system unit uses the data ports
    assign mm_v = sbusy ? {sm_v && sm_wr, sm_v && !sm_wr} : t_v;
    assign mm_la = sbusy ? {sm_la, sm_la} : t_la;
    assign mm_old = sbusy ? 2'b11 : t_old;
    assign t_hit = mm_hit; assign t_fault = mm_fault;
    p6_mmu u_mmu (.i_attr, .d_attr, .w_attr, .clk, .rst_n, .sys, .flush(sflush), .flush_all(sflush_all), .inv(sinv), .inv_la(sinv_la), .drop(clear || go || dgo),
        .forget(sabort), .sup(sbusy && sm_sup),
        .i_v(it_v), .i_la(it_la), .i_old(!sbusy && empty && front_empty && fetch_empty && sb_empty), .i_hit(it_hit), .i_fault(it_fault), .i_pa(it_pa),
        .d_rmw(!sbusy && t_rmw), .d_v(mm_v), .d_la(mm_la), .d_old(mm_old), .d_hit(mm_hit), .d_fault(mm_fault), .d_pa(t_pa), .wake(t_wake),
        .i_cr2, .d_cr2, .i_err, .d_err, .w_v, .w_pa, .w_hi, .w_set, .w_exp, .w_ack, .w_d);

    // What the oldest micro-op reports: an exception of its port, or the
    // request that came from the decoder
    always_comb begin
        code = rt_u[0].port == P_NONE ? rt_u[0].imm[9:0] : rt_u[0].port == P_0 ? 10'd0 :
               rt_u[0].port == P_1 ? 10'd13 : ac_fault[rt_tag[0]] ? 10'd17 :
               !seg_bad[rt_tag[0]] ? 10'd14 : rt_u[0].seg == 3'd2 ? 10'd12 : 10'd13;
        fcr2 = rt_u[0].port == P_NONE ? i_cr2 : d_cr2;
        ferr = rt_u[0].port == P_NONE ? i_err : d_err;
    end
    logic [31:0] scr2; logic [3:0] serr;
    always_comb begin
        insns = 0; uops = 0; branches = 0;
        for (int i = 0; i < 3; i++) if (rt_v[i]) begin
            uops += 1;
            insns += 2'(rt_u[i].last);
            branches += 2'(rt_u[i].br);
        end
    end
    assign retired = insns != 0 || rep_exit;
    // Taken EXZ/EXF exits finish REP. Otherwise an iteration boundary
    // resumes at the string instruction itself (V3 5.5.3).
    logic rep_more;
    always_comb begin
        rep_more = 0;
        for (int i = 0; i < 3; i++) if (rt_v[i] && rt_u[i].last)
            rep_more = rt_u[i].rep_end && !rep_exit;
    end
    logic kind_sy;                               // p6_sys takes it
    assign kind_sy = fault && (sys.pe || !sys.cs32 || (code[9:8] == 2'b01 && code[7:0] != 0));
    p6_sys #(.POWER_ON(POWER_ON), .L2_KB(L2_KB)) u_sys (
        .bsp, .warm, .init_safe, .decoded, .baclear(dgo), .resource_stall, .partial_stall, .branch_miss, .taken_miss,
        .mtrr, .cache_disabled, .check_alignment, .bus_error, .bus_error_pa, .bus_error_type, .berr, .binit, .mc_valid, .mc_uc, .mc_pcc, .mc_bank, .mc_addr, .mc_code, .clk, .rst_n, .cache_req, .cache_wb, .cache_done, .rst_sys, .sys, .apic_en, .apic_page, .pmi,
        .intr(apic_en && sw_enabled ? extint || apic_intr : intr), .intr_vec(local_irq && !inta_wait ? apic_vec : intr_vec),
        .inta_wait, .intr_ready(inta_ready || (local_irq && !inta_wait)),
`ifdef PENTIUM_II
        .mmx_arg(rt_u[0].imm[31:10]),
`endif
        .nmi(apic_en && sw_enabled ? apic_nmi : nmi), .inta(cpu_ack), .hold, .head_eip, .branch_taken, .branch_target, .dr, .data_ctrl, .data_enabled, .data_match, .io_v, .io_write, .io_port, .io_size, .io_wdata, .io_ready, .io_rdata, .port_imm(rt_u[0].imm[17:10]), .take(at_boundary && !draining), .retired, .rep_more, .shadow, .halted_if0, .fault, .code, .f_err(ferr), .f_cr2(fcr2), .eip(rt_u[0].eip), .next(rt_u[0].next), .dst(rt_u[0].d.r), .oseg(rt_u[0].seg), .osz(rt_u[0].d.sz), .t1(st1), .reg_w16(sw16),
        .sb_empty, .fp_ip_we, .fp_dp_we, .fp_ip, .fp_dp, .fp_op, .fp_seg, .fsw, .fps, .a16(rt_u[0].a16), .fsel, .fpwe, .fpd, .frd, .fsw_we, .fsw_d, .fps_we, .fps_top, .fps_empty, .fsw_clex, .fsw_init, .df, .eax(sy_eax), .ecx(sy_ecx), .edx(sy_edx), .esi(sy_esi), .edi(sy_edi), .ebx(sy_ebx), .ebp(sy_ebp), .insns, .uops, .branches, .esp(sesp), .t0(st0), .af(saf), .reg_we(swe), .reg_r(sreg_r), .reg_d(sreg_d), .fl_we(sfl), .fl(sfl_d), .df_d(sdf),
        .descriptor_lock, .lock_grant, .busy(sbusy), .m_v(sm_v), .m_wr(sm_wr), .m_sup(sm_sup), .m_la(sm_la), .m_hit(sm_wr ? mm_hit[1] : mm_hit[0]),
        .m_fault(sm_wr ? mm_fault[1] : mm_fault[0]), .m_pa(sm_wr ? t_pa[1] : t_pa[0]), .m_cr2(d_cr2), .m_err(d_err), .forget(sabort),
        .tlb_flush(sflush), .tlb_flush_all(sflush_all), .tlb_inv(sinv), .inv_la(sinv_la),
        .c_v(sc_v), .c_wr(sc_wr), .c_pa(sc_pa), .c_be(sc_be), .c_wd(sc_wd), .c_ack(sc_ack), .c_rd(w_d),
        .go(sgo), .go_la(sgo_la), .stop(sstop), .stop_vector(svec), .stop_eip(seip), .cr2(scr2), .pf_err(serr),
        .ev(sev), .ev_vec(sev_vec), .ev_err(sev_err), .ev_eip(sev_eip));

    // Where fetching goes on: after a misprediction as soon as the branch has
    // executed, else when the oldest instruction has to be repeated
    always_comb begin
        go = boot || fp_abort || refetch || restart || sgo;
        go_la = sgo ? sgo_la : sys.base[1] + (boot ? rst_eip : fp_abort ? rt_u[0].next : refetch ? rt_u[0].eip : jtgt);
        go_rsp = boot || sgo ? '0 : refetch || fp_abort ? rt_u[0].rsp : ju.rsp;
        go_df = restart && !refetch ? ju.df : df;
        go_fps = restart && !refetch ? ju.fps : fps;
    end
    always_ff @(posedge clk) begin
        boot <= 0;
        for (int i = 0; i < 3; i++) if (rt_v[i]) df <= rt_u[i].df;
        if (sfl) df <= sdf;
        for (int i = 0; i < 3; i++) if (rt_v[i] && rt_u[i].last) fps <= rt_u[i].fps;
        if (fsw_init) begin fps.top <= 0; fps.empty <= 8'hff; end
        if (fps_we) begin fps.top <= fps_top; fps.empty <= fps_empty; end
        if (!rst_n && !warm) fps <= FPS_RESET;
        // Without protected mode every exception stops the core
        if (fault && !kind_sy) begin
            stopped <= 1; stop_eip <= rt_u[0].eip;
            stop_vec <= {22'b0, code[9:8] == 2'b11 ? {2'b0, code[7:0]} : code};
            cr2 <= fcr2; pf_err <= ferr;
        end
        if (sstop) begin stopped <= 1; stop_vec <= svec; stop_eip <= seip; cr2 <= scr2; pf_err <= serr; end
        if (!rst_n) begin boot <= 1; stopped <= 0; df <= 0; stop_vec <= 0; stop_eip <= 0; cr2 <= 0; pf_err <= 0; end
    end
    logic unused;
    assign unused = &{1'b0, flush, ju, sev, sev_vec, sev_err, sev_eip, e4.u, e4.a, e2.f, e3.f, e4.f};
endmodule
