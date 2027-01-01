// Puts the values of the instruction in place of the symbols of a microcode
// word. SIMPLE leaves out what only lines of several micro-ops use.
module p6_fill
    import p6_pkg::*, p6_ucode_pkg::*;
#(parameter bit SIMPLE = 0) (
    input  uw_t         t,
    /* verilator lint_off UNUSEDSIGNAL */
    input  insn_t       x,
    input  sys_t        sys,
    input  logic        df,
    input  logic [31:0] nip, tgt, off, ret, it0, it1, ent,   // shared sums, see p6_decode
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [9:0]  flt,
    input  fps_t        fps,                     // x87 stack before the instruction
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [4:0]  fx,
    /* verilator lint_on UNUSEDSIGNAL */
    input  fpa_t        fa,
    input  logic [31:0] fc,
    output uop_t        u
);
    logic [1:0] w, v, sw, aw;                    // operand size of this opcode, word or dword, of the stack, of addresses
    logic       gi, dec;
    logic [2:0] alu;
    logic [1:0] bts;
    assign w = !x.op[0] ? 2'd0 : v;
    assign v = x.os ? 2'd2 : 2'd1;
    assign sw = sys.ss32 ? 2'd2 : 2'd1;
    assign aw = x.as ? 2'd2 : 2'd1;
    assign gi = x.op[7:2] == 6'b100000 || x.op[7:1] == 7'h7b;
    assign alu = x.op[7] ? x.rg : x.op[5:3];
    assign bts = x.op[2] || !x.op[0] ? x.rg[1:0] : x.op[4:3];     // 0F BA, or 0F A3 to BB
    assign dec = x.op[7] ? x.rg[0] : x.op[3];

    function automatic logic [1:0] size(input zs_t z);
        case (z)
            ZW: return w;
            ZV: return v;
            ZS: return sw;
            ZA: return aw;
            ZB: return {1'b0, x.op[0]};
            default: return z[1:0];
        endcase
    endfunction
    function automatic opnd_t opnd(input os_t o);
        opnd_t r;
        logic [2:0] f;
        r = '{v: !o.r[4], r: {1'b0, o.r[3:0]}, sz: size(o.z), hi: 1'b0};
        f = o.r == RM ? x.rm : o.r == RO ? x.op[2:0] : x.rg;
        case (o.r)
            RM, RG, RO, GI: begin                // as encoded: bytes 4 to 7 are AH to BH
                r.v = !(o.r == GI && gi);
                r.hi = r.v && r.sz == 0 && f[2];
                r.r = r.v ? {2'b0, f[2] && !r.hi, f[1:0]} : 5'd0;
            end
            AH: begin r.v = 1; r.hi = 1; r.r = 0; end
            BASE: r = x.base;
            IDX: r = x.idx;
            NO: r.r = 0;
            ST0, STI, STN: begin r.v = 1; r.r = {2'b10, fps.map[slot(o.r)]}; r.sz = 0; r.hi = 0; end
            FT0, FT1: begin r.v = 1; r.r = o.r == FT0 ? 5'd24 : 5'd25; r.sz = 0; r.hi = 0; end
            default: ;
        endcase
        return r;
    endfunction
    // FLD ST(i) names its source in the r/m field
    function automatic logic [2:0] slot(input rs_t r);
        if (r == STN) return fps.top - 3'd1;
        if (r == STI || (r == ST0 && x.op == 8'hd9 && !x.mem && x.rg == 0)) return fps.top + x.rm;
        return fps.top;
    endfunction
    function automatic logic empty_(input rs_t r);
        return r inside {ST0, STI} && fps.empty[slot(r)];
    endfunction

    logic [31:0] k;
    assign k = 32'(t.k);
    always_comb begin
        u = '0;
        u.port = t.port; u.fault = t.port == P_NONE; u.br = t.br;
        u.d = opnd(t.d); u.a = opnd(t.a); u.b = opnd(t.b);
        u.bimm = t.bimm || (t.b.r == GI && gi);
        u.fw = t.fw;
        case (t.fr)
            F_CC: u.fr = cond_fr(x.op[3:1]);
            F_SH: u.fr = x.rg[2] ? 2'b00 : 2'b10;
            F_FC: u.fr = cond_fr(fc[3:1]);
            default: u.fr = t.fr[1:0];
        endcase
        // Operation
        u.op = t.op;
        if (t.m != M_) u.op = {4'b0, t.op[4], size(zs_t'(t.op[3:0]))};
        case (t.ox)
            O_ALU: begin
                u.op[2:0] = alu;
                if (alu == 7) begin u.d.v = 0; u.d.r = 0; u.d.hi = 0; end
                u.zero = t.z && !gi && (alu == 6 || alu == 5) && x.rm == x.rg && w == 2;
            end
            O_INC: if (dec) u.op[2:0] = 3'd5;
            O_SH: u.op[2:0] = x.rg == 6 ? 3'd4 : x.rg;
            O_CC: u.op[3:0] = x.op[3:0];
            O_BT: begin u.op[1:0] = bts; if (bts == 0) begin u.d.v = 0; u.d.r = 0; u.d.hi = 0; end end
            O_SC: u.op[1:0] = x.sc;
            O_V: u.op[1:0] = v;
            O_RG0: u.op[0] = x.rg[0];
            O_OP0: u.op[0] = x.op[0];
            O_OP3: u.op[0] = x.op[3];
            O_REP: u.op[0] = x.rep[0];
            O_FX: u.op = X_FP + {2'b0, fx};
            default: ;
        endcase
        // Address
        case (t.m)
            M_EA: begin u.sc = x.sc; u.seg = x.seg; u.a16 = !x.as; end
            M_SS: begin u.seg = 3'd2; u.a16 = u.a.sz == 1; end
            M_ES: u.a16 = u.a.sz == 1;
            M_X: begin u.seg = x.seg; u.a16 = u.a.sz == 1; end
            default: ;
        endcase
        // Immediate
        case (t.n)
            N_IM: u.imm = x.imm;
            N_SH: u.imm = x.op[4] ? 32'd1 : x.imm;
            N_CC: u.imm = {28'b0, x.op[3:0]};
            N_SEL: u.imm = {16'b0, sys.sel[x.rg]};
            N_FLT: begin
                u.imm = {22'b0, flt};
                // Only the CD ib encoding looks up the TSS redirection map.
                if (flt[9:8] == 3 && sys.efl[17] && x.op == 8'hcd) u.imm[10] = 1;
`ifdef PENTIUM_II
                if (flt == V_SEP) u.imm[10] = x.op[0];
                // All counts >= 64 overshift, so seven count bits suffice.
                if (flt == V_MMX) u.imm[31:10] = {x.op, x.mem, x.rg, x.rm,
                                                   |x.imm[7:6], x.imm[5:0]};
`endif
                if (flt == V_BOUND) u.imm[16:10] = {x.rg, x.os, x.seg};
                if (flt == V_LAR || flt == V_LSL) u.imm[13:10] = {x.os, x.rg};
                if (flt[9:4] == V_SLDT[9:4] && |flt[3:0]) u.imm[13:10] = {x.os, x.seg};
                if (flt[9:4] == V_IO[9:4] && !flt[3] && |flt[1:0]) u.imm[17:10] = x.imm[7:0];
                if (flt[9:4] == V_STRIO[9:4] && flt[3]) u.imm[14:10] = {x.seg, !x.as, |x.rep};
            end
            N_DISP: u.imm = x.disp;
            N_TGT: u.imm = tgt;
            N_IND: u.imm = x.hit ? x.tgt - sys.base[1] : nip;
            N_FCW: u.imm = {16'b0, sys.fcw};
            N_FC: u.imm = fc;
            N_DISP8: u.imm = x.disp + 32'd8;
            default: u.imm = k;
        endcase
        u.fps = fp_step(fps, fa, x.rm);
        u.fpe = {t.d.r == STN && !fps.empty[slot(STN)], empty_(t.b.r), empty_(t.a.r)};
        if (t.b.r == GI && gi) u.imm = x.imm;
        if (!SIMPLE) case (t.n)
            N_KV: u.imm = v == 2 ? k << 2 : k << 1;
            N_NIP: u.imm = nip;
            N_STEP: u.imm = df ? -(32'd1 << w) : 32'd1 << w;
            N_EFL: begin
                u.imm = {sys.efl[31:18], 2'b0, sys.efl[15:11], df, sys.efl[9:0]} & 32'hfffff72a;
                if (sys.efl[17] && sys.vme && sys.efl[13:12] != 3) begin
                    u.imm[13:12] = 3; u.imm[9] = sys.efl[19];
                end
            end
            N_OFF: u.imm = off;
            N_RET: u.imm = ret;
            N_BT: u.imm = v == 2 ? 32'd5 : 32'd4;
            N_FFFF: u.imm = 32'hffff;
            N_IT: u.imm = it0;
            N_IT1: u.imm = it1;
            N_ENT: u.imm = ent;
            N_SELO: u.imm = {16'b0, sys.sel[x.op[5:3]]};
            N_DISPS: u.imm = x.disp + (v == 2 ? 32'd4 : 32'd2);
            N_SELI: u.imm = {16'b0, x.disp[15:0]};
            default: ;
        endcase
    end
endmodule
