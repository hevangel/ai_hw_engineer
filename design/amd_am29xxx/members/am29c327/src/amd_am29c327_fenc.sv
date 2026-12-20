/* verilator lint_off UNUSED */
// Am29C327 wide-result rounder and encoder submodule.
module amd_am29c327_fenc (
  input  logic [145:0] in_v,
  input  logic [2:0]   in_f,
  input  logic [2:0]   in_rms,
  input  logic [15:0]  in_malu,
  input  logic         in_zkeep,
  output logic [67:0]  enc
);
  `include "amd_am29c327_defs.svh"
  `include "amd_am29c327_fmts.svh"
  function automatic logic [67:0] encode_w(input logic [145:0] v, input logic [2:0] f,
                                           input logic [2:0] rms,
                                           input logic [15:0] malu,
                                           input logic zkeep);
    logic [67: 0] out;
    logic [63: 0] w;
    int unsigned fb;
    logic signed [14: 0] emin, emax, tsh, bias;
    logic sign;
    logic [FW - 1: 0] frac;
    logic st;
    logic guard, rest, inx, up;
    logic [FB - 1: 0] kf, k2;
    logic g2, r2, u2;
    logic signed [14: 0] exp;
    int unsigned shift;
    int unsigned shr;
    logic [FW - 1: 0] sig;
    logic signed [14: 0] e16, r4, ishr, e16_pre;
    logic [FB - 1: 0] nf;
    logic gi, ri, ui;
    int signed ebu;
    logic _ret;
    _ret = 1'b0;
    encode_w = '0;
    fb = fmt_fracbits(f);
    emin = 15' (fmt_min_exp(f));
    emax = 15' (fmt_max_exp(f));
    tsh = 15' (fmt_trap_shift(f));
    bias = 15' (fmt_bias(f));
    sign = `WR_SIGN(v);
    frac = `WR_FRAC(v);
    st = `WR_STICKY(v);
    exp = `WR_EXP(v);
    out = '0;
    if (`WR_KIND(v) == K_ZERO) begin
      if (zkeep && fmt_is_ibm(f) && `MA_BS(malu) && `WR_EXP(v) != '0) begin
        w = pack_field(f, 1'b0, `WR_EXP(v) - bias - 15'sd1, '0);
      end else begin
        w = pack_field(f, fmt_is_ieee(f) ? sign : 1'b0, - 15' (fmt_bias(f)) - (fmt_is_ieee(f) ? 15'sd0: 15'sd1), '0);
      end
      begin
        encode_w = { 1'b0, 1'b0, 1'b0, 1'b1, w };
        _ret = 1'b1;
      end
    end
    if (!_ret) begin
      if (`WR_KIND(v) == K_INF) begin
        w = pack_field(f, sign, 15' (fmt_max_exp(f)) + 15'sd1, '0);
        begin
          encode_w = { 1'b0, 1'b0, 1'b0, 1'b0, w };
          _ret = 1'b1;
        end
      end
      if (!_ret) begin
        if (fmt_is_ibm(f)) begin
          e16 = exp >>> 2;
          r4 = exp - (e16 <<< 2);
          ishr = 15'sd121 - 15' (fb) - r4;
`ifdef ALUDBG
          $display("ENW ibm exp=%0d e16=%0d r4=%0d fb=%0d sign=%b ui=%b nf=%h frac=%h st=%b", exp, e16, r4, fb, sign, ui, nf, frac, st);
`endif
          nf = FB'(frac >> 32' (ishr));
          gi = frac[32' (ishr) - 1];
          ri = (| (frac & ((118'd1 << (32' (ishr) - 1)) - 1))) | st;
          ui = gi | ri;
          e16_pre = e16;
          up = rms_up(rms, sign, gi, ri, nf[0]);
          if (up) begin
            if ((nf & ((FB'(1) << fb) - 1)) == ((FB'(1) << fb) - 1)) begin
              nf = FB'(1'b1) << (fb - 4);
              e16 = e16 + 15'sd1;
            end else begin
              nf = nf + 1'b1;
            end
          end
`ifdef ALUDBG
          $display("ENW ibm postcarry e16=%0d e16pre=%0d nf=%h up=%b gi=%b ri=%b", e16, e16_pre, nf, up, gi, ri);
`endif
          if (e16 > 15'sd62) begin
            if (`MA_SAT(malu)) begin
              begin
                encode_w = { 1'b1, 1'b1, 1'b0, 1'b0, pack_field(f, sign, 15'sd62, '1) };
                _ret = 1'b1;
              end
            end
            if (!_ret) begin
              begin
                encode_w = { 1'b1, 1'b1, 1'b0, 1'b0, 64'b0 };
                _ret = 1'b1;
              end
            end
          end
          if (!_ret) begin
            if (e16_pre < - 15'sd65) begin
              if (`MA_BU(malu)) begin
                ebu = int'(e16_pre) + int'(fmt_bias(f)) + 1 + 128;
                w = (64' (sign) << (32' (fmt_expbits(f)) + 32' (fmt_fracbits(f)))) | (64' (ebu) <<< 32' (fmt_fracbits(f))) | (64' (nf) & ((64'd1 << 32' (fmt_fracbits(f))) - 1));
                if (fmt_is_single(f)) begin
                  w = w << 32;
                end
                begin
                  encode_w = { ui, 1'b0, 1'b1, 1'b0, w };
                  _ret = 1'b1;
                end
              end
              if (!_ret) begin
                begin
                  encode_w = { 1'b1, 1'b0, 1'b1, 1'b1, 64'b0 };
                  _ret = 1'b1;
                end
              end
            end
            if (!_ret) begin
              w = pack_field(f, sign, e16, nf);
              begin
                encode_w = { ui, 1'b0, 1'b0, 1'b0, w };
                _ret = 1'b1;
              end
            end
          end
        end
        if (!_ret) begin
          guard = frac[FW - 2 - fb];
          rest = (| (frac & ((118'd1 << (32' (FW - 2 - fb)))) - 1)) | st;
          inx = guard | rest;
          kf = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
          up = rms_up(rms, sign, guard, rest, kf[0]);
          if (exp > emax) begin
            if (`MA_TRP(malu) && fmt_is_ieee(f)) begin
              k2 = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
              g2 = frac[FW - 2 - fb];
              r2 = (| (frac & ((118'd1 << (32' (FW - 2 - fb)))) - 1)) | st;
              u2 = rms_up(rms, sign, g2, r2, k2[0]);
              if (u2) begin
                k2 = k2 + 1'b1;
              end
              w = pack_field(f, sign, exp - tsh, k2);
              out = { inx, 1'b1, 1'b0, 1'b0, w };
              begin
                encode_w = out;
                _ret = 1'b1;
              end
            end
            if (!_ret) begin
              if (`MA_SAT(malu)) begin
                w = pack_field(f, sign, emax, '1);
                out = { 1'b1, 1'b1, 1'b0, 1'b0, w };
                begin
                  encode_w = out;
                  _ret = 1'b1;
                end
              end
              if (!_ret) begin
                if (fmt_is_ieee(f)) begin
                  w = pack_field(f, sign, emax + 15'sd1, '0);
                end else begin
                  w = enc_res_w(f);
                end
                out = { 1'b1, 1'b1, 1'b0, 1'b0, w };
                begin
                  encode_w = out;
                  _ret = 1'b1;
                end
              end
            end
          end
          if (!_ret) begin
            if (exp < emin) begin
              if (`MA_TRP(malu) && fmt_is_ieee(f)) begin
                k2 = FB'(frac >> (FW - 1 - fb)) & ((1 << fb) - 1);
                g2 = frac[FW - 2 - fb];
                r2 = (| (frac & ((118'd1 << (32' (FW - 2 - fb)))) - 1)) | st;
                u2 = rms_up(rms, sign, g2, r2, k2[0]);
                if (u2) begin
                  k2 = k2 + 1'b1;
                end
                w = pack_field(f, sign, exp + tsh, k2);
                out = { inx, 1'b0, 1'b1, 1'b0, w };
                begin
                  encode_w = out;
                  _ret = 1'b1;
                end
              end
              if (!_ret) begin
                if (fmt_is_ieee(f)) begin
                  shift = 32' (emin) - 32' (exp);
                  shr = 32' (FW) - 32' (fb) - 1 + shift;
                  sig = frac;
                  if (shr > 127) begin
                    k2 = '0;
                    g2 = 1'b0;
                    r2 = 1'b1;
                  end else begin
                    k2 = FB'(sig >> shr);
                    g2 = shr > 0 ? sig[shr - 1] : 1'b0;
                    r2 = ((shr > 1) ? (| (sig & ((1 << (shr - 1)) - 1))) : 1'b0) | st;
                  end
                  if (`MA_SU(malu)) begin
                    w = pack_field(f, sign, - bias, '0);
                    out = { (g2 | r2), 1'b0, 1'b1, 1'b1, w };
                    begin
                      encode_w = out;
                      _ret = 1'b1;
                    end
                  end
                  if (!_ret) begin
                    u2 = rms_up(rms, sign, g2, r2, k2[0]);
                    if (u2) begin
                      k2 = k2 + 1'b1;
                    end
                    if (k2 == '0) begin
                      w = pack_field(f, sign, - bias, '0);
                      out = { (g2 | r2), 1'b0, 1'b1, 1'b1, w };
                      begin
                        encode_w = out;
                        _ret = 1'b1;
                      end
                    end
                    if (!_ret) begin
                      w = pack_field(f, sign, - bias, k2 & ((FB'(1) << fb) - 1));
                      out = { (g2 | r2), 1'b0, 1'b1, 1'b0, w };
                      begin
                        encode_w = out;
                        _ret = 1'b1;
                      end
                    end
                  end
                end
                if (!_ret) begin
                  out = { 1'b1, 1'b0, 1'b1, 1'b1, 64'b0 };
                  begin
                    encode_w = out;
                    _ret = 1'b1;
                  end
                end
              end
            end
            if (!_ret) begin
              if (up) begin
                kf = kf + 1'b1;
                if ((kf >> fb) != '0) begin
                  kf = '0;
                  exp = exp + 15'sd1;
                  if (exp > emax) begin
                    if (`MA_SAT(malu)) begin
                      encode_w = { 1'b1, 1'b1, 1'b0, 1'b0, pack_field(f, sign, emax, '1) };
                      _ret = 1'b1;
                    end
                    if (!_ret) begin
                      if (fmt_is_ieee(f)) begin
                        w = pack_field(f, sign, emax + 15'sd1, '0);
                      end else begin
                        w = enc_res_w(f);
                      end
                      begin
                        encode_w = { 1'b1, 1'b1, 1'b0, 1'b0, w };
                        _ret = 1'b1;
                      end
                    end
                  end
                end
              end
              if (!_ret) begin
                w = pack_field(f, sign, exp, kf);
                out = { inx, 1'b0, 1'b0, 1'b0, w };
                begin
                  encode_w = out;
                  _ret = 1'b1;
                end
              end
            end
          end
        end
      end
    end
  endfunction
  always_comb enc = encode_w(in_v, in_f, in_rms, in_malu, in_zkeep);
endmodule
/* verilator lint_on UNUSED */
