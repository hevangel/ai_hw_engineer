// Transcendental and remainder instructions for p5_fpu: F2XM1, FYL2X,
// FPTAN, FPATAN, FPREM1, FPREM, FYL2XP1, FSINCOS, FSIN and FCOS.
//
// The reference (QEMU 5.0 in Unicorn 2.1.4, target/i386/fpu_helper.c)
// converts ST0/ST1 to double in the current rounding mode, calls the C
// library and converts the double result back. The replay oracle replaces
// the library results by correctly rounded ones (tb/x87_model.py,
// ASSUMPTION in spec.md). This unit computes sin, cos, tan, atan2, log and
// 2^x of a double with a 128-bit significand and rounds to the nearest
// double:
//  * sin/cos/tan: |x| >= 0.5 is reduced exactly enough with k = round(x*2/pi)
//    and r = x - k*pi/2 in fixed point with pi/2 to 256 fraction bits
//    (error below 2^-190 absolute for |x| <= 2^63); then Taylor series in
//    r^2 (to r^33 and r^34) by Horner's rule.
//  * atan: z = min/max of |y|, |x|; z = j/16 + ..., atan(z) = atan(j/16) +
//    atan(u) with u = (z - j/16) / (1 + z*j/16), |u| <= 1/32, series to u^27.
//  * log: x = m * 2^e with m in [sqrt(1/2), sqrt(2)), log m = 2 atanh(s),
//    s = (m - 1) / (m + 1), series to s^53, plus e*ln2.
//  * 2^x: x = n + f, |f| <= 1/2, exp(f*ln2) by its Taylor series to t^29.
// The truncation error of each result is far below 2^-120 relative, so the
// rounding equals the correctly rounded value unless the exact result lies
// within that distance of a rounding boundary (ASSUMPTION, see spec.md).
// The double arithmetic around the library calls (pow(2, x) - 1.0,
// log(x) / log(2.0) * y, FPREM's quotient steps) is IEEE double arithmetic
// with round to nearest even, done with p5_fpu_pkg at 53-bit precision and
// clamped to the double range.
//
// With REF = 0 the operands and results keep the extended format, as in
// the processor: u0 and u1 are the results before rounding, for finite
// nonzero operands in the instruction's range (p5_fpu handles the rest),
// and FPREM and FPREM1 are not used. Argument reduction then uses the 66-bit
// value of pi of Intel 241430-004 sec. 6.2.8.
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off BLKSEQ */
module p5_fpu_trans
    import p5_fpu_pkg::*;
#(parameter bit REF = 0) (
    input  logic clk, rst_n,
    input  logic go,
    input  logic [3:0] op,               // {D9 Fx row is 0 / Fx row is F8..FF, ModR/M.rm}
    input  logic [1:0] rc,
    input  logic [79:0] x0, x1,          // ST0, ST1
    output logic done,
    output logic [79:0] r0, r1,
    output logic [15:0] cc, ccmask,
    output logic [1:0] kind,             // 0 ST0 = r0; 1 ST1 = r0 then pop; 2 ST0 = r0 then push r1
    output logic nores,                  // no register result
    output u_t u0, u1
);
    // ------------------------------------------------------------------
    // 128-bit significand floating point: value = m * 2^(e - 127), m = 0 is zero
    typedef struct packed {
        logic s;
        logic signed [15:0] e;
        logic [127:0] m;
    } bf_t;
    localparam bf_t BF0 = '0;

    bf_t K [128];
    initial begin
        K[0] = {1'b0, 16'sd0, 128'h80000000000000000000000000000000};
        K[1] = {1'b1, -16'sd3, 128'haaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab};
        K[2] = {1'b0, -16'sd7, 128'h88888888888888888888888888888889};
        K[3] = {1'b1, -16'sd13, 128'hd00d00d00d00d00d00d00d00d00d00d0};
        K[4] = {1'b0, -16'sd19, 128'hb8ef1d2ab6399c7d560e4472800b8ef2};
        K[5] = {1'b1, -16'sd26, 128'hd7322b3faa271c7f3a3f25c1bee38f10};
        K[6] = {1'b0, -16'sd33, 128'hb092309d43684be51c198e91d7b4269e};
        K[7] = {1'b1, -16'sd41, 128'hd73f9f399dc0f88ec32b58774657f48f};
        K[8] = {1'b0, -16'sd49, 128'hca963b81856a53593028cbbb8d7ff53c};
        K[9] = {1'b1, -16'sd57, 128'h97a4da340a0ab92650f61dbdcb3a5abf};
        K[10] = {1'b0, -16'sd66, 128'hb8dc77b6e7ab8c5f78a37e77372290c2};
        K[11] = {1'b1, -16'sd75, 128'hbb0da098b1c0cecbdc3826ebfb13cc27};
        K[12] = {1'b0, -16'sd84, 128'h9f9e66e8b2fd46a722520cbbb7885c4a};
        K[13] = {1'b1, -16'sd94, 128'he8d58e16e67519054d0c78aea13b9a50};
        K[14] = {1'b0, -16'sd103, 128'h92cfcc5a1ac56bd5f1873bb378948eb3};
        K[15] = {1'b1, -16'sd113, 128'ha1a6973c1fade2170f7237d35fe1c89e};
        K[16] = {1'b0, -16'sd123, 128'h9cc092a6e86a8da9c166ffd4ba113ea8};
        K[17] = {1'b0, 16'sd0, 128'h80000000000000000000000000000000};
        K[18] = {1'b1, -16'sd1, 128'h80000000000000000000000000000000};
        K[19] = {1'b0, -16'sd5, 128'haaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab};
        K[20] = {1'b1, -16'sd10, 128'hb60b60b60b60b60b60b60b60b60b60b6};
        K[21] = {1'b0, -16'sd16, 128'hd00d00d00d00d00d00d00d00d00d00d0};
        K[22] = {1'b1, -16'sd22, 128'h93f27dbbc4fae397780b69f5333c725b};
        K[23] = {1'b0, -16'sd29, 128'h8f76c77fc6c4bdaa26d4c3d67f425f60};
        K[24] = {1'b1, -16'sd37, 128'hc9cba54603e4e905d6f8a2efd1f27546};
        K[25] = {1'b0, -16'sd45, 128'hd73f9f399dc0f88ec32b58774657f48f};
        K[26] = {1'b1, -16'sd53, 128'hb413c31dcbecbbdd8024435161554bc3};
        K[27] = {1'b0, -16'sd62, 128'hf2a15d201011283d4e5695fc785d5dff};
        K[28] = {1'b1, -16'sd70, 128'h8671cb6dbfc294a286485bf99c763abc};
        K[29] = {1'b0, -16'sd80, 128'hf96780cb97abbe6525a033e54ec51034};
        K[30] = {1'b1, -16'sd89, 128'hc4742fe35272cd1c790285d3580a4a34};
        K[31] = {1'b0, -16'sd98, 128'h850c5131a842e9b9e2e28e1aa546a152};
        K[32] = {1'b1, -16'sd108, 128'h9c9962823eb0730656f6a614c4e2ba59};
        K[33] = {1'b0, -16'sd118, 128'ha1a6973c1fade2170f7237d35fe1c89e};
        K[34] = {1'b1, -16'sd128, 128'h9388118e07ebd09fc515a57ceb5b8644};
        K[35] = {1'b0, 16'sd0, 128'h00000000000000000000000000000000};
        K[36] = {1'b0, -16'sd5, 128'hffaaddb967ef4e36cb2792dc0e2e0d51};
        K[37] = {1'b0, -16'sd4, 128'hfeadd4d5617b6e32c897989f3e888ef8};
        K[38] = {1'b0, -16'sd3, 128'hbdcbda5e72d811347b0b4f881c9c7488};
        K[39] = {1'b0, -16'sd3, 128'hfadbafc96406eb156dc79ef5f7a217e6};
        K[40] = {1'b0, -16'sd2, 128'h9b13b9b83f5e5e69c5abb498d27af328};
        K[41] = {1'b0, -16'sd2, 128'hb7b0ca0f26f784738aa32122dcfe4483};
        K[42] = {1'b0, -16'sd2, 128'hd327761e611fe5b6427c95e9001e7136};
        K[43] = {1'b0, -16'sd2, 128'hed63382b0dda7b456fe445ecbc3a8d03};
        K[44] = {1'b0, -16'sd1, 128'h832bf4a6d9867e2a4b6a09cb61a515c1};
        K[45] = {1'b0, -16'sd1, 128'h8f005d5ef7f59f9b5c835e1665c43748};
        K[46] = {1'b0, -16'sd1, 128'h9a2f80e671bdda204226f8e2204ff3bd};
        K[47] = {1'b0, -16'sd1, 128'ha4bc7d1934f7092419a87f2a457dac9f};
        K[48] = {1'b0, -16'sd1, 128'haeac4c38b4d8c08014725e2f3e52070a};
        K[49] = {1'b0, -16'sd1, 128'hb8053e2bc2319e73cb2da55210a4443d};
        K[50] = {1'b0, -16'sd1, 128'hc0ce85b8ac52664089dd62c46e92fa25};
        K[51] = {1'b0, -16'sd1, 128'hc90fdaa22168c234c4c6628b80dc1cd1};
        K[52] = {1'b0, 16'sd0, 128'h80000000000000000000000000000000};
        K[53] = {1'b1, -16'sd2, 128'haaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab};
        K[54] = {1'b0, -16'sd3, 128'hcccccccccccccccccccccccccccccccd};
        K[55] = {1'b1, -16'sd3, 128'h92492492492492492492492492492492};
        K[56] = {1'b0, -16'sd4, 128'he38e38e38e38e38e38e38e38e38e38e4};
        K[57] = {1'b1, -16'sd4, 128'hba2e8ba2e8ba2e8ba2e8ba2e8ba2e8ba};
        K[58] = {1'b0, -16'sd4, 128'h9d89d89d89d89d89d89d89d89d89d89e};
        K[59] = {1'b1, -16'sd4, 128'h88888888888888888888888888888889};
        K[60] = {1'b0, -16'sd5, 128'hf0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f1};
        K[61] = {1'b1, -16'sd5, 128'hd79435e50d79435e50d79435e50d7943};
        K[62] = {1'b0, -16'sd5, 128'hc30c30c30c30c30c30c30c30c30c30c3};
        K[63] = {1'b1, -16'sd5, 128'hb21642c8590b21642c8590b21642c859};
        K[64] = {1'b0, -16'sd5, 128'ha3d70a3d70a3d70a3d70a3d70a3d70a4};
        K[65] = {1'b1, -16'sd5, 128'h97b425ed097b425ed097b425ed097b42};
        K[66] = {1'b0, 16'sd0, 128'h80000000000000000000000000000000};
        K[67] = {1'b0, -16'sd2, 128'haaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab};
        K[68] = {1'b0, -16'sd3, 128'hcccccccccccccccccccccccccccccccd};
        K[69] = {1'b0, -16'sd3, 128'h92492492492492492492492492492492};
        K[70] = {1'b0, -16'sd4, 128'he38e38e38e38e38e38e38e38e38e38e4};
        K[71] = {1'b0, -16'sd4, 128'hba2e8ba2e8ba2e8ba2e8ba2e8ba2e8ba};
        K[72] = {1'b0, -16'sd4, 128'h9d89d89d89d89d89d89d89d89d89d89e};
        K[73] = {1'b0, -16'sd4, 128'h88888888888888888888888888888889};
        K[74] = {1'b0, -16'sd5, 128'hf0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f1};
        K[75] = {1'b0, -16'sd5, 128'hd79435e50d79435e50d79435e50d7943};
        K[76] = {1'b0, -16'sd5, 128'hc30c30c30c30c30c30c30c30c30c30c3};
        K[77] = {1'b0, -16'sd5, 128'hb21642c8590b21642c8590b21642c859};
        K[78] = {1'b0, -16'sd5, 128'ha3d70a3d70a3d70a3d70a3d70a3d70a4};
        K[79] = {1'b0, -16'sd5, 128'h97b425ed097b425ed097b425ed097b42};
        K[80] = {1'b0, -16'sd5, 128'h8d3dcb08d3dcb08d3dcb08d3dcb08d3e};
        K[81] = {1'b0, -16'sd5, 128'h84210842108421084210842108421084};
        K[82] = {1'b0, -16'sd6, 128'hf83e0f83e0f83e0f83e0f83e0f83e0f8};
        K[83] = {1'b0, -16'sd6, 128'hea0ea0ea0ea0ea0ea0ea0ea0ea0ea0ea};
        K[84] = {1'b0, -16'sd6, 128'hdd67c8a60dd67c8a60dd67c8a60dd67d};
        K[85] = {1'b0, -16'sd6, 128'hd20d20d20d20d20d20d20d20d20d20d2};
        K[86] = {1'b0, -16'sd6, 128'hc7ce0c7ce0c7ce0c7ce0c7ce0c7ce0c8};
        K[87] = {1'b0, -16'sd6, 128'hbe82fa0be82fa0be82fa0be82fa0be83};
        K[88] = {1'b0, -16'sd6, 128'hb60b60b60b60b60b60b60b60b60b60b6};
        K[89] = {1'b0, -16'sd6, 128'hae4c415c9882b9310572620ae4c415ca};
        K[90] = {1'b0, -16'sd6, 128'ha72f05397829cbc14e5e0a72f0539783};
        K[91] = {1'b0, -16'sd6, 128'ha0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a1};
        K[92] = {1'b0, -16'sd6, 128'h9a90e7d95bc609a90e7d95bc609a90e8};
        K[93] = {1'b0, 16'sd0, 128'h80000000000000000000000000000000};
        K[94] = {1'b0, 16'sd0, 128'h80000000000000000000000000000000};
        K[95] = {1'b0, -16'sd1, 128'h80000000000000000000000000000000};
        K[96] = {1'b0, -16'sd3, 128'haaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab};
        K[97] = {1'b0, -16'sd5, 128'haaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab};
        K[98] = {1'b0, -16'sd7, 128'h88888888888888888888888888888889};
        K[99] = {1'b0, -16'sd10, 128'hb60b60b60b60b60b60b60b60b60b60b6};
        K[100] = {1'b0, -16'sd13, 128'hd00d00d00d00d00d00d00d00d00d00d0};
        K[101] = {1'b0, -16'sd16, 128'hd00d00d00d00d00d00d00d00d00d00d0};
        K[102] = {1'b0, -16'sd19, 128'hb8ef1d2ab6399c7d560e4472800b8ef2};
        K[103] = {1'b0, -16'sd22, 128'h93f27dbbc4fae397780b69f5333c725b};
        K[104] = {1'b0, -16'sd26, 128'hd7322b3faa271c7f3a3f25c1bee38f10};
        K[105] = {1'b0, -16'sd29, 128'h8f76c77fc6c4bdaa26d4c3d67f425f60};
        K[106] = {1'b0, -16'sd33, 128'hb092309d43684be51c198e91d7b4269e};
        K[107] = {1'b0, -16'sd37, 128'hc9cba54603e4e905d6f8a2efd1f27546};
        K[108] = {1'b0, -16'sd41, 128'hd73f9f399dc0f88ec32b58774657f48f};
        K[109] = {1'b0, -16'sd45, 128'hd73f9f399dc0f88ec32b58774657f48f};
        K[110] = {1'b0, -16'sd49, 128'hca963b81856a53593028cbbb8d7ff53c};
        K[111] = {1'b0, -16'sd53, 128'hb413c31dcbecbbdd8024435161554bc3};
        K[112] = {1'b0, -16'sd57, 128'h97a4da340a0ab92650f61dbdcb3a5abf};
        K[113] = {1'b0, -16'sd62, 128'hf2a15d201011283d4e5695fc785d5dff};
        K[114] = {1'b0, -16'sd66, 128'hb8dc77b6e7ab8c5f78a37e77372290c2};
        K[115] = {1'b0, -16'sd70, 128'h8671cb6dbfc294a286485bf99c763abc};
        K[116] = {1'b0, -16'sd75, 128'hbb0da098b1c0cecbdc3826ebfb13cc27};
        K[117] = {1'b0, -16'sd80, 128'hf96780cb97abbe6525a033e54ec51034};
        K[118] = {1'b0, -16'sd84, 128'h9f9e66e8b2fd46a722520cbbb7885c4a};
        K[119] = {1'b0, -16'sd89, 128'hc4742fe35272cd1c790285d3580a4a34};
        K[120] = {1'b0, -16'sd94, 128'he8d58e16e67519054d0c78aea13b9a50};
        K[121] = {1'b0, -16'sd98, 128'h850c5131a842e9b9e2e28e1aa546a152};
        K[122] = {1'b0, -16'sd103, 128'h92cfcc5a1ac56bd5f1873bb378948eb3};
        K[123] = {1'b0, -16'sd1, 128'hb17217f7d1cf79abc9e3b39803f2f6af};
        K[124] = {1'b0, 16'sd1, 128'hc90fdaa22168c234c4c6628b80dc1cd1};
        K[125] = {1'b0, 16'sd0, 128'hc90fdaa22168c234c4c6628b80dc1cd1};
        K[126] = {1'b0, 16'sd0, 128'hb504f333f9de6484597d89b3754abe9f};
        K[127] = {1'b0, 16'sd0, 128'h80000000000000000000000000000000};
    end
    localparam int KS = 0, KC = 17, KA = 35, KT = 52, KL = 66, KE = 93;
    localparam int K_LN2 = 123, K_PI = 124, K_PIO2 = 125, K_SQRT2 = 126, K_ONE = 127;
    localparam logic [127:0] TWO_OVER_PI = 128'ha2f9836e4e441529fc2757d1f534ddc1;
    localparam logic [256:0] PIO2_FIX = 257'h1921fb54442d18469898cc51701b839a252049c1114cf98e804177d4c76273645;
    localparam logic [79:0] X_ONE = {16'h3fff, 64'h8000000000000000};
    localparam logic [63:0] D_LOG2 = 64'h3fe62e42fefa39ef;          // log(2.0)
    localparam logic [63:0] D_PI = 64'h400921fb54442d18;
    localparam logic [63:0] D_PIO2 = 64'h3ff921fb54442d18;
    localparam logic [63:0] D_PIO4 = 64'h3fe921fb54442d18;
    localparam logic [63:0] D_3PIO4 = 64'h4002d97c7f3321d2;

    function automatic logic [7:0] clz128(input logic [127:0] v);
        clz128 = 128;
        for (int i = 0; i < 128; i++) if (v[i]) clz128 = 8'(127 - i);
    endfunction
    function automatic bf_t bf_neg(input bf_t a);
        bf_t r;
        r = a;
        r.s = !a.s;
        return r;
    endfunction
    function automatic bf_t bf_mul(input bf_t a, input bf_t b);
        /* verilator no_inline_task */
        logic [255:0] p;
        bf_t r;
        // Products below the exponent range are far below any result's last bit.
        if (a.m == 0 || b.m == 0 || 17'(a.e) + 17'(b.e) < -17'sd32700) return BF0;
        p = {128'b0, a.m} * {128'b0, b.m};
        r.s = a.s ^ b.s;
        if (p[255]) begin r.m = p[255:128]; r.e = a.e + b.e + 16'sd1; end
        else begin r.m = p[254:127]; r.e = a.e + b.e; end
        return r;
    endfunction
    function automatic bf_t bf_add(input bf_t a_in, input bf_t b_in);
        /* verilator no_inline_task */
        bf_t a, b, r;
        logic signed [16:0] d;
        logic [127:0] mb, diff;
        logic [128:0] sum;
        logic [7:0] n;
        if (a_in.m == 0) return b_in;
        if (b_in.m == 0) return a_in;
        if (a_in.e < b_in.e || (a_in.e == b_in.e && a_in.m < b_in.m)) begin a = b_in; b = a_in; end
        else begin a = a_in; b = b_in; end
        d = 17'(a.e) - 17'(b.e);
        mb = d > 127 ? 128'b0 : b.m >> d;
        r.s = a.s;
        if (a.s == b.s) begin
            sum = {1'b0, a.m} + {1'b0, mb};
            if (sum[128]) begin r.m = sum[128:1]; r.e = a.e + 16'sd1; end
            else begin r.m = sum[127:0]; r.e = a.e; end
        end else begin
            diff = a.m - mb;
            if (diff == 0) return BF0;
            n = clz128(diff);
            r.m = diff << n;
            r.e = a.e - 16'(n);
        end
        return r;
    endfunction
    function automatic bf_t bf_int(input logic signed [31:0] v);
        logic [31:0] a;
        bf_t r;
        logic [7:0] n;
        if (v == 0) return BF0;
        a = v < 0 ? -v : v;
        n = clz128({96'b0, a});
        r.s = v < 0;
        r.m = {96'b0, a} << n;
        r.e = 16'(127 - n);
        return r;
    endfunction
    function automatic bf_t bf_x80(input logic [79:0] x);
        bf_t r;
        logic [6:0] n;
        if (x[78:0] == 0) return BF0;
        n = clz64(x[63:0]);
        r.s = x[79];
        r.m = {x[63:0] << n, 64'b0};
        r.e = 16'(32'(x[78:64]) - 16383 - 32'(n) + (x[78:64] == 0 ? 1 : 0));
        return r;
    endfunction
    function automatic bf_t bf_dbl(input logic [63:0] d);
        return bf_x80(from_f64(d));
    endfunction
    // Round to the nearest double (ties to even), with subnormals.
    function automatic logic [63:0] bf_round(input bf_t a);
        /* verilator no_inline_task */
        logic signed [31:0] de, t;
        logic [127:0] mant, rest;
        logic guard, sticky;
        logic [63:0] rr;
        if (a.m == 0) return {a.s, 63'b0};
        de = 32'(a.e) + 1023;
        t = de >= 1 ? 75 : 75 + 1 - de;
        if (t > 140) t = 140;
        mant = t >= 128 ? 128'b0 : a.m >> t;
        guard = t - 1 < 128 ? a.m[t - 1] : 1'b0;
        rest = t - 1 >= 128 ? a.m : a.m & ((128'd1 << (t - 1)) - 128'd1);
        sticky = rest != 0;
        rr = mant[63:0] + {63'b0, guard && (sticky || mant[0])};
        if (de >= 1) begin
            if (rr[53]) begin rr = rr >> 1; de = de + 1; end
            if (de >= 2047) return {a.s, 11'h7ff, 52'b0};
            return {a.s, de[10:0], rr[51:0]};
        end
        return {a.s, rr[62:0]};
    endfunction
    // IEEE double result of an extended operation rounded to 53 bits.
    function automatic logic [79:0] dbl(input logic [79:0] x);
        return from_f64(to_f64(x, RN));
    endfunction
    function automatic logic d_nan(input logic [63:0] d);
        return d[62:52] == 11'h7ff && d[51:0] != 0;
    endfunction
    function automatic logic d_inf(input logic [63:0] d);
        return d[62:0] == 63'h7ff0000000000000;
    endfunction
    function automatic logic d_zero(input logic [63:0] d);
        return d[62:0] == 0;
    endfunction
    function automatic logic [63:0] d_quiet(input logic [63:0] d);
        return d | 64'h0008000000000000;
    endfunction

    function automatic u_t bf_u(input bf_t a);
        return '{s: a.s, e: 32'(a.e) + 32'sd16383, m: {a.m[127:1], 1'b1}};
    endfunction
    // Argument reduction of |x| for 0.5 <= |x| <= 2^63: {r, k mod 4}
    function automatic logic [146:0] reduce(input logic [79:0] x);
        /* verilator no_inline_task */
        logic [63:0] mm;
        logic signed [31:0] ee, p;
        logic [192:0] pk;
        logic [63:0] k;
        logic [330:0] xf, kp, rv;
        logic neg;
        bf_t r;
        mm = x[63:0];
        ee = 32'(x[78:64]) - 16446;
        pk = {129'b0, mm} * {65'b0, TWO_OVER_PI};
        pk = pk + (193'd1 << (127 - ee));
        k = 64'(pk >> (128 - ee));
        xf = {267'b0, mm} << (256 + ee);
        kp = {267'b0, k} * {74'b0, REF ? PIO2_FIX : {PIO2_FIX[256:191], 191'b0}};
        rv = xf - kp;
        neg = rv[330];
        if (neg) rv = -rv;
        p = 0;
        for (int i = 0; i < 331; i++) if (rv[i]) p = i;
        rv = rv << (330 - p);
        r.s = neg;
        r.m = rv[330:203];
        r.e = 16'(p - 256);
        if (rv == 0) r = BF0;
        return {r, k[1:0]};
    endfunction

    // ------------------------------------------------------------------
    // Sequencer
    typedef enum logic [5:0] {
        T_IDLE, T_START, T_DIV, T_HORNER,
        T_SC0, T_SC1, T_SC2, T_SC3, T_SC4, T_SC5,
        T_AT0, T_AT1, T_AT2, T_AT3, T_AT4, T_AT5, T_AT6,
        T_LG0, T_LG1, T_LG2, T_LG3, T_LG4, T_LG5,
        T_EX0, T_EX1, T_EX2,
        T_XD,                               // extended division for double arithmetic
        T_OP1, T_OP2, T_OP3, T_OP4, T_OP5, T_OP6, T_OP7,
        T_DONE
    } tstate_t;
    tstate_t ts, ret, dret;
    logic [3:0] lop;
    logic [63:0] d0, d1;                    // ST0, ST1 as doubles (current rounding mode)
    bf_t rr [8];
    logic [1:0] quad;
    logic xneg;
    // Horner: acc = K[hb + hn - 1]; acc = acc * hz + K[hb + i] for i = hn-2 .. 0
    bf_t hacc, hz;
    logic [6:0] hb, hi;
    logic [2:0] hdst;
    // Divider: q = floor(ma * 2^128 / mb), 129 bits, with a sticky bit
    logic [128:0] drem;
    logic [128:0] dq;
    logic [127:0] dmb;
    logic [7:0] dcnt;
    logic signed [15:0] dexp;
    logic dsign;
    logic [2:0] ddst;
    logic dsticky;
    bf_t dres;
    logic [4:0] ph;                         // instruction phase
    logic [79:0] xa, xb, xt, xp;            // extended temporaries; xp = FPREM fptemp
    logic [63:0] dt;
    logic [3:0] jj;

    task automatic horner(input logic [6:0] base, input logic [6:0] n, input bf_t z,
                          input logic [2:0] dst, input tstate_t back);
        hacc <= K[base + n - 7'd1];
        hz <= z;
        hb <= base;
        hi <= n - 7'd1;
        hdst <= dst;
        ret <= back;
        ts <= T_HORNER;
    endtask
    task automatic bdiv(input bf_t x, input bf_t y, input logic [2:0] dst, input tstate_t back);
        if (x.m == 0) begin
            rr[dst] <= BF0;
            dsticky <= 0;
            ts <= back;
        end else begin
            drem <= {1'b0, x.m};
            dmb <= y.m;
            dq <= 0;
            dcnt <= 0;
            dexp <= x.e - y.e;
            dsign <= x.s ^ y.s;
            ddst <= dst;
            dret <= back;
            ts <= T_DIV;
        end
    endtask
    // Extended division rounded to 53 bits (IEEE double division of the
    // double-valued operands): xa / xb into xt, finite nonzero xb.
    task automatic xdiv(input logic [79:0] x, input logic [79:0] y, input tstate_t back);
        xa <= x;
        xb <= y;
        if (x[78:0] == 0 || is_nan(x) || is_nan(y) || x[78:64] == 15'h7fff || y[78:64] == 15'h7fff) begin
            // zero, NaN or infinite operands: IEEE results, no rounding needed
            if (is_nan(x) || is_nan(y)) xt <= is_nan(x) ? (x | {16'b0, 64'h4000000000000000}) : (y | {16'b0, 64'h4000000000000000});
            else if (x[78:64] == 15'h7fff && y[78:64] == 15'h7fff) xt <= X_NAN;
            else if (x[78:64] == 15'h7fff) xt <= {x[79] ^ y[79], X_INF};
            else xt <= {x[79] ^ y[79], 79'b0};
            ts <= back;
        end else begin
            ret <= back;
            bdiv(bf_x80(x), bf_x80(y), 3'd7, T_XD);
        end
    endtask
    function automatic logic [79:0] xmul(input logic [79:0] x, input logic [79:0] y);
        return dbl(fmul(x, y, 2'd1, RN));
    endfunction
    function automatic logic [79:0] xsub(input logic [79:0] x, input logic [79:0] y);
        return dbl(fadd(x, y, 1'b1, 2'd1, RN));
    endfunction

    // Result registers
    task automatic finish(input logic [79:0] v0, input logic [79:0] v1, input logic [1:0] kd,
                          input logic [15:0] c, input logic [15:0] cm, input logic nr);
        r0 <= v0; r1 <= v1; kind <= kd; cc <= c; ccmask <= cm; nores <= nr;
        ts <= T_DONE;
    endtask

    logic [63:0] sin_d, cos_d;
    logic [79:0] e0, e1;                    // REF = 0: ST0, ST1
    logic signed [15:0] lexp;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ts <= T_IDLE;
            done <= 0;
            u0 <= '0; u1 <= '0;
            r0 <= 0; r1 <= 0; cc <= 0; ccmask <= 0; kind <= 0; nores <= 1;
        end else begin
            done <= 0;
            case (ts)
            T_IDLE: if (go) begin
                lop <= op;
                d0 <= to_f64(x0, rc);
                d1 <= to_f64(x1, rc);
                e0 <= x0;
                e1 <= x1;
                ph <= 0;
                ts <= T_START;
                if (!REF) case (op)
                    4'b0011: ts <= T_AT0;
                    4'b0000: ts <= T_EX0;
                    4'b0001, 4'b1001: ts <= T_LG0;
                    default: ts <= T_SC0;
                endcase
            end
            T_START: begin
                case (lop)
                    4'b1110, 4'b1111, 4'b1011, 4'b0010: begin
                        // FSIN FCOS FSINCOS FPTAN: QEMU checks |x| > MAXTAN (2^63)
                        if (!d_nan(d0) && (d0[62:52] > 11'd1086 || (d0[62:52] == 11'd1086 && d0[51:0] != 0)))
                            finish(x0, x1, 2'd0, 16'h0400, 16'h0400, 1'b1);
                        else if (d_nan(d0)) begin
                            // glibc returns x/x or x-x: the quiet NaN
                            logic [79:0] qn;
                            qn = from_f64(d_quiet(d0));
                            if (lop == 4'b0010) finish(qn, X_ONE, 2'd2, 16'h0, 16'h0400, 1'b0);
                            else if (lop == 4'b1011) finish(qn, qn, 2'd2, 16'h0, 16'h0400, 1'b0);
                            else finish(qn, qn, 2'd0, 16'h0, 16'h0400, 1'b0);
                        end else if (d_zero(d0)) begin
                            if (lop == 4'b0010) finish(from_f64(d0), X_ONE, 2'd2, 16'h0, 16'h0400, 1'b0);
                            else if (lop == 4'b1011) finish(from_f64(d0), X_ONE, 2'd2, 16'h0, 16'h0400, 1'b0);
                            else if (lop == 4'b1111) finish(X_ONE, X_ONE, 2'd0, 16'h0, 16'h0400, 1'b0);
                            else finish(from_f64(d0), X_ONE, 2'd0, 16'h0, 16'h0400, 1'b0);
                        end else ts <= T_SC0;
                    end
                    4'b0011: begin
                        // FPATAN: ST1 = atan2(ST1, ST0), pop (glibc __ieee754_atan2 special cases)
                        logic [63:0] y, x;
                        y = d1; x = d0;
                        if (d_nan(x)) finish(from_f64(d_quiet(x)), x1, 2'd1, 16'h0, 16'h0, 1'b0);
                        else if (d_nan(y)) finish(from_f64(d_quiet(y)), x1, 2'd1, 16'h0, 16'h0, 1'b0);
                        else if (d_zero(y)) finish(from_f64(x[63] ? {y[63], D_PI[62:0]} : y), x1, 2'd1, 16'h0, 16'h0, 1'b0);
                        else if (d_zero(x)) finish(from_f64({y[63], D_PIO2[62:0]}), x1, 2'd1, 16'h0, 16'h0, 1'b0);
                        else if (d_inf(x) && !x[63])
                            finish(from_f64(d_inf(y) ? {y[63], D_PIO4[62:0]} : {y[63], 63'b0}), x1, 2'd1, 16'h0, 16'h0, 1'b0);
                        else if (d_inf(x))
                            finish(from_f64(d_inf(y) ? {y[63], D_3PIO4[62:0]} : {y[63], D_PI[62:0]}), x1, 2'd1, 16'h0, 16'h0, 1'b0);
                        else if (d_inf(y)) finish(from_f64({y[63], D_PIO2[62:0]}), x1, 2'd1, 16'h0, 16'h0, 1'b0);
                        else ts <= T_AT0;
                    end
                    4'b0000: begin
                        // F2XM1: pow(2, x) - 1.0
                        if (d_nan(d0)) finish(from_f64(d_quiet(d0)), x1, 2'd0, 16'h0, 16'h0, 1'b0);
                        else if (d_inf(d0)) finish(d0[63] ? {1'b1, X_ONE[78:0]} : {1'b0, X_INF}, x1, 2'd0, 16'h0, 16'h0, 1'b0);
                        else if (d_zero(d0)) finish(80'b0, x1, 2'd0, 16'h0, 16'h0, 1'b0);
                        else if (!d0[63] && d0[62:52] >= 11'd1033) finish({1'b0, X_INF}, x1, 2'd0, 16'h0, 16'h0, 1'b0);
                        else if (d0[63] && d0[62:52] >= 11'd1034) finish({1'b1, X_ONE[78:0]}, x1, 2'd0, 16'h0, 16'h0, 1'b0);
                        else ts <= T_EX0;
                    end
                    4'b0001, 4'b1001: begin
                        // FYL2X: ST0 > 0; FYL2XP1: ST0 + 1.0 > 0
                        logic [63:0] t;
                        t = lop == 4'b1001 ? to_f64(fadd(from_f64(d0), X_ONE, 1'b0, 2'd1, RN), RN) : d0;
                        dt <= t;
                        if (d_nan(t) || t[63] || d_zero(t)) finish(x0, x1, 2'd0, 16'h0400, 16'h4700, 1'b1);
                        else if (d_inf(t)) begin
                            xt <= {1'b0, X_INF};
                            ts <= T_OP1;
                        end else ts <= T_LG0;
                    end
                    default: begin
                        // FPREM (1000), FPREM1 (0101)
                        logic signed [31:0] ed;
                        ed = 32'(x0[78:64]) - 32'(x1[78:64]);
                        if (d_inf(d0) || d_nan(d0) || d_nan(d1) || d_zero(d1))
                            finish({1'b0, 15'h7fff, 64'hc000000000000000}, x1, 2'd0, 16'h0, 16'h4700, 1'b0);
                        else if (ed < 0) finish(x0, x1, 2'd0, 16'h0, 16'h4700, 1'b1);
                        else if (ed < 53) begin
                            ph <= 0;
                            xdiv(from_f64(d0), from_f64(d1), T_OP4);
                        end else begin
                            // C2 = 1, partial remainder with fptemp = 2^(expdif - N)
                            logic signed [31:0] pw;
                            pw = lop == 4'b1000 ? ed - (32 + (ed % 32)) : ed - 50;
                            xp <= dbl({1'b0, 15'(32'sd16383 + pw), 64'h8000000000000000});
                            ph <= 8;
                            xdiv(from_f64(d0), from_f64(d1), T_OP5);
                        end
                    end
                endcase
            end
            T_HORNER: begin
                if (hi == 0) begin
                    rr[hdst] <= hacc;
                    ts <= ret;
                end else begin
                    hacc <= bf_add(bf_mul(hacc, hz), K[hb + hi - 7'd1]);
                    hi <= hi - 7'd1;
                end
            end
            T_DIV: begin
                logic [128:0] r2;
                logic qb;
                qb = drem >= {1'b0, dmb};
                r2 = qb ? drem - {1'b0, dmb} : drem;
                dq <= {dq[127:0], qb};
                drem <= {r2[127:0], 1'b0};
                if (dcnt == 128) begin
                    logic [128:0] q;
                    bf_t res;
                    q = {dq[127:0], qb};
                    res.s = dsign;
                    if (q[128]) begin res.m = q[128:1]; res.e = dexp; dsticky <= q[0] || r2 != 0; end
                    else begin res.m = q[127:0]; res.e = dexp - 16'sd1; dsticky <= r2 != 0; end
                    rr[ddst] <= res;
                    ts <= dret;
                end else dcnt <= dcnt + 1'b1;
            end
            T_XD: begin
                // rr[7] holds the 128-bit quotient; round it as floatx80_div would at 53 bits
                xt <= dbl(rpack(2'd1, RN, rr[7].s, 32'(rr[7].e) + 32'sd16383, rr[7].m[127:64],
                                rr[7].m[63:0] | {63'b0, dsticky}));
                ts <= ret;
            end
            // ---------------- sin / cos ----------------
            T_SC0: begin
                xneg <= e0[79];
                if (!REF) begin
                    if (e0[78:64] < 15'h3ffe) begin
                        rr[0] <= bf_x80({1'b0, e0[78:0]});
                        quad <= 0;
                    end else {rr[0], quad} <= reduce(e0);
                end else if (d0[62:52] < 11'd1022) begin
                    rr[0] <= bf_dbl({1'b0, d0[62:0]});
                    quad <= 0;
                end else begin
                    logic [146:0] red;
                    red = reduce(from_f64(d0));
                    rr[0] <= red[146:2];
                    quad <= red[1:0];
                end
                ts <= T_SC1;
            end
            T_SC1: begin
                rr[1] <= bf_mul(rr[0], rr[0]);
                ts <= T_SC2;
            end
            T_SC2: horner(7'(KS), 7'd17, rr[1], 3'd2, T_SC3);
            T_SC3: begin
                rr[2] <= bf_mul(rr[0], rr[2]);            // sin r
                horner(7'(KC), 7'd18, rr[1], 3'd3, T_SC4); // cos r
            end
            T_SC4: begin
                bf_t s, c;
                case (quad)
                    0: begin s = rr[2]; c = rr[3]; end
                    1: begin s = rr[3]; c = bf_neg(rr[2]); end
                    2: begin s = bf_neg(rr[2]); c = bf_neg(rr[3]); end
                    default: begin s = bf_neg(rr[3]); c = rr[2]; end
                endcase
                if (xneg) s = bf_neg(s);
                rr[4] <= s;
                rr[5] <= c;
                sin_d <= bf_round(s);
                cos_d <= bf_round(c);
                if (lop == 4'b0010) bdiv(s, c, 3'd6, T_SC5);
                else ts <= T_SC5;
            end
            T_SC5: begin
                u0 <= bf_u(lop == 4'b1110 || lop == 4'b1011 ? rr[4] : lop == 4'b1111 ? rr[5] : rr[6]);
                u1 <= bf_u(rr[5]);
                if (lop == 4'b1110) finish(from_f64(sin_d), x1, 2'd0, 16'h0, 16'h0400, 1'b0);
                else if (lop == 4'b1111) finish(from_f64(cos_d), x1, 2'd0, 16'h0, 16'h0400, 1'b0);
                else if (lop == 4'b1011) finish(from_f64(sin_d), from_f64(cos_d), 2'd2, 16'h0, 16'h0400, 1'b0);
                else finish(from_f64(bf_round(rr[6])), X_ONE, 2'd2, 16'h0, 16'h0400, 1'b0);
            end
            // ---------------- atan2 ----------------
            T_AT0: begin
                bf_t ay, ax;
                ay = REF ? bf_dbl({1'b0, d1[62:0]}) : bf_x80({1'b0, e1[78:0]});
                ax = REF ? bf_dbl({1'b0, d0[62:0]}) : bf_x80({1'b0, e0[78:0]});
                quad[0] <= ay.e > ax.e || (ay.e == ax.e && ay.m > ax.m);   // swap
                if (ay.e > ax.e || (ay.e == ax.e && ay.m > ax.m)) bdiv(ax, ay, 3'd0, T_AT1);
                else bdiv(ay, ax, 3'd0, T_AT1);
            end
            T_AT1: begin
                // j = round(16 z), z in [0, 1]
                logic signed [31:0] sh;
                logic [133:0] fx;
                logic [4:0] j;
                sh = 32'(rr[0].e) + 4;            // 16 z = m * 2^(e + 4 - 127)
                if (rr[0].m == 0 || sh < -1) j = 0;
                else begin
                    fx = {6'b0, rr[0].m} << (sh + 1);
                    j = 5'((fx[133:127] + 7'd1) >> 1);
                end
                if (j > 16) j = 16;
                jj <= j[3:0];
                quad[1] <= j[4];
                rr[1] <= bf_int(32'(j)) == BF0 ? BF0 : '{s: 1'b0, e: bf_int(32'(j)).e - 16'sd4, m: bf_int(32'(j)).m};
                ts <= T_AT2;
            end
            T_AT2: begin
                rr[2] <= bf_add(rr[0], bf_neg(rr[1]));                       // z - c
                rr[3] <= bf_add(K[K_ONE], bf_mul(rr[0], rr[1]));             // 1 + z c
                ts <= T_AT3;
            end
            T_AT3: bdiv(rr[2], rr[3], 3'd4, T_AT4);                          // u
            T_AT4: begin
                rr[5] <= bf_mul(rr[4], rr[4]);
                ts <= T_AT5;
            end
            T_AT5: horner(7'(KT), 7'd14, rr[5], 3'd6, T_AT6);
            T_AT6: begin
                bf_t t;
                t = bf_add(K[KA + {quad[1], jj}], bf_mul(rr[4], rr[6]));
                if (quad[0]) t = bf_add(K[K_PIO2], bf_neg(t));
                if (e0[79]) t = bf_add(K[K_PI], bf_neg(t));
                t.s = e1[79];
                u0 <= bf_u(t);
                finish(from_f64(bf_round(t)), x1, 2'd1, 16'h0, 16'h0, 1'b0);
            end
            // ---------------- log ----------------
            T_LG0: begin
                bf_t m;
                logic signed [15:0] e;
                m = REF ? bf_dbl(dt) : bf_x80(e0);
                e = m.e;
                m.e = 0;
                if (m.m > K[K_SQRT2].m) begin m.e = -16'sd1; e = e + 16'sd1; end
                rr[0] <= m;
                rr[1] <= bf_mul(bf_int(32'(e)), K[K_LN2]);
                rr[2] <= bf_add(m, bf_neg(K[K_ONE]));
                rr[3] <= bf_add(m, K[K_ONE]);
                lexp <= e;
                if (!REF && lop == 4'b1001) begin
                    // log2(1 + x): s = x / (2 + x)
                    rr[2] <= bf_x80(e0);
                    rr[3] <= bf_add(bf_x80(e0), bf_int(32'd2));
                    lexp <= 0;
                end
                ts <= T_LG1;
            end
            T_LG1: bdiv(rr[2], rr[3], 3'd4, T_LG2);                           // s
            T_LG2: begin
                rr[5] <= bf_mul(rr[4], rr[4]);
                ts <= T_LG3;
            end
            T_LG3: horner(7'(KL), 7'd27, rr[5], 3'd6, T_LG4);
            T_LG4: begin
                bf_t l;
                l = bf_mul(rr[4], rr[6]);
                if (l.m != 0) l.e = l.e + 16'sd1;                              // 2 atanh(s)
                if (REF) begin
                    l = bf_add(rr[1], l);
                    xt <= from_f64(bf_round(l));
                    ts <= T_OP1;
                end else bdiv(l, K[K_LN2], 3'd0, T_LG5);
            end
            T_LG5: begin
                // ST1 * (exponent + log2(m)); exact for powers of two
                bf_t l;
                bf_t y;
                y = bf_x80(e1);
                y.e = 0;
                l = bf_mul(bf_add(bf_int(32'(lexp)), rr[0]), y);
                u0 <= bf_u(l);
                y = bf_x80(e1);
                u0.e <= 32'(l.e) + 32'(y.e) + 32'sd16383;       // below the bf_t range at times
                if (rr[0].m == 0) u0.m[0] <= 0;
                finish(x0, x1, 2'd1, 16'h0, 16'h0, 1'b0);
            end
            // ---------------- 2^x ----------------
            T_EX0: begin
                // n = round(x) (ties to even), f = x - n
                logic [79:0] nx;
                logic [64:0] ni;
                nx = rndint(REF ? from_f64(d0) : e0, RN);
                ni = to_i64(nx, RZ);
                rr[0] <= bf_add(REF ? bf_dbl(d0) : bf_x80(e0), bf_neg(bf_x80(nx)));
                dexp <= 16'(ni[15:0]);
                ts <= T_EX1;
            end
            // REF = 0: (e^t - 1) / t, so that small arguments keep their precision
            T_EX1: begin
                rr[2] <= bf_mul(rr[0], K[K_LN2]);
                if (REF) horner(7'(KE), 7'd30, bf_mul(rr[0], K[K_LN2]), 3'd1, T_EX2);
                else horner(7'(KE + 1), 7'd29, bf_mul(rr[0], K[K_LN2]), 3'd1, T_EX2);
            end
            T_EX2: begin
                bf_t p;
                p = REF ? rr[1] : bf_mul(rr[1], rr[2]);
                if (!REF && dexp != 0) begin
                    p = bf_add(p, K[K_ONE]);
                    p.e = p.e + dexp;
                    p = bf_add(p, bf_neg(K[K_ONE]));
                end else p.e = p.e + dexp;
                u0 <= bf_u(p);
                if (rr[0].m == 0) u0.m[0] <= 0;
                finish(dbl(fadd(from_f64(bf_round(p)), X_ONE, 1'b1, 2'd1, RN)), x1, 2'd0, 16'h0, 16'h0, 1'b0);
            end
            // ---------------- FYL2X / FYL2XP1 tail: log(x) / log(2.0) * ST1 ----------------
            T_OP1: xdiv(xt, from_f64(D_LOG2), T_OP2);
            T_OP2: finish(xmul(xt, from_f64(d1)), x1, 2'd1, 16'h0, 16'h0, 1'b0);
            // ---------------- FPREM / FPREM1 ----------------
            T_OP4: begin
                // expdif < 53: dblq = st0 / st1, then chop (FPREM) or rint (FPREM1)
                logic [79:0] q, prod, res;
                logic [64:0] qi;
                q = rndint(xt, lop == 4'b1000 ? RZ : RN);
                prod = xmul(from_f64(d1), q);
                res = xsub(from_f64(d0), prod);
                qi = to_i64({1'b0, q[78:0]}, RZ);
                finish(res, x1, 2'd0, {1'b0, qi[1], 4'b0, qi[0], qi[2], 8'b0}, 16'h4700, 1'b0);
            end
            T_OP5: xdiv(xt, xp, T_OP6);                                      // (st0 / st1) / fptemp
            T_OP6: begin
                logic [79:0] t, prod;
                t = rndint(xt, RZ);
                prod = xmul(xmul(from_f64(d1), t), xp);
                finish(xsub(from_f64(d0), prod), x1, 2'd0, 16'h0400, 16'h0400, 1'b0);
            end
            T_DONE: begin
                done <= 1;
                ts <= T_IDLE;
            end
            default: ts <= T_IDLE;
            endcase
        end
    end
endmodule
/* verilator lint_on BLKSEQ */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on WIDTHTRUNC */
/* verilator lint_on WIDTHEXPAND */
