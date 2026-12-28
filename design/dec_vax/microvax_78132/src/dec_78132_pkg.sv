// DEC MicroVAX 78132 (DC337) Floating-Point Coprocessor Package
// Sources:
//   DEC VAX Architecture Reference Manual (EY-3459E-DP, 1987), Ch. 2-3
//   Bidermann et al., Digital Technical Journal 1(2), March 1986

package dec_78132_pkg;

    typedef enum logic [1:0] {
        FMT_F = 2'd0,
        FMT_D = 2'd1,
        FMT_G = 2'd2
    } fp_fmt_e;

    typedef enum logic [5:0] {
        FOP_NOP   = 6'd0,
        FOP_ADD   = 6'd1,
        FOP_SUB   = 6'd2,
        FOP_MUL   = 6'd3,
        FOP_DIV   = 6'd4,
        FOP_CMP   = 6'd5,
        FOP_TST   = 6'd6,
        FOP_MOV   = 6'd7,
        FOP_MNEG  = 6'd8,
        FOP_CVTIF = 6'd9,   // signed integer (op_c[1:0]: 0=B,1=W,2=L) -> fmt
        FOP_CVTFI = 6'd10,  // fmt -> signed integer (op_c[1:0]: 0=B,1=W,2=L), trunc
        FOP_CVTRFL= 6'd11,  // fmt -> signed long, rounded (away from zero)
        FOP_CVTFF = 6'd12,  // src fmt (op_c[1:0]) -> dst fmt (cmd_fmt)
        FOP_EMOD  = 6'd13,  // extended multiply: op_a * op_b with ext in op_c[10:0]
        FOP_MULL  = 6'd14,  // signed 32x32 -> 32 + overflow
        FOP_DIVL  = 6'd15,  // signed 32/32 -> 32 + div0/overflow
        FOP_EMUL  = 6'd16,  // signed 32*32 + 32 -> 64
        FOP_EDIV  = 6'd17   // signed 64/32 -> q32, r32 + div0/overflow
    } fpu_op_e;

    typedef enum logic [3:0] {
        FTRAP_NONE  = 4'd0,
        FTRAP_RESOP = 4'd1,
        FTRAP_FOVF  = 4'd2,
        FTRAP_FDIVZ = 4'd3,
        FTRAP_FUVF  = 4'd4,
        FTRAP_IOVF  = 4'd5,
        FTRAP_IDIVZ = 4'd6
    } fpu_trap_e;

    typedef struct packed {
        logic               sign;
        logic               is_zero;
        logic               is_resop;
        logic signed [12:0] exp;   // unbiased: value = (-1)^s * 2^exp * (mant / 2^56)
        logic [55:0]        mant;  // normalized MSB mant[55]==1 for non-zero
    } fp_unpacked_t;

    // Unpack VAX middle-endian F/D/G value into normalized fp_unpacked_t
    // In register/bus order: lo32 = {w1, w0}, hi32 = {w3, w2}
    function automatic fp_unpacked_t fp_unpack(
        input logic [63:0] raw,
        input logic [1:0]  fmt
    );
        fp_unpacked_t u;
        logic [15:0] w0, w1, w2, w3;
        logic [10:0] bexp;
        w0 = raw[15:0];
        w1 = raw[31:16];
        w2 = raw[47:32];
        w3 = raw[63:48];
        u = '0;
        u.sign = w0[15];
        if (fmt == FMT_G) begin
            bexp = w0[14:4];
            if (bexp == 11'd0) begin
                u.is_zero  = ~w0[15];
                u.is_resop =  w0[15];
                u.exp      = 13'sd0;
                u.mant     = 56'd0;
            end else begin
                u.exp  = $signed({2'b00, bexp}) - 13'sd1024;
                u.mant = {1'b1, w0[3:0], w1, w2, w3, 3'b000};
            end
        end else begin
            bexp = {3'b000, w0[14:7]};
            if (bexp[7:0] == 8'd0) begin
                u.is_zero  = ~w0[15];
                u.is_resop =  w0[15];
                u.exp      = 13'sd0;
                u.mant     = 56'd0;
            end else begin
                u.exp = $signed({5'b00000, bexp[7:0]}) - 13'sd128;
                if (fmt == FMT_F) begin
                    u.mant = {1'b1, w0[6:0], w1, 32'd0};
                end else begin
                    u.mant = {1'b1, w0[6:0], w1, w2, w3};
                end
            end
        end
        fp_unpack = u;
    endfunction

    // Round & pack normalized 57-bit+sticky significand (mant_r[56:1]=56b, mant_r[0]=round bit)
    // Assumes mant_r[56]==1 when is_zero==0.
    function automatic logic [69:0] fp_pack_full(
        input logic               sign,
        input logic               is_zero,
        input logic signed [12:0] exp_in,
        input logic [56:0]        mant_r,
        input logic [1:0]         fmt,
        input logic               fu_en
    );
        // Returns {trap[3:0], N, Z, packed[63:0]}
        logic signed [12:0] exp_adj;
        logic signed [12:0] bexp_s;
        logic [55:1]        rounded;
        logic [57:0]        sum;
        logic [63:0]        out_bits;
        logic [3:0]         trap;
        logic               flag_n, flag_z;
        logic               _unused_sum0;
        logic [15:0]        w0, w1, w2, w3;

        out_bits     = 64'd0;
        trap         = FTRAP_NONE;
        flag_n       = 1'b0;
        flag_z       = 1'b1;
        _unused_sum0 = 1'b0;

        if (!is_zero) begin
            exp_adj = exp_in;
            if (fmt == FMT_F) begin
                sum = {1'b0, mant_r} + 58'h000_0001_0000_0000;
            end else if (fmt == FMT_G) begin
                sum = {1'b0, mant_r} + 58'h000_0000_0000_0008;
            end else begin
                sum = {1'b0, mant_r} + 58'h000_0000_0000_0001;
            end
            _unused_sum0 = sum[0];

            if (sum[57]) begin
                rounded = sum[56:2];
                exp_adj = exp_in + 13'sd1;
            end else begin
                rounded = sum[55:1];
            end

            if (fmt == FMT_G) begin
                bexp_s = exp_adj + 13'sd1024;
                if (bexp_s > 13'sd2047) begin
                    trap     = FTRAP_FOVF;
                    out_bits = 64'd0;
                    flag_n   = 1'b0;
                    flag_z   = 1'b0;
                end else if (bexp_s <= 13'sd0) begin
                    out_bits = 64'd0;
                    flag_n   = 1'b0;
                    flag_z   = !fu_en;
                    if (fu_en) trap = FTRAP_FUVF;
                end else begin
                    w0 = {sign, bexp_s[10:0], rounded[55:52]};
                    w1 = rounded[51:36];
                    w2 = rounded[35:20];
                    w3 = rounded[19:4];
                    out_bits = {w3, w2, w1, w0};
                    flag_n = sign;
                    flag_z = 1'b0;
                end
            end else begin
                bexp_s = exp_adj + 13'sd128;
                if (bexp_s > 13'sd255) begin
                    trap     = FTRAP_FOVF;
                    out_bits = 64'd0;
                    flag_n   = 1'b0;
                    flag_z   = 1'b0;
                end else if (bexp_s <= 13'sd0) begin
                    out_bits = 64'd0;
                    flag_n   = 1'b0;
                    flag_z   = !fu_en;
                    if (fu_en) trap = FTRAP_FUVF;
                end else if (fmt == FMT_F) begin
                    w0 = {sign, bexp_s[7:0], rounded[55:49]};
                    w1 = rounded[48:33];
                    out_bits = {32'd0, w1, w0};
                    flag_n = sign;
                    flag_z = 1'b0;
                end else begin
                    w0 = {sign, bexp_s[7:0], rounded[55:49]};
                    w1 = rounded[48:33];
                    w2 = rounded[32:17];
                    w3 = rounded[16:1];
                    out_bits = {w3, w2, w1, w0};
                    flag_n = sign;
                    flag_z = 1'b0;
                end
            end
        end

        fp_pack_full = {trap, flag_n, flag_z, out_bits};
    endfunction

    // Compare two unpacked finite (non-resop) values: 00 eq, 01 lt, 10 gt
    function automatic logic [1:0] fp_cmp_code(
        input fp_unpacked_t a,
        input fp_unpacked_t b
    );
        logic mag_gt;
        logic is_eq;
        logic _unused_resop;
        _unused_resop = a.is_resop | b.is_resop;
        mag_gt = 1'b0;
        is_eq  = 1'b0;
        if (a.is_zero && b.is_zero) begin
            fp_cmp_code = 2'b00;
        end else if (a.is_zero) begin
            fp_cmp_code = b.sign ? 2'b10 : 2'b01;
        end else if (b.is_zero) begin
            fp_cmp_code = a.sign ? 2'b01 : 2'b10;
        end else if (a.sign != b.sign) begin
            fp_cmp_code = a.sign ? 2'b01 : 2'b10;
        end else begin
            if (a.exp > b.exp) begin
                mag_gt = 1'b1;
            end else if (a.exp < b.exp) begin
                mag_gt = 1'b0;
            end else if (a.mant > b.mant) begin
                mag_gt = 1'b1;
            end else if (a.mant < b.mant) begin
                mag_gt = 1'b0;
            end else begin
                is_eq = 1'b1;
            end
            if (is_eq)        fp_cmp_code = 2'b00;
            else if (!a.sign) fp_cmp_code = mag_gt ? 2'b10 : 2'b01;
            else              fp_cmp_code = mag_gt ? 2'b01 : 2'b10;
        end
    endfunction

endpackage
