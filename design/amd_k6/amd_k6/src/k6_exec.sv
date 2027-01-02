// The integer execution engine: scheduler, committed registers, register units
// X and Y, and the address stages of the load and the store unit. The data side
// of these two (caches, store queue, segments) is outside.
module k6_exec
    import k6_pkg::*;
#(
    parameter int GEN = 0       // 0: K6, 1 and 2: K6-2 (Model 8/[7:0] and 8/[F:8])
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        in_v,
    input  op_t [3:0]   in_ops,
    input  quad_t       in_quad,
    input  logic [31:0] in_alt,
    input  logic        in_untaken,
    output logic        ready,
    input  logic        quiet,
    output logic        u_restart, u_on, last,
    output logic        br_done, br_wrong,
    output logic        kl2, klm, ks2, sq_drop, sq_open,
    output logic [2:0]  sq_n,
    output bpi_t        br_from,
    output logic [11:0] u_addr, hset_a,
    output quad_t       u_from,
    output logic [1:0]  hset,
    // Execution stage 2 of load and store unit
    output logic        lu2_v, su2_v, su2_ready, su2_older, lu2_wait,
    output logic [2:0]  lu2_skip,
    output logic [37:0] lu2_op, su2_op,
    output logic [31:0] lu2_ea, su2_ea,
    output logic [63:0] su2_data,
    input  logic        lu2_done, lu2_fault, su2_done, su2_fault,
    input  logic [63:0] lu2_data,
    input  logic [31:0] su2_info,
    input  logic [5:0]  lu2_code, su2_code,
    input  logic        lu2_park, lm_done,
    input  logic [63:0] lm_data,
    output logic        lu2_safe, su2_safe, lm_safe,
    // What moves from stage 1 to stage 2 at the end of this clock
    output logic        lu1_go, su1_go,
    output logic [37:0] lu1_op, su1_op,
    output logic [31:0] lu1_ea, su1_ea,
    // Special registers
    output logic [4:0]  sr_num,
    output logic [5:0]  sr_typ,
    input  logic [31:0] sr_rdata,
    output logic        sr_we,
    output logic [31:0] sr_wdata,
    // Control
    input  logic        stop,
    output logic        restart, kill, commit, exc_v,
    output logic [31:0] restart_pc, commit_ipc, exc_pc, exc_info,
    output logic [1:0]  commit_n,
    output logic        st_go,
    input  logic        st_adv, dec_smc,
    input  logic [14:0] st_addr,
    input  logic [31:0] dec_ipc,
    output logic [5:0]  exc_code,
    output stat_t       flags,
    input  logic [1:0][3:0] met,
    output logic [3:0]  commit_met,
    output logic        none_left,
    output logic [31:0] sr_ipc,
    output logic        sr_a32, sr_d32,
    // Floating-point unit
    output logic        fp_v, fp_wait, sd_pop,
    output logic [37:0] fp_what,
    output logic [63:0] fp_data,
    output logic [31:0] fp_ip,
    output logic [10:0] fp_fop,
    output logic [2:0]  fp_n,
    input  logic        fp_ready, fp_busy, sd_v, sd_none,
    input  logic [63:0] sd,
    // MMX: the registers are the low 64 bits of those of the floating-point unit
    input  logic [7:0][63:0] mm_rf,
    output logic [3:0]       mm_we,      // in program order, the last write wins
    output logic [3:0][2:0]  mm_wa,
    output logic [3:0][63:0] mm_wd,
    output logic             mm_touch, mm_busy
);
    logic [8:0][4:0]  ra;
    logic [8:0][31:0] rd, rdh;
    logic [3:0]       we;
    logic [3:0][4:0]  wa;
    logic [3:0][2:0]  wbm;
    logic [3:0][31:0] wd, wdh;
    logic [31:0]      x1_ah, x1_bh;
    logic [31:0]      y1_ah, y1_bh;
    logic [63:0]      m_res, mul_res, my_res, td_res;
    logic             x_hold, y_hold;
    logic        x1_v, y1_v, x_no_stat, lu1_v, su1_v;
    logic [37:0] x1_op, y1_op;
    logic [31:0] x1_a, x1_b, y1_a, y1_b, x_res, y_res;
    logic [31:0] lu1_base, lu1_index, lu1_disp, su1_base, su1_index, su1_disp;
    stat_t       x1_flags, x_st, y_st;

    k6_sched #(.TWO(GEN != 0)) sched (.*);
    k6_regs regs (.*);
    if (GEN == 0) begin : one_mmu
        k6_mmx mmx (.clk, .op(x1_op), .src1({x1_ah, x1_a}), .src2({x1_bh, x1_b}), .res(m_res), .mul_res);
        assign {my_res, td_res} = '0;
    end else begin : two_mmu
        k6_mmx2 mmx (.clk, .x_op(x1_op), .xa({x1_ah, x1_a}), .xb({x1_bh, x1_b}), .y_op(y1_op), .ya({y1_ah, y1_a}), .yb({y1_bh, y1_b}),
            .y_v(y1_v), .y_hold, .x_res(m_res), .y_res(my_res), .mul_res, .td_res);
    end
    k6_rux rux (.clk, .v(x1_v && !kill && !is_meu(x1_op)), .op(x1_op), .src1(x1_a), .src2(x1_b), .flags(x1_flags), .stop,
        .res(x_res), .st(x_st), .no_stat(x_no_stat), .sr_num, .sr_rdata, .sr_we, .sr_typ, .sr_wdata);
    k6_ruy ruy (.op(y1_op), .src1(y1_a), .src2(y1_b), .cf(1'b0), .a(), .b(), .res(y_res), .st(y_st));

    function automatic logic [31:0] address(logic [37:0] op, logic [31:0] b, x, d);
        logic [31:0] s;
        s = b + (x << op[31:30]) + d;
        return op[25:24] == B2 ? {16'd0, s[15:0]} : s;
    endfunction
    assign lu1_ea = address(lu1_op, lu1_base, lu1_index, lu1_disp);
    assign su1_ea = address(su1_op, su1_base, su1_index, su1_disp);

    always_ff @(posedge clk) begin
        if (lu1_go) begin
            lu2_op <= lu1_op;
            lu2_ea <= lu1_ea;
        end
        if (su1_go) begin
            su2_op <= su1_op;
            su2_ea <= su1_ea;
        end
    end
endmodule
