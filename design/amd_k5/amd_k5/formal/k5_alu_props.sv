// Combinational proof of the ALU for all operands, sizes and flags. The
// expected values are computed bit by bit: a ripple carry for the adder and
// one step per count for shifts and rotates, as Intel 241430 describes them.
// Flags that the manual leaves undefined are not compared.
module k5_alu_props
    import k5_pkg::*;
#(parameter bit SH = 0) (
    input logic clk,
    input logic [31:0] a, b,
    input logic [5:0] fin,
    input logic [5:0] op,
    input logic [1:0] sz,
    input logic [4:0] n                 // count
    , output logic cov                    // reachable state, so that the proof is not vacuous
);
    iss_t i;
    res_t o;
    logic busy;
    always_comb begin
        i = '0; i.v = 1; i.a = 41'(a); i.f = fin; i.r.op = op; i.r.sz = sz; i.r.bsz = sz;
        i.b = SH && op >= 6'(A_ROL) && op <= 6'(A_SAR) ? 41'(n) : SH && (op == 6'(A_SHLD) || op == 6'(A_SHRD)) ? {4'b0, n, b} : 41'(b);
    end
    k5_alu #(.SH(SH)) dut (.clk, .rst_n(1'b1), .i, .sysfl(32'b0), .flush(1'b0), .busy, .o);

    logic [5:0] w;                      // operand width
    assign w = sz == 2 ? 6'd32 : sz == 1 ? 6'd16 : 6'd8;
    logic [31:0] r, x, y;
    logic [32:0] c;
    logic cf, of, sf, zf, pf, af, chk, chkof, chkaf, chkszp, t, keep;
    logic hi, hi2;
    logic isadd, issub, islog, issh;
    assign issub = op == 6'(A_SBB) || op == 6'(A_SUB) || op == 6'(A_CMP) || op == 6'(A_NEG) || op == 6'(A_DEC);
    assign isadd = op == 6'(A_ADD) || op == 6'(A_ADC) || op == 6'(A_INC);
    assign islog = op == 6'(A_AND) || op == 6'(A_OR) || op == 6'(A_XOR);
    assign issh = SH && ((op >= 6'(A_ROL) && op <= 6'(A_SAR)) || op == 6'(A_SHLD) || op == 6'(A_SHRD));
    logic [31:0] d;                     // second operand of a double shift
    always_comb begin
        r = 0; x = a; y = b; c = 0; cf = fin[0]; of = fin[5]; af = fin[2]; chk = 0; chkof = 0; chkaf = 0; chkszp = 0; t = 0; keep = 0; d = b;
        hi = 0; hi2 = 0;
        if (isadd || issub) begin
            chk = 1; chkof = 1; chkaf = 1; chkszp = 1;
            if (op == 6'(A_NEG)) begin x = 0; y = a; end
            if (op == 6'(A_INC) || op == 6'(A_DEC)) y = 1;
            // a - b = a + ~b + 1; the borrow is the inverted carry
            c[0] = issub ? !(op == 6'(A_SBB) && fin[0]) : op == 6'(A_ADC) && fin[0];
            for (int k = 0; k < 32; k++) begin
                t = y[k] ^ issub;
                r[k] = x[k] ^ t ^ c[k];
                c[k+1] = (x[k] & t) | (x[k] & c[k]) | (t & c[k]);
            end
            cf = c[w] ^ issub; af = c[4] ^ issub; of = c[w] ^ c[w - 6'd1];
        end else if (islog) begin
            chk = 1; chkof = 1; chkszp = 1; cf = 0; of = 0;
            for (int k = 0; k < 32; k++) r[k] = op == 6'(A_AND) ? a[k] && b[k] : op == 6'(A_OR) ? a[k] || b[k] : a[k] != b[k];
        end else if (issh) begin
            r = a; chk = 1; chkszp = op >= 6'(A_SHL); keep = n == 0;
            hi = r[5'(w - 6'd1)];
            for (int k = 0; k < 31; k++) if (5'(k) < n) begin
                t = cf;
                case (op)
                    6'(A_ROL): begin cf = r[5'(w - 6'd1)]; r = {r[30:0], cf}; end
                    6'(A_RCL): begin cf = r[5'(w - 6'd1)]; r = {r[30:0], t}; end
                    6'(A_SHL), 6'(A_SAL): begin cf = r[5'(w - 6'd1)]; r = {r[30:0], 1'b0}; end
                    6'(A_SHLD): begin cf = r[5'(w - 6'd1)]; r = {r[30:0], d[5'(w - 6'd1)]}; d = {d[30:0], 1'b0}; end
                    default: begin
                        cf = r[0]; t = op == 6'(A_ROR) ? r[0] : op == 6'(A_RCR) ? t : op == 6'(A_SAR) ? r[5'(w - 6'd1)] : op == 6'(A_SHRD) ? d[0] : 1'b0;
                        r = {1'b0, r[31:1]}; r[5'(w - 6'd1)] = t; d = {1'b0, d[31:1]};
                    end
                endcase
            end
            // OF is defined for one-bit shifts only.
            chkof = n == 1; hi2 = r[5'(w - 6'd1)];
            if (op == 6'(A_ROL) || op == 6'(A_RCL) || op == 6'(A_SHL) || op == 6'(A_SAL)) of = hi2 ^ cf;
            else of = hi2 ^ hi;
            if (op == 6'(A_SAR)) of = 0;
            // The carry is undefined when the count exceeds the width.
            if (op >= 6'(A_SHL) && 6'(n) > w) chk = 0;
            if ((op == 6'(A_SHLD) || op == 6'(A_SHRD)) && 6'(n) > w) chkszp = 0;
        end
        sf = r[5'(w - 6'd1)]; pf = 1; zf = 1;
        for (int k = 0; k < 8; k++) pf = pf ^ r[k];
        for (int k = 0; k < 32; k++) if (6'(k) < w && r[k]) zf = 0;
        if (keep) begin chkof = 1; chkszp = 1; of = fin[5]; cf = fin[0]; sf = fin[4]; zf = fin[3]; pf = fin[1]; end
    end
    logic same;                         // result lanes of the operand size
    always_comb begin
        same = 1;
        for (int k = 0; k < 32; k++) if (6'(k) < w && r[k] != o.d[k]) same = 0;
        if (issh && !(chk || chkszp)) same = 1;     // double shift by more than its width: undefined
    end
    always_ff @(posedge clk) if (sz != 3 && (isadd || issub || islog || issh) && !(op == 6'(A_SHLD) || op == 6'(A_SHRD)) || (sz != 3 && sz != 0 && issh)) begin
        assert (same);
        if (chk) assert (o.f[F_CF] == cf);
        if (chkof) assert (o.f[F_OF] == of);
        if (chkaf) assert (o.f[F_AF] == af);
        if (chkszp) assert (o.f[F_SF] == sf && o.f[F_ZF] == zf && o.f[F_PF] == pf);
    end
    always_comb cov = issh && op == 6'(A_SHRD) && n == 5 && o.f[F_CF] || !SH && issub && o.f[F_OF];
endmodule
