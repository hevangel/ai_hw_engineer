// DEC MicroVAX 78132 (DC337) Combinational Add/Sub Datapath (F/D/G)
// Uses 64-bit extended fraction ({mant[55:0], 8'b0}) plus sticky bit for exact
// borrow-aware subtraction and VAX biased rounding (round half away from zero).

module dec_78132_addsub (
    input  dec_78132_pkg::fp_unpacked_t a,
    input  dec_78132_pkg::fp_unpacked_t b,
    input  logic                        is_sub, // compute a - b when 1, a + b when 0
    input  logic [1:0]                  fmt,
    input  logic                        fu_en,
    output logic [63:0]                 res,
    output logic [3:0]                  cc_nzvc,
    output logic [3:0]                  trap_code
);
    import dec_78132_pkg::*;

    logic               b_sign;
    logic               swap;
    fp_unpacked_t       hi, lo;
    logic signed [13:0] exp_diff;
    logic [63:0]        hi_ext, lo_ext, lo_shifted;
    logic               sticky;
    logic [64:0]        sum_ext;
    logic               res_sign;
    logic               res_zero;
    logic signed [12:0] res_exp;
    logic [56:0]        res_mant_r;
    logic [69:0]        packed_res;
    logic [6:0]         shl_amt;
    logic [63:0]        norm_ext;
    logic [6:0]         i;
    logic               _unused_bits;

    always_comb begin
        b_sign     = b.is_zero ? 1'b0 : (b.sign ^ is_sub);
        res        = 64'd0;
        cc_nzvc    = 4'b0100;
        trap_code  = FTRAP_NONE;
        swap       = 1'b0;
        hi         = a;
        lo         = b;
        lo.sign    = b_sign;
        exp_diff   = 14'sd0;
        hi_ext     = 64'd0;
        lo_ext     = 64'd0;
        lo_shifted = 64'd0;
        sticky     = 1'b0;
        sum_ext    = 65'd0;
        res_sign   = 1'b0;
        res_zero   = 1'b1;
        res_exp    = 13'sd0;
        res_mant_r = 57'd0;
        shl_amt    = 7'd0;
        norm_ext   = 64'd0;
        packed_res = 70'd0;
        i          = 7'd0;
        _unused_bits = hi.is_zero | hi.is_resop | lo.is_zero | lo.is_resop;

        if (a.is_resop || b.is_resop) begin
            trap_code = FTRAP_RESOP;
            cc_nzvc   = 4'b0000;
        end else if (a.is_zero && b.is_zero) begin
            res     = 64'd0;
            cc_nzvc = 4'b0100;
        end else if (a.is_zero) begin
            packed_res = fp_pack_full(b_sign, 1'b0, b.exp, {b.mant, 1'b0}, fmt, fu_en);
            trap_code  = packed_res[69:66];
            res        = packed_res[63:0];
            cc_nzvc    = {packed_res[65], packed_res[64], 2'b00};
        end else if (b.is_zero) begin
            packed_res = fp_pack_full(a.sign, 1'b0, a.exp, {a.mant, 1'b0}, fmt, fu_en);
            trap_code  = packed_res[69:66];
            res        = packed_res[63:0];
            cc_nzvc    = {packed_res[65], packed_res[64], 2'b00};
        end else begin
            // Choose operand with larger magnitude as hi
            if (a.exp < b.exp) begin
                swap = 1'b1;
            end else if ((a.exp == b.exp) && (a.mant < b.mant)) begin
                swap = 1'b1;
            end else begin
                swap = 1'b0;
            end

            if (swap) begin
                hi = b;
                hi.sign = b_sign;
                lo = a;
            end else begin
                hi = a;
                lo = b;
                lo.sign = b_sign;
            end

            exp_diff = $signed({hi.exp[12], hi.exp}) - $signed({lo.exp[12], lo.exp});
            hi_ext   = {hi.mant, 8'd0};
            lo_ext   = {lo.mant, 8'd0};

            if (exp_diff >= 14'sd64) begin
                lo_shifted = 64'd0;
                sticky     = (lo_ext != 64'd0);
            end else if (exp_diff > 14'sd0) begin
                lo_shifted = lo_ext >> exp_diff[5:0];
                sticky     = ((lo_ext & ((64'd1 << exp_diff[5:0]) - 64'd1)) != 64'd0);
            end else begin
                lo_shifted = lo_ext;
                sticky     = 1'b0;
            end

            res_sign = hi.sign;

            if (hi.sign == lo.sign) begin
                // Magnitude add
                sum_ext = {1'b0, hi_ext} + {1'b0, lo_shifted};
                if (sum_ext[64]) begin
                    res_exp    = hi.exp + 13'sd1;
                    res_mant_r = sum_ext[64:8];
                end else begin
                    res_exp    = hi.exp;
                    res_mant_r = sum_ext[63:7];
                end
                res_zero = 1'b0;
            end else begin
                // Magnitude subtract (hi >= lo), propagate sticky as borrow
                sum_ext = {1'b0, hi_ext} - {1'b0, lo_shifted} - {64'd0, sticky};
                if (sum_ext[63:0] == 64'd0) begin
                    res_zero   = 1'b1;
                    res_sign   = 1'b0;
                    res_exp    = 13'sd0;
                    res_mant_r = 57'd0;
                end else begin
                    res_zero = 1'b0;
                    // Find leading 1 position in sum_ext[63:0]
                    shl_amt = 7'd63;
                    for (i = 7'd0; i < 7'd64; i = i + 7'd1) begin
                        if (sum_ext[i]) begin
                            shl_amt = 7'd63 - i;
                        end
                    end
                    norm_ext     = sum_ext[63:0] << shl_amt[5:0];
                    _unused_bits = _unused_bits | (|norm_ext[6:0]);
                    res_exp      = hi.exp - $signed({6'd0, shl_amt});
                    res_mant_r   = norm_ext[63:7];
                end
            end

            packed_res = fp_pack_full(res_sign, res_zero, res_exp, res_mant_r, fmt, fu_en);
            trap_code  = packed_res[69:66];
            res        = packed_res[63:0];
            cc_nzvc    = {packed_res[65], packed_res[64], 2'b00};
        end
    end
endmodule
