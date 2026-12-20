// Shared helper functions for Am29C327 ALU submodules.
  function automatic logic [2:0] fmt_for(input logic [1:0] pff, input logic single);
    case (pff)
      2'd0:    fmt_for = single ? F_IEEE_SP : F_IEEE_DP;
      2'd1:    fmt_for = single ? F_DEC_F   : F_DEC_D;
      2'd2:    fmt_for = single ? F_DEC_F   : F_DEC_G;
      default: fmt_for = single ? F_IBM_SP  : F_IBM_DP;
    endcase
  endfunction

  function automatic logic fmt_is_ieee(input logic [2:0] f);
    fmt_is_ieee = (f == F_IEEE_SP) || (f == F_IEEE_DP);
  endfunction

  function automatic logic fmt_is_dec(input logic [2:0] f);
    fmt_is_dec = (f == F_DEC_F) || (f == F_DEC_D) || (f == F_DEC_G);
  endfunction

  function automatic logic fmt_is_ibm(input logic [2:0] f);
    fmt_is_ibm = (f == F_IBM_SP) || (f == F_IBM_DP);
  endfunction

  function automatic logic fmt_is_single(input logic [2:0] f);
    fmt_is_single = (f == F_IEEE_SP) || (f == F_DEC_F) || (f == F_IBM_SP);
  endfunction

  function automatic int unsigned fmt_expbits(input logic [2:0] f);
    case (f)
      F_IEEE_SP, F_DEC_F, F_DEC_D: fmt_expbits = 8;
      F_IEEE_DP, F_DEC_G:          fmt_expbits = 11;
      default:                     fmt_expbits = 7;
    endcase
  endfunction

  function automatic int unsigned fmt_fracbits(input logic [2:0] f);
    case (f)
      F_IEEE_SP, F_DEC_F: fmt_fracbits = 23;
      F_IEEE_DP, F_DEC_G: fmt_fracbits = 52;
      F_DEC_D:            fmt_fracbits = 55;
      F_IBM_SP:           fmt_fracbits = 24;
      default:            fmt_fracbits = 56;
    endcase
  endfunction

  function automatic logic signed [12:0] fmt_bias(input logic [2:0] f);
    case (f)
      F_IEEE_SP:          fmt_bias = 13'sd127;
      F_IEEE_DP:          fmt_bias = 13'sd1023;
      F_DEC_F, F_DEC_D:   fmt_bias = 13'sd128;
      F_DEC_G:            fmt_bias = 13'sd1024;
      default:            fmt_bias = 13'sd64;
    endcase
  endfunction

  function automatic logic signed [14:0] fmt_min_exp(input logic [2:0] f);
    case (f)
      F_IEEE_SP:          fmt_min_exp = -15'sd126;
      F_IEEE_DP:          fmt_min_exp = -15'sd1022;
      F_DEC_F, F_DEC_D:   fmt_min_exp = -15'sd128;
      F_DEC_G:            fmt_min_exp = -15'sd1024;
      default:            fmt_min_exp = -15'sd260;
    endcase
  endfunction

  function automatic logic signed [14:0] fmt_max_exp(input logic [2:0] f);
    case (f)
      F_IEEE_SP:          fmt_max_exp = 15'sd127;
      F_IEEE_DP:          fmt_max_exp = 15'sd1023;
      F_DEC_F, F_DEC_D:   fmt_max_exp = 15'sd126;
      F_DEC_G:            fmt_max_exp = 15'sd1022;
      default:            fmt_max_exp = 15'sd251;
    endcase
  endfunction

  function automatic logic signed [14:0] fmt_trap_shift(input logic [2:0] f);
    fmt_trap_shift = (f == F_IEEE_SP) ? 15'sd192 : 15'sd1536;
  endfunction

  function automatic logic [145:0] to_wres(input logic [87:0] v);
    logic [145:0] r;
    `WR_KIND(r) = `OP_KIND(v);
    `WR_SIGN(r) = `OP_SIGN(v);
    `WR_EXP_L(r) = 15'(`OP_EXP(v));
    `WR_EF(r) = `OP_EF(v);
    `WR_FRAC(r) = FW'(`OP_FRAC(v)) << (FW - MW);
    `WR_STICKY(r) = 1'b0;
    to_wres = r;
  endfunction

  function automatic logic [67:0] enc_zero(input logic [2:0] f, input logic sgn);
    // zero word: IEEE keeps the sign of a zero result; DEC and IBM
    // zeroes carry a positive sign
    logic s;
    s = fmt_is_ieee(f) ? sgn : 1'b0;
    enc_zero = {1'b0, 1'b0, 1'b0, 1'b1,
            pack_field(f, s, -15'(fmt_bias(f)) - (fmt_is_ieee(f) ? 15'sd0 : 15'sd1), '0)};
  endfunction

  function automatic logic [67:0] enc_inf(input logic [2:0] f, input logic sgn);
    enc_inf = {1'b1, 1'b1, 1'b0, 1'b0,
            pack_field(f, sgn, 15'(fmt_max_exp(f)) + 15'sd1, '0)};
  endfunction

  function automatic logic [67:0] enc_qnan(input logic [2:0] f, input logic sgn);
    enc_qnan = {1'b0, 1'b0, 1'b0, 1'b0,
            pack_field(f, sgn, 15'(fmt_max_exp(f)) + 15'sd1,
                       1 << (fmt_fracbits(f)-1))};
  endfunction

  // quiet NaN of the destination format keeping the operand's sign and
  // the top fraction bits of its payload (the payload rides in frac as
  // 1.f); the quiet bit is forced
  function automatic logic [67:0] enc_nan(input logic [87:0] v, input logic [2:0] f);
    logic [FB-1:0] pl;
    pl = FB'(`OP_FRAC(v) >> (MW - 1 - fmt_fracbits(f))) |
         (FB'(32'd1) << (fmt_fracbits(f) - 1));
    // pack_field adds the format bias: exp_sci = emax+1 puts the field
    // at its all-ones pattern
    enc_nan = {1'b0, 1'b0, 1'b0, 1'b0,
            pack_field(f, `OP_SIGN(v), 15'(fmt_max_exp(f)) + 15'sd1, pl)};
  endfunction

  // the first NaN / infinity / reserved operand among the operation's
  // operands (the reference model scans them in order)
  function automatic logic [87:0] first_sp(input logic [87:0] a, input logic [87:0] b,
                                   input logic [87:0] c);
    logic _ret;
    _ret = 1'b0;
    first_sp = '0;
    if (`OP_KIND(a) == K_NANQ || `OP_KIND(a) == K_NANS || `OP_KIND(a) == K_INF || `OP_KIND(a) == K_RES) begin
      first_sp = a;
      _ret = 1'b1;
    end
    if (!_ret) begin
      if (`OP_KIND(b) == K_NANQ || `OP_KIND(b) == K_NANS || `OP_KIND(b) == K_INF || `OP_KIND(b) == K_RES) begin
        first_sp = b;
        _ret = 1'b1;
      end
      if (!_ret) begin
        begin
          first_sp = c;
          _ret = 1'b1;
        end
      end
    end
  endfunction

  // a signaling NaN among the operands raises the invalid-operation flag
  function automatic logic any_snan(input logic [87:0] a, input logic [87:0] b,
                                    input logic [87:0] c);
    any_snan = (`OP_KIND(a) == K_NANS) || (`OP_KIND(b) == K_NANS) || (`OP_KIND(c) == K_NANS);
  endfunction

  // special-operand result: the quieted NaN keeps its payload and sign
  // (IEEE), the canonical reserved operand is regenerated (DEC), and an
  // IBM destination has no special operands (true zero). R is always
  // raised; I only for a signaling NaN input.
  function automatic logic [67:0] enc_special(input logic [87:0] v, input logic [2:0] f);
    logic _ret;
    _ret = 1'b0;
    enc_special = '0;
    if (fmt_is_ieee(f)) begin
      enc_special = enc_nan(v, f);
      _ret = 1'b1;
    end
    if (!_ret) begin
      if (fmt_is_dec(f)) begin
        enc_special = enc_res(f);
        _ret = 1'b1;
      end
      if (!_ret) begin
        begin
          enc_special = { 4'b0000, 64'b0 };
          _ret = 1'b1;
        end
      end
    end
  endfunction

  function automatic logic [67:0] enc_res(input logic [2:0] f);
    enc_res = {1'b0, 1'b0, 1'b0, 1'b0,
            pack_field(f, 1'b1, -15'(fmt_bias(f)) - 15'sd1, '0)};
  endfunction

  // word-only accessor: yosys's Verilog-2005 frontend cannot parse a
  // part-select applied directly to a function call, so every
  // <enc>(...)[63:0] goes through one of these
  function automatic logic [63:0] encw(input logic [67:0] e);
    encw = e[63:0];
  endfunction
  function automatic logic [63:0] enc_res_w(input logic [2:0] f);
    enc_res_w = encw(enc_res(f));
  endfunction
  function automatic logic [63:0] enc_inf_w(input logic [2:0] f, input logic sgn);
    enc_inf_w = encw(enc_inf(f, sgn));
  endfunction
  function automatic logic [63:0] enc_qnan_w(input logic [2:0] f, input logic sgn);
    enc_qnan_w = encw(enc_qnan(f, sgn));
  endfunction
  function automatic logic [63:0] enc_zero_w(input logic [2:0] f, input logic sgn);
    enc_zero_w = encw(enc_zero(f, sgn));
  endfunction
  function automatic logic [63:0] enc_special_w(input logic [87:0] v, input logic [2:0] f);
    enc_special_w = encw(enc_special(v, f));
  endfunction
  function automatic logic [63:0] enc_nan_w(input logic [87:0] v, input logic [2:0] f);
    enc_nan_w = encw(enc_nan(v, f));
  endfunction
  function automatic logic encw_s(input logic [67:0] e);
    encw_s = e[63];
  endfunction
  function automatic logic enc_res_s(input logic [2:0] f);
    enc_res_s = encw_s(enc_res(f));
  endfunction
  function automatic logic enc_inf_s(input logic [2:0] f, input logic sgn);
    enc_inf_s = encw_s(enc_inf(f, sgn));
  endfunction
  function automatic logic enc_special_s(input logic [87:0] v, input logic [2:0] f);
    enc_special_s = encw_s(enc_special(v, f));
  endfunction
  function automatic logic enc_nan_s(input logic [87:0] v, input logic [2:0] f);
    enc_nan_s = encw_s(enc_nan(v, f));
  endfunction

  function automatic logic [63:0] pack_field(input logic [2:0] f, input logic sgn,
                                             input logic signed [14:0] exp_sci,
                                             input logic [FB-1:0] fr);
    int unsigned eb, fb;
    logic signed [14:0] bias;
    logic [10:0] efield;
    logic [63:0] pk_w;
    eb = fmt_expbits(f);
    fb = fmt_fracbits(f);
    bias = 15'(fmt_bias(f));
    if (fmt_is_ieee(f)) efield = 11'(exp_sci + bias);
    else efield = 11'(exp_sci + bias + 15'sd1);
    pk_w = (64'(sgn) << (eb + fb)) |
           ((64'(efield) & ((1 << eb) - 1)) << fb) |
           (64'(fr) & ((1 << fb) - 1));
    if (fmt_is_single(f)) pk_w = {pk_w[31:0], 32'b0};
    pack_field = pk_w;
  endfunction

  function automatic logic rms_up(input logic [2:0] rms, input logic sgn,
                                  input logic guard, input logic rest,
                                  input logic keep0);
    logic _ret;
    _ret = 1'b0;
    rms_up = '0;
    case (rms)
      RM_NEAR_EVEN: begin
        rms_up = guard & (rest | keep0);
        _ret = 1'b1;
      end
      RM_NEAR_DEC: begin
        rms_up = guard;
        _ret = 1'b1;
      end
      RM_MINUS_INF: begin
        rms_up = (guard | rest) & sgn;
        _ret = 1'b1;
      end
      RM_PLUS_INF: begin
        rms_up = (guard | rest) & ~sgn;
        _ret = 1'b1;
      end
      RM_ZERO: begin
        rms_up = 1'b0;
        _ret = 1'b1;
      end
      RM_AWAY: begin
        rms_up = guard | rest;
        _ret = 1'b1;
      end
      default: begin
        rms_up = guard | rest;
        _ret = 1'b1;
      end
    endcase
  endfunction
