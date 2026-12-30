// Reference for p6_decode: the first decoder, which describes the micro-ops of
// each instruction directly. It was compared with a processor model instruction
// by instruction, but is six times larger.
//
// The micro-ops of an instruction. One table serves the three decoders and
// the microcode sequencer; N is the number of micro-ops an instance delivers
// (4 for decoder D0, 1 for D1 and D2). The sequencer takes three at a time,
// from position `skip` on.
// Micro-op counts follow OPT appendix C and the FOG tables.
//
// Rules: a store's address is checked before the instruction changes a
// register or a flag. A branch is the last micro-op, except the exits of
// repeated string instructions.
/* verilator lint_off SIMILARNAME */
module p6_flow_ref
    import p6_pkg::*;
#(parameter int N = 4) (
    /* verilator lint_off UNUSEDSIGNAL */
    input  insn_t          x,
    input  sys_t           sys,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [5:0]     it,                   // pass through the sequence
    input  logic [4:0]     skip,
    input  logic           df,                   // direction flag before the instruction
    output uop_t [N-1:0]   u,
    output logic [4:0]     n,
    output logic           more,                 // the sequence continues with it + 1
    output logic           br, direct,           // a branch; its target is known now
    output btype_t         bt,
    output logic [31:0]    tgt                   // offset in the segment
);
    localparam logic [4:0] EAX = 0, ECX = 1, EDX = 2, EBX = 3, ESP = 4, EBP = 5, ESI = 6, EDI = 7;
    // Vectors in imm[7:0] of a faulting micro-op
    localparam logic [31:0] V_NOTYET = 32'h100, V_HLT = 32'h200, V_SOFT = 32'h300;
    function automatic logic [31:0] sy(input logic [2:0] f, input logic [3:0] op);
        return V_NOTYET | {25'b0, f, op};
    endfunction

    localparam int SW = N > 1 ? $clog2(N) : 1;
    logic [4:0]  k;
    logic [1:0]  w, v, sw, aw;                   // operand size of this opcode, word or dword, of the stack, of addresses
    logic [31:0] ip, nip, im, step;
    logic        m;
    opnd_t       E, G, no;

    task automatic put(input uop_t p);
        logic [4:0] j;
        j = k - skip;                            // large if before the window
        if (32'(j) < N) u[N > 1 ? j[SW-1:0] : '0] = p;
        k = k + 5'd1;
    endtask
    function automatic opnd_t R(input logic [4:0] r, input logic [1:0] s);
        return '{v: 1'b1, r: r, sz: s, hi: 1'b0};
    endfunction
    function automatic opnd_t X(input logic [2:0] r, input logic [1:0] s);    // as encoded: 4 to 7 are AH to BH
        return s == 0 && r[2] ? '{v: 1'b1, r: {3'b0, r[1:0]}, sz: 2'd0, hi: 1'b1} : R({2'b0, r}, s);
    endfunction
    function automatic opnd_t T(input logic [2:0] r, input logic [1:0] s);
        return R({2'b01, r}, s);
    endfunction
    // ALU: sz is the operation size if there is no destination
    function automatic uop_t A(input port_t p, input logic [6:0] op, input opnd_t d, a, b, input logic [1:0] sz, fw, fr);
        uop_t t;
        t = '0; t.port = p; t.op = op; t.d = d; t.d.sz = sz; t.a = a; t.b = b; t.fw = fw; t.fr = fr;
        return t;
    endfunction
    function automatic uop_t I(input port_t p, input logic [6:0] op, input opnd_t d, a, input logic [31:0] i, input logic [1:0] sz, fw, fr);
        uop_t t;
        t = A(p, op, d, a, '0, sz, fw, fr); t.bimm = 1; t.imm = i;
        return t;
    endfunction
    // Memory: the operand of the instruction, or a register and an offset
    function automatic uop_t EA(input port_t p, input opnd_t d, input logic [1:0] sz, input logic [31:0] off = 0);
        uop_t t;
        t = '0; t.port = p; t.op = {5'b0, sz}; t.d = d; t.a = x.base; t.b = x.idx; t.sc = x.sc; t.imm = x.disp + off; t.seg = x.seg; t.a16 = !x.as;
        return t;
    endfunction
    function automatic uop_t RA(input port_t p, input opnd_t d, input logic [1:0] sz, input opnd_t a, input logic [31:0] off, input logic [2:0] seg);
        uop_t t;
        t = '0; t.port = p; t.op = {5'b0, sz}; t.d = d; t.a = a; t.imm = off; t.seg = seg; t.a16 = a.sz == 1;
        return t;
    endfunction
    function automatic uop_t SD(input opnd_t b);
        uop_t t;
        t = '0; t.port = P_STD; t.b = b;
        return t;
    endfunction
    function automatic uop_t SI(input logic [31:0] i);
        uop_t t;
        t = '0; t.port = P_STD; t.bimm = 1; t.imm = i;
        return t;
    endfunction
    function automatic uop_t J(input logic [6:0] op, input opnd_t a, input logic [31:0] i, input logic [1:0] fr);
        uop_t t;
        t = '0; t.port = P_1; t.op = op; t.a = a; t.imm = i; t.fr = fr; t.br = 1; t.d.sz = 2;
        return t;
    endfunction
    function automatic uop_t F(input logic [31:0] i);
        uop_t t;
        t = '0; t.port = P_NONE; t.fault = 1; t.imm = i;
        return t;
    endfunction
    function automatic uop_t MOV(input opnd_t d, input opnd_t b);
        return A(P_01, X_MOV, d, '0, b, d.sz, 0, 0);
    endfunction
    function automatic uop_t SP(input logic [31:0] i);
        return I(P_01, X_ADD, R(ESP, sw), R(ESP, sw), i, sw, 0, 0);
    endfunction
    function automatic uop_t ADDR(input logic [4:0] r, input logic [31:0] i);  // address register, no flags
        return I(P_01, X_ADD, R(r, aw), R(r, aw), i, aw, 0, 0);
    endfunction
    function automatic logic [31:0] bytes(input logic [1:0] s);
        return 32'd1 << s;
    endfunction
    // Read the memory operand, or name the register
    task automatic src(input logic [1:0] s);
        if (m) begin put(EA(P_LD, T(0, s), s)); E = T(0, s); end else E = X(x.rm, s);
    endtask
    // The same for an operand that is written afterwards
    function automatic uop_t for_write(input uop_t load);
        load.rmw = 1;
        return load;
    endfunction
    task automatic rmw(input logic [1:0] s);
        if (m) begin
            E = T(0, s);
            put(for_write(EA(P_LD, E, s)));
            put(EA(P_STA, no, s));
        end else E = X(x.rm, s);
    endtask
    task automatic push(input logic [1:0] s, input uop_t d);
        put(RA(P_STA, no, s, R(ESP, sw), -bytes(s), 3'd2)); put(d); put(SP(-bytes(s)));
    endtask

    logic [1:0] FA;                              // both flag groups
    always_comb begin
        logic rep, w8;
        logic [6:0] op;
        logic [31:0] c;
        uop_t t;
        for (int i = 0; i < N; i++) u[i] = '0;
        k = 0; more = 0; br = 0; direct = 0; bt = BT_COND; tgt = 0; no = '0; FA = 2'b11; op = 0; c = 0; t = '0;
        w8 = !x.op[0];
        v = x.os ? 2'd2 : 2'd1; w = w8 ? 2'd0 : v; sw = sys.ss32 ? 2'd2 : 2'd1; aw = x.as ? 2'd2 : 2'd1;
        ip = x.la - sys.base[1]; nip = x.nla - sys.base[1];
        im = x.imm; m = x.mem; rep = x.rep != 0;
        E = X(x.rm, w); G = X(x.rg, w);
        step = df ? -bytes(w) : bytes(w);

        if (x.pf) put(F(14));
        else if (x.bad) put(F(13));
        else if (!x.tb) case (x.op) inside
            [8'h00:8'h3f]: if (x.op[2:1] == 3) begin
                case (x.op)
                    8'h27, 8'h2f: put(A(P_0, x.op[3] ? X_DAS : X_DAA, R(EAX, 0), R(EAX, 0), no, 0, FA, FA));
                    8'h37, 8'h3f: put(A(P_0, x.op[3] ? X_AAS : X_AAA, R(EAX, 1), R(EAX, 1), no, 1, FA, FA));
                    default: if (x.op[5]) put(F(V_NOTYET));
                    else if (x.op[0]) begin put(RA(P_LD, T(0, v), v, R(ESP, sw), 0, 3'd2)); t = F(sy(x.op[5:3], 11)); t.d.sz = v; put(t); end
                    else push(v, SI({16'b0, sys.sel[x.op[5:3]]}));   // PUSH of a segment register
                endcase
            end else begin
                op = {4'b0, x.op[5:3]};
                alu(op, x.op[2] ? 2'd2 : {1'b0, x.op[1]}, x.op[2], im);
            end
            [8'h40:8'h4f]: put(I(P_01, x.op[3] ? X_SUB : X_ADD, R({2'b0, x.op[2:0]}, v), R({2'b0, x.op[2:0]}, v), 1, v, 2'b10, 0));
            [8'h50:8'h57]: push(v, SD(R({2'b0, x.op[2:0]}, v)));
            [8'h58:8'h5f]: if (x.op[2:0] == 4) begin
                put(RA(P_LD, T(0, v), v, R(ESP, sw), 0, 3'd2));
                if (v < sw) put(SP(bytes(v)));
                put(MOV(R(ESP, v), T(0, v)));
            end else begin put(RA(P_LD, R({2'b0, x.op[2:0]}, v), v, R(ESP, sw), 0, 3'd2)); put(SP(bytes(v))); end
            8'h60: begin                         // PUSHA
                for (int i = 0; i < 8; i++) begin
                    put(RA(P_STA, no, v, R(ESP, sw), -(32'(i + 1) << v), 3'd2)); put(SD(R(5'(i), v)));
                end
                put(SP(-(32'd8 << v)));
            end
            // ASSUMPTION P13: a page fault in the middle leaves the registers
            // already read changed; ESP is not, so that POPA can be repeated
            8'h61: begin
                for (int i = 0; i < 8; i++) if (i != 3) put(RA(P_LD, R(5'(7 - i), v), v, R(ESP, sw), 32'(i) << v, 3'd2));
                put(SP(32'd8 << v));
            end
            [8'h6c:8'h6f]:
                put(F({17'b0, x.seg, !x.as, |x.rep, 6'h1a, 1'b1, x.op[1],
                       x.op[0] ? (x.os ? 2'd3 : 2'd2) : 2'd1}));
            8'h62: if (!m) put(F(6)); else begin
                t = A(P_0, X_LEA, T(0, aw), x.base, x.idx, aw, 0, 0);
                t.op = 7'(X_LEA) | {5'b0, x.sc}; t.imm = x.disp; put(t);
                t = F({15'd0, x.rg, x.os, x.seg, 10'h1cd}); t.a16 = !x.as; put(t);
            end
            8'h63: if (!sys.pe || sys.efl[17]) put(F(6)); else begin
                E = m ? T(0, 1) : X(x.rm, 1);
                if (m) begin put(for_write(EA(P_LD, E, 1))); put(EA(P_STA, no, 1)); end
                put(A(P_01, X_ARPL, E, E, X(x.rg, 1), 1, 2, 2));
                if (m) put(SD(E));
            end
            8'h68, 8'h6a: push(v, SI(im));
            8'h69, 8'h6b: begin src(v); put(I(P_0, X_IMUL, X(x.rg, v), E, im, v, FA, 0)); end
            [8'h70:8'h7f]: jump({3'b100, x.op[3:0]}, no, cond_fr(x.op[3:1]));
            [8'h80:8'h83]: alu({4'b0, x.rg}, 2'd0, 1'b1, im);
            8'h84, 8'h85: begin src(w); put(A(P_01, X_AND, no, E, G, w, FA, 0)); end
            8'h86, 8'h87: begin
                rmw(w);
                if (m) begin put(SD(G)); put(MOV(G, T(0, w))); end
                else begin put(MOV(T(0, w), E)); put(MOV(E, G)); put(MOV(G, T(0, w))); end
            end
            8'h88, 8'h89: if (m) begin put(EA(P_STA, no, w)); put(SD(G)); end else put(MOV(E, G));
            8'h8a, 8'h8b: if (m) put(EA(P_LD, G, w)); else put(MOV(G, E));
            8'h8d: if (!m) put(F(6)); else begin
                if (v > aw) begin lea(T(0, aw), aw); put(MOV(R({2'b0, x.rg}, v), T(0, v))); end else lea(R({2'b0, x.rg}, v), v);
            end
            8'h8f: if (x.rg != 0) put(F(6)); else begin   // the address uses ESP after the increment
                put(RA(P_LD, m || x.rm == 4 ? T(0, v) : X(x.rm, v), v, R(ESP, sw), 0, 3'd2));
                if (m) begin put(EA(P_STA, no, v, x.base.v && x.base.r == ESP ? bytes(v) : 0)); put(SD(T(0, v))); put(SP(bytes(v))); end
                else put(SP(bytes(v)));
                if (!m && x.rm == 4) put(MOV(R(ESP, v), T(0, v)));
            end
            8'h90: put(A(P_01, X_MOV, no, no, no, 2, 0, 0));
            [8'h91:8'h97]: begin put(MOV(T(0, v), R(EAX, v))); put(MOV(R(EAX, v), R({2'b0, x.op[2:0]}, v))); put(MOV(R({2'b0, x.op[2:0]}, v), T(0, v))); end
            8'h98: put(A(P_01, x.os ? X_SX16 : X_SX8, R(EAX, v), no, R(EAX, v - 2'd1), v, 0, 0));
            8'h99: put(I(P_0, X_SAR, R(EDX, v), R(EAX, v), 31, v, 0, 0));
            8'h9c: begin put(I(P_01, X_RDF, T(0, 2), no, {sys.efl[31:18], 2'b0, sys.efl[15:11], df, sys.efl[9:0]} & 32'hfffff72a, 2, 0, FA)); push(v, SD(T(0, v))); end
            8'h9e: put(A(P_01, X_SAHF, no, X(4, 0), no, 0, FA, 2'b10));
            8'h9f: put(I(P_01, X_RDF, X(4, 0), no, 0, 0, 0, FA));
            [8'ha0:8'ha1]: put(EA(P_LD, R(EAX, w), w));
            [8'ha2:8'ha3]: begin put(EA(P_STA, no, w)); put(SD(R(EAX, w))); end
            [8'ha4:8'ha7], [8'haa:8'haf]: begin
                more = rep;
                if (rep) begin put(J(X_JZ, R(ECX, aw), nip, 0)); end
                case (x.op[3:1])
                    3'd2: begin                  // MOVS
                        put(RA(P_LD, T(0, w), w, R(ESI, aw), 0, x.seg)); put(RA(P_STA, no, w, R(EDI, aw), 0, 3'd0)); put(SD(T(0, w)));
                        put(ADDR(ESI, step)); put(ADDR(EDI, step));
                    end
                    3'd3: begin                  // CMPS
                        put(RA(P_LD, T(0, w), w, R(ESI, aw), 0, x.seg)); put(RA(P_LD, T(1, w), w, R(EDI, aw), 0, 3'd0));
                        put(A(P_01, X_CMP, no, T(0, w), T(1, w), w, FA, 0)); put(ADDR(ESI, step)); put(ADDR(EDI, step));
                    end
                    3'd5: begin                  // STOS
                        put(RA(P_STA, no, w, R(EDI, aw), 0, 3'd0)); put(SD(R(EAX, w))); put(ADDR(EDI, step));
                    end
                    3'd6: begin put(RA(P_LD, R(EAX, w), w, R(ESI, aw), 0, x.seg)); put(ADDR(ESI, step)); end
                    default: begin               // SCAS
                        put(RA(P_LD, T(1, w), w, R(EDI, aw), 0, 3'd0)); put(A(P_01, X_CMP, no, R(EAX, w), T(1, w), w, FA, 0)); put(ADDR(EDI, step));
                    end
                endcase
                if (rep) begin
                    put(ADDR(ECX, -32'd1));
                    if (x.op[2:1] == 3) put(J({6'b100010, x.rep[0]}, no, nip, 2'b10));   // F3 ends at not equal
                end
            end
            8'ha8, 8'ha9: put(I(P_01, X_AND, no, R(EAX, w), im, w, FA, 0));
            [8'hb0:8'hb7]: put(I(P_01, X_MOV, X(x.op[2:0], 0), no, im, 0, 0, 0));
            [8'hb8:8'hbf]: put(I(P_01, X_MOV, R({2'b0, x.op[2:0]}, v), no, im, v, 0, 0));
            8'hc0, 8'hc1: shift(no, im);
            8'hd0, 8'hd1: shift(no, 1);
            8'hd2, 8'hd3: shift(R(ECX, 0), 0);
            8'hc2, 8'hc3: begin
                put(RA(P_LD, T(0, v), v, R(ESP, sw), 0, 3'd2)); put(SP(bytes(v) + (x.op[0] ? 32'b0 : im)));
                jind(T(0, v), BT_RET);
            end
            8'hc6, 8'hc7: if (x.rg != 0) put(F(6)); else if (m) begin put(EA(P_STA, no, w)); put(SI(im)); end
                else put(I(P_01, X_MOV, E, no, im, w, 0, 0));
            8'hc8: begin                         // ENTER: T1 is the new frame pointer
                if (it == 0) begin
                    put(RA(P_STA, no, v, R(ESP, sw), -bytes(v), 3'd2)); put(SD(R(EBP, v)));
                    put(I(P_01, X_ADD, T(1, 2), R(ESP, 2), -bytes(v), 2, 0, 0));
                    if (sw == 1) put(I(P_01, X_AND, T(1, 2), T(1, 2), 32'hffff, 2, 0, 0));
                    more = x.imm2[4:0] != 0;
                end else if (it < {1'b0, x.imm2[4:0]}) begin
                    put(RA(P_LD, T(0, v), v, R(EBP, sw), -(32'(it) << v), 3'd2));
                    put(RA(P_STA, no, v, R(ESP, sw), -((32'(it) + 1) << v), 3'd2)); put(SD(T(0, v)));
                    more = 1;
                end else begin
                    put(RA(P_STA, no, v, R(ESP, sw), -((32'(it) + 1) << v), 3'd2)); put(SD(T(1, v)));
                end
                if (!more) begin
                    c = x.imm2[4:0] == 0 ? bytes(v) : (32'(x.imm2[4:0]) + 1) << v;
                    put(MOV(R(EBP, v), T(1, v))); put(SP(-(c + im)));
                end
            end
            8'hc9: begin                         // LEAVE
                put(RA(P_LD, T(0, v), v, R(EBP, sw), 0, 3'd2)); put(I(P_01, X_ADD, R(ESP, sw), R(EBP, sw), bytes(v), sw, 0, 0)); put(MOV(R(EBP, v), T(0, v)));
            end
            8'h8c: if (x.rg > 5) put(F(6)); else if (m) begin put(EA(P_STA, no, 1)); put(SI({16'b0, sys.sel[x.rg]})); end
                   else put(I(P_01, X_MOV, X(x.rm, v), no, {16'b0, sys.sel[x.rg]}, v, 0, 0));
            8'h8e: if (x.rg > 5 || x.rg == 1) put(F(6)); else begin
                if (m) put(EA(P_LD, T(0, 1), 1)); else put(MOV(T(0, 2), X(x.rm, 2)));
                put(F(sy(x.rg, 10)));
            end
            8'hc4, 8'hc5: if (!m) put(F(6)); else begin
                put(EA(P_LD, T(0, v), v)); put(EA(P_LD, T(1, 1), 1, bytes(v))); t = F(sy(x.op[0] ? 3 : 0, 12)); put(t);
            end
            8'h9a, 8'hea: begin
                put(I(P_01, X_MOV, T(0, v), no, im, v, 0, 0)); put(I(P_01, X_MOV, T(1, 2), no, {16'b0, x.disp[15:0]}, 2, 0, 0));
                put(F(sy(1, x.op == 8'h9a ? 14 : 13)));
            end
            8'hca, 8'hcb: begin put(I(P_01, X_MOV, T(0, 2), no, im, 2, 0, 0)); put(F(sy(1, 15))); end
            8'hcc: put(F(V_SOFT | 3));
            8'hcd: put(F(V_SOFT | {24'b0, im[7:0]}));
            8'hce: put(F(32'h1cc));
            8'hcf: put(F(sy(0, 1)));                                     // IRET
            8'h9d: begin put(RA(P_LD, T(0, v), v, R(ESP, sw), 0, 3'd2)); put(F(sy(1, 0))); end   // POPF
            8'hfa: put(F(sy(0, 8)));                                     // CLI
            8'hfb: put(F(sy(0, 9)));                                     // STI
            8'hd4: begin                         // AAM
                put(I(P_0, X_DIV, T(0, 0), R(EAX, 0), im, 0, 0, 0)); put(I(P_0, X_ROL, R(EAX, 1), T(0, 1), 8, 1, 0, 0));
                put(A(P_01, X_OR, no, R(EAX, 0), no, 0, FA, 0));
            end
            8'hd5: begin                         // AAD
                put(I(P_0, X_MUL8, T(0, 1), X(4, 0), im, 1, 0, 0)); put(A(P_01, X_ADD, R(EAX, 0), R(EAX, 0), T(0, 0), 0, FA, 0));
                put(I(P_01, X_MOV, X(4, 0), no, 0, 0, 0, 0));
            end
            8'hd7: begin t = RA(P_LD, R(EAX, 0), 0, R(EBX, aw), 0, x.seg); t.b = R(EAX, 0); put(t); end
            8'he0, 8'he1: begin
                put(ADDR(ECX, -32'd1)); put(A(P_01, X_CC, T(0, 2), R(ECX, aw), no, 2, 0, 2'b10));
                jump(x.op[0] ? X_JNZE : X_JNZNE, T(0, 2), 0);
            end
            8'he2: begin put(ADDR(ECX, -32'd1)); jump(X_JNZ, R(ECX, aw), 0); end
            8'he3: jump(X_JZ, R(ECX, aw), 0);
            [8'he4:8'he7], [8'hec:8'hef]:
                put(F({14'b0, x.op[3] ? 8'd0 : x.imm[7:0], 6'h18, x.op[3], x.op[1],
                       x.op[0] ? (x.os ? 2'd3 : 2'd2) : 2'd1}));
            8'he8: begin push(v, SI(nip)); jump(X_JMP, no, 0); bt = BT_CALL; end
            8'he9, 8'heb: jump(X_JMP, no, 0);
            8'hf4: put(F(V_HLT));
            8'hf5: put(A(P_01, X_CMC, no, no, no, 2, 2'b01, 2'b01));
            8'hf8: put(I(P_01, X_ADD, no, no, 0, 2, 2'b01, 0));
            8'hf9: put(I(P_01, X_SUB, no, no, 1, 2, 2'b01, 0));     // 0 - 1 borrows
            8'hfc, 8'hfd: put(A(P_01, X_MOV, no, no, no, 2, 0, 0));  // the decoder keeps the direction flag
            8'hf6, 8'hf7: case (x.rg)
                0, 1: begin src(w); put(I(P_01, X_AND, no, E, im, w, FA, 0)); end
                2: begin rmw(w); put(A(P_01, X_NOT, E, E, no, w, 0, 0)); if (m) put(SD(T(0, w))); end
                3: begin rmw(w); put(A(P_01, X_SUB, E, no, E, w, FA, 0)); if (m) put(SD(T(0, w))); end
                4, 5: begin
                    src(w);
                    if (w8) put(A(P_0, x.rg[0] ? X_IMUL8 : X_MUL8, R(EAX, 1), R(EAX, 0), E, 1, FA, 0));
                    else begin
                        put(A(P_0, x.rg[0] ? X_IMUL : X_MUL, T(1, v), R(EAX, v), E, v, FA, 0));
                        put(MOV(R(EAX, v), T(1, v))); put(A(P_01, X_HIGH, R(EDX, v), T(1, v), no, v, 0, 0));
                    end
                end
                default: begin
                    src(w);
                    if (w8) begin put(A(P_0, x.rg[0] ? X_IDIV : X_DIV, T(1, 0), R(EAX, 1), E, 0, 0, 0)); put(MOV(R(EAX, 1), T(1, 1))); end
                    else begin
                        put(A(P_0, X_CAT, T(1, v), R(EDX, v), R(EAX, v), v, 0, 0)); put(A(P_0, x.rg[0] ? X_IDIV : X_DIV, T(1, v), T(1, v), E, v, 0, 0));
                        put(MOV(R(EAX, v), T(1, v))); put(A(P_01, X_HIGH, R(EDX, v), T(1, v), no, v, 0, 0));
                    end
                end
            endcase
            8'hfe, 8'hff: case (x.rg)
                0, 1: begin rmw(w); put(I(P_01, x.rg[0] ? X_SUB : X_ADD, E, E, 1, w, 2'b10, 0)); if (m) put(SD(T(0, w))); end
                2: if (w8) put(F(6)); else begin
                    src(v);
                    if (!m && x.rm == 4) begin put(MOV(T(0, v), E)); E = T(0, v); end
                    push(v, SI(nip)); jind(E, BT_CALL);
                end
                4: if (w8) put(F(6)); else begin src(v); jind(E, BT_JUMP); end
                6: if (w8) put(F(6)); else begin src(v); push(v, SD(E)); end
                3, 5: if (w8) put(F(6)); else if (!m) put(F(6)); else begin
                    put(EA(P_LD, T(0, v), v)); put(EA(P_LD, T(1, 1), 1, bytes(v))); put(F(sy(1, x.rg == 3 ? 14 : 13)));
                end
                default: put(F(6));
            endcase
            8'hd6, 8'hf1: put(F(6));
            default: put(F(V_NOTYET));
        endcase else case (x.op) inside
            8'ha2: put(F(32'h1c1));
            8'h30: put(F(32'h1c2));
            8'h31: put(F(32'h1c3));
            8'h32: put(F(32'h1c4));
            8'h33: put(F(32'h1c5));
            8'h06: put(F(sy(7, 0)));  // CLTS
            8'h08, 8'h09: put(F(x.op[0] ? 32'h1cb : 32'h1ca));  // INVD, WBINVD
            8'h0b: put(F(6));
            8'h00: if (x.rg <= 1) begin
                if (m) begin
                    t = A(P_0, X_LEA, T(0, aw), x.base, x.idx, aw, 0, 0); t.op = 7'(X_LEA) | {5'b0, x.sc}; t.imm = x.disp; put(t);
                end
                t = F({18'b0, x.os, x.seg, 6'h1b, m, x.rg[0] ? 3'd2 : 3'd1});
                if (m) t.a16 = !x.as; else t.d = X(x.rm, 2);
                put(t);
            end else if (x.rg >= 6) put(F(6)); else begin  // LLDT, LTR, VERR, VERW
                if (m) put(EA(P_LD, T(0, 1), 1)); else put(MOV(T(0, 2), X(x.rm, 2)));
                if (x.rg >= 4) put(F(x.rg == 4 ? 32'h1c6 : 32'h1c7));
                else put(F(sy(x.rg == 2 ? 1 : 0, 7)));
            end
            8'h02, 8'h03: begin
                if (m) put(EA(P_LD, T(0, 1), 1)); else put(MOV(T(0, 2), X(x.rm, 2)));
                put(F({18'b0, x.os, x.rg, 9'h0e4, x.op[0]}));
            end
            8'h01: if ((m && x.rg <= 1) || x.rg == 4) begin
                if (m) begin
                    t = A(P_0, X_LEA, T(0, aw), x.base, x.idx, aw, 0, 0); t.op = 7'(X_LEA) | {5'b0, x.sc}; t.imm = x.disp; put(t);
                end
                t = F({18'b0, x.os, x.seg, 6'h1b, m, x.rg == 4 ? 3'd3 : x.rg[0] ? 3'd5 : 3'd4});
                if (m) t.a16 = !x.as; else t.d = X(x.rm, 2);
                put(t);
            end else if (x.rg == 6) begin
                if (m) put(EA(P_LD, T(0, 1), 1)); else put(MOV(T(0, 2), X(x.rm, 2)));
                put(F({18'b0, x.os, x.seg, 10'h1b4}));
            end else if (m && x.rg inside {3'd2, 3'd3, 3'd7}) begin   // LGDT, LIDT, INVLPG
                t = A(P_0, X_LEA, T(0, aw), x.base, x.idx, aw, 0, 0); t.op = 7'(X_LEA) | {5'b0, x.sc}; t.imm = x.disp; put(t);
                t = F(sy(x.seg, x.rg == 2 ? 4 : x.rg == 3 ? 5 : 6)); t.a16 = !x.as; put(t);
            end else put(F(V_NOTYET));
            8'ha0, 8'ha8: push(v, SI({16'b0, sys.sel[x.op[5:3]]}));
            8'ha1, 8'ha9: begin put(RA(P_LD, T(0, v), v, R(ESP, sw), 0, 3'd2)); put(F(sy(x.op[5:3], 11))); end
            8'hb2, 8'hb4, 8'hb5: if (!m) put(F(6)); else begin
                put(EA(P_LD, T(0, v), v)); put(EA(P_LD, T(1, 1), 1, bytes(v))); put(F(sy(x.op[2:0], 12)));
            end
            8'h21: if (m) put(F(6)); else begin t = F(10'h1d0 + 10'(x.rg)); t.d = X(x.rm, 2); put(t); end
            8'h23: if (m) put(F(6)); else begin put(MOV(T(0, 2), X(x.rm, 2))); put(F(10'h1d8 + 10'(x.rg))); end
            8'h20: if (m) put(F(6)); else begin t = F(sy(x.rg, 3)); t.d = X(x.rm, 2); put(t); end   // MOV r, CR
            8'h22: if (m) put(F(6)); else begin put(MOV(T(0, 2), X(x.rm, 2))); put(F(sy(x.rg, 2))); end
            [8'h18:8'h1f]: put(A(P_01, X_MOV, no, no, no, 2, 0, 0)); // reserved NOPs, also the long NOP 1F
            [8'h40:8'h4f]: begin
                src(v);
                put(A(P_01, X_CC, T(1, 2), X(x.rg, v), no, 2, 0, cond_fr(x.op[3:1])));
                sel(X(x.rg, v), T(1, v), E, x.op[3:0], v);
            end
            [8'h80:8'h8f]: jump({3'b100, x.op[3:0]}, no, cond_fr(x.op[3:1]));
            [8'h90:8'h9f]: begin
                put(I(P_01, X_SET, m ? T(0, 0) : X(x.rm, 0), no, {28'b0, x.op[3:0]}, 0, 0, cond_fr(x.op[3:1])));
                if (m) begin put(EA(P_STA, no, 0)); put(SD(T(0, 0))); end
            end
            8'ha3, 8'hab, 8'hb3, 8'hbb: if (!m) put(A(P_01, X_BT + {5'b0, x.op[4:3]}, x.op[4:3] == 0 ? no : X(x.rm, v), X(x.rm, v), X(x.rg, v), v, 2'b01, 0));
            else begin                           // the bit offset reaches outside the operand
                put(I(P_0, X_SAR, T(1, v), X(x.rg, v), v == 2 ? 5 : 4, v, 0, 0));
                if (v == 1) put(A(P_01, X_SX16, T(1, 2), no, T(1, 1), 2, 0, 0));
                lea(T(2, 2), 2);
                put(A(P_0, X_LEA + {5'b0, v}, T(2, 2), T(2, 2), T(1, 2), 2, 0, 0));
                t = RA(P_LD, T(0, v), v, T(2, aw), 0, x.seg);
                t.rmw = x.op[4:3] != 0; put(t);
                if (x.op[4:3] != 0) put(RA(P_STA, no, v, T(2, aw), 0, x.seg));
                put(A(P_01, X_BT + {5'b0, x.op[4:3]}, x.op[4:3] == 0 ? no : T(0, v), T(0, v), X(x.rg, v), v, 2'b01, 0));
                if (x.op[4:3] != 0) put(SD(T(0, v)));
            end
            8'hba: if (!x.rg[2]) put(F(6)); else begin
                if (x.rg[1:0] == 0) src(v); else rmw(v);
                put(I(P_01, X_BT + {5'b0, x.rg[1:0]}, x.rg[1:0] == 0 ? no : E, E, im, v, 2'b01, 0));
                if (m && x.rg[1:0] != 0) put(SD(T(0, v)));
            end
            8'ha4, 8'ha5, 8'hac, 8'had: begin
                rmw(v);
                put(x.op[3] ? A(P_0, X_CAT, T(1, v), X(x.rg, v), E, v, 0, 0) : A(P_0, X_CAT, T(1, v), E, X(x.rg, v), v, 0, 0));
                op = x.op[3] ? X_SHRD : X_SHLD;
                if (x.op[0]) put(A(P_0, op, E, T(1, v), R(ECX, 0), v, FA, FA));
                else if (im[4:0] == 0) put(MOV(E, E));
                else put(I(P_0, op, E, T(1, v), im, v, FA, 0));
                if (m) put(SD(T(0, v)));
            end
            8'haf: begin src(v); put(A(P_0, X_IMUL, X(x.rg, v), X(x.rg, v), E, v, FA, 0)); end
            8'hb0, 8'hb1: begin                  // CMPXCHG
                rmw(w); if (!m) begin put(MOV(T(0, w), E)); end
                put(A(P_01, X_CMP, no, R(EAX, w), T(0, w), w, FA, 0));
                put(A(P_01, X_CC, T(1, 2), T(0, w), no, 2, 0, 2'b10)); put(A(P_01, X_CC, T(2, 2), R(EAX, w), no, 2, 0, 2'b10));
                sel(m ? T(1, w) : E, T(1, w), G, 4'd4, w);
                if (m) put(SD(T(1, w)));
                // If the accumulator is the destination too, the comparison was equal
                if (m || x.rm != 0) sel(R(EAX, w), T(2, w), T(0, w), 4'd5, w);
            end
            8'hb6, 8'hb7: if (m) put(EA(P_LD, X(x.rg, v), {1'b0, x.op[0]})); else put(MOV(X(x.rg, v), X(x.rm, {1'b0, x.op[0]})));
            8'hbe, 8'hbf: if (m) begin t = EA(P_LD, X(x.rg, v), {1'b0, x.op[0]}); t.op[2] = 1; put(t); end
                else put(A(P_01, x.op[0] ? X_SX16 : X_SX8, X(x.rg, v), no, X(x.rm, {1'b0, x.op[0]}), v, 0, 0));
            8'hbc, 8'hbd: begin
                src(v); if (!m) begin put(MOV(T(0, v), E)); E = T(0, v); end
                put(A(P_0, x.op[0] ? X_BSR : X_BSF, X(x.rg, v), X(x.rg, v), E, v, 2'b10, 2'b10));
            end
            8'hc0, 8'hc1: begin                  // XADD
                rmw(w);
                put(A(P_01, X_MOV, T(1, w), no, E, w, 0, 0));
                put(A(P_01, X_ADD, T(2, w), E, G, w, FA, 0));
                if (m) begin put(SD(T(2, w))); put(MOV(G, T(1, w))); end
                else begin put(MOV(G, T(1, w))); put(MOV(E, T(2, w))); end
            end
            8'hc7: if (x.rg != 1 || !m) put(F(6)); else begin   // CMPXCHG8B
                put(for_write(EA(P_LD, T(0, 3), 3))); put(EA(P_STA, no, 3));
                put(A(P_01, X_HIGH, T(1, 2), T(0, 2), no, 2, 0, 0));
                put(A(P_01, X_XOR, T(2, 2), T(0, 2), R(EAX, 2), 2, 0, 0)); put(A(P_01, X_XOR, T(3, 2), T(1, 2), R(EDX, 2), 2, 0, 0));
                put(A(P_01, X_ZF, no, T(2, 2), T(3, 2), 2, 2'b10, 2'b10));
                put(A(P_0, X_CAT, T(4, 2), R(ECX, 2), R(EBX, 2), 2, 0, 0)); put(A(P_01, X_CC, T(5, 2), T(0, 3), no, 2, 0, 2'b10));
                sel(T(4, 3), T(5, 3), T(4, 3), 4'd4, 3); put(SD(T(4, 3)));
                put(A(P_01, X_CC, T(5, 2), R(EAX, 2), no, 2, 0, 2'b10)); sel(R(EAX, 2), T(5, 2), T(0, 2), 4'd5, 2);
                put(A(P_01, X_CC, T(5, 2), R(EDX, 2), no, 2, 0, 2'b10)); sel(R(EDX, 2), T(5, 2), T(1, 2), 4'd5, 2);
            end
            [8'hc8:8'hcf]: put(A(P_01, X_BSWAP, R({2'b0, x.op[2:0]}, 2), R({2'b0, x.op[2:0]}, 2), no, 2, 0, 0));
            8'hff: put(F(6));
            default: put(F(V_NOTYET));
        endcase

        n = k;
        for (int i = 0; i < N; i++) begin
            u[i].eip = ip; u[i].next = nip; u[i].rsp = x.rsp;
            u[i].df = !x.tb && x.op[7:1] == 7'h7e ? x.op[0] : df;
            u[i].first = skip + 5'(i) == 0 && it == 0;
            u[i].last = skip + 5'(i + 1) == k && !(more && !x.tb && x.op == 8'hc8);
            u[i].locked = !x.tb && x.mem && x.op[7:1] == 7'h43;
            u[i].rep_end = u[i].last && more;
            u[i].bt = bt; u[i].br = u[i].br && br;
        end
    end

    // The eight operations of ALU opcodes. form 0: r/m, reg. 1: reg, r/m. 2: accumulator, immediate
    task automatic alu(input logic [6:0] op, input logic [1:0] form, input logic imd, input logic [31:0] i);
        opnd_t d, a, b;
        logic two;
        uop_t t;
        two = op == X_ADC || op == X_SBB;
        b = G; a = G;
        if (form == 2) a = R(EAX, w);
        else if (form == 1) begin src(w); b = E; end
        else begin if (op == X_CMP) src(w); else rmw(w); a = E; end
        d = op == X_CMP ? no : a;
        // The flags travel with the first operand
        if (two) begin put(A(P_01, X_CC, T(2, 2), a, no, 2, 0, 2'b01)); a = T(2, w); end
        t = A(P_01, op, d, a, b, w, 2'b11, 0);
        if (imd) begin t.b = '0; t.bimm = 1; t.imm = i; end
        // XOR and SUB of a register with itself mark it as zero (FOG 6.8)
        t.zero = !imd && (op == X_XOR || op == X_SUB) && a == b && w == 2;
        put(t);
        if (form == 0 && m && op != X_CMP) put(SD(T(0, w)));
    endtask
    task automatic shift(input opnd_t cnt, input logic [31:0] i);
        logic [6:0] op;
        opnd_t a;
        rmw(w);
        a = E;
        op = {4'b0001, x.rg == 6 ? 3'd4 : x.rg};
        if (x.rg[2:1] == 1) begin put(A(P_0, X_CC, T(2, 2), E, no, 2, 0, 2'b11)); a = T(2, w); end
        if (cnt.v) put(A(P_0, op, E, a, cnt, w, 2'b11, 2'b11));
        else if (i[4:0] == 0) put(I(P_0, X_OR, E, E, 0, w, 0, 0));
        else put(I(P_0, op, E, a, i, w, 2'b11, x.rg[2] ? 2'b00 : 2'b10));
        if (m) put(SD(T(0, w)));
    endtask
    task automatic lea(input opnd_t d, input logic [1:0] s);
        uop_t t;
        t = A(P_0, X_LEA + {5'b0, x.sc}, d, x.base, x.idx, s, 0, 0); t.imm = x.disp;
        put(t);
    endtask
    task automatic sel(input opnd_t d, a, b, input logic [3:0] c, input logic [1:0] s);
        uop_t t;
        t = A(P_01, X_CMOV, d, a, b, s, 0, 0); t.imm = {28'b0, c};
        put(t);
    endtask
    task automatic jump(input logic [6:0] op, input opnd_t a, input logic [1:0] fr);
        br = 1; direct = 1; bt = op == X_JMP ? BT_JUMP : BT_COND;
        tgt = (nip + im) & (x.os ? 32'hffffffff : 32'hffff);
        put(J(op, a, tgt, fr));
    endtask
    task automatic jind(input opnd_t a, input btype_t t);
        br = 1; bt = t;
        put(J(X_JIND, a, x.hit ? x.tgt - sys.base[1] : nip, 0));
    endtask
endmodule
