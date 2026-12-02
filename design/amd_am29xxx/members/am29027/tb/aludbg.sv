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
  localparam int AW = 192;   // add alignment window
  localparam int FW = 118;   // post-operation normalized fraction width
  localparam int FB = 56;    // widest destination fraction (IBM DP)

  typedef struct packed {
    logic [2:0]         kind;
    logic               sign;
    logic signed [12:0] exp;
    logic [MW-1:0]      frac;
  } op_t;

  typedef struct packed {
    logic [2:0]         kind;
    logic               sign;
    logic signed [14:0] exp;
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
    o.sign = 1'b0;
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
        else o.kind = fr[fb-1] ? K_NANQ : K_NANS;
      end else if (e == '0) begin
        if (fr == '0) o.kind = K_ZERO;
        else begin
          // denormal: normalize fr's leading one (value = 0.f*2^(1-bias))
          logic [5:0] kd;
          kd = '0;
          for (int q = 0; q < 56; q++) if (fr[q]) kd = 6'(q);
          o.kind = K_NUM;
          o.exp = 13'sd2 - bias + 13'(kd) - 13'(fb);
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
      end else begin
        k = '0;
        for (int i = 0; i < 56; i++) if (fr[i]) k = 6'(i);
        o.kind = K_NUM;
        // base-2 scientific exponent: value = 1.f * 2^(4e - 256 - fb + k)
        o.exp = 13'(e) * 13'sd4 - 13'sd256 - 13'(fb) + 13'(k);
        o.frac = MW'(fr) << (61 - 32'(k));
      end
    end
    return o;
  endfunction

  function automatic logic signed [63:0] decode_int(input logic [63:0] w,
                                                    input logic single);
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

  function automatic logic signed [63:0] sign_change_int(
      input logic signed [63:0] v, input logic [1:0] sel);
    case (sel)
      2'd1: return -v;
      2'd2: return (v < 0) ? -v : v;
      2'd3: return (v < 0) ? v : -v;
      default: return v;
    endcase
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

  function automatic wres_t to_wres(input op_t v);
    wres_t r;
    r.kind = v.kind;
    r.sign = v.sign;
    r.exp = 15'(v.exp);
    r.frac = FW'(v.frac) << (FW - MW);
    r.sticky = 1'b0;
    return r;
  endfunction

  function automatic logic [67:0] enc_zero(input fmt_e f, input logic sgn);
    // zero word (DEC forces positive sign)
    logic s;
    s = fmt_is_dec(f) ? 1'b0 : sgn;
    return {1'b0, 1'b0, 1'b0, 1'b1,
            pack_field(f, s, -15'(fmt_bias(f)) - (fmt_is_ieee(f) ? 15'sd0 : 15'sd1), '0)};
  endfunction

  function automatic logic [67:0] enc_inf(input fmt_e f, input logic sgn);
    return {1'b1, 1'b1, 1'b0, 1'b0,
            pack_field(f, sgn, 15'(fmt_max_exp(f)) + 15'sd1
                               - 15'(fmt_bias(f)), '0)};
  endfunction

  function automatic logic [67:0] enc_qnan(input fmt_e f, input logic sgn);
    return {1'b0, 1'b0, 1'b0, 1'b0,
            pack_field(f, sgn, 15'(fmt_max_exp(f)) + 15'sd1
                               - 15'(fmt_bias(f)),
                       1 << (fmt_fracbits(f)-1))};
  endfunction

  function automatic logic [67:0] enc_res(input fmt_e f);
    return {1'b0, 1'b0, 1'b0, 1'b0,
            pack_field(f, 1'b1, -15'(fmt_bias(f)) - 15'sd1, '0)};
  endfunction

  // ================================================================ add
  // exact FP addition of two wide values; inf inputs resolved here
  // with the affine/projective rule (negb flips b's sign first)
  function automatic wres_t fp_add_w(input wres_t a, input wres_t b,
                                     input logic negb, input logic ap);
    wres_t r;
    logic signed [14:0] ea, eb, d;
    logic [FW-1:0] fa, fbv;
    logic sa, sb, s2;
    logic [AW:0] na, nb, nsum;
    logic st;
    logic [127:0] m128;
    r.kind = K_ZERO;
    r.sign = 1'b0;
    r.exp = '0;
    r.frac = '0;
    r.sticky = 1'b0;
    sb = negb ? ~b.sign : b.sign;
    // infinities
    if (a.kind == K_INF && b.kind == K_INF) begin
      if (a.sign == sb) begin
        r.kind = K_INF;
        r.sign = a.sign;
      end else if (ap) begin
        r.kind = K_INF;
        r.sign = a.sign;
      end else begin
        r.kind = K_NANQ;   // projective: invalid operation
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
    if (a.kind == K_ZERO && b.kind == K_ZERO) return r;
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
    na = 193'(fa) << (32'(AW) - 32'(FW));
    st = 1'b0;
    if (d == 0) begin
      nb = 193'(fbv) << (32'(AW) - 32'(FW));
    end else if (d >= 15'(AW - FW)) begin
      nb = '0;
      st = |fbv | b.sticky;
    end else begin
      nb = 193'(fbv >> 32'(d)) << (32'(AW) - 32'(FW));
      st = (|(fbv & ((118'd1 << 32'(d)) - 1))) | b.sticky;
    end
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
    m128 = nsum[AW:AW-127];
    `ifdef ALUDBG
    $display("ADDW na=%025h nb=%025h d=%0d st=%b", na, nb, d, st);
    `endif
    r = norm_wide(r.sign, ea + 15'sd1, m128, st | (|nsum[AW-128:0]));
    `ifdef ALUDBG
    $display("ADDW out kind=%0d sgn=%b exp=%0d frac=%036h", r.kind, r.sign,
             r.exp, r.frac);
    `endif
    return r;
  endfunction

  // exact FP multiply of two finite values (0 x inf handled by caller)
  function automatic wres_t fp_mul_w(input op_t a, input op_t b);
    wres_t r;
    logic [2*MW-1:0] prod;
    logic [127:0] m128;
    r.kind = K_ZERO;
    r.sign = 1'b0;
    r.exp = '0;
    r.frac = '0;
    r.sticky = 1'b0;
    if (a.kind == K_ZERO || b.kind == K_ZERO) begin
      r.kind = K_ZERO;
      r.sign = a.sign ^ b.sign;
      return r;
    end
    prod = a.frac * b.frac;
    m128 = 128'(prod) << (128 - 2*MW);
    // prod (124 bits) fits entirely in the 128-bit window: no sticky
    r = norm_wide(a.sign ^ b.sign,
                  15'(a.exp) + 15'(b.exp) + 15'sd1,
                  m128, 1'b0);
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
  // exp+bias; DEC/IBM: exp+1+bias. Single-precision field words are in
  // the high half.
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
    w = (64'(sgn) << 63) |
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
                                           input modealu_t malu);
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
    logic [MW:0] sig;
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
      // zero result: Z encode-flag set (callers fold it into fv[11]);
      // DEC zero sign forced positive
      w = pack_field(f, fmt_is_dec(f) ? 1'b0 : sign,
                     -15'(fmt_bias(f)) - (fmt_is_ieee(f) ? 15'sd0 : 15'sd1),
                     '0);
      return {1'b0, 1'b0, 1'b0, 1'b1, w};
    end
    if (fmt_is_ibm(f)) begin
      // IBM: value = 1.f * 2^exp (frac leading at FW-1). Hex-normalize
      // E = floor(exp/4), fraction field = value * 2^(78 - E) rounded to
      // fb bits, e_field = E + 1 + bias. Overflow -> true zero (V,X);
      // underflow -> BU keeps the normalized value with e_field + 128,
      // BS flushes to true zero (U, X, Z).
      logic signed [14:0] e16, r4, ishr;
      logic [FB-1:0] nf;
      logic gi, ri, ui;
      e16 = exp >> 2;                       // arithmetic shift: floor
      r4 = exp - (e16 <<< 2);               // 0..3
      ishr = 15'sd65 - r4;                  // 62..65
      nf = FB'(frac >> 32'(ishr));
      gi = frac[32'(ishr)-1];
      ri = (|(frac & ((118'd1 << (32'(ishr) - 1)) - 1))) | st;
      ui = gi | ri;
      up = rms_up(rms, sign, gi, ri, nf[0]);
      if (up) begin
        nf = nf + 1'b1;
        if (nf == '0) begin
          nf = FB'(1'b1) << (fb - 4);       // carry: mantissa 1.0 again
          e16 = e16 + 15'sd1;
        end
      end
      if (e16 > emax) begin
        return {1'b1, 1'b1, 1'b0, 1'b0,
                pack_field(f, sign, -15'sd1, '0)};
      end
      if (e16 < emin) begin
        if (malu.bu) begin
          w = pack_field(f, sign, e16 + 15'sd1 + bias + 15'sd128, nf);
          return {ui, 1'b0, 1'b1, 1'b0, w};
        end
        return {1'b1, 1'b0, 1'b1, 1'b1, pack_field(f, sign, -15'sd1, '0)};
      end
      w = pack_field(f, sign, e16 + 15'sd1 + bias, nf);
      return {ui, 1'b0, 1'b0, 1'b0, w};
    end
    guard = frac[FW - 2 - fb];
    rest = (|(frac & ((118'd1 << (32'(FW - 2 - fb)))) - 1)) | st;
    inx = guard | rest;
    kf = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
    up = rms_up(rms, sign, guard, rest, kf[0]);
    if (up) begin
      kf = kf + 1'b1;
      if (kf == '0) begin
        kf = '0;
        exp = exp + 15'sd1;
      end
    end
    if (exp > emax) begin
      if (malu.trp && fmt_is_ieee(f)) begin
        k2 = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
        g2 = frac[FW - 2 - fb];
        r2 = (|(frac & ((118'd1 << (32'(FW - 2 - fb)))) - 1)) | st;
        u2 = rms_up(rms, sign, g2, r2, k2[0]);
        if (u2) k2 = k2 + 1'b1;
        w = pack_field(f, sign, exp - bias - tsh, k2);
        out = {u2, 1'b1, 1'b0, 1'b0, w};
        return out;
      end
      if (malu.sat) begin
        w = pack_field(f, sign, emax - bias, '1);
        out = {1'b1, 1'b1, 1'b0, 1'b0, w};
        return out;
      end
      if (fmt_is_ieee(f)) begin
        w = pack_field(f, sign, emax + 15'sd1 - bias, '0);
      end else begin
        w = enc_res(f)[63:0];
      end
      out = {1'b1, 1'b1, 1'b0, 1'b0, w};
      return out;
    end
    if (exp < emin) begin
      if (malu.trp && fmt_is_ieee(f)) begin
        k2 = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
        g2 = frac[FW - 2 - fb];
        r2 = (|(frac & ((118'd1 << (32'(FW - 2 - fb)))) - 1)) | st;
        u2 = rms_up(rms, sign, g2, r2, k2[0]);
        if (u2) k2 = k2 + 1'b1;
        w = pack_field(f, sign, exp - bias + tsh, k2);
        out = {u2, 1'b0, 1'b1, 1'b0, w};
        return out;
      end
      if (fmt_is_ieee(f)) begin
        if (malu.su) begin
          w = pack_field(f, sign, -bias, '0);
          out = {inx, 1'b0, 1'b1, 1'b1, w};
          return out;
        end
        // gradual underflow: F = round(frac * 2^(exp-emin+fb-(FW-1)))
        shift = 32'(emin) - 32'(exp);          // >= 1
        shr = 32'(FW) - 32'(fb) - 1 + shift;
        sig = 63'(frac);
        if (shr > 127) begin
          k2 = '0;
          g2 = 1'b0;
          r2 = 1'b1;                            // everything shifted out
        end else begin
          k2 = FB'(sig >> shr);
          g2 = shr > 0 ? sig[shr-1] : 1'b0;
          r2 = (shr > 1) ? (|(sig & ((1 << (shr - 1)) - 1))) : 1'b0;
        end
        u2 = rms_up(rms, sign, g2, r2, k2[0]);
        if (u2) k2 = k2 + 1'b1;
        if (k2 == (1 << fb)) begin
          // rounds up to the min normal
          w = pack_field(f, sign, emin - bias, '0);
          out = {1'b1, 1'b0, 1'b1, 1'b0, w};
          return out;
        end
        w = pack_field(f, sign, -bias, k2);
        out = {1'b1, 1'b0, 1'b1, (k2 == '0), w};
        return out;
      end
      // DEC: underflow flushes to zero (VAX convention)
      out = {1'b1, 1'b0, 1'b1, 1'b1, 64'b0};
      return out;
    end
    // pack_field applies the non-IEEE exponent-field +1 convention
    w = pack_field(f, sign, exp, kf);
    out = {inx, 1'b0, 1'b0, 1'b0, w};
    `ifdef ALUDBG
    $display("ENCD bg=%b rst=%b kf=%h exp=%0d frac=%036h", guard, rest,
             kf, exp, frac);
    `endif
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
      // carries the implicit 1 at bit MW-1
      if (32'(sh) - 32'(MW) + 1 >= 64) begin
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
      if (d == 0) begin
        inx = 1'b0;
      end else begin
        guard = sig[d-1];
        rest = (d > 1) ? (|(sig & ((1 << (d - 1)) - 1))) : 1'b0;
        inx = guard | rest;
        up = rms_up(rms, sgn, guard, rest, n[0]);
        if (up && n != '1) n = n + 1'b1;
      end
    end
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
    f = fmt_for(malu.pff, inst.rpr);
    o.word = '0;
    o.fv = '0;
    if (iv == 0) begin
      enc = enc_zero(f, 1'b0);
      o.word = enc[63:0];
      o.fv[11] = 1'b1;
      return o;
    end
    sign = iv[63];
    m = sign ? 128'(-64'(iv)) : 128'(iv);
    v = norm_wide(sign, 15'sd127 + scale, m, 1'b0);
    enc = encode_w(v, f, malu.rms, malu);
    o.word = enc[63:0];
    o.fv[12] = sign;
    o.fv[10] = enc[67];
    o.fv[9] = enc[65];
    o.fv[8] = enc[66];
    o.fv[11] = o.fv[11] | enc[64];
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
      o.fv[6] = fmt_is_ieee(sf);
      o.fv[7] = ~fmt_is_ieee(sf);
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
    o.word = inst.rpr ? 64'(n[31:0]) : n;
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
        return o;
      end
      // NaN / reserved: unchanged value, flags I or R
      if (fmt_is_ieee(f)) begin
        o.word = enc_qnan(f, t.sign)[63:0];
        o.fv[6] = 1'b1;
      end else if (fmt_is_dec(f)) begin
        o.word = enc_res(f)[63:0];
        o.fv[7] = 1'b1;
      end else begin
        o.word = pack_field(f, t.sign, -15'(fmt_bias(f)) - 15'sd1, '0);
        o.fv[7] = 1'b1;
      end
      return o;
    end
    sh = 16'(t.exp);
    ir = fp_shift_round_int(t.frac, sh, malu.rms, t.sign);
    n = ir[63:0];
    if (n == 0) begin
      // the reference model re-encodes the rounded value, so the
      // rounding inexactness is not reported for a zero result
      enc = enc_zero(f, t.sign);
      o.word = enc[63:0];
      o.fv[11] = 1'b1;
      return o;
    end
    // re-encode the integer n as FP (exact)
    v = norm_wide(t.sign, 15'sd127, 128'(n), 1'b0);
    enc = encode_w(v, f, malu.rms, malu);
    o.word = enc[63:0];
    o.fv[12] = t.sign;
    o.fv[10] = enc[67];
    o.fv[9] = enc[65];
    o.fv[8] = enc[66];
    o.fv[11] = o.fv[11] | enc[64];
    return o;
  endfunction

  // Reciprocal Seed of P: accurate sign, fully-accurate exponent,
  // mantissa of one place (1.0) — assumption ledger entry.
  function automatic fpout_t fp_recip_seed(input op_t p, input fmt_e f,
                                           input modealu_t malu,
                                           input instr_t inst);
    fpout_t o;
    wres_t v;
    logic [67:0] enc;
    o.word = '0;
    o.fv = '0;
    if (p.kind == K_NANQ || p.kind == K_NANS || p.kind == K_RES) begin
      if (fmt_is_ieee(f)) begin
        o.word = enc_qnan(f, p.sign)[63:0];
        o.fv[6] = 1'b1;
      end else begin
        o.word = enc_res(f)[63:0];
        o.fv[7] = 1'b1;
      end
      return o;
    end
    if (p.kind == K_ZERO) begin
      if (fmt_is_ieee(f)) begin
        o.word = enc_inf(f, p.sign)[63:0];
      end else if (fmt_is_dec(f)) begin
        o.word = enc_res(f)[63:0];
      end else begin
        o.word = pack_field(f, p.sign, -15'(fmt_bias(f)) - 15'sd1, '0);
      end
      o.fv[6] = 1'b1;
      return o;
    end
    if (p.kind == K_INF) begin
      enc = enc_zero(f, p.sign);
      o.word = enc[63:0];
      o.fv[11] = 1'b1;
      o.fv[12] = p.sign;
      return o;
    end
    v.kind = K_NUM;
    v.sign = p.sign;
    if (fmt_is_ibm(f)) begin
      // hex-format seed: exponent of 1/B is 16^-E with E = floor(exp/4)
      // (the hex fraction step drops the sub-hex-digit remainder)
      v.exp = -15'((15'(p.exp) >> 2) << 2);
    end else begin
      v.exp = -15'(p.exp);
    end
    v.frac = '0;
    v.sticky = 1'b0;
    enc = encode_w(v, f, malu.rms, malu);
    o.word = enc[63:0];
    o.fv[12] = p.sign;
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
      if (fmt_is_ieee(dst)) begin
        o.word = enc_qnan(dst, v.sign)[63:0];
        o.fv[6] = 1'b1;
      end else begin
        o.word = enc_res(dst)[63:0];
        o.fv[7] = 1'b1;
      end
      return o;
    end
    if (v.kind == K_RES) begin
      if (fmt_is_dec(dst)) begin
        o.word = enc_res(dst)[63:0];
        o.fv[7] = 1'b1;
      end else if (fmt_is_ieee(dst)) begin
        o.word = enc_qnan(dst, v.sign)[63:0];
        o.fv[6] = 1'b1;
      end else begin
        o.word = pack_field(dst, v.sign, -15'(fmt_bias(dst)) - 15'sd1, '0);
        o.fv[7] = 1'b1;
      end
      return o;
    end
    if (v.kind == K_INF) begin
      if (fmt_is_ieee(dst)) begin
        o.word = enc_inf(dst, v.sign)[63:0];
        o.fv[12] = v.sign;
      end else if (fmt_is_dec(dst)) begin
        o.word = enc_res(dst)[63:0];
        o.fv[7] = 1'b1;
        o.fv[8] = 1'b1;
        o.fv[10] = 1'b1;
      end else begin
        o.word = pack_field(dst, v.sign, -15'(fmt_bias(dst)) - 15'sd1, '0);
        o.fv[12] = v.sign;
        o.fv[8] = 1'b1;
        o.fv[10] = 1'b1;
      end
      return o;
    end
    if (v.kind == K_ZERO) begin
      o.word = enc_zero(dst, v.sign)[63:0];
      o.fv[11] = 1'b1;
      o.fv[12] = v.sign & (fmt_is_ibm(dst) || fmt_is_ieee(dst));
      return o;
    end
    w.kind = K_NUM;
    w.sign = v.sign;
    w.exp = 15'(v.exp);
    w.frac = FW'(v.frac) << (FW - MW);
    w.sticky = 1'b0;
    enc = encode_w(w, dst, malu.rms, malu);
    o.word = enc[63:0];
    o.fv[12] = v.sign;
    o.fv[10] = enc[67];
    o.fv[9] = enc[65];
    o.fv[8] = enc[66];
    o.fv[11] = o.fv[11] | enc[64];
    return o;
  endfunction

  // integer shifts
  function automatic logic signed [63:0] int_shift(
      input logic signed [63:0] p, input logic signed [63:0] q,
      input logic single, input logic arith);
    int signed sh;
    logic signed [63:0] sv;
    if (single) begin
      if (q < -32) sh = -32;
      else if (q > 31) sh = 31;
      else sh = 32'(q);
    end else begin
      if (q < -64) sh = -64;
      else if (q > 63) sh = 63;
      else sh = 32'(q);
    end
    if (single) begin
      sv = {{32{p[31]}}, p[31:0]};
      if (sh >= 0) begin
        return arith ? 64'(32'(sv >>> sh)) : 64'(32'(sv >> sh));
      end
      return 64'(32'(sv <<< (-sh)));
    end
    if (sh >= 0) begin
      return arith ? (p >>> sh) : (p >> sh);
    end
    return p <<< (-sh);
  endfunction

  function automatic logic [63:0] int_funnel(
      input logic [63:0] p, input logic [63:0] t, input logic single);
    // triple-width P-T-P; result = the low field of the pipe logically
    // shifted by Q (negative = left), matching the reference model
    int signed sh;
    logic [191:0] wide;
    if (single) begin
      if (32'($signed(t)) < -32) sh = -32;
      else if (32'($signed(t)) > 31) sh = 31;
      else sh = 32'($signed(t[31:0]));
    end else begin
      if (64'($signed(t)) < -64) sh = -64;
      else if (64'($signed(t)) > 63) sh = 63;
      else sh = 32'($signed(t));
    end
    if (single) begin
      wide = {96'b0, p[31:0], t[31:0], p[31:0]};
      if (sh >= 0) return {32'b0, 32'(wide >> 32'(sh))};
      return {32'b0, 32'(wide << 32'(-sh))};
    end
    wide = {p, t, p};
    `ifdef ALUDBG
    $display("FNRL p=%h t=%h single=%b sh=%0d wide=%048h", p, t, single,
             sh, wide);
    `endif
    if (sh >= 0) return 64'(wide >> 32'(sh));
    return 64'(wide << 32'(-sh));
  endfunction

  function automatic logic [63:0] int_mul_select(
      input logic [127:0] prod, input logic [1:0] mf, input logic rpr);
    logic [127:0] v;
    v = prod;
    if (mf == 2'd1) v = prod << 1;
    if (mf[1]) begin
      if (mf == 2'd3) v = prod << 1;
      if (rpr) return {32'b0, 32'(v >> 64)};
      return 64'(v >> 64);
    end
    if (rpr) return {32'b0, v[31:0]};
    return v[63:0];
  endfunction

  // ================================================================ flags
  // Table 11. fv bit map: [12]=S [11]=Z [10]=X [9]=U [8]=V [7]=R
  // [6]=I [5]=C [4]=W [3]='=' [2]='>' [1]='<' [0]='#'
  function automatic logic [6:0] flag_place(input logic [1:0] fam,
                                            input logic [4:0] co,
                                            input logic [12:0] fv);
    logic [6:0] o;
    o = '0;
    case ({fam, co})
      7'b00_00000, 7'b00_00001, 7'b00_00010:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], fv[6]};
      7'b00_00011:
        o = {fv[12], fv[3], fv[2], fv[1], fv[0], fv[7], fv[6]};
      7'b00_00100, 7'b00_00101:
        o = {fv[12], fv[11], 1'b0, fv[4], 1'b0, fv[7], fv[6]};
      7'b00_00110, 7'b00_00111:
        o = {fv[12], fv[11], fv[10], 1'b0, fv[8], fv[7], fv[6]};
      7'b00_01000:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], fv[6]};
      7'b00_01001:
        o = {fv[12], fv[11], fv[10], 1'b0, fv[8], fv[7], fv[6]};
      7'b00_01010:
        o = {fv[12], fv[11], 1'b0, fv[9], fv[8], fv[7], fv[6]};
      7'b00_01011, 7'b00_01100:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], fv[6]};
      7'b01_00000, 7'b01_00001, 7'b01_00010:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], 1'b0};
      7'b01_00011:
        o = {fv[12], fv[3], fv[2], fv[1], fv[0], fv[7], 1'b0};
      7'b01_00100, 7'b01_00101:
        o = {fv[12], fv[11], 1'b0, fv[4], 1'b0, fv[7], 1'b0};
      7'b01_00110, 7'b01_00111:
        o = {fv[12], fv[11], fv[10], 1'b0, fv[8], fv[7], fv[6]};
      7'b01_01000:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], 1'b0};
      7'b01_01001:
        o = {fv[12], fv[11], fv[10], 1'b0, fv[8], fv[7], 1'b0};
      7'b01_01010:
        o = {fv[12], fv[11], 1'b0, fv[9], fv[8], fv[7], fv[6]};
      7'b01_01011, 7'b01_01100:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], fv[6]};
      7'b10_00000:
        o = {fv[12], fv[11], fv[10], 1'b0, fv[8], 1'b0, 1'b0};
      7'b10_00001, 7'b10_00010:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], 1'b0, 1'b0};
      7'b10_00011:
        o = {fv[12], fv[3], fv[2], fv[1], 1'b0, 1'b0, 1'b0};
      7'b10_00100, 7'b10_00101:
        o = {fv[12], fv[11], 1'b0, fv[4], 1'b0, 1'b0, 1'b0};
      7'b10_00110, 7'b10_00111:
        o = {fv[12], fv[11], fv[10], 1'b0, fv[8], 1'b0, 1'b0};
      7'b10_01000:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], 1'b0, 1'b0};
      7'b10_01001:
        o = {fv[12], fv[11], fv[10], 1'b0, fv[8], 1'b0, 1'b0};
      7'b10_01010:
        o = {fv[12], fv[11], 1'b0, 1'b0, fv[8], 1'b0, fv[6]};
      7'b10_01011:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], 1'b0};
      7'b10_01100:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], fv[6]};
      7'b11_00000:
        o = {fv[12], fv[11], 1'b0, 1'b0, fv[8], 1'b0, 1'b0};
      7'b11_00001:
        o = {fv[12], fv[11], 1'b0, 1'b0, fv[8], 1'b0, fv[5]};
      7'b11_00010:
        o = {fv[12], fv[11], 1'b0, 1'b0, fv[8], 1'b0, 1'b0};
      7'b11_00011:
        o = {fv[12], fv[3], fv[2], fv[1], fv[8], 1'b0, fv[5]};
      7'b11_00100, 7'b11_00101:
        o = {fv[12], fv[11], 1'b0, fv[4], 1'b0, 1'b0, 1'b0};
      7'b11_00110:
        o = {fv[12], fv[11], fv[10], 1'b0, 1'b0, 1'b0, 1'b0};
      7'b11_00111:
        o = {fv[12], fv[11], fv[10], fv[9], fv[8], fv[7], 1'b0};
      7'b11_10000, 7'b11_10001, 7'b11_10010, 7'b11_10011,
      7'b11_10101:
        o = {fv[12], fv[11], 1'b0, 1'b0, 1'b0, 1'b0, 1'b0};
      7'b11_10100:
        o = {fv[12], fv[11], 1'b0, 1'b0, fv[8], 1'b0, 1'b0};
      7'b11_11000:
        o = {fv[12], 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0};
      default: o = '0;
    endcase
    return o;
  endfunction

  // ================================================================ main
  op_t P, Q, T, P2, Q2, T2;
  fmt_e fmt_res, fmt_p, fmt_q, fmt_t, fmt_pd;
  logic [1:0] fam;
  logic [12:0] fv;
  logic [63:0] tw_eff;
  logic tp_eff;
  logic signed [63:0] iP, iQ, iT;
  logic [127:0] prod;
  logic [63:0] ires;
  logic signed [65:0] isum;
  logic int_carry, int_over;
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
    `ifdef ALUDBG
    $display("MAIN if_int=%b co=%0d pw=%h", instr.if_int, instr.co, pw);
    `endif
    res.word = '0;
    res.single = instr.rpr;
    res.flags = '0;
    fv = '0;
    iP = '0; iQ = '0; iT = '0;
    prod = '0; ires = '0; isum = '0;
    int_carry = 1'b0; int_over = 1'b0;
    wa.kind = K_ZERO; wa.sign = 1'b0; wa.exp = '0; wa.frac = '0; wa.sticky = 1'b0;
    wm = wa;
    fo.word = '0; fo.fv = '0;
    enc = '0;
    cmp_eq = 1'b0; cmp_gt = 1'b0; cmp_lt = 1'b0; cmp_un = 1'b0;
    pick_t = 1'b0;
    qd.kind = K_ZERO; qd.sign = 1'b0; qd.exp = '0; qd.frac = '0;
    qexp = '0; srcf = fmt_for(mode_i.pff, 1'b0); cvt = qd; sgn_inf = 1'b0;
    P = qd; Q = qd; T = qd; P2 = qd; Q2 = qd; T2 = qd;

    tw_eff = t_ov_valid ? t_ov_word : tw;
    tp_eff = t_ov_valid ? t_ov_prec : tp;

    fmt_res = fmt_for(mode_i.pff, instr.rpr);
    fmt_p = fmt_for(mode_i.pff, pp);
    fmt_q = fmt_for(mode_i.pff, qp);
    fmt_t = fmt_for(mode_i.pff, tp_eff);
    if (instr.co == 5'b01100) fmt_t = fmt_for(mode_i.aff, tp_eff);
    fmt_pd = fmt_for(mode_i.pff, 1'b0);

    fam = instr.if_int ? 2'd3 :
          fmt_is_ieee(fmt_res) ? 2'd0 :
          fmt_is_dec(fmt_res) ? 2'd1 : 2'd2;

    if (instr.co == 5'b11000) begin
      res.word = pw;
      fv[12] = pw[63];
      res.flags = flag_place(2'd3, instr.co, fv);
      res.exc = exc_place(2'd3, instr.co, fv);
    end else if (instr.if_int) begin
      `ifdef ALUDBG
      $display("INTP co=%0d sit=%0d pp=%b", instr.co, instr.sit, pp);
      `endif
      // integer operands decode raw: the sign-change fields apply to
      // floating-point operands only (matches the reference model)
      iP = decode_int(pw, pp);
      iQ = decode_int(qw, qp);
      iT = decode_int(tw_eff, tp_eff);
      int_carry = 1'b0;
      int_over = 1'b0;
      ires = '0;
      cmp_eq = 1'b0; cmp_gt = 1'b0; cmp_lt = 1'b0;
      case (instr.co)
        5'b00000: ires = iP;
        5'b00001: begin
          isum = 66'(iP) + 66'(iT);
          ires = 64'(isum);
          int_carry = isum[65] ^ isum[64];
          int_over = isum[64] ^ isum[63];
        end
        5'b00010: begin
          if (mode_i.ms) begin
            prod = 128'(iP) * 128'(iQ);
          end else begin
            prod = 128'(pp ? 64'(pw[31:0]) : 64'(pw)) *
                   128'(qp ? 64'(qw[31:0]) : 64'(qw));
          end
          ires = int_mul_select(prod, mode_i.mf, instr.rpr);
        end
        5'b00011: begin
          ires = iP - iT;
          cmp_eq = (iP == iT);
          cmp_gt = (iP > iT);
          cmp_lt = (iP < iT);
        end
        5'b00100: begin
          ires = (iP >= iT) ? iP : iT;
          fv[4] = (iT > iP);
        end
        5'b00101: begin
          ires = (iP <= iT) ? iP : iT;
          fv[4] = (iT < iP);
        end
        5'b00110: begin
          fo = int_to_fp_core(iT, 15'sd0, mode_i, instr);
          res.word = fo.word;
          res.single = instr.rpr;
          res.flags = flag_place(fam, instr.co, fo.fv);
        end
        5'b00111: begin
          qd = decode_op(fmt_pd, qw);
          qexp = (qd.kind == K_NUM)
                 ? (fmt_is_ibm(fmt_pd) ? 15'(qd.exp) * 15'sd4 : 15'(qd.exp))
                 : 15'sd0;
          fo = int_to_fp_core(iT, qexp, mode_i, instr);
          res.word = fo.word;
          res.single = instr.rpr;
          res.flags = flag_place(fam, instr.co, fo.fv);
        end
        5'b10000: ires = 64'(iP) | 64'(iT);
        5'b10001: ires = 64'(iP) & 64'(iT);
        5'b10010: ires = 64'(iP) ^ 64'(iT);
        5'b10011, 5'b10100: begin
          res.single = pp;
          ires = int_shift(iP, iT, pp, instr.co == 5'b10100);
        end
        5'b10101: begin
          res.single = pp;
          ires = 64'(int_funnel(64'(iP), 64'(iT), pp));
        end
        default: ires = '0;
      endcase
      if (instr.co != 5'b00110 && instr.co != 5'b00111) begin
        if (instr.co == 5'b00011) begin
          fv[12] = (res.single) ? ires[31] : ires[63];
          fv[11] = (ires == 0);
          fv[3] = cmp_eq;
          fv[2] = cmp_gt;
          fv[1] = cmp_lt;
          fv[5] = int_carry;
          fv[8] = int_over;
        end else if (instr.co == 5'b00100 || instr.co == 5'b00101) begin
          fv[12] = (res.single) ? ires[31] : ires[63];
          fv[11] = (ires == 0);
        end else if (instr.co == 5'b10011 || instr.co == 5'b10100 ||
                     instr.co == 5'b10101) begin
          // shifts/funnel: S and V forced Low, Z from the result
          fv[12] = 1'b0;
          fv[11] = (ires == 0);
        end else begin
          fv[12] = (res.single) ? ires[31] : ires[63];
          fv[11] = (ires == 0);
          fv[8] = int_over;
          fv[5] = int_carry;
        end
        if (res.single) res.word = 64'(ires[31:0]);
        else res.word = 64'(ires);
        res.flags = flag_place(fam, instr.co, fv);
        res.exc = exc_place(fam, instr.co, fv);
      end
    end else begin
      P = decode_op(fmt_p, pw);
      Q = decode_op(fmt_q, qw);
      T = decode_op(fmt_t, tw_eff);
      P2 = sign_change_fp(P, instr.sip);
      Q2 = sign_change_fp(Q, instr.siq);
      T2 = sign_change_fp(T, instr.sit);
      cmp_eq = 1'b0; cmp_gt = 1'b0; cmp_lt = 1'b0; cmp_un = 1'b0;
      fo.word = '0;
      fo.fv = '0;

      case (instr.co)
        5'b00000: begin
          enc = encode_w(to_wres(P2), fmt_res, mode_i.rms, mode_i);
          fo.word = enc[63:0];
          fo.fv[12] = P2.sign;
          fo.fv[10] = enc[67];
          fo.fv[9] = enc[65];
          fo.fv[8] = enc[66];
          fo.fv[11] = fo.fv[11] | enc[64];
          fo.fv[6] = (P2.kind == K_NANQ || P2.kind == K_NANS);
        end
        5'b00001, 5'b01000: begin
          // F' = P'+T' and F' = (P'xQ')+T'
          // NaN / reserved inputs
          if (P2.kind == K_NANQ || P2.kind == K_NANS ||
              T2.kind == K_NANQ || T2.kind == K_NANS ||
              Q2.kind == K_NANQ || Q2.kind == K_NANS) begin
            enc = enc_qnan(fmt_res, P2.kind == K_NANQ ||
                                     P2.kind == K_NANS ? P2.sign :
                           (T2.kind == K_NANQ || T2.kind == K_NANS) ?
                                     T2.sign : Q2.sign);
            fo.word = enc[63:0];
            fo.fv[6] = 1'b1;
          end else if (fmt_is_dec(fmt_res) &&
                       (P2.kind == K_RES || T2.kind == K_RES ||
                        Q2.kind == K_RES)) begin
            enc = enc_res(fmt_res);
            fo.word = enc[63:0];
            fo.fv[7] = 1'b1;
          end else begin
            // multiply part
            if (instr.co == 5'b01000) begin
              if ((P2.kind == K_INF && Q2.kind == K_ZERO) ||
                  (Q2.kind == K_INF && P2.kind == K_ZERO)) begin
                enc = enc_qnan(fmt_res, 1'b0);
                fo.word = enc[63:0];
                fo.fv[6] = 1'b1;
              end else if (P2.kind == K_INF || Q2.kind == K_INF) begin
                wa.kind = K_INF;
                wa.sign = P2.sign ^ Q2.sign;
                wa.exp = '0;
                wa.frac = '0;
                wa.sticky = 1'b0;
              end else begin
                wa = fp_mul_w(P2, Q2);
              end
            end else begin
              wa = fp_add_w(to_wres(P2), to_wres(T2), 1'b0, mode_i.ap);
            end
            if (fo.fv[6] == 1'b0) begin
              // MAC only: add T to the product (the plain add already
              // computed P'+T'); inf from the multiply flows through
              if (instr.co == 5'b01000) begin
                wa = fp_add_w(wa, to_wres(T2), 1'b0, mode_i.ap);
              end
              enc = encode_wres(wa, fmt_res, mode_i.rms, mode_i);
              fo.word = enc[63:0];
              fo.fv[12] = wa.sign;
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
              Q2.kind == K_NANQ || Q2.kind == K_NANS) begin
            enc = enc_qnan(fmt_res, P2.kind == K_NANQ ||
                                     P2.kind == K_NANS ? P2.sign : Q2.sign);
            fo.word = enc[63:0];
            fo.fv[6] = 1'b1;
          end else if (fmt_is_dec(fmt_res) &&
                       (P2.kind == K_RES || Q2.kind == K_RES)) begin
            enc = enc_res(fmt_res);
            fo.word = enc[63:0];
            fo.fv[7] = 1'b1;
          end else if (P2.kind == K_INF && Q2.kind == K_ZERO ||
                       Q2.kind == K_INF && P2.kind == K_ZERO) begin
            enc = enc_qnan(fmt_res, 1'b0);
            fo.word = enc[63:0];
            fo.fv[6] = 1'b1;
          end else if (P2.kind == K_INF || Q2.kind == K_INF) begin
            sgn_inf = P2.sign ^ Q2.sign;
            enc = enc_inf(fmt_res, sgn_inf);
            fo.word = enc[63:0];
            fo.fv[12] = sgn_inf;
          end else begin
            wm = fp_mul_w(P2, Q2);
            enc = encode_w(wm, fmt_res, mode_i.rms, mode_i);
            fo.word = enc[63:0];
            fo.fv[12] = wm.sign;
            fo.fv[11] = (wm.kind == K_ZERO) | enc[64];
            fo.fv[10] = enc[67];
            fo.fv[9] = enc[65];
            fo.fv[8] = enc[66];
          end
        end
        5'b00011: begin
          // Compare P, T: output = P - T
          if (P2.kind == K_NANQ || P2.kind == K_NANS ||
              T2.kind == K_NANQ || T2.kind == K_NANS ||
              (fmt_is_dec(fmt_res) &&
               (P2.kind == K_RES || T2.kind == K_RES))) begin
            if (fmt_is_ieee(fmt_res)) begin
              enc = enc_qnan(fmt_res, P2.kind == K_NANQ ||
                                        P2.kind == K_NANS ? P2.sign :
                                        T2.sign);
            end else begin
              enc = enc_res(fmt_res);
            end
            fo.word = enc[63:0];
            cmp_un = ~fmt_is_ibm(fmt_res);
            fo.fv[7] = 1'b1;
          end else begin
            wa = fp_add_w(to_wres(P2), to_wres(T2), 1'b1, mode_i.ap);
            enc = encode_wres(wa, fmt_res, mode_i.rms, mode_i);
            fo.word = enc[63:0];
            fo.fv[12] = wa.sign;
            fo.fv[11] = (wa.kind == K_ZERO) | enc[64];
            fo.fv[10] = enc[67];
            fo.fv[9] = enc[65];
            fo.fv[8] = enc[66];
            if (P2.kind != K_INF && T2.kind != K_INF) begin
              cmp_eq = fp_equal(P2, T2);
              cmp_lt = fp_less(P2, T2);
              cmp_gt = fp_greater(P2, T2);
            end else begin
              cmp_un = ~fmt_is_ibm(fmt_res);
            end
          end
          fv = fo.fv;
          fv[3] = cmp_eq;
          fv[2] = cmp_gt;
          fv[1] = cmp_lt;
          fv[0] = cmp_un;
          fo.fv = fv;
        end
        5'b00100, 5'b00101: begin
          // Max / Min P, T
          if (P2.kind == K_NANQ || P2.kind == K_NANS ||
              T2.kind == K_NANQ || T2.kind == K_NANS ||
              P2.kind == K_RES || T2.kind == K_RES) begin
            wa = to_wres(P2);
            enc = encode_wres(wa, fmt_res, mode_i.rms, mode_i);
            fo.word = enc[63:0];
            if (fmt_is_ieee(fmt_res) || fmt_is_dec(fmt_res))
              fo.fv[7] = 1'b1;
          end else begin
            pick_t = (instr.co == 5'b00100) ? fp_greater(T2, P2)
                                            : fp_less(T2, P2);
            wa = to_wres(pick_t ? T2 : P2);
            enc = encode_wres(wa, fmt_res, mode_i.rms, mode_i);
            fo.word = enc[63:0];
            fo.fv[12] = wa.sign;
            fo.fv[11] = (wa.kind == K_ZERO);
            fo.fv[4] = pick_t;
            fo.fv[7] = enc[66];
          end
        end
        5'b00110: begin
          fo = fp_to_int_core(T2, fmt_for(mode_i.pff, tp_eff), 15'sd0,
                              mode_i, instr);
        end
        5'b00111: begin
          qd = decode_op(fmt_pd, qw);
          qexp = (qd.kind == K_NUM)
                 ? (fmt_is_ibm(fmt_pd) ? 15'(qd.exp) * 15'sd4 : 15'(qd.exp))
                 : 15'sd0;
          fo = fp_to_int_core(T2, fmt_for(mode_i.pff, tp_eff), qexp,
                              mode_i, instr);
        end
        5'b01001: begin
          fo = fp_round_integral(T2, fmt_res, mode_i, instr);
        end
        5'b01010: begin
          fo = fp_recip_seed(P2, fmt_res, mode_i, instr);
        end
        5'b01011, 5'b01100: begin
          if (instr.co == 5'b01011) begin
            srcf = fmt_for(mode_i.pff, tp_eff);
            cvt = T2;
          end else begin
            srcf = fmt_for(mode_i.aff, tp_eff);
            cvt = sign_change_fp(decode_op(srcf, tw_eff), instr.sit);
          end
          fo = fp_convert(cvt, srcf, fmt_res, mode_i, instr);
        end
        default: begin
          fo.word = '0;
          fo.fv = '0;
        end
      endcase
      res.word = fo.word;
      res.single = instr.rpr;
      res.flags = flag_place(fam, instr.co, fo.fv);
      res.exc = exc_place(fam, instr.co, fo.fv);
    end
  end

  // wres_t adapter for encode_w (fp_add_w/fp_mul_w already return
  // wres_t; op_t results pass through to_wres)
  function automatic logic [67:0] encode_wres(input wres_t v,
                                              input fmt_e f,
                                              input logic [2:0] rms,
                                              input modealu_t malu);
    return encode_w(v, f, rms, mode_i);
  endfunction


  // status-report vector per Table 11: {Z,X,U,V,R,I}
  function automatic logic [5:0] exc_place(input logic [1:0] famq,
                                           input logic [4:0] co,
                                           input logic [12:0] fvq);
    logic [5:0] o;
    o = '0;
    case ({famq, co})
      7'b00_00000, 7'b00_00001, 7'b00_00010, 7'b00_01000,
      7'b00_01011, 7'b00_01100:
        o = {fvq[11], fvq[10], fvq[9], fvq[8], fvq[7], fvq[6]};
      7'b00_00011:
        o = {1'b0, 1'b0, 1'b0, 1'b0, fvq[7], fvq[6]};
      7'b00_00100, 7'b00_00101:
        o = {fvq[11], 1'b0, 1'b0, 1'b0, fvq[7], fvq[6]};
      7'b00_00110, 7'b00_00111, 7'b00_01001:
        o = {fvq[11], fvq[10], 1'b0, fvq[8], fvq[7], fvq[6]};
      7'b00_01010:
        o = {fvq[11], 1'b0, fvq[9], fvq[8], fvq[7], fvq[6]};
      7'b01_00000, 7'b01_00001, 7'b01_00010, 7'b01_01000:
        o = {fvq[11], fvq[10], fvq[9], fvq[8], fvq[7], 1'b0};
      7'b01_00011:
        o = {1'b0, 1'b0, 1'b0, 1'b0, fvq[7], 1'b0};
      7'b01_00100, 7'b01_00101:
        o = {fvq[11], 1'b0, 1'b0, 1'b0, fvq[7], 1'b0};
      7'b01_00110, 7'b01_00111:
        o = {fvq[11], fvq[10], 1'b0, fvq[8], fvq[7], fvq[6]};
      7'b01_01001:
        o = {fvq[11], fvq[10], 1'b0, fvq[8], fvq[7], 1'b0};
      7'b01_01010:
        o = {fvq[11], 1'b0, fvq[9], fvq[8], fvq[7], fvq[6]};
      7'b01_01011, 7'b01_01100:
        o = {fvq[11], fvq[10], fvq[9], fvq[8], fvq[7], fvq[6]};
      7'b10_00000, 7'b10_00110, 7'b10_00111, 7'b10_01000,
      7'b10_01001:
        o = {fvq[11], fvq[10], 1'b0, fvq[8], 1'b0, 1'b0};
      7'b10_00001, 7'b10_00010:
        o = {fvq[11], fvq[10], fvq[9], fvq[8], 1'b0, 1'b0};
      7'b10_00011, 7'b10_00100, 7'b10_00101:
        o = {fvq[11], 1'b0, 1'b0, 1'b0, 1'b0, 1'b0};
      7'b10_01010:
        o = {fvq[11], 1'b0, 1'b0, fvq[8], 1'b0, fvq[6]};
      7'b10_01011:
        o = {fvq[11], fvq[10], fvq[9], fvq[8], fvq[7], 1'b0};
      7'b10_01100:
        o = {fvq[11], fvq[10], fvq[9], fvq[8], fvq[7], fvq[6]};
      7'b11_00000, 7'b11_00010:
        o = {fvq[11], 1'b0, 1'b0, fvq[8], 1'b0, 1'b0};
      7'b11_00001:
        o = {fvq[11], 1'b0, 1'b0, fvq[8], 1'b0, 1'b0};
      7'b11_00011:
        o = {1'b0, 1'b0, 1'b0, fvq[8], 1'b0, 1'b0};
      7'b11_00100, 7'b11_00101:
        o = {fvq[11], 1'b0, 1'b0, 1'b0, 1'b0, 1'b0};
      7'b11_00110:
        o = {fvq[11], fvq[10], 1'b0, 1'b0, 1'b0, 1'b0};
      7'b11_00111:
        o = {fvq[11], fvq[10], fvq[9], fvq[8], fvq[7], 1'b0};
      7'b11_10100:
        o = {fvq[11], 1'b0, 1'b0, fvq[8], 1'b0, 1'b0};
      default: o = '0;
    endcase
    return o;
  endfunction

endmodule
/* verilator lint_on UNUSED */
