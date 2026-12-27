// Microcode sequencer (MROM path of the decoder, TRM 18524C sec. 2.2.2).
// It issues up to four ROM words per clock as ROPs, substitutes the fields
// of the current instruction and follows calls and conditional jumps.
// Microbranches are predicted by a hint in the ROM; the branch unit
// redirects the sequencer when the hint is wrong.
module k5_useq
    import k5_pkg::*;
    import k5_sys_pkg::*;
(
    input  logic        clk, rst_n,
    input  logic        kill,             // pipeline flush: drop the routine
    input  logic        start,
    input  uctx_t       sctx,
    input  logic [11:0] sentry,
    input  logic        ready,            // room for four ROPs
    input  logic        ubr_ok,           // a microbranch resolved as predicted
    input  logic        ubr_bad,          // ... or not: continue at ubr_addr
    input  logic [11:0] ubr_addr,
    input  logic        idle,             // reorder buffer and ROP queue are empty
    input  logic        srbusy,           // special register writes in flight
    // Mode bits
    input  logic        pe, vm, ssb, tmpb, tss32, df, pg, nt, vme, pvi, smm,
    input  logic [1:0]  cpl, iopl,
    input  fpst_t       afst,             // retired x87 stack state
    output logic        busy,
    output rop_t [3:0]  r,
    output logic [2:0]  n,
    input  logic        bist,             // self-test reads the ROM at bra
    input  logic [11:0] bra,
    output logic [3:0][107:0] raw
);
    uctx_t c;
    logic act, fin, first;
    logic [11:0] pc, npc;
    logic [3:0][11:0] stk;
    logic [2:0] sp;
    logic [3:0] pend, npend;
    uword_t [3:0] w;
    k5_urom rom (.addr(bist ? bra : pc), .w(raw));
    always_comb for (int i = 0; i < 4; i++) w[i] = uword_t'(raw[i]);

    // ------------------------------------------------------------------
    function automatic logic scond(input logic [5:0] s);
        logic v;
        case ({1'b0, s[4:0]})
            SC_ALWAYS: v = 1;
            SC_PM: v = pe && !vm;
            SC_VM: v = vm;
            SC_PE: v = pe;
            SC_OSZ: v = c.osz;
            SC_ASZ: v = c.asz;
            SC_SSB: v = ssb;
            SC_MEM: v = c.mem;
            SC_REPE: v = c.repe;
            SC_REPNE: v = c.repne;
            SC_REP: v = c.repe | c.repne;
            SC_OP0: v = c.op[0];
            SC_OP1: v = c.op[1];
            SC_OP3: v = c.op[3];
            SC_IOCHK: v = pe && (cpl > iopl || vm);
            SC_TSS32: v = tss32;
            SC_CPL3: v = cpl == 3;
            SC_CPL0: v = cpl == 0;
            SC_TMPB: v = tmpb;
            SC_BESP: v = c.av && c.base == 4 && c.asz;
            SC_M4: v = c.mrm[4];
            SC_M5: v = c.mrm[5];
            SC_IOPL3: v = iopl == 3;
            SC_VME: v = vme;
            SC_PVI: v = pvi;
            SC_NT: v = nt;
            SC_LOCK: v = c.lock;
            SC_PG: v = pg;
            SC_IFOK: v = cpl <= iopl;
            SC_SXSS: v = c.sx == 2;
            SC_SMM: v = smm;
            default: v = 0;
        endcase
        return v ^ s[5];
    endfunction
    function automatic logic [1:0] size(input logic [2:0] s);
        case (s)
            3: return c.osz ? 2'd2 : 2'd1;
            4: return ssb ? 2'd2 : 2'd1;
            5: return c.asz ? 2'd2 : 2'd1;
            6: return !c.op[0] ? 2'd0 : c.osz ? 2'd2 : 2'd1;
            default: return s[1:0];
        endcase
    endfunction
    // Register field: {valid, high byte, register}
    function automatic logic [7:0] rsel(input logic [6:0] f, input logic [1:0] s);
        logic [2:0] g, k;
        logic by;
        k = f >= 80 ? c.fst.top + f[3:1] : f[1] ? c.fst.top - 3'd1 : c.fst.top + c.mrm[2:0];
        by = s == 0;
        case (f)
            127: return 8'h00;
            64: g = c.mrm[5:3];
            65: g = c.mrm[2:0];
            66: return {c.av, 1'b0, 3'b0, c.base};
            67: return {c.bv, 1'b0, 3'b0, c.index};
            68: g = c.op[2:0];
            69: return 8'hc0;
            default: return f < 64 ? {2'b10, f[5:0]} : {4'b1010, c.fst.map[k], f[0]};
        endcase
        return {1'b1, by && g[2], 3'b0, by ? {1'b0, g[1:0]} : g};
    endfunction
    function automatic logic filled(input logic [6:0] f);
        logic [2:0] k;
        k = f >= 80 ? c.fst.top + f[3:1] : f[1] ? c.fst.top - 3'd1 : c.fst.top + c.mrm[2:0];
        return f < 72 || f == 127 || c.fst.v[k];
    endfunction
    function automatic rop_t subst(input uword_t u, input logic fst_rop);
        rop_t o;
        logic [7:0] g;
        logic [1:0] os;
        logic [31:0] t;
        fpst_t fs;
        logic two;
        o = '0;
        os = c.osz ? 2'd2 : 2'd1;
        o.unit = unit_t'(u.unit); o.op = u.op; o.sz = size(u.sz);
        o.asz = o.sz; o.bsz = size(u.bz);
        o.um = 1;
        o.seg = u.seg == 14 ? c.seg : u.seg;
        case (u.aw)
            0: o.a16 = 0;
            1: o.a16 = !c.asz;
            2: o.a16 = !ssb;
            default: o.a16 = !tmpb;
        endcase
        if (o.unit == U_LD || o.unit == U_ST) begin o.asz = o.a16 ? 2'd1 : 2'd2; if (o.unit == U_LD) o.bsz = o.asz; end
        if (o.unit == U_FPU) begin o.asz = 2; o.bsz = 2; end
        if (o.unit == U_BRU && u.op != B_JMPR && u.op != B_LOOPCC) o.asz = 2;
        g = rsel(u.dst, o.sz); o.dv = g[7]; o.dhi = g[6]; o.dst = g[5:0];
        g = rsel(u.a, o.asz); o.av = g[7]; o.ahi = g[6]; o.a = g[5:0];
        g = rsel(u.b, o.bsz); o.bv = g[7]; o.bhi = g[6]; o.b = g[5:0];
        o.bimm = u.bi;
        o.scale = u.m ? c.scale : 2'd0;
        t = c.neip + (c.osz ? c.imm : {{16{c.imm[15]}}, c.imm[15:0]});
        case (u.isel)
            1: o.imm = c.disp + u.imm;
            2: o.imm = c.imm;
            3: o.imm = {16'b0, c.imm2};
            4: o.imm = c.osz ? 32'd4 : 32'd2;
            5: begin
                o.imm = !c.op[0] ? 32'd1 : c.osz ? 32'd4 : 32'd2;
                if (df) o.imm = -o.imm;
            end
            6: o.imm = c.osz ? -32'd4 : -32'd2;
            7: o.imm = {24'b0, c.op};
            8: o.imm = c.neip;
            9: o.imm = c.osz ? t : {16'b0, t[15:0]};
            default: o.imm = u.imm;
        endcase
        if (o.unit == U_BRU && (u.op == B_RDSR || u.op == B_WRSR)) begin
            if (u.seg == 14) o.imm[7:0] = u.imm[7:0] + {4'b0, c.seg};
            else if (u.seg == 15) o.imm[7:0] = u.imm[7:0] + {5'b0, c.sx};
        end
        // CR8-15 do not exist; MOV DRn uses the reg field through SX
        o.fw = u.fw; o.fr = u.fr; o.cc = u.cc;
        o.last = u.last; o.flush = u.flush; o.ser = u.ser; o.ib = u.ib; o.atom = u.atom;
        o.first = fst_rop;
        o.lock = u.lock[1] || (u.lock[0] && c.lock) || (u.lock[0] && !c.tb && c.op[7:1] == 7'h43);
        o.sys = u.sys;
        o.eip = c.eip; o.neip = c.neip;
        if (o.unit == U_BRU && u.op != B_UCC) begin o.pt = c.pt; o.ptgt = c.ptgt; end
        o.fpi = u.fpi; o.fpn = u.fpn; o.fop = {c.op[2:0], c.mrm};
        two = c.op == 8'hd9 && (c.mrm == 8'hf4 || c.mrm == 8'hf2 || c.mrm == 8'hfb);     // FXTRACT, FPTAN, FSINCOS write two
        if (u.fpi || (u.unit == U_FPU && u.op == F_CLS)) begin
            o.ea = !filled(u.a); o.eb = !filled(u.b);
            o.ed = (u.dst == 74 || u.dst == 75 || (two && (u.dst == 80 || u.dst == 81 || u.op == F_XEXP || u.op == F_XSIG || u.op == F_CLS))) &&
                   filled(7'd74) && !(two && !filled(7'd80));
        end
        fs = c.fst;
        case (u.fst)
            1: begin fs.top = fs.top - 3'd1; fs.v[fs.top] = 1; end
            2: begin fs.v[fs.top] = 0; fs.top = fs.top + 3'd1; end
            3: begin fs.v[fs.top] = 0; fs.v[fs.top + 3'd1] = 0; fs.top = fs.top + 3'd2; end
            4: begin fs.v = 0; fs.top = 0; end
            5: begin                     // FFREE; in the FXCH assist both registers become valid
                fs.v[fs.top + c.mrm[2:0]] = c.exc;
                if (c.exc) fs.v[fs.top] = 1;
            end
            6: fs.top = fs.top + 3'd1;
            7: fs.top = fs.top - 3'd1;
            default: ;
        endcase
        // A result (or the masked response to an empty operand) fills ST0.
        if (u.fst == 0 && u.unit == U_FPU && u.dst == 81) fs.v[fs.top] = 1;
        if (u.fst == 1 && two) fs.v[c.fst.top] = 1;
        if (u.fst == 2 && u.dst == 83) fs.v[c.fst.top + 3'd1] = 1;
        o.fst = u.last ? fs : c.fst;
        o.fpw = u.last && (u.fst != 0 || (u.unit == U_FPU && u.dst == 81));
        return o;
    endfunction

    // ------------------------------------------------------------------
    logic go, stop, isfin;
    logic do_call, do_seq;
    always_comb begin
        go = act && !fin && ready && !(first && srbusy);
        r = '0; n = 0; stop = !go; npc = pc; npend = pend; isfin = 0; do_call = 0; do_seq = 0;
        for (int i = 0; i < 4; i++) if (!stop) case (w[i].kind)
            0: begin
                r[n[1:0]] = subst(w[i], first && n == 0);
                npc = pc + 12'(i) + 12'd1;
                if (w[i].unit == U_BRU && w[i].op == B_UCC) begin
                    npend = npend + 4'd1;
                    if (w[i].hint) begin
                        r[n[1:0]].pt = 1; r[n[1:0]].uaddr = npc;
                        npc = w[i].imm[11:0]; stop = 1;
                    end else begin r[n[1:0]].pt = 0; r[n[1:0]].uaddr = w[i].imm[11:0]; end
                end
                n = n + 3'd1;
                if (w[i].last) begin stop = 1; isfin = 1; end
            end
            1: if (scond(w[i].op)) begin npc = w[i].imm[11:0]; stop = 1; end else npc = pc + 12'(i) + 12'd1;
            default: begin
                stop = 1;
                if (i == 0 && pend == 0 && !(w[0].kind == 3 && (w[0].op == 3 || w[0].op == 4) && !idle)) begin
                    npc = pc + 12'd1;
                    if (w[0].kind == 2) begin do_call = 1; npc = w[0].imm[11:0]; end
                    else begin do_seq = 1; if (w[0].op == 0) npc = stk[sp[1:0] - 2'd1]; end
                end
            end
        endcase
    end
    always_ff @(posedge clk) begin
        if (go) begin
            pc <= npc;
            if (n != 0) first <= 0;
        end
        if (go || ubr_ok) pend <= (go ? npend : pend) - 4'(ubr_ok);
        if (isfin) fin <= 1;
        if (do_call) begin stk[sp[1:0]] <= pc + 12'd1; sp <= sp + 3'd1; end
        if (do_seq) case (w[0].op)
            0: sp <= sp - 3'd1;
            1: c.osz <= 0;
            2: c.osz <= 1;
            4: c.fst <= afst;
            5: c.sx <= w[0].imm[3] ? c.op[5:3] : w[0].imm[2:0];
            default: ;
        endcase
        if (ubr_bad) begin pc <= ubr_addr; pend <= 0; fin <= 0; end
        else if (act && (fin || isfin) && (go ? npend : pend) - 4'(ubr_ok) == 0) act <= 0;
        if (start) begin
            act <= 1; fin <= 0; first <= 1; pc <= sentry; sp <= 0; pend <= 0; c <= sctx;
            c.sx <= sctx.mrm[5:3];
        end
        if (!rst_n || kill) act <= 0;
    end
    assign busy = act;
endmodule
