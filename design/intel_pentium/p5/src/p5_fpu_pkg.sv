// Extended-precision arithmetic for p5_fpu, transcribed from the SoftFloat-2
// floatx80 routines of QEMU 5.0 (fpu/softfloat.c, fpu/softfloat-macros.h and
// fpu/softfloat-specialize.inc.c as built into Unicorn 2.1.4), which the
// replay oracle runs. Values are {sign, exponent[14:0], significand[63:0]}.
// p selects the rounding precision (0: 24 bits, 1: 53 bits, 2: 64 bits);
// m is the FCW.RC rounding mode. Exception flags are not kept, because the
// reference does not report them (see p5_fpu.sv), except where an invalid
// result changes the stored value (FIST).
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off UNUSEDSIGNAL */
package p5_fpu_pkg;
    localparam logic [79:0] X_NAN = {1'b1, 15'h7fff, 64'hc000000000000000};
    localparam logic [78:0] X_INF = {15'h7fff, 64'h8000000000000000};
    localparam logic [1:0] RN = 0, RD = 1, RU = 2, RZ = 3;   // FCW.RC encoding
    // p5_fpu_trans implements F2XM1 FYL2X FPTAN FPATAN FPREM FPREM1 FYL2XP1 FSINCOS FSIN FCOS.
    localparam bit TRANS_IMPLEMENTED = 0;

    function automatic logic [6:0] clz64(input logic [63:0] a);
        clz64 = 64;
        for (int i = 0; i < 64; i++) if (a[i]) clz64 = 7'(63 - i);
    endfunction
    // shift64RightJamming
    function automatic logic [63:0] jam64(input logic [63:0] a, input logic [31:0] n);
        if (n == 0) return a;
        if (n < 64) return (a >> n) | {63'b0, (a << (64 - n)) != 0};
        return {63'b0, a != 0};
    endfunction
    // shift64ExtraRightJamming: {z0, z1}
    function automatic logic [127:0] xjam(input logic [63:0] a0, input logic [63:0] a1, input logic [31:0] n);
        if (n == 0) return {a0, a1};
        if (n < 64) return {a0 >> n, (a0 << (64 - n)) | {63'b0, a1 != 0}};
        if (n == 64) return {64'b0, a0 | {63'b0, a1 != 0}};
        return {64'b0, 63'b0, (a0 | a1) != 0};
    endfunction
    // shift128RightJamming: {z0, z1}
    function automatic logic [127:0] jam128(input logic [63:0] a0, input logic [63:0] a1, input logic [31:0] n);
        if (n == 0) return {a0, a1};
        if (n < 64) return {a0 >> n, (a0 << (64 - n)) | (a1 >> n) | {63'b0, (a1 << (64 - n)) != 0}};
        if (n == 64) return {64'b0, a0 | {63'b0, a1 != 0}};
        if (n < 128) return {64'b0, (a0 >> (n - 64)) | {63'b0, ((a0 << (128 - n)) | a1) != 0}};
        return {64'b0, 63'b0, (a0 | a1) != 0};
    endfunction

    function automatic logic is_nan(input logic [79:0] a);
        return a[78:64] == 15'h7fff && a[62:0] != 0;
    endfunction
    function automatic logic is_snan(input logic [79:0] a);
        return a[78:64] == 15'h7fff && !a[62] && a[61:0] != 0;
    endfunction
    // floatx80_invalid_encoding: unnormals and pseudo-NaN/infinities
    function automatic logic bad_enc(input logic [79:0] a);
        return !a[63] && a[78:64] != 0;
    endfunction
    function automatic logic is_zero(input logic [79:0] a);
        return a[78:0] == 0;
    endfunction
    // propagateFloatx80NaN with the x87 rules of pickNaN.
    function automatic logic [79:0] pnan(input logic [79:0] a, input logic [79:0] b);
        /* verilator no_inline_task */
        logic an, bn, as_, bs, larger, pick_b;
        an = is_nan(a); bn = is_nan(b);
        as_ = is_snan(a); bs = is_snan(b);
        if (a[63:0] < b[63:0]) larger = 0;
        else if (b[63:0] < a[63:0]) larger = 1;
        else larger = a[79:64] < b[79:64];
        if (as_) pick_b = bs ? !larger : (bn && !bs);
        else if (an) pick_b = (bs || !bn) ? 1'b0 : !larger;
        else pick_b = 1;
        if (pick_b) return bs ? (b | {16'b0, 64'hc000000000000000}) : b;
        return as_ ? (a | {16'b0, 64'hc000000000000000}) : a;
    endfunction

    // roundAndPackFloatx80
    function automatic logic [79:0] rpack(input logic [1:0] p, input logic [1:0] m, input logic zs,
                                          input logic signed [31:0] ze_in, input logic [63:0] s0_in,
                                          input logic [63:0] s1_in);
        /* verilator no_inline_task */
        logic signed [31:0] ze;
        logic [63:0] s0, s1, ri, mask, rbits;
        logic [64:0] sum;
        logic inc, rne;
        ze = ze_in; s0 = s0_in; s1 = s1_in;
        rne = m == RN || 1'b0;
        if (p != 2) begin
            mask = p == 1 ? 64'h7ff : 64'hff_ffff_ffff;
            ri = p == 1 ? 64'h400 : 64'h80_0000_0000;
            s0 = s0 | {63'b0, s1 != 0};
            case (m)
                RZ: ri = 0;
                RU: ri = zs ? 64'd0 : mask;
                RD: ri = zs ? mask : 64'd0;
                default: ;
            endcase
            rbits = s0 & mask;
            if (ze >= 32'sh7ffe || ze <= 0) begin
                sum = {1'b0, s0} + {1'b0, ri};
                if (ze > 32'sh7ffe || (ze == 32'sh7ffe && sum[64])) begin
                    if (m == RZ || (zs && m == RU) || (!zs && m == RD)) return {zs, 15'h7ffe, ~mask};
                    return {zs, X_INF};
                end
                if (ze <= 0) begin
                    s0 = jam64(s0, 32'(1 - ze));
                    ze = 0;
                    rbits = s0 & mask;
                    s0 = s0 + ri;
                    if (s0[63]) ze = 1;
                    if (rne && (rbits << 1) == mask + 64'd1) mask = mask | (mask + 64'd1);
                    s0 = s0 & ~mask;
                    return {zs, ze[14:0], s0};
                end
            end
            sum = {1'b0, s0} + {1'b0, ri};
            s0 = sum[63:0];
            if (sum[64]) begin ze = ze + 1; s0 = 64'h8000000000000000; end
            if (rne && (rbits << 1) == mask + 64'd1) mask = mask | (mask + 64'd1);
            s0 = s0 & ~mask;
            if (s0 == 0) ze = 0;
            return {zs, ze[14:0], s0};
        end
        case (m)
            RN: inc = s1[63];
            RZ: inc = 0;
            RU: inc = !zs && s1 != 0;
            default: inc = zs && s1 != 0;
        endcase
        if (ze >= 32'sh7ffe || ze <= 0) begin
            if (ze > 32'sh7ffe || (ze == 32'sh7ffe && s0 == 64'hffffffffffffffff && inc)) begin
                if (m == RZ || (zs && m == RU) || (!zs && m == RD)) return {zs, 15'h7ffe, 64'hffffffffffffffff};
                return {zs, X_INF};
            end
            if (ze <= 0) begin
                logic [127:0] t;
                t = xjam(s0, s1, 32'(1 - ze));
                s0 = t[127:64]; s1 = t[63:0];
                ze = 0;
                case (m)
                    RN: inc = s1[63];
                    RZ: inc = 0;
                    RU: inc = !zs && s1 != 0;
                    default: inc = zs && s1 != 0;
                endcase
                if (inc) begin
                    s0 = s0 + 1;
                    if ((s1 << 1) == 0 && rne) s0[0] = 0;
                    if (s0[63]) ze = 1;
                end
                return {zs, ze[14:0], s0};
            end
        end
        if (inc) begin
            s0 = s0 + 1;
            if (s0 == 0) begin ze = ze + 1; s0 = 64'h8000000000000000; end
            else if ((s1 << 1) == 0 && rne) s0[0] = 0;
        end else if (s0 == 0) ze = 0;
        return {zs, ze[14:0], s0};
    endfunction
    // normalizeRoundAndPackFloatx80
    function automatic logic [79:0] nrpack(input logic [1:0] p, input logic [1:0] m, input logic zs,
                                           input logic signed [31:0] ze_in, input logic [63:0] s0_in,
                                           input logic [63:0] s1_in);
        /* verilator no_inline_task */
        logic signed [31:0] ze;
        logic [63:0] s0, s1;
        logic [127:0] w;
        logic [6:0] n;
        ze = ze_in; s0 = s0_in; s1 = s1_in;
        if (s0 == 0) begin s0 = s1; s1 = 0; ze = ze - 64; end
        n = clz64(s0);
        w = {s0, s1} << n;
        return rpack(p, m, zs, ze - 32'(n), w[127:64], w[63:0]);
    endfunction

    // addFloatx80Sigs
    function automatic logic [79:0] addsigs(input logic [79:0] a, input logic [79:0] b, input logic zs,
                                            input logic [1:0] p, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] ae, be, ze, d;
        logic [63:0] as_, bs, z0, z1;
        logic [127:0] t;
        logic [6:0] n;
        as_ = a[63:0]; bs = b[63:0];
        ae = 32'(a[78:64]); be = 32'(b[78:64]);
        d = ae - be;
        if (d > 0) begin
            if (ae == 32'sh7fff) return (as_ << 1) != 0 ? pnan(a, b) : a;
            if (be == 0) d = d - 1;
            t = xjam(bs, 0, d); bs = t[127:64]; z1 = t[63:0];
            ze = ae;
        end else if (d < 0) begin
            if (be == 32'sh7fff) return (bs << 1) != 0 ? pnan(a, b) : {zs, X_INF};
            if (ae == 0) d = d + 1;
            t = xjam(as_, 0, -d); as_ = t[127:64]; z1 = t[63:0];
            ze = be;
        end else begin
            if (ae == 32'sh7fff) return ((as_ | bs) << 1) != 0 ? pnan(a, b) : a;
            z0 = as_ + bs;
            if (ae == 0) begin
                if (z0 == 0) return {zs, 79'b0};
                n = clz64(z0);
                return rpack(p, m, zs, 32'sd1 - 32'(n), z0 << n, 0);
            end
            t = xjam(z0, 0, 1);
            return rpack(p, m, zs, ae + 1, t[127:64] | 64'h8000000000000000, t[63:0]);
        end
        z0 = as_ + bs;
        if (z0[63]) return rpack(p, m, zs, ze, z0, z1);
        t = xjam(z0, z1, 1);
        return rpack(p, m, zs, ze + 1, t[127:64] | 64'h8000000000000000, t[63:0]);
    endfunction
    // subFloatx80Sigs
    function automatic logic [79:0] subsigs(input logic [79:0] a, input logic [79:0] b, input logic zs,
                                            input logic [1:0] p, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] ae, be, d;
        logic [63:0] as_, bs;
        logic [127:0] t, z;
        as_ = a[63:0]; bs = b[63:0];
        ae = 32'(a[78:64]); be = 32'(b[78:64]);
        d = ae - be;
        if (d > 0) begin
            if (ae == 32'sh7fff) return (as_ << 1) != 0 ? pnan(a, b) : a;
            if (be == 0) d = d - 1;
            t = jam128(bs, 0, d);
            z = {as_, 64'b0} - t;
            return nrpack(p, m, zs, ae, z[127:64], z[63:0]);
        end
        if (d < 0) begin
            if (be == 32'sh7fff) return (bs << 1) != 0 ? pnan(a, b) : {!zs, X_INF};
            if (ae == 0) d = d + 1;
            t = jam128(as_, 0, -d);
            z = {bs, 64'b0} - t;
            return nrpack(p, m, !zs, be, z[127:64], z[63:0]);
        end
        if (ae == 32'sh7fff) return ((as_ | bs) << 1) != 0 ? pnan(a, b) : X_NAN;
        if (ae == 0) begin ae = 1; be = 1; end
        if (bs < as_) begin
            z = {as_ - bs, 64'b0};
            return nrpack(p, m, zs, ae, z[127:64], z[63:0]);
        end
        if (as_ < bs) begin
            z = {bs - as_, 64'b0};
            return nrpack(p, m, !zs, be, z[127:64], z[63:0]);
        end
        return {m == RD, 79'b0};
    endfunction
    // floatx80_add, floatx80_sub (neg_b = 1)
    function automatic logic [79:0] fadd(input logic [79:0] a, input logic [79:0] b, input logic neg_b,
                                         input logic [1:0] p, input logic [1:0] m);
        /* verilator no_inline_task */
        if (bad_enc(a) || bad_enc(b)) return X_NAN;
        if (a[79] == (b[79] ^ neg_b)) return addsigs(a, b, a[79], p, m);
        return subsigs(a, b, a[79], p, m);
    endfunction
    // floatx80_mul
    function automatic logic [79:0] fmul(input logic [79:0] a, input logic [79:0] b,
                                         input logic [1:0] p, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] ae, be, ze;
        logic [63:0] as_, bs;
        logic [127:0] prod;
        logic zs;
        logic [6:0] n;
        as_ = a[63:0]; bs = b[63:0];
        ae = 32'(a[78:64]); be = 32'(b[78:64]);
        zs = a[79] ^ b[79];
        if (bad_enc(a) || bad_enc(b)) return X_NAN;
        if (ae == 32'sh7fff) begin
            if ((as_ << 1) != 0 || (be == 32'sh7fff && (bs << 1) != 0)) return pnan(a, b);
            if (be == 0 && bs == 0) return X_NAN;
            return {zs, X_INF};
        end
        if (be == 32'sh7fff) begin
            if ((bs << 1) != 0) return pnan(a, b);
            if (ae == 0 && as_ == 0) return X_NAN;
            return {zs, X_INF};
        end
        if (ae == 0) begin
            if (as_ == 0) return {zs, 79'b0};
            n = clz64(as_); as_ = as_ << n; ae = 32'sd1 - 32'(n);
        end
        if (be == 0) begin
            if (bs == 0) return {zs, 79'b0};
            n = clz64(bs); bs = bs << n; be = 32'sd1 - 32'(n);
        end
        ze = ae + be - 32'sh3ffe;
        prod = {64'b0, as_} * {64'b0, bs};
        if (!prod[127]) begin prod = prod << 1; ze = ze - 1; end
        return rpack(p, m, zs, ze, prod[127:64], prod[63:0]);
    endfunction
    // FCOM/FUCOM condition codes C3, C2, C0 (QEMU fcom_ccval).
    function automatic logic [15:0] fcmp(input logic [79:0] a, input logic [79:0] b);
        /* verilator no_inline_task */
        logic lt;
        if (bad_enc(a) || bad_enc(b) || is_nan(a) || is_nan(b)) return 16'h4500;
        if (a[79] != b[79]) begin
            if (a[78:0] == 0 && b[78:0] == 0) return 16'h4000;
            return a[79] ? 16'h0100 : 16'h0000;
        end
        if (a == b) return 16'h4000;
        lt = a < b;
        return (a[79] ^ lt) ? 16'h0100 : 16'h0000;
    endfunction

    // int32/int64_to_floatx80
    function automatic logic [79:0] from_i64(input logic [63:0] v);
        /* verilator no_inline_task */
        logic [63:0] a;
        logic [6:0] n;
        if (v == 0) return 0;
        a = v[63] ? -v : v;
        n = clz64(a);
        return {v[63], 15'(16'h403e - 16'(n)), a << n};
    endfunction
    // float32_to_floatx80
    function automatic logic [79:0] from_f32(input logic [31:0] v);
        /* verilator no_inline_task */
        logic [63:0] s;
        logic [6:0] n;
        if (v[30:23] == 8'hff) return v[22:0] != 0 ? {v[31], 15'h7fff, 1'b1, v[22:0], 40'b0} : {v[31], X_INF};
        if (v[30:23] == 0) begin
            if (v[22:0] == 0) return {v[31], 79'b0};
            s = {41'b0, v[22:0]};
            n = clz64(s);
            return {v[31], 15'(16'h3f80 + 16'd1 - 16'(n - 7'd40)), s << n};
        end
        return {v[31], 15'(16'h3f80 + 16'(v[30:23])), 1'b1, v[22:0], 40'b0};
    endfunction
    // float64_to_floatx80
    function automatic logic [79:0] from_f64(input logic [63:0] v);
        /* verilator no_inline_task */
        logic [63:0] s;
        logic [6:0] n;
        if (v[62:52] == 11'h7ff) return v[51:0] != 0 ? {v[63], 15'h7fff, 1'b1, v[51:0], 11'b0} : {v[63], X_INF};
        if (v[62:52] == 0) begin
            if (v[51:0] == 0) return {v[63], 79'b0};
            s = {12'b0, v[51:0]};
            n = clz64(s);
            return {v[63], 15'(16'h3c00 + 16'd1 - 16'(n - 7'd11)), s << n};
        end
        return {v[63], 15'(16'h3c00 + 16'(v[62:52])), 1'b1, v[51:0], 11'b0};
    endfunction
    // floatx80_to_float32 with roundAndPackFloat32
    function automatic logic [31:0] to_f32(input logic [79:0] a, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] ze;
        logic [63:0] s64;
        logic [31:0] zsig, ri, rbits, t;
        logic zs;
        zs = a[79];
        if (bad_enc(a)) return 32'hffc00000;
        if (a[78:64] == 15'h7fff) begin
            if ((a[63:0] << 1) != 0) return a[62:40] != 0 ? {zs, 8'hff, a[62:40]} : 32'hffc00000;
            return {zs, 8'hff, 23'b0};
        end
        s64 = jam64(a[63:0], 33);
        zsig = s64[31:0];
        ze = 32'(a[78:64]);
        if (ze != 0 || a[63:0] != 0) ze = ze - 32'sh3f81;
        case (m)
            RN: ri = 32'h40;
            RZ: ri = 0;
            RU: ri = zs ? 32'h0 : 32'h7f;
            default: ri = zs ? 32'h7f : 32'h0;
        endcase
        rbits = zsig & 32'h7f;
        if (ze >= 32'sh0fd || ze < 0) begin
            t = zsig + ri;
            if (ze > 32'sh0fd || (ze == 32'sh0fd && t[31]))
                return {zs, 31'b0} + {1'b0, 8'hff, 23'b0} - (ri == 0 ? 32'd1 : 32'd0);
            if (ze < 0) begin
                zsig = (-ze) < 32 ? (zsig >> (-ze)) | {31'b0, (zsig << (32 + ze)) != 0} : {31'b0, zsig != 0};
                ze = 0;
                rbits = zsig & 32'h7f;
            end
        end
        zsig = (zsig + ri) >> 7;
        if (rbits == 32'h40 && m == RN) zsig[0] = 0;
        if (zsig == 0) ze = 0;
        return {zs, 31'b0} + {1'b0, ze[7:0], 23'b0} + zsig;
    endfunction
    // floatx80_to_float64 with roundAndPackFloat64
    function automatic logic [63:0] to_f64(input logic [79:0] a, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] ze;
        logic [63:0] zsig, ri, rbits, t;
        logic zs;
        zs = a[79];
        if (bad_enc(a)) return 64'hfff8000000000000;
        if (a[78:64] == 15'h7fff) begin
            if ((a[63:0] << 1) != 0) return a[62:11] != 0 ? {zs, 11'h7ff, a[62:11]} : 64'hfff8000000000000;
            return {zs, 11'h7ff, 52'b0};
        end
        zsig = jam64(a[63:0], 1);
        ze = 32'(a[78:64]);
        if (ze != 0 || a[63:0] != 0) ze = ze - 32'sh3c01;
        case (m)
            RN: ri = 64'h200;
            RZ: ri = 0;
            RU: ri = zs ? 64'h0 : 64'h3ff;
            default: ri = zs ? 64'h3ff : 64'h0;
        endcase
        rbits = zsig & 64'h3ff;
        if (ze >= 32'sh7fd || ze < 0) begin
            t = zsig + ri;
            if (ze > 32'sh7fd || (ze == 32'sh7fd && t[63]))
                return {zs, 63'b0} + {1'b0, 11'h7ff, 52'b0} - (ri == 0 ? 64'd1 : 64'd0);
            if (ze < 0) begin
                zsig = jam64(zsig, -ze);
                ze = 0;
                rbits = zsig & 64'h3ff;
            end
        end
        zsig = (zsig + ri) >> 10;
        if (rbits == 64'h200 && m == RN) zsig[0] = 0;
        if (zsig == 0) ze = 0;
        return {zs, 63'b0} + {1'b0, ze[10:0], 52'b0} + zsig;
    endfunction
    // floatx80_to_int32 with roundAndPackInt32: {invalid, value}
    function automatic logic [32:0] to_i32(input logic [79:0] a, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] n;
        logic [63:0] s, ri, absz;
        logic [6:0] rb;
        logic [31:0] z;
        logic zs;
        if (bad_enc(a)) return {1'b1, 32'h80000000};
        zs = a[79];
        if (a[78:64] == 15'h7fff && (a[63:0] << 1) != 0) zs = 0;
        n = 32'sh4037 - 32'(a[78:64]);
        if (n <= 0) n = 1;
        s = jam64(a[63:0], n);
        case (m)
            RN: ri = 64'h40;
            RZ: ri = 0;
            RU: ri = zs ? 64'h0 : 64'h7f;
            default: ri = zs ? 64'h7f : 64'h0;
        endcase
        rb = s[6:0];
        absz = (s + ri) >> 7;
        if (rb == 7'h40 && m == RN) absz[0] = 0;
        z = zs ? -absz[31:0] : absz[31:0];
        if (absz[63:32] != 0 || (z != 0 && (z[31] ^ zs))) return {1'b1, zs ? 32'h80000000 : 32'h7fffffff};
        return {1'b0, z};
    endfunction
    // floatx80_to_int64 with roundAndPackInt64: {invalid, value}
    function automatic logic [64:0] to_i64(input logic [79:0] a, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] n;
        logic [127:0] t;
        logic [63:0] s0, s1, z;
        logic inc, zs;
        zs = a[79];
        if (bad_enc(a)) return {1'b1, 64'h8000000000000000};
        n = 32'sh403e - 32'(a[78:64]);
        if (n < 0) return {1'b1, (!zs || is_nan(a)) ? 64'h7fffffffffffffff : 64'h8000000000000000};
        t = xjam(a[63:0], 0, n);
        s0 = t[127:64]; s1 = t[63:0];
        case (m)
            RN: inc = s1[63];
            RZ: inc = 0;
            RU: inc = !zs && s1 != 0;
            default: inc = zs && s1 != 0;
        endcase
        if (inc) begin
            s0 = s0 + 1;
            if (s0 == 0) return {1'b1, zs ? 64'h8000000000000000 : 64'h7fffffffffffffff};
            if ((s1 << 1) == 0 && m == RN) s0[0] = 0;
        end
        z = zs ? -s0 : s0;
        if (z != 0 && (z[63] ^ zs)) return {1'b1, zs ? 64'h8000000000000000 : 64'h7fffffffffffffff};
        return {1'b0, z};
    endfunction
    // floatx80_to_int32_round_to_zero
    function automatic logic [31:0] to_i32z(input logic [79:0] a);
        /* verilator no_inline_task */
        logic signed [31:0] e;
        logic [63:0] s;
        logic [31:0] z;
        logic zs;
        e = 32'(a[78:64]);
        zs = a[79];
        if (bad_enc(a)) return 32'h80000000;
        if (e > 32'sh401e) begin
            if (e == 32'sh7fff && (a[63:0] << 1) != 0) zs = 0;
            return zs ? 32'h80000000 : 32'h7fffffff;
        end
        if (e < 32'sh3fff) return 0;
        s = a[63:0] >> (32'sh403e - e);
        z = zs ? -s[31:0] : s[31:0];
        if (z[31] ^ zs) return zs ? 32'h80000000 : 32'h7fffffff;
        return z;
    endfunction
    // floatx80_to_int64_round_to_zero
    function automatic logic [63:0] to_i64z(input logic [79:0] a);
        /* verilator no_inline_task */
        logic signed [31:0] e;
        logic [63:0] s;
        e = 32'(a[78:64]);
        if (bad_enc(a)) return 64'h8000000000000000;
        if (e >= 32'sh403e) begin
            if (a[79:64] != 16'hc03e || a[62:0] != 0)
                if (!a[79] || (e == 32'sh7fff && a[62:0] != 0)) return 64'h7fffffffffffffff;
            return 64'h8000000000000000;
        end
        if (e < 32'sh3fff) return 0;
        s = a[63:0] >> (32'sh403e - e);
        return a[79] ? -s : s;
    endfunction
    // floatx80_round_to_int
    function automatic logic [79:0] rndint(input logic [79:0] a, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] e;
        logic [63:0] last, rmask, lo;
        logic [79:0] z;
        e = 32'(a[78:64]);
        if (bad_enc(a)) return X_NAN;
        if (e >= 32'sh403e) return (e == 32'sh7fff && (a[63:0] << 1) != 0) ? pnan(a, a) : a;
        if (e < 32'sh3fff) begin
            if (e == 0 && (a[63:0] << 1) == 0) return a;
            case (m)
                RN: return (e == 32'sh3ffe && (a[63:0] << 1) != 0) ? {a[79], 15'h3fff, 64'h8000000000000000} : {a[79], 79'b0};
                RD: return a[79] ? {1'b1, 15'h3fff, 64'h8000000000000000} : 80'b0;
                RU: return a[79] ? {1'b1, 79'b0} : {1'b0, 15'h3fff, 64'h8000000000000000};
                default: return {a[79], 79'b0};
            endcase
        end
        last = 64'd1 << (32'sh403e - e);
        rmask = last - 1;
        z = a;
        lo = a[63:0];
        case (m)
            RN: begin lo = lo + (last >> 1); if ((lo & rmask) == 0) lo = lo & ~last; end
            RU: if (!a[79]) lo = lo + rmask;
            RD: if (a[79]) lo = lo + rmask;
            default: ;
        endcase
        lo = lo & ~rmask;
        if (lo == 0) begin z[79:64] = z[79:64] + 16'd1; lo = 64'h8000000000000000; end
        z[63:0] = lo;
        return z;
    endfunction
    // floatx80_scalbn
    function automatic logic [79:0] scalbn(input logic [79:0] a, input logic signed [31:0] n_in,
                                           input logic [1:0] p, input logic [1:0] m);
        /* verilator no_inline_task */
        logic signed [31:0] e, n;
        e = 32'(a[78:64]);
        n = n_in;
        if (bad_enc(a)) return X_NAN;
        if (e == 32'sh7fff) return (a[63:0] << 1) != 0 ? pnan(a, a) : a;
        if (e == 0) begin
            if (a[63:0] == 0) return a;
            e = 1;
        end
        if (n > 32'sh10000) n = 32'sh10000;
        else if (n < -32'sh10000) n = -32'sh10000;
        return nrpack(p, m, a[79], e + n, a[63:0], 0);
    endfunction
    // helper_fbld_ST0: val = val*100 + digits, from byte 8 down to byte 0
    function automatic logic [79:0] from_bcd(input logic [79:0] v);
        /* verilator no_inline_task */
        logic [63:0] acc;
        logic [79:0] r;
        acc = 0;
        for (int i = 8; i >= 0; i--)
            acc = acc * 64'd100 + {60'b0, v[8*i+4 +: 4]} * 64'd10 + {60'b0, v[8*i +: 4]};
        r = from_i64(acc);
        if (v[79]) r[79] = !r[79];
        return r;
    endfunction
endpackage
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on WIDTHTRUNC */
/* verilator lint_on WIDTHEXPAND */
