// Integer ALU for 8, 16 and 32-bit operands. Intel 241430-004 ch. 25
// defines results and defined flags. ASSUMPTION: flags that Intel leaves
// undefined follow QEMU/Unicorn 2.1.4, the reference model: logic and shift
// results clear AF, and shift and rotate OF use the last intermediate value.
/* verilator lint_off UNUSEDSIGNAL */
module p5_x86_alu (
    input  logic [4:0] op,
    input  logic [1:0] size,        // 0 byte, 1 word, 2 dword
    input  logic [31:0] a, b,
    input  logic [4:0] count,       // shift and rotate count, already masked to 5 bits
    input  logic [31:0] flags_in,
    output logic [31:0] result,
    output logic [31:0] flags_out,
    output logic writes             // the destination is updated
);
    localparam logic [4:0] ADD = 0, OR = 1, ADC = 2, SBB = 3, AND = 4, SUB = 5, XOR = 6, CMP = 7,
                           INC = 8, DEC = 9, NEG = 10, NOT = 11, TEST = 12, MOV = 13,
                           ROL = 16, ROR = 17, RCL = 18, RCR = 19, SHL = 20, SHR = 21, SAL = 22, SAR = 23,
                           SHLD = 24, SHRD = 25, BT = 26, BTS = 27, BTR = 28, BTC = 29, BSF = 30, BSR = 31;
    logic [5:0] w;          // width
    logic [31:0] m;         // value mask
    logic [31:0] am, bm, r, sext;
    logic [32:0] wide;
    logic cf, of, af, set_szp, keep;
    logic [63:0] dbl, dbl1;
    logic [4:0] k, rk;
    logic [31:0] rot;
    logic [32:0] ring;      // RCL/RCR ring of w+1 bits, CF at bit w
    logic [4:0] bit_index;
    logic [31:0] x, y;
    logic [63:0] src, prev;
    logic low;

    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic msb(input logic [31:0] v, input logic [1:0] s);
        msb = s == 0 ? v[7] : s == 1 ? v[15] : v[31];
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    always_comb begin
        w = size == 0 ? 6'd8 : size == 1 ? 6'd16 : 6'd32;
        m = size == 0 ? 32'hff : size == 1 ? 32'hffff : 32'hffffffff;
        am = a & m;
        bm = b & m;
        sext = size == 0 ? {{24{a[7]}}, a[7:0]} : size == 1 ? {{16{a[15]}}, a[15:0]} : a;
        r = am;
        cf = flags_in[0];
        of = flags_in[11];
        af = flags_in[4];
        set_szp = 1;
        keep = 0;
        writes = 1;
        wide = 0;
        dbl = 0;
        dbl1 = 0;
        k = 0;
        rk = 0;
        rot = 0;
        ring = 0;
        bit_index = 0;
        x = 0;
        y = 0;
        src = 0;
        prev = 0;
        low = 0;
        flags_out = flags_in;
        result = 0;
        case (op)
            ADD, ADC, INC: begin
                wide = {1'b0, am} + {1'b0, op == INC ? 32'd1 : bm} + {32'b0, op == ADC && flags_in[0]};
                r = wide[31:0] & m;
                if (op != INC) cf = wide[w];
                of = msb((am ^ r) & ((op == INC ? 32'd1 : bm) ^ r), size);
                af = (am[4] ^ (op == INC ? 1'b0 : bm[4]) ^ r[4]);
            end
            SUB, SBB, CMP, DEC, NEG: begin
                x = op == NEG ? 32'd0 : am;
                y = op == NEG ? am : op == DEC ? 32'd1 : bm;
                wide = {1'b0, x} - {1'b0, y} - {32'b0, op == SBB && flags_in[0]};
                r = wide[31:0] & m;
                if (op == NEG) cf = am != 0;
                else if (op != DEC) cf = wide[w];
                of = msb((x ^ y) & (x ^ r), size);
                af = x[4] ^ y[4] ^ r[4];
                writes = op != CMP;
            end
            OR, AND, XOR, TEST: begin
                r = op == OR ? am | bm : op == XOR ? am ^ bm : am & bm;
                cf = 0;
                of = 0;
                af = 0;
                writes = op != TEST;
            end
            NOT: begin r = ~am & m; set_szp = 0; end
            MOV: begin r = bm; set_szp = 0; end
            ROL, ROR: begin
                if (count == 0) begin keep = 1; writes = 0; end
                else begin
                    k = count & (w[4:0] - 5'd1);
                    if (op == ROL) rot = (am << k) | (am >> (w - {1'b0, k}));
                    else rot = (am >> k) | (am << (w - {1'b0, k}));
                    r = (k == 0 ? am : rot) & m;
                    cf = op == ROL ? r[0] : msb(r, size);
                    of = op == ROL ? msb(r, size) ^ r[0] :
                         msb(r, size) ^ (size == 0 ? r[6] : size == 1 ? r[14] : r[30]);
                    set_szp = 0;
                end
            end
            RCL, RCR: begin
                // Count modulo w+1 for byte and word operands.
                if (size == 0) rk = count % 9;
                else if (size == 1) rk = count % 17;
                else rk = count;
                if (rk == 0) begin keep = 1; writes = 0; end
                else begin
                    ring = {1'b0, am};
                    ring[w] = flags_in[0];
                    for (int i = 0; i < 32; i++)
                        if (i < rk) begin
                            if (op == RCL) ring = ((ring << 1) | {32'b0, ring[w]}) & ((33'h1 << (w + 6'd1)) - 33'h1);
                            else begin
                                low = ring[0];
                                ring = ring >> 1;
                                ring[w] = low;
                            end
                        end
                    r = ring[31:0] & m;
                    cf = ring[w];
                    of = msb(am ^ r, size);
                    set_szp = 0;
                end
            end
            SHL, SAL, SHR, SAR: begin
                if (count == 0) begin keep = 1; writes = 0; end
                else begin
                    src = op == SAR ? {{32{sext[31]}}, sext} : {32'b0, am};
                    if (op == SHL || op == SAL) begin
                        prev = src << (count - 5'd1);
                        r = 32'((src << count) & {32'b0, m});
                        cf = size == 0 ? prev[7] : size == 1 ? prev[15] : prev[31];
                    end else begin
                        prev = op == SAR ? $signed(src) >>> (count - 5'd1) : src >> (count - 5'd1);
                        r = 32'((op == SAR ? $signed(src) >>> count : src >> count) & {32'b0, m});
                        cf = prev[0];
                    end
                    of = msb(prev[31:0] ^ r, size);
                    af = 0;
                end
            end
            SHLD, SHRD: begin
                if (count == 0) begin keep = 1; writes = 0; end
                else begin
                    if (op == SHLD) begin
                        // Word form shifts dest:src:dest, as Intel and the reference do for counts above 16.
                        dbl = size == 1 ? {am[15:0], bm[15:0], am[15:0], 16'b0} : {am, bm};
                        dbl1 = dbl << (count - 5'd1);
                        r = (size == 1 ? {16'b0, dbl1[62:47]} : dbl1[62:31]) & m;
                        cf = dbl1[63];
                        of = dbl1[63] ^ msb(r, size);
                    end else begin
                        dbl = size == 1 ? {16'b0, am[15:0], bm[15:0], am[15:0]} : {bm, am};
                        dbl1 = dbl >> (count - 5'd1);
                        r = 32'((dbl1 >> 1) & {32'b0, m});
                        cf = dbl1[0];
                        of = msb(dbl1[31:0] ^ r, size);
                    end
                    af = 0;
                end
            end
            BT, BTS, BTR, BTC: begin
                bit_index = bm[4:0] & (w[4:0] - 5'd1);
                cf = am[bit_index];
                r = am;
                if (op == BTS) r[bit_index] = 1;
                if (op == BTR) r[bit_index] = 0;
                if (op == BTC) r[bit_index] = ~am[bit_index];
                r = r & m;
                writes = op != BT;
                set_szp = 0;
            end
            BSF, BSR: begin
                // ASSUMPTION: like the reference, a zero source leaves the destination.
                set_szp = 0;
                if (bm == 0) begin
                    writes = 0;
                end else begin
                    r = 0;
                    if (op == BSF) begin
                        for (int i = 31; i >= 0; i--) if (bm[i]) r = i;
                    end else begin
                        for (int i = 0; i < 32; i++) if (bm[i]) r = i;
                    end
                end
            end
            default: writes = 0;
        endcase
        flags_out = flags_in;
        if (!keep) begin
            flags_out[0] = cf;
            flags_out[11] = of;
            flags_out[4] = af;
            if (set_szp) begin
                flags_out[2] = ~^r[7:0];
                flags_out[6] = (r & m) == 0;
                flags_out[7] = msb(r, size);
            end
            if (op == BSF || op == BSR) flags_out[6] = bm == 0;
        end
        if (op == NOT || op == MOV) flags_out = flags_in;
        result = r;
    end
endmodule
