// Fastpath converter: turns one predecoded x86 instruction into one to three
// ROPs (TRM 18524C sec. 2.2.2, SDG 20007E tables 2-1 and 2-3). Four copies
// work in parallel. For an instruction marked as microcode it extracts the
// fields that the microcode sequencer substitutes.
module k5_fastpath
    import k5_pkg::*;
(
    input  logic [127:0] w,          // instruction bytes from offset 0
    input  logic [3:0]   opos,
    input  logic [1:0]   map,
    input  logic         d,          // CS.D
    input  logic         ssb,        // SS.B
    input  logic         nofp,       // CR0.EM or CR0.TS: #NM
    input  logic         mpts,       // CR0.MP and CR0.TS: #NM on WAIT
    input  logic [31:0]  eip, neip,
    input  logic         pt,
    input  logic [31:0]  ptgt,
    input  fpst_t        fst,        // x87 stack state before the instruction
    output rop_t [2:0]   r,
    output logic [1:0]   n,          // number of ROPs, 0: microcode
    output uctx_t        c,
    output fpst_t        fsto
);
    localparam logic [5:0] T14 = R_T0 + 6'd14, T15 = R_T0 + 6'd15;

    logic [7:0] op, mrm, sib;
    logic tb, osz, asz, mem, hasm, lock, repe, repne, segov, lockok, isfp;
    logic [3:0] seg;
    logic [2:0] ireg, rm;
    logic [1:0] mod, sv, szb;
    logic [127:0] t;                 // bytes from the opcode on
    logic [31:0] disp, imm;
    logic [15:0] imm2;
    logic bav, bbv;
    logic [2:0] bbase, bidx;
    logic [1:0] bsc;
    logic [3:0] mlen, k;
    rop_t z, ld, st, x;
    logic [2:0] p0, pi, pn, si;
    logic e0, ei, en;
    fpst_t fs;
    logic [31:0] seimm, tgt;

    // Register fields: byte registers 4-7 are the high bytes of 0-3.
    function automatic rop_t seta(input rop_t i, input logic [2:0] g, input logic [1:0] s);
        seta = i; seta.av = 1; seta.asz = s;
        seta.a = {3'b0, s == 0 ? {1'b0, g[1:0]} : g}; seta.ahi = s == 0 && g[2];
    endfunction
    function automatic rop_t setb(input rop_t i, input logic [2:0] g, input logic [1:0] s);
        setb = i; setb.bv = 1; setb.bsz = s;
        setb.b = {3'b0, s == 0 ? {1'b0, g[1:0]} : g}; setb.bhi = s == 0 && g[2];
    endfunction
    function automatic rop_t setd(input rop_t i, input logic [2:0] g, input logic [1:0] s);
        setd = i; setd.dv = 1; setd.sz = s;
        setd.dst = {3'b0, s == 0 ? {1'b0, g[1:0]} : g}; setd.dhi = s == 0 && g[2];
    endfunction
    function automatic rop_t alu(input rop_t i, input alu_op_t o, input logic [1:0] s);
        alu = i; alu.unit = U_ALU; alu.op = o; alu.sz = s;
        case (o)
            A_MOV, A_NOT, A_MOVZX: ;
            A_INC, A_DEC: alu.fw = G_OF | G_SZ;
            A_ADC, A_SBB: begin alu.fw = G_ALL; alu.fr = G_CF; alu.unit = U_ALU0; end
            default: alu.fw = G_ALL;
        endcase
    endfunction
    function automatic rop_t tb_(input rop_t i, input logic [5:0] g, input logic [1:0] s);
        tb_ = i; tb_.bv = 1; tb_.b = g; tb_.bsz = s;
    endfunction
    function automatic rop_t ta_(input rop_t i, input logic [5:0] g, input logic [1:0] s);
        ta_ = i; ta_.av = 1; ta_.a = g; ta_.asz = s;
    endfunction
    function automatic rop_t td_(input rop_t i, input logic [5:0] g, input logic [1:0] s);
        td_ = i; td_.dv = 1; td_.dst = g; td_.sz = s;
    endfunction
    function automatic rop_t im_(input rop_t i, input logic [31:0] v);
        im_ = i; im_.bimm = 1; im_.imm = v;
    endfunction
    function automatic rop_t shf(input rop_t i, input logic [2:0] o, input logic [1:0] s);
        shf = i; shf.unit = U_ALU1; shf.op = {3'b010, o}; shf.sz = s;
        shf.fw = o[2] ? G_ALL : (G_CF | G_OF); shf.fr = G_ALL;
    endfunction
    // Stack accesses
    function automatic rop_t push_(input rop_t i, input logic b, input logic [1:0] s);
        push_ = i; push_.unit = U_ST; push_.op = L_STORE; push_.sz = s; push_.seg = S_SS;
        push_.av = 1; push_.a = R_ESP; push_.asz = b ? 2'd2 : 2'd1; push_.a16 = !b;
        push_.imm = s == 2 ? -32'd4 : -32'd2;
    endfunction
    function automatic rop_t pop_(input rop_t i, input logic b, input logic [1:0] s);
        pop_ = i; pop_.unit = U_LD; pop_.op = L_LOAD; pop_.sz = s; pop_.seg = S_SS;
        pop_.av = 1; pop_.a = R_ESP; pop_.asz = b ? 2'd2 : 2'd1; pop_.a16 = !b;
    endfunction
    function automatic rop_t sp_(input rop_t i, input logic b, input logic [31:0] v);
        sp_ = i; sp_.unit = U_ALU; sp_.op = A_ADD; sp_.sz = b ? 2'd2 : 2'd1; sp_.dv = 1; sp_.dst = R_ESP;
        sp_.av = 1; sp_.a = R_ESP; sp_.asz = sp_.sz; sp_.bimm = 1; sp_.imm = v;
    endfunction
    function automatic rop_t br_(input rop_t i, input bru_op_t o);
        br_ = i; br_.unit = U_BRU; br_.op = o;
    endfunction
    function automatic rop_t flt(input rop_t i, input logic [4:0] v);
        flt = i; flt.unit = U_NONE; flt.fault = 1; flt.vec = v;
    endfunction
    // Floating-point operand halves: hi selects the upper 41 bits
    function automatic rop_t fpa(input rop_t i, input logic [2:0] p, input logic hi);
        fpa = i; fpa.av = 1; fpa.asz = 2; fpa.a = {2'b10, p, hi};
    endfunction
    function automatic rop_t fpb(input rop_t i, input logic [2:0] p, input logic hi);
        fpb = i; fpb.bv = 1; fpb.bsz = 2; fpb.b = {2'b10, p, hi};
    endfunction
    function automatic rop_t fpd(input rop_t i, input logic [2:0] p, input logic hi);
        fpd = i; fpd.dv = 1; fpd.sz = 2; fpd.dst = {2'b10, p, hi};
    endfunction

    always_comb begin
        // --------------------------------------------------------------
        // Prefixes, opcode and operand fields
        osz = d; asz = d; lock = 0; repe = 0; repne = 0; segov = 0; seg = S_DS; tb = 0;
        for (int i = 0; i < 15; i++) if (4'(i) < opos) case (w[8*i +: 8])
            8'h66: osz = !d;
            8'h67: asz = !d;
            8'hf0: lock = 1;
            8'hf2: begin repne = 1; repe = 0; end
            8'hf3: begin repe = 1; repne = 0; end
            8'h26: begin seg = S_ES; segov = 1; end
            8'h2e: begin seg = S_CS; segov = 1; end
            8'h36: begin seg = S_SS; segov = 1; end
            8'h3e: begin seg = S_DS; segov = 1; end
            8'h64: begin seg = S_FS; segov = 1; end
            8'h65: begin seg = S_GS; segov = 1; end
            8'h0f: tb = 1;
            default: ;
        endcase
        t = w >> {opos, 3'b0};
        op = t[7:0]; mrm = t[15:8]; sib = t[23:16];
        mod = mrm[7:6]; ireg = mrm[5:3]; rm = mrm[2:0];
        if (!tb)
            hasm = (op[7:6] == 0 && !op[2]) || op == 8'h62 || op == 8'h63 || op == 8'h69 || op == 8'h6b ||
                   op[7:4] == 8 || op[7:1] == 7'h60 || op[7:2] == 6'h31 || op[7:2] == 6'h34 ||
                   op[7:3] == 5'h1b || op[7:1] == 7'h7b || op[7:1] == 7'h7f;
        else
            hasm = !(op[7:4] == 3 || op[7:4] == 8 || op[7:1] == 7'h50 || op == 8'ha2 || op[7:1] == 7'h54 ||
                     op == 8'haa || op[7:3] == 5'h19 || (op[7:4] == 0 && op[3:2] != 0));
        mem = hasm && mod != 3 && !(tb && op[7:2] == 6'h08);
        // Address
        bav = 0; bbv = 0; bbase = rm; bidx = sib[5:3]; bsc = sib[7:6]; disp = 0; mlen = 4'(hasm) + 4'd1;
        if (mem) begin
            if (asz) begin
                bav = 1;
                k = 2;
                if (rm == 4) begin
                    k = 3; bbase = sib[2:0]; bbv = sib[5:3] != 4;
                    if (sib[2:0] == 5 && mod == 0) bav = 0;
                end else if (rm == 5 && mod == 0) bav = 0;
                mlen = k;
                seimm = 32'(t >> {k, 3'b0});
                if (mod == 1) begin disp = {{24{seimm[7]}}, seimm[7:0]}; mlen = k + 1; end
                else if (mod == 2 || !bav) begin disp = seimm; mlen = k + 4; end
                if (!segov && bav && (bbase == 4 || bbase == 5)) seg = S_SS;
            end else begin
                bsc = 0;
                bav = !(mod == 0 && rm == 6);
                bbv = !rm[2];
                bidx = rm[0] ? 3'd7 : 3'd6;
                bbase = rm[2] ? (rm == 4 ? 3'd6 : rm == 5 ? 3'd7 : rm == 6 ? 3'd5 : 3'd3) : (rm[1] ? 3'd5 : 3'd3);
                k = 2; mlen = 2; seimm = t[47:16];
                if (mod == 1) begin disp = {{24{t[23]}}, t[23:16]}; mlen = 3; end
                else if (mod == 2 || !bav) begin disp = {16'b0, t[31:16]}; mlen = 4; end
                if (!segov && (rm == 2 || rm == 3 || (rm == 6 && mod != 0))) seg = S_SS;
            end
        end else begin k = 0; seimm = 0; end
        // Immediate: sign-extended bytes and words, then the size's own width
        t = t >> {mlen, 3'b0};
        imm = osz ? t[31:0] : {16'b0, t[15:0]};
        imm2 = osz ? t[47:32] : t[31:16];
        if (!tb) begin
            if ((op[7:6] == 0 && op[2:0] == 4) || op == 8'h80 || op == 8'h82 || op == 8'ha8 || op[7:3] == 5'h16 || op == 8'hc6 ||
                op[7:1] == 7'h60 || op == 8'hcd || op[7:1] == 7'h6a || op[7:1] == 7'h72 || op[7:1] == 7'h73 || op == 8'hf6) imm = {24'b0, t[7:0]};
            if (op == 8'h6a || op == 8'h6b || op[7:4] == 7 || op == 8'h83 || op[7:2] == 6'h38 || op == 8'heb) imm = {{24{t[7]}}, t[7:0]};
            if (op == 8'hc2 || op == 8'hca) imm = {16'b0, t[15:0]};
            if (op == 8'hc8) begin imm = {16'b0, t[15:0]}; imm2 = {8'b0, t[23:16]}; end
            if (op[7:2] == 6'h28) disp = asz ? t[31:0] : {16'b0, t[15:0]};
        end else if (op[7:4] != 8) imm = {24'b0, t[7:0]};
        tgt = neip + (osz ? imm : {{16{imm[15]}}, imm[15:0]});
        if (!osz) tgt[31:16] = 0;

        // --------------------------------------------------------------
        // ROP templates
        z = '0;
        z.unit = U_NONE; z.sz = 2; z.eip = eip; z.neip = neip; z.fst = fst; z.atom = 1; z.a16 = !asz; z.seg = seg; z.lock = lock;
        sv = osz ? 2'd2 : 2'd1;
        szb = op[0] ? sv : 2'd0;
        ld = z; ld.unit = U_LD; ld.op = L_LOAD; ld.sz = szb;
        ld.av = bav; ld.a = {3'b0, bbase}; ld.asz = asz ? 2'd2 : 2'd1;
        ld.bv = bbv; ld.b = {3'b0, bidx}; ld.bsz = ld.asz; ld.scale = bsc; ld.imm = disp;
        ld.dv = 1; ld.dst = T15;
        st = ld; st.unit = U_ST; st.op = L_STORE; st.dv = 0; st.bv = 0; st.scale = 0;
        x = z;
        r = {z, z, z};
        n = map;
        lockok = 0;
        isfp = !tb && op[7:3] == 5'h1b;
        fs = fst;
        p0 = fst.map[fst.top]; e0 = !fst.v[fst.top];
        si = fst.top + rm; pi = fst.map[si]; ei = !fst.v[si];
        pn = fst.map[fst.top - 3'd1]; en = fst.v[fst.top - 3'd1];

        if (!tb) casez (op)
            // ALU operations
            8'b00???0??, 8'b100000??, 8'b1000010?: begin
                x = alu(z, op[7] ? (op[2] ? A_AND : alu_op_t'({3'b0, ireg})) : alu_op_t'({3'b0, op[5:3]}), op == 8'h83 ? sv : szb);
                x.dv = 0;
                x.lock = 0;
                if (!mem) begin
                    if (op[7] && !op[2]) x = im_(seta(x, rm, x.sz), imm);
                    else if (!op[7] && op[1]) x = setb(seta(x, ireg, x.sz), rm, x.sz);
                    else x = setb(seta(x, rm, x.sz), ireg, x.sz);
                    if (x.op != A_CMP && op[7:1] != 7'h42) begin
                        if (!op[7] && op[1]) x = setd(x, ireg, x.sz); else x = setd(x, rm, x.sz);
                    end
                    r[0] = x;
                end else begin
                    r[0] = ld;
                    r[0].sz = x.sz;
                    if (!op[7] && op[1]) begin               // reg, mem
                        r[1] = tb_(seta(x, ireg, x.sz), T15, x.sz);
                        if (x.op != A_CMP) r[1] = setd(r[1], ireg, x.sz);
                    end else begin
                        r[1] = ta_(x, T15, x.sz);
                        if (op[7] && !op[2]) r[1] = im_(r[1], imm); else r[1] = setb(r[1], ireg, x.sz);
                        if (x.op != A_CMP && op[7:1] != 7'h42) begin
                            lockok = 1;
                            r[0].op = L_LOADM;
                            r[1] = td_(r[1], T14, x.sz);
                            r[2] = st; r[2].op = L_STD; r[2].av = 0; r[2].sz = x.sz; r[2] = tb_(r[2], T14, x.sz);
                        end
                    end
                end
            end
            8'b00???10?, 8'b1010100?: begin
                r[0] = im_(seta(alu(z, op[7] ? A_AND : alu_op_t'({3'b0, op[5:3]}), szb), 0, szb), imm);
                if (!op[7] && op[5:3] != 7) r[0] = setd(r[0], 0, szb);
            end
            8'b0100????: r[0] = setd(seta(alu(z, op[3] ? A_DEC : A_INC, sv), op[2:0], sv), op[2:0], sv);
            8'b01010???: begin
                r[0] = setb(push_(z, ssb, sv), op[2:0], sv);
                r[1] = sp_(z, ssb, osz ? -32'd4 : -32'd2);
            end
            8'b01011???: begin
                r[0] = td_(pop_(z, ssb, sv), {3'b0, op[2:0]}, sv);
                r[1] = sp_(z, ssb, osz ? 32'd4 : 32'd2);
                if (op[2:0] == 4) begin r[0].dst = T15; r[2] = td_(tb_(alu(z, A_MOV, sv), T15, sv), R_ESP, sv); end
            end
            8'h68, 8'h6a: begin
                r[0] = td_(im_(alu(z, A_MOV, 2), imm), T15, 2);
                r[1] = tb_(push_(z, ssb, sv), T15, sv);
                r[2] = sp_(z, ssb, osz ? -32'd4 : -32'd2);
            end
            8'h69, 8'h6b: begin
                r[0] = ld; r[0].sz = sv;
                x = im_(z, imm); x.unit = U_FPU; x.op = F_FILL; x.sz = sv;
                x = mem ? ta_(x, T15, sv) : seta(x, rm, sv);
                r[mem ? 1 : 0] = setd(x, ireg, sv);
                x.op = F_IMUL; x.fw = G_ALL;
                r[mem ? 2 : 1] = x;
            end
            8'b0111????: begin
                r[0] = br_(z, B_JCC); r[0].cc = op[3:0]; r[0].fr = ccgrp(op[3:0]); r[0].imm = tgt; r[0].pt = pt; r[0].ptgt = ptgt;
            end
            8'b1000011?: if (!mem) begin                      // XCHG
                r[0] = td_(setb(alu(z, A_MOV, szb), rm, szb), T15, szb);
                r[1] = setd(setb(alu(z, A_MOV, szb), ireg, szb), rm, szb);
                r[2] = setd(tb_(alu(z, A_MOV, szb), T15, szb), ireg, szb);
            end else begin
                lockok = 1;
                r[0] = ld; r[0].op = L_LOADM; r[0].lock = 1;
                r[1] = st; r[1].op = L_STD; r[1].av = 0; r[1].lock = 1; r[1] = setb(r[1], ireg, szb);
                r[2] = setd(tb_(alu(z, A_MOV, szb), T15, szb), ireg, szb);
            end
            8'b1000100?: if (!mem) r[0] = setd(setb(alu(z, A_MOV, szb), ireg, szb), rm, szb);
                else if (bbv) begin
                    r[0] = ld; r[0].op = L_LEA; r[0].sz = 2;
                    r[1] = setb(ta_(st, T15, 2), ireg, szb); r[1].imm = 0; r[1].a16 = 0;
                end else r[0] = setb(st, ireg, szb);
            8'b1000101?: r[0] = mem ? setd(ld, ireg, szb) : setd(setb(alu(z, A_MOV, szb), rm, szb), ireg, szb);
            8'h8d: begin r[0] = setd(ld, ireg, sv); r[0].op = L_LEA; end
            8'h8f: begin
                r[0] = td_(pop_(z, ssb, sv), {3'b0, rm}, sv);
                r[1] = sp_(z, ssb, osz ? 32'd4 : 32'd2);
                if (rm == 4) begin r[0].dst = T15; r[2] = td_(tb_(alu(z, A_MOV, sv), T15, sv), R_ESP, sv); end
            end
            8'h90: r[0] = alu(z, A_MOV, 2);
            8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97: begin
                r[0] = td_(setb(alu(z, A_MOV, sv), 0, sv), T15, sv);
                r[1] = setd(setb(alu(z, A_MOV, sv), op[2:0], sv), 0, sv);
                r[2] = setd(tb_(alu(z, A_MOV, sv), T15, sv), op[2:0], sv);
            end
            8'h98: begin r[0] = setd(setb(z, 0, osz ? 2'd1 : 2'd0), 0, sv); r[0].unit = U_ALU1; r[0].op = A_MOVSX; end
            8'h99: begin r[0] = setd(setb(z, 0, sv), 2, sv); r[0].unit = U_ALU1; r[0].op = A_SIGN; end
            8'h9b: begin r[0] = alu(z, A_MOV, 2); r[0].fpn = 1; if (mpts) r[0] = flt(z, 7); end
            8'h9e: begin r[0] = seta(z, 4, 0); r[0].unit = U_ALU0; r[0].op = A_SAHF; r[0].fw = G_CF | G_SZ; end
            8'h9f: begin r[0] = setd(z, 4, 0); r[0].unit = U_ALU0; r[0].op = A_LAHF; r[0].fr = G_CF | G_SZ; end
            8'b1010000?: r[0] = setd(ld, 0, szb);
            8'b1010001?: r[0] = setb(st, 0, szb);
            8'b1011????: r[0] = setd(im_(alu(z, A_MOV, op[3] ? sv : 2'd0), imm), op[2:0], op[3] ? sv : 2'd0);
            8'b1100000?, 8'b110100??: begin
                x = shf(z, ireg, szb); x.lock = 0;
                if (op[4] && op[1]) x = setb(x, 1, 0); else x = im_(x, op[4] ? 32'd1 : imm);
                if (!mem) r[0] = setd(seta(x, rm, szb), rm, szb);
                else begin
                    r[0] = ld; r[0].op = L_LOADM;
                    r[1] = td_(ta_(x, T15, szb), T14, szb);
                    r[2] = tb_(st, T14, szb); r[2].op = L_STD; r[2].av = 0;
                end
            end
            8'hc3: begin
                r[0] = td_(pop_(z, ssb, sv), T15, sv);
                r[1] = sp_(z, ssb, osz ? 32'd4 : 32'd2);
                r[2] = ta_(br_(z, B_JMPR), T15, sv); r[2].sz = sv; r[2].pt = pt; r[2].ptgt = ptgt;
            end
            8'b1100011?: if (!mem) r[0] = setd(im_(alu(z, A_MOV, szb), imm), rm, szb);
                else begin
                    r[0] = td_(im_(alu(z, A_MOV, 2), imm), T14, 2);
                    if (bbv) begin
                        r[1] = ld; r[1].op = L_LEA; r[1].sz = 2;
                        r[2] = tb_(ta_(st, T15, 2), T14, szb); r[2].imm = 0; r[2].a16 = 0;
                    end else r[1] = tb_(st, T14, szb);
                end
            8'hc9: begin
                r[0] = td_(pop_(z, ssb, sv), T15, sv); r[0].a = R_EBP;
                r[1] = sp_(z, ssb, osz ? 32'd4 : 32'd2); r[1].a = R_EBP;
                r[2] = td_(tb_(alu(z, A_MOV, sv), T15, sv), R_EBP, sv);
            end
            8'he2, 8'he3: begin
                x = br_(z, op[0] ? B_JCXZ : B_LOOP); x.imm = tgt; x.pt = pt; x.ptgt = ptgt;
                if (op[0]) r[0] = seta(x, 1, asz ? 2'd2 : 2'd1);
                else begin
                    r[0] = setd(seta(alu(z, A_DEC, asz ? 2'd2 : 2'd1), 1, asz ? 2'd2 : 2'd1), 1, asz ? 2'd2 : 2'd1);
                    r[0].fw = 0;
                    r[1] = seta(x, 1, asz ? 2'd2 : 2'd1);
                end
            end
            8'he9, 8'heb: begin r[0] = br_(z, B_JMP); r[0].imm = tgt; r[0].pt = pt; r[0].ptgt = ptgt; end
            8'hf5, 8'hf8, 8'hf9: begin
                r[0] = z; r[0].unit = U_ALU0; r[0].fw = G_CF;
                r[0].op = op == 8'hf5 ? A_CMC : op == 8'hf8 ? A_CLC : A_STC;
                r[0].fr = op == 8'hf5 ? G_CF : 4'b0;
            end
            8'b1111011?: if (ireg < 2) begin
                x = im_(alu(z, A_AND, szb), imm);
                r[0] = mem ? ld : seta(x, rm, szb);
                r[1] = ta_(x, T15, szb);
            end else if (ireg < 4) begin
                x = alu(z, ireg[0] ? A_NEG : A_NOT, szb); x.lock = 0;
                lockok = mem;
                if (!mem) r[0] = setd(seta(x, rm, szb), rm, szb);
                else begin
                    r[0] = ld; r[0].op = L_LOADM;
                    r[1] = td_(ta_(x, T15, szb), T14, szb);
                    r[2] = tb_(st, T14, szb); r[2].op = L_STD; r[2].av = 0;
                end
            end else begin                                    // MUL, IMUL
                r[0] = ld;
                x = seta(z, 0, szb); x.unit = U_FPU; x.op = F_FILL; x.sz = szb;
                x = mem ? tb_(x, T15, szb) : setb(x, rm, szb);
                r[mem ? 1 : 0] = td_(x, R_EAX, szb == 0 ? 2'd1 : szb);
                x.op = ireg[0] ? F_IMUL : F_UMUL; x.fw = G_ALL;
                if (szb != 0) x = td_(x, R_EDX, szb);
                r[mem ? 2 : 1] = x;
                r[mem ? 1 : 0].cc = {3'b0, szb == 0};         // result width is 16 bits, operands 8
                r[mem ? 2 : 1].cc = {3'b0, szb == 0};
            end
            8'b1111111?: case (ireg)
                0, 1: begin
                    x = alu(z, ireg[0] ? A_DEC : A_INC, szb); x.lock = 0;
                    lockok = mem;
                    if (!mem) r[0] = setd(seta(x, rm, szb), rm, szb);
                    else begin
                        r[0] = ld; r[0].op = L_LOADM;
                        r[1] = td_(ta_(x, T15, szb), T14, szb);
                        r[2] = tb_(st, T14, szb); r[2].op = L_STD; r[2].av = 0;
                    end
                end
                4: begin
                    x = br_(z, B_JMPR); x.sz = sv; x.pt = pt; x.ptgt = ptgt;
                    r[0] = mem ? ld : seta(x, rm, sv);
                    r[1] = ta_(x, T15, sv);
                end
                default: begin
                    r[0] = setb(push_(z, ssb, sv), rm, sv);
                    r[1] = sp_(z, ssb, osz ? -32'd4 : -32'd2);
                end
            endcase
            // ----------------------------------------------------------
            // x87: each operation is an FPFILL ROP with the low operand
            // halves followed by the operation with the high halves.
            8'b11011???: begin
                x = z; x.unit = U_FPU; x.fpi = 1; x.fop = {op[2:0], mrm};
                r[0] = x; r[1] = x; r[2] = x;
                if (op[2:0] == 1 && !mem && (ireg == 1 || ireg == 2)) begin
                    r[0].unit = ireg == 1 ? U_BRU : U_ALU;        // FXCH, FNOP
                    r[0].op = ireg == 1 ? B_FXCH : A_MOV;
                    if (ireg == 1) begin
                        r[0].ea = e0; r[0].eb = ei;
                        fs.map[fst.top] = pi; fs.map[si] = p0;
                        r[0].fpw = 1;
                    end
                end else begin
                    logic [1:0] j;
                    logic pop, pop2, push, wr;
                    logic [2:0] pd;
                    rop_t f;
                    pop = 0; pop2 = 0; push = 0; wr = 1; pd = p0; f = x; f.ea = e0; f.ed = 0;
                    if (mem) begin                             // ld, fpfill, op
                        r[0] = ld; r[0].fpi = 1; r[0].fop = x.fop; r[0].sz = op[2:0] == 7 ? 2'd1 : 2'd2;
                        f.eb = 0;
                        f.cc = op[2:0] == 7 ? 4'd5 : op[2:0] == 3 ? 4'd3 : 4'd1;    // memory format of B
                        if (op[2:0] == 0) case (ireg)
                            0: f.op = F_ADD;
                            1: f.op = F_MUL;
                            2, 3: begin f.op = F_COM; wr = 0; pop = ireg[0]; end
                            4: f.op = F_SUB;
                            5: f.op = F_SUBR;
                            6: f.op = F_DIV;
                            default: f.op = F_DIVR;
                        endcase else begin
                            f.op = op[2:0] == 1 ? F_MOV : F_ILD;
                            push = 1; pd = pn; f.ea = 0; f.ed = en;
                        end
                    end else begin
                        f.eb = ei;
                        case (op[2:0])
                            0, 4, 6: begin
                                case (ireg)
                                    0: f.op = F_ADD;
                                    1: f.op = F_MUL;
                                    2, 3: begin f.op = F_COM; wr = 0; pop = ireg[0]; pop2 = op[2:0] == 6; end
                                    4: f.op = F_SUB;
                                    5: f.op = F_SUBR;
                                    6: f.op = F_DIV;
                                    default: f.op = F_DIVR;
                                endcase
                                if (op[2] && wr) begin pd = pi; pop = op[1]; end
                            end
                            1: case (ireg)
                                0: begin f.op = F_MOV; push = 1; pd = pn; f.ea = 0; f.ed = en; end
                                4: begin
                                    f.eb = 0;
                                    f.op = rm == 0 ? F_CHS : rm == 1 ? F_ABS : rm == 4 ? F_TST : F_XAM;
                                    wr = rm < 2;
                                end
                                default: begin
                                    f.op = rm == 2 ? F_SQRT : rm == 4 ? F_RND : F_SCALE;
                                    f.eb = rm == 5 && !fst.v[fst.top + 3'd1];
                                end
                            endcase
                            2: begin f.op = F_UCOM; wr = 0; pop = 1; pop2 = 1; end
                            default: case (ireg)                // DD
                                2, 3: begin f.op = F_MOV; f.eb = e0; f.ea = 0; pd = pi; pop = ireg[0]; end
                                default: begin f.op = F_UCOM; wr = 0; pop = ireg[0]; end
                            endcase
                        endcase
                    end
                    j = mem ? 2'd1 : 2'd0;
                    r[j] = f;
                    r[j + 2'd1] = f;
                    r[j].op = F_FILL;
                    for (int h = 0; h < 2; h++) begin
                        r[j + 2'(h)] = fpa(r[j + 2'(h)], p0, h != 0);
                        if (mem) r[j + 2'(h)] = tb_(r[j + 2'(h)], T15, 2);
                        else r[j + 2'(h)] = fpb(r[j + 2'(h)], op[2:0] == 1 && ireg == 7 ? fst.map[fst.top + 3'd1] :
                                                op[2:0] == 5 && ireg < 4 ? p0 : pi, h != 0);
                        if (wr) r[j + 2'(h)] = fpd(r[j + 2'(h)], pd, h != 0);
                    end
                    // ST(i) destinations: SUB and SUBR name the operand order of the encoding
                    if (wr && !push && !mem && op[2:0] == 5) fs.v[si] = 1;
                    if (push) begin fs.top = fst.top - 3'd1; fs.v[fs.top] = 1; end
                    if (wr && !push && !(op[2:0] == 5)) begin
                        if (pd == pi && !mem && op[2]) fs.v[si] = 1; else fs.v[fst.top] = 1;
                    end
                    if (pop) begin fs.v[fst.top] = 0; fs.top = fst.top + 3'd1; end
                    if (pop2) begin fs.v[fst.top + 3'd1] = 0; fs.top = fst.top + 3'd2; end
                    r[j + 2'd1].fpw = 1;
                end
                if (nofp) begin r[0] = flt(z, 7); r[1] = z; r[2] = z; fs = fst; end
            end
            default: ;
        endcase
        else casez (op)
            8'b1000????: begin
                r[0] = br_(z, B_JCC); r[0].cc = op[3:0]; r[0].fr = ccgrp(op[3:0]); r[0].imm = tgt; r[0].pt = pt; r[0].ptgt = ptgt;
            end
            8'b1001????: begin
                x = br_(z, B_SETCC); x.cc = op[3:0]; x.fr = ccgrp(op[3:0]); x.sz = 0;
                if (!mem) r[0] = setd(x, rm, 0);
                else begin
                    r[0] = td_(x, T14, 0);
                    r[1] = ld; r[1].op = L_LEA; r[1].sz = 2;
                    r[2] = tb_(ta_(st, T15, 2), T14, 0); r[2].sz = 0; r[2].imm = 0; r[2].a16 = 0;
                end
            end
            8'ha3, 8'hab, 8'hb3, 8'hbb, 8'hba: begin
                x = seta(z, rm, sv); x.unit = U_ALU1; x.sz = sv; x.lock = 0;
                x.op = {4'b0110, op == 8'hba ? ireg[1:0] : op[4:3]};
                x.fw = G_CF;
                if (op == 8'hba) x = im_(x, imm); else x = setb(x, ireg, sv);
                if (!mem) begin r[0] = x; if (x.op != A_BT) r[0] = setd(x, rm, sv); end
                else begin
                    lockok = x.op != A_BT;
                    r[0] = ld; r[0].sz = sv; r[0].op = x.op == A_BT ? L_LOAD : L_LOADM;
                    if (x.op == A_BT) r[0].lock = 0;
                    r[1] = ta_(x, T15, sv);
                    if (x.op != A_BT) begin
                        r[1] = td_(r[1], T14, sv);
                        r[2] = tb_(st, T14, sv); r[2].op = L_STD; r[2].av = 0; r[2].sz = sv;
                    end
                end
            end
            8'ha4, 8'ha5, 8'hac, 8'had: begin                  // SHLD, SHRD
                r[0] = z; r[0].unit = U_ALU1; r[0].op = A_SHXC; r[0].sz = sv;
                r[0] = seta(r[0], ireg, sv);
                r[0] = op[0] ? setb(r[0], 1, 0) : im_(r[0], imm);
                r[0] = td_(r[0], T15, 2);
                r[1] = z; r[1].unit = U_ALU1; r[1].op = op[3] ? A_SHRD : A_SHLD;
                r[1] = setd(seta(tb_(r[1], T15, 2), rm, sv), rm, sv);
                r[1].fw = G_ALL; r[1].fr = G_ALL;
            end
            8'haf: begin
                r[0] = ld; r[0].sz = sv;
                x = seta(z, ireg, sv); x.unit = U_FPU; x.op = F_FILL; x.sz = sv;
                x = mem ? tb_(x, T15, sv) : setb(x, rm, sv);
                r[mem ? 1 : 0] = setd(x, ireg, sv);
                x.op = F_IMUL; x.fw = G_ALL;
                r[mem ? 2 : 1] = x;
            end
            8'hb6, 8'hb7, 8'hbe, 8'hbf: begin
                x = z; x.unit = op[3] ? U_ALU1 : U_ALU; x.op = op[3] ? A_MOVSX : A_MOVZX;
                x = setd(x, ireg, sv);
                r[0] = mem ? ld : setb(x, rm, {1'b0, op[0]});
                r[1] = tb_(x, T15, {1'b0, op[0]});
                if (mem) r[0].sz = {1'b0, op[0]};
            end
            8'hbc, 8'hbd: begin
                x = z; x.unit = U_ALU1; x.op = op[0] ? A_BSR : A_BSF;
                x = seta(setd(x, ireg, sv), ireg, sv);         // the destination stays when the source is 0
                x.fw = G_SZ; x.fr = G_ALL;
                r[0] = mem ? ld : setb(x, rm, sv);
                if (mem) r[0].sz = sv;
                r[1] = tb_(x, T15, sv);
            end
            8'b11001???: begin
                r[0] = setd(setb(z, op[2:0], 2), op[2:0], 2); r[0].unit = U_ALU1; r[0].op = A_BSWAP;
            end
            default: ;
        endcase

        // Microcode instructions that accept LOCK check it there.
        if (map != 0 && lock && !lockok) begin r = {z, z, flt(z, 6)}; n = 1; fs = fst; end
        r[0].first = 1;
        if (n != 0) r[n - 2'd1].last = 1;
        for (int i = 0; i < 3; i++) begin
            if (r[i].unit != U_FPU && r[i].unit != U_LD && r[i].unit != U_ST) r[i].lock = 0;
            r[i].fst = fst;
        end
        if (n != 0) r[n - 2'd1].fst = fs;
        fsto = n != 0 ? fs : fst;

        c = '0;
        c.tb = tb; c.op = op; c.mrm = mrm; c.hasm = hasm; c.mem = mem; c.osz = osz; c.asz = asz; c.seg = seg; c.segov = segov;
        c.av = bav; c.base = bbase; c.bv = bbv; c.index = bidx; c.scale = bsc; c.disp = disp; c.imm = imm; c.imm2 = imm2;
        c.repe = repe; c.repne = repne; c.lock = lock; c.eip = eip; c.neip = neip; c.pt = pt; c.ptgt = ptgt; c.fst = fst;
    end
endmodule
