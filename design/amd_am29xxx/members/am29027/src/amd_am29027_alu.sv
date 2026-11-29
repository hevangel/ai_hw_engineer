// Am29027 arithmetic accelerator — combinational ALU core.
//
// Exact fixed-point arithmetic: operands decode into a 62-bit fraction
// with a signed exponent; add aligns into a 192-bit window with sticky
// accumulation, multiply produces a 124-bit product; results normalize
// into 118 fraction bits and encode per the datasheet rounding modes
// and IEEE/DEC/IBM conventions.
//
// Contract: Am29027 datasheet Pub# 09114 Rev. C (Oct 1989), Appendix
// A (formats), B (rounding), C (IEEE/DEC/IBM deviations). The Python
// oracle (scripts/generate_oracle.py) is the reference implementation.
/* verilator lint_off IMPORTSTAR */
import amd_am29027_pkg::*;
/* verilator lint_on IMPORTSTAR */

/* verilator lint_off UNUSED */
module amd_am29027_alu (
  input  instr_t      instr,
  input  modealu_t    mode_i,
  // operand register words (FP high-aligned, int LSB-aligned)
  input  logic [63:0] pw, qw, tw,
  input  logic        pp, qp, tp,     // operand precision (1 = single)
  // pipeline MAC T override (operand T comes from the following
  // instruction's TMS)
  input  logic        t_ov_valid,
  input  logic [63:0] t_ov_word,
  input logic        t_ov_prec,
  output alres_t      res
);

  localparam int MW = 62;    // decoded fraction width (after implicit 1)
  localparam int AW = 3200;  // add alignment window (full exponent span:
                             // IEEE DP product top 2^2048 down to a DP
                             // denormal bottom 2^-1074, with guard)
  localparam int FW = 118;   // post-operation normalized fraction width
  localparam int FB = 56;    // widest destination fraction (IBM DP)

  typedef struct packed {
    logic [2:0]         kind;
    logic               sign;
    logic               den;    // IEEE denormal operand (exp = 1-bias)
    logic signed [12:0] exp;
    logic [7:0]         ef;     // IBM stored characteristic (BS rule)
    logic [MW-1:0]      frac;
  } op_t;

  typedef struct packed {
    logic [2:0]         kind;
    logic               sign;
    logic signed [14:0] exp;
    logic [7:0]         ef;     // IBM stored characteristic (BS rule)
    logic [FW-1:0]      frac;
    logic               sticky;
  } wres_t;

  typedef struct packed {
    logic [63:0] word;
    logic [12:0] fv;
  } fpout_t;

  // ================================================================ decode
  function automatic op_t decode_op(input fmt_e f, input logic [63:0] w);
    op_t o;
    logic sign;
    logic [63:0] sw;
    int unsigned base, eb, fb;
    logic signed [12:0] bias;
    logic [10:0] e;
    logic [55:0] fr;
    logic [5:0]  k;
    o.kind = K_NUM;
    // every operand carries its sign bit: numbers, infinities, NaNs,
    // zeros (IEEE -0) and DEC reserved operands alike
    o.sign = w[63];
    o.den = 1'b0;
    o.exp = '0;
    o.frac = '0;
    eb = fmt_expbits(f);
    fb = fmt_fracbits(f);
    bias = fmt_bias(f);
    sign = w[63];
    sw = w;
    base = 0;
    if (fmt_is_single(f)) begin
      sw = {w[63:32], 32'b0};
      base = 32;
    end
    e = 11'((sw >> (base + fb)) & ((1 << eb) - 1));
    fr = 56'((sw >> base) & ((1 << fb) - 1));
    if (fmt_is_ieee(f)) begin
      if (e == (1 << eb) - 1) begin
        if (fr == '0) o.kind = K_INF;
        else begin
          o.kind = fr[fb-1] ? K_NANQ : K_NANS;
          // the payload rides in frac as 1.f so it survives conversion
          o.frac = (MW'(1) << (MW - 1)) |
                   (MW'(fr) << (32'(MW) - 1 - fb));
        end
      end else if (e == '0) begin
        if (fr == '0) o.kind = K_ZERO;
        else begin
          // denormal: normalize fr's leading one (value = 0.f*2^(1-bias));
          // den marks the operand so the scale operations read the
          // denormal's unbiased exponent (emin) rather than the
          // normalized value exponent
          logic [5:0] kd;
          kd = '0;
          for (int q = 0; q < 56; q++) if (fr[q]) kd = 6'(q);
          o.kind = K_NUM;
          o.den = 1'b1;
          // value = fr x 2^(1-bias-fb); the leading one at kd
          // gives 1.f' x 2^(1-bias+kd-fb)
          o.exp = 13'sd1 - bias + 13'(kd) - 13'(fb);
          o.frac = MW'(fr) << (32'(MW) - 1 - 32'(kd));
        end
        end else begin
          o.kind = K_NUM;
          o.exp = 13'(e) - bias;
          // implicit 1 at MW-1; the fb-bit field directly below it
          o.frac = (MW'(1) << (MW - 1)) |
                   (MW'(fr) << (32'(MW) - 1 - fb));
        end
    end else if (fmt_is_dec(f)) begin
      if (e == '0) begin
        o.kind = sign ? K_RES : K_ZERO;
        o.sign = sign;
      end else begin
        o.kind = K_NUM;
        o.exp = 13'(e) - bias - 13'sd1;
        o.frac = (MW'(1) << (MW - 1)) |
                 (MW'(fr) << (32'(MW) - 1 - fb));
      end
    end else begin
      // IBM: value = fr * 2^(4e-252-fb); normalize by fr's leading one
      if (fr == '0) begin
        o.kind = K_ZERO;
        o.sign = sign;
        o.ef = e[7:0];                 // BS cancelled sums keep it
      end else begin
        k = '0;
        for (int i = 0; i < 56; i++) if (fr[i]) k = 6'(i);
        o.kind = K_NUM;
        // base-2 scientific exponent: value = 1.f * 2^(4e - 256 - fb + k)
        o.exp = 13'(e) * 13'sd4 - 13'sd256 - 13'(fb) + 13'(k);
        o.ef = e[7:0];
        o.frac = MW'(fr) << (61 - 32'(k));
      end
    end
    return o;
  endfunction

  function automatic logic signed [63:0] decode_int(input logic [63:0] w,
                                                    input logic single);
    // two's-complement integers (the unsigned option applies to
    // multiplication only, via the MS mode bit); the signed return type
    // reinterprets the register word
    if (single) return {{32{w[31]}}, w[31:0]};
    return 64'(w);
  endfunction

  // ================================================================ sign change
  function automatic op_t sign_change_fp(input op_t v, input logic [1:0] sel);
    op_t r;
    r = v;
    case (sel)
      2'd1: r.sign = ~v.sign;
      2'd2: r.sign = 1'b0;
      2'd3: r.sign = 1'b1;
      default: r.sign = v.sign;
    endcase
    return r;
  endfunction

  // ================================================================ normalize
  // value = m * 2^(sx-127); result mant in [1,2), frac = 118 bits after
  // the implicit 1 with sticky folded from below
  function automatic wres_t norm_wide(input logic sign,
                                      input logic signed [14:0] sx,
                                      input logic [127:0] m,
                                      input logic st);
    wres_t r;
    logic [6:0] k;
    logic [127:0] t;
    r.kind = K_NUM;
    r.sign = sign;
    r.exp = sx;
    r.ef = '0;
    r.frac = '0;
    r.sticky = st;
    if (m == '0) begin
      r.kind = K_ZERO;
      r.sign = 1'b0;
      return r;
    end
    k = '0;
    for (int i = 0; i < 128; i++) if (m[i]) k = 7'(i);
    t = m << (127 - k);
    r.exp = sx - 15'sd127 + 15'(k);
    r.frac = t[127:10];
    r.sticky = st | (|t[9:0]);
    return r;
  endfunction

  // full-window normalizer: value(m[i]) = 2^(sx - AW + i). fp_add_w
  // sums can carry their leading one anywhere in the window after a
  // deep cancellation, and the exact sticky must reflect every sum bit,
  // so the scan runs over the whole window.
  function automatic wres_t norm_full(input logic sign,
                                      input logic signed [14:0] sx,
                                      input logic [AW:0] m,
                                      input logic st);
    wres_t r;
    int unsigned k;
    int signed e3;
    logic [AW:0] msk;
    r.kind = K_NUM;
    r.sign = sign;
    r.exp = sx;
    r.ef = '0;
    r.frac = '0;
    r.sticky = st;
    if (m == '0) begin
      r.kind = K_ZERO;
      r.sign = 1'b0;
      return r;
    end
    k = '0;
    for (int i = 0; i <= AW; i++) if (m[i]) k = 32'(i);
    // leading one at k: value = 1.xxx x 2^(sx - AW + k)
    e3 = int'(sx) + int'(k) - AW;
    r.exp = 15'(e3);
`ifdef ALUDBG
    $display("NORM k=%0d sx=%0d exp=%0d mtop=%h", k, sx, r.exp, m[AW-:6]);
`endif
    if (k >= FW) begin
      r.frac = FW'(m >> (k - FW + 1));
      msk = (AW+1)'(1) << (k - FW + 1);
      r.sticky = st | (|(m & (msk - 1'b1)));
    end else begin
      r.frac = FW'(m) << (FW - 1 - k);
    end
    return r;
  endfunction

  function automatic wres_t to_wres(input op_t v);
    wres_t r;
    r.kind = v.kind;
    r.sign = v.sign;
    r.exp = 15'(v.exp);
    r.ef = v.ef;
    r.frac = FW'(v.frac) << (FW - MW);
    r.sticky = 1'b0;
    return r;
  endfunction

  function automatic logic [67:0] enc_zero(input fmt_e f, input logic sgn);
    // zero word: IEEE keeps the sign of a zero result; DEC and IBM
    // zeroes carry a positive sign
    logic s;
    s = fmt_is_ieee(f) ? sgn : 1'b0;
    return {1'b0, 1'b0, 1'b0, 1'b1,
            pack_field(f, s, -15'(fmt_bias(f)) - (fmt_is_ieee(f) ? 15'sd0 : 15'sd1), '0)};
  endfunction

  function automatic logic [67:0] enc_inf(input fmt_e f, input logic sgn);
    return {1'b1, 1'b1, 1'b0, 1'b0,
            pack_field(f, sgn, 15'(fmt_max_exp(f)) + 15'sd1, '0)};
  endfunction

  function automatic logic [67:0] enc_qnan(input fmt_e f, input logic sgn);
    return {1'b0, 1'b0, 1'b0, 1'b0,
            pack_field(f, sgn, 15'(fmt_max_exp(f)) + 15'sd1,
                       1 << (fmt_fracbits(f)-1))};
  endfunction

  // quiet NaN of the destination format keeping the operand's sign and
  // the top fraction bits of its payload (the payload rides in frac as
  // 1.f); the quiet bit is forced
  function automatic logic [67:0] enc_nan(input op_t v, input fmt_e f);
    logic [FB-1:0] pl;
    pl = FB'(v.frac >> (MW - 1 - fmt_fracbits(f))) |
         (FB'(32'd1) << (fmt_fracbits(f) - 1));
    // pack_field adds the format bias: exp_sci = emax+1 puts the field
    // at its all-ones pattern
    return {1'b0, 1'b0, 1'b0, 1'b0,
            pack_field(f, v.sign, 15'(fmt_max_exp(f)) + 15'sd1, pl)};
  endfunction

  // the first NaN / infinity / reserved operand among the operation's
  // operands (the reference model scans them in order)
  function automatic op_t first_sp(input op_t a, input op_t b,
                                   input op_t c);
    if (a.kind == K_NANQ || a.kind == K_NANS || a.kind == K_INF ||
        a.kind == K_RES) return a;
    if (b.kind == K_NANQ || b.kind == K_NANS || b.kind == K_INF ||
        b.kind == K_RES) return b;
    return c;
  endfunction

  // a signaling NaN among the operands raises the invalid-operation flag
  function automatic logic any_snan(input op_t a, input op_t b,
                                    input op_t c);
    return (a.kind == K_NANS) || (b.kind == K_NANS) || (c.kind == K_NANS);
  endfunction

  // special-operand result: the quieted NaN keeps its payload and sign
  // (IEEE), the canonical reserved operand is regenerated (DEC), and an
  // IBM destination has no special operands (true zero). R is always
  // raised; I only for a signaling NaN input.
  function automatic logic [67:0] enc_special(input op_t v, input fmt_e f);
    if (fmt_is_ieee(f)) return enc_nan(v, f);
    if (fmt_is_dec(f)) return enc_res(f);
    return {4'b0000, 64'b0};
  endfunction

  function automatic logic [67:0] enc_res(input fmt_e f);
    return {1'b0, 1'b0, 1'b0, 1'b0,
            pack_field(f, 1'b1, -15'(fmt_bias(f)) - 15'sd1, '0)};
  endfunction

  // word-only accessor: yosys's Verilog-2005 frontend cannot parse a
  // part-select applied directly to a function call, so every
  // <enc>(...)[63:0] goes through one of these
  function automatic logic [63:0] encw(input logic [67:0] e);
    return e[63:0];
  endfunction
  function automatic logic [63:0] enc_res_w(input fmt_e f);
    return encw(enc_res(f));
  endfunction
  function automatic logic [63:0] enc_inf_w(input fmt_e f, input logic sgn);
    return encw(enc_inf(f, sgn));
  endfunction
  function automatic logic [63:0] enc_qnan_w(input fmt_e f, input logic sgn);
    return encw(enc_qnan(f, sgn));
  endfunction
  function automatic logic [63:0] enc_zero_w(input fmt_e f, input logic sgn);
    return encw(enc_zero(f, sgn));
  endfunction
  function automatic logic [63:0] enc_special_w(input op_t v, input fmt_e f);
    return encw(enc_special(v, f));
  endfunction
  function automatic logic [63:0] enc_nan_w(input op_t v, input fmt_e f);
    return encw(enc_nan(v, f));
  endfunction
  function automatic logic encw_s(input logic [67:0] e);
    return e[63];
  endfunction
  function automatic logic enc_res_s(input fmt_e f);
    return encw_s(enc_res(f));
  endfunction
  function automatic logic enc_inf_s(input fmt_e f, input logic sgn);
    return encw_s(enc_inf(f, sgn));
  endfunction
  function automatic logic enc_special_s(input op_t v, input fmt_e f);
    return encw_s(enc_special(v, f));
  endfunction
  function automatic logic enc_nan_s(input op_t v, input fmt_e f);
    return encw_s(enc_nan(v, f));
  endfunction

  // ================================================================ add
  // exact FP addition of two wide values; inf inputs resolved here
  // with the affine/projective rule (negb flips b's sign first)
  function automatic wres_t fp_add_w(input wres_t a, input wres_t b,
                                     input logic negb, input logic ap,
                                     input logic ieee, input logic rminf);
    wres_t r;
    logic signed [14:0] ea, eb, d;
    logic [FW-1:0] fa, fbv;
    logic sa, sb, s2;
    logic [AW:0] na, nb, nsum;
    logic st;
    logic zsign;
    r.kind = K_ZERO;
    r.sign = 1'b0;
    r.exp = '0;
    r.ef = '0;
    r.frac = '0;
    r.sticky = 1'b0;
    sb = negb ? ~b.sign : b.sign;
    // sign of an exactly cancelled sum: IEEE 754 gives +0 except when
    // rounding toward -infinity; DEC and IBM zeroes are positive
    zsign = ieee && ((a.sign & sb) || ((a.sign != sb) && rminf));
    // infinities
    if (a.kind == K_INF && b.kind == K_INF) begin
      // affine mode admits like-sign infinities; any other pair is an
      // invalid operation (projective mode has one unsigned infinity)
      if (ap && a.sign == sb) begin
        r.kind = K_INF;
        r.sign = a.sign;
      end else begin
        r.kind = K_NANQ;
      end
      return r;
    end
    if (a.kind == K_INF) begin
      r.kind = K_INF;
      r.sign = a.sign;
      return r;
    end
    if (b.kind == K_INF) begin
      r.kind = K_INF;
      r.sign = sb;
      return r;
    end
    if (a.kind == K_ZERO && b.kind == K_ZERO) begin
      r.sign = zsign;
      r.exp = (a.ef > b.ef) ? 15'(a.ef) : 15'(b.ef);
      return r;
    end
    if (a.kind == K_ZERO) begin
      r.kind = K_NUM;
      r.sign = sb;
      r.exp = b.exp;
      r.frac = b.frac;
      r.sticky = b.sticky;
      return r;
    end
    if (b.kind == K_ZERO) begin
      r.kind = K_NUM;
      r.sign = a.sign;
      r.exp = a.exp;
      r.frac = a.frac;
      r.sticky = a.sticky;
      return r;
    end
    if (a.exp >= b.exp) begin
      ea = a.exp; eb = b.exp;
      fa = a.frac; fbv = b.frac;
      sa = a.sign;      // sa = sign of the larger-exponent magnitude
      s2 = sb;          // (sb is b's effective, negb-flipped sign)
    end else begin
      ea = b.exp; eb = a.exp;
      fa = b.frac; fbv = a.frac;
      sa = sb;
      s2 = a.sign;
    end
    d = ea - eb;
`ifdef ALUDBG
    $display("ADDW a.exp=%0d b.exp=%0d ea=%0d eb=%0d d=%0d a.kind=%0d b.kind=%0d",
             a.exp, b.exp, ea, eb, d, a.kind, b.kind);
`endif
    na = (AW+1)'(fa) << (32'(AW) - 32'(FW));
    st = 1'b0;
    if (d == 0) begin
      nb = (AW+1)'(fbv) << (32'(AW) - 32'(FW));
    end else if (d >= 15'(AW - FW)) begin
      nb = '0;
      st = |fbv | b.sticky;
    end else begin
      // align in one wide step: fbv's top lands at window bit AW-1-d
      // and every bit that stays at or above window bit 0 takes part in
      // the exact sum (only bits shifted out of the window become
      // sticky)
      nb = ((AW+1)'(fbv) << (32'(AW) - 32'(FW))) >> 32'(d);
      st = b.sticky;
    end
`ifdef ALUDBG
    $display("ADDW2 fa117=%b fa116=%b fbv117=%b na3199=%b na3198=%b nb3199=%b nb2704=%b sa=%b s2=%b d=%0d",
             fa[117], fa[116], fbv[117], na[3199], na[3198], nb[3199], nb[2704], sa, s2, d);
`endif
    if (sa == s2) begin
      nsum = na + nb;
      r.sign = sa;
    end else if (na >= nb) begin
      nsum = na - nb;
      r.sign = sa;
    end else begin
      nsum = nb - na;
      r.sign = s2;
    end
    r = norm_full(r.sign, ea + 15'sd1, nsum, st);
    if (r.kind == K_ZERO) begin
      // exact cancellation: the IEEE/rounding-mode zero sign and the BS
      // characteristic survive the normalizer
      r.sign = zsign;
      r.exp = (a.ef > b.ef) ? 15'(a.ef) : 15'(b.ef);
    end
`ifdef ALUDBG
    $display("ADDW3 nsum3199=%b nsum3198=%b kind=%0d", nsum[3199], nsum[3198], r.kind);
`endif
    return r;
  endfunction

  // exact FP multiply of two finite values (0 x inf handled by caller)
  function automatic wres_t fp_mul_w(input op_t a, input op_t b);
    wres_t r;
    logic [2*MW-1:0] prod;
    logic [AW:0] mwin;
    r.kind = K_ZERO;
    r.sign = 1'b0;
    r.exp = '0;
    r.ef = '0;
    r.frac = '0;
    r.sticky = 1'b0;
    if (a.kind == K_ZERO || b.kind == K_ZERO) begin
      r.kind = K_ZERO;
      r.sign = a.sign ^ b.sign;
      return r;
    end
    prod = a.frac * b.frac;
    // the full 124-bit product enters the exact window: bit AW holds
    // prod bit 2*MW-1, whose weight is 2^(a.exp + b.exp + 1)
    mwin = (AW+1)'(prod) << (32'(AW) + 1 - 2*MW);
    r = norm_full(a.sign ^ b.sign,
                  15'(a.exp) + 15'(b.exp) + 15'sd1,
                  mwin, 1'b0);
    return r;
  endfunction

  // ================================================================ compare
  function automatic logic fp_equal(input op_t a, input op_t b);
    if (a.kind == K_ZERO && b.kind == K_ZERO) return 1'b1;
    if (a.kind != K_NUM || b.kind != K_NUM) return 1'b0;
    if (a.sign != b.sign) return 1'b0;
    if (a.exp != b.exp) return 1'b0;
    return a.frac == b.frac;
  endfunction

  function automatic logic fp_greater(input op_t a, input op_t b);
    if (a.kind == K_NUM && b.kind == K_NUM) begin
      if (a.sign != b.sign) return ~a.sign;
      if (a.exp != b.exp) return a.sign ? (a.exp < b.exp) : (a.exp > b.exp);
      return a.sign ? (a.frac < b.frac) : (a.frac > b.frac);
    end
    // zero / inf comparisons
    if (a.kind == K_INF && b.kind == K_INF)
      return (a.sign == 1'b0) && (b.sign == 1'b1);
    if (a.kind == K_INF) return a.sign == 1'b0;
    if (b.kind == K_INF) return b.sign == 1'b1;
    if (a.kind == K_ZERO && b.kind == K_ZERO) return 1'b0;
    if (a.kind == K_ZERO) return b.sign == 1'b1;
    if (b.kind == K_ZERO) return a.sign == 1'b0;
    return 1'b0;
  endfunction

  function automatic logic fp_less(input op_t a, input op_t b);
    if (a.kind == K_ZERO && b.kind == K_ZERO) return 1'b0;
    return fp_greater(b, a);
  endfunction

  // ================================================================ encode
  // pack {sign, exp_sci, frac} into the register word. IEEE: e_field =
  // exp+bias; DEC/IBM: exp+1+bias. The sign sits at the top of the format
  // field (bit eb+fb); a single-precision field word occupies the high
  // half of the register.
  function automatic logic [63:0] pack_field(input fmt_e f, input logic sgn,
                                             input logic signed [14:0] exp_sci,
                                             input logic [FB-1:0] fr);
    int unsigned eb, fb;
    logic signed [14:0] bias;
    logic [10:0] efield;
    logic [63:0] w;
    eb = fmt_expbits(f);
    fb = fmt_fracbits(f);
    bias = 15'(fmt_bias(f));
    if (fmt_is_ieee(f)) efield = 11'(exp_sci + bias);
    else efield = 11'(exp_sci + bias + 15'sd1);
    w = (64'(sgn) << (eb + fb)) |
        ((64'(efield) & ((1 << eb) - 1)) << fb) |
        (64'(fr) & ((1 << fb) - 1));
    if (fmt_is_single(f)) w = {w[31:0], 32'b0};
    return w;
  endfunction

  function automatic logic rms_up(input logic [2:0] rms, input logic sgn,
                                  input logic guard, input logic rest,
                                  input logic keep0);
    case (rms)
      RM_NEAR_EVEN: return guard & (rest | keep0);
      RM_NEAR_DEC: return guard;
      RM_MINUS_INF: return (guard | rest) & sgn;
      RM_PLUS_INF: return (guard | rest) & ~sgn;
      RM_ZERO: return 1'b0;
      RM_AWAY: return guard | rest;
      default: return guard | rest;
    endcase
  endfunction

  // encode a finite wide result: returns {X, V, U, Z, word[63:0]}
  function automatic logic [67:0] encode_w(input wres_t v, input fmt_e f,
                                           input logic [2:0] rms,
                                           input modealu_t malu,
                                           input logic zkeep);
    logic [67:0] out;
    logic [63:0] w;
    int unsigned fb;
    logic signed [14:0] emin, emax, tsh, bias;
    logic sign;
    logic [FW-1:0] frac;
    logic st;
    logic guard, rest, inx, up;
    logic [FB-1:0] kf, k2;
    logic g2, r2, u2;
    logic signed [14:0] exp;
    int unsigned shift;
    int unsigned shr;
    logic [FW-1:0] sig;
    fb = fmt_fracbits(f);
    emin = 15'(fmt_min_exp(f));
    emax = 15'(fmt_max_exp(f));
    tsh = 15'(fmt_trap_shift(f));
    bias = 15'(fmt_bias(f));
    sign = v.sign;
    frac = v.frac;
    st = v.sticky;
    exp = v.exp;
    out = '0;
    if (v.kind == K_ZERO) begin
      // zero result: Z encode-flag set (callers fold it into fv[11]).
      // IEEE keeps the sign of a zero sum; DEC and IBM zeroes are
      // positive. A BS-High IBM cancelled sum keeps its characteristic.
      if (zkeep && fmt_is_ibm(f) && malu.bs && v.exp != '0) begin
        w = pack_field(f, 1'b0, v.exp - bias - 15'sd1, '0);
      end else begin
        w = pack_field(f, fmt_is_ieee(f) ? sign : 1'b0,
                       -15'(fmt_bias(f)) - (fmt_is_ieee(f) ? 15'sd0 : 15'sd1),
                       '0);
      end
      return {1'b0, 1'b0, 1'b0, 1'b1, w};
    end
    if (v.kind == K_INF) begin
      // infinity: all-ones exponent field, zero fraction (IEEE callers
      // only -- DEC and IBM have no infinities)
      w = pack_field(f, sign, 15'(fmt_max_exp(f)) + 15'sd1, '0);
      return {1'b0, 1'b0, 1'b0, 1'b0, w};
    end
    if (fmt_is_ibm(f)) begin
      // IBM: value = 1.f * 2^exp (frac leading at FW-1). Hex-normalize
      // E = floor(exp/4): the fraction field is the top fb bits of the
      // significand 1.xxx * 2^(exp - 4E) -- frac >> (FW + 3 - fb - r) --
      // and e_field = E + 1 + bias (pack_field applies the +1). Overflow
      // -> true zero (V, X); underflow -> BU keeps the normalized value
      // with e_field + 128, otherwise true zero (U, X, Z).
      logic signed [14:0] e16, r4, ishr, e16_pre;
      logic [FB-1:0] nf;
      logic gi, ri, ui;
      e16 = exp >>> 2;                      // arithmetic shift: floor
      r4 = exp - (e16 <<< 2);               // 0..3
      ishr = 15'sd121 - 15'(fb) - r4;
`ifdef ALUDBG
      $display("ENW ibm exp=%0d e16=%0d r4=%0d fb=%0d sign=%b ui=%b nf=%h frac=%h st=%b",
               exp, e16, r4, fb, sign, ui, nf, frac, st);
`endif
      nf = FB'(frac >> 32'(ishr));
      gi = frac[32'(ishr)-1];
      ri = (|(frac & ((118'd1 << (32'(ishr) - 1)) - 1))) | st;
      ui = gi | ri;
      e16_pre = e16;
      up = rms_up(rms, sign, gi, ri, nf[0]);
      if (up) begin
        if ((nf & ((FB'(1) << fb) - 1)) == ((FB'(1) << fb) - 1)) begin
          // nf + 1 wraps out of the fb-bit fraction field (fb == FB for
          // IBM DP): detect the carry on the fraction's all-ones
          nf = FB'(1'b1) << (fb - 4);       // carry: significand 1.0 again
          e16 = e16 + 15'sd1;
        end else begin
          nf = nf + 1'b1;
        end
      end
      // hex limits: characteristic 127 tops the format out below 16^63,
      // characteristic 0 is the smallest normalized value (16^-65). The
      // overflow check runs on the post-carry exponent (a rounded-up
      // 16^63 overflows), the underflow check on the pre-carry one (the
      // reference model tests the operand exponent before rounding).
`ifdef ALUDBG
      $display("ENW ibm postcarry e16=%0d e16pre=%0d nf=%h up=%b gi=%b ri=%b",
               e16, e16_pre, nf, up, gi, ri);
`endif
      if (e16 > 15'sd62) begin
        // IBM overflow: SAT keeps the largest finite value of the
        // result's sign, otherwise true zero (V, X)
        if (malu.sat) begin
          return {1'b1, 1'b1, 1'b0, 1'b0,
                  pack_field(f, sign, 15'sd62, '1)};
        end
        return {1'b1, 1'b1, 1'b0, 1'b0, 64'b0};
      end
      if (e16_pre < -15'sd65) begin
        if (malu.bu) begin
          // normalized result with the biased exponent increased by 128.
          // The increased characteristic can go negative (or exceed the
          // field): the full sum is delivered unmasked, so its wrap can
          // reach the register's high bits (the reference model packs
          // the field without masking)
          int signed ebu;
          ebu = int'(e16_pre) + int'(fmt_bias(f)) + 1 + 128;
          // pack the IBM field (sign | characteristic | fraction) with
          // the increased characteristic unmasked, so a negative or
          // oversized sum wraps across the field boundary exactly like
          // the reference model's field arithmetic; single-precision
          // fields are then shifted whole into the register high half
          w = (64'(sign) << (32'(fmt_expbits(f)) + 32'(fmt_fracbits(f)))) |
              (64'(ebu) <<< 32'(fmt_fracbits(f))) |
              (64'(nf) & ((64'd1 << 32'(fmt_fracbits(f))) - 1));
          if (fmt_is_single(f)) w = w << 32;
          return {ui, 1'b0, 1'b1, 1'b0, w};
        end
        // otherwise true zero (U, X, Z)
        return {1'b1, 1'b0, 1'b1, 1'b1, 64'b0};
      end
      w = pack_field(f, sign, e16, nf);
      return {ui, 1'b0, 1'b0, 1'b0, w};
    end
    guard = frac[FW - 2 - fb];
    rest = (|(frac & ((118'd1 << (32'(FW - 2 - fb)))) - 1)) | st;
    inx = guard | rest;
    kf = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
    up = rms_up(rms, sign, guard, rest, kf[0]);
    if (exp > emax) begin
      if (malu.trp && fmt_is_ieee(f)) begin
        // trapped overflow (Appendix C): the destination-format result
        // with its biased exponent reduced by the trap shift, rounded to
        // the destination precision; flags V and X (X only if inexact)
        k2 = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
        g2 = frac[FW - 2 - fb];
        r2 = (|(frac & ((118'd1 << (32'(FW - 2 - fb)))) - 1)) | st;
        u2 = rms_up(rms, sign, g2, r2, k2[0]);
        if (u2) k2 = k2 + 1'b1;
        w = pack_field(f, sign, exp - tsh, k2);
        out = {inx, 1'b1, 1'b0, 1'b0, w};
        return out;
      end
      if (malu.sat) begin
        // largest finite value of the result's sign: e_field = emax+bias
        // for IEEE (field max - 1), emax+1+bias for DEC (pack_field's +1)
        w = pack_field(f, sign, emax, '1);
        out = {1'b1, 1'b1, 1'b0, 1'b0, w};
        return out;
      end
      if (fmt_is_ieee(f)) begin
        // overflow convention: infinity (e_field = max+1)
        w = pack_field(f, sign, emax + 15'sd1, '0);
      end else begin
        w = enc_res_w(f);
      end
      out = {1'b1, 1'b1, 1'b0, 1'b0, w};
      return out;
    end
    if (exp < emin) begin
      if (malu.trp && fmt_is_ieee(f)) begin
        // trapped underflow: biased exponent increased by the trap shift,
        // significand rounded to the destination precision (U, and X
        // only if inexact)
        k2 = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
        g2 = frac[FW - 2 - fb];
        r2 = (|(frac & ((118'd1 << (32'(FW - 2 - fb)))) - 1)) | st;
        u2 = rms_up(rms, sign, g2, r2, k2[0]);
        if (u2) k2 = k2 + 1'b1;
        w = pack_field(f, sign, exp + tsh, k2);
        out = {inx, 1'b0, 1'b1, 1'b0, w};
        return out;
      end
      if (fmt_is_ieee(f)) begin
        // gradual underflow: F = round(frac * 2^(exp-emin+fb-(FW-1)))
        // sig must hold the full fraction: small operands shift out
        // everything if only the low MW+1 bits are kept
        shift = 32'(emin) - 32'(exp);          // >= 1
        shr = 32'(FW) - 32'(fb) - 1 + shift;
        sig = frac;
        if (shr > 127) begin
          k2 = '0;
          g2 = 1'b0;
          r2 = 1'b1;                            // everything shifted out
        end else begin
          k2 = FB'(sig >> shr);
          g2 = shr > 0 ? sig[shr-1] : 1'b0;
          // the exact sum's low bits ride in sticky: they count into the
          // inexact determination
          r2 = ((shr > 1) ? (|(sig & ((1 << (shr - 1)) - 1))) : 1'b0) | st;
        end
        if (malu.su) begin
          // sudden underflow: a signed zero whose X reflects the rounding
          // the value would have needed in the denormal window
          w = pack_field(f, sign, -bias, '0);
          out = {(g2 | r2), 1'b0, 1'b1, 1'b1, w};
          return out;
        end
        u2 = rms_up(rms, sign, g2, r2, k2[0]);
        if (u2) k2 = k2 + 1'b1;
        // Z reflects the rounded denormal magnitude; a fraction that
        // rounds up out of the denormal range wraps to a zero field in
        // the reference model's field arithmetic (no carry to the min
        // normal -- assumption ledger)
        if (k2 == '0) begin
          w = pack_field(f, sign, -bias, '0);
          out = {(g2 | r2), 1'b0, 1'b1, 1'b1, w};
          return out;
        end
        w = pack_field(f, sign, -bias,
                       k2 & ((FB'(1) << fb) - 1));
        out = {(g2 | r2), 1'b0, 1'b1, 1'b0, w};
        return out;
      end
      // DEC: underflow flushes to zero (VAX convention)
      out = {1'b1, 1'b0, 1'b1, 1'b1, 64'b0};
      return out;
    end
    // normal: apply the rounding; a carry out of the fb-bit field bumps
    // the exponent -- and can carry INTO overflow (the clamped or
    // reserved delivery, exactly like an explicitly overflowing result)
    if (up) begin
      kf = kf + 1'b1;
      if ((kf >> fb) != '0) begin
        kf = '0;
        exp = exp + 15'sd1;
        if (exp > emax) begin
          if (malu.sat)
            return {1'b1, 1'b1, 1'b0, 1'b0, pack_field(f, sign, emax, '1)};
          if (fmt_is_ieee(f))
            w = pack_field(f, sign, emax + 15'sd1, '0);  // infinity
          else
            w = enc_res_w(f);
          return {1'b1, 1'b1, 1'b0, 1'b0, w};
        end
      end
    end
    // pack_field applies the non-IEEE exponent-field +1 convention
    w = pack_field(f, sign, exp, kf);
    out = {inx, 1'b0, 1'b0, 1'b0, w};
    return out;
  endfunction

  // ================================================================ int helpers
  // round (2^MW + frac) * 2^(sh-MW) to a 64-bit integer per RMS.
  // returns {overflow, inexact, n[63:0]}
  function automatic logic [65:0] fp_shift_round_int(
      input logic [MW-1:0] frac, input logic signed [15:0] sh,
      input logic [2:0] rms, input logic sgn);
    logic [65:0] out;
    logic [63:0] n;
    logic over, inx, up;
    logic [MW:0] sig;
    int unsigned d;
    logic guard, rest;
    sig = 63'(frac);
    over = 1'b0;
    inx = 1'b0;
    up = 1'b0;
    n = '0;
    if (32'(sh) >= MW - 1) begin
      // integer (or larger): n = sig << (sh - (MW-1)); sig already
      // carries the implicit 1 at bit MW-1. The value is 1.f x 2^sh, so
      // any sh >= 63 overflows the 64-bit integer window -- the shifted-
      // out leading one cannot be seen in n alone (n[63] only catches
      // sh == 63).
      if (32'(sh) >= 63) begin
        n = '1;
        over = 1'b1;
        inx = 1'b0;                           // exact value, just too big
      end else begin
        n = 64'(sig) << (32'(sh) - 32'(MW) + 1);
        // value 2^63 or beyond: integer overflow (result saturates)
        if (n[63]) over = 1'b1;
      end
    end else begin
      d = 32'(MW) - 1 - 32'(sh);   // >= 0
      n = 64'(sig) >> d;
      if (d >= 64) begin
        // value below 2^-64: every bit including the guard is shifted
        // out (bit-selects sig[d-1] would read out of range); the
        // rounding modes that round a nonzero magnitude away from zero
        // still increment
        n = '0;
        guard = 1'b0;
        rest = |sig;
        inx = 1'b1;
        up = rms_up(rms, sgn, guard, rest, 1'b0);
        if (up) n = n + 1'b1;
      end else if (d == 0) begin
        inx = 1'b0;
      end else begin
        guard = sig[d-1];
        rest = (d > 1) ? (|(sig & ((1 << (d - 1)) - 1))) : 1'b0;
        inx = guard | rest;
        up = rms_up(rms, sgn, guard, rest, n[0]);
        if (up && n != '1) n = n + 1'b1;
      end
    end
`ifdef ALUDBG
    $display("SRI sig=%h sh=%0d d=%0d n=%h over=%b inx=%b", sig, sh, d, n,
             over, inx);
`endif
    out = {over, inx, n};
    return out;
  endfunction

  // integer -> FP (CO 00110/00111 int). scale adds to the exponent
  // (radix-2; caller pre-multiplies by 4 for IBM).
  function automatic fpout_t int_to_fp_core(input logic signed [63:0] iv,
                                            input logic signed [14:0] scale,
                                            input modealu_t malu,
                                            input instr_t inst);
    fpout_t o;
    fmt_e f;
    logic [67:0] enc;
    wres_t v;
    logic sign;
    logic [127:0] m;
    // the result precision is RPR: single -> 32-bit FP operand (high
    // half), double -> 64-bit FP operand
    f = fmt_for(malu.pff, inst.rpr);
    o.word = '0;
    o.fv = '0;
    if (iv == 0) begin
      enc = enc_zero(f, 1'b0);
      o.word = enc[63:0];
      o.fv[11] = 1'b1;
      o.fv[12] = enc[63];
      return o;
    end
    sign = iv[63];
    m = sign ? 128'(-64'(iv)) : 128'(iv);
    v = norm_wide(sign, 15'sd127 + scale, m, 1'b0);
`ifdef ALUDBG
    $display("ITFP iv=%0d scale=%0d f=%0d v.exp=%0d rms=%0d",
             iv, scale, f, v.exp, malu.rms);
`endif
    enc = encode_w(v, f, malu.rms, malu, 1'b0);
    o.word = enc[63:0];
    o.fv[12] = enc[63];               // S: the sign of the result word
    o.fv[10] = enc[67];
    o.fv[9] = enc[65];
    o.fv[8] = enc[66];
    o.fv[11] = o.fv[11] | enc[64];
    // a DEC overflow delivers a reserved operand: R is raised with V
    o.fv[7] = fmt_is_dec(f) & enc[66];
    return o;
  endfunction

  // FP -> integer (CO 00110/00111 fp). scale is a base-2 exponent addend.
  function automatic fpout_t fp_to_int_core(input op_t t, input fmt_e sf,
                                            input logic signed [14:0] scale,
                                            input modealu_t malu,
                                            input instr_t inst);
    fpout_t o;
    logic sign;
    logic [65:0] ir;
    logic [63:0] n, lim;
    logic signed [15:0] sh;
    o.word = '0;
    o.fv = '0;
    if (t.kind == K_NANQ || t.kind == K_NANS || t.kind == K_RES ||
        t.kind == K_INF) begin
      // unsuitable operands (status: I = input operands unsuitable,
      // R = reserved operand appeared): I is reported by the IEEE and
      // DEC rows, R by a NaN or reserved operand; the delivered result
      // is zero (Z)
      o.fv[6] = ~fmt_is_ibm(sf);
      o.fv[7] = (t.kind == K_NANQ || t.kind == K_NANS || t.kind == K_RES);
      o.fv[11] = 1'b1;
      return o;
    end
    if (t.kind == K_ZERO) begin
      o.fv[11] = 1'b1;
      return o;
    end
    sign = t.sign;
    // exp and scale are both base-2 scientific (IBM callers pre-scale
    // the Q exponent by 4)
    sh = 16'(t.exp) + 16'(scale);
    ir = fp_shift_round_int(t.frac, sh, malu.rms, sign);
    n = ir[63:0];
    o.fv[10] = ir[64];          // X
    o.fv[12] = sign;            // S (sign of the value, even for -0)
    o.fv[11] = (n == 0);        // Z
    lim = inst.rpr ? 64'h0000_0000_8000_0000 : 64'h8000_0000_0000_0000;
    if (ir[65] || (inst.rpr && n >= 64'h0000_0000_8000_0000)) begin
      o.fv[8] = 1'b1;           // V
      n = sign ? lim : (lim - 1'b1);
    end else begin
      n = sign ? -64'(n) : n;
    end
    // a single integer result occupies the low half sign-extended (the
    // reference model delivers the two's-complement value across the
    // full register word)
    o.word = inst.rpr ? {{32{n[31]}}, n[31:0]} : n;
`ifdef ALUDBG
    $display("FTOI t.kind=%0d t.exp=%0d sh=%0d ir=%04h n=%0h fv=%03h",
             t.kind, t.exp, sh, ir, n, o.fv);
`endif
    return o;
  endfunction

  // Round T to Integral Value: exact integer per RMS, re-encoded as FP
  function automatic fpout_t fp_round_integral(input op_t t, input fmt_e f,
                                               input modealu_t malu,
                                               input instr_t inst);
    fpout_t o;
    logic [65:0] ir;
    logic [63:0] n;
    wres_t v;
    logic [67:0] enc;
    logic signed [15:0] sh;
    o.word = '0;
    o.fv = '0;
    if (t.kind != K_NUM) begin
      // specials pass through with the encode conventions of the format
      if (t.kind == K_INF) begin
        if (fmt_is_ieee(f)) enc = enc_inf(f, t.sign);
        else if (fmt_is_dec(f)) enc = enc_res(f);
        else enc = enc_zero(f, t.sign);
        o.word = enc[63:0];
        o.fv[12] = fmt_is_ieee(f) ? t.sign : 1'b0;
        o.fv[7] = fmt_is_dec(f);
        return o;
      end
      if (t.kind == K_ZERO) begin
        enc = enc_zero(f, t.sign);
        o.word = enc[63:0];
        o.fv[11] = 1'b1;
        // S reports the delivered word: only IEEE keeps a zero's sign
        o.fv[12] = t.sign & fmt_is_ieee(f);
        return o;
      end
      // NaN / reserved: R always, I for a signaling NaN, payload kept
      if (fmt_is_ieee(f)) begin
        o.word = enc_nan_w(t, f);
        o.fv[12] = enc_nan_s(t, f);
      end else if (fmt_is_dec(f)) begin
        o.word = enc_res_w(f);
        o.fv[12] = enc_res_s(f);
      end else begin
        o.word = 64'b0;
        o.fv[12] = 1'b0;
      end
      o.fv[7] = 1'b1;
      o.fv[6] = (t.kind == K_NANS);
      return o;
    end
    sh = 16'(t.exp);
    ir = fp_shift_round_int(t.frac, sh, malu.rms, t.sign);
`ifdef ALUDBG
    $display("RND t.kind=%0d t.exp=%0d t.frac=%h sh=%0d ir=%h f=%0d", t.kind, t.exp, t.frac, sh, ir, f);
`endif
    if (ir[65]) begin
      // |T| >= 2^63: every such value is already an integer, so the
      // rounded value is T itself -- re-encode the operand unchanged
      v = to_wres(t);
      o.fv[10] = ir[64];
    end else begin
      n = ir[63:0];
      if (n == 0) begin
        enc = enc_zero(f, t.sign);
        o.word = enc[63:0];
        o.fv[12] = enc[63];
        o.fv[11] = 1'b1;
        o.fv[10] = ir[64];
        return o;
      end
      // re-encode the rounded integer n as FP
      v = norm_wide(t.sign, 15'sd127, 128'(n), 1'b0);
      o.fv[10] = ir[64];
    end
    enc = encode_w(v, f, malu.rms, malu, 1'b0);
    o.word = enc[63:0];
    o.fv[12] = enc[63];
    o.fv[9] = enc[65];
    o.fv[8] = enc[66];
    o.fv[11] = o.fv[11] | enc[64];
    return o;
  endfunction

  // Reciprocal Seed of P: accurate sign, fully-accurate exponent,
  // mantissa of one place (1.0) — assumption ledger entry.
  function automatic fpout_t fp_recip_seed(input op_t p, input fmt_e fs,
                                           input fmt_e f,
                                           input modealu_t malu,
                                           input instr_t inst);
    fpout_t o;
    wres_t v;
    logic [67:0] enc;
    int unsigned r4, ip, k, sm16, fl2, fpart;
    int signed e4;
    o.word = '0;
    o.fv = '0;
    if (p.kind == K_NANQ || p.kind == K_NANS || p.kind == K_RES) begin
      // unsuitable operand: I, R, payload-keeping NaN (IEEE) / canonical
      // reserved operand (DEC) / true zero (IBM)
      o.word = enc_special_w(p, f);
      o.fv[12] = enc_special_s(p, f);
      o.fv[7] = 1'b1;
      o.fv[6] = (p.kind == K_NANS);
      return o;
    end
    if (p.kind == K_ZERO) begin
      // a zero operand is unsuitable (I): IEEE delivers an infinity of
      // the operand's sign, DEC a reserved operand (R additionally),
      // IBM a true zero; the flags carry I (R for DEC) -- no Z
      if (fmt_is_ieee(f)) begin
        o.word = enc_inf_w(f, p.sign);
        o.fv[12] = p.sign;
      end else if (fmt_is_dec(f)) begin
        o.word = enc_res_w(f);
        o.fv[12] = enc_res_s(f);
        o.fv[7] = 1'b1;
      end else begin
        o.word = 64'b0;
        o.fv[12] = 1'b0;
        o.fv[11] = 1'b1;                    // IBM delivers a true zero: Z
      end
      o.fv[6] = 1'b1;
      return o;
    end
    if (p.kind == K_INF) begin
      enc = enc_zero(f, p.sign);
      o.word = enc[63:0];
      o.fv[11] = 1'b1;
      o.fv[12] = enc[63];
      return o;
    end
    v.kind = K_NUM;
    v.sign = p.sign;
    if (fmt_is_ibm(f)) begin
      // hex-format seed: with P = m x 16^E (m in [1,16), E the hex
      // exponent), the seed is s x 16^(-E-1), s = 16//ceil(m), so that
      // seed x P lies in (0, 1] (the Newton-Raphson range). The decoded
      // binary exponent e = 4E + d (d = e & 3) and m = sig x 2^d with
      // sig the [1,2) significand (leading one at MW-1).
      r4 = 32'(p.exp) & 32'd3;
      ip = int'(p.frac >> (MW - 1 - r4));
      k = ((p.frac & ((62'd1 << (MW - 1 - r4)) - 1)) == '0) ? ip : ip + 1;
      sm16 = 16 / k;                       // 1..16
      fl2 = sm16 >= 16 ? 4 : sm16 >= 8 ? 3 : sm16 >= 4 ? 2 :
            sm16 >= 2 ? 1 : 0;
      e4 = int'(p.exp) >>> 2;              // floor(p.exp / 4) = hex exponent
      v.exp = 15'(-4 * (e4 + 1) + int'(fl2));
      fpart = sm16 - (32'd1 << fl2);       // seed fraction below 1.0
      v.frac = (FW'(1) << (FW - 1)) |
               ((FW'(fpart)) << (FW - 1 - fl2));
    end else begin
      // binary seed: 2^(-E) with E the stored unbiased exponent (emin
      // for an IEEE denormal, whose mantissa is kept unnormalized --
      // assumption ledger: the same stored-exponent convention the
      // scale operations use for Q)
      v.exp = p.den ? (15'(fmt_bias(fs)) - 15'sd1) : -15'(p.exp);
      // seed mantissa = 1.0 with the explicit leading one (the denormal
      // encode path shifts actual bits, unlike the normal path whose
      // implicit one is implied by the zero fraction field)
      v.frac = FW'(1) << (FW - 1);
    end
    v.sticky = 1'b0;
    enc = encode_w(v, f, malu.rms, malu, 1'b0);
    o.word = enc[63:0];
    // S from the delivered word: a DEC overflow delivers a reserved
    // operand (s=1) even when the operand is positive
    o.fv[12] = enc[63];
    o.fv[10] = enc[67];
    o.fv[9] = enc[65];
    o.fv[8] = enc[66];
    o.fv[11] = o.fv[11] | enc[64];
    return o;
  endfunction

  // format conversion
  function automatic fpout_t fp_convert(input op_t v, input fmt_e src,
                                        input fmt_e dst,
                                        input modealu_t malu,
                                        input instr_t inst);
    fpout_t o;
    wres_t w;
    logic [67:0] enc;
    o.word = '0;
    o.fv = '0;
    if (v.kind == K_NANQ || v.kind == K_NANS) begin
      // quiet NaN keeping the payload and sign (IEEE), canonical
      // reserved operand (DEC), true zero with no flags (IBM); R always,
      // I only for a signaling NaN source
      o.word = enc_special_w(v, dst);
      o.fv[12] = enc_special_s(v, dst);
      o.fv[7] = fmt_is_ieee(dst) || fmt_is_dec(dst);
      o.fv[6] = (v.kind == K_NANS);
      return o;
    end
    if (v.kind == K_RES) begin
      // reserved operand in: quiet NaN of the operand's sign (IEEE),
      // canonical reserved operand (DEC), true zero (IBM); R, no I
      o.word = enc_special_w(v, dst);
      o.fv[12] = enc_special_s(v, dst);
      o.fv[7] = fmt_is_ieee(dst) || fmt_is_dec(dst);
      return o;
    end
    if (v.kind == K_INF) begin
      if (fmt_is_ieee(dst)) begin
        o.word = enc_inf_w(dst, v.sign);
        o.fv[12] = enc_inf_s(dst, v.sign);
      end else if (fmt_is_dec(dst)) begin
        // DEC has no infinity: overflow -> reserved operand (R, V, X);
        // S reports the delivered reserved word (s=1)
        o.word = enc_res_w(dst);
        o.fv[12] = enc_res_s(dst);
        o.fv[7] = 1'b1;
        o.fv[8] = 1'b1;
        o.fv[10] = 1'b1;
      end else begin
        // IBM overflow: true zero (V, X)
        o.fv[8] = 1'b1;
        o.fv[10] = 1'b1;
      end
      return o;
    end
    if (v.kind == K_ZERO) begin
      o.word = enc_zero_w(dst, v.sign);
      o.fv[11] = 1'b1;
      o.fv[12] = v.sign & fmt_is_ieee(dst);
      return o;
    end
    w.kind = K_NUM;
    w.sign = v.sign;
    w.exp = 15'(v.exp);
    w.frac = FW'(v.frac) << (FW - MW);
    w.sticky = 1'b0;
    enc = encode_w(w, dst, malu.rms, malu, 1'b0);
    o.word = enc[63:0];
    // S reports the sign of the delivered word: a DEC overflow delivers
    // a reserved operand (s=1) regardless of the operand's sign
    o.fv[12] = enc[63];
    o.fv[10] = enc[67];
    o.fv[9] = enc[65];
    o.fv[8] = enc[66];
    o.fv[11] = o.fv[11] | enc[64];
    return o;
  endfunction

  // Integer operand sign-change block: a value operation at the
  // operand's own precision (01 negate, 10 absolute, 11 -absolute),
  // re-extended to the internal 64 bits.
  function automatic logic signed [63:0] sign_change_int(
      input logic signed [63:0] v, input logic [1:0] sel,
      input logic single);
    logic signed [63:0] r;
    r = v;
    if (sel == 2'b01) begin
      r = -v;
    end else if (sel == 2'b10) begin
      r = (v < 0) ? -v : v;
    end else if (sel == 2'b11) begin
      r = (v < 0) ? v : -v;
    end
    if (single) r = {{32{r[31]}}, r[31:0]};
    return r;
  endfunction

  // Integer shift length: a two's-complement value in the LSBs of Q
  // (6 bits single, 7 bits double precision).
  function automatic int signed int_shift_len(input logic signed [63:0] q,
                                              input logic single);
    if (single) return int'($signed(q[5:0]));
    return int'($signed(q[6:0]));
  endfunction

  // integer shifts; sh is the two's-complement shift length
  function automatic logic [63:0] int_shift(
      input logic signed [63:0] p, input int signed sh,
      input logic single, input logic arith);
    logic signed [63:0] sv;
    logic [63:0] mask;
    mask = single ? 64'h0000_0000_FFFF_FFFF : {64{1'b1}};
    if (single) begin
      sv = {{32{p[31]}}, p[31:0]};
      // a logical shift moves the zero-extended 32-bit operand
      if (sh >= 0) begin
        return (arith ? 64'(sv >>> sh) : 64'({32'b0, p[31:0]} >> sh)) & mask;
      end
      return 64'({32'b0, p[31:0]} << (-sh)) & mask;
    end
    if (sh >= 0) begin
      return arith ? 64'(p >>> sh) : 64'(p >> sh);
    end
    return 64'(p <<< (-sh));
  endfunction

  // funnel shift: the triple-width P-T-P arrangement logically shifted by
  // the two's-complement shift length (negative = left); the result field
  // is the one initially aligned with T
  function automatic logic [63:0] int_funnel(
      input logic [63:0] p, input logic [63:0] t, input int signed sh,
      input logic single);
    logic [191:0] wide;
    logic [63:0] mask;
    mask = single ? 64'h0000_0000_FFFF_FFFF : {64{1'b1}};
    if (single) wide = {96'b0, p[31:0], t[31:0], p[31:0]};
    else wide = {p, t, p};
    if (sh >= 0) return 64'(wide >> sh) & mask;
    return 64'(wide << (-sh)) & mask;
  endfunction

  // integer multiply result window. MF selects the LSBs or MSBs, shifted
  // left one place when format-adjusted. A 32x32 product leaves the upper
  // half of the window empty for a double result (assumption ledger).
  function automatic logic [63:0] int_mul_select(
      input logic [127:0] prod, input logic [1:0] mf, input logic rpr,
      input logic narrow);
    logic [127:0] v;
    v = mf[0] ? (prod << 1) : prod;
    if (mf[1]) begin
      if (narrow) begin
        if (rpr) return {32'b0, 32'(v >> 32)};
        return 64'b0;
      end
      if (rpr) return {32'b0, 32'(v >> 64)};
      return 64'(v >> 64);
    end
    if (rpr) return {32'b0, v[31:0]};
    return v[63:0];
  endfunction

  // ------------------------------------------------------------ sign blocks
  // Table 6 output sign-change block select
  localparam logic [2:0] SG_KEEP = 3'd0, SG_INVERT = 3'd1, SG_ZERO = 3'd2,
                        SG_ONE = 3'd3, SG_SIGNP = 3'd4, SG_SIGNT = 3'd5;

  // IN11/IN10 are the SIQ bits and IN7/IN6 the SIF bits. The SIQ path
  // (SIGN(P') for 10, SIGN(T') for 11) is wired only to the F=P, Maximum
  // and Minimum base operations; every other base operation is
  // controlled by SIF alone (00 keep, 01 invert, 10 zero, 11 one).
  function automatic logic [2:0] sign_block_select(input logic [4:0] co,
                                                   input logic [1:0] siq,
                                                   input logic [1:0] sif);
    if ((co == 5'd0 || co == 5'd4 || co == 5'd5) && siq[1]) begin
      return siq[0] ? SG_SIGNT : SG_SIGNP;
    end
    return {1'b0, sif};
  endfunction

  // ================================================================ flags
  // Table 11. fv bit map: [12]=S [11]=Z [10]=X [9]=U [8]=V [7]=R
  // [6]=I [5]=C [4]=W [3]='=' [2]='>' [1]='<' [0]='#'
  localparam logic [3:0] FL_NONE = 4'd0, FL_S = 4'd1, FL_Z = 4'd2,
                        FL_X = 4'd3, FL_U = 4'd4, FL_V = 4'd5,
                        FL_R = 4'd6, FL_I = 4'd7, FL_C = 4'd8,
                        FL_W = 4'd9, FL_EQ = 4'd10, FL_GT = 4'd11,
                        FL_LT = 4'd12, FL_UN = 4'd13;

  // Table 11 rows: the letter occupying F6..F0 for {format family, CO}.
  // FL_NONE is an unused position ("unused flags assume the Low state").
  // The flag word and the status-report vector both derive from this one
  // table, so the status report carries exactly the row's exception
  // letters.
  function automatic logic [27:0] flag_row(input logic [6:0] famco);
    logic [27:0] r;
    case (famco)
      // IEEE
      7'b00_00000, 7'b00_00001, 7'b00_00010, 7'b00_01000,
      7'b00_01011, 7'b00_01100:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_I};
      7'b00_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_UN, FL_R, FL_I};
      7'b00_00100, 7'b00_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_R, FL_I};
      7'b00_00110, 7'b00_00111, 7'b00_01001:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_R, FL_I};
      7'b00_01010:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_R, FL_I};
      // DEC D / DEC G
      7'b01_00000, 7'b01_00001, 7'b01_00010, 7'b01_01000:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_NONE};
      7'b01_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_UN, FL_R, FL_NONE};
      7'b01_00100, 7'b01_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_R, FL_NONE};
      7'b01_00110, 7'b01_00111:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_R, FL_I};
      7'b01_01001:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_R, FL_NONE};
      7'b01_01010:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_R, FL_I};
      7'b01_01011, 7'b01_01100:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_I};
      // IBM
      7'b10_00000, 7'b10_00110, 7'b10_00111, 7'b10_01001:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_NONE, FL_NONE};
      7'b10_00001, 7'b10_00010, 7'b10_01000:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_NONE, FL_NONE};
      7'b10_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_NONE, FL_NONE, FL_NONE};
      7'b10_00100, 7'b10_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_NONE, FL_NONE};
      7'b10_01010:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_V, FL_NONE, FL_I};
      7'b10_01011:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_NONE};
      7'b10_01100:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_I};
      // integer / MOVE P
      7'b11_00000, 7'b11_00010:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_V, FL_NONE, FL_NONE};
      7'b11_00001:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_V, FL_NONE, FL_C};
      7'b11_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_V, FL_NONE, FL_C};
      7'b11_00100, 7'b11_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_NONE, FL_NONE};
      7'b11_00110:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_NONE, FL_NONE, FL_NONE};
      7'b11_00111:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_NONE};
      7'b11_10000, 7'b11_10001, 7'b11_10010, 7'b11_10011, 7'b11_10101:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_NONE, FL_NONE, FL_NONE};
      7'b11_10100:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_V, FL_NONE, FL_NONE};
      7'b11_11000:
        r = {FL_S, FL_NONE, FL_NONE, FL_NONE, FL_NONE, FL_NONE, FL_NONE};
      default: r = '0;
    endcase
    return r;
  endfunction

  function automatic logic [6:0] flag_place(input logic [1:0] fam,
                                            input logic [4:0] co,
                                            input logic [12:0] fv);
    logic [27:0] row;
    logic [3:0] l;
    logic [6:0] o;
    row = flag_row({fam, co});
    o = '0;
    for (int p = 0; p < 7; p++) begin
      l = row[p*4 +: 4];
      case (l)
        FL_S:   o[p] = fv[12];
        FL_Z:   o[p] = fv[11];
        FL_X:   o[p] = fv[10];
        FL_U:   o[p] = fv[9];
        FL_V:   o[p] = fv[8];
        FL_R:   o[p] = fv[7];
        FL_I:   o[p] = fv[6];
        FL_C:   o[p] = fv[5];
        FL_W:   o[p] = fv[4];
        FL_EQ:  o[p] = fv[3];
        FL_GT:  o[p] = fv[2];
        FL_LT:  o[p] = fv[1];
        FL_UN:  o[p] = fv[0];
        default: ;
      endcase
    end
    return o;
  endfunction

  // status-report vector {Z,X,U,V,R,I}: the row's exception letters read
  // from the placed flag word
  function automatic logic [5:0] exc_of_flags(input logic [6:0] famco,
                                              input logic [6:0] fl);
    logic [27:0] row;
    logic [3:0] l;
    logic [5:0] o;
    row = flag_row(famco);
    o = '0;
    for (int p = 0; p < 7; p++) begin
      l = row[p*4 +: 4];
      if (fl[p]) begin
        case (l)
          FL_Z: o[5] = 1'b1;
          FL_X: o[4] = 1'b1;
          FL_U: o[3] = 1'b1;
          FL_V: o[2] = 1'b1;
          FL_R: o[1] = 1'b1;
          FL_I: o[0] = 1'b1;
          default: ;
        endcase
      end
    end
    return o;
  endfunction

  // ================================================================ main
  op_t P, Q, T, P2, Q2, T2;
  op_t neg_p, neg_t;     // Max/Min core negations
  fmt_e fmt_res, fmt_p, fmt_q, fmt_t, fmt_pd, fmt_d;
  logic [1:0] fam;
  logic [12:0] fv;
  logic [63:0] tw_eff;
  logic tp_eff;
  logic signed [63:0] iP, iQ, iT;
  logic signed [63:0] iP2, iT2;      // after the integer sign-change blocks
  logic [127:0] prod;
  logic [63:0] ires;
  logic signed [65:0] isum;
  logic [64:0] usum;
  logic int_carry, int_over;
  logic ires_single;
  wres_t wa, wm;
  fpout_t fo;
  logic [67:0] enc;
  logic cmp_eq, cmp_gt, cmp_lt, cmp_un;
  logic pick_t;
  op_t qd;
  logic signed [14:0] qexp;
  fmt_e srcf;
  op_t cvt;
  logic sgn_inf;

  always_comb begin
    res.word = '0;
    res.single = instr.rpr;
    res.flags = '0;
    fv = '0;
    iP = '0; iQ = '0; iT = '0;
    prod = '0; ires = '0; isum = '0;
    iP2 = '0; iT2 = '0; usum = '0; ires_single = 1'b0;
    int_carry = 1'b0; int_over = 1'b0;
    wa.kind = K_ZERO; wa.sign = 1'b0; wa.exp = '0; wa.ef = '0;
    wa.frac = '0; wa.sticky = 1'b0;
    wm = wa;
    fo.word = '0; fo.fv = '0;
    enc = '0;
    cmp_eq = 1'b0; cmp_gt = 1'b0; cmp_lt = 1'b0; cmp_un = 1'b0;
    pick_t = 1'b0;
    qd.kind = K_ZERO; qd.sign = 1'b0; qd.den = 1'b0; qd.exp = '0;
    qd.ef = '0; qd.frac = '0;
    qexp = '0; srcf = fmt_for(mode_i.pff, 1'b0); cvt.kind = K_ZERO;
    cvt.sign = 1'b0; cvt.den = 1'b0; cvt.exp = '0; cvt.frac = '0;
    sgn_inf = 1'b0;
    P = qd; Q = qd; T = qd; P2 = qd; Q2 = qd; T2 = qd;

    tw_eff = t_ov_valid ? t_ov_word : tw;
    tp_eff = t_ov_valid ? t_ov_prec : tp;

    fmt_res = fmt_for(mode_i.pff, instr.rpr);
    fmt_p = fmt_for(mode_i.pff, pp);
    fmt_q = fmt_for(mode_i.pff, qp);
    fmt_t = fmt_for(mode_i.pff, tp_eff);
    if (instr.co == 5'b01100) fmt_t = fmt_for(mode_i.aff, tp_eff);
    fmt_pd = fmt_for(mode_i.pff, 1'b0);
    // delivered format: CO 01011 (Convert T to the Alternate Format)
    // delivers in the AFF destination, everything else in fmt_res
    fmt_d = (instr.co == 5'b01011) ? fmt_for(mode_i.aff, instr.rpr)
                                   : fmt_res;

    fam = instr.if_int ? 2'd3 :
          fmt_is_ieee(fmt_d) ? 2'd0 :
          fmt_is_dec(fmt_d) ? 2'd1 : 2'd2;

    if (instr.co == 5'b11000) begin
      // MOVE P: the 64-bit operand passes unchanged; no sign-change block
      // and no exceptions
      res.word = pw;
      res.single = pp;
      fv[12] = pw[63];
      res.flags = flag_place(2'd3, instr.co, fv);
      res.exc = exc_place(2'd3, instr.co, fv);
    end else if (instr.if_int) begin
      // Integer base operations. An operand passes its sign-change block
      // only where Table 10 does not mark the field Don't-care; for
      // integers the block is a value operation (01 negate, 10 absolute,
      // 11 -absolute) at the operand's own precision.
      iP = decode_int(pw, pp);
      iQ = decode_int(qw, qp);
      iT = decode_int(tw_eff, tp_eff);
      // Table 9/10: the P block is a value operation for F=P, F=P+T,
      // Compare, Max and Min; the T block for F=P+T, Compare, Max and
      // Min (F=P's T field is Don't-care and passes raw)
      if (instr.co == 5'b00000 || instr.co == 5'b00001 ||
          instr.co == 5'b00011 || instr.co == 5'b00100 ||
          instr.co == 5'b00101) begin
        iP2 = sign_change_int(iP, instr.sip, pp);
      end else begin
        iP2 = iP;
      end
      if (instr.co == 5'b00001 || instr.co == 5'b00011 ||
          instr.co == 5'b00100 || instr.co == 5'b00101) begin
        iT2 = sign_change_int(iT, instr.sit, tp_eff);
      end else begin
        iT2 = iT;
      end
      int_carry = 1'b0;
      int_over = 1'b0;
      ires = '0;
      cmp_eq = 1'b0; cmp_gt = 1'b0; cmp_lt = 1'b0;
      ires_single = instr.rpr;
      case (instr.co)
        5'b00000: ires = 64'(iP2);
        5'b00001, 5'b00011: begin
          // F = P + T -- and, with T' negated, the subtraction of a
          // comparison. Carry-out and overflow pertain to the result
          // precision; S is the sign of the internal 64-bit sum.
          isum = 66'(iP2) + 66'(iT2);
          ires = 64'(isum);
          if (instr.rpr) begin
            usum = 65'({1'b0, iP2[31:0]}) + 65'({1'b0, iT2[31:0]});
            int_carry = usum[32];
            int_over = (isum != 66'($signed(ires[31:0])));
          end else begin
            usum = 65'({1'b0, iP2}) + 65'({1'b0, iT2});
            int_carry = usum[64];
            int_over = (isum != 66'($signed(ires)));
          end
          if (instr.co == 5'b00011) begin
            cmp_eq = (iP == iT);
            cmp_gt = (iP > iT);
            cmp_lt = (iP < iT);
          end
        end
        5'b00010: begin
          // 32x32 when both operands are single, else 64x64; MS selects
          // two's complement or unsigned operands, MF the product window
          if (mode_i.ms) begin
            prod = 128'(iP) * 128'(iQ);
          end else begin
            prod = 128'(pp ? 64'(pw[31:0]) : 64'(pw)) *
                   128'(qp ? 64'(qw[31:0]) : 64'(qw));
          end
          ires = int_mul_select(prod, mode_i.mf, instr.rpr, pp && qp);
          fv[12] = instr.rpr ? ires[31] : ires[63];
        end
        5'b00100: begin
          // Table 9 feeds Max as (P', -T'): report the greater of P' and
          // -T'; W is High when the T operand is reported
          pick_t = (-66'(iT2) > 66'(iP2));
          ires = pick_t ? 64'(-66'(iT2)) : 64'(iP2);
          fv[4] = pick_t;
        end
        5'b00101: begin
          // Min arrives as (-P', T'): report the lesser of -P' and T'
          pick_t = (66'(iT2) < -66'(iP2));
          ires = pick_t ? 64'(iT2) : 64'(-66'(iP2));
          fv[4] = pick_t;
        end
        5'b00110: begin
          fo = int_to_fp_core(iT, 15'sd0, mode_i, instr);
          res.word = fo.word;
          res.single = instr.rpr;
          res.flags = flag_place(fam, instr.co, fo.fv);
          res.exc = exc_place(fam, instr.co, fo.fv);
        end
        5'b00111: begin
          // Q is a floating-point operand in PFF format at its own
          // precision. Its unbiased exponent scales the conversion: hex
          // digits for IBM (the sub-hex-digit remainder dropped -- the
          // datasheet scales by a power of 16), the base-2 scientific
          // exponent for IEEE and DEC
          qd = decode_op(fmt_q, qw);
          // the scale factor is Q's stored unbiased exponent: emin for an
          // IEEE denormal, the normalized exponent otherwise (a hex
          // exponent for IBM, re-expressed in base 2 for the core)
          qexp = (qd.kind != K_NUM) ? 15'sd0 :
                 (qd.den ? 15'(13'sd1 - fmt_bias(fmt_q)) :
                  (fmt_is_ibm(fmt_q) ? ((15'(qd.exp) >>> 2) <<< 2)
                                     : 15'(qd.exp)));
`ifdef ALUDBG
          $display("ISC qd.kind=%0d qd.exp=%0d fmt_q=%0d qexp=%0d iT=%0d",
                   qd.kind, qd.exp, fmt_q, qexp, iT);
`endif
          fo = int_to_fp_core(iT, qexp, mode_i, instr);
          res.word = fo.word;
          res.single = instr.rpr;
          res.flags = flag_place(fam, instr.co, fo.fv);
          res.exc = exc_place(fam, instr.co, fo.fv);
        end
        5'b10000: ires = 64'(iP) | 64'(iT);
        5'b10001: ires = 64'(iP) & 64'(iT);
        5'b10010: ires = 64'(iP) ^ 64'(iT);
        5'b10011, 5'b10100: begin
          // not performable in mixed precision: the shift length is a
          // two's-complement value in the LSBs of Q and the result takes
          // the precision of P
          ires_single = pp;
          ires = int_shift(iP, int_shift_len(iQ, pp), pp,
                           instr.co == 5'b10100);
          fv[12] = pp ? ires[31] : ires[63];
        end
        5'b10101: begin
          ires_single = pp;
          ires = int_funnel(64'(iP), 64'(iT), int_shift_len(iQ, pp), pp);
          fv[12] = pp ? ires[31] : ires[63];
        end
        default: ires = '0;
      endcase
      if (instr.co != 5'b00110 && instr.co != 5'b00111) begin
        // output sign-change block (Table 6) on F=P, F=P+T, Max and Min
        if (instr.co == 5'b00000 || instr.co == 5'b00001 ||
            instr.co == 5'b00100 || instr.co == 5'b00101) begin
          if (instr.co == 5'b00001) begin
            // the block acts on the unbounded sum: a 64-bit wrap loses
            // the magnitude and sign of an overflowed result
            case (sign_block_select(instr.co, instr.siq, instr.sif))
              SG_INVERT: isum = -isum;
              SG_ZERO:   isum = isum[65] ? -isum : isum;
              SG_ONE:    isum = isum[65] ? isum : -isum;
              default: ;
            endcase
            ires = 64'(isum);
          end else begin
            case (sign_block_select(instr.co, instr.siq, instr.sif))
              SG_INVERT: ires = 64'(-64'(ires));
              SG_ZERO:   ires = ires[63] ? 64'(-64'(ires)) : ires;
              SG_ONE:    ires = ires[63] ? ires : 64'(-64'(ires));
              SG_SIGNP:  ires = (iP2[63] == ires[63]) ? ires
                                     : 64'(-64'(ires));
              SG_SIGNT:  ires = (iT2[63] == ires[63]) ? ires
                                     : 64'(-64'(ires));
              default: ;
            endcase
          end
        end
        if (instr.co == 5'b00001 || instr.co == 5'b00011) begin
          fv[5] = int_carry;
          fv[8] = int_over;
        end
        if (instr.co == 5'b00011) begin
          fv[3] = cmp_eq;
          fv[2] = cmp_gt;
          fv[1] = cmp_lt;
        end
        // multiply and the shifts take S from their result field; F=P+T
        // takes S from the unbounded blocked sum (bit 63 of a 66-bit
        // two's-complement value is the true result sign)
        if (instr.co != 5'b00010 && instr.co != 5'b10011 &&
            instr.co != 5'b10100 && instr.co != 5'b10101) begin
          fv[12] = (instr.co == 5'b00001) ? isum[63] : ires[63];
        end
        fv[11] = ires_single ? (ires[31:0] == 32'b0) : (ires == 64'b0);
        res.single = ires_single;
        if (ires_single) res.word = 64'(ires[31:0]);
        else res.word = ires;
        res.flags = flag_place(fam, instr.co, fv);
        res.exc = exc_place(fam, instr.co, fv);
      end
    end else begin
      P = decode_op(fmt_p, pw);
      Q = decode_op(fmt_q, qw);
      T = decode_op(fmt_t, tw_eff);
      // Table 10 input sign-change blocks: a Don't-care field never
      // reaches the datapath, so its operand passes raw (this also
      // fixes the SIGN(T') source of the Table 6 output block for
      // operations whose T is X, e.g. F' = P)
      P2 = (instr.co == 5'b00110 || instr.co == 5'b00111 ||
            instr.co == 5'b01001 || instr.co == 5'b01011 ||
            instr.co == 5'b01100)
             ? P : sign_change_fp(P, instr.sip);
      Q2 = (instr.co == 5'b00000 || instr.co == 5'b00001 ||
            instr.co == 5'b00011 || instr.co == 5'b00110 ||
            instr.co == 5'b00111 || instr.co == 5'b01001 ||
            instr.co == 5'b01010 || instr.co == 5'b01011 ||
            instr.co == 5'b01100)
             ? Q : sign_change_fp(Q, instr.siq);
      T2 = (instr.co == 5'b00000 || instr.co == 5'b00010 ||
            instr.co == 5'b00110 || instr.co == 5'b00111 ||
            instr.co == 5'b01001 || instr.co == 5'b01010 ||
            instr.co == 5'b01011 || instr.co == 5'b01100)
             ? T : sign_change_fp(T, instr.sit);
      cmp_eq = 1'b0; cmp_gt = 1'b0; cmp_lt = 1'b0; cmp_un = 1'b0;
      fo.word = '0;
      fo.fv = '0;

      case (instr.co)
        5'b00000: begin
          if (P2.kind == K_NANQ || P2.kind == K_NANS ||
              P2.kind == K_INF || P2.kind == K_RES) begin
            enc = enc_special(P2, fmt_res);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            fo.fv[7] = 1'b1;                  // R: reserved operand in/out
            fo.fv[6] = (P2.kind == K_NANS);   // I for a signaling NaN
          end else begin
            enc = encode_w(to_wres(P2), fmt_res, mode_i.rms, mode_i, 1'b0);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            fo.fv[10] = enc[67];
            fo.fv[9] = enc[65];
            fo.fv[8] = enc[66];
            fo.fv[11] = fo.fv[11] | enc[64];
          end
        end
        5'b00001, 5'b01000: begin
          // F' = P'+T' and F' = (P'xQ')+T'. Only the operands the
          // operation uses can make it unsuitable (Table 9 Don't-care
          // fields never reach the datapath): the add reads P and T, the
          // MAC reads P, Q and T. A NaN / reserved operand delivers the
          // quieted operand (IEEE) / canonical reserved operand (DEC) /
          // true zero (IBM) with R; I only for a signaling NaN.
          if ((instr.co == 5'b00001 &&
               (P2.kind == K_NANQ || P2.kind == K_NANS ||
                T2.kind == K_NANQ || T2.kind == K_NANS ||
                P2.kind == K_RES || T2.kind == K_RES)) ||
              (instr.co == 5'b01000 &&
               (P2.kind == K_NANQ || P2.kind == K_NANS ||
                T2.kind == K_NANQ || T2.kind == K_NANS ||
                Q2.kind == K_NANQ || Q2.kind == K_NANS ||
                P2.kind == K_RES || T2.kind == K_RES ||
                Q2.kind == K_RES))) begin
            enc = enc_special((instr.co == 5'b00001)
                                ? first_sp(P2, T2, T2)
                                : first_sp(P2, Q2, T2), fmt_res);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            fo.fv[7] = 1'b1;
            fo.fv[6] = (instr.co == 5'b00001)
                         ? any_snan(P2, T2, T2) : any_snan(P2, Q2, T2);
          end else if (instr.co == 5'b01000 &&
                       (P2.kind == K_INF || Q2.kind == K_INF)) begin
            // MAC multiply part with an infinite factor (T has no
            // infinity here: a special T was caught above). 0 x inf is
            // invalid; otherwise the product is an infinity of the
            // product sign and adding the finite T keeps it infinite
            if (P2.kind == K_INF && Q2.kind == K_ZERO ||
                Q2.kind == K_INF && P2.kind == K_ZERO) begin
              // 0 x inf: invalid (I+R from the multiply), but the exact
              // sum then re-reserves over [prod, T] and its I rule (a
              // signaling NaN among the operands) clears the I
              fo.word = enc_qnan_w(fmt_res, 1'b0);
              fo.fv[7] = 1'b1;
            end else if ((P2.kind == K_INF && Q2.kind == K_NUM) ||
                         (Q2.kind == K_INF && P2.kind == K_NUM)) begin
              // inf x finite nonzero: unsuitable operands -- the first
              // special is delivered with R; the re-reserved sum's I
              // rule sees only the quieted operand, so no I
              enc = enc_special(first_sp(P2, Q2, P2), fmt_res);
              fo.word = enc[63:0];
              fo.fv[12] = enc[63];
              fo.fv[7] = 1'b1;
            end else begin
              wa.kind = K_INF;
              wa.sign = P2.sign ^ Q2.sign;
              wa.exp = '0;
              wa.ef = '0;
              wa.frac = '0;
              wa.sticky = 1'b0;
              wa = fp_add_w(wa, to_wres(T2), 1'b0, mode_i.ap,
                            fmt_is_ieee(fmt_res),
                            mode_i.rms == RM_MINUS_INF);
              if (wa.kind == K_NANQ || wa.kind == K_NANS) begin
                // affine +inf + -inf: invalid -- default quiet NaN, I+R
                fo.word = enc_qnan_w(fmt_res, 1'b0);
                fo.fv[7] = 1'b1;
                fo.fv[6] = 1'b1;
              end else begin
                enc = encode_wres(wa, fmt_res, mode_i.rms, mode_i, 1'b1);
                fo.word = enc[63:0];
                fo.fv[12] = enc[63];
                fo.fv[11] = (wa.kind == K_ZERO) | enc[64];
                fo.fv[10] = enc[67];
                fo.fv[9] = enc[65];
                fo.fv[8] = enc[66];
              end
            end
          end else begin
            // core computation; fp_add_w realizes the infinity rules of
            // the addition itself (affine like-sign infinities add,
            // any other infinity pair is invalid)
            if (instr.co == 5'b01000) begin
              wa = fp_mul_w(P2, Q2);
              wa = fp_add_w(wa, to_wres(T2), 1'b0, mode_i.ap,
                            fmt_is_ieee(fmt_res),
                            mode_i.rms == RM_MINUS_INF);
            end else begin
              wa = fp_add_w(to_wres(P2), to_wres(T2), 1'b0, mode_i.ap,
                            fmt_is_ieee(fmt_res),
                            mode_i.rms == RM_MINUS_INF);
            end
            if (wa.kind == K_NANQ || wa.kind == K_NANS) begin
              // inf - inf invalid: default quiet NaN with I and R
              fo.word = enc_qnan_w(fmt_res, 1'b0);
              fo.fv[7] = 1'b1;
              fo.fv[6] = 1'b1;
            end else begin
              enc = encode_wres(wa, fmt_res, mode_i.rms, mode_i, 1'b1);
              fo.word = enc[63:0];
              fo.fv[12] = enc[63];
              fo.fv[11] = (wa.kind == K_ZERO) | enc[64];
              fo.fv[10] = enc[67];
              fo.fv[9] = enc[65];
              fo.fv[8] = enc[66];
            end
          end
        end
        5'b00010: begin
          // F' = P' x Q'
          if (P2.kind == K_NANQ || P2.kind == K_NANS ||
              Q2.kind == K_NANQ || Q2.kind == K_NANS ||
              P2.kind == K_RES || Q2.kind == K_RES) begin
            enc = enc_special(first_sp(P2, Q2, P2), fmt_res);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            fo.fv[7] = 1'b1;
            fo.fv[6] = any_snan(P2, Q2, P2);
          end else if (P2.kind == K_INF && Q2.kind == K_ZERO ||
                       Q2.kind == K_INF && P2.kind == K_ZERO) begin
            // 0 x inf: unsuitable operands (default quiet NaN, I and R)
            fo.word = enc_qnan_w(fmt_res, 1'b0);
            fo.fv[7] = 1'b1;
            fo.fv[6] = 1'b1;
          end else if (P2.kind == K_INF || Q2.kind == K_INF) begin
            if (P2.kind == K_INF && Q2.kind == K_INF) begin
              // inf x inf: infinity of the product sign
              sgn_inf = P2.sign ^ Q2.sign;
              enc = enc_inf(fmt_res, sgn_inf);
              fo.word = enc[63:0];
              fo.fv[12] = enc[63];
            end else begin
              // inf x finite nonzero: unsuitable operands -- the first
              // special is delivered with R (the row has no I position
              // for the multiply)
              enc = enc_special(first_sp(P2, Q2, P2), fmt_res);
              fo.word = enc[63:0];
              fo.fv[12] = enc[63];
              fo.fv[7] = 1'b1;
              fo.fv[6] = any_snan(P2, Q2, P2);
            end
          end else begin
            wm = fp_mul_w(P2, Q2);
            enc = encode_w(wm, fmt_res, mode_i.rms, mode_i, 1'b0);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            fo.fv[11] = (wm.kind == K_ZERO) | enc[64];
            fo.fv[10] = enc[67];
            fo.fv[9] = enc[65];
            fo.fv[8] = enc[66];
          end
        end
        5'b00011: begin
          // Compare P, T: output = P - T (T' negated); exactly one
          // comparison flag, or Unordered for a special operand. The
          // unsuitable-operand rule and the delivered NaN / infinity
          // follow the RAW operands (the input sign-change blocks do
          // not apply to them); only the subtraction value uses P'/T'.
          // A NaN, reserved operand, or an infinity against a finite
          // operand cannot be compared at all (reserved delivery, R);
          // only two infinities compare (equal / ordered by sign).
          if (P.kind == K_NANQ || P.kind == K_NANS ||
              T.kind == K_NANQ || T.kind == K_NANS ||
              P.kind == K_RES || T.kind == K_RES ||
              ((P.kind == K_INF || T.kind == K_INF) &&
               !(P.kind == K_INF && T.kind == K_INF))) begin
            enc = enc_special(first_sp(P, T, P), fmt_res);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            fo.fv[7] = 1'b1;
            fo.fv[6] = any_snan(P, T, P);
            cmp_un = ~fmt_is_ibm(fmt_res);
          end else if (P.kind == K_INF && T.kind == K_INF) begin
            // the subtraction of two infinities follows the affine /
            // projective rules on the sign-changed operands: affine
            // like-sign infinities deliver an infinity of P's sign,
            // everything else the invalid quiet NaN; the comparison
            // itself is valid -- the flags read the RAW operands and the
            // row carries R (no I)
            if (mode_i.ap && P2.sign == T2.sign) begin
              enc = enc_inf(fmt_res, P2.sign);
              fo.word = enc[63:0];
              fo.fv[12] = enc[63];
            end else begin
              fo.word = enc_qnan_w(fmt_res, 1'b0);
              fo.fv[12] = 1'b0;
            end
            fo.fv[7] = 1'b1;
            cmp_eq = ~mode_i.ap || (P.sign == T.sign);
            cmp_gt = mode_i.ap && !P.sign && T.sign;
            cmp_lt = mode_i.ap && P.sign && !T.sign;
            cmp_un = 1'b0;
          end else begin
            // the T input sign-change block performs the negation
            // (Table 9 feeds Compare with SIT=01), so the core adds as is
            wa = fp_add_w(to_wres(P2), to_wres(T2), 1'b0, mode_i.ap,
                          fmt_is_ieee(fmt_res),
                          mode_i.rms == RM_MINUS_INF);
            enc = encode_wres(wa, fmt_res, mode_i.rms, mode_i, 1'b1);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            fo.fv[11] = (wa.kind == K_ZERO) | enc[64];
            fo.fv[10] = enc[67];
            fo.fv[9] = enc[65];
            fo.fv[8] = enc[66];
            // the comparison flags compare the raw operands
            cmp_eq = fp_equal(P, T);
            cmp_lt = fp_less(P, T);
            cmp_gt = fp_greater(P, T);
          end
          fv = fo.fv;
          fv[3] = cmp_eq;
          fv[2] = cmp_gt;
          fv[1] = cmp_lt;
          fv[0] = cmp_un;
          fo.fv = fv;
`ifdef ALUDBG
          $display("CMP co=%0d fmt_p=%0d fmt_t=%0d P2.sign=%b P2.exp=%0d T2.sign=%b T2.exp=%0d wa.kind=%0d wa.sign=%b wa.exp=%0d wa.frac=%h res.word=%h", instr.co, fmt_p, fmt_t, P2.sign, P2.exp, T2.sign, T2.exp, wa.kind, wa.sign, wa.exp, wa.frac, fo.word);
`endif
        end
        5'b00100, 5'b00101: begin
          // Max / Min P, T: the core reports the greater of P' and -T'
          // (Max) / the lesser of -P' and T' (Min); W is High when the T
          // operand is reported. Table 9 feeds Max with SIT=01 and Min
          // with SIP=01, realizing max(P,T) / min(P,T). Any special
          // operand (NaN, reserved, infinity) is unsuitable: the
          // reserved delivery with W Low.
          if (P2.kind != K_NUM && P2.kind != K_ZERO ||
              T2.kind != K_NUM && T2.kind != K_ZERO) begin
            enc = enc_special(first_sp(P2, T2, P2), fmt_res);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            fo.fv[7] = 1'b1;
            fo.fv[6] = any_snan(P2, T2, P2);
          end else begin
            neg_t = sign_change_fp(T2, 2'd1);
            neg_p = sign_change_fp(P2, 2'd1);
            pick_t = (instr.co == 5'b00100)
                     ? fp_greater(neg_t, P2) : fp_less(T2, neg_p);
            wa = to_wres(pick_t ? (instr.co == 5'b00100 ? neg_t : T2)
                                : (instr.co == 5'b00100 ? P2 : neg_p));
            enc = encode_wres(wa, fmt_res, mode_i.rms, mode_i, 1'b0);
            fo.word = enc[63:0];
            fo.fv[12] = enc[63];
            // Z also when the encode flushed an underflowing winner to
            // a zero result (enc[64]). V is kept in fv[8] so the global
            // DEC-overflow rule delivers R with the reserved operand --
            // the Max/Min Table 11 row itself has no V or X position.
            fo.fv[11] = (wa.kind == K_ZERO) | enc[64];
            fo.fv[8] = enc[66];
            fo.fv[4] = pick_t;
          end
        end
        5'b00110: begin
          fo = fp_to_int_core(T2, fmt_for(mode_i.pff, tp_eff), 15'sd0,
                              mode_i, instr);
        end
        5'b00111: begin
          // Q is a floating-point operand in PFF format at its own
          // precision. A NaN / reserved or infinite scale factor leaves
          // the operands unsuitable: nothing is converted -- the result
          // is zero with I (R additionally for NaN / reserved). A zero Q
          // is a plain zero exponent. Otherwise the unbiased exponent
          // scales the conversion: hex digits for IBM (the sub-hex-digit
          // remainder dropped -- the datasheet scales by a power of 16),
          // the base-2 scientific exponent for IEEE and DEC
          qd = decode_op(fmt_q, qw);
          if (qd.kind != K_NUM && qd.kind != K_ZERO) begin
            fo.word = '0;
            fo.fv[11] = 1'b1;                       // Z: zero delivered
            fo.fv[6] = 1'b1;                        // I: unsuitable operand
            fo.fv[7] = (qd.kind != K_INF);          // R for NaN / reserved
          end else begin
            // the scale factor is Q's stored unbiased exponent (emin for
            // an IEEE denormal); fp_to_int_core multiplies in base 2, so
            // a hex IBM exponent re-enters times four
            qexp = qd.den ? 15'(13'sd1 - fmt_bias(fmt_q)) :
                   (fmt_is_ibm(fmt_q) ? ((15'(qd.exp) >>> 2) <<< 2)
                                      : 15'(qd.exp));
            fo = fp_to_int_core(T2, fmt_for(mode_i.pff, tp_eff), qexp,
                                mode_i, instr);
          end
        end
        5'b01001: begin
          fo = fp_round_integral(T2, fmt_res, mode_i, instr);
        end
        5'b01010: begin
          fo = fp_recip_seed(P2, fmt_p, fmt_res, mode_i, instr);
        end
        5'b01011, 5'b01100: begin
          // Convert T to the alternate format: PFF -> AFF (CO 01011) and
          // AFF -> PFF (CO 01100), taking the operand and result
          // precisions into account
          if (instr.co == 5'b01011) begin
            srcf = fmt_for(mode_i.pff, tp_eff);
            cvt = T2;
            fo = fp_convert(cvt, srcf, fmt_for(mode_i.aff, instr.rpr),
                            mode_i, instr);
          end else begin
            // CO 01100 re-reads T in the alternate format raw (its
            // Table 10 SIT is fixed 00)
            srcf = fmt_for(mode_i.aff, tp_eff);
            cvt = decode_op(srcf, tw_eff);
            fo = fp_convert(cvt, srcf, fmt_res, mode_i, instr);
          end
        end
        default: begin
          fo.word = '0;
          fo.fv = '0;
        end
      endcase
      // Table 6 output sign-change block, applied to the delivered word
      // of the value-reporting operations (F'=P, F'=P'+T', F'=P'xQ',
      // Max, Min and the multiply-accumulate). SIF alone selects keep /
      // invert / zero / one; the SIQ path (SIGN(P') / SIGN(T')) is wired
      // only to F'=P, Maximum and Minimum. S follows the final sign.
      if (instr.co == 5'b00000 || instr.co == 5'b00001 ||
          instr.co == 5'b00010 || instr.co == 5'b00100 ||
          instr.co == 5'b00101 || instr.co == 5'b01000) begin
        if ((instr.co == 5'b00000 || instr.co == 5'b00100 ||
             instr.co == 5'b00101) && instr.siq[1]) begin
          fo.word[63] = instr.siq[0] ? T2.sign : P2.sign;
        end else begin
          case (instr.sif)
            2'd1: fo.word[63] = ~fo.word[63];
            2'd2: fo.word[63] = 1'b0;
            2'd3: fo.word[63] = 1'b1;
            default: ;
          endcase
        end
        fo.fv[12] = fo.word[63];
      end
      res.word = fo.word;
      res.single = instr.rpr;
      // a DEC overflow delivers a reserved operand (R raised with V);
      // the integer converts deliver integers instead, and a SAT-clamped
      // format convert reports the clamped result without an extra R
      if (fmt_is_dec(fmt_d) && fo.fv[8] &&
          instr.co != 5'b00110 && instr.co != 5'b00111 &&
          !(mode_i.sat && (instr.co == 5'b01011 || instr.co == 5'b01100)))
        fo.fv[7] = 1'b1;
      res.flags = flag_place(fam, instr.co, fo.fv);
      res.exc = exc_place(fam, instr.co, fo.fv);
`ifdef ALUDBG
      $display("FPF fam=%0d co=%0d fmt_res=%0d fv=%03h flags=%02h exc=%02h",
               fam, instr.co, fmt_res, fo.fv, res.flags, res.exc);
`endif
    end
  end

  // wres_t adapter for encode_w (fp_add_w/fp_mul_w already return
  // wres_t; op_t results pass through to_wres)
  function automatic logic [67:0] encode_wres(input wres_t v,
                                              input fmt_e f,
                                              input logic [2:0] rms,
                                              input modealu_t malu,
                                              input logic zkeep);
    return encode_w(v, f, rms, mode_i, zkeep);
  endfunction


  // status-report vector per Table 11: {Z,X,U,V,R,I}
  function automatic logic [5:0] exc_place(input logic [1:0] famq,
                                           input logic [4:0] co,
                                           input logic [12:0] fvq);
    return exc_of_flags({famq, co}, flag_place(famq, co, fvq));
  endfunction

endmodule
/* verilator lint_on UNUSED */
