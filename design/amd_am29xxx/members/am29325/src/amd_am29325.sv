// amd_am29325.sv — AMD Am29325 32-bit floating-point processor
//
// Contract: Am29325 datasheet, AMD 1988 Am29C300/29300 Data Book pages
// 4-24..4-56 (see ../references/README.md). Eight-operation FP ALU in
// IEEE and DEC formats, four rounding modes, six status flags, R/S/F
// register file with ENR/ENS/ENF enables and FT0/FT1 feedthrough, and
// three I/O datapath modes with falling-edge holding registers.
//
// Timing: the ALU is combinational from the R/S register outputs (or
// the buses under FT0). At each rising edge R/S load the buses while F
// and the flag register capture the ALU output computed from the
// pre-edge registers — the device's two-edge operand->result pipeline.
// Falling edges clock the single-bus / 16-bit holding registers.
//
// Exact-magnitude arithmetic: every arithmetic path produces an exact
// (or GRS-equivalent) magnitude M * 2^E for the shared rounder, so
// rounding decisions match the oracle's exact rational arithmetic.
//
// There is no reset pin; power-up is modeled as all-zero (spec ledger).

`default_nettype none

module amd_am29325 (
    input  wire        clk,
    // operand input buses
    input  wire [31:0] r_bus_i,
    input  wire [31:0] s_bus_i,
    // operation select (I2..I0) and port multiplexers
    input  wire [2:0]  op_i,
    input  wire        i3_i,      // 1: ALU S port = register F
    input  wire        i4_i,      // 1: register R input = ALU F port
    // rounding (RND1 RND0): 00 nearest, 01 -inf, 10 +inf, 11 toward 0
    input  wire [1:0]  rnd_i,
    input  wire        proj_i,    // 1: projective infinity handling
    input  wire        ieee_i,    // 1: IEEE format, 0: DEC format
    // I/O mode: ONEBUS / S16-32
    input  wire        onebus_i,
    input  wire        s1632_i,
    // feedthrough and register enables (ENR/ENS/ENF active low)
    input  wire        ft0_i,
    input  wire        ft1_i,
    input  wire        enr_ni,
    input  wire        ens_ni,
    input  wire        enf_ni,
    input  wire        oe_i,      // OE: high = F bus undriven
    // F-bus pad split and flags {invalid,inexact,nan,ovf,unf,zero}
    output logic [31:0] f_o,
    output logic        f_oe_o,
    output logic [5:0]  flag_o
);

    // ------------------------------------------------------------------
    // Register state
    // ------------------------------------------------------------------
    logic [31:0] r_q, s_q, f_q;
    logic [5:0]  flags_q;   // {invalid,inexact,nan,overflow,underflow,zero}
    logic [31:0] s_hold_q;  // single-bus mode: full 32-bit S operand
    logic [15:0] r_lsb_q, s_lsb_q;  // 16-bit mode: halfword holds

    // ------------------------------------------------------------------
    // Format decode. value = m24 * 2^(exp - BASE) with BASE = 150
    // (IEEE) / 152 (DEC); m24 in [2^23, 2^24) for normals.
    // ------------------------------------------------------------------
    localparam [2:0] K_ZERO = 3'd0;  // zero, or a denormal (acts as zero)
    localparam [2:0] K_NORM = 3'd1;
    localparam [2:0] K_INF  = 3'd2;
    localparam [2:0] K_NAN  = 3'd3;
    localparam [2:0] K_RES  = 3'd4;  // DEC-reserved operand

    localparam [31:0] QUIET_INVALID_NAN = 32'h7FA0_0000;
    localparam [31:0] DEC_RESERVED      = 32'h8000_0000;
    localparam [31:0] INF_WORD_P        = 32'h7F80_0000;

    function automatic [2:0] ieee_kind(input [30:0] w);
        begin
            if (w[30:23] == 8'h00)
                ieee_kind = K_ZERO;  // zero or denormal: acts as zero
            else if (w[30:23] == 8'hFF)
                ieee_kind = (w[22:0] == 23'b0) ? K_INF : K_NAN;
            else
                ieee_kind = K_NORM;
        end
    endfunction

    function automatic [2:0] dec_kind(input [8:0] w);
        begin
            if (w[7:0] == 8'h00)
                dec_kind = w[8] ? K_RES : K_ZERO;
            else
                dec_kind = K_NORM;
        end
    endfunction

    // ------------------------------------------------------------------
    // Shared rounder/packer. Exact magnitude M * 2^E (M <= 2^50, E
    // signed) is normalized to a 24-bit mantissa with guard/round/sticky,
    // rounded per RND (DEC nearest ties go to the larger magnitude,
    // directed modes are sign-aware) and encoded in the destination
    // format. IEEE: rounded magnitude >= 2^128 -> +/-inf, < 2^-126 ->
    // same-sign zero. DEC: >= 2^127 -> reserved 80000000, < 2^-128 ->
    // 00000000. Returns {word[31:0], inexact, ovf, unf, zero}.
    // ------------------------------------------------------------------
    function automatic [35:0] pack_res(
            input        sgn,
            input [49:0] M,
            input signed [10:0] E,
            input [1:0]  mode,
            input        tie_dec,  // DEC-mode nearest tie rule
            input        dest_ieee);
        logic [5:0]  k;
        logic        found;
        logic [5:0]  sh;       // right-shift amount (k >= 23)
        logic [5:0]  sb;
        logic signed [7:0] shs;  // signed k - 23 (exponent compensation)
        // only sr[23:0] (the normalized mantissa field) is read; the
        // shift runs at full width so the low bits are exact
        /* verilator lint_off UNUSEDSIGNAL */
        logic [49:0] sr;
        /* verilator lint_on UNUSEDSIGNAL */
        logic [23:0] m24;
        logic        g, rbit, sticky;
        logic        any, half, above, inc;
        logic [24:0] m24r;
        logic        carry;
        logic signed [10:0] En;
        logic signed [10:0] eb;
        logic [31:0] word;
        logic        inexact, ovf, unf, zero;
        integer b;
        begin
            k = 6'd0;
            found = 1'b0;
            for (b = 49; b >= 0; b = b - 1) begin
                if (!found && M[b]) begin
                    k = b[5:0];
                    found = 1'b1;
                end
            end
            shs = $signed({2'b00, k}) - 8'sd23;  // value = m24 * 2^(E+shs)
            if (k >= 6'd23) begin
                sh = k - 6'd23;
                sr = M >> sh;
                m24 = sr[23:0];
                g = (sh >= 6'd1) ? M[sh - 6'd1] : 1'b0;
                rbit = (sh >= 6'd2) ? M[sh - 6'd2] : 1'b0;
                sticky = 1'b0;
                for (sb = 6'd0; sb < 6'd26; sb = sb + 6'd1) begin
                    if ((sh >= 6'd3) && (sb < (sh - 6'd2))) begin
                        sticky = sticky | M[sb];
                    end
                end
            end else begin
                // cancellation: exact left-shift, nothing is lost
                sr = M << (6'd23 - k);
                m24 = sr[23:0];
                g = 1'b0;
                rbit = 1'b0;
                sticky = 1'b0;
            end
            any = g | rbit | sticky;
            half = g & ~rbit & ~sticky;
            above = g & (rbit | sticky);
            case (mode)
                2'b00:
                    inc = (tie_dec & half) | above | (half & m24[0]);
                2'b01:
                    // toward -inf: magnitude grows only for negatives
                    inc = sgn & any;
                2'b10:
                    // toward +inf: magnitude grows only for positives
                    inc = ~sgn & any;
                default:
                    inc = 1'b0;
            endcase
            m24r = {1'b0, m24} + {24'b0, inc};
            carry = m24r[24];
            if (carry) begin
                m24r = {1'b0, m24r[24:1]};
                En = E + $signed({{3{shs[7]}}, shs}) + 11'sd1;
            end else begin
                En = E + $signed({{3{shs[7]}}, shs});
            end
            inexact = any;
            ovf = 1'b0;
            unf = 1'b0;
            word = 32'b0;
            // biased destination exponent (BASE 150 IEEE / 152 DEC)
            eb = dest_ieee ? (En + 11'sd150) : (En + 11'sd152);
            if (dest_ieee) begin
                if (eb >= 11'sd255) begin
                    word = {sgn, 31'b0} | INF_WORD_P;  // signed infinity
                    ovf = 1'b1;
                end else if (eb <= 11'sd0) begin
                    word = {sgn, 31'b0};               // same-sign zero
                    unf = 1'b1;
                end else begin
                    word = {sgn, eb[7:0], m24r[22:0]};
                end
            end else begin
                if (eb >= 11'sd256) begin
                    word = DEC_RESERVED;               // reserved operand
                    ovf = 1'b1;
                end else if (eb <= 11'sd0) begin
                    word = 32'b0;                      // DEC zero is +0
                    unf = 1'b1;
                end else begin
                    word = {sgn, eb[7:0], m24r[22:0]};
                end
            end
            zero = (word[30:0] == 31'b0) && (word != DEC_RESERVED);
            pack_res = {word, inexact, ovf, unf, zero};
        end
    endfunction

    // ------------------------------------------------------------------
    // ALU combinational core. Specials first (DEC-reserved passthrough,
    // input-NAN quieting), then the per-operation paths; the arithmetic
    // ops feed the shared packer with an exact (or GRS-equivalent)
    // magnitude.
    // ------------------------------------------------------------------
    logic [31:0] alu_r, alu_s;
    logic [31:0] alu_f;
    logic [5:0]  alu_flags;

    // ALU operand ports: registers, transparent under FT0; I3 selects
    // register F for the S port (never combined with FT1 per datasheet)
    always_comb begin
        alu_r = ft0_i ? r_bus_i : r_q;
        alu_s = i3_i ? f_q : (ft0_i ? s_bus_i : s_q);
    end

    // decodes
    logic [2:0]  rk_i_, sk_i_, rk_d_, sk_d_, rk, sk;
    logic        rs_i_, ss_i_, rs_d_, ss_d_, rs, ss;
    logic [23:0] rm_i_, rm_d_, rm, sm;
    logic signed [10:0] rE_i_, rE_d_, rE, sE;
    logic        ieee_mode, tie_dec;
    logic        r_nan, s_nan, r_sig, s_sig, r_inf, s_inf;
    logic        r_res, s_res, r_zero, s_zero;

    // packer interface
    logic        p_valid;
    logic [49:0] p_M;
    logic signed [10:0] p_E;
    logic        p_sgn;
    logic [1:0]  p_mode;
    logic        p_dest_ieee;
    logic [35:0] pk;

    // per-op temporaries
    logic        eff_sub, big_is_r;
    logic signed [10:0] bigE, litE, d;
    logic [23:0] bigm, litm;
    logic        bigsz, litsz;
    logic signed [52:0] M_s;
    logic signed [52:0] B53;
    // |M_x| < 2^50 by construction (exact-path bound); only [49:0] is
    // fed to the packer
    /* verilator lint_off UNUSEDSIGNAL */
    logic [52:0] M_x;
    /* verilator lint_on UNUSEDSIGNAL */
    logic        sgn_r;
    logic [47:0] prod;
    logic [31:0] ivabs;
    logic [31:0] q32;
    logic [23:0] rem;
    logic [23:0] halfv;
    logic        igt, ieq, iinc, iinx;
    logic [33:0] qr;
    logic [31:0] iw;

    always_comb begin
        ieee_mode = ieee_i;
        tie_dec = ~ieee_i;

        // defaults (no latches; each op path overwrites its temps)
        eff_sub = 1'b0;
        big_is_r = 1'b0;
        bigE = 11'sd0;
        litE = 11'sd0;
        d = 11'sd0;
        bigm = 24'b0;
        litm = 24'b0;
        bigsz = 1'b0;
        litsz = 1'b0;
        M_s = 53'sd0;
        B53 = 53'sd0;
        M_x = 53'b0;
        sgn_r = 1'b0;
        prod = 48'b0;
        ivabs = 32'b0;
        q32 = 32'b0;
        rem = 24'b0;
        halfv = 24'b0;
        igt = 1'b0;
        ieq = 1'b0;
        iinc = 1'b0;
        iinx = 1'b0;
        qr = 34'b0;
        iw = 32'b0;

        // ---- decode both ports in both formats ----
        rk_i_ = ieee_kind(alu_r[30:0]);
        sk_i_ = ieee_kind(alu_s[30:0]);
        rs_i_ = alu_r[31];
        ss_i_ = alu_s[31];
        rm_i_ = {1'b1, alu_r[22:0]};
        rE_i_ = $signed({3'b000, alu_r[30:23]}) - 11'sd150;
        rk_d_ = dec_kind({alu_r[31], alu_r[30:23]});
        sk_d_ = dec_kind({alu_s[31], alu_s[30:23]});
        rs_d_ = alu_r[31];
        ss_d_ = alu_s[31];
        rm_d_ = {1'b1, alu_r[22:0]};
        rE_d_ = $signed({3'b000, alu_r[30:23]}) - 11'sd152;

        // ---- active-format decode (ops 0-5) ----
        rk = ieee_mode ? rk_i_ : rk_d_;
        rs = ieee_mode ? rs_i_ : rs_d_;
        rm = ieee_mode ? rm_i_ : rm_d_;
        rE = ieee_mode ? rE_i_
                       : ($signed({3'b000, alu_r[30:23]}) - 11'sd152);
        sk = ieee_mode ? sk_i_ : sk_d_;
        ss = ieee_mode ? ss_i_ : ss_d_;
        sm = {1'b1, alu_s[22:0]};
        sE = ieee_mode ? ($signed({3'b000, alu_s[30:23]}) - 11'sd150)
                       : ($signed({3'b000, alu_s[30:23]}) - 11'sd152);

        r_nan = (rk_i_ == K_NAN);
        s_nan = (sk_i_ == K_NAN);
        r_sig = r_nan & alu_r[22];
        s_sig = s_nan & alu_s[22];
        r_inf = (rk_i_ == K_INF);
        s_inf = (sk_i_ == K_INF);
        r_res = (rk_d_ == K_RES);
        s_res = (sk_d_ == K_RES);
        r_zero = (rk == K_ZERO);
        s_zero = (sk == K_ZERO);

        p_valid = 1'b0;
        p_M = 50'b0;
        p_E = 11'sd0;
        p_sgn = 1'b0;
        p_mode = rnd_i;
        p_dest_ieee = ieee_mode;
        pk = 36'b0;
        alu_f = 32'b0;
        alu_flags = 6'b0;

        // =================================================================
        // specials shared by the arithmetic ops (0-4)
        // =================================================================
        if (~ieee_mode && (r_res || s_res) && (op_i <= 3'd4)) begin
            // DEC-reserved input passthrough (R wins)
            alu_f = r_res ? alu_r : alu_s;
            alu_flags = 6'b00_0100;  // NAN
        end else if (ieee_mode && (op_i <= 3'd3) && (r_nan || s_nan)) begin
            // input NAN passthrough/quieting (R port wins): sign low,
            // fraction bit 22 low, bit 21 high
            alu_f = ((r_nan ? alu_r : alu_s) & 32'h7FBF_FFFF)
                    | 32'h0020_0000;
            alu_flags = (r_sig || s_sig) ? 6'b00_0101 : 6'b00_0100;
        end else begin
            // ---- op 0/1: R PLUS S / R MINUS S ----
            if ((op_i == 3'd0) || (op_i == 3'd1)) begin
                eff_sub = (op_i == 3'd1);
                if (ieee_mode && (r_inf || s_inf)) begin
                    if (r_inf && s_inf && ((rs ^ ss ^ eff_sub) == 1'b1)) begin
                        if (proj_i) begin
                            alu_f = QUIET_INVALID_NAN;
                            alu_flags = 6'b00_0101;
                        end else begin
                            // affine: the R operand's infinity passes
                            alu_f = {rs, 31'b0} | INF_WORD_P;
                        end
                    end else begin
                        alu_f = {(r_inf ? rs : (ss ^ eff_sub)), 31'b0}
                                | INF_WORD_P;
                    end
                end else if (r_zero && s_zero) begin
                    // exact zero with the spec's sign rules
                    if (eff_sub && rs && ~ss) begin
                        alu_f = 32'h8000_0000;  // -0 - +0
                    end else if (~rs && ss) begin
                        alu_f = 32'b0;          // +0 - -0 (and +0 + -0)
                    end else if (rs && ss && ~eff_sub) begin
                        alu_f = 32'h8000_0000;  // -0 + -0
                    end else begin
                        alu_f = (ieee_mode && (rnd_i == 2'b01))
                                ? 32'h8000_0000 : 32'b0;
                    end
                    alu_flags = 6'b10_0000;
                end else if (r_zero) begin
                    alu_f = eff_sub ? (alu_s ^ 32'h8000_0000) : alu_s;
                end else if (s_zero) begin
                    alu_f = alu_r;
                end else begin
                    // exact add/sub aligned by exponent difference.
                    // Subtraction negates the S operand wherever it
                    // sits (big or literal).
                    big_is_r = (rE >= sE);
                    bigE = big_is_r ? rE : sE;
                    litE = big_is_r ? sE : rE;
                    bigm = big_is_r ? rm : sm;
                    litm = big_is_r ? sm : rm;
                    bigsz = big_is_r ? rs : (ss ^ eff_sub);
                    litsz = big_is_r ? (ss ^ eff_sub) : rs;
                    d = bigE - litE;
                    if (d <= 11'sd26) begin
                        M_s = {29'b0, bigm} << d[4:0];
                        if (bigsz) begin
                            M_s = -M_s;
                        end
                        B53 = {29'b0, litm};
                        M_s = M_s + (litsz ? -B53 : B53);
                        if (M_s == 53'sd0) begin
                            alu_f = (ieee_mode && (rnd_i == 2'b01))
                                    ? 32'h8000_0000 : 32'b0;
                            alu_flags = 6'b10_0000;
                        end else begin
                            sgn_r = M_s[52];
                            M_x = sgn_r ? -M_s : M_s;
                            p_valid = 1'b1;
                            p_M = M_x[49:0];
                            p_E = litE;
                            p_sgn = sgn_r;
                        end
                    end else begin
                        // far exponent gap: the small operand only
                        // feeds guard/round/sticky. The <<23 embeds the
                        // GRS field; the packer's shift compensation
                        // recovers the true exponent from p_E - 23.
                        if (bigsz == litsz) begin
                            // effective addition: sticky as bit 0
                            M_s = {29'b0, bigm} << 6'd23;
                            if (bigsz) begin
                                M_s = -M_s;
                            end
                            M_s = M_s + (bigsz ? -53'sd1 : 53'sd1);
                        end else begin
                            // far subtraction with a lost small operand:
                            // mantissa-1 and GRS = 111
                            M_s = {29'b0, (bigm - 24'd1)} << 6'd23;
                            if (bigsz) begin
                                M_s = -M_s;
                            end
                            M_s = M_s + (bigsz ? -53'sd8388607
                                               : 53'sd8388607);
                        end
                        sgn_r = M_s[52];
                        M_x = sgn_r ? -M_s : M_s;
                        p_valid = 1'b1;
                        p_M = M_x[49:0];
                        p_E = bigE - 11'sd23;
                        p_sgn = sgn_r;
                    end
                end
            end

            // ---- op 2: R TIMES S ----
            if (op_i == 3'd2) begin
                if (ieee_mode && ((r_zero && s_inf) || (s_zero && r_inf))) begin
                    alu_f = QUIET_INVALID_NAN;
                    alu_flags = 6'b00_0101;
                end else if (ieee_mode && (r_inf || s_inf)) begin
                    alu_f = {(rs ^ ss), 31'b0} | INF_WORD_P;
                end else if (r_zero || s_zero) begin
                    alu_f = ieee_mode ? {(rs ^ ss), 31'b0} : 32'b0;
                    alu_flags = 6'b10_0000;
                end else begin
                    prod = rm * sm;
                    p_valid = 1'b1;
                    p_M = {2'b00, prod};
                    p_E = rE + sE;
                    p_sgn = rs ^ ss;
                end
            end

            // ---- op 3: 2 MINUS S ----
            if (op_i == 3'd3) begin
                if (ieee_mode && s_inf) begin
                    // exact infinity result, no flags (Table 4)
                    alu_f = {~ss, 31'b0} | INF_WORD_P;
                end else if (s_zero) begin
                    // S acts as zero: +2.0 exactly, in the active format
                    alu_f = ieee_mode ? 32'h4000_0000 : 32'h4100_0000;
                end else begin
                    // align +2.0 (m24 = 2^23, E=-22) against S. The
                    // subtrahend is S wherever it sits: when S has the
                    // larger exponent its sign flips.
                    bigE = (sE >= -11'sd22) ? sE : -11'sd22;
                    litE = (sE >= -11'sd22) ? -11'sd22 : sE;
                    bigm = (sE >= -11'sd22) ? sm : 24'h8000_00;
                    litm = (sE >= -11'sd22) ? 24'h8000_00 : sm;
                    bigsz = (sE >= -11'sd22) ? (ss ^ 1'b1) : 1'b0;
                    litsz = (sE >= -11'sd22) ? 1'b0 : (ss ^ 1'b1);
                    d = bigE - litE;
                    if (d <= 11'sd26) begin
                        M_s = {29'b0, bigm} << d[4:0];
                        if (bigsz) begin
                            M_s = -M_s;
                        end
                        B53 = {29'b0, litm};
                        M_s = M_s + (litsz ? -B53 : B53);
                        if (M_s == 53'sd0) begin
                            // S = +2: -0 in round -inf, +0 otherwise
                            alu_f = (ieee_mode && (rnd_i == 2'b01))
                                    ? 32'h8000_0000 : 32'b0;
                            alu_flags = 6'b10_0000;
                        end else begin
                            sgn_r = M_s[52];
                            M_x = sgn_r ? -M_s : M_s;
                            p_valid = 1'b1;
                            p_M = M_x[49:0];
                            p_E = litE;
                            p_sgn = sgn_r;
                        end
                    end else begin
                        // far gap: the small operand only feeds GRS
                        if (bigsz == litsz) begin
                            // effective addition: sticky as bit 0
                            M_s = {29'b0, bigm} << 6'd23;
                            if (bigsz) begin
                                M_s = -M_s;
                            end
                            M_s = M_s + (bigsz ? -53'sd1 : 53'sd1);
                        end else begin
                            // far subtraction: mantissa-1, GRS = 111
                            M_s = {29'b0, (bigm - 24'd1)} << 6'd23;
                            if (bigsz) begin
                                M_s = -M_s;
                            end
                            M_s = M_s + (bigsz ? -53'sd8388607
                                               : 53'sd8388607);
                        end
                        sgn_r = M_s[52];
                        M_x = sgn_r ? -M_s : M_s;
                        p_valid = 1'b1;
                        p_M = M_x[49:0];
                        p_E = bigE - 11'sd23;
                        p_sgn = sgn_r;
                    end
                end
            end

            // ---- op 4: INT-TO-FP ----
            if (op_i == 3'd4) begin
                ivabs = alu_r[31] ? (~alu_r + 32'd1) : alu_r;
                if (ivabs == 32'b0) begin
                    alu_f = 32'b0;
                    alu_flags = 6'b10_0000;
                end else begin
                    // raw magnitude: the packer normalizes and rounds
                    p_valid = 1'b1;
                    p_M = {18'b0, ivabs};
                    p_E = 11'sd0;
                    p_sgn = alu_r[31];
                end
            end

            // ---- op 5: FP-TO-INT ----
            if (op_i == 3'd5) begin
                if (ieee_mode && (r_nan || r_inf)) begin
                    alu_f = QUIET_INVALID_NAN;
                    alu_flags = 6'b00_0101;
                end else if (~ieee_mode && r_res) begin
                    alu_f = DEC_RESERVED;
                    alu_flags = 6'b00_0101;
                end else if (r_zero) begin
                    alu_f = 32'b0;
                    alu_flags = 6'b10_0000;
                end else if (rE >= 11'sd8) begin
                    // |value| >= 2^31: integer overflow
                    alu_f = ieee_mode ? QUIET_INVALID_NAN : DEC_RESERVED;
                    alu_flags = 6'b00_0101;
                end else begin
                    iinc = 1'b0;
                    iinx = 1'b0;
                    igt = 1'b0;
                    ieq = 1'b0;
                    rem = 24'b0;
                    halfv = 24'b0;
                    if (rE >= 11'sd0) begin
                        // exact integer (rE <= 7): fits in 31 bits
                        q32 = {8'b0, rm} << rE[4:0];
                    end else begin
                        d = -rE;
                        if (d <= 11'sd26) begin
                            q32 = {8'b0, rm >> d[4:0]};
                            rem = rm & ~(24'hFF_FFFF << d[4:0]);
                            if (d <= 11'sd24) begin
                                halfv[d[4:0] - 5'd1] = 1'b1;
                            end
                            igt = (rem > halfv);
                            ieq = (rem == halfv);
                        end else begin
                            // |value| < 2^-2: integer part is zero
                            q32 = 32'b0;
                            rem = rm;
                        end
                        iinx = (rem != 24'b0);
                        case (rnd_i)
                            2'b00:
                                iinc = igt | (ieq & (tie_dec | q32[0]));
                            2'b01:
                                // toward -inf: exact results never round
                                iinc = alu_r[31] & iinx;
                            2'b10:
                                // toward +inf: exact results never round
                                iinc = ~alu_r[31] & iinx;
                            default:
                                iinc = 1'b0;
                        endcase
                    end
                    qr = {2'b00, q32} + {33'b0, iinc};
                    iw = alu_r[31] ? (32'b0 - qr[31:0]) : qr[31:0];
                    alu_f = iw;
                    alu_flags[5] = (qr == 34'b0);        // ZERO
                    alu_flags[1] = iinx;                 // INEXACT
                end
            end

            // ---- op 6: IEEE-TO-DEC (always consumes the IEEE decode) ----
            if (op_i == 3'd6) begin
                if (rk_i_ == K_NAN) begin
                    alu_f = DEC_RESERVED;
                    alu_flags = 6'b00_0101;  // INVALID + NAN
                end else if (rk_i_ == K_ZERO) begin
                    alu_f = 32'b0;
                    alu_flags = 6'b10_0000;
                end else begin
                    // exact; the packer applies the DEC bounds
                    p_valid = 1'b1;
                    p_M = {26'b0, rm_i_};
                    p_E = rE_i_;
                    p_sgn = rs_i_;
                    p_mode = 2'b00;      // round mode has no effect
                    p_dest_ieee = 1'b0;
                end
            end

            // ---- op 7: DEC-TO-IEEE (always consumes the DEC decode) ----
            if (op_i == 3'd7) begin
                if (rk_d_ == K_RES) begin
                    alu_f = QUIET_INVALID_NAN;
                    alu_flags = 6'b00_0101;
                end else if (rk_d_ == K_ZERO) begin
                    alu_f = 32'b0;
                    alu_flags = 6'b10_0000;
                end else if (rE_d_ <= -11'sd150) begin
                    // |R| < 2^-126: same-sign zero flush
                    alu_f = {rs_d_, 31'b0};
                    alu_flags = 6'b11_0010;  // UNFL + INEXACT + ZERO
                end else begin
                    p_valid = 1'b1;
                    p_M = {26'b0, rm_d_};
                    p_E = rE_d_;
                    p_sgn = rs_d_;
                    p_mode = 2'b00;
                    p_dest_ieee = 1'b1;
                end
            end

            // ---- shared packer invocation ----
            if (p_valid) begin
                pk = pack_res(p_sgn, p_M, p_E, p_mode, tie_dec,
                              p_dest_ieee);
                alu_f = pk[35:4];
                alu_flags[0] = 1'b0;                   // INVALID stays low
                alu_flags[1] = pk[3] | pk[2] | pk[1];  // INEXACT on ovf/unf
                alu_flags[2] = ~p_dest_ieee & pk[2];   // NAN (DEC ovfl)
                alu_flags[3] = pk[2];                  // OVERFLOW
                alu_flags[4] = pk[1];                  // UNDERFLOW
                alu_flags[5] = pk[0];                  // ZERO
            end
        end
    end

    // ------------------------------------------------------------------
    // Live outputs
    // ------------------------------------------------------------------
    logic [31:0] fout_live;
    logic [5:0]  flags_live;
    logic        mode16;

    always_comb begin
        mode16 = s1632_i & ~onebus_i;
        fout_live = ft1_i ? alu_f : f_q;
        flags_live = ft1_i ? alu_flags : flags_q;
        if (oe_i) begin
            f_o = 32'b0;
            f_oe_o = 1'b0;
        end else begin
            f_oe_o = 1'b1;
            f_o = mode16 ? {16'b0, (clk ? fout_live[15:0]
                                         : fout_live[31:16])}
                         : fout_live;
        end
        flag_o = flags_live;
    end

    // ------------------------------------------------------------------
    // Sequential behavior
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        // F captures the pre-edge ALU output while R/S load the buses
        if (ft0_i) begin
            r_q <= r_bus_i;
            s_q <= s_bus_i;
        end else begin
            if (!enr_ni) begin
                if (i4_i) begin
                    r_q <= alu_f;
                end else if (mode16) begin
                    r_q <= {r_bus_i[31:16], r_lsb_q};
                end else begin
                    r_q <= r_bus_i;
                end
            end
            if (!ens_ni) begin
                if (onebus_i && !s1632_i) begin
                    s_q <= s_hold_q;
                end else if (mode16) begin
                    s_q <= {s_bus_i[31:16], s_lsb_q};
                end else begin
                    s_q <= s_bus_i;
                end
            end
        end
        if (!enf_ni) begin
            f_q <= alu_f;
        end
        flags_q <= alu_flags;
    end

    always_ff @(negedge clk) begin
        if (onebus_i && !s1632_i) begin
            s_hold_q <= s_bus_i;
        end else if (mode16) begin
            r_lsb_q <= r_bus_i[15:0];
            s_lsb_q <= s_bus_i[15:0];
        end
    end

`ifdef FORMAL
`include "amd_am29325_props.sv"
`endif

endmodule

`default_nettype wire
