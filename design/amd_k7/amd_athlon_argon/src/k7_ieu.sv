// Integer execution unit: everything that takes one clock, and branches. RCL and RCR by more than 1 take five.
// Also what only microcode uses: tests for the sequencer, conditional exceptions, special registers (specification 8.5, 8.6).
module k7_ieu
    import k7_pkg::*;
(
    input  logic        clk, rst_n,
    input  logic        v,                      // `x` is new
    input  logic        cancel,                 // it has to stop: void, or removed
    input  xop_t        x,                      // stays while `more`
    input  pred_t       pred,
    input  logic [31:0] cs_limit, sreg,         // sreg: the special register `x.imm`
    input  logic [1:0]  cpl,
    output logic        more,                   // not the last clock
    output logic [31:0] data,                   // the whole register, or the bytes to store
    output flags_t      f,
    output logic        wrong,
    output logic [31:0] goal,                   // where a branch goes
    output logic        yes,                    // for the sequencer
    output exc_t        exc                     // it cannot complete
);
    logic [31:0] a, b, r, mask, top;
    logic [5:0]  w;                             // width
    logic        ci;
    always_comb begin
        unique case (x.sz)
            2'd0:    begin w = 6'd8;  mask = 32'h0000_00ff; top = 32'h0000_0080; end
            2'd1:    begin w = 6'd16; mask = 32'h0000_ffff; top = 32'h0000_8000; end
            default: begin w = 6'd32; mask = 32'hffff_ffff; top = 32'h8000_0000; end
        endcase
        a  = (x.ah ? 32'(x.a[15:8]) : x.a) & mask;
        b  = x.bh ? 32'(x.b[15:8]) : x.b;
        ci = x.f.c;
    end

    function automatic logic cond(logic [3:0] cc, flags_t g);
        logic r_;
        unique case (cc[3:1])
            3'd0: r_ = g.o;
            3'd1: r_ = g.c;
            3'd2: r_ = g.z;
            3'd3: r_ = g.c || g.z;
            3'd4: r_ = g.s;
            3'd5: r_ = g.p;
            3'd6: r_ = g.s != g.o;
            3'd7: r_ = g.z || g.s != g.o;
        endcase
        return r_ != cc[0];
    endfunction

    // ---- Adder ----
    logic        sub, one, cin, cout;
    logic [31:0] p, q, sum;
    logic [32:0] wide;
    always_comb begin
        sub = x.op inside {I_SUB, I_SBB, I_CMP, I_DEC, I_NEG, I_TSTS, I_TRPS};
        one = x.op inside {I_INC, I_DEC};
        p   = x.op == I_NEG ? 32'd0 : a;
        q   = (x.op == I_NEG ? a : one ? 32'd1 : b) & mask;
        cin = x.op inside {I_ADC, I_SBB} && ci;
        wide = sub ? {1'b0, p} - {1'b0, q} - 33'(cin) : {1'b0, p} + {1'b0, q} + 33'(cin);
        sum  = wide[31:0] & mask;
        cout = wide[w];
    end

    // ---- Shifter ----
    logic [4:0]  n, m;
    logic [31:0] rot, fill, sh;
    logic        sc;                            // the last bit that left
    always_comb begin
        logic        left;
        logic [63:0] d;
        n    = b[4:0];
        left = x.op inside {I_ROL, I_SHL};
        m    = x.sz == 2'd0 ? {2'd0, n[2:0]} : x.sz == 2'd1 ? {1'b0, n[3:0]} : n;
        // Rotation to the right of the operand, repeated to 32 bits
        unique case (x.sz)
            2'd0:    d = {8{a[7:0]}};
            2'd1:    d = {4{a[15:0]}};
            default: d = {2{a}};
        endcase
        rot  = 32'(left ? (d << m) >> 32 : d >> m);
        fill = x.op == I_SAR && (a & top) != '0 ? ~(mask >> n) : '0;
        if (x.op == I_SAR || x.op == I_SHR) sh = ((a >> n) | fill) & mask;
        else sh = (a << n) & mask;
        unique case (x.op)
            I_SHL:   sc = n <= 5'(w) || w[5] ? a[5'(w - 6'(n))] : 1'b0;
            I_ROL:   sc = rot[0];
            I_ROR:   sc = (rot & top) != '0;
            I_SAR:   sc = 6'(n) > w ? (a & top) != '0 : a[n - 5'd1];
            default: sc = 6'(n) > w ? 1'b0 : a[n - 5'd1];
        endcase
    end

    // ---- Rotation through carry: one bit of the count per clock ----
    logic [2:0]  step;
    logic [32:0] ring, ring_q, ring_n;          // carry above the operand
    logic        long_, left_c;
    logic [31:0] by1;
    logic        by1_c;
    always_comb begin
        logic [5:0] s;
        long_  = x.op inside {I_RCL, I_RCR} && x.ssz;
        left_c = x.op == I_RCL;
        by1    = left_c ? (a << 1 | 32'(ci)) & mask : a >> 1 | (ci ? top : 32'd0);
        by1_c  = left_c ? (a & top) != '0 : a[0];
        ring   = step == 3'd0 ? (33'(a) | (33'(ci) << w)) : ring_q;
        // 1, 2, 4, 8, 16 places of 9, 17 or 33; to the left as the rest to the right
        s = 6'd1 << step;
        if (x.sz == 2'd0 && step == 3'd4) s = 6'd7;
        if (left_c) s = w + 6'd1 - s;
        ring_n = ring;
        if (n[step]) ring_n = (ring >> s | ring << (w + 6'd1 - s)) & {mask[31] ? 33'h1_ffff_ffff : 33'(mask) << 1 | 33'd1};
    end
    assign more = v && long_ && step != 3'd4;
    always_ff @(posedge clk) begin
        ring_q <= ring_n;
        step   <= more && !cancel ? step + 3'd1 : 3'd0;
        if (!rst_n) step <= '0;
    end

    // ---- Shift over two registers, bits, decimal ----
    logic [31:0] dsh, bits, first1, bcd;
    logic        dsh_c, bcd_c, bcd_a;
    logic [4:0]  dn;
    always_comb begin
        logic [63:0] d;
        logic [8:0]  t;
        logic [7:0]  al;
        dn = x.ssz ? x.imm[4:0] : x.old2[4:0];
        if (x.op == I_SHLD) begin
            d     = x.sz == 2'd2 ? {a, b} : {a[15:0], b[15:0], a[15:0], b[15:0]};
            dsh_c = d[6'd0 - 6'(dn)];
            d     = d << dn;
            dsh   = x.sz == 2'd2 ? d[63:32] : 32'(d[63:48]);
        end else begin
            d     = x.sz == 2'd2 ? {b, a} : {b[15:0], a[15:0], b[15:0], a[15:0]};
            dsh_c = d[6'(dn) - 6'd1];
            d     = d >> dn;
            dsh   = d[31:0] & mask;
        end
        bits = 32'd1 << (x.sz == 2'd2 ? b[4:0] : {1'b0, b[3:0]});
        first1 = '0;
        if (x.op == I_BSF) begin for (int i = 31; i >= 0; i--) if (b[i] && mask[i]) first1 = 32'(i); end
        else for (int i = 0; i < 32; i++) if (b[i] && mask[i]) first1 = 32'(i);
        // The digits
        al    = a[7:0];
        bcd_a = al[3:0] > 4'd9 || x.f.a;
        bcd_c = al > 8'h99 || ci;
        t     = '0;
        unique case (x.op)
            I_DAA:   bcd = 32'(8'(al + (bcd_a ? 8'h06 : 8'h00) + (bcd_c ? 8'h60 : 8'h00)));
            I_DAS:   begin
                t   = {1'b0, al} - (bcd_a ? 9'h006 : 9'h000);
                bcd = 32'(8'(t[7:0] - (bcd_c ? 8'h60 : 8'h00)));
                bcd_c = bcd_c || t[8];
            end
            I_AAA:   begin bcd = 32'(16'(a[15:0] + (bcd_a ? 16'h0106 : 16'h0000)) & 16'hff0f); bcd_c = bcd_a; end
            default: begin bcd = 32'(16'(a[15:0] - (bcd_a ? 16'h0106 : 16'h0000)) & 16'hff0f); bcd_c = bcd_a; end
        endcase
    end

    // ---- Descriptors ----
    exc_t       p_exc;
    logic       p_ok;
    logic [1:0] p_next;
    k7_prot u_prot (.hi(x.a), .rpl(x.b[1:0]), .level(x.old2[1:0]), .cpl, .kind(x.imm[4:0]), .tss(x.imm[5]), .exc(p_exc), .ok(p_ok), .next(p_next));

    // ---- Result ----
    logic cy;
    always_comb begin
        flags_t g;
        logic   keep;                           // a shift by 0
        cy   = cond(x.cc, x.f);
        r    = '0;
        g    = '0;
        keep = 1'b0;
        unique case (x.op) inside
            I_ADD, I_ADC, I_INC, I_SUB, I_SBB, I_CMP, I_DEC, I_NEG, I_TSTS, I_TRPS: begin
                r   = sum;
                g.c = cout;
                g.a = p[4] ^ q[4] ^ sum[4];
                g.o = ((sub ? p ^ q : ~(p ^ q)) & (p ^ sum) & top) != '0;
            end
            I_AND, I_TEST, I_TSTA: r = a & b & mask;    // ASSUMPTION A26: A is 0
            I_OR:    r = (a | b) & mask;
            I_XOR:   r = (a ^ b) & mask;
            I_NOT:   r = ~a & mask;
            I_MOVZX: r = x.ssz ? 32'(b[15:0]) : 32'(b[7:0]);
            I_MOVSX: r = (x.ssz ? 32'(signed'(b[15:0])) : 32'(signed'(b[7:0]))) & mask;
            I_SIGN:  r = (b & top) != '0 ? mask : '0;
            I_BSWAP: r = {b[7:0], b[15:8], b[23:16], b[31:24]} & mask;
            I_BT:    g.c = x.sz == 2'd2 ? a[b[4:0]] : a[{1'b0, b[3:0]}];
            I_CMOV:  r = cy ? b & mask : a;
            I_SET:   r = 32'(cy);
            I_STC:   g.c = 1'b1;
            I_CMC:   g.c = !ci;
            I_ROL, I_ROR: begin r = rot & mask; g.c = sc; keep = n == 5'd0; end
            I_SHL, I_SHR, I_SAR: begin r = sh; g.c = sc; keep = n == 5'd0; end
            I_RCL, I_RCR: begin
                r    = long_ ? ring_n[31:0] & mask : by1;
                g.c  = long_ ? ring_n[w] : by1_c;
                keep = long_ && n == 5'd0;
            end
            I_BTS:   begin r = a | bits & mask; g.c = (a & bits) != '0; end
            I_BTR:   begin r = a & ~bits; g.c = (a & bits) != '0; end
            I_BTC:   begin r = a ^ bits & mask; g.c = (a & bits) != '0; end
            I_BTO:   r = x.sz == 2'd2 ? 32'(signed'(b[31:5])) : 32'(signed'(b[15:4]));
            I_BSF, I_BSR: r = (b & mask) == '0 ? a : first1;
            I_SHLD, I_SHRD: begin r = dsh; g.c = dsh_c; keep = dn == '0; end
            I_DAA, I_DAS, I_AAA, I_AAS: begin r = bcd; g.c = bcd_c; g.a = bcd_a; end
            I_SEL:   r = x.old2 == '0 ? b & mask : a;
            I_STEP:  r = (a + (b << x.imm[1:0])) & mask;
            I_RDF:   r = (b | {20'd0, x.f.o, 3'd0, x.f.s, x.f.z, 1'b0, x.f.a, 1'b0, x.f.p, 1'b0, x.f.c}) & mask;
            I_DFS:   r = b[10] ? 32'hffff_ffff : 32'd1;
            I_RSR:   r = sreg;
            I_CTR:   r = a;
            I_DLIM:  r = desc_limit(b, a);
            I_DBASE: r = desc_base(b, a);
            I_PROT:  r = 32'(p_next);
            default: r = b & mask;
        endcase
        if (x.op inside {I_ROL, I_RCL, I_SHL, I_SHLD}) g.o = ((r & top) != '0) ^ g.c;
        if (x.op inside {I_ROR, I_RCR, I_SHRD}) g.o = ((r ^ r << 1) & top) != '0;
        if (x.op == I_SHR) g.o = (a & top) != '0;
        if (x.op != I_BT) begin
            g.s = (r & top) != '0;
            g.z = r == '0;
            g.p = ~^r[7:0];
        end
        // ASSUMPTION A73: BSF and BSR
        if (x.op inside {I_SETZ, I_BSF, I_BSR}) begin g = x.f; g.z = (b & mask) == '0; end
        if (x.op == I_PROT) begin g = x.f; g.z = p_ok; end
        if (x.op == I_WRF) g = '{o: b[11], s: b[7], z: b[6], a: b[4], p: b[2], c: b[0]};
        yes = cond(x.cc, x.op inside {I_TSTF, I_TRPF} ? x.f : g);
        if (x.op == I_CTR) yes = r == '0;
        f = keep ? x.f : g;
        // The other bits of the register stay
        if (x.st || x.op inside {I_BTO, I_CTR}) data = r;
        else if (x.dh)  data = {x.old[31:16], r[7:0], x.old[7:0]};
        else            data = r | (x.old & ~mask);
    end

    // ---- Branches ----
    always_comb begin
        logic go;
        goal = x.op inside {I_JMPR, I_JCCR, I_JMPF} ? b : pred.next + x.imm;
        go   = x.op inside {I_JMP, I_JMPR, I_JMPF} || (x.op inside {I_JCC, I_JCCR} && cy) ||
               (x.op == I_JCX && ((x.ssz ? x.a : x.a & 32'h0000_ffff) == '0) != x.cc[0] && (!x.cc[1] || x.f.z == x.cc[2]));
        if (!go) goal = pred.next;
        else if (x.sz != 2'd2) goal = goal & 32'h0000_ffff;
        wrong = x.op == I_JMPF || (x.op inside {I_JMP, I_JMPR, I_JCC, I_JCCR, I_JCX} && goal != (pred.taken ? pred.target : pred.next));
        exc   = X_NONE;
        if (go && goal > cs_limit && !(x.op inside {I_JMPF, I_JCCR} && x.ssz)) begin exc = X_GP; wrong = 1'b0; end
        if (x.op inside {I_TRPS, I_TRPF} && yes) exc = exc_t'(x.imm[4:0]);
        if (x.op == I_PROT) exc = p_exc;
    end
endmodule
