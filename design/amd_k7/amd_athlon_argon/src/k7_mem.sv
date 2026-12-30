// The memory system between core and bus: k7_l1 and k7_l2 (specification 9).
module k7_mem
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  pmode_t             mode,
    input  logic               d32,
    input  logic [31:0]        cs_base,
    input  logic               tlb_flush, tlb_flush_all, tlb_inv,
    input  logic [31:12]       tlb_lin,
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
    // Memory types, write buffers, L2
    input  logic               cd,
    input  logic               ty_we,
    input  logic [31:0]        ty_a,
    input  logic [63:0]        ty_d,
    output logic [63:0]        ty_q,
    output logic               ty_known, ty_bad,
    input  logic               wc_close,
    output logic               wc_empty,
    input  logic               l2_on,           // ASSUMPTION A4
    input  logic [1:0]         l2_ratio,
    output logic               l2_one, l2_two,
    // RAMs of the L2
    output logic               ram_tick, ram_ce, ram_we,
    output logic [15:0]        ram_a,
    output logic [71:0]        ram_d,
    input  logic [71:0]        ram_q,
    // Memory side: reads and writes past the caches
    output logic               ur_v,
    output part_t              ur,
    input  logic               ur_ready,
    input  logic               ua_v,
    input  logic [63:0]        ua_d,
    output logic               pw_v,
    output part_t              pw,
    output logic [2:0]         pw_n,
    output logic [7:0]         pw_be,
    output logic [63:0]        pw_d,
    output logic               pw_last,
    input  logic               pw_ready,
    // Memory side: lines, probes
    output logic               sr_v,
    output cmd_t               sr_cmd,
    output logic [2:0]         sr_id,
    output pline_t             sr_line,
    output logic               sr_io,
    input  logic               sr_ready,
    input  logic               sa_v,
    input  logic [2:0]         sa_id, sa_n,
    input  logic [63:0]        sa_d,
    input  moesi_t             sa_st,
    output logic               sw_v, sw_probe,
    output pline_t             sw_line,
    output logic [2:0]         sw_n,
    output logic [63:0]        sw_d,
    input  logic               sw_ready,
    input  logic               sp_v, sp_inv,
    input  pline_t             sp_line,
    output logic               sp_done, sp_hit, sp_data
);
    logic        mr_v, mr_io, mr_ready, ma_v, mw_v, mw_probe, mw_ready, pb_v, pb_inv, pb_done, pb_hit, pb_data, mg_v, mg_done;
    cmd_t        mr_cmd;
    logic [3:0]  mr_id, ma_id;
    pline_t      mr_line, mw_line, pb_line;
    logic [2:0]  ma_n, mw_n;
    logic [63:0] ma_d, mw_d, mg_d;
    moesi_t      ma_st;
    logic [35:3] mg_a;
    logic [7:0]  mg_be;

    k7_l1 u_l1 (.*);
    k7_l2 u_l2 (.clk, .rst_n, .on(l2_on), .ratio(l2_ratio), .mr_v, .mr_cmd, .mr_id, .mr_line, .mr_io, .mr_ready, .ma_v, .ma_id, .ma_n,
        .ma_d, .ma_st, .mw_v, .mw_probe, .mw_line, .mw_n, .mw_d, .mw_ready, .pb_v, .pb_inv, .pb_line, .pb_done, .pb_hit, .pb_data,
        .mg_v, .mg_a, .mg_be, .mg_d, .mg_done, .sr_v, .sr_cmd, .sr_id, .sr_line, .sr_io, .sr_ready, .sa_v, .sa_id, .sa_n, .sa_d,
        .sa_st, .sw_v, .sw_probe, .sw_line, .sw_n, .sw_d, .sw_ready, .sp_v, .sp_inv, .sp_line, .sp_done, .sp_hit, .sp_data,
        .ram_tick, .ram_ce, .ram_we, .ram_a, .ram_d, .ram_q, .err_one(l2_one), .err_two(l2_two));
endmodule
