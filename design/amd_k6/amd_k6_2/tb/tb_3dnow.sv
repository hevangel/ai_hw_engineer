// The 3DNow! ALU and multiplier side by side.
module tb_3dnow (
    input  logic        clk,
    input  logic [7:0]  code,
    input  logic [63:0] a, b,
    output logic [63:0] alu, mul
);
    k6_3dnow_alu u_alu (.clk, .code, .a, .b, .res(alu));
    k6_3dnow_mul u_mul (.clk, .code, .a, .b, .res(mul));
endmodule
