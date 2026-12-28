// DEC MicroVAX 78132 (DC337 / 78132-GA) Floating-Point Coprocessor Top Level
// Synchronous valid/ready coprocessor interface matching MicroVAX 78032 host CPU.

module dec_78132 (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        cmd_valid,
    output logic        cmd_ready,
    input  logic [5:0]  cmd_op,     // dec_78132_pkg::fpu_op_e
    input  logic [1:0]  cmd_fmt,    // 0=F, 1=D, 2=G
    input  logic [63:0] op_a,       // 1st operand (for SUB/DIV: subtrahend/divisor per VAX!)
    input  logic [63:0] op_b,       // 2nd operand (for SUB/DIV: minuend/dividend per VAX!)
    input  logic [31:0] op_c,       // CVT src_fmt/dst_size, EMOD ext bits, EMUL addend
    input  logic        fu_en,      // PSL<FU>
    input  logic        iv_en,      // PSL<IV>

    output logic        resp_valid,
    output logic [63:0] res_lo,
    output logic [31:0] res_hi,     // EMOD integer part or EDIV remainder
    output logic [3:0]  cc_nzvc,
    output logic [3:0]  trap_code
);
    import dec_78132_pkg::*;

    typedef enum logic [1:0] {
        ST_IDLE = 2'd0,
        ST_MD   = 2'd1,
        ST_RESP = 2'd2
    } state_e;

    state_e             state;
    logic [5:0]         op_r;
    logic [1:0]         fmt_r;
    logic [31:0]        op_a_lo_r;
    logic [63:0]        op_b_r;
    logic [31:0]        op_c_r;
    logic               fu_en_r, iv_en_r;
    logic               ua_sign_r, ub_sign_r;
    logic signed [12:0] ua_exp_r, ub_exp_r;

    // Unpacked combinational inputs for incoming command
    fp_unpacked_t ua_in, ub_in;
    assign ua_in = fp_unpack(op_a, cmd_fmt);
    assign ub_in = fp_unpack(op_b, cmd_fmt);

    // Note VAX operand order: SUB a, b => b - a; DIV a, b => b / a
    logic [63:0] addsub_res;
    logic [3:0]  addsub_cc;
    logic [3:0]  addsub_trap;

    dec_78132_addsub u_addsub (
        .a         (ub_in),
        .b         (ua_in),
        .is_sub    (cmd_op == FOP_SUB),
        .fmt       (cmd_fmt),
        .fu_en     (fu_en),
        .res       (addsub_res),
        .cc_nzvc   (addsub_cc),
        .trap_code (addsub_trap)
    );

    logic [1:0]  cvt_mode;
    logic [1:0]  cvt_src_fmt;
    logic [1:0]  cvt_dst_fmt;
    logic [63:0] cvt_res;
    logic [3:0]  cvt_cc;
    logic [3:0]  cvt_trap;

    always_comb begin
        case (cmd_op)
            FOP_CVTIF:  begin cvt_mode = 2'd0; cvt_src_fmt = op_c[1:0]; cvt_dst_fmt = cmd_fmt;   end
            FOP_CVTFI:  begin cvt_mode = 2'd1; cvt_src_fmt = cmd_fmt;   cvt_dst_fmt = op_c[1:0]; end
            FOP_CVTRFL: begin cvt_mode = 2'd2; cvt_src_fmt = cmd_fmt;   cvt_dst_fmt = 2'd2;      end
            default:    begin cvt_mode = 2'd3; cvt_src_fmt = op_c[1:0]; cvt_dst_fmt = cmd_fmt;   end
        endcase
    end

    dec_78132_cvt u_cvt (
        .op_a      (op_a),
        .src_fmt   (cvt_src_fmt),
        .dst_fmt   (cvt_dst_fmt),
        .mode      (cvt_mode),
        .fu_en     (fu_en),
        .iv_en     (iv_en),
        .res       (cvt_res),
        .cc_nzvc   (cvt_cc),
        .trap_code (cvt_trap)
    );

    // Iterative multiply/divide engine
    logic         md_start, md_is_div, md_done;
    logic [63:0]  md_a, md_a_hi, md_b;
    logic [127:0] md_prod;
    logic [63:0]  md_quot, md_rem;
    /* verilator lint_off PINCONNECTEMPTY */
    dec_78132_muldiv u_muldiv (
        .clk     (clk),
        .rst_n   (rst_n),
        .start   (md_start),
        .is_div  (md_is_div),
        .op_a    (md_a),
        .op_a_hi (md_a_hi),
        .op_b    (md_b),
        .busy    (),
        .done    (md_done),
        .prod    (md_prod),
        .quot    (md_quot),
        .rem     (md_rem)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    assign cmd_ready = (state == ST_IDLE);

    // Prepare muldiv inputs for incoming command
    logic [63:0] emod_mulr_ext;
    logic [63:0] emod_muld_ext;
    always_comb begin
        if (cmd_fmt == FMT_F) begin
            // 24b mantissa in [55:32] + 8b extension in op_c[7:0]
            emod_mulr_ext = {ua_in.mant[55:32], op_c[7:0], 32'd0};
            emod_muld_ext = {ub_in.mant[55:32], 40'd0};
        end else if (cmd_fmt == FMT_D) begin
            emod_mulr_ext = {ua_in.mant, op_c[7:0]};
            emod_muld_ext = {ub_in.mant, 8'd0};
        end else begin
            // G: 53b mantissa in [55:3] + 11b extension in op_c[15:5] (per VAX ARM & SIMH)
            emod_mulr_ext = {ua_in.mant[55:3], op_c[15:5]};
            emod_muld_ext = {ub_in.mant[55:3], 11'd0};
        end
    end

    // Decode absolute values for integer mul/div
    logic [31:0] a32_abs, b32_abs;
    logic [63:0] num64_abs;
    always_comb begin
        a32_abs   = op_a[31] ? (~op_a[31:0] + 32'd1) : op_a[31:0];
        b32_abs   = op_b[31] ? (~op_b[31:0] + 32'd1) : op_b[31:0];
        num64_abs = op_b[63] ? (~op_b + 64'd1)       : op_b;
    end

    // Result formatting after md_done (all temporaries module-scoped for lint cleanliness)
    logic [63:0]        md_res_lo;
    logic [31:0]        md_res_hi;
    logic [3:0]         md_cc;
    logic [3:0]         md_trap;

    logic               r_sign;
    logic signed [12:0] r_exp;
    logic [56:0]        r_mant;
    logic [69:0]        pk;
    logic signed [12:0] p_exp;
    logic [127:0]       p_norm;
    logic [31:0]        int_mag;
    logic signed [31:0] int_s;
    logic               int_ovf;
    logic [127:0]       frac_bits;
    logic [127:0]       int_tmp;
    logic [6:0]         f_shl;
    logic [6:0]         idx;
    logic signed [12:0] f_exp;
    logic [127:0]       f_norm;
    logic [63:0]        p_abs;
    logic signed [63:0] p_s;
    logic signed [63:0] c_s;
    logic signed [63:0] tot;
    logic               q_neg;
    logic               r_neg;
    logic               ovf;
    logic signed [31:0] q_s32;
    logic signed [31:0] r_s32;
    logic               _unused_md;

    always_comb begin
        md_res_lo  = 64'd0;
        md_res_hi  = 32'd0;
        md_cc      = 4'b0100;
        md_trap    = FTRAP_NONE;
        r_sign     = 1'b0;
        r_exp      = 13'sd0;
        r_mant     = 57'd0;
        pk         = 70'd0;
        p_exp      = 13'sd0;
        p_norm     = 128'd0;
        int_mag    = 32'd0;
        int_s      = 32'sd0;
        int_ovf    = 1'b0;
        frac_bits  = 128'd0;
        int_tmp    = 128'd0;
        f_shl      = 7'd0;
        idx        = 7'd0;
        f_exp      = 13'sd0;
        f_norm     = 128'd0;
        p_abs      = 64'd0;
        p_s        = 64'sd0;
        c_s        = 64'sd0;
        tot        = 64'sd0;
        q_neg      = 1'b0;
        r_neg      = 1'b0;
        ovf        = 1'b0;
        q_s32      = 32'sd0;
        r_s32      = 32'sd0;
        _unused_md = (|md_rem[63:32]) | (|op_b_r[62:32]);

        case (op_r)
            FOP_MUL: begin
                r_sign = ua_sign_r ^ ub_sign_r;
                if (md_prod[127]) begin
                    r_exp  = ua_exp_r + ub_exp_r;
                    r_mant = md_prod[127:71];
                end else begin
                    r_exp  = ua_exp_r + ub_exp_r - 13'sd1;
                    r_mant = md_prod[126:70];
                end
                pk        = fp_pack_full(r_sign, 1'b0, r_exp, r_mant, fmt_r, fu_en_r);
                md_trap   = pk[69:66];
                md_res_lo = pk[63:0];
                md_cc     = {pk[65], pk[64], 2'b00};
            end

            FOP_DIV: begin
                r_sign = ua_sign_r ^ ub_sign_r;
                if (md_quot[63]) begin
                    r_exp  = ub_exp_r - ua_exp_r + 13'sd1;
                    r_mant = md_quot[63:7];
                end else begin
                    r_exp  = ub_exp_r - ua_exp_r;
                    r_mant = md_quot[62:6];
                end
                pk        = fp_pack_full(r_sign, 1'b0, r_exp, r_mant, fmt_r, fu_en_r);
                md_trap   = pk[69:66];
                md_res_lo = pk[63:0];
                md_cc     = {pk[65], pk[64], 2'b00};
            end

            FOP_EMOD: begin
                r_sign = ua_sign_r ^ ub_sign_r;
                if (md_prod[127]) begin
                    p_exp  = ua_exp_r + ub_exp_r;
                    p_norm = md_prod;
                end else begin
                    p_exp  = ua_exp_r + ub_exp_r - 13'sd1;
                    p_norm = md_prod << 1;
                end
                if (p_exp <= 13'sd0) begin
                    int_mag   = 32'd0;
                    frac_bits = p_norm;
                    f_exp     = p_exp;
                end else if (p_exp > 13'sd32) begin
                    int_ovf   = 1'b1;
                    int_mag   = 32'd0;
                    frac_bits = 128'd0;
                    f_exp     = 13'sd0;
                end else begin
                    int_tmp    = p_norm >> (8'd128 - {1'b0, p_exp[6:0]});
                    _unused_md = _unused_md | (|int_tmp[127:32]);
                    int_mag    = int_tmp[31:0];
                    if ((!r_sign && int_mag[31]) || (r_sign && (int_mag > 32'h8000_0000))) begin
                        int_ovf = 1'b1;
                    end
                    frac_bits = p_norm << p_exp[6:0];
                    f_exp     = 13'sd0;
                end

                int_s     = r_sign ? -$signed(int_mag) : $signed(int_mag);
                md_res_hi = int_s[31:0];

                if (frac_bits == 128'd0) begin
                    pk = {FTRAP_NONE, 1'b0, 1'b1, 64'd0};
                end else begin
                    f_shl = 7'd127;
                    for (idx = 7'd0; idx < 7'd127; idx = idx + 7'd1) begin
                        if (frac_bits[idx]) f_shl = 7'd127 - idx;
                    end
                    if (frac_bits[127]) f_shl = 7'd0;
                    f_norm     = frac_bits << f_shl;
                    _unused_md = _unused_md | (|f_norm[70:0]);
                    pk = fp_pack_full(r_sign, 1'b0, f_exp - $signed({6'd0, f_shl}), f_norm[127:71], fmt_r, fu_en_r);
                end

                md_res_lo = pk[63:0];
                if (int_ovf) begin
                    md_cc   = {pk[65], pk[64], 1'b1, 1'b0};
                    md_trap = (iv_en_r) ? FTRAP_IOVF : pk[69:66];
                end else begin
                    md_cc   = {pk[65], pk[64], 2'b00};
                    md_trap = pk[69:66];
                end
            end

            FOP_MULL: begin
                p_abs     = md_prod[63:0];
                p_s       = (op_a_lo_r[31] ^ op_b_r[31]) ? -$signed(p_abs) : $signed(p_abs);
                ovf       = (p_s[63:31] != {33{p_s[31]}});
                md_res_lo = {32'd0, p_s[31:0]};
                md_cc     = {p_s[31], (p_s[31:0] == 32'd0), ovf, 1'b0};
                if (ovf && iv_en_r) md_trap = FTRAP_IOVF;
            end

            FOP_EMUL: begin
                p_abs     = md_prod[63:0];
                p_s       = (op_a_lo_r[31] ^ op_b_r[31]) ? -$signed(p_abs) : $signed(p_abs);
                c_s       = {{32{op_c_r[31]}}, op_c_r};
                tot       = p_s + c_s;
                md_res_lo = tot;
                md_cc     = {tot[63], (tot == 64'd0), 2'b00};
            end

            FOP_DIVL: begin
                q_neg = op_a_lo_r[31] ^ op_b_r[31];
                ovf   = (op_b_r[31:0] == 32'h8000_0000) && (op_a_lo_r == 32'hFFFF_FFFF);
                q_s32 = q_neg ? -$signed(md_quot[31:0]) : $signed(md_quot[31:0]);
                if (ovf) begin
                    md_res_lo = {32'd0, 32'h8000_0000};
                    md_cc     = 4'b1010;
                    if (iv_en_r) md_trap = FTRAP_IOVF;
                end else begin
                    md_res_lo = {32'd0, q_s32};
                    md_cc     = {q_s32[31], (q_s32 == 32'd0), 2'b00};
                end
            end

            FOP_EDIV: begin
                q_neg = op_a_lo_r[31] ^ op_b_r[63];
                r_neg = op_b_r[63];
                ovf   = (md_quot > (q_neg ? 64'h0000_0000_8000_0000 : 64'h0000_0000_7FFF_FFFF));
                q_s32 = q_neg ? -$signed(md_quot[31:0]) : $signed(md_quot[31:0]);
                r_s32 = r_neg ? -$signed(md_rem[31:0])  : $signed(md_rem[31:0]);
                if (ovf) begin
                    md_res_lo = {32'd0, op_b_r[31:0]};
                    md_res_hi = 32'd0;
                    md_cc     = {op_b_r[31], (op_b_r[31:0] == 32'd0), 2'b10};
                    md_trap   = iv_en_r ? FTRAP_IOVF : FTRAP_NONE;
                end else begin
                    md_res_lo = {32'd0, q_s32};
                    md_res_hi = r_s32;
                    md_cc     = {q_s32[31], (q_s32 == 32'd0), 2'b00};
                end
            end

            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= ST_IDLE;
            resp_valid <= 1'b0;
            res_lo     <= 64'd0;
            res_hi     <= 32'd0;
            cc_nzvc    <= 4'd0;
            trap_code  <= FTRAP_NONE;
            md_start   <= 1'b0;
            md_is_div  <= 1'b0;
            md_a       <= 64'd0;
            md_a_hi    <= 64'd0;
            md_b       <= 64'd0;
            op_r       <= FOP_NOP;
            fmt_r      <= FMT_F;
            op_a_lo_r  <= 32'd0;
            op_b_r     <= 64'd0;
            op_c_r     <= 32'd0;
            fu_en_r    <= 1'b0;
            iv_en_r    <= 1'b0;
            ua_sign_r  <= 1'b0;
            ub_sign_r  <= 1'b0;
            ua_exp_r   <= 13'sd0;
            ub_exp_r   <= 13'sd0;
        end else begin
            resp_valid <= 1'b0;
            md_start   <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if (cmd_valid) begin
                        op_r      <= cmd_op;
                        fmt_r     <= cmd_fmt;
                        op_a_lo_r <= op_a[31:0];
                        op_b_r    <= op_b;
                        op_c_r    <= op_c;
                        fu_en_r   <= fu_en;
                        iv_en_r   <= iv_en;
                        ua_sign_r <= ua_in.sign;
                        ub_sign_r <= ub_in.sign;
                        ua_exp_r  <= ua_in.exp;
                        ub_exp_r  <= ub_in.exp;
                        res_hi    <= 32'd0;

                        case (cmd_op)
                            FOP_ADD, FOP_SUB: begin
                                res_lo     <= addsub_res;
                                cc_nzvc    <= addsub_cc;
                                trap_code  <= addsub_trap;
                                resp_valid <= 1'b1;
                            end

                            FOP_CMP: begin
                                if (ua_in.is_resop || ub_in.is_resop) begin
                                    res_lo    <= 64'd0;
                                    cc_nzvc   <= 4'b0000;
                                    trap_code <= FTRAP_RESOP;
                                end else begin
                                    logic [1:0] cmp_c;
                                    cmp_c = fp_cmp_code(ua_in, ub_in);
                                    res_lo    <= 64'd0;
                                    cc_nzvc   <= {(cmp_c == 2'b01), (cmp_c == 2'b00), 2'b00};
                                    trap_code <= FTRAP_NONE;
                                end
                                resp_valid <= 1'b1;
                            end

                            FOP_TST: begin
                                if (ua_in.is_resop) begin
                                    res_lo    <= 64'd0;
                                    cc_nzvc   <= 4'b0000;
                                    trap_code <= FTRAP_RESOP;
                                end else if (ua_in.is_zero) begin
                                    res_lo    <= 64'd0;
                                    cc_nzvc   <= 4'b0100;
                                    trap_code <= FTRAP_NONE;
                                end else begin
                                    res_lo    <= 64'd0;
                                    cc_nzvc   <= {ua_in.sign, 3'b000};
                                    trap_code <= FTRAP_NONE;
                                end
                                resp_valid <= 1'b1;
                            end

                            FOP_MOV, FOP_MNEG: begin
                                if (ua_in.is_resop) begin
                                    res_lo    <= 64'd0;
                                    cc_nzvc   <= 4'b0000;
                                    trap_code <= FTRAP_RESOP;
                                end else if (ua_in.is_zero) begin
                                    res_lo    <= 64'd0;
                                    cc_nzvc   <= 4'b0100;
                                    trap_code <= FTRAP_NONE;
                                end else begin
                                    logic s_out;
                                    s_out = (cmd_op == FOP_MNEG) ? ~ua_in.sign : ua_in.sign;
                                    if (cmd_fmt == FMT_F) begin
                                        res_lo <= {32'd0, op_a[31:16], s_out, op_a[14:0]};
                                    end else begin
                                        res_lo <= {op_a[63:16], s_out, op_a[14:0]};
                                    end
                                    cc_nzvc   <= {s_out, 3'b000};
                                    trap_code <= FTRAP_NONE;
                                end
                                resp_valid <= 1'b1;
                            end

                            FOP_CVTIF, FOP_CVTFI, FOP_CVTRFL, FOP_CVTFF: begin
                                res_lo     <= cvt_res;
                                cc_nzvc    <= cvt_cc;
                                trap_code  <= cvt_trap;
                                resp_valid <= 1'b1;
                            end

                            FOP_MUL: begin
                                if (ua_in.is_resop || ub_in.is_resop) begin
                                    res_lo     <= 64'd0;
                                    cc_nzvc    <= 4'b0000;
                                    trap_code  <= FTRAP_RESOP;
                                    resp_valid <= 1'b1;
                                end else if (ua_in.is_zero || ub_in.is_zero) begin
                                    res_lo     <= 64'd0;
                                    cc_nzvc    <= 4'b0100;
                                    trap_code  <= FTRAP_NONE;
                                    resp_valid <= 1'b1;
                                end else begin
                                    md_start  <= 1'b1;
                                    md_is_div <= 1'b0;
                                    md_a      <= {ua_in.mant, 8'd0};
                                    md_b      <= {ub_in.mant, 8'd0};
                                    state     <= ST_MD;
                                end
                            end

                            FOP_EMOD: begin
                                if (ua_in.is_resop || ub_in.is_resop) begin
                                    res_lo     <= 64'd0;
                                    res_hi     <= 32'd0;
                                    cc_nzvc    <= 4'b0000;
                                    trap_code  <= FTRAP_RESOP;
                                    resp_valid <= 1'b1;
                                end else if (ua_in.is_zero || ub_in.is_zero) begin
                                    res_lo     <= 64'd0;
                                    res_hi     <= 32'd0;
                                    cc_nzvc    <= 4'b0100;
                                    trap_code  <= FTRAP_NONE;
                                    resp_valid <= 1'b1;
                                end else begin
                                    md_start  <= 1'b1;
                                    md_is_div <= 1'b0;
                                    md_a      <= emod_mulr_ext;
                                    md_b      <= emod_muld_ext;
                                    state     <= ST_MD;
                                end
                            end

                            FOP_DIV: begin
                                if (ua_in.is_resop || ub_in.is_resop) begin
                                    res_lo     <= 64'd0;
                                    cc_nzvc    <= 4'b0000;
                                    trap_code  <= FTRAP_RESOP;
                                    resp_valid <= 1'b1;
                                end else if (ua_in.is_zero) begin
                                    res_lo     <= 64'd0;
                                    cc_nzvc    <= 4'b0000;
                                    trap_code  <= FTRAP_FDIVZ;
                                    resp_valid <= 1'b1;
                                end else if (ub_in.is_zero) begin
                                    res_lo     <= 64'd0;
                                    cc_nzvc    <= 4'b0100;
                                    trap_code  <= FTRAP_NONE;
                                    resp_valid <= 1'b1;
                                end else begin
                                    md_start  <= 1'b1;
                                    md_is_div <= 1'b1;
                                    md_a_hi   <= {9'd0, ub_in.mant[55:1]};
                                    md_a      <= {ub_in.mant[0], 63'd0};
                                    md_b      <= {8'd0, ua_in.mant};
                                    state     <= ST_MD;
                                end
                            end

                            FOP_MULL, FOP_EMUL: begin
                                md_start  <= 1'b1;
                                md_is_div <= 1'b0;
                                md_a      <= {32'd0, a32_abs};
                                md_b      <= {32'd0, b32_abs};
                                state     <= ST_MD;
                            end

                            FOP_DIVL: begin
                                if (op_a[31:0] == 32'd0) begin
                                    res_lo     <= op_b;
                                    cc_nzvc    <= 4'b0010;
                                    trap_code  <= FTRAP_IDIVZ;
                                    resp_valid <= 1'b1;
                                end else begin
                                    md_start  <= 1'b1;
                                    md_is_div <= 1'b1;
                                    md_a_hi   <= 64'd0;
                                    md_a      <= {32'd0, b32_abs};
                                    md_b      <= {32'd0, a32_abs};
                                    state     <= ST_MD;
                                end
                            end

                            FOP_EDIV: begin
                                if (op_a[31:0] == 32'd0) begin
                                    res_lo     <= op_b;
                                    res_hi     <= 32'd0;
                                    cc_nzvc    <= 4'b0010;
                                    trap_code  <= FTRAP_IDIVZ;
                                    resp_valid <= 1'b1;
                                end else begin
                                    md_start  <= 1'b1;
                                    md_is_div <= 1'b1;
                                    md_a_hi   <= 64'd0;
                                    md_a      <= num64_abs;
                                    md_b      <= {32'd0, a32_abs};
                                    state     <= ST_MD;
                                end
                            end

                            default: begin
                                res_lo     <= 64'd0;
                                cc_nzvc    <= 4'b0000;
                                trap_code  <= FTRAP_NONE;
                                resp_valid <= 1'b1;
                            end
                        endcase
                    end
                end

                ST_MD: begin
                    if (md_done) begin
                        res_lo     <= md_res_lo;
                        res_hi     <= md_res_hi;
                        cc_nzvc    <= md_cc;
                        trap_code  <= md_trap;
                        resp_valid <= 1'b1;
                        state      <= ST_IDLE;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

`ifdef FORMAL
    logic past_valid;
    initial past_valid = 1'b0;
    always_ff @(posedge clk) past_valid <= 1'b1;

    // Never assert resp_valid on the cycle immediately after active-low reset
    always_ff @(posedge clk) begin
        if (past_valid && !$past(rst_n)) begin
            assert(!resp_valid);
            assert(cmd_ready);
        end
    end
`endif

endmodule
