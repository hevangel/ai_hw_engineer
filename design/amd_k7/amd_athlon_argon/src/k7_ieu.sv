// Integer execution unit: everything that takes one clock, and branches. RCL and RCR by more than 1 take five.
module k7_ieu
    import k7_pkg::*;
(
    input  logic        clk, rst_n,
    input  logic        v,                      // `x` is new
    input  logic        cancel,                 // it has to stop: void, or removed
    input  xop_t        x,                      // stays while `more`
    input  pred_t       pred,
    output logic        more,                   // not the last clock
    output logic [31:0] data,                   // the whole register, or the bytes to store
    output flags_t      f,
    output logic        wrong,
    output logic [31:0] goal                    // where a branch goes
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
        sub = x.op inside {I_SUB, I_SBB, I_CMP, I_DEC, I_NEG};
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

    // ---- Result ----
    logic yes;
    always_comb begin
        flags_t g;
        logic   keep;                           // a shift by 0
        yes  = cond(x.cc, x.f);
        r    = '0;
        g    = '0;
        keep = 1'b0;
        unique case (x.op) inside
            I_ADD, I_ADC, I_INC, I_SUB, I_SBB, I_CMP, I_DEC, I_NEG: begin
                r   = sum;
                g.c = cout;
                g.a = p[4] ^ q[4] ^ sum[4];
                g.o = ((sub ? p ^ q : ~(p ^ q)) & (p ^ sum) & top) != '0;
            end
            I_AND, I_TEST: r = a & b & mask;    // ASSUMPTION A26: A is 0
            I_OR:    r = (a | b) & mask;
            I_XOR:   r = (a ^ b) & mask;
            I_NOT:   r = ~a & mask;
            I_MOVZX: r = x.ssz ? 32'(b[15:0]) : 32'(b[7:0]);
            I_MOVSX: r = (x.ssz ? 32'(signed'(b[15:0])) : 32'(signed'(b[7:0]))) & mask;
            I_SIGN:  r = (b & top) != '0 ? mask : '0;
            I_BSWAP: r = {b[7:0], b[15:8], b[23:16], b[31:24]} & mask;
            I_BT:    g.c = x.sz == 2'd2 ? a[b[4:0]] : a[{1'b0, b[3:0]}];
            I_CMOV:  r = yes ? b & mask : a;
            I_SET:   r = 32'(yes);
            I_STC:   g.c = 1'b1;
            I_CMC:   g.c = !ci;
            I_ROL, I_ROR: begin r = rot & mask; g.c = sc; keep = n == 5'd0; end
            I_SHL, I_SHR, I_SAR: begin r = sh; g.c = sc; keep = n == 5'd0; end
            I_RCL, I_RCR: begin
                r    = long_ ? ring_n[31:0] & mask : by1;
                g.c  = long_ ? ring_n[w] : by1_c;
                keep = long_ && n == 5'd0;
            end
            default: r = b & mask;
        endcase
        if (x.op inside {I_ROL, I_RCL, I_SHL}) g.o = ((r & top) != '0) ^ g.c;
        if (x.op inside {I_ROR, I_RCR}) g.o = ((r ^ r << 1) & top) != '0;
        if (x.op == I_SHR) g.o = (a & top) != '0;
        if (x.op != I_BT) begin
            g.s = (r & top) != '0;
            g.z = r == '0;
            g.p = ~^r[7:0];
        end
        f = keep ? x.f : g;
        // The other bits of the register stay
        if (x.st)       data = r;
        else if (x.dh)  data = {x.old[31:16], r[7:0], x.old[7:0]};
        else            data = r | (x.old & ~mask);
    end

    // ---- Branches ----
    always_comb begin
        logic go;
        goal = x.op == I_JMPR ? b : pred.next + x.imm;
        go   = x.op inside {I_JMP, I_JMPR} || (x.op == I_JCC && yes);
        if (!go) goal = pred.next;
        else if (x.sz != 2'd2) goal = goal & 32'h0000_ffff;
        wrong = x.op inside {I_JMP, I_JMPR, I_JCC} && goal != (pred.taken ? pred.target : pred.next);
    end
endmodule
