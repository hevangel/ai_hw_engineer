// Operations that finish in one clock. FULL = 0 leaves out what only port 0
// has: shifts, LEA, bit scans and decimal adjustment (OPT table 2-1).
module p6_alu
    import p6_pkg::*;
#(parameter bit FULL = 1) (
    input  logic [6:0]    op,
    input  logic [1:0]    sz,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [DW-1:0] a, b,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [5:0]    f,
    input  logic [31:0]   imm,
    output logic [DW-1:0] d,
    output logic [5:0]    fo
);
`ifdef PENTIUM_II
    logic [63:0] mm_result;
    logic mm_valid;
    p2_mmx_alu mmx (.opcode(imm[7:0]), .a(a[63:0]),
        .b(imm[16] ? {56'b0, imm[15:8]} : b[63:0]), .valid(mm_valid), .result(mm_result));
`endif
    logic [31:0] x, y, m, r;                     // operands, size mask, result
    logic [4:0]  top;                            // sign bit
    logic [5:0]  n;                              // bits
    logic [5:0]  fa;                             // flags inside operand a
    assign m = sz == 0 ? 32'hff : sz == 1 ? 32'hffff : 32'hffffffff;
    assign n = sz == 0 ? 6'd8 : sz == 1 ? 6'd16 : 6'd32;
    assign top = 5'(n - 6'd1);
    assign x = a[31:0] & m;
    assign y = b[31:0] & m;
    assign fa = a[69:64];

    // One adder for all sums
    logic sub, ci;
    logic [31:0] yy;
    logic [32:0] sum;
    logic co, oo;
    always_comb begin
        sub = op == X_SUB || op == X_CMP || op == X_SBB;
        yy = (sub ? ~y : y) & m;
        ci = op == X_ADC ? fa[F_CF] : op == X_SBB ? !fa[F_CF] : sub;
        sum = {1'b0, x} + {1'b0, yy} + {32'b0, ci};
        co = sum[n];
        oo = x[top] == yy[top] && sum[6'(top)] != x[top];
    end

    // Shifter. The count is taken modulo 32 and, for rotations through the
    // carry of 8 and 16 bits, modulo 9 and 17.
    logic [31:0] sr; logic [5:0] sf;
    generate if (FULL) begin : g_shift
        logic [4:0]  c, k;
        logic [5:0]  kk;
        logic [32:0] rc;
        logic [63:0] w;
        always_comb begin
            c = b[4:0];
            sr = x; sf = f; w = 0; k = 0; rc = 0; kk = 0;
            case (op)
                X_SHL: begin
                    w = {32'b0, x} << c; sr = w[31:0]; sf[F_CF] = w[n]; sf[F_OF] = w[6'(top)] ^ w[n];
                end
                X_SHR, X_SAR: begin
                    w = {{32{op == X_SAR && x[top]}}, x | (op == X_SAR && x[top] ? ~m : 32'b0)};
                    sf[F_CF] = c != 0 && w[6'(c) - 6'd1];
                    sf[F_OF] = op == X_SHR && x[top];
                    w = w >> c; sr = w[31:0];
                end
                X_ROL, X_ROR: begin
                    k = c & top;
                    sr = op == X_ROL ? (x << k) | (x >> (n - 6'(k))) : (x >> k) | (x << (n - 6'(k)));
                    sf[F_CF] = op == X_ROL ? sr[0] : sr[top];
                    sf[F_OF] = op == X_ROL ? sr[top] ^ sr[0] : sr[top] ^ sr[top - 5'd1];
                end
                X_RCL, X_RCR: begin
                    kk = sz == 0 ? 6'(c % 5'd9) : sz == 1 ? 6'(c % 5'd17) : 6'(c);
                    sf = fa;
                    // {carry, operand} turns in n+1 bits
                    rc = {1'b0, x} | (33'(fa[F_CF]) << n);
                    if (kk != 0) begin
                        if (op == X_RCL) rc = (rc << kk) | (rc >> (n + 6'd1 - kk));
                        else rc = (rc >> kk) | (rc << (n + 6'd1 - kk));
                    end
                    sr = rc[31:0]; sf[F_CF] = rc[n];
                    sf[F_OF] = op == X_RCL ? sr[top] ^ rc[n] : sr[top] ^ sr[top - 5'd1];
                end
                X_SHLD: begin                    // a = {destination, source} of 2n bits
                    // ASSUMPTION P10: 16-bit counts above 16 continue with the destination
                    w = sz == 1 ? {a[31:0], a[31:16], 16'b0} : a[63:0];
                    sf[F_CF] = c != 0 && w[6'd0 - 6'(c)];
                    w = w << c; sr = sz == 1 ? {16'b0, w[63:48]} : w[63:32];
                    sf[F_OF] = sr[top] ^ (sz == 1 ? a[31] : a[63]);
                end
                default: begin                   // X_SHRD, a = {source, destination}
                    w = sz == 1 ? {16'b0, a[15:0], a[31:0]} : a[63:0];
                    sf[F_CF] = c != 0 && w[6'(c) - 6'd1];
                    w = w >> c; sr = w[31:0];
                    sf[F_OF] = sr[top] ^ (sz == 1 ? a[15] : a[31]);
                end
            endcase
            if (op != X_ROL && op != X_ROR && op != X_RCL && op != X_RCR) begin
                sf[F_SF] = sr[top]; sf[F_ZF] = (sr & m) == 0; sf[F_PF] = ~^sr[7:0]; sf[F_AF] = 0;
            end
            if (c == 0) sf = op == X_RCL || op == X_RCR ? fa : f;
        end
    end else begin : g_noshift
        assign sr = 0;
        assign sf = 0;
    end endgenerate

    // Decimal adjustment: a is AX, the result AL or AX
    logic [15:0] ar; logic [5:0] af;
    generate if (FULL) begin : g_dec
        logic lo, hi;
        always_comb begin
            lo = a[3:0] > 9 || f[F_AF];
            hi = a[7:0] > 8'h99 || f[F_CF];
            af = 0; ar = a[15:0];
            if (op == X_DAA || op == X_DAS) begin
                ar[7:0] = op == X_DAA ? a[7:0] + (lo ? 8'h06 : 8'h00) + (hi ? 8'h60 : 8'h00)
                                      : a[7:0] - (lo ? 8'h06 : 8'h00) - (hi ? 8'h60 : 8'h00);
                af[F_CF] = hi || (op == X_DAS && lo && a[7:0] < 8'h06);
                af[F_AF] = lo; af[F_SF] = ar[7]; af[F_ZF] = ar[7:0] == 0; af[F_PF] = ~^ar[7:0];
            end else begin
                if (lo) ar = op == X_AAA ? a[15:0] + 16'h0106 : a[15:0] - 16'h0106;
                ar[7:4] = 0;
                af[F_CF] = lo; af[F_AF] = lo; af[F_ZF] = ar[7:0] == 0; af[F_PF] = ~^ar[7:0];
            end
        end
    end else begin : g_nodec
        assign ar = 0;
        assign af = 0;
    end endgenerate

    logic [31:0] scan;                           // operand of the bit scans, lowest bit wins
    logic [4:0]  at;
    generate if (FULL) begin : g_scan
        always_comb begin
            for (int i = 0; i < 32; i++) scan[i] = op == X_BSF ? y[i] : y[31-i];
            at = 0;
            for (int i = 31; i >= 0; i--) if (scan[i]) at = 5'(i);
            if (op != X_BSF) at = ~at;
        end
    end else begin : g_noscan
        assign scan = 0;
        assign at = 0;
    end endgenerate

    logic logicop;
    logic [4:0] bi;                              // bit number
    assign bi = b[4:0] & top;
    always_comb begin
        d = 0; fo = f; r = 0; logicop = 0;
        case (op)
            X_ADD, X_ADC, X_SUB, X_SBB, X_CMP: begin
                r = sum[31:0];
                fo[F_CF] = co ^ sub; fo[F_OF] = oo; fo[F_AF] = x[4] ^ y[4] ^ sum[4];
                fo[F_SF] = r[top]; fo[F_ZF] = (r & m) == 0; fo[F_PF] = ~^r[7:0];
            end
            X_OR: begin r = x | y; logicop = 1; end
            X_AND: begin r = x & y; logicop = 1; end
            X_XOR: begin r = x ^ y; logicop = 1; end
            X_NOT: r = ~x;
            X_MOV: r = y;
            X_SX8: r = {{24{b[7]}}, b[7:0]};
            X_SX16: r = {{16{b[15]}}, b[15:0]};
            X_BT, X_BTS, X_BTR, X_BTC: begin
                fo[F_CF] = x[bi]; r = x;
                if (op == X_BTS) r[bi] = 1;
                if (op == X_BTR) r[bi] = 0;
                if (op == X_BTC) r[bi] = !x[bi];
            end
            X_CMOV: r = cond(imm[3:0], fa) ? y : x;
            X_SAHF: fo = {f[F_OF], a[7], a[6], a[4], a[2], a[0]};
            X_ARPL: begin
                fo[F_ZF] = x[1:0] < y[1:0];
                r = {x[31:2], fo[F_ZF] ? y[1:0] : x[1:0]};
            end
            X_ZF: fo[F_ZF] = (x | y) == 0;
            X_SET: r = {31'b0, cond(imm[3:0], f)};
            X_RDF: r = {20'b0, f[F_OF], 3'b0, f[F_SF], f[F_ZF], 1'b0, f[F_AF], 1'b0, f[F_PF], 1'b1, f[F_CF]} | imm;
            X_WRF: begin r = a[31:0]; fo = {a[11], a[7], a[6], a[4], a[2], a[0]}; end
            X_CMC: begin fo[F_CF] = !f[F_CF]; r = x; end
            X_LEA, 7'd25, 7'd26, 7'd27: if (FULL) r = a[31:0] + (b[31:0] << op[1:0]) + imm;
            X_BSWAP: r = {x[7:0], x[15:8], x[23:16], x[31:24]};
            X_BSF, X_BSR: if (FULL) begin
                // ASSUMPTION P11: a source of zero leaves the destination as it was
                fo[F_ZF] = scan == 0; r = scan == 0 ? x : {27'b0, at};
            end
            X_ROL, X_ROR, X_RCL, X_RCR, X_SHL, X_SHR, X_SAR, X_SHLD, X_SHRD: begin r = sr; fo = sf; end
            X_DAA, X_DAS, X_AAA, X_AAS: begin r = {16'b0, ar}; fo = af; end
            default: ;
        endcase
        if (logicop) fo = {1'b0, r[top], (r & m) == 0, 1'b0, ~^r[7:0], 1'b0};
        d[31:0] = r & m;
        case (op)
`ifdef PENTIUM_II
            X_MMX: begin
                d = {16'hffff, mm_valid ? mm_result : b[63:0]};
                if (imm[7:0] == 8'h6e) d[63:32] = 0;
            end
`endif
            X_CMOV: if (sz == 3) d[63:0] = cond(imm[3:0], fa) ? b[63:0] : a[63:0];
            X_CC: begin d[63:0] = a[63:0]; d[69:64] = f; end
            X_CAT: d[63:0] = sz == 0 ? {48'b0, a[7:0], b[7:0]} : sz == 1 ? {32'b0, a[15:0], b[15:0]} : {a[31:0], b[31:0]};
            X_HIGH: d[31:0] = sz == 0 ? {24'b0, a[15:8]} : sz == 1 ? {16'b0, a[31:16]} : a[63:32];
            default: ;
        endcase
    end
endmodule
