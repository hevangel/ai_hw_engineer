// The floating-point half of the multiplier: PFMUL and the steps of the reciprocal iterations on two
// single-precision numbers, in two clocks, one started per clock.
module k6_3dnow_mul (
    input  logic        clk,
    input  logic [7:0]  code,       // suffix byte of the instruction
    input  logic [63:0] a, b,       // destination, source
    output logic [63:0] res         // one clock later
);
    for (genvar i = 0; i < 2; i++) begin : half
        k6_3dmul mult (.clk, .code, .a(a[32*i +: 32]), .b(b[32*i +: 32]), .res(res[32*i +: 32]));
    end
endmodule
