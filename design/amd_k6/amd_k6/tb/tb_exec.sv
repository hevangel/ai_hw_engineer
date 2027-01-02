// Decoders and execution engine without caches: the C++ side supplies code,
// predicts branches at random and models the data memory. Groups of operations
// can also be fed directly.
module tb_exec
    import k6_pkg::*;
#(
    parameter int GEN = 0           // 1 and 2: K6-2, Model 8/[7:0] and 8/[F:8]
) (
    input  logic              clk, rst_n,
    // x86 code: a 128-byte window and the offset of the next byte
    input  logic              x86,
    input  logic [127:0][7:0] mem,
    input  logic [6:0]        at,
    input  logic [4:0]        avail,
    input  logic [31:0]       pc,
    input  logic              cs_d, ss_b, df, single, taken,
    output logic              fetched, vector,      // a group was taken; the decoder needs the ROM
    output logic [3:0]        used,
    output logic [31:0]       next_pc,
    // Operations
    input  logic              raw_v, raw_emc,
    input  logic [3:0][37:0]  raw_op,
    input  logic [3:0][31:0]  raw_val,
    input  logic [31:0]       raw_ipc, raw_alt,
    output logic              ready,
    // Memory
    output logic              lu2_v, su2_v, su2_ready, su2_older, lu2_wait,
    output logic [2:0]        lu2_skip,
    output logic [37:0]       lu2_op, su2_op,
    output logic [31:0]       lu2_ea, su2_ea,
    output logic [31:0]       su2_data,
    input  logic              lu2_done, lu2_fault, su2_done, su2_fault,
    input  logic [31:0]       lu2_data, su2_info,
    output logic [4:0]        sr_num,
    input  logic [31:0]       sr_rdata,
    output logic              sr_we,
    output logic [31:0]       sr_wdata,
    input  logic              stop,
    // Results
    output logic              restart, kill, commit, exc_v,
    output logic [31:0]       restart_pc, commit_ipc, exc_pc, exc_info,
    output logic [1:0]        commit_n,
    output logic              st_go, st_row4,
    input  logic              st_adv,
    // Loads that miss: the next one parks, and gets its data later
    input  logic              lu2_park, lm_done,
    input  logic [31:0]       lm_data,
    output logic              lu2_safe, su2_safe, lm_safe,
    // Discarded by a wrong branch
    output logic              kl2, klm, ks2, sq_drop,
    output logic [2:0]        sq_n,
    output logic [7:0]        flags,
    output logic              busy,
    // State of the test
    input  logic              set,                  // load the registers
    input  logic [23:0][31:0] set_regs,
    input  logic [7:0]        set_flags,
    output logic [23:0][31:0] regs,
    // Stages: for each entry, address and slot of the operation and
    // {issue X, issue Y, issue other, unit X} and state
    output logic [23:0][31:0] t_ipc,
    output logic [23:0][7:0]  t_stage,
    output logic               from4,
    output logic [23:0]       t_v
);
    pre_t [127:0]     p;
    logic [15:0][7:0] ib;
    pre_t [15:0]      ibp;
    op_t [3:0]        ops, d_ops;
    exc_t             x;
    quad_t            quad;
    stat_t            f;
    logic             d_valid, branch, in_v, take_x86;
    logic [3:0]       d_used, ilen0, second;
    logic [1:0]       count;
    logic [31:0]      ipc, br_seq, br_target;

    for (genvar q = 0; q < 16; q++) begin : pd
        logic [1:0][7:0] next;
        if (q % 4 == 3) assign next = 16'hffff;
        else assign next = mem[8*q+8 +: 2];
        k6_predecode #(.M8(GEN != 0)) u (.b(mem[8*q +: 8]), .next, .last(q % 4 == 3), .pre(p[8*q +: 8]));
    end
    always_comb
        for (int i = 0; i < 16; i++) begin
            logic [6:0] a;
            a = at + 7'(i);
            ib[a[3:0]]  = 5'(i) < avail ? mem[a] : 8'hf0 ^ 8'(i * 7);
            ibp[a[3:0]] = 5'(i) < avail ? p[a] : 5'h1f;
        end
    k6_decode #(.M8(GEN != 0)) dec (.fpu_quiet(1'b1), .clk, .rst_n, .ib, .ibp, .avail(x86 ? avail : 5'd0), .pc, .lpc(at[3:0]), .fetch_fault(1'b0), .cs_limit('1), .cs_d,
        .ss_b, .eflags_df(df), .single, .fpu_na(1'b0), .wait_na(1'b0), .fp_ins(), .v_fop(), .mmx_ud(1'b0), .fpu_err(1'b0),
        .ras_top(32'd0), .ras_v(1'b0), .ret(), .ret_pc(), .flush(restart || set), .ready(ready && !vector), .valid(d_valid), .ops(d_ops), .second, .count,
        .used(d_used), .ilen0, .ipc, .branch, .is_call(), .br_seq, .br_target, .vector, .exc(x), .v_two(),
        .v_op(), .v_modrm(), .v_rep(), .v_lock(), .v_env(), .v_seg());

    // A group that is fed directly may go on in the ROM; then this address is shown
    logic        u_on;
    logic [11:0] u_addr;
    logic [31:0] x86_pc;
    assign restart_pc = !x86 && u_on ? 32'(u_addr) : x86_pc;

    logic uncond;
    assign uncond  = d_ops[0].op[37:26] == {ID_SPEC, 4'd0, CC_TRUE} || d_ops[1].op[37:26] == {ID_SPEC, 4'd0, CC_TRUE} ||
        d_ops[2].op[37:26] == {ID_SPEC, 4'd0, CC_TRUE} || d_ops[3].op[37:26] == {ID_SPEC, 4'd0, CC_TRUE};
    logic call, go_taken;                           // CALL has no branch operation
    assign call     = branch && !has_brcond(d_ops);
    assign go_taken = taken || call || uncond;
    function automatic logic has_brcond(op_t [3:0] o);
        has_brcond = 1'b0;
        for (int i = 0; i < 4; i++) if (o[i].op[37:31] == {ID_SPEC, 4'd0}) has_brcond = 1'b1;
    endfunction

    assign take_x86 = x86 && d_valid && !vector;
    assign in_v     = !restart && (take_x86 || raw_v);
    assign ops      = x86 ? d_ops : raw;
    op_t [3:0] raw;
    for (genvar i = 0; i < 4; i++) assign raw[i] = {raw_op[i], raw_val[i]};
    always_comb begin
        quad       = '0;
        quad.v     = 1'b1;
        quad.last  = 1'b1;
        quad.emc   = !x86 && raw_emc;
        quad.count = x86 ? count : 2'd1;
        quad.ilen0 = x86 ? ilen0 : 4'd1;
        quad.ipc   = x86 ? ipc : raw_ipc;
        if (x86) quad.second = second;
    end
    assign fetched  = in_v && ready;
    assign used     = restart ? 4'd0 : d_valid ? (fetched ? d_used : 4'd0) : d_used;
    assign next_pc  = branch && d_valid ? (go_taken ? br_target : br_seq) : pc + 32'(used);

    // No x87 operations here
    logic [63:0] su2_data64;
    assign su2_data = su2_data64[31:0];
    // MMX registers, which the floating-point unit keeps in the core
    logic [7:0][63:0] mm_rf;
    logic [3:0]       mm_we;
    logic [3:0][2:0]  mm_wa;
    logic [3:0][63:0] mm_wd;
    always_ff @(posedge clk) begin
        if (set) mm_rf <= '0;
        for (int i = 0; i < 4; i++) if (mm_we[i]) mm_rf[mm_wa[i]] <= mm_wd[i];
    end
    k6_exec #(.GEN(GEN)) dut (.br_done(), .br_wrong(), .br_from(), .kl2, .klm, .ks2, .sq_drop, .sq_open(), .sq_n, .mm_rf, .mm_we, .mm_wa, .mm_wd, .mm_touch(), .mm_busy(),
        .fp_v(), .fp_wait(), .sd_pop(), .fp_what(), .fp_data(), .fp_ip(), .fp_fop(), .fp_n(), .fp_ready(1'b1), .fp_busy(1'b0),
        .sd_v(1'b1), .sd_none(1'b0), .sd(64'd0), .clk, .rst_n, .in_v, .in_ops(ops), .in_quad(quad),
        .in_alt(x86 ? (go_taken ? br_seq : br_target) : raw_alt), .in_untaken(x86 && branch && !go_taken), .ready, .quiet(1'b1),
        .u_restart(), .u_on, .last(), .u_addr, .hset_a(), .u_from(), .hset(), .sr_typ(), .lu2_v, .su2_v, .su2_ready, .su2_older,
        .lu2_wait, .lu2_skip, .lu2_op, .su2_op, .lu2_ea, .su2_ea, .su2_data(su2_data64), .lu2_done, .lu2_fault, .su2_done,
        .su2_fault, .lu2_data({32'd0, lu2_data}), .su2_info, .sr_num, .sr_rdata, .sr_we, .sr_wdata, .stop, .restart, .kill, .commit,
        .exc_v, .restart_pc(x86_pc), .commit_ipc, .exc_pc, .exc_info, .commit_n, .flags(f),
        .st_go, .st_adv, .st_addr(15'h7fff), .dec_smc(1'b0), .dec_ipc(32'd0), .exc_code(), .lu2_code(6'd0), .su2_code(6'd0),
        .lu2_park, .lm_done, .lm_data({32'd0, lm_data}), .lu2_safe, .su2_safe, .lm_safe, .lu1_go(), .su1_go(), .lu1_op(), .su1_op(), .lu1_ea(),
        .su1_ea());
    assign flags = f;
    assign st_row4 = dut.sched.st_sel[7:4] == 4'd0;
    always_comb begin
        busy = 1'b0;
        for (int r = 0; r < 6; r++) busy |= dut.sched.q[r].v;
        from4 = dut.sched.from4;
        for (int i = 0; i < 24; i++) begin
            regs[i]    = dut.regs.r[i];
            t_ipc[i]   = {dut.sched.q[i / 4].ipc[29:0], 2'(3 - i % 4)};
            t_v[i]     = dut.sched.q[i / 4].v;
            t_stage[i] = {dut.sched.ix[i], dut.sched.iy[i], dut.sched.il[i] | dut.sched.is[i], dut.sched.e[i].x,
                          dut.sched.e[i].state};
        end
    end
    always_ff @(posedge clk) if (set) begin
        for (int i = 0; i < 24; i++) dut.regs.r[i] <= set_regs[i];
        dut.sched.flags <= set_flags;
    end
endmodule
