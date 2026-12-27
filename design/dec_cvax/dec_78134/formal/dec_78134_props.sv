// Formal properties for DEC MicroVAX 78134 (DC337) combinational & top-level paths
module dec_78134_props (
    input logic        clk,
    input logic        rst_n,
    input logic        cmd_valid,
    input logic [5:0]  cmd_op,
    input logic [1:0]  cmd_fmt,
    input logic [63:0] op_a,
    input logic [63:0] op_b,
    input logic [31:0] op_c,
    input logic        fu_en,
    input logic        iv_en
);
    import dec_78134_pkg::*;

`ifdef FORMAL_CVT
    wire [1:0] fmt_ok = (cmd_fmt == 2'd3) ? FMT_F : cmd_fmt;
    fp_unpacked_t ua, uf;
    assign ua = fp_unpack(op_a, fmt_ok);
    assign uf = fp_unpack({32'd0, op_a[31:0]}, FMT_F);

    logic [63:0] cvt_fd_res, cvt_df_res, cvt_resop_res, cvt_if0_res;
    logic [3:0]  cvt_fd_cc, cvt_df_cc, cvt_resop_cc, cvt_if0_cc;
    logic [3:0]  cvt_fd_tr, cvt_df_tr, cvt_resop_tr, cvt_if0_tr;

    dec_78134_cvt u_fd (
        .op_a({32'd0, op_a[31:0]}), .src_fmt(FMT_F), .dst_fmt(FMT_D), .mode(2'd3),
        .fu_en(1'b0), .iv_en(1'b0), .res(cvt_fd_res), .cc_nzvc(cvt_fd_cc), .trap_code(cvt_fd_tr)
    );
    dec_78134_cvt u_df (
        .op_a(cvt_fd_res), .src_fmt(FMT_D), .dst_fmt(FMT_F), .mode(2'd3),
        .fu_en(1'b0), .iv_en(1'b0), .res(cvt_df_res), .cc_nzvc(cvt_df_cc), .trap_code(cvt_df_tr)
    );
    dec_78134_cvt u_rop (
        .op_a(op_a), .src_fmt(fmt_ok), .dst_fmt(2'd2), .mode(2'd1),
        .fu_en(fu_en), .iv_en(iv_en), .res(cvt_resop_res), .cc_nzvc(cvt_resop_cc), .trap_code(cvt_resop_tr)
    );
    dec_78134_cvt u_if0 (
        .op_a(64'd0), .src_fmt(op_c[1:0]), .dst_fmt(fmt_ok), .mode(2'd0),
        .fu_en(fu_en), .iv_en(iv_en), .res(cvt_if0_res), .cc_nzvc(cvt_if0_cc), .trap_code(cvt_if0_tr)
    );

    always_comb begin
        // CVTFD -> CVTDF round-trips every non-resop non-zero F-float losslessly
        if (!uf.is_resop && !uf.is_zero) begin
            assert(cvt_fd_tr == FTRAP_NONE);
            assert(cvt_df_tr == FTRAP_NONE);
            assert(cvt_df_res == {32'd0, op_a[31:0]});
        end
        // CVTFI on resop faults
        if (ua.is_resop) begin
            assert(cvt_resop_tr == FTRAP_RESOP);
        end
        // CVTIF of 0 yields 0 with Z=1
        assert(cvt_if0_res == 64'd0);
        assert(cvt_if0_cc  == 4'b0100);
        assert(cvt_if0_tr  == FTRAP_NONE);
    end
`endif

`ifdef FORMAL_ADDSUB
    fp_unpacked_t ua_f, ub_f;
    assign ua_f = fp_unpack({32'd0, op_a[31:0]}, FMT_F);
    assign ub_f = fp_unpack({32'd0, op_b[31:0]}, FMT_F);

    logic [63:0] add_ab, add_ba, add_00, sub_aa;
    logic [3:0]  cc_ab, cc_ba, cc_00, cc_aa;
    logic [3:0]  tr_ab, tr_ba, tr_00, tr_aa;

    dec_78134_addsub u_ab (
        .a(ua_f), .b(ub_f), .is_sub(1'b0), .fmt(FMT_F), .fu_en(fu_en),
        .res(add_ab), .cc_nzvc(cc_ab), .trap_code(tr_ab)
    );
    dec_78134_addsub u_ba (
        .a(ub_f), .b(ua_f), .is_sub(1'b0), .fmt(FMT_F), .fu_en(fu_en),
        .res(add_ba), .cc_nzvc(cc_ba), .trap_code(tr_ba)
    );
    dec_78134_addsub u_00 (
        .a(fp_unpack(64'd0, FMT_F)), .b(fp_unpack(64'd0, FMT_F)), .is_sub(1'b0), .fmt(FMT_F), .fu_en(fu_en),
        .res(add_00), .cc_nzvc(cc_00), .trap_code(tr_00)
    );
    dec_78134_addsub u_aa (
        .a(ua_f), .b(ua_f), .is_sub(1'b1), .fmt(FMT_F), .fu_en(fu_en),
        .res(sub_aa), .cc_nzvc(cc_aa), .trap_code(tr_aa)
    );

    always_comb begin
        // Reserved operand always faults on addsub
        if (ua_f.is_resop || ub_f.is_resop) begin
            assert(tr_ab == FTRAP_RESOP);
        end
        // F-float commutativity of floating addition
        assert(add_ab == add_ba);
        assert(cc_ab  == cc_ba);
        assert(tr_ab  == tr_ba);
        // Self-subtraction yields canonical zero with Z=1, N=0
        if (!ua_f.is_resop) begin
            assert(sub_aa == 64'd0);
            assert(cc_aa  == 4'b0100);
            assert(tr_aa  == FTRAP_NONE);
        end
        // 0 + 0 yields canonical zero
        assert(add_00 == 64'd0);
        assert(cc_00  == 4'b0100);
        assert(tr_00  == FTRAP_NONE);
    end
`endif

`ifdef FORMAL_TOP
    logic        cmd_ready, resp_valid;
    logic [63:0] res_lo;
    logic [31:0] res_hi;
    logic [3:0]  cc_nzvc, trap_code;

    dec_78134 u_dut (
        .clk(clk), .rst_n(rst_n),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready),
        .cmd_op(cmd_op), .cmd_fmt(cmd_fmt),
        .op_a(op_a), .op_b(op_b), .op_c(op_c),
        .fu_en(fu_en), .iv_en(iv_en),
        .resp_valid(resp_valid), .res_lo(res_lo), .res_hi(res_hi),
        .cc_nzvc(cc_nzvc), .trap_code(trap_code)
    );

    logic past_valid;
    initial past_valid = 1'b0;
    always_ff @(posedge clk) past_valid <= 1'b1;

    always_ff @(posedge clk) begin
        if (!past_valid) assume(!rst_n);
        else             assume(rst_n);
        assume(cmd_fmt != 2'd3);
    end

    always_ff @(posedge clk) begin
        if (past_valid && !$past(rst_n)) begin
            assert(cmd_ready);
            assert(!resp_valid);
        end
        // Single-cycle ops complete immediately next cycle
        if (past_valid && $past(rst_n) && $past(cmd_valid && cmd_ready)) begin
            if ($past(cmd_op) == FOP_ADD || $past(cmd_op) == FOP_SUB ||
                $past(cmd_op) == FOP_CMP || $past(cmd_op) == FOP_TST ||
                $past(cmd_op) == FOP_MOV || $past(cmd_op) == FOP_MNEG) begin
                assert(resp_valid);
                assert(cmd_ready);
            end
            // Division by zero F-float returns FTRAP_FDIVZ in 1 cycle
            if ($past(cmd_op) == FOP_DIV && $past(cmd_fmt) == FMT_F &&
                ($past(op_a[14:7]) == 8'd0) && !$past(op_a[15]) &&
                !(($past(op_b[14:7]) == 8'd0) && $past(op_b[15]))) begin
                assert(resp_valid);
                assert(trap_code == FTRAP_FDIVZ);
            end
            // MOV preserves zero canonicalization and sign flag
            if ($past(cmd_op) == FOP_MOV && $past(cmd_fmt) == FMT_F &&
                ($past(op_a[14:7]) == 8'd0) && !$past(op_a[15])) begin
                assert(resp_valid);
                assert(res_lo == 64'd0);
                assert(cc_nzvc == 4'b0100);
                assert(trap_code == FTRAP_NONE);
            end
        end

        // Non-vacuity covers
        if (past_valid && rst_n) begin
            cover(resp_valid && trap_code == FTRAP_RESOP);
            cover(resp_valid && trap_code == FTRAP_FOVF);
            cover(resp_valid && trap_code == FTRAP_FDIVZ);
            cover(resp_valid && trap_code == FTRAP_FUVF);
            cover(!cmd_ready); // iterative mul/div engine launched
            cover(resp_valid && cmd_ready);
            cover($past(!cmd_ready) && resp_valid); // radix-16 mul completes within cover depth
        end
    end
`endif
endmodule
