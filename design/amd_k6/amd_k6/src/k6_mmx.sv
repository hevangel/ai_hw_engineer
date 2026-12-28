// The multimedia unit of the K6 (DS 9.2): all packed operations of MMX in one clock, the
// multiplications in two, one started per clock (OPT table 1).
// ASSUMPTION A99: two clocks, although DS table 1 also allows one. It sits beside register unit X and shares its pipeline (DS 2.6). The operation
// carries the second opcode byte of the x86 instruction.
module k6_mmx
    import k6_pkg::*;
(
    input  logic        clk,
    input  logic [37:0] op,
    input  logic [63:0] src1, src2,     // the destination register, the other operand
    output logic [63:0] res,            // of everything but the multiplications, in the same clock
    output logic [63:0] mul_res         // of those, one clock later
);
    logic [63:0] alu, shifted, b;
    // Own (see k6_pkg): bit 25 takes a 32-bit source. The decoder sets it for MOVD only
    assign b = op[25] ? {32'd0, src2[31:0]} : src2;
    k6_mmx_alu u_alu (.op, .src1, .src2, .res(alu));
    k6_mmx_shift u_shift (.op, .a(src1), .b, .res(shifted));
    k6_mmx_mul u_mul (.clk, .code(op[33:26]), .a(src1), .b, .res(mul_res));
    assign res = mm_unit(op) == MM_SHIFT ? shifted : alu;
endmodule
