// The core of the K6 without microcode and branch prediction: fetch, decoders,
// execution engine, caches and TLBs. Mode, segment bases and predictions come from
// outside until the steps that build them.
module k6_core
    import k6_pkg::*;
(
    input  logic              clk, rst_n,
    // Mode
    input  logic              pg, wp, cd, nw, pse, ci, user,
    input  logic              a20m,              // clear bit 20 of addresses
    input  logic [31:0]       cr3,
    input  logic [7:0]        whcr,
    input  logic [15:0][31:0] base,
    input  logic              cs_d, ss_b, df, single, stop,
    input  logic              start,             // go to start_pc
    input  logic [31:0]       start_pc,
    input  logic              taken,             // prediction for a branch in the decoder
    input  logic              tlb_flush, tlb_inv,
    input  logic [19:0]       tlb_la,
    // Bus unit
    output logic              p_v,
    output preq_t             preq,
    input  logic              p_ready,
    input  prsp_t             prsp,
    input  snoop_t            sn,
    output sreply_t           sr,
    input  logic              ordered,           // no write is on its way
    input  logic              f_req, f_wb,       // empty the caches, with or without writing back
    output logic              f_done,
    // Special registers
    output logic [3:0]        sr_num,
    input  logic [31:0]       sr_rdata,
    output logic              sr_we,
    output logic [31:0]       sr_wdata,
    // Results
    output logic              commit, exc_v, restart, kill,
    output logic [1:0]        commit_n,
    output logic [31:0]       commit_ipc, exc_pc, exc_info,
    output logic [2:0]        exc_code,
    output logic              vector,            // the decoder needs the ROM
    output exc_t              vexc,
    output logic [31:0]       vpc,
    output logic              fault,             // of a fetch
    output logic [31:0]       fault_a,
    output logic [2:0]        fault_code,
    output stat_t             flags,
    output logic              idle               // no store on its way
);
    // ---- Fetch and decode ----
    logic [15:0][7:0] ib;
    pre_t [15:0]      ibp;
    logic [4:0]       avail;
    logic [31:0]      pc, ipc, br_seq, br_target, restart_pc;
    logic [3:0]       lpc, used, d_used, ilen0, second;
    logic [1:0]       count;
    logic [14:0]      sa1, sa2;
    logic             ready, valid, go, branch, jump, has_br, always_br, dec_smc;
    op_t [3:0]        ops;
    quad_t            quad;

    logic [28:0]      st_a, c2_a, l_a, c_a, c_va, d_la;
    logic             c2_v, i_use, i_hit, c_req, c_pcd, c_pwt, c_busy, c_v;
    logic [26:0]      i_fa;
    logic [31:0][7:0] i_data;
    pre_t [31:0]      i_pre, m_pre;
    logic [1:0]       w_req, w_done;
    logic [1:0][19:0] w_la;
    logic             w_wr, w_fault;
    logic [2:0]       w_code;
    logic [19:0]      w_page;
    tlbe_t            w_ent;

    k6_fetch fetch (.clk, .rst_n, .pg, .a20m, .user, .base(base[CS]), .cs_d, .restart(restart || start),
        .restart_pc(start ? start_pc : restart_pc), .jump, .jump_pc(br_target), .ib, .ibp, .avail, .pc, .lpc, .fault,
        .fault_a, .fault_code, .used, .taken(go), .sa1, .sa2, .st_addr(st_a[16:2]), .smc(dec_smc), .c2_v, .c2_a,
        .quiet(idle), .i_a(i_fa), .i_use, .i_hit, .i_data, .i_pre, .c_req, .c_pcd, .c_pwt, .c_a, .c_busy, .c_v, .c_va,
        .c_data(prsp.data), .w_req(w_req[1]), .w_la(w_la[1]), .w_done(w_done[1]), .w_fault, .w_code, .w_page, .w_ent,
        .tlb_flush, .tlb_inv, .tlb_la);

    k6_decode dec (.clk, .rst_n, .ib, .ibp, .avail, .pc, .lpc, .fetch_fault(fault), .cs_d, .ss_b, .eflags_df(df),
        .single, .fpu_na(1'b0), .mmx_ud(1'b0), .fpu_err(1'b0), .ras_top(32'd0), .flush(restart || start),
        .ready(go), .valid, .ops, .second, .count, .used(d_used), .ilen0, .ipc, .branch, .is_call(), .br_seq,
        .br_target, .vector, .exc(vexc), .v_two(), .v_op(), .v_modrm(), .v_rep(), .v_lock(), .v_env(), .v_seg());
    assign vpc = ipc;

    always_comb begin
        has_br    = 1'b0;
        always_br = 1'b0;
        for (int i = 0; i < 4; i++) if (ops[i].op[37:31] == {ID_SPEC, 4'd0}) begin
            has_br = 1'b1;
            if (ops[i].op[30:26] == CC_TRUE) always_br = 1'b1;
        end
    end
    logic follow;                                // the branch is predicted as taken; a call has no operation for it
    assign follow = branch && (taken || !has_br || always_br);
    assign go     = valid && !vector && ready && !restart && !start;
    assign used   = restart || start ? 4'd0 : valid && !go ? 4'd0 : d_used;
    assign jump   = go && follow;
    assign quad   = '{1'b1, 1'b0, second, count, ilen0, ipc, sa1, sa2};

    // ---- Execution ----
    logic        lu2_v, su2_v, su2_ready, su2_older, lu2_wait, lu2_done, lu2_fault, su2_done, su2_fault;
    logic        lu2_park, lm_done, lu2_safe, su2_safe, lm_safe, lu1_go, su1_go, st_go, st_adv;
    logic [2:0]  lu2_skip, lu2_code, su2_code;
    logic [37:0] lu1_op, su1_op;
    logic [31:0] lu1_ea, su1_ea, su2_data, su2_info;
    logic [63:0] lu2_data, lm_data;
    k6_exec exec (.clk, .rst_n, .in_v(go), .in_ops(ops), .in_quad(quad), .in_alt(follow ? br_seq : br_target),
        .in_untaken(branch && !follow), .ready, .lu2_v, .su2_v, .su2_ready, .su2_older, .lu2_wait, .lu2_skip, .lu2_op(),
        .su2_op(), .lu2_ea(), .su2_ea(), .su2_data, .lu2_done, .lu2_fault, .su2_done, .su2_fault,
        .lu2_data(lu2_data[31:0]), .su2_info, .lu2_code, .su2_code, .lu2_park, .lm_done, .lm_data(lm_data[31:0]),
        .lu2_safe, .su2_safe, .lm_safe, .lu1_go, .su1_go, .lu1_op, .su1_op, .lu1_ea, .su1_ea, .sr_num, .sr_rdata, .sr_we,
        .sr_wdata, .stop, .restart, .kill, .commit, .exc_v, .restart_pc, .commit_ipc, .exc_pc, .exc_info, .commit_n,
        .st_go, .st_adv, .dec_smc, .st_addr(st_a[16:2]), .dec_ipc(ipc), .exc_code, .flags);

    // ---- Load and store path ----
    logic          d_hit, s_we, s_req, s_pcd, s_pwt, s_nofill, s_done, s_wb, s_denied, l_req, l_pcd, l_pwt, l_v;
    logic          d_lock, d_rd, fill_v;
    logic [63:0]   d_data, s_data, l_data;
    logic [7:0]    s_be, l_be;
    mesi_t         s_state, s_new, d_state, d_new;
    logic [26:0]   fill_a, d_a, d_adr, i_a;
    logic          s_sect, d_vic, d_idx, d_vl, d_sect, d_set, d_put, d_clear, i_mhit, i_sect, i_inv, i_put, i_clear;
    logic [9:0]    d_ix;
    logic [255:0]  d_line, fill;
    k6_lsu lsu (.clk, .rst_n, .kill, .a20m, .ordered, .pg, .wp, .user, .cd, .nw, .base, .lu1_go, .su1_go, .lu1_op, .su1_op, .lu1_ea,
        .su1_ea, .lu2_v, .lu2_wait, .lu2_safe, .lu2_skip, .lu2_done, .lu2_fault, .lu2_park, .lu2_data, .lu2_code, .lm_safe,
        .lm_done, .lm_data, .su2_v, .su2_ready, .su2_older, .su2_safe, .su2_data({32'd0, su2_data}), .su2_done,
        .su2_fault, .su2_info, .su2_code, .st_go, .st_adv, .st_a, .idle, .c2_v, .c2_a, .d_la, .d_hit, .d_data, .s_state,
        .s_we, .s_be, .s_data, .s_new, .d_lock, .d_rd, .s_req, .s_pcd, .s_pwt, .s_nofill, .s_done, .s_wb, .s_denied, .l_req,
        .l_a, .l_be, .l_pcd, .l_pwt, .l_v, .l_data, .fill_v, .fill_a, .w_req(w_req[0]), .w_wr, .w_la(w_la[0]), .w_done(w_done[0]),
        .w_fault, .w_code, .w_ent, .tlb_flush, .tlb_inv, .tlb_la);
    k6_dcache dcache (.clk, .rst_n, .l_a(d_la), .l_hit(d_hit), .l_data(d_data), .s_a(c2_a), .s_state, .s_sect, .s_we, .s_be,
        .s_data, .s_new, .m_a(d_a), .m_vic(d_vic), .m_idx(d_idx), .m_vl(d_vl), .m_ix(d_ix), .m_state(d_state),
        .m_sect(d_sect), .m_adr(d_adr), .m_line(d_line), .m_set(d_set), .m_put(d_put), .m_new(d_new), .m_data(fill),
        .clear(d_clear));
    k6_icache icache (.clk, .rst_n, .f_a(i_fa), .f_use(i_use), .f_hit(i_hit), .f_data(i_data), .f_pre(i_pre), .m_a(i_a),
        .m_hit(i_mhit), .m_sect(i_sect), .m_inv(i_inv), .m_put(i_put), .m_data(fill), .m_pre, .clear(i_clear));
    k6_mem mem (.clk, .rst_n, .cd, .wp, .pse, .ci, .cr3(cr3[31:12]), .cr3_pcd(cr3[4]), .cr3_pwt(cr3[3]), .whcr, .s_req,
        .s_a(c2_a), .s_be, .s_data, .s_pcd, .s_pwt, .s_nofill, .s_state, .s_sect, .s_done, .s_wb, .s_denied, .l_req, .l_a, .l_be,
        .l_pcd, .l_pwt, .l_v, .l_data, .fill_v, .fill_a, .c_req, .c_a, .c_pcd, .c_pwt, .c_v, .c_va, .c_busy, .w_req, .w_la,
        .w_wr, .w_user({2{user}}), .w_done, .w_fault, .w_code, .w_page, .w_ent, .d_lock, .d_rd, .d_a, .d_vic, .d_idx,
        .d_vl, .d_ix, .d_state, .d_sect, .d_adr, .d_line, .d_set, .d_put, .d_clear, .d_new, .fill, .i_a,
        .i_hit(i_mhit), .i_sect, .i_inv, .i_put, .i_clear, .i_pre(m_pre), .sn, .sr,
        .f_req, .f_wb, .f_done, .p_v, .p(preq), .p_ready, .r(prsp));
endmodule
