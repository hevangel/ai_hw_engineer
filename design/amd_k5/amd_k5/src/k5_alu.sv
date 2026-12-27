// Integer execution unit (TRM 18524C table 2-1). Both ALUs add, subtract,
// compare and do logic operations in one clock. ALU 0 (SH = 0) adds the
// carry forms, decimal adjust and divide; ALU 1 (SH = 1) the shifter, bit
// operations and sign extension.
module k5_alu
    import k5_pkg::*;
#(parameter bit SH = 0) (
    input  logic        clk, rst_n,
    input  iss_t        i,
    input  logic [31:0] sysfl,       // EFLAGS system bits for A_RDFL
    input  logic        flush,
    output logic        busy,        // divide in progress: hold the station
    output res_t        o
);
    logic [31:0] a, b, r, mask;
    logic [5:0] f;
    logic [32:0] s;
    logic [31:0] y;
    logic cin, sub, msb, fault;
    logic [1:0] sz;
    logic [5:0] nb;
    alu_op_t op;
    // Shifter
    logic [4:0] c;
    logic [5:0] cm;
    logic [64:0] w;
    logic [32:0] rc;
    // Divider
    logic [31:0] dh, dv, rem;
    logic dsgn, dbusy, dneg, rneg;
    logic [5:0] dcnt;
    logic [63:0] dq;
    logic [31:0] quo;
    logic ddone, dovf;
    logic [63:0] num, anum;
    logic [31:0] adv;

    function automatic logic msbf(input logic [31:0] v, input logic [1:0] z);
        return z == 2 ? v[31] : z == 1 ? v[15] : v[7];
    endfunction
    function automatic logic [5:0] szp(input logic [31:0] v, input logic [1:0] z, input logic of, input logic af, input logic cf);
        logic [31:0] m;
        m = z == 2 ? 32'hffffffff : z == 1 ? 32'hffff : 32'hff;
        return {of, msbf(v, z), (v & m) == 0, af, ~^v[7:0], cf};
    endfunction
    function automatic logic [31:0] ext(input logic [31:0] v, input logic [1:0] z, input logic sg);
        case (z)
            0: return {{24{sg & v[7]}}, v[7:0]};
            1: return {{16{sg & v[15]}}, v[15:0]};
            default: return v;
        endcase
    endfunction

    assign op = alu_op_t'(i.r.op);
    assign sz = i.r.sz;
    assign a = i.a[31:0];
    assign b = i.b[31:0];
    logic [31:0] p, q;
    logic ovf, af, cf, t;
    logic [15:0] v;
    logic [63:0] v64;
    logic [31:0] b_src;
    always_comb begin
        o = '0; p = 0; q = 0; ovf = 0; af = 0; cf = 0; t = 0; v = 0; v64 = 0;
        mask = sz == 2 ? 32'hffffffff : sz == 1 ? 32'hffff : 32'hff;
        nb = sz == 2 ? 6'd32 : sz == 1 ? 6'd16 : 6'd8;
        f = i.f; r = b; fault = 0; w = 0; rc = 0; c = b[4:0]; cm = 0;
        // Adder
        sub = op == A_SBB || op == A_SUB || op == A_CMP || op == A_NEG || op == A_DEC;
        cin = op == A_ADC || op == A_SBB ? i.f[F_CF] : 1'b0;
        y = op == A_INC || op == A_DEC ? 32'd1 : b & mask;
        s = sub ? {1'b0, (op == A_NEG ? 32'd0 : a & mask)} - {1'b0, (op == A_NEG ? a & mask : y)} - 33'(cin)
                : {1'b0, a & mask} + {1'b0, y} + 33'(cin);
        msb = 0;
        case (op)
            A_ADD, A_ADC, A_SBB, A_SUB, A_CMP, A_NEG, A_INC, A_DEC: begin
                r = s[31:0];
                p = op == A_NEG ? 32'd0 : a;
                q = op == A_NEG ? a : y;
                ovf = sub ? (msbf(p, sz) != msbf(q, sz)) && (msbf(r, sz) != msbf(p, sz))
                          : (msbf(p, sz) == msbf(q, sz)) && (msbf(r, sz) != msbf(p, sz));
                f = szp(r, sz, ovf, p[4] ^ q[4] ^ r[4], sz == 2 ? s[32] : sz == 1 ? s[16] : s[8]);
            end
            A_AND: begin r = a & b; f = szp(r, sz, 0, 0, 0); end
            A_OR: begin r = a | b; f = szp(r, sz, 0, 0, 0); end
            A_XOR: begin r = a ^ b; f = szp(r, sz, 0, 0, 0); end
            A_MOV: r = b;
            A_NOT: r = ~a;
            A_MOVZX: r = ext(b, i.r.bsz, 0);
            default: if (!SH) case (op)
                A_CMC: f[F_CF] = !i.f[F_CF];
                A_CLC: f[F_CF] = 0;
                A_STC: f[F_CF] = 1;
                A_LAHF: r = {24'b0, i.f[F_SF], i.f[F_ZF], 1'b0, i.f[F_AF], 1'b0, i.f[F_PF], 1'b1, i.f[F_CF]};
                A_SAHF: f = {i.f[F_OF], a[7], a[6], a[4], a[2], a[0]};
                A_RDFL: r = {a[31:12], i.f[F_OF], a[10:8], i.f[F_SF], i.f[F_ZF], 1'b0, i.f[F_AF], 1'b0, i.f[F_PF], 1'b1, i.f[F_CF]};
                A_WRFL: begin r = a; f = {a[11], a[7], a[6], a[4], a[2], a[0]}; end
                A_SZP: begin r = a; f = szp(a, sz, 0, 0, 0); end
                A_CARRY: r = {32{i.f[F_CF]}};
                A_BITOFF: r = i.r.bsz == 2 ? {{3{b_src[31]}}, b_src[31:5], 2'b0} : {{19{b_src[15]}}, b_src[15:4], 1'b0};
                A_ARPL: begin
                    r = a; f = i.f; f[F_ZF] = 0;
                    if (a[1:0] < b[1:0]) begin r = {a[31:2], b[1:0]}; f[F_ZF] = 1; end
                end
                A_DAA: begin
                    v = {8'b0, a[7:0]}; cf = i.f[F_CF]; af = i.f[F_AF];
                    if (a[3:0] > 9 || af) begin v = {8'b0, a[7:0]} + 16'd6; af = 1; end
                    if (a[7:0] > 8'h99 || i.f[F_CF]) begin v = {8'b0, v[7:0]} + 16'h60; cf = 1; end else cf = 0;
                    r = {24'b0, v[7:0]};
                    f = szp(r, 0, 0, af, cf);
                end
                A_DAS: begin
                    v = {8'b0, a[7:0]}; af = i.f[F_AF]; cf = 0;
                    if (a[3:0] > 9 || af) begin v = {8'b0, a[7:0]} - 16'd6; af = 1; cf = i.f[F_CF] | v[8]; end
                    if (a[7:0] > 8'h99 || i.f[F_CF]) begin v = {8'b0, v[7:0]} - 16'h60; cf = 1; end
                    r = {24'b0, v[7:0]};
                    f = szp(r, 0, 0, af, cf);
                end
                A_AAA, A_AAS: begin
                    t = a[3:0] > 9 || i.f[F_AF];
                    v = op == A_AAA ? a[15:0] + 16'h0106 : a[15:0] - 16'h0106;
                    r = {16'b0, t ? {v[15:8], 4'b0, v[3:0]} : {a[15:8], 4'b0, a[3:0]}};
                    f = szp({24'b0, r[7:0]}, 0, 0, t, t);
                end
                A_DIVH: r = 0;
                A_DIVU, A_DIVS: begin r = quo; fault = dovf; end
                A_DIVR: r = rem;
                default: r = 0;
            endcase else begin
                case (op)
                    A_MOVSX: r = ext(b, i.r.bsz, 1);
                    A_SIGN: r = {32{msbf(b, i.r.bsz)}};
                    A_BSWAP: r = {b[7:0], b[15:8], b[23:16], b[31:24]};
                    A_SHXC: r = a;
                    A_BT, A_BTS, A_BTR, A_BTC: begin
                        q = 32'd1 << (sz == 2 ? b[4:0] : {1'b0, b[3:0]});
                        f[F_CF] = (a & q) != 0;
                        r = op == A_BTS ? a | q : op == A_BTR ? a & ~q : op == A_BTC ? a ^ q : a;
                    end
                    A_BSF, A_BSR: begin
                        r = a;
                        f = i.f; f[F_ZF] = (b & mask) == 0;
                        if (op == A_BSF) begin for (int k = 31; k >= 0; k--) if (b[k] && mask[k]) r = 32'(k); end
                        else for (int k = 0; k < 32; k++) if (b[k] && mask[k]) r = 32'(k);
                    end
                    A_ROL, A_ROR: begin
                        cm = {1'b0, c} & (nb - 6'd1);
                        w = {33'b0, a & mask};
                        if (op == A_ROL) r = (32'(w[31:0]) << cm) | (32'(w[31:0]) >> (nb - cm));
                        else r = (32'(w[31:0]) >> cm) | (32'(w[31:0]) << (nb - cm));
                        if (c != 0) begin
                            f[F_CF] = op == A_ROL ? r[0] : msbf(r, sz);
                            f[F_OF] = op == A_ROL ? msbf(r, sz) ^ r[0] : msbf(r, sz) ^ (sz == 2 ? r[30] : sz == 1 ? r[14] : r[6]);
                        end
                    end
                    A_RCL, A_RCR: begin
                        cm = 6'(c) % (nb + 6'd1);
                        rc = sz == 2 ? {i.f[F_CF], a} : sz == 1 ? {16'b0, i.f[F_CF], a[15:0]} : {24'b0, i.f[F_CF], a[7:0]};
                        if (op == A_RCL) rc = (rc << cm) | (rc >> (nb + 6'd1 - cm));
                        else rc = (rc >> cm) | (rc << (nb + 6'd1 - cm));
                        r = rc[31:0];
                        if (c != 0) begin
                            f[F_CF] = sz == 2 ? rc[32] : sz == 1 ? rc[16] : rc[8];
                            f[F_OF] = op == A_RCL ? msbf(r, sz) ^ f[F_CF] : msbf(r, sz) ^ (sz == 2 ? r[30] : sz == 1 ? r[14] : r[6]);
                        end
                    end
                    A_SHL, A_SAL: begin
                        w = {33'b0, a & mask} << c;
                        r = w[31:0];
                        if (c != 0) begin
                            f = szp(r, sz, 0, 0, sz == 2 ? w[32] : sz == 1 ? w[16] : w[8]);
                            f[F_OF] = msbf(r, sz) ^ f[F_CF];
                        end
                    end
                    A_SHR, A_SAR: begin
                        w = {op == A_SAR ? {32{msbf(a, sz)}} : 32'b0, ext(a, sz, op == A_SAR), 1'b0} >> c;
                        r = w[32:1];
                        if (c != 0) f = szp(r, sz, op == A_SHR && msbf(a, sz), 0, w[0]);
                    end
                    A_SHLD, A_SHRD: begin
                        // B is the count and the second operand from A_SHXC
                        c = i.b[36:32];
                        if (sz == 1) v64 = op == A_SHLD ? {a[15:0], b[15:0], a[15:0], 16'b0} : {16'b0, a[15:0], b[15:0], a[15:0]};
                        else v64 = op == A_SHLD ? {a, b} : {b, a};
                        w = op == A_SHLD ? {1'b0, v64} << c : {v64, 1'b0} >> c;
                        if (op == A_SHLD) r = sz == 1 ? {16'b0, w[63:48]} : w[63:32];
                        else r = sz == 1 ? {16'b0, w[16:1]} : w[32:1];
                        if (c != 0) f = szp(r, sz, msbf(r, sz) ^ msbf(a, sz), 0, op == A_SHLD ? w[64] : w[0]);
                        else r = a;
                    end
                    default: r = 0;
                endcase
            end
        endcase
        // Result placement: 32 bits into temporaries, byte lanes otherwise
        if (sz != 2) r = r & mask;
        o.v = i.v && !busy;
        o.tag = i.tag;
        o.d = {9'b0, i.r.dhi ? {16'b0, r[7:0], 8'b0} : r};
        if (SH && op == A_SHXC) o.d = {4'b0, b[4:0], r};
        o.f = f;
        o.fault = fault;
        o.vec = 0;
    end
    assign b_src = a;

    // ------------------------------------------------------------------
    // Divide: A_DIVH latches the high dividend half and the divisor, A_DIVU
    // and A_DIVS run one quotient bit per clock, A_DIVR returns the remainder.
    if (!SH) begin : div
        logic start;
        always_comb begin
            case (sz)
                0: num = {48'b0, dh[7:0], a[7:0]};
                1: num = {32'b0, dh[15:0], a[15:0]};
                default: num = {dh, a};
            endcase
            dsgn = op == A_DIVS;
            dneg = dsgn && msbf(dh, sz);
            anum = dneg ? (-num & (sz == 0 ? 64'hffff : sz == 1 ? 64'hffffffff : ~64'd0)) : num;
            rneg = dsgn && msbf(dv, sz);
            adv = rneg ? -ext(dv, sz, 1) : ext(dv, sz, 0);
            start = i.v && (op == A_DIVU || op == A_DIVS) && !dbusy && !ddone;
            busy = i.v && (op == A_DIVU || op == A_DIVS) && !ddone;
        end
        logic [32:0] ph;
        logic [31:0] pl;
        logic povf;
        logic [33:0] trial;
        assign trial = {ph, pl[31]} - {2'b0, adv};
        always_comb begin
            // Signed overflow: the magnitude does not fit the sign
            logic [31:0] half;
            half = sz == 0 ? 32'h80 : sz == 1 ? 32'h8000 : 32'h80000000;
            quo = dneg ^ rneg ? -pl : pl;
            dovf = povf || (dsgn && (dneg ^ rneg ? pl > half : pl >= half));
        end
        logic [31:0] remr;
        always_ff @(posedge clk) begin
            if (i.v && op == A_DIVH) begin dh <= a; dv <= b; end
            if (start) begin
                dbusy <= 1; dcnt <= nb;
                // Left-align the dividend: high half first, low half shifted in
                ph <= {1'b0, sz == 0 ? {24'b0, anum[15:8]} : sz == 1 ? {16'b0, anum[31:16]} : anum[63:32]};
                pl <= sz == 0 ? {anum[7:0], 24'b0} : sz == 1 ? {anum[15:0], 16'b0} : anum[31:0];
                povf <= (sz == 0 ? {24'b0, anum[15:8]} : sz == 1 ? {16'b0, anum[31:16]} : anum[63:32]) >= adv;
            end else if (dbusy) begin
                if (dcnt == 0 || povf) begin
                    dbusy <= 0; ddone <= 1;
                    remr <= dneg ? -ph[31:0] : ph[31:0];
                end else begin
                    dcnt <= dcnt - 6'd1;
                    ph <= trial[33] ? {ph[31:0], pl[31]} : trial[32:0];
                    pl <= {pl[30:0], !trial[33]};
                end
            end else ddone <= 0;
            if (!rst_n || flush) begin dbusy <= 0; ddone <= 0; end
        end
        assign rem = remr;
        assign dq = 0;
    end else begin : nodiv
        assign busy = 0; assign {dh, dv, rem, quo, num, anum, adv, dq} = '0;
        assign {dsgn, dneg, rneg, dbusy, ddone, dovf} = '0; assign dcnt = 0;
    end
endmodule
