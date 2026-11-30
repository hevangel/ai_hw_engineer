// Am29C327 CMOS FP processor — combinational ALU core.
//
// Exact fixed-point arithmetic using shared single decoder/mul/add/encode
// datapath units (plain Yosys-0.71-compatible SystemVerilog).
/* verilator lint_off UNUSED */
module amd_am29c327_alu (
  input  logic [29:0] instr,
  input  logic [15:0] mode_i,
  input  logic [63:0] pw, qw, tw,
  input  logic        pp, qp, tp,
  input  logic        t_ov_valid,
  input  logic [63:0] t_ov_word,
  input  logic        t_ov_prec,
  output logic [71:0] res
);
  `include "amd_am29c327_defs.svh"
  `include "amd_am29c327_fmts.svh"
  function automatic logic signed [63:0] decode_int(input logic [63:0] w,
                                                    input logic single);
    logic _ret;
    _ret = 1'b0;
    decode_int = '0;
    if (single) begin
      decode_int = { { 32 { w[31] } }, w[31: 0] };
      _ret = 1'b1;
    end
    if (!_ret) begin
      begin
        decode_int = 64' (w);
        _ret = 1'b1;
      end
    end
  endfunction

  // ================================================================ sign change
  function automatic logic [87:0] sign_change_fp(input logic [87:0] v, input logic [1:0] sel);
    logic [87:0] r;
    r = v;
    case (sel)
      2'd1: `OP_SIGN(r) = ~`OP_SIGN(v);
      2'd2: `OP_SIGN(r) = 1'b0;
      2'd3: `OP_SIGN(r) = 1'b1;
      default: `OP_SIGN(r) = `OP_SIGN(v);
    endcase
    sign_change_fp = r;
  endfunction

  // ================================================================ normalize
  // value = m * 2^(sx-127); result mant in [1,2), frac = 118 bits after
  // the implicit 1 with sticky folded from below
  function automatic logic [145:0] norm_wide(input logic sign,
                                      input logic signed [14:0] sx,
                                      input logic [127:0] m,
                                      input logic st);
    logic [145: 0] r;
    logic [6: 0] k;
    logic [127: 0] t;
    logic _ret;
    _ret = 1'b0;
    norm_wide = '0;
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
        norm_wide = r;
        _ret = 1'b1;
      end
    end
    if (!_ret) begin
      k = '0;
      for (int i = 0; i < 128; i++)
        if (m[i]) begin
          k = 7' (i);
        end
      t = m << (127 - k);
      `WR_EXP_L(r) = sx - 15'sd127 + 15' (k);
      `WR_FRAC(r) = t[127: 10];
      `WR_STICKY(r) = st | (| t[9: 0]);
      begin
        norm_wide = r;
        _ret = 1'b1;
      end
    end
  endfunction

  function automatic logic fp_equal(input logic [87:0] a, input logic [87:0] b);
    logic _ret;
    _ret = 1'b0;
    fp_equal = '0;
    if (`OP_KIND(a) == K_ZERO && `OP_KIND(b) == K_ZERO) begin
      fp_equal = 1'b1;
      _ret = 1'b1;
    end
    if (!_ret) begin
      if (`OP_KIND(a) != K_NUM || `OP_KIND(b) != K_NUM) begin
        fp_equal = 1'b0;
        _ret = 1'b1;
      end
      if (!_ret) begin
        if (`OP_SIGN(a) != `OP_SIGN(b)) begin
          fp_equal = 1'b0;
          _ret = 1'b1;
        end
        if (!_ret) begin
          if (`OP_EXP(a) != `OP_EXP(b)) begin
            fp_equal = 1'b0;
            _ret = 1'b1;
          end
          if (!_ret) begin
            begin
              fp_equal = `OP_FRAC(a) == `OP_FRAC(b);
              _ret = 1'b1;
            end
          end
        end
      end
    end
  endfunction

  function automatic logic fp_greater(input logic [87:0] a, input logic [87:0] b);
    logic _ret;
    _ret = 1'b0;
    fp_greater = '0;
    if (`OP_KIND(a) == K_NUM && `OP_KIND(b) == K_NUM) begin
      if (`OP_SIGN(a) != `OP_SIGN(b)) begin
        fp_greater = ~`OP_SIGN(a);
        _ret = 1'b1;
      end
      if (!_ret) begin
        if (`OP_EXP(a) != `OP_EXP(b)) begin
          fp_greater = `OP_SIGN(a) ? (`OP_EXP(a) < `OP_EXP(b)) : (`OP_EXP(a) > `OP_EXP(b));
          _ret = 1'b1;
        end
        if (!_ret) begin
          begin
            fp_greater = `OP_SIGN(a) ? (`OP_FRAC(a) < `OP_FRAC(b)) : (`OP_FRAC(a) > `OP_FRAC(b));
            _ret = 1'b1;
          end
        end
      end
    end
    if (!_ret) begin
      if (`OP_KIND(a) == K_INF && `OP_KIND(b) == K_INF) begin
        fp_greater = (`OP_SIGN(a) == 1'b0) && (`OP_SIGN(b) == 1'b1);
        _ret = 1'b1;
      end
      if (!_ret) begin
        if (`OP_KIND(a) == K_INF) begin
          fp_greater = `OP_SIGN(a) == 1'b0;
          _ret = 1'b1;
        end
        if (!_ret) begin
          if (`OP_KIND(b) == K_INF) begin
            fp_greater = `OP_SIGN(b) == 1'b1;
            _ret = 1'b1;
          end
          if (!_ret) begin
            if (`OP_KIND(a) == K_ZERO && `OP_KIND(b) == K_ZERO) begin
              fp_greater = 1'b0;
              _ret = 1'b1;
            end
            if (!_ret) begin
              if (`OP_KIND(a) == K_ZERO) begin
                fp_greater = `OP_SIGN(b) == 1'b1;
                _ret = 1'b1;
              end
              if (!_ret) begin
                if (`OP_KIND(b) == K_ZERO) begin
                  fp_greater = `OP_SIGN(a) == 1'b0;
                  _ret = 1'b1;
                end
                if (!_ret) begin
                  begin
                    fp_greater = 1'b0;
                    _ret = 1'b1;
                  end
                end
              end
            end
          end
        end
      end
    end
  endfunction

  function automatic logic fp_less(input logic [87:0] a, input logic [87:0] b);
    if (`OP_KIND(a) == K_ZERO && `OP_KIND(b) == K_ZERO) fp_less = 1'b0;
    else fp_less = fp_greater(b, a);
  endfunction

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
    fp_shift_round_int = out;
  endfunction

  function automatic logic [76:0] fp_to_int_core(input logic [87:0] t, input logic [2:0] sf,
                                            input logic signed [14:0] scale,
                                            input logic [15:0] malu,
                                            input logic [29:0] inst);
    logic [76: 0] o;
    logic sign;
    logic [65: 0] ir;
    logic [63: 0] n, lim;
    logic signed [15: 0] sh;
    logic _ret;
    _ret = 1'b0;
    fp_to_int_core = '0;
    `FO_WORD(o) = '0;
    `FO_FV(o) = '0;
    if (`OP_KIND(t) == K_NANQ || `OP_KIND(t) == K_NANS || `OP_KIND(t) == K_RES || `OP_KIND(t) == K_INF) begin
      `FO_FV(o) [6] = ~fmt_is_ibm(sf);
      `FO_FV(o) [7] = (`OP_KIND(t) == K_NANQ || `OP_KIND(t) == K_NANS || `OP_KIND(t) == K_RES);
      `FO_FV(o) [11] = 1'b1;
      begin
        fp_to_int_core = o;
        _ret = 1'b1;
      end
    end
    if (!_ret) begin
      if (`OP_KIND(t) == K_ZERO) begin
        `FO_FV(o) [11] = 1'b1;
        begin
          fp_to_int_core = o;
          _ret = 1'b1;
        end
      end
      if (!_ret) begin
        sign = `OP_SIGN(t);
        sh = 16' (`OP_EXP(t)) + 16' (scale);
        ir = fp_shift_round_int(`OP_FRAC(t), sh, `IN_RMS(instr), sign);
        n = ir[63: 0];
        `FO_FV(o) [10] = ir[64];
        `FO_FV(o) [12] = sign;
        `FO_FV(o) [11] = (n == 0);
        lim = `IN_RPR(inst) ? 64'h0000_0000_8000_0000: 64'h8000_0000_0000_0000;
        if (ir[65] || (`IN_RPR(inst) && n >= 64'h0000_0000_8000_0000)) begin
          `FO_FV(o) [8] = 1'b1;
          n = sign ? lim : (lim - 1'b1);
        end else begin
          n = sign ? - 64' (n) : n;
        end
        `FO_WORD(o) = `IN_RPR(inst) ? { { 32 { n[31] } }, n[31: 0] } : n;
`ifdef ALUDBG
        $display("FTOI `OP_KIND(t)=%0d `OP_EXP_L(t) =%0d sh=%0d ir=%04h n=%0h fv=%03h", `OP_KIND(t), `OP_EXP(t), sh, ir, n, `FO_FV(o));
`endif
        begin
          fp_to_int_core = o;
          _ret = 1'b1;
        end
      end
    end
  endfunction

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
    sign_change_int = r;
  endfunction

  // Integer shift length: a two's-complement value in the LSBs of Q
  // (6 bits single, 7 bits double precision).
  function automatic int signed int_shift_len(input logic signed [63:0] q,
                                              input logic single);
    logic _ret;
    _ret = 1'b0;
    int_shift_len = '0;
    if (single) begin
      int_shift_len = int'($signed (q[5: 0]));
      _ret = 1'b1;
    end
    if (!_ret) begin
      begin
        int_shift_len = int'($signed (q[6: 0]));
        _ret = 1'b1;
      end
    end
  endfunction

  // integer shifts; sh is the two's-complement shift length
  function automatic logic [63:0] int_shift(
      input logic signed [63:0] p, input int signed sh,
      input logic single, input logic arith);
    logic signed [63: 0] sv;
    logic [63: 0] mask;
    logic _ret;
    _ret = 1'b0;
    int_shift = '0;
    mask = single ? 64'h0000_0000_FFFF_FFFF: { 64 { 1'b1 } };
    if (single) begin
      sv = { { 32 { p[31] } }, p[31: 0] };
      if (sh >= 0) begin
        begin
          int_shift = (arith ? 64' (sv >>> sh) : 64' ({ 32'b0, p[31: 0] } >> sh)) & mask;
          _ret = 1'b1;
        end
      end
      if (!_ret) begin
        begin
          int_shift = 64' ({ 32'b0, p[31: 0] } << (- sh)) & mask;
          _ret = 1'b1;
        end
      end
    end
    if (!_ret) begin
      if (sh >= 0) begin
        begin
          int_shift = arith ? 64' (p >>> sh) : 64' (p >> sh);
          _ret = 1'b1;
        end
      end
      if (!_ret) begin
        begin
          int_shift = 64' (p <<< (- sh));
          _ret = 1'b1;
        end
      end
    end
  endfunction

  // funnel shift: the triple-width P-T-P arrangement logically shifted by
  // the two's-complement shift length (negative = left); the result field
  // is the one initially aligned with T
  function automatic logic [63:0] int_funnel(
      input logic [63:0] p, input logic [63:0] t, input int signed sh,
      input logic single);
    logic [191: 0] wide;
    logic [63: 0] mask;
    logic _ret;
    _ret = 1'b0;
    int_funnel = '0;
    mask = single ? 64'h0000_0000_FFFF_FFFF: { 64 { 1'b1 } };
    if (single) begin
      wide = { 96'b0, p[31: 0], t[31: 0], p[31: 0] };
    end else begin
      wide = { p, t, p };
    end
    if (sh >= 0) begin
      int_funnel = 64' (wide >> sh) & mask;
      _ret = 1'b1;
    end
    if (!_ret) begin
      begin
        int_funnel = 64' (wide << (- sh)) & mask;
        _ret = 1'b1;
      end
    end
  endfunction

  // integer multiply result window. MF selects the LSBs or MSBs, shifted
  // left one place when format-adjusted. A 32x32 product leaves the upper
  // half of the window empty for a double result (assumption ledger).
  function automatic logic [63:0] int_mul_select(
      input logic [127:0] prod, input logic [1:0] mf, input logic rpr,
      input logic narrow);
    logic [127: 0] v;
    logic _ret;
    _ret = 1'b0;
    int_mul_select = '0;
    v = mf[0] ? (prod << 1) : prod;
    if (mf[1]) begin
      if (narrow) begin
        if (rpr) begin
          int_mul_select = { 32'b0, 32' (v >> 32) };
          _ret = 1'b1;
        end
        if (!_ret) begin
          begin
            int_mul_select = 64'b0;
            _ret = 1'b1;
          end
        end
      end
      if (!_ret) begin
        if (rpr) begin
          int_mul_select = { 32'b0, 32' (v >> 64) };
          _ret = 1'b1;
        end
        if (!_ret) begin
          begin
            int_mul_select = 64' (v >> 64);
            _ret = 1'b1;
          end
        end
      end
    end
    if (!_ret) begin
      if (rpr) begin
        int_mul_select = { 32'b0, v[31: 0] };
        _ret = 1'b1;
      end
      if (!_ret) begin
        begin
          int_mul_select = v[63: 0];
          _ret = 1'b1;
        end
      end
    end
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
    logic _ret;
    _ret = 1'b0;
    sign_block_select = '0;
    if ((co == 5'd0 || co == 5'd4 || co == 5'd5) && siq[1]) begin
      begin
        sign_block_select = siq[0] ? SG_SIGNT : SG_SIGNP;
        _ret = 1'b1;
      end
    end
    if (!_ret) begin
      begin
        sign_block_select = { 1'b0, sif };
        _ret = 1'b1;
      end
    end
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
  // Am29C327 Table 6 (page 4-163): 3-bit fam = 000 IEEE, 001 DEC F/D,
  // 010 DEC G, 011 IBM, 100 Integer / Move / Load Mode.
  function automatic logic [27:0] flag_row(input logic [7:0] famco);
    logic [27:0] r;
    case (famco)
      // IEEE
      8'b000_00000, 8'b000_00001, 8'b000_00010,
      8'b000_01011, 8'b000_01100:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_I};
      8'b000_01000:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_R, FL_I};
      8'b000_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_UN, FL_R, FL_I};
      8'b000_00100, 8'b000_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_R, FL_I};
      8'b000_00110, 8'b000_00111, 8'b000_01001:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_R, FL_I};
      8'b000_01010:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_R, FL_I};
      // DEC F / D
      8'b001_00000, 8'b001_01001:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_R, FL_NONE};
      8'b001_00001, 8'b001_00010:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_NONE};
      8'b001_01000:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_R, FL_NONE};
      8'b001_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_UN, FL_R, FL_NONE};
      8'b001_00100, 8'b001_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_R, FL_NONE};
      8'b001_00110, 8'b001_00111:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_R, FL_I};
      8'b001_01010:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_R, FL_I};
      8'b001_01011, 8'b001_01100:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_I};
      // DEC G
      8'b010_00000, 8'b010_00001, 8'b010_00010:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_NONE};
      8'b010_01000:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_R, FL_NONE};
      8'b010_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_UN, FL_R, FL_NONE};
      8'b010_00100, 8'b010_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_R, FL_NONE};
      8'b010_00110, 8'b010_00111:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_R, FL_I};
      8'b010_01001:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_R, FL_NONE};
      8'b010_01010:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_R, FL_I};
      8'b010_01011, 8'b010_01100:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_I};
      // IBM
      8'b011_00000, 8'b011_00110, 8'b011_00111, 8'b011_01001:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_V, FL_NONE, FL_NONE};
      8'b011_00001, 8'b011_00010:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_NONE, FL_NONE};
      8'b011_01000:
        r = {FL_S, FL_Z, FL_NONE, FL_U, FL_V, FL_NONE, FL_NONE};
      8'b011_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_NONE, FL_NONE, FL_NONE};
      8'b011_00100, 8'b011_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_NONE, FL_NONE};
      8'b011_01010:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_V, FL_NONE, FL_I};
      8'b011_01011:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_NONE};
      8'b011_01100:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_I};
      // integer / MOVE P / LOAD MODE
      8'b100_00000, 8'b100_00010:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_V, FL_NONE, FL_NONE};
      8'b100_00001:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_V, FL_NONE, FL_C};
      8'b100_00011:
        r = {FL_S, FL_EQ, FL_GT, FL_LT, FL_V, FL_NONE, FL_C};
      8'b100_00100, 8'b100_00101:
        r = {FL_S, FL_Z, FL_NONE, FL_W, FL_NONE, FL_NONE, FL_NONE};
      8'b100_00110:
        r = {FL_S, FL_Z, FL_X, FL_NONE, FL_NONE, FL_NONE, FL_NONE};
      8'b100_00111:
        r = {FL_S, FL_Z, FL_X, FL_U, FL_V, FL_R, FL_NONE};
      8'b100_10000, 8'b100_10001, 8'b100_10010, 8'b100_10011, 8'b100_10101:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_NONE, FL_NONE, FL_NONE};
      8'b100_10100:
        r = {FL_S, FL_Z, FL_NONE, FL_NONE, FL_V, FL_NONE, FL_NONE};
      8'b100_11000:
        r = {FL_S, FL_NONE, FL_NONE, FL_NONE, FL_NONE, FL_NONE, FL_NONE};
      default: r = '0;
    endcase
    flag_row = r;
  endfunction

  function automatic logic [6:0] flag_place(input logic [2:0] fam,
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
    flag_place = o;
  endfunction
  // Pre-encode preparation for int_to_fp (CO 00110/00111 int)
  function automatic logic [226:0] int_to_fp_prep(
      input logic signed [63:0] iv,
      input logic signed [14:0] scale,
      input logic [15:0] malu,
      input logic [29:0] inst);
    logic [2:0]   f;
    logic [67:0]  enc;
    logic [145:0] v;
    logic         sign;
    logic [127:0] m;
    logic [76:0]  eo;
    f = fmt_for(`MA_PFF(malu), `IN_RPR(inst));
    eo = '0;
    v = '0;
    if (iv == 0) begin
      enc = enc_zero(f, 1'b0);
      `FO_WORD(eo) = enc[63:0];
      `FO_FV(eo)[11] = 1'b1;
      `FO_FV(eo)[12] = enc[63];
      int_to_fp_prep = {1'b0, v, f, eo};
    end else begin
      sign = iv[63];
      m = sign ? 128'(-64'(iv)) : 128'(iv);
      v = norm_wide(sign, 15'sd127 + scale, m, 1'b0);
      int_to_fp_prep = {1'b1, v, f, eo};
    end
  endfunction

  // Pre-encode preparation for fp_round_integral (CO 01001 FP)
  function automatic logic [224:0] fp_round_integral_prep(
      input logic [87:0] t,
      input logic [2:0]  f,
      input logic [2:0]  rms);
    logic [76:0]  eo;
    logic [65:0]  ir;
    logic [63:0]  n;
    logic [145:0] v;
    logic [67:0]  enc;
    logic signed [15:0] sh;
    eo = '0;
    v = '0;
    if (`OP_KIND(t) != K_NUM) begin
      if (`OP_KIND(t) == K_INF) begin
        if (fmt_is_ieee(f))      enc = enc_inf(f, `OP_SIGN(t));
        else if (fmt_is_dec(f))  enc = enc_res(f);
        else                     enc = enc_zero(f, `OP_SIGN(t));
        `FO_WORD(eo) = enc[63:0];
        `FO_FV(eo)[12] = fmt_is_ieee(f) ? `OP_SIGN(t) : 1'b0;
        `FO_FV(eo)[7]  = fmt_is_dec(f);
      end else if (`OP_KIND(t) == K_ZERO) begin
        enc = enc_zero(f, `OP_SIGN(t));
        `FO_WORD(eo) = enc[63:0];
        `FO_FV(eo)[11] = 1'b1;
        `FO_FV(eo)[12] = `OP_SIGN(t) & fmt_is_ieee(f);
      end else begin
        if (fmt_is_ieee(f)) begin
          `FO_WORD(eo) = enc_nan_w(t, f);
          `FO_FV(eo)[12] = enc_nan_s(t, f);
        end else if (fmt_is_dec(f)) begin
          `FO_WORD(eo) = enc_res_w(f);
          `FO_FV(eo)[12] = enc_res_s(f);
        end else begin
          `FO_WORD(eo) = 64'b0;
          `FO_FV(eo)[12] = 1'b0;
        end
        `FO_FV(eo)[7] = 1'b1;
        `FO_FV(eo)[6] = (`OP_KIND(t) == K_NANS);
      end
      fp_round_integral_prep = {1'b0, v, 1'b0, eo};
    end else begin
      sh = 16'(`OP_EXP(t));
      ir = fp_shift_round_int(`OP_FRAC(t), sh, rms, `OP_SIGN(t));
      if (ir[65]) begin
        v = to_wres(t);
        fp_round_integral_prep = {1'b1, v, ir[64], eo};
      end else begin
        n = ir[63:0];
        if (n == 0) begin
          enc = enc_zero(f, `OP_SIGN(t));
          `FO_WORD(eo) = enc[63:0];
          `FO_FV(eo)[12] = enc[63];
          `FO_FV(eo)[11] = 1'b1;
          `FO_FV(eo)[10] = ir[64];
          fp_round_integral_prep = {1'b0, v, ir[64], eo};
        end else begin
          v = norm_wide(`OP_SIGN(t), 15'sd127, 128'(n), 1'b0);
          fp_round_integral_prep = {1'b1, v, ir[64], eo};
        end
      end
    end
  endfunction

  // Pre-encode preparation for fp_recip_seed (CO 01010 FP)
  function automatic logic [223:0] fp_recip_seed_prep(
      input logic [87:0] p,
      input logic [2:0]  fs,
      input logic [2:0]  f);
    logic [76:0]  eo;
    logic [145:0] v;
    logic [67:0]  enc;
    int unsigned  r4, ip, k, sm16, fl2, fpart;
    int signed    e4;
    eo = '0;
    v = '0;
    if (`OP_KIND(p) == K_NANQ || `OP_KIND(p) == K_NANS || `OP_KIND(p) == K_RES) begin
      `FO_WORD(eo) = enc_special_w(p, f);
      `FO_FV(eo)[12] = enc_special_s(p, f);
      `FO_FV(eo)[7]  = 1'b1;
      `FO_FV(eo)[6]  = (`OP_KIND(p) == K_NANS);
      fp_recip_seed_prep = {1'b0, v, eo};
    end else if (`OP_KIND(p) == K_ZERO) begin
      if (fmt_is_ieee(f)) begin
        `FO_WORD(eo) = enc_inf_w(f, `OP_SIGN(p));
        `FO_FV(eo)[12] = `OP_SIGN(p);
      end else if (fmt_is_dec(f)) begin
        `FO_WORD(eo) = enc_res_w(f);
        `FO_FV(eo)[12] = enc_res_s(f);
        `FO_FV(eo)[7]  = 1'b1;
      end else begin
        `FO_WORD(eo) = 64'b0;
        `FO_FV(eo)[12] = 1'b0;
        `FO_FV(eo)[11] = 1'b1;
      end
      `FO_FV(eo)[6] = 1'b1;
      fp_recip_seed_prep = {1'b0, v, eo};
    end else if (`OP_KIND(p) == K_INF) begin
      enc = enc_zero(f, `OP_SIGN(p));
      `FO_WORD(eo) = enc[63:0];
      `FO_FV(eo)[11] = 1'b1;
      `FO_FV(eo)[12] = enc[63];
      fp_recip_seed_prep = {1'b0, v, eo};
    end else begin
      `WR_KIND(v) = K_NUM;
      `WR_SIGN(v) = `OP_SIGN(p);
      if (fmt_is_ibm(f)) begin
        r4 = 32'(`OP_EXP(p)) & 32'd3;
        ip = int'(`OP_FRAC(p) >> (MW - 1 - r4));
        k = ((`OP_FRAC(p) & ((62'd1 << (MW - 1 - r4)) - 1)) == '0) ? ip : ip + 1;
        sm16 = 16 / k;
        fl2 = sm16 >= 16 ? 4 : sm16 >= 8 ? 3 : sm16 >= 4 ? 2 : sm16 >= 2 ? 1 : 0;
        e4 = int'(`OP_EXP(p)) >>> 2;
        `WR_EXP_L(v) = 15'(-4 * (e4 + 1) + int'(fl2));
        fpart = sm16 - (32'd1 << fl2);
        `WR_FRAC(v) = (FW'(1) << (FW - 1)) | ((FW'(fpart)) << (FW - 1 - fl2));
      end else begin
        `WR_EXP_L(v) = `OP_DEN(p) ? (15'(fmt_bias(fs)) - 15'sd1) : -15'(`OP_EXP(p));
        `WR_FRAC(v) = FW'(1) << (FW - 1);
      end
      `WR_STICKY(v) = 1'b0;
      fp_recip_seed_prep = {1'b1, v, eo};
    end
  endfunction

  // Pre-encode preparation for fp_convert (CO 01011/01100 FP)
  function automatic logic [223:0] fp_convert_prep(
      input logic [87:0] v,
      input logic [2:0]  dst);
    logic [76:0]  eo;
    logic [145:0] w;
    eo = '0;
    w = '0;
    if (`OP_KIND(v) == K_NANQ || `OP_KIND(v) == K_NANS) begin
      `FO_WORD(eo) = enc_special_w(v, dst);
      `FO_FV(eo)[12] = enc_special_s(v, dst);
      `FO_FV(eo)[7]  = fmt_is_ieee(dst) || fmt_is_dec(dst);
      `FO_FV(eo)[6]  = (`OP_KIND(v) == K_NANS);
      fp_convert_prep = {1'b0, w, eo};
    end else if (`OP_KIND(v) == K_RES) begin
      `FO_WORD(eo) = enc_special_w(v, dst);
      `FO_FV(eo)[12] = enc_special_s(v, dst);
      `FO_FV(eo)[7]  = fmt_is_ieee(dst) || fmt_is_dec(dst);
      fp_convert_prep = {1'b0, w, eo};
    end else if (`OP_KIND(v) == K_INF) begin
      if (fmt_is_ieee(dst)) begin
        `FO_WORD(eo) = enc_inf_w(dst, `OP_SIGN(v));
        `FO_FV(eo)[12] = enc_inf_s(dst, `OP_SIGN(v));
      end else if (fmt_is_dec(dst)) begin
        `FO_WORD(eo) = enc_res_w(dst);
        `FO_FV(eo)[12] = enc_res_s(dst);
        `FO_FV(eo)[7]  = 1'b1;
        `FO_FV(eo)[8]  = 1'b1;
        `FO_FV(eo)[10] = 1'b1;
      end else begin
        `FO_FV(eo)[8]  = 1'b1;
        `FO_FV(eo)[10] = 1'b1;
      end
      fp_convert_prep = {1'b0, w, eo};
    end else if (`OP_KIND(v) == K_ZERO) begin
      `FO_WORD(eo) = enc_zero_w(dst, `OP_SIGN(v));
      `FO_FV(eo)[11] = 1'b1;
      `FO_FV(eo)[12] = `OP_SIGN(v) & fmt_is_ieee(dst);
      fp_convert_prep = {1'b0, w, eo};
    end else begin
      `WR_KIND(w) = K_NUM;
      `WR_SIGN(w) = `OP_SIGN(v);
      `WR_EXP_L(w) = 15'(`OP_EXP(v));
      `WR_FRAC(w) = FW'(`OP_FRAC(v)) << (FW - MW);
      fp_convert_prep = {1'b1, w, eo};
    end
  endfunction

  // ================================================================ formats & operand decode
  logic [63:0] tw_eff;
  logic        tp_eff;
  logic [2:0]  fmt_res, fmt_p, fmt_q, fmt_t, fmt_pd, fmt_d, fam;

  always_comb begin
    tw_eff = t_ov_valid ? t_ov_word : tw;
    tp_eff = t_ov_valid ? t_ov_prec : tp;
    fmt_res = fmt_for(`MA_PFF(mode_i), `IN_RPR(instr));
    fmt_p   = fmt_for(`MA_PFF(mode_i), pp);
    fmt_q   = fmt_for(`MA_PFF(mode_i), qp);
    fmt_t   = (`IN_CO(instr) == 5'b01100) ? fmt_for(`MA_AFF(mode_i), tp_eff)
                                          : fmt_for(`MA_PFF(mode_i), tp_eff);
    fmt_pd  = fmt_for(`MA_PFF(mode_i), 1'b0);
    fmt_d   = (`IN_CO(instr) == 5'b01011) ? fmt_for(`MA_AFF(mode_i), `IN_RPR(instr))
                                          : fmt_res;
    if (`IN_IF_INT(instr) || `IN_CO(instr) == 5'b11000 || `IN_CO(instr) == 5'b11111)
      fam = 3'd4;
    else if (fmt_d == F_IEEE_SP || fmt_d == F_IEEE_DP)
      fam = 3'd0;
    else if (fmt_d == F_DEC_F || fmt_d == F_DEC_D)
      fam = 3'd1;
    else if (fmt_d == F_DEC_G)
      fam = 3'd2;
    else
      fam = 3'd3;
  end

  logic [87:0] P, Q, T;
  amd_am29c327_dec u_dec_p (.in_f(fmt_p), .in_w(pw),     .op(P));
  amd_am29c327_dec u_dec_q (.in_f(fmt_q), .in_w(qw),     .op(Q));
  amd_am29c327_dec u_dec_t (.in_f(fmt_t), .in_w(tw_eff), .op(T));

  logic [87:0] P2, Q2, T2, neg_p, neg_t;
  always_comb begin
    P2 = (`IN_CO(instr) == 5'b00110 || `IN_CO(instr) == 5'b00111 ||
          `IN_CO(instr) == 5'b01001 || `IN_CO(instr) == 5'b01011 ||
          `IN_CO(instr) == 5'b01100) ? P : sign_change_fp(P, `IN_SIP(instr));
    Q2 = (`IN_CO(instr) == 5'b00000 || `IN_CO(instr) == 5'b00001 ||
          `IN_CO(instr) == 5'b00011 || `IN_CO(instr) == 5'b00110 ||
          `IN_CO(instr) == 5'b00111 || `IN_CO(instr) == 5'b01001 ||
          `IN_CO(instr) == 5'b01010 || `IN_CO(instr) == 5'b01011 ||
          `IN_CO(instr) == 5'b01100) ? Q : sign_change_fp(Q, `IN_SIQ(instr));
    T2 = (`IN_CO(instr) == 5'b00000 || `IN_CO(instr) == 5'b00010 ||
          `IN_CO(instr) == 5'b00110 || `IN_CO(instr) == 5'b00111 ||
          `IN_CO(instr) == 5'b01001 || `IN_CO(instr) == 5'b01010 ||
          `IN_CO(instr) == 5'b01011 || `IN_CO(instr) == 5'b01100) ? T : sign_change_fp(T, `IN_SIT(instr));
    neg_p = sign_change_fp(P2, 2'd1);
    neg_t = sign_change_fp(T2, 2'd1);
  end

  // Shared wide FP multiplier
  logic [145:0] mul_pq;
  amd_am29c327_fmul u_fmul (.in_a(P2), .in_b(Q2), .w(mul_pq));

  // Shared wide FP adder (never depends on wa!)
  logic [145:0] add_a, add_b, wa;
  always_comb begin
    add_b = to_wres(T2);
    if (!`IN_IF_INT(instr) && `IN_CO(instr) == 5'b01000 &&
        (`OP_KIND(P2) == K_INF || `OP_KIND(Q2) == K_INF)) begin
      add_a = '0;
      `WR_KIND(add_a) = K_INF;
      `WR_SIGN(add_a) = `OP_SIGN(P2) ^ `OP_SIGN(Q2);
    end else if (!`IN_IF_INT(instr) && `IN_CO(instr) == 5'b01000) begin
      add_a = mul_pq;
    end else begin
      add_a = to_wres(P2);
    end
  end
  amd_am29c327_fadd u_fadd (
    .in_a(add_a), .in_b(add_b), .in_negb(1'b0), .in_ap(`MA_AP(mode_i)),
    .in_ieee(fmt_is_ieee(fmt_res)), .in_rminf(`IN_RMS(instr) == RM_MINUS_INF),
    .w(wa)
  );

  // Integer operand decode & pre-encode helpers
  logic signed [63:0] iP, iQ, iT, iP2, iT2;
  logic signed [14:0] qexp_int;
  logic [226:0]       itf_p;
  logic [224:0]       rnd_p;
  logic [223:0]       rcp_p, cvt_p;
  logic               pick_t_fp;
  logic [87:0]        maxmin_op;

  always_comb begin
    iP = decode_int(pw, pp);
    iQ = decode_int(qw, qp);
    iT = decode_int(tw_eff, tp_eff);
    iP2 = (`IN_CO(instr) == 5'b00000 || `IN_CO(instr) == 5'b00001 ||
           `IN_CO(instr) == 5'b00011 || `IN_CO(instr) == 5'b00100 ||
           `IN_CO(instr) == 5'b00101) ? sign_change_int(iP, `IN_SIP(instr), pp) : iP;
    iT2 = (`IN_CO(instr) == 5'b00001 || `IN_CO(instr) == 5'b00011 ||
           `IN_CO(instr) == 5'b00100 || `IN_CO(instr) == 5'b00101) ? sign_change_int(iT, `IN_SIT(instr), tp_eff) : iT;

    qexp_int = (`IN_CO(instr) != 5'b00111 || `OP_KIND(Q) != K_NUM) ? 15'sd0 :
               (`OP_DEN(Q) ? 15'(13'sd1 - fmt_bias(fmt_q)) :
                (fmt_is_ibm(fmt_q) ? ((15'(`OP_EXP(Q)) >>> 2) <<< 2) : 15'(`OP_EXP(Q))));
    itf_p = int_to_fp_prep(iT, qexp_int, mode_i, instr);
    rnd_p = fp_round_integral_prep(T2, fmt_res, `IN_RMS(instr));
    rcp_p = fp_recip_seed_prep(P2, fmt_p, fmt_res);
    cvt_p = fp_convert_prep(T2, (`IN_CO(instr) == 5'b01011)
                                ? fmt_for(`MA_AFF(mode_i), `IN_RPR(instr)) : fmt_res);

    pick_t_fp = (`IN_CO(instr) == 5'b00100) ? fp_greater(neg_t, P2) : fp_less(T2, neg_p);
    maxmin_op = pick_t_fp ? (`IN_CO(instr) == 5'b00100 ? neg_t : T2)
                          : (`IN_CO(instr) == 5'b00100 ? P2 : neg_p);
  end

  // Shared wide encoder inputs (never depend on enc_shared!)
  logic [145:0] enc_v;
  logic [2:0]   enc_f;
  logic         enc_zkeep;
  logic [67:0]  enc_shared;
  always_comb begin
    enc_v = '0;
    enc_f = fmt_res;
    enc_zkeep = 1'b0;
    if (`IN_CO(instr) == 5'b11000 || `IN_CO(instr) == 5'b11111) begin
      enc_v = '0;
    end else if (`IN_IF_INT(instr)) begin
      if (`IN_CO(instr) == 5'b00110 || `IN_CO(instr) == 5'b00111) begin
        enc_v = itf_p[225:80];
        enc_f = itf_p[79:77];
      end
    end else begin
      case (`IN_CO(instr))
        5'b00000:          enc_v = to_wres(P2);
        5'b00001, 5'b01000: begin enc_v = wa; enc_zkeep = 1'b1; end
        5'b00010:          enc_v = mul_pq;
        5'b00011:          begin enc_v = wa; enc_zkeep = 1'b1; end
        5'b00100, 5'b00101: enc_v = to_wres(maxmin_op);
        5'b01001:          enc_v = rnd_p[223:78];
        5'b01010:          enc_v = rcp_p[222:77];
        5'b01011, 5'b01100: begin
          enc_v = cvt_p[222:77];
          enc_f = (`IN_CO(instr) == 5'b01011) ? fmt_for(`MA_AFF(mode_i), `IN_RPR(instr)) : fmt_res;
        end
        default:           enc_v = '0;
      endcase
    end
  end

  amd_am29c327_fenc u_fenc (
    .in_v(enc_v), .in_f(enc_f), .in_rms(`IN_RMS(instr)), .in_malu(mode_i),
    .in_zkeep(enc_zkeep), .enc(enc_shared)
  );

  // ================================================================ main result assembly
  logic [12:0]  fv;
  logic [127:0] prod;
  logic [63:0]  ires;
  logic signed [65:0] isum;
  logic [64:0]  usum;
  logic         int_carry, int_over, ires_single;
  logic         cmp_eq, cmp_gt, cmp_lt, cmp_un, sgn_inf;
  logic signed [14:0] qexp_fp;
  logic [76:0]  fo;
  logic [67:0]  enc;

  always_comb begin
    res = '0;
    fv = '0;
    prod = '0;
    ires = '0;
    isum = '0;
    usum = '0;
    int_carry = 1'b0;
    int_over = 1'b0;
    ires_single = `IN_RPR(instr);
    cmp_eq = 1'b0; cmp_gt = 1'b0; cmp_lt = 1'b0; cmp_un = 1'b0;
    sgn_inf = 1'b0;
    qexp_fp = '0;
    `FO_WORD(fo) = '0;
    `FO_FV(fo) = '0;
    enc = '0;

    if (`IN_CO(instr) == 5'b11000) begin
      `AR_WORD(res) = pw;
      `AR_SINGLE(res) = pp;
      fv[12] = pw[63];
      `AR_FLAGS(res) = flag_place(3'd4, `IN_CO(instr), fv);
    end else if (`IN_CO(instr) == 5'b11111) begin
      `AR_WORD(res) = 64'b0;
      `AR_SINGLE(res) = 1'b0;
      `AR_FLAGS(res) = 7'b0;
    end else if (`IN_IF_INT(instr)) begin
      case (`IN_CO(instr))
        5'b00000: ires = 64'(iP2);
        5'b00001, 5'b00011: begin
          isum = 66'(iP2) + 66'(iT2);
          ires = 64'(isum);
          if (`IN_RPR(instr)) begin
            usum = 65'({1'b0, iP2[31:0]}) + 65'({1'b0, iT2[31:0]});
            int_carry = usum[32];
            int_over = (isum != 66'($signed(ires[31:0])));
          end else begin
            usum = 65'({1'b0, iP2}) + 65'({1'b0, iT2});
            int_carry = usum[64];
            int_over = (isum != 66'($signed(ires)));
          end
          if (`IN_CO(instr) == 5'b00011) begin
            cmp_eq = (iP == iT);
            cmp_gt = (iP > iT);
            cmp_lt = (iP < iT);
          end
        end
        5'b00010: begin
          if (`MA_MS(mode_i)) begin
            prod = 128'(iP) * 128'(iQ);
          end else begin
            prod = 128'(pp ? 64'(pw[31:0]) : 64'(pw)) *
                   128'(qp ? 64'(qw[31:0]) : 64'(qw));
          end
          ires = int_mul_select(prod, `MA_MF(mode_i), `IN_RPR(instr), pp && qp);
          fv[12] = `IN_RPR(instr) ? ires[31] : ires[63];
        end
        5'b00100: begin
          ires = (-66'(iT2) > 66'(iP2)) ? 64'(-66'(iT2)) : 64'(iP2);
          fv[4] = (-66'(iT2) > 66'(iP2));
        end
        5'b00101: begin
          ires = (66'(iT2) < -66'(iP2)) ? 64'(iT2) : 64'(-66'(iP2));
          fv[4] = (66'(iT2) < -66'(iP2));
        end
        5'b00110, 5'b00111: begin
          if (!itf_p[226]) begin
            fo = itf_p[76:0];
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[10] = enc[67];
            `FO_FV(fo)[9]  = enc[65];
            `FO_FV(fo)[8]  = enc[66];
            `FO_FV(fo)[11] = enc[64];
            `FO_FV(fo)[7]  = fmt_is_dec(itf_p[79:77]) & enc[66];
          end
          `AR_WORD(res) = `FO_WORD(fo);
          `AR_SINGLE(res) = `IN_RPR(instr);
          `AR_FLAGS(res) = flag_place(fam, `IN_CO(instr), `FO_FV(fo));
        end
        5'b10000: ires = 64'(iP) | 64'(iT);
        5'b10001: ires = 64'(iP) & 64'(iT);
        5'b10010: ires = 64'(iP) ^ 64'(iT);
        5'b10011, 5'b10100: begin
          ires_single = pp;
          ires = int_shift(iP, int_shift_len(iQ, pp), pp, `IN_CO(instr) == 5'b10100);
          fv[12] = pp ? ires[31] : ires[63];
        end
        5'b10101: begin
          ires_single = pp;
          ires = int_funnel(64'(iP), 64'(iT), int_shift_len(iQ, pp), pp);
          fv[12] = pp ? ires[31] : ires[63];
        end
        default: ires = '0;
      endcase
      if (`IN_CO(instr) != 5'b00110 && `IN_CO(instr) != 5'b00111) begin
        if (`IN_CO(instr) == 5'b00000 || `IN_CO(instr) == 5'b00001 ||
            `IN_CO(instr) == 5'b00100 || `IN_CO(instr) == 5'b00101) begin
          if (`IN_CO(instr) == 5'b00001) begin
            case (sign_block_select(`IN_CO(instr), `IN_SIQ(instr), `IN_SIF(instr)))
              SG_INVERT: isum = -isum;
              SG_ZERO:   isum = isum[65] ? -isum : isum;
              SG_ONE:    isum = isum[65] ? isum : -isum;
              default: ;
            endcase
            ires = 64'(isum);
          end else begin
            case (sign_block_select(`IN_CO(instr), `IN_SIQ(instr), `IN_SIF(instr)))
              SG_INVERT: ires = 64'(-64'(ires));
              SG_ZERO:   ires = ires[63] ? 64'(-64'(ires)) : ires;
              SG_ONE:    ires = ires[63] ? ires : 64'(-64'(ires));
              SG_SIGNP:  ires = (iP2[63] == ires[63]) ? ires : 64'(-64'(ires));
              SG_SIGNT:  ires = (iT2[63] == ires[63]) ? ires : 64'(-64'(ires));
              default: ;
            endcase
          end
        end
        if (`IN_CO(instr) == 5'b00001 || `IN_CO(instr) == 5'b00011) begin
          fv[5] = int_carry;
          fv[8] = int_over;
        end
        if (`IN_CO(instr) == 5'b00011) begin
          fv[3] = cmp_eq;
          fv[2] = cmp_gt;
          fv[1] = cmp_lt;
        end
        if (`IN_CO(instr) != 5'b00010 && `IN_CO(instr) != 5'b10011 &&
            `IN_CO(instr) != 5'b10100 && `IN_CO(instr) != 5'b10101) begin
          fv[12] = (`IN_CO(instr) == 5'b00001) ? isum[63] : ires[63];
        end
        fv[11] = ires_single ? (ires[31:0] == 32'b0) : (ires == 64'b0);
        `AR_SINGLE(res) = ires_single;
        `AR_WORD(res) = ires_single ? 64'(ires[31:0]) : ires;
        `AR_FLAGS(res) = flag_place(fam, `IN_CO(instr), fv);
      end
    end else begin
      case (`IN_CO(instr))
        5'b00000: begin
          if (`OP_KIND(P2) == K_NANQ || `OP_KIND(P2) == K_NANS ||
              `OP_KIND(P2) == K_INF || `OP_KIND(P2) == K_RES) begin
            enc = enc_special(P2, fmt_res);
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[7] = 1'b1;
            `FO_FV(fo)[6] = (`OP_KIND(P2) == K_NANS);
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[10] = enc[67];
            `FO_FV(fo)[9]  = enc[65];
            `FO_FV(fo)[8]  = enc[66];
            `FO_FV(fo)[11] = enc[64];
          end
        end
        5'b00001, 5'b01000: begin
          if ((`IN_CO(instr) == 5'b00001 &&
               (`OP_KIND(P2) == K_NANQ || `OP_KIND(P2) == K_NANS ||
                `OP_KIND(T2) == K_NANQ || `OP_KIND(T2) == K_NANS ||
                `OP_KIND(P2) == K_RES || `OP_KIND(T2) == K_RES)) ||
              (`IN_CO(instr) == 5'b01000 &&
               (`OP_KIND(P2) == K_NANQ || `OP_KIND(P2) == K_NANS ||
                `OP_KIND(T2) == K_NANQ || `OP_KIND(T2) == K_NANS ||
                `OP_KIND(Q2) == K_NANQ || `OP_KIND(Q2) == K_NANS ||
                `OP_KIND(P2) == K_RES || `OP_KIND(T2) == K_RES ||
                `OP_KIND(Q2) == K_RES))) begin
            enc = enc_special((`IN_CO(instr) == 5'b00001) ? first_sp(P2, T2, T2) : first_sp(P2, Q2, T2), fmt_res);
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[7] = 1'b1;
            `FO_FV(fo)[6] = (`IN_CO(instr) == 5'b00001) ? any_snan(P2, T2, T2) : any_snan(P2, Q2, T2);
          end else if (`IN_CO(instr) == 5'b01000 && (`OP_KIND(P2) == K_INF || `OP_KIND(Q2) == K_INF) &&
                       (`OP_KIND(P2) == K_ZERO || `OP_KIND(Q2) == K_ZERO)) begin
            `FO_WORD(fo) = enc_qnan_w(fmt_res, 1'b0);
            `FO_FV(fo)[7] = 1'b1;
          end else if (`IN_CO(instr) == 5'b01000 && (`OP_KIND(P2) == K_INF || `OP_KIND(Q2) == K_INF) &&
                       (`OP_KIND(P2) == K_NUM || `OP_KIND(Q2) == K_NUM)) begin
            enc = enc_special(first_sp(P2, Q2, P2), fmt_res);
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[7] = 1'b1;
          end else if (`WR_KIND(wa) == K_NANQ || `WR_KIND(wa) == K_NANS) begin
            `FO_WORD(fo) = enc_qnan_w(fmt_res, 1'b0);
            `FO_FV(fo)[7] = 1'b1;
            `FO_FV(fo)[6] = 1'b1;
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[11] = (`WR_KIND(wa) == K_ZERO) | enc[64];
            `FO_FV(fo)[10] = enc[67];
            `FO_FV(fo)[9]  = enc[65];
            `FO_FV(fo)[8]  = enc[66];
          end
        end
        5'b00010: begin
          if (`OP_KIND(P2) == K_NANQ || `OP_KIND(P2) == K_NANS ||
              `OP_KIND(Q2) == K_NANQ || `OP_KIND(Q2) == K_NANS ||
              `OP_KIND(P2) == K_RES || `OP_KIND(Q2) == K_RES) begin
            enc = enc_special(first_sp(P2, Q2, P2), fmt_res);
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[7] = 1'b1;
            `FO_FV(fo)[6] = any_snan(P2, Q2, P2);
          end else if (`OP_KIND(P2) == K_INF && `OP_KIND(Q2) == K_ZERO ||
                       `OP_KIND(Q2) == K_INF && `OP_KIND(P2) == K_ZERO) begin
            `FO_WORD(fo) = enc_qnan_w(fmt_res, 1'b0);
            `FO_FV(fo)[7] = 1'b1;
            `FO_FV(fo)[6] = 1'b1;
          end else if (`OP_KIND(P2) == K_INF || `OP_KIND(Q2) == K_INF) begin
            if (`OP_KIND(P2) == K_INF && `OP_KIND(Q2) == K_INF) begin
              sgn_inf = `OP_SIGN(P2) ^ `OP_SIGN(Q2);
              enc = enc_inf(fmt_res, sgn_inf);
              `FO_WORD(fo) = enc[63:0];
              `FO_FV(fo)[12] = enc[63];
            end else begin
              enc = enc_special(first_sp(P2, Q2, P2), fmt_res);
              `FO_WORD(fo) = enc[63:0];
              `FO_FV(fo)[12] = enc[63];
              `FO_FV(fo)[7] = 1'b1;
              `FO_FV(fo)[6] = any_snan(P2, Q2, P2);
            end
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[11] = (`WR_KIND(mul_pq) == K_ZERO) | enc[64];
            `FO_FV(fo)[10] = enc[67];
            `FO_FV(fo)[9]  = enc[65];
            `FO_FV(fo)[8]  = enc[66];
          end
        end
        5'b00011: begin
          if (`OP_KIND(P) == K_NANQ || `OP_KIND(P) == K_NANS ||
              `OP_KIND(T) == K_NANQ || `OP_KIND(T) == K_NANS ||
              `OP_KIND(P) == K_RES || `OP_KIND(T) == K_RES ||
              ((`OP_KIND(P) == K_INF || `OP_KIND(T) == K_INF) &&
               !(`OP_KIND(P) == K_INF && `OP_KIND(T) == K_INF))) begin
            enc = enc_special(first_sp(P, T, P), fmt_res);
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[7] = 1'b1;
            `FO_FV(fo)[6] = any_snan(P, T, P);
            cmp_un = ~fmt_is_ibm(fmt_res);
          end else if (`OP_KIND(P) == K_INF && `OP_KIND(T) == K_INF) begin
            if (`MA_AP(mode_i) && `OP_SIGN(P2) == `OP_SIGN(T2)) begin
              enc = enc_inf(fmt_res, `OP_SIGN(P2));
              `FO_WORD(fo) = enc[63:0];
              `FO_FV(fo)[12] = enc[63];
            end else begin
              `FO_WORD(fo) = enc_qnan_w(fmt_res, 1'b0);
              `FO_FV(fo)[12] = 1'b0;
            end
            `FO_FV(fo)[7] = 1'b1;
            cmp_eq = ~`MA_AP(mode_i) || (`OP_SIGN(P) == `OP_SIGN(T));
            cmp_gt = `MA_AP(mode_i) && !`OP_SIGN(P) && `OP_SIGN(T);
            cmp_lt = `MA_AP(mode_i) && `OP_SIGN(P) && !`OP_SIGN(T);
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[11] = (`WR_KIND(wa) == K_ZERO) | enc[64];
            `FO_FV(fo)[10] = enc[67];
            `FO_FV(fo)[9]  = enc[65];
            `FO_FV(fo)[8]  = enc[66];
            cmp_eq = fp_equal(P, T);
            cmp_lt = fp_less(P, T);
            cmp_gt = fp_greater(P, T);
          end
          fv = `FO_FV(fo);
          fv[3] = cmp_eq;
          fv[2] = cmp_gt;
          fv[1] = cmp_lt;
          fv[0] = cmp_un;
          `FO_FV(fo) = fv;
        end
        5'b00100, 5'b00101: begin
          if (`OP_KIND(P2) != K_NUM && `OP_KIND(P2) != K_ZERO ||
              `OP_KIND(T2) != K_NUM && `OP_KIND(T2) != K_ZERO) begin
            enc = enc_special(first_sp(P2, T2, P2), fmt_res);
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[7] = 1'b1;
            `FO_FV(fo)[6] = any_snan(P2, T2, P2);
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[11] = (`OP_KIND(maxmin_op) == K_ZERO) | enc[64];
            `FO_FV(fo)[8]  = enc[66];
            `FO_FV(fo)[4]  = pick_t_fp;
          end
        end
        5'b00110: begin
          fo = fp_to_int_core(T2, fmt_for(`MA_PFF(mode_i), tp_eff), 15'sd0, mode_i, instr);
        end
        5'b00111: begin
          if (`OP_KIND(Q) != K_NUM && `OP_KIND(Q) != K_ZERO) begin
            `FO_WORD(fo) = '0;
            `FO_FV(fo)[11] = 1'b1;
            `FO_FV(fo)[6]  = 1'b1;
            `FO_FV(fo)[7]  = (`OP_KIND(Q) != K_INF);
          end else begin
            qexp_fp = `OP_DEN(Q) ? 15'(13'sd1 - fmt_bias(fmt_q)) :
                      (fmt_is_ibm(fmt_q) ? ((15'(`OP_EXP(Q)) >>> 2) <<< 2) : 15'(`OP_EXP(Q)));
            fo = fp_to_int_core(T2, fmt_for(`MA_PFF(mode_i), tp_eff), qexp_fp, mode_i, instr);
          end
        end
        5'b01001: begin
          if (!rnd_p[224]) begin
            fo = rnd_p[76:0];
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[10] = rnd_p[77];
            `FO_FV(fo)[9]  = enc[65];
            `FO_FV(fo)[8]  = enc[66];
            `FO_FV(fo)[11] = enc[64];
          end
        end
        5'b01010: begin
          if (!rcp_p[223]) begin
            fo = rcp_p[76:0];
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[10] = enc[67];
            `FO_FV(fo)[9]  = enc[65];
            `FO_FV(fo)[8]  = enc[66];
            `FO_FV(fo)[11] = enc[64];
          end
        end
        5'b01011, 5'b01100: begin
          if (!cvt_p[223]) begin
            fo = cvt_p[76:0];
          end else begin
            enc = enc_shared;
            `FO_WORD(fo) = enc[63:0];
            `FO_FV(fo)[12] = enc[63];
            `FO_FV(fo)[10] = enc[67];
            `FO_FV(fo)[9]  = enc[65];
            `FO_FV(fo)[8]  = enc[66];
            `FO_FV(fo)[11] = enc[64];
          end
        end
        default: begin
          `FO_WORD(fo) = '0;
          `FO_FV(fo) = '0;
        end
      endcase

      if (`IN_CO(instr) == 5'b00000 || `IN_CO(instr) == 5'b00001 ||
          `IN_CO(instr) == 5'b00010 || `IN_CO(instr) == 5'b00100 ||
          `IN_CO(instr) == 5'b00101 || `IN_CO(instr) == 5'b01000) begin
        if ((`IN_CO(instr) == 5'b00000 || `IN_CO(instr) == 5'b00100 ||
             `IN_CO(instr) == 5'b00101) && `IN_SIQ(instr)[1]) begin
          `FO_WORD(fo)[63] = `IN_SIQ(instr)[0] ? `OP_SIGN(T2) : `OP_SIGN(P2);
        end else begin
          case (`IN_SIF(instr))
            2'd1: `FO_WORD(fo)[63] = ~`FO_WORD(fo)[63];
            2'd2: `FO_WORD(fo)[63] = 1'b0;
            2'd3: `FO_WORD(fo)[63] = 1'b1;
            default: ;
          endcase
        end
        `FO_FV(fo)[12] = `FO_WORD(fo)[63];
      end
      `AR_WORD(res) = `FO_WORD(fo);
      `AR_SINGLE(res) = `IN_RPR(instr);
      if (fmt_is_dec(fmt_d) && `FO_FV(fo)[8] &&
          `IN_CO(instr) != 5'b00110 && `IN_CO(instr) != 5'b00111 &&
          !(`MA_SAT(mode_i) && (`IN_CO(instr) == 5'b01011 || `IN_CO(instr) == 5'b01100)))
        `FO_FV(fo)[7] = 1'b1;
      `AR_FLAGS(res) = flag_place(fam, `IN_CO(instr), `FO_FV(fo));
    end
  end
endmodule
/* verilator lint_on UNUSED */
