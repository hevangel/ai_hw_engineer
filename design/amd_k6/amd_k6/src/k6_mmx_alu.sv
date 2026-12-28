// Adds, subtracts, compares, packs, unpacks, logic and moves of MMX, in the same clock.
// The operation carries the second opcode byte of the x86 instruction.
module k6_mmx_alu
(
    input  logic [37:0] op,
    input  logic [63:0] src1, src2,     // the destination register, the other operand
    output logic [63:0] res
);
    logic [7:0]  code;
    logic [63:0] a, b;
    assign code = op[33:26];
    assign a = src1;
    // Own (see k6_pkg): bit 25 takes a 32-bit source, the rest of it is zero
    assign b = op[25] ? {32'd0, src2[31:0]} : src2;

    // ---- Add, subtract, compare: on lanes of 8, 16 or 32 bits ----
    logic [7:0][7:0]  ab, bb;
    logic [3:0][15:0] aw, bw;
    logic [1:0][31:0] ad, bd;
    assign ab = a;
    assign bb = b;
    assign aw = a;
    assign bw = b;
    assign ad = a;
    assign bd = b;

    function automatic logic [7:0] add8(logic [7:0] x, y, logic neg, sat, sgn);
        logic [9:0] r;
        r = sgn ? {{2{x[7]}}, x} + (neg ? -{{2{y[7]}}, y} : {{2{y[7]}}, y}) : {2'b00, x} + (neg ? -{2'b00, y} : {2'b00, y});
        if (!sat) return r[7:0];
        if (sgn) return r[9:7] inside {3'b000, 3'b111} ? r[7:0] : r[9] ? 8'h80 : 8'h7f;
        return r[9] ? 8'h00 : r[8] ? 8'hff : r[7:0];
    endfunction
    function automatic logic [15:0] add16(logic [15:0] x, y, logic neg, sat, sgn);
        logic [17:0] r;
        r = sgn ? {{2{x[15]}}, x} + (neg ? -{{2{y[15]}}, y} : {{2{y[15]}}, y}) : {2'b00, x} + (neg ? -{2'b00, y} : {2'b00, y});
        if (!sat) return r[15:0];
        if (sgn) return r[17:15] inside {3'b000, 3'b111} ? r[15:0] : r[17] ? 16'h8000 : 16'h7fff;
        return r[17] ? 16'h0000 : r[16] ? 16'hffff : r[15:0];
    endfunction

    // ---- Pack with saturation ----
    function automatic logic [7:0] sat_sb(logic [15:0] x);
        return x[15:7] inside {9'h000, 9'h1ff} ? x[7:0] : x[15] ? 8'h80 : 8'h7f;
    endfunction
    function automatic logic [7:0] sat_ub(logic [15:0] x);
        return x[15] ? 8'h00 : x[14:8] != 7'd0 ? 8'hff : x[7:0];
    endfunction
    function automatic logic [15:0] sat_sw(logic [31:0] x);
        return x[31:15] inside {17'h00000, 17'h1ffff} ? x[15:0] : x[31] ? 16'h8000 : 16'h7fff;
    endfunction

    always_comb begin
        logic neg, sat, sgn;
        neg = code[7:4] == 4'hf ? !code[2] : code[2:0] inside {3'd0, 3'd1};   // F8 to FA, D8, D9, E8, E9
        sat = code[7:4] != 4'hf;
        sgn = code[7:4] == 4'he;
        res = b;                                                            // MOVQ
        case (code) inside
            8'h60: for (int i = 0; i < 4; i++) res[16*i +: 16] = {bb[i], ab[i]};
            8'h61: for (int i = 0; i < 2; i++) res[32*i +: 32] = {bw[i], aw[i]};
            8'h62: res = {bd[0], ad[0]};
            8'h68: for (int i = 0; i < 4; i++) res[16*i +: 16] = {bb[i+4], ab[i+4]};
            8'h69: for (int i = 0; i < 2; i++) res[32*i +: 32] = {bw[i+2], aw[i+2]};
            8'h6a: res = {bd[1], ad[1]};
            8'h63: for (int i = 0; i < 4; i++) {res[8*i +: 8], res[32 + 8*i +: 8]} = {sat_sb(aw[i]), sat_sb(bw[i])};
            8'h67: for (int i = 0; i < 4; i++) {res[8*i +: 8], res[32 + 8*i +: 8]} = {sat_ub(aw[i]), sat_ub(bw[i])};
            8'h6b: for (int i = 0; i < 2; i++) {res[16*i +: 16], res[32 + 16*i +: 16]} = {sat_sw(ad[i]), sat_sw(bd[i])};
            8'h64: for (int i = 0; i < 8; i++) res[8*i +: 8] = {8{$signed(ab[i]) > $signed(bb[i])}};
            8'h65: for (int i = 0; i < 4; i++) res[16*i +: 16] = {16{$signed(aw[i]) > $signed(bw[i])}};
            8'h66: for (int i = 0; i < 2; i++) res[32*i +: 32] = {32{$signed(ad[i]) > $signed(bd[i])}};
            8'h74: for (int i = 0; i < 8; i++) res[8*i +: 8] = {8{ab[i] == bb[i]}};
            8'h75: for (int i = 0; i < 4; i++) res[16*i +: 16] = {16{aw[i] == bw[i]}};
            8'h76: for (int i = 0; i < 2; i++) res[32*i +: 32] = {32{ad[i] == bd[i]}};
            // PAVGUSB of the K6-2
            8'hbf: for (int i = 0; i < 8; i++) res[8*i +: 8] = 8'(({1'b0, ab[i]} + {1'b0, bb[i]} + 9'd1) >> 1);
            8'hdb: res = a & b;
            8'hdf: res = ~a & b;
            8'heb: res = a | b;
            8'hef: res = a ^ b;
            8'hd8, 8'hdc, 8'he8, 8'hec, 8'hf8, 8'hfc:
                for (int i = 0; i < 8; i++) res[8*i +: 8] = add8(ab[i], bb[i], neg, sat, sgn);
            8'hd9, 8'hdd, 8'he9, 8'hed, 8'hf9, 8'hfd:
                for (int i = 0; i < 4; i++) res[16*i +: 16] = add16(aw[i], bw[i], neg, sat, sgn);
            8'hfa: for (int i = 0; i < 2; i++) res[32*i +: 32] = ad[i] - bd[i];
            8'hfe: for (int i = 0; i < 2; i++) res[32*i +: 32] = ad[i] + bd[i];
            default: ;
        endcase
    end
endmodule
