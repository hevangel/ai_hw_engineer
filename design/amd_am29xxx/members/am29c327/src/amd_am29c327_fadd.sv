/* verilator lint_off UNUSED */
// Am29C327 wide floating-point adder submodule.
module amd_am29c327_fadd (
  input  logic [145:0] in_a,
  input  logic [145:0] in_b,
  input  logic         in_negb,
  input  logic         in_ap,
  input  logic         in_ieee,
  input  logic         in_rminf,
  output logic [145:0] w
);
  `include "amd_am29c327_defs.svh"
  `include "amd_am29c327_fmts.svh"
  function automatic logic [145:0] norm_full(input logic sign,
                                      input logic signed [14:0] sx,
                                      input logic [AW:0] m,
                                      input logic st);
    logic [145: 0] r;
    int unsigned k;
    int signed e3;
    logic [AW : 0] msk;
    logic _ret;
    _ret = 1'b0;
    norm_full = '0;
    `WR_KIND(r) = K_NUM;
    `WR_SIGN(r) = sign;
    `WR_EXP_L(r) = sx;
    `WR_EF(r) = '0;
    `WR_FRAC(r) = '0;
    `WR_STICKY(r) = st;
    if (m == '0) begin
      `WR_KIND(r) = K_ZERO;
      `WR_SIGN(r) = 1'b0;
      begin
        norm_full = r;
        _ret = 1'b1;
      end
    end
    if (!_ret) begin
      k = '0;
      for (int i = 0; i <= AW; i++)
        if (m[i]) begin
          k = 32' (i);
        end
      e3 = int'(sx) + int'(k) - AW;
      `WR_EXP_L(r) = 15' (e3);
`ifdef ALUDBG
      $display("NORM k=%0d sx=%0d exp=%0d mtop=%h", k, sx, `WR_EXP(r), m[AW -: 6]);
`endif
      if (k >= FW) begin
        `WR_FRAC(r) = FW'(m >> (k - FW + 1));
        msk = (AW + 1)'(1) << (k - FW + 1);
        `WR_STICKY(r) = st | (| (m & (msk - 1'b1)));
      end else begin
        `WR_FRAC(r) = FW'(m) << (FW - 1 - k);
      end
      begin
        norm_full = r;
        _ret = 1'b1;
      end
    end
  endfunction
  function automatic logic [145:0] fp_add_w(input logic [145:0] a, input logic [145:0] b,
                                     input logic negb, input logic ap,
                                     input logic ieee, input logic rminf);
    logic [145: 0] r;
    logic signed [14: 0] ea, eb, d;
    logic [FW - 1: 0] fa, fbv;
    logic sa, sb, s2;
    logic [AW : 0] na, nb, nsum;
    logic st;
    logic zsign;
    logic _ret;
    _ret = 1'b0;
    fp_add_w = '0;
    `WR_KIND(r) = K_ZERO;
    `WR_SIGN(r) = 1'b0;
    `WR_EXP_L(r) = '0;
    `WR_EF(r) = '0;
    `WR_FRAC(r) = '0;
    `WR_STICKY(r) = 1'b0;
    sb = negb ? ~`WR_SIGN(b) : `WR_SIGN(b);
    zsign = ieee && ((`WR_SIGN(a) & sb) || ((`WR_SIGN(a) != sb) && rminf));
    if (`WR_KIND(a) == K_INF && `WR_KIND(b) == K_INF) begin
      if (ap && `WR_SIGN(a) == sb) begin
        `WR_KIND(r) = K_INF;
        `WR_SIGN(r) = `WR_SIGN(a);
      end else begin
        `WR_KIND(r) = K_NANQ;
      end
      begin
        fp_add_w = r;
        _ret = 1'b1;
      end
    end
    if (!_ret) begin
      if (`WR_KIND(a) == K_INF) begin
        `WR_KIND(r) = K_INF;
        `WR_SIGN(r) = `WR_SIGN(a);
        begin
          fp_add_w = r;
          _ret = 1'b1;
        end
      end
      if (!_ret) begin
        if (`WR_KIND(b) == K_INF) begin
          `WR_KIND(r) = K_INF;
          `WR_SIGN(r) = sb;
          begin
            fp_add_w = r;
            _ret = 1'b1;
          end
        end
        if (!_ret) begin
          if (`WR_KIND(a) == K_ZERO && `WR_KIND(b) == K_ZERO) begin
            `WR_SIGN(r) = zsign;
            `WR_EXP_L(r) = (`WR_EF(a) > `WR_EF(b)) ? 15' (`WR_EF(a)) : 15' (`WR_EF(b));
            begin
              fp_add_w = r;
              _ret = 1'b1;
            end
          end
          if (!_ret) begin
            if (`WR_KIND(a) == K_ZERO) begin
              `WR_KIND(r) = K_NUM;
              `WR_SIGN(r) = sb;
              `WR_EXP_L(r) = `WR_EXP(b);
              `WR_FRAC(r) = `WR_FRAC(b);
              `WR_STICKY(r) = `WR_STICKY(b);
              begin
                fp_add_w = r;
                _ret = 1'b1;
              end
            end
            if (!_ret) begin
              if (`WR_KIND(b) == K_ZERO) begin
                `WR_KIND(r) = K_NUM;
                `WR_SIGN(r) = `WR_SIGN(a);
                `WR_EXP_L(r) = `WR_EXP(a);
                `WR_FRAC(r) = `WR_FRAC(a);
                `WR_STICKY(r) = `WR_STICKY(a);
                begin
                  fp_add_w = r;
                  _ret = 1'b1;
                end
              end
              if (!_ret) begin
                if (`WR_EXP(a) >= `WR_EXP(b)) begin
                  ea = `WR_EXP(a);
                  eb = `WR_EXP(b);
                  fa = `WR_FRAC(a);
                  fbv = `WR_FRAC(b);
                  sa = `WR_SIGN(a);
                  s2 = sb;
                end else begin
                  ea = `WR_EXP(b);
                  eb = `WR_EXP(a);
                  fa = `WR_FRAC(b);
                  fbv = `WR_FRAC(a);
                  sa = sb;
                  s2 = `WR_SIGN(a);
                end
                d = ea - eb;
`ifdef ALUDBG
                $display("ADDW `WR_EXP_L(a) =%0d `WR_EXP_L(b) =%0d ea=%0d eb=%0d d=%0d `WR_KIND(a)=%0d `WR_KIND(b)=%0d", `WR_EXP(a), `WR_EXP(b), ea, eb, d, `WR_KIND(a), `WR_KIND(b));
`endif
                na = (AW + 1)'(fa) << (32' (AW) - 32' (FW));
                st = 1'b0;
                if (d == 0) begin
                  nb = (AW + 1)'(fbv) << (32' (AW) - 32' (FW));
                end else if (d >= 15' (AW - FW)) begin
                  nb = (| fbv | `WR_STICKY(b)) ? (AW + 1)'(1) : '0;
                  st = | fbv | `WR_STICKY(b);
                end else begin
                  nb = ((AW + 1)'(fbv) << (32' (AW) - 32' (FW))) >> 32' (d);
                  st = `WR_STICKY(b);
                end
`ifdef ALUDBG
                $display("ADDW2 fa117=%b fa116=%b fbv117=%b na3199=%b na3198=%b nb3199=%b nb2704=%b sa=%b s2=%b d=%0d", fa[117], fa[116], fbv[117], na[AW], na[AW - 1], nb[AW], nb[0], sa, s2, d);
`endif
                if (sa == s2) begin
                  nsum = na + nb;
                  `WR_SIGN(r) = sa;
                end else if (na >= nb) begin
                  nsum = na - nb;
                  `WR_SIGN(r) = sa;
                end else begin
                  nsum = nb - na;
                  `WR_SIGN(r) = s2;
                end
                if (d >= 15' (AW - FW) && sa == s2) begin
                  nsum = na;
                end
                r = norm_full(`WR_SIGN(r), ea + 15'sd1, nsum, st);
                if (`WR_KIND(r) == K_ZERO) begin
                  `WR_SIGN(r) = zsign;
                  `WR_EXP_L(r) = (`WR_EF(a) > `WR_EF(b)) ? 15' (`WR_EF(a)) : 15' (`WR_EF(b));
                end
`ifdef ALUDBG
                $display("ADDW3 nsum3199=%b nsum3198=%b kind=%0d", nsum[AW], nsum[AW - 1], `WR_KIND(r));
`endif
                begin
                  fp_add_w = r;
                  _ret = 1'b1;
                end
              end
            end
          end
        end
      end
    end
  endfunction
  always_comb w = fp_add_w(in_a, in_b, in_negb, in_ap, in_ieee, in_rminf);
endmodule
/* verilator lint_on UNUSED */
