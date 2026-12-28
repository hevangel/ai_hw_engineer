// Execution stage 1 of register unit X. Beyond the ALU it has the shifter,
// multiplier, divider, flag moves, decimal adjustments and the special
// registers. All take one clock; a multiplication or division is a sequence of
// operations that share the registers of this unit. That is safe because
// operations that only unit X can run are issued in order.
module k6_rux
    import k6_pkg::*;
(
    input  logic        clk,
    input  logic        v,
    input  logic [37:0] op,
    input  logic [31:0] src1, src2,
    input  stat_t       flags,          // for operations that read them
    input  logic        stop,           // for conditions, see cc_true
    output logic [31:0] res,            // aligned to bit 0
    output stat_t       st,
    output logic        no_stat,        // the operation leaves the flags alone
    // Special registers, by the EXT field
    output logic [4:0]  sr_num,
    input  logic [31:0] sr_rdata,
    output logic        sr_we,
    output logic [5:0]  sr_typ,         // how it is written
    output logic [31:0] sr_wdata
);
    logic [31:0] a, b, ares;
    stat_t       ast;
    logic [5:0]  typ;
    logic [1:0]  dsz;
    logic [5:0]  bits;
    logic [4:0]  top;                   // sign bit
    logic [31:0] ones;
    k6_ruy alu (.op, .src1, .src2, .cf(flags.cf), .a, .b, .res(ares), .st(ast));
    assign typ  = op[35:30];
    assign dsz  = op[23:22];
    assign bits = dsz == B1 ? 6'd8 : dsz == B2 ? 6'd16 : 6'd32;
    assign top  = 5'(bits - 6'd1);
    assign ones = dsz == B1 ? 32'h000000ff : dsz == B2 ? 32'h0000ffff : 32'hffffffff;

    assign sr_num   = {typ[0] && typ[5:1] inside {R_RDSEG[5:1], R_WRSR[5:1]}, op[29:26]};
    assign sr_we    = v && ((typ[5:1] == R_WRSR[5:1] && !op[9]) || typ inside {R_WRDR, R_WRDL, R_WRDH});
    assign sr_typ   = typ;
    assign sr_wdata = b;

    // Extension register: the bits that SHLD and SHRD shift in, or the low
    // half of a dividend
    logic [31:0] xreg;
    // Product, and whether it needs more than the low half
    logic [63:0] prod;
    logic        wide;
    // Partial remainder, dividend and quotient bits, divisor
    logic [32:0] rem;
    logic [31:0] quo, dvs;

    function automatic logic [31:0] sext(logic [31:0] x, logic [1:0] size);
        return size == B1 ? {{24{x[7]}}, x[7:0]} : size == B2 ? {{16{x[15]}}, x[15:0]} : x;
    endfunction

    // ---- Shifter ----
    logic [4:0]  n;
    logic [5:0]  rot;                   // distance of a rotation
    logic [31:0] sres;
    logic        scf, sof;
    logic [31:0] other;                 // the half that comes in
    assign n = b[4:0];
    assign other = typ[0] ? a : xreg & ones;
    always_comb begin
        logic [63:0] d;
        logic [32:0] c;                 // through carry
        logic [31:0] y;
        d    = '0;
        c    = '0;
        y    = '0;
        rot  = 6'd0;
        sres = a;
        scf  = flags.cf;
        case (typ[3:1])
            3'd0, 3'd4: begin                                           // SLL, SLA
                d    = 64'(a) << n;
                sres = d[31:0];
                scf  = d[bits];
            end
            3'd1, 3'd5: begin                                           // SRL, SRA
                y    = typ[3] ? sext(a, dsz) : a;
                d    = {{32{typ[3] && y[31]}}, y};
                d    = $signed(d) >>> (n - 5'd1);
                scf  = d[0];
                sres = n == 5'd0 ? a : d[32:1];
            end
            3'd2: begin                                                 // SLC
                rot  = 6'(n) % (bits + 6'd1);
                c    = {1'b0, a} | 33'(flags.cf) << bits;
                c    = c << rot | c >> (bits + 6'd1 - rot);
                sres = c[31:0];
                scf  = c[bits];
            end
            3'd3: begin                                                 // SRC
                rot  = 6'(n) % (bits + 6'd1);
                c    = {1'b0, a} | 33'(flags.cf) << bits;
                c    = c >> rot | c << (bits + 6'd1 - rot);
                sres = c[31:0];
                scf  = c[bits];
            end
            3'd6: begin                                                 // SLD, RLD
                rot  = 6'(n) & (typ[0] ? {1'b0, top} : 6'd31);
                d    = 64'(a) << bits | 64'(other);
                sres = 32'((d << rot) >> bits);
                scf  = typ[0] ? sres[0] : a[5'(bits - rot)];
            end
            3'd7: begin                                                 // SRD, RRD
                rot  = 6'(n) & (typ[0] ? {1'b0, top} : 6'd31);
                d    = 64'(other) << bits | 64'(a);
                sres = 32'(d >> rot);
                scf  = typ[0] ? sres[top] : a[5'(rot - 6'd1)];
            end
        endcase
        // Overflow is defined for a distance of one: the sign changed
        case (typ[3:1])
            3'd0, 3'd4, 3'd2: sof = sres[top] ^ scf;
            3'd1: sof = a[top] && n == 5'd1;
            3'd6: sof = typ[0] ? sres[top] ^ scf : sres[top] ^ a[top];
            3'd3: sof = sres[top] ^ sres[top - 5'd1];
            3'd7: sof = typ[0] ? sres[top] ^ sres[top - 5'd1] : sres[top] ^ a[top];
            default: sof = 1'b0;                                        // SRA
        endcase
    end

    // ---- Division: two quotient bits in an operation ----
    logic [32:0] r1, r2;
    logic [31:0] q1, q2;
    always_comb begin
        r1 = {rem[31:0], quo[31]};
        q1 = {quo[30:0], 1'b0};
        if (r1 >= {1'b0, dvs}) begin
            r1    = r1 - {1'b0, dvs};
            q1[0] = 1'b1;
        end
        r2 = {r1[31:0], q1[31]};
        q2 = {q1[30:0], 1'b0};
        if (r2 >= {1'b0, dvs}) begin
            r2    = r2 - {1'b0, dvs};
            q2[0] = 1'b1;
        end
    end

    // ---- Decimal adjustments ----
    logic [15:0] dres;
    logic        dcf, daf;
    always_comb begin
        logic lo, hi;
        lo   = a[3:0] > 4'd9 || flags.af;
        hi   = a[7:0] > 8'h99 || flags.cf;
        daf  = lo;
        dcf  = hi;
        dres = a[15:0];
        case (typ[1:0])
            2'd0: dres = {a[15:8], a[7:0] + (lo ? 8'h06 : 8'h00) + (hi ? 8'h60 : 8'h00)};
            2'd1: begin
                dres = {a[15:8], a[7:0] - (lo ? 8'h06 : 8'h00) - (hi ? 8'h60 : 8'h00)};
                dcf  = hi || (lo && a[7:0] < 8'h06);
            end
            2'd2: begin
                dres = a[15:0] + (lo ? 16'h0106 : 16'h0000);
                dres[7:4] = 4'd0;
                dcf  = lo;
            end
            2'd3: begin
                dres = a[15:0] - (lo ? 16'h0106 : 16'h0000);
                dres[7:4] = 4'd0;
                dcf  = lo;
            end
        endcase
    end

    // ---- Result ----
    always_comb begin
        logic [31:0] mh, ml;
        res     = ares;
        st      = ast;
        no_stat = 1'b0;
        ml      = prod[31:0];
        mh      = 32'(prod >> bits);
        case (typ) inside
            [6'h10:6'h1f]: begin
                res     = sres;
                no_stat = n == 5'd0;
            end
            6'h24, 6'h25:                                               // RDFLGS
                res = {20'd0, flags.of, 3'd0, flags.sf, flags.zf, 1'b0, flags.af, 1'b0, flags.pf, 1'b1, flags.cf};
            6'h26, 6'h27: res = cc_true({op[29:26], typ[0]}, flags, stop) ? b : a;
            6'h2a: res = mh;
            6'h2b: res = ml;
            6'h2e: res = rem[31:0];
            6'h2f: res = quo;
            6'h30, 6'h31: res = sr_rdata;
            R_CHKS: res = {b[2], 15'd0, b[15:3], 3'd0};                 // offset in TS
            [6'h34:6'h37]: res = {16'd0, dres};
            default: ;
        endcase
        if (typ inside {[6'h10:6'h1f], [6'h28:6'h2f], [6'h34:6'h37]}) begin
            st.zf  = (res & ones) == 32'd0;
            st.sf  = res[top];
            st.pf  = !(^res[7:0]);
            st.ezf = st.zf;
            st.af  = 1'b0;
        end
        if (typ[5:2] == R_DAA[5:2]) begin                               // only AL counts
            st.zf = res[7:0] == 8'd0;
            st.sf = res[7];
        end
        if (typ[5:4] == 2'b01) begin
            st.cf = scf;
            st.of = sof;
        end else if (typ[5:1] == R_MULEH[5:1]) begin
            st.cf = wide;
            st.of = wide;
        end else if (typ[5:2] == R_DAA[5:2]) begin
            st.cf = dcf;
            st.af = daf;
            st.of = 1'b0;
        end else if (typ == R_DIV1) begin
            // The quotient does not fit; also for a divisor of 0
            st.ecf = a >= b;
        end else if (typ == R_CHKS) begin
            st.ezf = b[15:2] == 14'd0;                                  // null
        end else if (typ[5:1] == R_WRSR[5:1]) begin
            st = '{b[11], b[7], b[6], b[4], b[2], b[0], 1'b0, 1'b0};
        end
        if (typ[5:4] == 2'b01) st.ecf = st.cf;
    end

    // ---- Registers of the sequences ----
    always_ff @(posedge clk) if (v) begin
        logic [63:0] x, y, p;
        x = {{32{typ == R_MUL1S && a[top]}}, typ == R_MUL1S ? sext(a, dsz) : a};
        y = {{32{typ == R_MUL1S && b[top]}}, typ == R_MUL1S ? sext(b, dsz) : b};
        p = x * y;
        if (typ[5:1] == R_MUL1S[5:1]) begin
            prod <= p;
            unique case (dsz)
                B1: wide <= typ[0] ? p[15:8] != 8'd0 : p[15:8] != {8{p[7]}};
                B2: wide <= typ[0] ? p[31:16] != 16'd0 : p[31:16] != {16{p[15]}};
                default: wide <= typ[0] ? p[63:32] != 32'd0 : p[63:32] != {32{p[31]}};
            endcase
        end
        if (typ == R_WRX) xreg <= b;
        if (typ == R_DIV1) begin
            rem <= {1'b0, a};
            quo <= xreg << (6'd32 - bits);
            dvs <= b;
        end else if (typ == R_DIV2) begin
            rem <= r2;
            quo <= q2;
        end
    end
endmodule
