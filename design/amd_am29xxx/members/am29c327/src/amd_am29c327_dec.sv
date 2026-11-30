/* verilator lint_off UNUSED */
// Am29C327 operand decoder submodule.
module amd_am29c327_dec (
  input  logic [2:0]  in_f,
  input  logic [63:0] in_w,
  output logic [87:0] op
);
  `include "amd_am29c327_defs.svh"
  `include "amd_am29c327_fmts.svh"
  function automatic logic [87:0] decode_op(input logic [2:0] f, input logic [63:0] w);
    logic [87:0] o;
    logic sign;
    logic [63:0] sw;
    int unsigned base, eb, fb;
    logic signed [12:0] bias;
    logic [10:0] e;
    logic [55:0] fr;
    logic [5:0]  k;
    `OP_KIND(o) = K_NUM;
    // every operand carries its sign bit: numbers, infinities, NaNs,
    // zeros (IEEE -0) and DEC reserved operands alike
    `OP_SIGN(o) = w[63];
    `OP_DEN(o) = 1'b0;
    `OP_EXP_L(o) = '0;
    `OP_FRAC(o) = '0;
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
        if (fr == '0) `OP_KIND(o) = K_INF;
        else begin
          `OP_KIND(o) = fr[fb-1] ? K_NANQ : K_NANS;
          // the payload rides in frac as 1.f so it survives conversion
          `OP_FRAC(o) = (MW'(1) << (MW - 1)) |
                   (MW'(fr) << (32'(MW) - 1 - fb));
        end
      end else if (e == '0) begin
        if (fr == '0) `OP_KIND(o) = K_ZERO;
        else begin
          // denormal: normalize fr's leading one (value = 0.f*2^(1-bias));
          // den marks the operand so the scale operations read the
          // denormal's unbiased exponent (emin) rather than the
          // normalized value exponent
          logic [5:0] kd;
          kd = '0;
          for (int q = 0; q < 56; q++) if (fr[q]) kd = 6'(q);
          `OP_KIND(o) = K_NUM;
          `OP_DEN(o) = 1'b1;
          // value = fr x 2^(1-bias-fb); the leading one at kd
          // gives 1.f' x 2^(1-bias+kd-fb)
          `OP_EXP_L(o) = 13'sd1 - bias + 13'(kd) - 13'(fb);
          `OP_FRAC(o) = MW'(fr) << (32'(MW) - 1 - 32'(kd));
        end
        end else begin
          `OP_KIND(o) = K_NUM;
          `OP_EXP_L(o) = 13'(e) - bias;
          // implicit 1 at MW-1; the fb-bit field directly below it
          `OP_FRAC(o) = (MW'(1) << (MW - 1)) |
                   (MW'(fr) << (32'(MW) - 1 - fb));
        end
    end else if (fmt_is_dec(f)) begin
      if (e == '0) begin
        `OP_KIND(o) = sign ? K_RES : K_ZERO;
        `OP_SIGN(o) = sign;
      end else begin
        `OP_KIND(o) = K_NUM;
        `OP_EXP_L(o) = 13'(e) - bias - 13'sd1;
        `OP_FRAC(o) = (MW'(1) << (MW - 1)) |
                 (MW'(fr) << (32'(MW) - 1 - fb));
      end
    end else begin
      // IBM: value = fr * 2^(4e-252-fb); normalize by fr's leading one
      if (fr == '0) begin
        `OP_KIND(o) = K_ZERO;
        `OP_SIGN(o) = sign;
        `OP_EF(o) = e[7:0];                 // BS cancelled sums keep it
      end else begin
        k = '0;
        for (int i = 0; i < 56; i++) if (fr[i]) k = 6'(i);
        `OP_KIND(o) = K_NUM;
        // base-2 scientific exponent: value = 1.f * 2^(4e - 256 - fb + k)
        `OP_EXP_L(o) = 13'(e) * 13'sd4 - 13'sd256 - 13'(fb) + 13'(k);
        `OP_EF(o) = e[7:0];
        `OP_FRAC(o) = MW'(fr) << (61 - 32'(k));
      end
    end
    decode_op = o;
  endfunction
  always_comb op = decode_op(in_f, in_w);
endmodule
/* verilator lint_on UNUSED */
