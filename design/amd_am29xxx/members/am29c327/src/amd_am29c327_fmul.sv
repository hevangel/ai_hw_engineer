/* verilator lint_off UNUSED */
// Am29C327 wide floating-point multiplier submodule.
module amd_am29c327_fmul (
  input  logic [87:0]  in_a,
  input  logic [87:0]  in_b,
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
  function automatic logic [145:0] fp_mul_w(input logic [87:0] a, input logic [87:0] b);
    logic [145: 0] r;
    logic [2 * MW - 1: 0] prod;
    logic [AW : 0] mwin;
    logic _ret;
    _ret = 1'b0;
    fp_mul_w = '0;
    `WR_KIND(r) = K_ZERO;
    `WR_SIGN(r) = 1'b0;
    `WR_EXP_L(r) = '0;
    `WR_EF(r) = '0;
    `WR_FRAC(r) = '0;
    `WR_STICKY(r) = 1'b0;
    if (`OP_KIND(a) == K_ZERO || `OP_KIND(b) == K_ZERO) begin
      `WR_KIND(r) = K_ZERO;
      `WR_SIGN(r) = `OP_SIGN(a) ^ `OP_SIGN(b);
      begin
        fp_mul_w = r;
        _ret = 1'b1;
      end
    end
    if (!_ret) begin
      prod = `OP_FRAC(a) * `OP_FRAC(b);
      mwin = (AW + 1)'(prod) << (32' (AW) + 1 - 2 * MW);
      r = norm_full(`OP_SIGN(a) ^ `OP_SIGN(b), 15' (`OP_EXP(a)) + 15' (`OP_EXP(b)) + 15'sd1, mwin, 1'b0);
      begin
        fp_mul_w = r;
        _ret = 1'b1;
      end
    end
  endfunction
  always_comb w = fp_mul_w(in_a, in_b);
endmodule
/* verilator lint_on UNUSED */
