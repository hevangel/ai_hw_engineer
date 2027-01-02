// The shifts of MMX: by the whole second operand, or by the immediate byte. In the same clock.
module k6_mmx_shift
(
    input  logic [37:0] op,
    input  logic [63:0] a, b,
    output logic [63:0] res
);
    logic [7:0]       code;
    logic [3:0][15:0] aw;
    logic [1:0][31:0] ad;
    assign code = op[33:26];
    assign aw = a;
    assign ad = a;
    logic        by_imm, left, arith;
    logic [1:0]  width;                 // 1: words, 2: doublewords, 3: the quadword
    logic [63:0] count;
    assign by_imm = code inside {8'h71, 8'h72, 8'h73};
    assign count  = by_imm ? {56'd0, op[7:0]} : b;
    // The immediate forms name the operation in the reg field of the mod r/m byte: 2 right, 4 arithmetic, 6 left
    assign left   = by_imm ? op[24] : code[7:4] == 4'hf;     // after `arith`, which has that bit too
    assign arith  = by_imm ? op[24] && !op[23] : code[7:4] == 4'he;
    assign width  = code[1:0];
    always_comb begin
        logic       out16, out32, out64;     // the count is the width or more
        logic [5:0] n;
        out16 = count[63:4] != 60'd0;
        out32 = count[63:5] != 59'd0;
        out64 = count[63:6] != 58'd0;
        n     = count[5:0];
        res = 64'd0;
        if (width == 2'd1)
            for (int i = 0; i < 4; i++) begin
                if (arith) res[16*i +: 16] = 16'($signed(aw[i]) >>> (out16 ? 4'd15 : n[3:0]));
                else if (!out16) res[16*i +: 16] = left ? aw[i] << n[3:0] : aw[i] >> n[3:0];
            end
        else if (width == 2'd2)
            for (int i = 0; i < 2; i++) begin
                if (arith) res[32*i +: 32] = 32'($signed(ad[i]) >>> (out32 ? 5'd31 : n[4:0]));
                else if (!out32) res[32*i +: 32] = left ? ad[i] << n[4:0] : ad[i] >> n[4:0];
            end
        else if (!out64) res = left ? a << n : a >> n;
    end
endmodule
