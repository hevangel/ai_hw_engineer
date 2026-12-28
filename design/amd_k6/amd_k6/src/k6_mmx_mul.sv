// The multiplications of MMX: four signed 16 by 16, in two clocks, one started per clock.
module k6_mmx_mul
(
    input  logic        clk,
    input  logic [7:0]  code,
    input  logic [63:0] a, b,
    output logic [63:0] res             // one clock later
);
    logic [3:0][15:0] aw, bw;
    assign aw = a;
    assign bw = b;
    // First stage: the products. Second stage: the words or sums that are asked for
    logic signed [3:0][31:0] prod;
    logic [7:0]              mcode;
    always_ff @(posedge clk) begin
        for (int i = 0; i < 4; i++) prod[i] <= $signed(aw[i]) * $signed(bw[i]);
        mcode <= code;
    end
    always_comb begin
        res = 64'd0;
        case (mcode)
            8'hd5: for (int i = 0; i < 4; i++) res[16*i +: 16] = prod[i][15:0];
            8'he5: for (int i = 0; i < 4; i++) res[16*i +: 16] = prod[i][31:16];
            // PMULHRW of the K6-2
            8'hb7: for (int i = 0; i < 4; i++) res[16*i +: 16] = 16'((prod[i] + 32'h8000) >> 16);
            // The only sum that overflows, of four times 8000h, wraps to 80000000h
            default: for (int i = 0; i < 2; i++) res[32*i +: 32] = prod[2*i] + prod[2*i+1];
        endcase
    end
endmodule
