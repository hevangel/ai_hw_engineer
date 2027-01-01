// Fetch and load/store unit with their caches, the page walker, the miss unit, memory types, write buffers and uncached
// accesses: everything between the core and the L2 (specification 9).
module k7_l1
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  pmode_t             mode,
    input  logic               d32,
    input  logic [31:0]        cs_base, cs_limit,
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
    input  logic               exact,
    input  logic               pd_v,            // PDPTEs for a new CR3
    input  logic [31:3]        pd_a,
    output pdpt_t              pd,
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
    output logic               re_v,            // a load that has to be done again (specification 9.10)
    output tag_t               re_tag,
    output tag_t [1:0]         st_tag,
    output exc_t [1:0]         st_exc,
    input  kill_t              kill,
    input  logic [2:0]         safe,
    input  logic               old_v,
    input  tag_t               old,
    output logic               ls_empty,
    // Memory types: CR0.CD, writes of registers
    input  logic               cd,
    input  logic               ty_we,
    input  logic [31:0]        ty_a,
    input  logic [63:0]        ty_d,
    output logic [63:0]        ty_q,
    output logic               ty_known, ty_bad,
    // Write buffers: close the open one (OPT table 9); they are empty
    input  logic               wc_close,
    output logic               wc_empty,
    // Uncached reads and writes
    output logic               ur_v,
    output part_t              ur,
    input  logic               ur_ready,
    input  logic               ua_v,
    input  logic [63:0]        ua_d,
    output logic               pw_v, pw_strict,
    output part_t              pw,
    output logic [2:0]         pw_n,
    output logic [7:0]         pw_be,
    output logic [63:0]        pw_d,
    output logic               pw_last,
    input  logic               pw_ready,
    output logic               mg_v,
    output logic [35:3]        mg_a,
    output logic [7:0]         mg_be,
    output logic [63:0]        mg_d,
    input  logic               mg_done,
    // L2
    output logic               mr_v,
    output cmd_t               mr_cmd,
    output logic [3:0]         mr_id,
    output pline_t             mr_line,
    output logic               mr_io,
    input  logic               mr_ready,
    input  logic               ma_v,
    input  logic [3:0]         ma_id,
    input  logic [2:0]         ma_n,
    input  logic [63:0]        ma_d,
    input  moesi_t             ma_st,
    output logic               mw_v, mw_probe,
    output pline_t             mw_line,
    output logic [2:0]         mw_n,
    output logic [63:0]        mw_d,
    output logic               mw_sh,
    input  logic               mw_ready,
    input  logic               pb_v, pb_inv, pb_rd,
    input  moesi_t             pb_to,
    input  pline_t             pb_line,
    output logic               pb_done, pb_hit, pb_data,
    output moesi_t             pb_st,
    // Write buffers of the bus: lines of which the system has not fetched all data; one that others must see in order
    input  logic [3:0]         bh_v,
    input  pline_t [3:0]       bh_line,
    input  logic               bh_strict,
    // Every line of the D-cache leaves (without the L2); the I-cache is emptied
    input  logic               all_v, all_drop,
    output logic               all_done,
    input  logic               ic_clear,
    // For the counters
    output pm_ls_t             pm_ls,
    output pm_ms_t             pm_ms,
    output pm_ft_t             pm_ft
);
    pf_t                   ls_pf;
    logic [1:0][1:0][35:6] cl_line;
    logic [1:0][1:0]       cl_hit, cl_v;
    moesi_t                ln_st;
    logic                  sn_v, wc_none, keep, steady, lk_wait;
    pline_t                sn_line;
    pline_t                cs_line, cb_line, look, ln_a, ic_line;
    logic                  cs_busy, cb_busy, cs_wait;
    logic [1:0]            tw_v, tw_wr, tw_sup, tw_dirty, tw_done;
    logic [1:0][31:12]     tw_lin;
    logic                  tw_fault;
    logic [3:0]            tw_code;
    trans_t                tw_t;
    logic                  m_v, m_go, m_rv, m_rok, m_rgot;
    logic [35:3]           m_a;
    logic [63:0]           m_or, m_rd;
    logic [2:0]            m_rid;
    logic [1:0]            rq_v, rq_mod, rq_up, rq_move, rq_got, im_v;
    logic              rq_alone;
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
    // Types, uncached accesses, write buffers
    page_t                 ty_page;
    logic [2:0]            ty_pat;
    logic                  ty_four, ty_whole, ty_changed, flush_all;
    mem_t                  ty_mem, u_mem;
    logic                  u_v, u_set, u_go, u_done, setting;
    logic [7:0]            u_be;
    logic [63:0]           u_d;
    logic                  un_v, un_strict, un_keep, un_took, uh_v, uh_st, fl_v, fl_done, wt_v, wt_ok, close, wb_close;
    logic [4:0]            un_i, uh_i;
    try_t                  un;
    logic [63:0]           uh_d;
    pline_t                fl_line, wt_line, wb_last;
    logic                  wb_v, wb_io, wb_ok, wb_fits, wb_strict, wb_room, wb_open, x_v, x_go;
    comb_t                 wb_kind;
    logic [35:3]           wb_a;
    logic [7:0]            wb_be, x_be;
    logic [63:0]           wb_d, x_d;
    logic [3:0]            hb_v;
    pline_t [3:0]          hb_line;
    part_t                 x;
    logic [2:0]            x_n;
    logic [1:0]            rq_sh, rq_io, im_nc, im_io;
    assign wc_empty = wc_none && bh_v == '0;
    assign flush_all = tlb_flush_all || ty_changed;     // ASSUMPTION A39
    assign tw_wr[1] = 1'b0;
    assign tw_dirty[1] = 1'b0;
    assign tw_sup[1] = 1'b0;

    k7_fetch u_fetch (.clk, .rst_n, .mode, .d32, .cs_base, .cs_limit, .tlb_flush, .tlb_flush_all(flush_all), .tlb_inv, .tlb_lin, .go, .go_eip, .flush,
        .out_v(win_v), .out(win), .out_ready(win_ready), .bp_eip, .bp_taken, .bp_last, .bp_target, .redo, .redo_eip, .redo_cl,
        .redirect, .redirect_eip, .kill_cl, .trap, .trap_exc, .trap_eip, .exact, .ret, .ret_cl, .exc_v, .exc, .exc_pf, .ls_pf, .ls_empty,
        .cl_line, .cl_v, .cl_hit, .cs_line, .cs_busy, .cs_wait, .tw_v(tw_v[1]), .tw_lin(tw_lin[1]), .tw_done(tw_done[1]), .tw_fault, .tw_code,
        .tw_t, .im_v, .im_line, .im_nc, .im_io, .im_dv, .im_did, .im_dn, .im_d, .ic_inv, .ic_line, .ic_clear, .pm(pm_ft));
    k7_lsu u_lsu (.clk, .rst_n, .mode, .tlb_flush, .tlb_flush_all(flush_all), .tlb_inv, .tlb_lin, .ls_free, .lsd, .lsa, .lss, .lsf, .ldr, .ldq,
        .ld_miss, .ld_exc, .st_v, .st_sync, .st_tag, .st_exc, .kill, .safe, .old_v, .old, .pf(ls_pf), .empty(ls_empty),
        .tw_v(tw_v[0]), .tw_lin(tw_lin[0]), .tw_wr(tw_wr[0]), .tw_sup(tw_sup[0]), .tw_dirty(tw_dirty[0]), .tw_done(tw_done[0]), .tw_fault, .tw_code, .tw_t,
        .m_v, .m_a, .m_or, .m_go, .m_rv, .m_rok, .m_rgot, .m_rd, .m_rid, .rq_v, .rq_mod, .rq_up, .rq_sh, .rq_io, .rq_move, .rq_alone, .rq_line, .rq_col, .rq_got, .rq_id,
        .un_v, .un_strict, .un_i, .un, .un_keep, .un_took, .uh_v, .uh_st, .uh_i, .uh_d, .wb_v, .wb_io, .wb_kind, .wb_a, .wb_be, .wb_d,
        .wb_ok, .wb_fits, .wb_strict(wb_strict || bh_strict), .wb_room, .wt_v, .wt_line, .wt_ok, .mab_ready(ready), .mab_free(free), .gave_up, .ln_v, .ln, .ln_go, .ln_r, .ln_hit, .ln_m, .ln_st, .sn_v, .sn_line, .re_v, .re_tag, .ln_a, .ln_d, .look, .found, .found_set,
        .cl_line, .cl_v, .cl_hit, .cs_line, .cb_line, .cs_busy, .cb_busy, .cs_wait, .keep, .lk_wait, .steady, .wb_none(wc_empty), .pm(pm_ls));
    k7_walk u_walk (.clk, .rst_n, .mode, .rq_v(tw_v), .rq_lin(tw_lin), .rq_wr(tw_wr), .rq_sup(tw_sup), .rq_dirty(tw_dirty), .rq_done(tw_done),
        .fault(tw_fault), .code(tw_code), .t(tw_t), .pd_v, .pd_a, .pd, .m_v, .m_a, .m_or, .m_go, .r_v(m_rv), .r_ok(m_rok), .r_d(m_rd), .r_got(m_rgot),
        .r_id(m_rid), .mab_ready(ready), .mab_free(free1), .u_v, .u_set, .u_mem, .u_be, .u_go, .u_done, .u_d, .setting, .ty_page,
        .ty_pat, .ty_four, .ty_mem, .ty_whole);
    k7_miss u_miss (.clk, .rst_n, .rq_v, .rq_mod, .rq_up, .rq_move, .rq_alone, .rq_sh, .rq_io, .rq_line, .rq_col, .rq_got, .rq_id, .ready, .free, .free1, .gave_up, .ln_v, .ln, .ln_go, .ln_r,
        .ln_hit, .ln_m, .ln_st, .sn_v, .sn_line, .ln_a, .ln_d, .look, .found, .found_set, .im_v, .im_line, .im_nc, .im_io, .im_ask(cb_line), .im_busy(cb_busy), .im_dv, .im_did,
        .im_dn, .im_d, .ic_inv, .ic_line, .fl_v, .fl_line, .fl_done, .wt_v, .wt_line, .wt_ok, .wb_v({bh_v, hb_v}),
        .wb_line({bh_line, hb_line}), .wb_open, .wb_last, .wb_close, .mr_v, .mr_cmd, .mr_id, .mr_line, .mr_io, .mr_ready, .ma_v, .ma_id, .ma_n, .ma_d, .ma_st, .mw_v,
        .mw_probe, .mw_sh, .mw_line, .mw_n, .mw_d, .mw_ready, .pb_v, .pb_inv, .pb_to, .pb_rd, .pb_line, .pb_done, .pb_hit, .pb_data, .pb_st, .all_v, .all_drop, .all_done, .keep, .steady, .pm(pm_ms));

    k7_mtrr #(.N(1)) u_mtrr (.clk, .rst_n, .cd, .we(ty_we), .a(ty_a), .d(ty_d), .q(ty_q), .known(ty_known), .bad(ty_bad),
        .changed(ty_changed), .page(ty_page), .pat(ty_pat), .flat(!mode.pg), .four(ty_four), .mem(ty_mem), .whole(ty_whole));
    k7_unc u_unc (.clk, .rst_n, .ls_v(un_v), .ls_i(un_i), .ls_a(un), .ls_strict(un_strict), .keep(un_keep), .took(un_took),
        .h_v(uh_v), .h_st(uh_st), .h_i(uh_i), .h_d(uh_d), .wk_v(u_v), .wk_set(u_set), .wk_mem(u_mem), .wk_a(m_a), .wk_or(m_or),
        .wk_be(u_be), .wk_go(u_go), .wk_done(u_done), .wk_d(u_d), .fl_v, .fl_line, .fl_done, .wb_v({bh_v, hb_v}), .wb_line({bh_line, hb_line}),
        .wb_empty(wc_empty), .close, .x_v, .x, .x_n, .x_be, .x_d, .x_go, .ur_v, .ur, .ur_ready, .ua_v, .ua_d);
    k7_wcb u_wcb (.clk, .rst_n, .w_v(wb_v), .w_kind(wb_kind), .w_io(wb_io), .w_a(wb_a), .w_be(wb_be), .w_d(wb_d), .w_ok(wb_ok),
        .w_fits(wb_fits), .close(close || wb_close || wc_close || setting || lk_wait), .h_v(hb_v), .h_line(hb_line), .open(wb_open),
        .open_line(wb_last), .strict(wb_strict), .empty(wc_none), .room(wb_room), .mg_v, .mg_a, .mg_be, .mg_d, .mg_done,
        .x_v, .x, .x_n, .x_be, .x_d, .x_go, .pw_v, .pw_strict, .pw, .pw_n, .pw_be, .pw_d, .pw_last, .pw_ready);
endmodule
