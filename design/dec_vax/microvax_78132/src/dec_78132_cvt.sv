// DEC MicroVAX 78132 (DC337) Conversion Unit
// Supports CVT{B,W,L}{F,D,G}, CVT{F,D,G}{B,W,L}, CVTR{F,D,G}L, CVTFD/DF/FG/GF.

module dec_78132_cvt (
    input  logic [63:0] op_a,
    input  logic [1:0]  src_fmt,     // for CVTFF: source fp fmt; for CVTIF/FI: 0=B,1=W,2=L
    input  logic [1:0]  dst_fmt,
    input  logic [1:0]  mode,        // 0=CVTIF, 1=CVTFI (trunc), 2=CVTRFL (round), 3=CVTFF
    input  logic        fu_en,
    input  logic        iv_en,
    output logic [63:0] res,
    output logic [3:0]  cc_nzvc,
    output logic [3:0]  trap_code
);
    import dec_78132_pkg::*;

    fp_unpacked_t       u;
    logic signed [31:0] sval;
    logic [31:0]        uval;
    logic               sign;
    logic [5:0]         msb_pos;
    logic [55:0]        mant56;
    logic signed [12:0] exp_s;
    logic [69:0]        packed_res;
    logic [56:0]        mag_shift;
    logic [63:0]        mag64;
    logic               round_up;
    logic               ovf;
    logic signed [63:0] final_s;
    logic [5:0]         i;
    logic signed [13:0] sh;

    always_comb begin
        res        = 64'd0;
        cc_nzvc    = 4'b0100;
        trap_code  = FTRAP_NONE;
        u          = '0;
        sval       = 32'sd0;
        uval       = 32'd0;
        sign       = 1'b0;
        msb_pos    = 6'd0;
        mant56     = 56'd0;
        exp_s      = 13'sd0;
        packed_res = 70'd0;
        mag_shift  = 57'd0;
        mag64      = 64'd0;
        round_up   = 1'b0;
        ovf        = 1'b0;
        final_s    = 64'sd0;
        i          = 6'd0;
        sh         = 14'sd0;

        if (mode == 2'd0) begin
            // Integer (B/W/L) -> F/D/G
            if (src_fmt == 2'd0)      sval = {{24{op_a[7]}},  op_a[7:0]};
            else if (src_fmt == 2'd1) sval = {{16{op_a[15]}}, op_a[15:0]};
            else                      sval = $signed(op_a[31:0]);

            if (sval == 32'sd0) begin
                res     = 64'd0;
                cc_nzvc = 4'b0100;
            end else begin
                sign = sval[31];
                uval = sign ? (~op_a[31:0] + 32'd1) : op_a[31:0];
                if (src_fmt == 2'd0)      uval = sign ? (~{{24{op_a[7]}},  op_a[7:0]} + 32'd1)  : {{24{op_a[7]}},  op_a[7:0]};
                else if (src_fmt == 2'd1) uval = sign ? (~{{16{op_a[15]}}, op_a[15:0]} + 32'd1) : {{16{op_a[15]}}, op_a[15:0]};

                msb_pos = 6'd0;
                for (i = 6'd0; i < 6'd32; i = i + 6'd1) begin
                    if (uval[i[4:0]]) msb_pos = i;
                end
                exp_s  = $signed({7'd0, msb_pos}) + 13'sd1;
                mant56 = {uval, 24'd0} << (6'd31 - msb_pos);
                packed_res = fp_pack_full(sign, 1'b0, exp_s, {mant56, 1'b0}, dst_fmt, fu_en);
                trap_code  = packed_res[69:66];
                res        = packed_res[63:0];
                cc_nzvc    = {packed_res[65], packed_res[64], 2'b00};
            end
        end else if (mode == 2'd3) begin
            // Float -> Float (FD, DF, FG, GF)
            u = fp_unpack(op_a, src_fmt);
            if (u.is_resop) begin
                trap_code = FTRAP_RESOP;
                cc_nzvc   = 4'b0000;
            end else if (u.is_zero) begin
                res     = 64'd0;
                cc_nzvc = 4'b0100;
            end else begin
                // CVT{F,D} uses same bias; CVTFD is exact (no round bit lost),
                // CVTDF/CVTFG/CVTGF use biased rounding inside fp_pack_full.
                packed_res = fp_pack_full(u.sign, 1'b0, u.exp, {u.mant, 1'b0}, dst_fmt, fu_en);
                trap_code  = packed_res[69:66];
                res        = packed_res[63:0];
                cc_nzvc    = {packed_res[65], packed_res[64], 2'b00};
            end
        end else begin
            // Float -> Signed Integer (CVTFI truncate or CVTRFL round away from zero)
            u = fp_unpack(op_a, src_fmt);
            if (u.is_resop) begin
                trap_code = FTRAP_RESOP;
                cc_nzvc   = 4'b0000;
            end else if (u.is_zero) begin
                res     = 64'd0;
                cc_nzvc = 4'b0100;
            end else begin
                // Integer magnitude = floor(2^u.exp * mant / 2^56)
                // Shift {u.mant, 1'b0} (57 bits) so integer bit 0 lands at bit 1, round bit at bit 0.
                sh = 14'sd56 - $signed({u.exp[12], u.exp});
                if (u.exp > 13'sd87) begin
                    // Completely shifts past low 32 bits
                    ovf   = 1'b1;
                    mag64 = 64'd0;
                end else if (u.exp > 13'sd56) begin
                    // 57 <= exp <= 87: overflows, low 32 bits come from left-shifting mant
                    ovf   = 1'b1;
                    mag64 = {8'd0, u.mant} << (u.exp[6:0] - 7'd56);
                end else if (u.exp <= 13'sd0) begin
                    // |value| < 1.0: integer part is 0, round bit is 1 iff exp==0 (i.e. >= 0.5)
                    round_up = (mode == 2'd2) && (u.exp == 13'sd0);
                    mag64    = {63'd0, round_up};
                end else begin
                    // 1 <= exp <= 56: right-shift mant by (56 - exp)
                    mag_shift = {1'b0, u.mant} >> sh[5:0];
                    round_up  = (mode == 2'd2) && (sh > 14'sd0) && u.mant[sh[5:0] - 6'd1];
                    mag64     = {7'd0, mag_shift} + {63'd0, round_up};
                    if (u.exp > 13'sd32) ovf = 1'b1;
                end

                final_s = u.sign ? -$signed(mag64) : $signed(mag64);

                if (!ovf) begin
                    if (dst_fmt == 2'd0) begin
                        ovf = (final_s > 64'sd127) || (final_s < -64'sd128);
                    end else if (dst_fmt == 2'd1) begin
                        ovf = (final_s > 64'sd32767) || (final_s < -64'sd32768);
                    end else begin
                        ovf = (final_s > 64'sd2147483647) || (final_s < -64'sd2147483648);
                    end
                end

                if (dst_fmt == 2'd0) begin
                    res     = {56'd0, final_s[7:0]};
                    cc_nzvc = {final_s[7],  (final_s[7:0]  == 8'd0),  ovf, 1'b0};
                end else if (dst_fmt == 2'd1) begin
                    res     = {48'd0, final_s[15:0]};
                    cc_nzvc = {final_s[15], (final_s[15:0] == 16'd0), ovf, 1'b0};
                end else begin
                    res     = {32'd0, final_s[31:0]};
                    cc_nzvc = {final_s[31], (final_s[31:0] == 32'd0), ovf, 1'b0};
                end

                if (ovf && iv_en) begin
                    trap_code = FTRAP_IOVF;
                end
            end
        end
    end
endmodule
