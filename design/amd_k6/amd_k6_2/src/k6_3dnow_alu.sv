// The 3DNow! ALU: additions, comparisons, conversions and first reciprocals on two single-precision
// numbers, in two clocks, one started per clock.
module k6_3dnow_alu (
    input  logic        clk,
    input  logic [7:0]  code,       // suffix byte of the instruction
    input  logic [63:0] a, b,       // destination, source
    output logic [63:0] res         // one clock later
);
    // ---- First reciprocals: of the lower number, for both halves ----
    logic        root, table_v;
    logic [7:0]  e, re;
    logic [17:0] y;
    logic [31:0] first;
    assign root    = code == 8'h97;             // PFRSQRT
    assign table_v = root || code == 8'h96;     // PFRCP
    assign e       = b[30:23];
    k6_3drom rom (.sel(!root ? 2'd0 : e[0] ? 2'd1 : 2'd2), .x(b[22:8]), .y);
    // The table gives 1/2 to 1, so y[17] is the leading one
    always_comb begin
        re    = root ? 8'((9'd380 - {1'b0, e}) >> 1) : 8'd253 - e;
        first = {b[31], re, y[16:0], 6'd0};
        if (!root && e >= 8'd253) first = {b[31], 31'd0};
        if (e == 8'd0) first = {b[31], 31'h7f7fffff};
    end

    // ---- Two halves ----
    logic [63:0] aa, ab;
    // PFACC adds within each operand
    assign aa = code == 8'hae ? {b[31:0], a[31:0]} : a;
    assign ab = code == 8'hae ? {b[63:32], a[63:32]} : b;
    for (genvar i = 0; i < 2; i++) begin : half
        k6_3dadd add (.clk, .code, .a(aa[32*i +: 32]), .b(ab[32*i +: 32]), .table_v, .table_res(first), .res(res[32*i +: 32]));
    end
endmodule
