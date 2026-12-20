// AMD Am29050 Integrated IEEE-754 Single/Double-Precision Floating-Point Unit
//
// Primary contract: Am29050 Data Sheet (Pub # 15039 Rev. B, Dec 1994) and
// Evaluating and Programming the 29K RISC Family (1995), Chapter 3.
//
// IEEE-754-1985 single (32-bit) and double (64-bit) arithmetic, comparisons,
// conversions, classification, square root, and 4x64-bit multiply-accumulate
// accumulators (FMAC/DMAC/FMSM/DMSM/MFACC/MTACC).
//
// ASSUMPTION-050-FPU-01: Subnormal inputs are flushed to signed zero and
//   subnormal outputs underflow to signed zero (raising Underflow + Inexact),
//   matching fast-mode IEEE-754 embedded hardware; documented in spec/spec.md.
// ASSUMPTION-050-FPU-02: FDIV/DDIV/SQRT execute iteratively (1 bit/cycle)
//   asserting busy_o while in flight, keeping Yosys/SBY gate count compact.

module amd_am29050_fpu (
  input  logic        clk,
  input  logic        rst_n,

  input  logic        start_i,
  input  logic [7:0]  op_i,
  input  logic [7:0]  rc_f_i,   // carries accumulator index [1:0] or convert/sqrt subfields
  input  logic [63:0] a_i,      // SP in [31:0], DP in [63:0]
  input  logic [63:0] b_i,      // SP in [31:0], DP in [63:0]
  input  logic [1:0]  rnd_i,    // 00:RN, 01:RZ, 10:RP(+inf), 11:RM(-inf)

  output logic        busy_o,
  output logic        done_o,
  output logic        is_dp_res_o,
  output logic [63:0] res_o,
  output logic [4:0]  flags_o   // {V, Z, O, U, I}
);

  // 4 x 64-bit floating-point accumulators (stored in IEEE-754 DP format)
  logic [63:0] acc_q [0:3];

  // Iterative state for FDIV / DDIV / SQRT
  logic        iter_active_q;
  logic [7:0]  iter_op_q;
  logic [1:0]  iter_rnd_q;
  logic        iter_dp_q;
  logic        iter_sign_q;
  logic signed [13:0] iter_exp_q;
  logic [5:0]  iter_cnt_q;
  logic [56:0] iter_rem_q;
  logic [56:0] iter_div_q;
  logic [55:0] iter_quot_q;
  logic [113:0] sqrt_rad_q;
  logic [56:0]  sqrt_root_q;
  logic [57:0]  sqrt_rem_q;

  // Helper: unpack SP (32b) to canonical DP-like fields
  // Returns {is_nan, is_inf, is_zero, sign, exp_unbiased[12:0], mant53[52:0]}
  localparam int UNPK_W = 3 + 1 + 13 + 53;

  function automatic logic [UNPK_W-1:0] unpack_sp(input logic [31:0] x);
    logic s;
    logic [7:0] e;
    logic [22:0] f;
    logic is_nan, is_inf, is_zero;
    logic signed [12:0] eu;
    logic [52:0] m;
    begin
      s = x[31];
      e = x[30:23];
      f = x[22:0];
      is_nan  = (e == 8'hFF) && (f != 23'd0);
      is_inf  = (e == 8'hFF) && (f == 23'd0);
      is_zero = (e == 8'h00); // ASSUMPTION-050-FPU-01: subnormals flushed to zero
      eu      = is_zero ? 13'sd0 : ($signed({5'd0, e}) - 13'sd127);
      m       = is_zero ? 53'd0 : {1'b1, f, 29'd0};
      unpack_sp = {is_nan, is_inf, is_zero, s, eu, m};
    end
  endfunction

  function automatic logic [UNPK_W-1:0] unpack_dp(input logic [63:0] x);
    logic s;
    logic [10:0] e;
    logic [51:0] f;
    logic is_nan, is_inf, is_zero;
    logic signed [12:0] eu;
    logic [52:0] m;
    begin
      s = x[63];
      e = x[62:52];
      f = x[51:0];
      is_nan  = (e == 11'h7FF) && (f != 52'd0);
      is_inf  = (e == 11'h7FF) && (f == 52'd0);
      is_zero = (e == 11'h000);
      eu      = is_zero ? 13'sd0 : ($signed({2'd0, e}) - 13'sd1023);
      m       = is_zero ? 53'd0 : {1'b1, f};
      unpack_dp = {is_nan, is_inf, is_zero, s, eu, m};
    end
  endfunction

  // Pack rounded mantissa + exponent to DP or SP, returning {flags[4:0], val[63:0]}
  // mant56 has implicit 1 at bit 55, fraction at [54:3], guard=bit2, round=bit1, sticky=bit0
  function automatic logic [68:0] pack_fp(
    input logic               is_dp,
    input logic               sign,
    input logic signed [13:0] exp_in,
    input logic [55:0]        mant56,
    input logic [1:0]         rnd
  );
    logic [4:0] flg;
    logic [63:0] val;
    logic g, r, st, lsb, inc;
    logic [53:0] m_dp;
    logic [24:0] m_sp;
    logic signed [13:0] e_adj;
    begin
      flg = 5'd0;
      val = 64'd0;
      e_adj = exp_in;
      if (mant56 == 56'd0) begin
        val = is_dp ? {sign, 63'd0} : {32'd0, sign, 31'd0};
      end else if (is_dp) begin
        g   = mant56[2];
        r   = mant56[1];
        st  = mant56[0];
        lsb = mant56[3];
        flg[0] = g | r | st; // Inexact
        case (rnd)
          2'b00: inc = g && (r || st || lsb);
          2'b01: inc = 1'b0;
          2'b10: inc = !sign && (g || r || st);
          2'b11: inc = sign && (g || r || st);
        endcase
        m_dp = {1'b0, mant56[55:3]} + {53'd0, inc};
        if (m_dp[53]) begin
          m_dp = m_dp >> 1;
          e_adj = e_adj + 14'sd1;
        end
        if (e_adj > 14'sd1023) begin
          flg[2] = 1'b1; // Overflow
          flg[0] = 1'b1; // Inexact
          if ((rnd == 2'b01) || (rnd == 2'b10 && sign) || (rnd == 2'b11 && !sign))
            val = {sign, 11'h7FE, 52'hFFFFFFFFFFFFF};
          else
            val = {sign, 11'h7FF, 52'd0};
        end else if (e_adj < -14'sd1022) begin
          flg[1] = 1'b1; // Underflow
          flg[0] = 1'b1;
          val = {sign, 63'd0};
        end else begin
          val = {sign, e_adj[10:0] + 11'd1023, m_dp[51:0]};
        end
      end else begin
        // SP: implicit 1 at bit 55, 23 frac bits at [54:32], G=bit31, R=bit30, S=|mant56[29:0]
        g   = mant56[31];
        r   = mant56[30];
        st  = |mant56[29:0];
        lsb = mant56[32];
        flg[0] = g | r | st;
        case (rnd)
          2'b00: inc = g && (r || st || lsb);
          2'b01: inc = 1'b0;
          2'b10: inc = !sign && (g || r || st);
          2'b11: inc = sign && (g || r || st);
        endcase
        m_sp = {1'b0, mant56[55:32]} + {24'd0, inc};
        if (m_sp[24]) begin
          m_sp = m_sp >> 1;
          e_adj = e_adj + 14'sd1;
        end
        if (e_adj > 14'sd127) begin
          flg[2] = 1'b1;
          flg[0] = 1'b1;
          if ((rnd == 2'b01) || (rnd == 2'b10 && sign) || (rnd == 2'b11 && !sign))
            val = {32'd0, sign, 8'hFE, 23'h7FFFFF};
          else
            val = {32'd0, sign, 8'hFF, 23'd0};
        end else if (e_adj < -14'sd126) begin
          flg[1] = 1'b1;
          flg[0] = 1'b1;
          val = {32'd0, sign, 31'd0};
        end else begin
          val = {32'd0, sign, e_adj[7:0] + 8'd127, m_sp[22:0]};
        end
      end
      pack_fp = {flg, val};
    end
  endfunction

  // Leading-zero counter for 57-bit value
  function automatic logic [5:0] clz57(input logic [56:0] v);
    integer k;
    logic [5:0] c;
    logic found;
    begin
      c = 6'd57;
      found = 1'b0;
      for (k = 56; k >= 0; k = k - 1) begin
        if (!found && v[k]) begin
          c = 6'd56 - k[5:0];
          found = 1'b1;
        end
      end
      clz57 = c;
    end
  endfunction

  // Core IEEE-754 Add/Sub in canonical unpacked form -> {flags[4:0], val[63:0]}
  function automatic logic [68:0] fp_addsub(
    input logic              is_dp,
    input logic [UNPK_W-1:0] ua,
    input logic [UNPK_W-1:0] ub,
    input logic              do_sub,
    input logic [1:0]        rnd
  );
    logic anan, ainf, az, as, bnan, binf, bz, bs, eff_bs;
    /* verilator lint_off UNUSEDSIGNAL */
    logic signed [12:0] ae, be;
    logic [52:0] am, bm;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [63:0] qnan;
    logic [4:0] flg;
    logic swap;
    logic big_s, sml_s;
    logic signed [12:0] big_e, sml_e;
    logic [55:0] big_m, sml_m, sml_sh;
    logic signed [13:0] diff;
    logic sticky_sh;
    logic [56:0] sum_m;
    logic [55:0] norm_m;
    logic signed [13:0] res_e;
    logic res_s;
    logic [5:0] lz;
    logic [68:0] pk;
    begin
      {anan, ainf, az, as, ae, am} = ua;
      {bnan, binf, bz, bs, be, bm} = ub;
      eff_bs = bs ^ do_sub;
      qnan = is_dp ? 64'h7FF8_0000_0000_0000 : 64'h0000_0000_7FC0_0000;
      flg  = 5'd0;
      if (anan || bnan) begin
        flg[4] = 1'b1;
        fp_addsub = {flg, qnan};
      end else if (ainf && binf) begin
        if (as != eff_bs) begin
          flg[4] = 1'b1;
          fp_addsub = {flg, qnan};
        end else begin
          fp_addsub = {5'd0, is_dp ? {as, 11'h7FF, 52'd0} : {32'd0, as, 8'hFF, 23'd0}};
        end
      end else if (ainf) begin
        fp_addsub = {5'd0, is_dp ? {as, 11'h7FF, 52'd0} : {32'd0, as, 8'hFF, 23'd0}};
      end else if (binf) begin
        fp_addsub = {5'd0, is_dp ? {eff_bs, 11'h7FF, 52'd0} : {32'd0, eff_bs, 8'hFF, 23'd0}};
      end else if (az && bz) begin
        res_s = (as == eff_bs) ? as : (rnd == 2'b11);
        fp_addsub = {5'd0, is_dp ? {res_s, 63'd0} : {32'd0, res_s, 31'd0}};
      end else if (az) begin
        pk = pack_fp(is_dp, eff_bs, {be[12], be}, {bm, 3'b000}, rnd);
        fp_addsub = pk;
      end else if (bz) begin
        pk = pack_fp(is_dp, as, {ae[12], ae}, {am, 3'b000}, rnd);
        fp_addsub = pk;
      end else begin
        swap = (be > ae) || ((be == ae) && (bm > am));
        big_s = swap ? eff_bs : as;
        sml_s = swap ? as     : eff_bs;
        big_e = swap ? be     : ae;
        sml_e = swap ? ae     : be;
        big_m = swap ? {bm, 3'b000} : {am, 3'b000};
        sml_m = swap ? {am, 3'b000} : {bm, 3'b000};
        diff  = {big_e[12], big_e} - {sml_e[12], sml_e};
        if (diff >= 14'd56) begin
          sml_sh = 56'd0;
          sticky_sh = |sml_m;
        end else begin
          sml_sh = sml_m >> diff[5:0];
          sticky_sh = |(sml_m & ((56'd1 << diff[5:0]) - 56'd1));
        end
        sml_sh[0] = sml_sh[0] | sticky_sh;
        if (big_s == sml_s) begin
          sum_m = {1'b0, big_m} + {1'b0, sml_sh};
          if (sum_m[56]) begin
            norm_m = {sum_m[56:2], sum_m[1] | sum_m[0]};
            res_e  = {big_e[12], big_e} + 14'sd1;
          end else begin
            norm_m = sum_m[55:0];
            res_e  = {big_e[12], big_e};
          end
          fp_addsub = pack_fp(is_dp, big_s, res_e, norm_m, rnd);
        end else begin
          sum_m = {1'b0, big_m} - {1'b0, sml_sh};
          if (sum_m == 57'd0) begin
            res_s = (rnd == 2'b11);
            fp_addsub = {5'd0, is_dp ? {res_s, 63'd0} : {32'd0, res_s, 31'd0}};
          end else begin
            lz = clz57(sum_m); // sum_m[56] is 0, so lz >= 1
            norm_m = sum_m[55:0] << (lz - 6'd1);
            res_e  = {big_e[12], big_e} - {8'd0, lz - 6'd1};
            fp_addsub = pack_fp(is_dp, big_s, res_e, norm_m, rnd);
          end
        end
      end
    end
  endfunction

  // Core IEEE-754 Multiply -> {flags[4:0], val[63:0]}
  function automatic logic [68:0] fp_mul(
    input logic              is_dp,
    input logic [UNPK_W-1:0] ua,
    input logic [UNPK_W-1:0] ub,
    input logic [1:0]        rnd
  );
    logic anan, ainf, az, as, bnan, binf, bz, bs, rs;
    /* verilator lint_off UNUSEDSIGNAL */
    logic signed [12:0] ae, be;
    logic [52:0] am, bm;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [63:0] qnan;
    logic [105:0] prod;
    logic [55:0] norm_m;
    logic signed [13:0] res_e;
    begin
      {anan, ainf, az, as, ae, am} = ua;
      {bnan, binf, bz, bs, be, bm} = ub;
      rs   = as ^ bs;
      qnan = is_dp ? 64'h7FF8_0000_0000_0000 : 64'h0000_0000_7FC0_0000;
      if (anan || bnan || (ainf && bz) || (binf && az)) begin
        fp_mul = {5'b10000, qnan};
      end else if (ainf || binf) begin
        fp_mul = {5'd0, is_dp ? {rs, 11'h7FF, 52'd0} : {32'd0, rs, 8'hFF, 23'd0}};
      end else if (az || bz) begin
        fp_mul = {5'd0, is_dp ? {rs, 63'd0} : {32'd0, rs, 31'd0}};
      end else begin
        prod = am * bm; // 53x53 -> 106 bits, MSB at 105 or 104
        if (prod[105]) begin
          norm_m = {prod[105:51], |prod[50:0]};
          res_e  = {ae[12], ae} + {be[12], be} + 14'sd1;
        end else begin
          norm_m = {prod[104:50], |prod[49:0]};
          res_e  = {ae[12], ae} + {be[12], be};
        end
        fp_mul = pack_fp(is_dp, rs, res_e, norm_m, rnd);
      end
    end
  endfunction

  // Core IEEE-754 Compare (returns 32'h8000_0000 if true else 32'd0, plus Invalid flag on NaN)
  function automatic logic [36:0] fp_cmp(
    input logic [UNPK_W-1:0] ua,
    input logic [UNPK_W-1:0] ub,
    input logic [1:0]        cmp_kind // 0:EQ, 1:GT, 2:GE
  );
    logic anan, ainf, az, as, bnan, binf, bz, bs;
    /* verilator lint_off UNUSEDSIGNAL */
    logic signed [12:0] ae, be;
    logic [52:0] am, bm;
    /* verilator lint_on UNUSEDSIGNAL */
    logic eq, gt;
    logic res;
    logic [4:0] flg;
    begin
      {anan, ainf, az, as, ae, am} = ua;
      {bnan, binf, bz, bs, be, bm} = ub;
      flg = 5'd0;
      if (anan || bnan) begin
        flg[4] = (cmp_kind != 2'd0); // Ordered GT/GE signal invalid on NaN
        res = 1'b0;
      end else begin
        if (az && bz) begin
          eq = 1'b1;
          gt = 1'b0;
        end else if (ainf && binf) begin
          eq = (as == bs);
          gt = (!as && bs);
        end else if (ainf) begin
          eq = 1'b0;
          gt = !as;
        end else if (binf) begin
          eq = 1'b0;
          gt = bs;
        end else if (az) begin
          eq = 1'b0;
          gt = bs;
        end else if (bz) begin
          eq = 1'b0;
          gt = !as;
        end else if (as != bs) begin
          eq = 1'b0;
          gt = !as;
        end else begin
          eq = (ae == be) && (am == bm);
          if (!as)
            gt = (ae > be) || ((ae == be) && (am > bm));
          else
            gt = (ae < be) || ((ae == be) && (am < bm));
        end
        case (cmp_kind)
          2'd0:    res = eq;
          2'd1:    res = gt;
          2'd2:    res = gt || eq;
          default: res = 1'b0;
        endcase
      end
      fp_cmp = {flg, res ? 32'h8000_0000 : 32'd0};
    end
  endfunction

  // Combinational fast-path decode
  logic is_iter_op;
  assign is_iter_op = (op_i == 8'hF6) || (op_i == 8'hF7) || (op_i == 8'hE5);

  logic [UNPK_W-1:0] ua_sp, ub_sp, ua_dp, ub_dp;
  assign ua_sp = unpack_sp(a_i[31:0]);
  assign ub_sp = unpack_sp(b_i[31:0]);
  assign ua_dp = unpack_dp(a_i);
  assign ub_dp = unpack_dp(b_i);

  // Shared single-instance FP datapaths (1x fp_mul, 1x fp_addsub, 1x fp_cmp)
  logic              sh_mul_dp, sh_add_dp, sh_add_sub;
  logic [UNPK_W-1:0] sh_mul_a, sh_mul_b, sh_add_a, sh_add_b, sh_cmp_a, sh_cmp_b;
  logic [1:0]        sh_cmp_kind;
  logic [68:0]       sh_mul_r, sh_add_r;
  logic [36:0]       sh_cmp_r;

  always_comb begin
    logic [1:0] aidx_m;
    aidx_m = rc_f_i[1:0];
    // Default inputs
    sh_mul_dp   = 1'b1;
    sh_mul_a    = ua_sp;
    sh_mul_b    = ub_sp;
    sh_add_dp   = 1'b1;
    sh_add_sub  = 1'b0;
    sh_add_a    = ua_sp;
    sh_add_b    = ub_sp;
    sh_cmp_a    = ua_sp;
    sh_cmp_b    = ub_sp;
    sh_cmp_kind = 2'd0;

    case (op_i)
      8'hF4: begin sh_mul_dp = 1'b0; sh_mul_a = ua_sp; sh_mul_b = ub_sp; end
      8'hF5, 8'hE3, 8'hE9: begin sh_mul_dp = 1'b1; sh_mul_a = ua_dp; sh_mul_b = ub_dp; end
      8'hF9, 8'hE2, 8'hE8: begin sh_mul_dp = 1'b1; sh_mul_a = ua_sp; sh_mul_b = ub_sp; end
      default: ;
    endcase
    sh_mul_r = fp_mul(sh_mul_dp, sh_mul_a, sh_mul_b, rnd_i);

    case (op_i)
      8'hF0: begin sh_add_dp = 1'b0; sh_add_sub = 1'b0; sh_add_a = ua_sp; sh_add_b = ub_sp; end
      8'hF1: begin sh_add_dp = 1'b1; sh_add_sub = 1'b0; sh_add_a = ua_dp; sh_add_b = ub_dp; end
      8'hF2: begin sh_add_dp = 1'b0; sh_add_sub = 1'b1; sh_add_a = ua_sp; sh_add_b = ub_sp; end
      8'hF3: begin sh_add_dp = 1'b1; sh_add_sub = 1'b1; sh_add_a = ua_dp; sh_add_b = ub_dp; end
      8'hE2, 8'hE3: begin
        sh_add_dp = 1'b1; sh_add_sub = 1'b0;
        sh_add_a  = unpack_dp(acc_q[aidx_m]);
        sh_add_b  = unpack_dp(sh_mul_r[63:0]);
      end
      8'hE8: begin
        sh_add_dp = 1'b0; sh_add_sub = 1'b0;
        sh_add_a  = unpack_dp(acc_q[0]);
        sh_add_b  = unpack_dp(sh_mul_r[63:0]);
      end
      8'hE9: begin
        sh_add_dp = 1'b1; sh_add_sub = 1'b0;
        sh_add_a  = unpack_dp(acc_q[0]);
        sh_add_b  = unpack_dp(sh_mul_r[63:0]);
      end
      default: ;
    endcase
    sh_add_r = fp_addsub(sh_add_dp, sh_add_a, sh_add_b, sh_add_sub, rnd_i);

    case (op_i)
      8'hEA: begin sh_cmp_a = ua_sp; sh_cmp_b = ub_sp; sh_cmp_kind = 2'd0; end
      8'hEB: begin sh_cmp_a = ua_dp; sh_cmp_b = ub_dp; sh_cmp_kind = 2'd0; end
      8'hEC: begin sh_cmp_a = ua_sp; sh_cmp_b = ub_sp; sh_cmp_kind = 2'd1; end
      8'hED: begin sh_cmp_a = ua_dp; sh_cmp_b = ub_dp; sh_cmp_kind = 2'd1; end
      8'hEE: begin sh_cmp_a = ua_sp; sh_cmp_b = ub_sp; sh_cmp_kind = 2'd2; end
      8'hEF: begin sh_cmp_a = ua_dp; sh_cmp_b = ub_dp; sh_cmp_kind = 2'd2; end
      default: ;
    endcase
    sh_cmp_r = fp_cmp(sh_cmp_a, sh_cmp_b, sh_cmp_kind);
  end

  // Combinational result for non-iterative ops (and immediate special-case div/sqrt)
  logic        comb_done;
  logic        comb_need_iter;
  logic        comb_is_dp;
  logic [63:0] comb_res;
  logic [4:0]  comb_flags;
  logic        comb_acc_we;
  logic [1:0]  comb_acc_idx;
  logic [63:0] comb_acc_wdata;

  always_comb begin
    logic [68:0] r69;
    logic [1:0]  aidx;
    logic        anan, ainf, az, as, bnan, binf, bz, bs;
    /* verilator lint_off UNUSEDSIGNAL */
    logic signed [12:0] ae, be;
    logic [52:0] am, bm;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [31:0] u32;
    logic [5:0]  lz32;
    logic        is_signed;
    logic [31:0] mag32;
    logic        neg_i;
    /* verilator lint_off UNUSEDSIGNAL */
    logic signed [13:0] sh_e;
    logic [63:0] iv;
    /* verilator lint_on UNUSEDSIGNAL */

    comb_done      = 1'b0;
    comb_need_iter = 1'b0;
    comb_is_dp     = 1'b0;
    comb_res       = 64'd0;
    comb_flags     = 5'd0;
    comb_acc_we    = 1'b0;
    comb_acc_idx   = rc_f_i[1:0];
    comb_acc_wdata = 64'd0;
    r69 = 69'd0;
    aidx = rc_f_i[1:0];
    {anan, ainf, az, as, ae, am} = ua_dp;
    {bnan, binf, bz, bs, be, bm} = ub_dp;
    u32 = 32'd0; lz32 = 6'd0; is_signed = 1'b0; mag32 = 32'd0; neg_i = 1'b0; sh_e = 14'sd0; iv = 64'd0;

    if (start_i) begin
      case (op_i)
        8'hF0, 8'hF2: begin
          comb_done = 1'b1; comb_is_dp = 1'b0; comb_flags = sh_add_r[68:64]; comb_res = sh_add_r[63:0];
        end
        8'hF1, 8'hF3: begin
          comb_done = 1'b1; comb_is_dp = 1'b1; comb_flags = sh_add_r[68:64]; comb_res = sh_add_r[63:0];
        end
        8'hF4: begin
          comb_done = 1'b1; comb_is_dp = 1'b0; comb_flags = sh_mul_r[68:64]; comb_res = sh_mul_r[63:0];
        end
        8'hF5, 8'hF9: begin
          comb_done = 1'b1; comb_is_dp = 1'b1; comb_flags = sh_mul_r[68:64]; comb_res = sh_mul_r[63:0];
        end
        8'hEA, 8'hEB, 8'hEC, 8'hED, 8'hEE, 8'hEF: begin
          comb_done = 1'b1; comb_is_dp = 1'b0; comb_flags = sh_cmp_r[36:32]; comb_res = {32'd0, sh_cmp_r[31:0]};
        end
        8'hE0: begin
          comb_done = 1'b1;
          if (b_i[2]) begin
            comb_is_dp = 1'b1;
            comb_res   = acc_q[b_i[1:0]];
          end else begin
            r69 = pack_fp(1'b0, acc_q[b_i[1:0]][63],
                          $signed({3'd0, acc_q[b_i[1:0]][62:52]}) - 14'sd1023,
                          (acc_q[b_i[1:0]][62:52] == 11'd0) ? 56'd0 : {1'b1, acc_q[b_i[1:0]][51:0], 3'b000},
                          rnd_i);
            comb_is_dp = 1'b0;
            comb_res   = (acc_q[b_i[1:0]][62:52] == 11'h7FF)
                         ? {32'd0, acc_q[b_i[1:0]][63], 8'hFF, (acc_q[b_i[1:0]][51:0] != 52'd0) ? 23'h400000 : 23'd0}
                         : r69[63:0];
            comb_flags = r69[68:64];
          end
        end
        8'hE4: begin
          comb_done    = 1'b1;
          comb_acc_we  = 1'b1;
          comb_acc_idx = b_i[1:0];
          if (b_i[2]) begin
            comb_acc_wdata = a_i;
          end else begin
            {anan, ainf, az, as, ae, am} = ua_sp;
            if (anan)      comb_acc_wdata = 64'h7FF8_0000_0000_0000;
            else if (ainf) comb_acc_wdata = {as, 11'h7FF, 52'd0};
            else if (az)   comb_acc_wdata = {as, 63'd0};
            else           comb_acc_wdata = {as, ae[10:0] + 11'd1023, am[51:0]};
          end
        end
        8'hE2, 8'hE3: begin
          comb_done      = 1'b1;
          comb_acc_we    = 1'b1;
          comb_acc_idx   = aidx;
          comb_acc_wdata = sh_add_r[63:0];
          comb_flags     = sh_mul_r[68:64] | sh_add_r[68:64];
        end
        8'hE8: begin
          comb_done  = 1'b1;
          comb_is_dp = 1'b0;
          comb_res   = sh_add_r[63:0];
          comb_flags = sh_mul_r[68:64] | sh_add_r[68:64];
        end
        8'hE9: begin
          comb_done  = 1'b1;
          comb_is_dp = 1'b1;
          comb_res   = sh_add_r[63:0];
          comb_flags = sh_mul_r[68:64] | sh_add_r[68:64];
        end
        8'hE6: begin
          comb_done  = 1'b1;
          comb_is_dp = 1'b0;
          if (b_i[0]) begin
            {anan, ainf, az, as, ae, am} = ua_dp;
            if (anan)      comb_res = a_i[51] ? 64'h40 : 64'h80;
            else if (ainf) comb_res = as ? 64'h20 : 64'h10;
            else if (az)   comb_res = as ? 64'h08 : 64'h04;
            else           comb_res = as ? 64'h02 : 64'h01;
          end else begin
            {anan, ainf, az, as, ae, am} = ua_sp;
            if (anan)      comb_res = a_i[22] ? 64'h40 : 64'h80;
            else if (ainf) comb_res = as ? 64'h20 : 64'h10;
            else if (az)   comb_res = as ? 64'h08 : 64'h04;
            else           comb_res = as ? 64'h02 : 64'h01;
          end
        end
        8'hE1: begin
          comb_done = 1'b1;
          is_signed = !b_i[7];
          case ({b_i[3:2], b_i[1:0]})
            4'b01_00: begin
              u32 = a_i[31:0]; neg_i = is_signed && u32[31];
              mag32 = neg_i ? (~u32 + 32'd1) : u32;
              if (mag32 == 32'd0) begin comb_is_dp = 1'b0; comb_res = 64'd0; end
              else begin
                lz32 = clz57({mag32, 25'd0});
                r69 = pack_fp(1'b0, neg_i, 14'sd31 - {8'd0, lz32}, {mag32, 24'd0} << lz32, rnd_i);
                comb_is_dp = 1'b0; comb_res = r69[63:0]; comb_flags = r69[68:64];
              end
            end
            4'b10_00: begin
              u32 = a_i[31:0]; neg_i = is_signed && u32[31];
              mag32 = neg_i ? (~u32 + 32'd1) : u32;
              if (mag32 == 32'd0) begin comb_is_dp = 1'b1; comb_res = 64'd0; end
              else begin
                lz32 = clz57({mag32, 25'd0});
                r69 = pack_fp(1'b1, neg_i, 14'sd31 - {8'd0, lz32}, {mag32, 24'd0} << lz32, rnd_i);
                comb_is_dp = 1'b1; comb_res = r69[63:0]; comb_flags = r69[68:64];
              end
            end
            4'b10_01: begin
              {anan, ainf, az, as, ae, am} = ua_sp;
              comb_is_dp = 1'b1;
              if (anan)      begin comb_res = 64'h7FF8_0000_0000_0000; comb_flags[4] = 1'b1; end
              else if (ainf) comb_res = {as, 11'h7FF, 52'd0};
              else if (az)   comb_res = {as, 63'd0};
              else           comb_res = {as, ae[10:0] + 11'd1023, am[51:0]};
            end
            4'b01_10: begin
              {anan, ainf, az, as, ae, am} = ua_dp;
              comb_is_dp = 1'b0;
              if (anan)      begin comb_res = 64'h0000_0000_7FC0_0000; comb_flags[4] = 1'b1; end
              else if (ainf) comb_res = {32'd0, as, 8'hFF, 23'd0};
              else if (az)   comb_res = {32'd0, as, 31'd0};
              else begin
                r69 = pack_fp(1'b0, as, {ae[12], ae}, {am, 3'b000}, rnd_i);
                comb_res = r69[63:0]; comb_flags = r69[68:64];
              end
            end
            4'b00_01, 4'b00_10: begin
              {anan, ainf, az, as, ae, am} = (b_i[1:0] == 2'b10) ? ua_dp : ua_sp;
              comb_is_dp = 1'b0;
              if (anan || ainf) begin
                comb_flags[4] = 1'b1;
                comb_res = is_signed ? (as ? 64'h0000_0000_8000_0000 : 64'h0000_0000_7FFF_FFFF)
                                     : (as ? 64'd0 : 64'h0000_0000_FFFF_FFFF);
              end else if (az || ae < 13'sd0) begin
                comb_res = 64'd0;
                if (!az) comb_flags[0] = 1'b1;
              end else if ((is_signed && ae >= 13'sd31) || (!is_signed && (as || ae >= 13'sd32))) begin
                comb_flags[4] = 1'b1;
                comb_res = is_signed ? (as ? 64'h0000_0000_8000_0000 : 64'h0000_0000_7FFF_FFFF)
                                     : (as ? 64'd0 : 64'h0000_0000_FFFF_FFFF);
              end else begin
                sh_e = 14'sd52 - {ae[12], ae};
                iv   = {11'd0, am} >> sh_e[5:0];
                if (|({11'd0, am} & ((64'd1 << sh_e[5:0]) - 64'd1))) comb_flags[0] = 1'b1;
                comb_res = {32'd0, (is_signed && as) ? (~iv[31:0] + 32'd1) : iv[31:0]};
              end
            end
            default: begin comb_is_dp = 1'b0; comb_res = a_i; end
          endcase
        end
        8'hF6, 8'hF7: begin
          comb_is_dp = (op_i == 8'hF7);
          {anan, ainf, az, as, ae, am} = comb_is_dp ? ua_dp : ua_sp;
          {bnan, binf, bz, bs, be, bm} = comb_is_dp ? ub_dp : ub_sp;
          if (anan || bnan || (az && bz) || (ainf && binf)) begin
            comb_done = 1'b1; comb_flags = 5'b10000;
            comb_res  = comb_is_dp ? 64'h7FF8_0000_0000_0000 : 64'h0000_0000_7FC0_0000;
          end else if (bz) begin
            comb_done = 1'b1; comb_flags = 5'b01000;
            comb_res  = comb_is_dp ? {as ^ bs, 11'h7FF, 52'd0} : {32'd0, as ^ bs, 8'hFF, 23'd0};
          end else if (ainf) begin
            comb_done = 1'b1;
            comb_res  = comb_is_dp ? {as ^ bs, 11'h7FF, 52'd0} : {32'd0, as ^ bs, 8'hFF, 23'd0};
          end else if (az || binf) begin
            comb_done = 1'b1;
            comb_res  = comb_is_dp ? {as ^ bs, 63'd0} : {32'd0, as ^ bs, 31'd0};
          end else begin
            comb_need_iter = 1'b1;
          end
        end
        8'hE5: begin
          comb_is_dp = b_i[0];
          {anan, ainf, az, as, ae, am} = comb_is_dp ? ua_dp : ua_sp;
          if (anan || (as && !az)) begin
            comb_done = 1'b1; comb_flags = 5'b10000;
            comb_res  = comb_is_dp ? 64'h7FF8_0000_0000_0000 : 64'h0000_0000_7FC0_0000;
          end else if (ainf) begin
            comb_done = 1'b1;
            comb_res  = comb_is_dp ? 64'h7FF0_0000_0000_0000 : 64'h0000_0000_7F80_0000;
          end else if (az) begin
            comb_done = 1'b1;
            comb_res  = comb_is_dp ? {as, 63'd0} : {32'd0, as, 31'd0};
          end else begin
            comb_need_iter = 1'b1;
          end
        end
        default: comb_done = 1'b1;
      endcase
    end
  end

  // Iterative finish logic
  logic        iter_fin_now;
  logic [68:0] iter_pk;
  assign iter_fin_now = iter_active_q && (iter_cnt_q == 6'd0);

  always_comb begin
    logic [55:0] m56;
    logic signed [13:0] e_out;
    m56   = 56'd0;
    e_out = iter_exp_q;
    if (iter_op_q == 8'hE5) begin
      // sqrt_root_q has 55 bits (DP) or 26 bits (SP) at LSBs: [54:0] -> [55:1], sticky = (sqrt_rem_q != 0)
      if (iter_dp_q) begin
        m56 = {sqrt_root_q[54:0], (sqrt_rem_q != 58'd0)};
      end else begin
        m56 = {sqrt_root_q[25:0], 29'd0, (sqrt_rem_q != 58'd0)};
      end
      iter_pk = pack_fp(iter_dp_q, 1'b0, e_out, m56, iter_rnd_q);
    end else begin
      // Division quotient: iter_quot_q[55] or [54] is 1 (DP: 56 steps, SP: 27 steps)
      if (iter_dp_q) begin
        if (iter_quot_q[55]) begin
          m56   = {iter_quot_q[55:1], iter_quot_q[0] | (iter_rem_q != 57'd0)};
          e_out = iter_exp_q;
        end else begin
          m56   = {iter_quot_q[54:0], (iter_rem_q != 57'd0)};
          e_out = iter_exp_q - 14'sd1;
        end
      end else begin
        if (iter_quot_q[26]) begin
          m56   = {iter_quot_q[26:1], 29'd0, iter_quot_q[0] | (iter_rem_q != 57'd0)};
          e_out = iter_exp_q;
        end else begin
          m56   = {iter_quot_q[25:0], 29'd0, (iter_rem_q != 57'd0)};
          e_out = iter_exp_q - 14'sd1;
        end
      end
      iter_pk = pack_fp(iter_dp_q, iter_sign_q, e_out, m56, iter_rnd_q);
    end
  end

  assign busy_o      = iter_active_q;
  assign done_o      = iter_fin_now || comb_done;
  assign is_dp_res_o = iter_fin_now ? iter_dp_q : comb_is_dp;
  assign res_o       = iter_fin_now ? iter_pk[63:0] : comb_res;
  assign flags_o     = iter_fin_now ? iter_pk[68:64] : comb_flags;

  // Sequential accumulators and iterative FDIV/DDIV/SQRT engine
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      acc_q[0]      <= 64'd0;
      acc_q[1]      <= 64'd0;
      acc_q[2]      <= 64'd0;
      acc_q[3]      <= 64'd0;
      iter_active_q <= 1'b0;
      iter_op_q     <= 8'd0;
      iter_rnd_q    <= 2'd0;
      iter_dp_q     <= 1'b0;
      iter_sign_q   <= 1'b0;
      iter_exp_q    <= 14'sd0;
      iter_cnt_q    <= 6'd0;
      iter_rem_q    <= 57'd0;
      iter_div_q    <= 57'd0;
      iter_quot_q   <= 56'd0;
      sqrt_rad_q    <= 114'd0;
      sqrt_root_q   <= 57'd0;
      sqrt_rem_q    <= 58'd0;
    end else begin
      if (comb_acc_we) begin
        acc_q[comb_acc_idx] <= comb_acc_wdata;
      end

      if (iter_active_q) begin
        if (iter_cnt_q == 6'd0) begin
          iter_active_q <= 1'b0;
        end else if (iter_op_q == 8'hE5) begin
          // Restoring digit-by-digit binary square root (2 bits of radicand per cycle)
          logic [57:0] trial_rem;
          logic [57:0] trial_sub;
          trial_rem = {sqrt_rem_q[55:0], sqrt_rad_q[113:112]};
          trial_sub = {sqrt_root_q[55:0], 2'b01};
          if (trial_rem >= trial_sub) begin
            sqrt_rem_q  <= trial_rem - trial_sub;
            sqrt_root_q <= {sqrt_root_q[55:0], 1'b1};
          end else begin
            sqrt_rem_q  <= trial_rem;
            sqrt_root_q <= {sqrt_root_q[55:0], 1'b0};
          end
          sqrt_rad_q <= {sqrt_rad_q[111:0], 2'b00};
          iter_cnt_q <= iter_cnt_q - 6'd1;
        end else begin
          // Restoring binary division (1 quotient bit per cycle)
          if (iter_rem_q >= iter_div_q) begin
            iter_rem_q  <= (iter_rem_q - iter_div_q) << 1;
            iter_quot_q <= {iter_quot_q[54:0], 1'b1};
          end else begin
            iter_rem_q  <= iter_rem_q << 1;
            iter_quot_q <= {iter_quot_q[54:0], 1'b0};
          end
          iter_cnt_q <= iter_cnt_q - 6'd1;
        end
      end else if (start_i && comb_need_iter) begin
        /* verilator lint_off UNUSEDSIGNAL */
        logic        anan, ainf, az, as, bnan, binf, bz, bs;
        /* verilator lint_on UNUSEDSIGNAL */
        logic signed [12:0] ae, be;
        logic [52:0] am, bm;
        logic        dp_now;
        dp_now = (op_i == 8'hF7) || ((op_i == 8'hE5) && b_i[0]);
        {anan, ainf, az, as, ae, am} = dp_now ? ua_dp : ua_sp;
        {bnan, binf, bz, bs, be, bm} = dp_now ? ub_dp : ub_sp;
        iter_active_q <= 1'b1;
        iter_op_q     <= op_i;
        iter_rnd_q    <= rnd_i;
        iter_dp_q     <= dp_now;
        iter_sign_q   <= (op_i == 8'hE5) ? 1'b0 : (as ^ bs);
        if (op_i == 8'hE5) begin
          // If ae is odd, shift mantissa left by 1 and decrement exponent so exp is even
          if (ae[0]) begin
            iter_exp_q <= ($signed({ae[12], ae}) - 14'sd1) >>> 1;
            sqrt_rad_q <= {1'b0, am, 60'd0} << 1;
          end else begin
            iter_exp_q <= $signed({ae[12], ae}) >>> 1;
            sqrt_rad_q <= {1'b0, am, 60'd0};
          end
          sqrt_root_q <= 57'd0;
          sqrt_rem_q  <= 58'd0;
          iter_cnt_q  <= dp_now ? 6'd55 : 6'd26;
        end else begin
          iter_exp_q  <= {ae[12], ae} - {be[12], be};
          iter_rem_q  <= {4'd0, am};
          iter_div_q  <= {4'd0, bm};
          iter_quot_q <= 56'd0;
          iter_cnt_q  <= dp_now ? 6'd56 : 6'd27;
        end
      end
    end
  end

  logic unused_fpu;
  assign unused_fpu = is_iter_op ^ (^rc_f_i[7:2]) ^ sqrt_root_q[56];

endmodule
