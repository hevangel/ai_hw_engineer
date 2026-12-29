// Fetch and load/store unit with their caches, the page walker and the miss unit: everything between the core and the
// memory side (specification 9).
module k7_l1
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  pmode_t             mode,
    input  logic               d32,
    input  logic [31:0]        cs_base,
    input  logic               tlb_flush, tlb_flush_all, tlb_inv,
    input  logic [31:12]       tlb_lin,
    // Fetch: start, windows, predictions, redo
    input  logic               go,
    input  logic [31:0]        go_eip,
    output logic               flush, win_v,
    output win_t               win,
    input  logic               win_ready,
    output logic [31:0]        bp_eip,
    input  logic               bp_taken,
    input  logic [3:0]         bp_last,
    input  logic [31:0]        bp_target,
    input  logic               redo,
    input  logic [31:0]        redo_eip,
    input  cl_t                redo_cl,
    // Integer core
    input  logic               redirect,
    input  logic [31:0]        redirect_eip,
    input  cl_t                kill_cl, ret_cl,
    input  logic               trap, ret,
    input  exc_t               trap_exc,
    input  logic [31:0]        trap_eip,
    output logic               exc_v,
    output exc_t               exc,
    output pf_t                exc_pf,
    output logic [3:0]         ls_free,
    input  lsd_t [2:0]         lsd,
    input  lsa_t [2:0]         lsa,
    input  lss_t [2:0]         lss,
    input  lsf_t               lsf,
    output res_t [1:0]         ldr,
    output logic [1:0][63:0]   ldq,
    output logic [1:0]         ld_miss,
    output exc_t [1:0]         ld_exc,
    output logic [1:0]         st_v, st_sync,
    output tag_t [1:0]         st_tag,
    output exc_t [1:0]         st_exc,
    input  kill_t              kill,
    input  logic [2:0]         safe,
    input  logic               old_v,
    input  tag_t               old,
    output logic               ls_empty,
    // Memory side
    output logic               mr_v,
    output cmd_t               mr_cmd,
    output logic [2:0]         mr_id,
    output pline_t             mr_line,
    input  logic               mr_ready,
    input  logic               ma_v,
    input  logic [2:0]         ma_id, ma_n,
    input  logic [63:0]        ma_d,
    input  moesi_t             ma_st,
    output logic               mw_v, mw_probe,
    output pline_t             mw_line,
    output logic [2:0]         mw_n,
    output logic [63:0]        mw_d,
    input  logic               mw_ready,
    input  logic               pb_v, pb_inv,
    input  pline_t             pb_line,
    output logic               pb_done, pb_hit, pb_data
);
    pf_t                   ls_pf;
    logic [1:0][1:0][35:6] cl_line;
    logic [1:0][1:0]       cl_hit;
    pline_t                cs_line, cb_line, look, ln_a, ic_line;
    logic                  cs_busy, cb_busy, cs_wait;
    logic [1:0]            tw_v, tw_wr, tw_dirty, tw_done;
    logic [1:0][31:12]     tw_lin;
    logic                  tw_fault;
    logic [3:0]            tw_code;
    trans_t                tw_t;
    logic                  m_v, m_go, m_rv, m_rok, m_rgot;
    logic [35:3]           m_a;
    logic [63:0]           m_or, m_rd;
    logic [2:0]            m_rid;
    logic [1:0]            rq_v, rq_mod, rq_up, rq_move, rq_got, im_v;
    pline_t [1:0]          rq_line, im_line;
    logic [1:0][14:12]     rq_col;
    logic [1:0][2:0]       rq_id;
    logic [5:0]            ready;
    logic                  free, free1, gave_up, ln_v, ln_go, ln_r, ln_hit, ln_m, found, im_dv, im_did, ic_inv;
    dline_t                ln;
    logic [511:0]          ln_d;
    logic [8:0]            found_set;
    logic [2:0]            im_dn;
    logic [63:0]           im_d;
    assign tw_wr[1] = 1'b0;
    assign tw_dirty[1] = 1'b0;

    k7_fetch u_fetch (.clk, .rst_n, .mode, .d32, .cs_base, .tlb_flush, .tlb_flush_all, .tlb_inv, .tlb_lin, .go, .go_eip, .flush,
        .out_v(win_v), .out(win), .out_ready(win_ready), .bp_eip, .bp_taken, .bp_last, .bp_target, .redo, .redo_eip, .redo_cl,
        .redirect, .redirect_eip, .kill_cl, .trap, .trap_exc, .trap_eip, .ret, .ret_cl, .exc_v, .exc, .exc_pf, .ls_pf, .ls_empty,
        .cl_line, .cl_hit, .cs_line, .cs_busy, .cs_wait, .tw_v(tw_v[1]), .tw_lin(tw_lin[1]), .tw_done(tw_done[1]), .tw_fault, .tw_code,
        .tw_t, .im_v, .im_line, .im_dv, .im_did, .im_dn, .im_d, .ic_inv, .ic_line);
    k7_lsu u_lsu (.clk, .rst_n, .mode, .tlb_flush, .tlb_flush_all, .tlb_inv, .tlb_lin, .ls_free, .lsd, .lsa, .lss, .lsf, .ldr, .ldq,
        .ld_miss, .ld_exc, .st_v, .st_sync, .st_tag, .st_exc, .kill, .safe, .old_v, .old, .pf(ls_pf), .empty(ls_empty),
        .tw_v(tw_v[0]), .tw_lin(tw_lin[0]), .tw_wr(tw_wr[0]), .tw_dirty(tw_dirty[0]), .tw_done(tw_done[0]), .tw_fault, .tw_code, .tw_t,
        .m_v, .m_a, .m_or, .m_go, .m_rv, .m_rok, .m_rgot, .m_rd, .m_rid, .rq_v, .rq_mod, .rq_up, .rq_move, .rq_line, .rq_col, .rq_got, .rq_id,
        .mab_ready(ready), .mab_free(free), .gave_up, .ln_v, .ln, .ln_go, .ln_r, .ln_hit, .ln_m, .ln_a, .ln_d, .look, .found, .found_set,
        .cl_line, .cl_hit, .cs_line, .cb_line, .cs_busy, .cb_busy, .cs_wait);
    k7_walk u_walk (.clk, .rst_n, .mode, .rq_v(tw_v), .rq_lin(tw_lin), .rq_wr(tw_wr), .rq_dirty(tw_dirty), .rq_done(tw_done),
        .fault(tw_fault), .code(tw_code), .t(tw_t), .m_v, .m_a, .m_or, .m_go, .r_v(m_rv), .r_ok(m_rok), .r_d(m_rd), .r_got(m_rgot),
        .r_id(m_rid), .mab_ready(ready), .mab_free(free1));
    k7_miss u_miss (.clk, .rst_n, .rq_v, .rq_mod, .rq_up, .rq_move, .rq_line, .rq_col, .rq_got, .rq_id, .ready, .free, .free1, .gave_up, .ln_v, .ln, .ln_go, .ln_r,
        .ln_hit, .ln_m, .ln_a, .ln_d, .look, .found, .found_set, .im_v, .im_line, .im_ask(cb_line), .im_busy(cb_busy), .im_dv, .im_did,
        .im_dn, .im_d, .ic_inv, .ic_line, .mr_v, .mr_cmd, .mr_id, .mr_line, .mr_ready, .ma_v, .ma_id, .ma_n, .ma_d, .ma_st, .mw_v,
        .mw_probe, .mw_line, .mw_n, .mw_d, .mw_ready, .pb_v, .pb_inv, .pb_line, .pb_done, .pb_hit, .pb_data);
endmodule
