// The multimedia unit alone, for tb/mmx.cpp
module tb_mmx (
    input  logic        clk,
    input  logic [37:0] op,
    input  logic [63:0] src1, src2,
    output logic [63:0] res, mul_res
);
    k6_mmx unit (.*);
endmodule
