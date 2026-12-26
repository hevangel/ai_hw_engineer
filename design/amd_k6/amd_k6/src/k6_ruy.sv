// Execution stage 1 of register unit Y, and the part of unit X that is the same:
// aligns the operands and runs the basic ALU.
module k6_ruy
    import k6_pkg::*;
(
    input  logic [37:0] op,
    input  logic [31:0] src1, src2,     // whole registers, or an immediate
    input  logic        cf,
    output logic [31:0] a, b,           // aligned operands, zero-extended
    output logic [31:0] res,            // aligned to bit 0
    output stat_t       st
);
    logic ext, high1, high2;
    logic [1:0] dsz;
    assign dsz   = op[23:22];
    assign ext   = op[35:31] == R_SEXT[5:1];
    assign high1 = dsz == B1 && op[14] && op[16:12] != T0;
    assign high2 = (ext ? !op[26] : dsz == B1) && !op[8] && op[2] && op[4:0] != T0;

    function automatic logic [31:0] align(logic [31:0] v, logic high, logic [1:0] size);
        return size == B1 ? {24'd0, high ? v[15:8] : v[7:0]} : size == B2 ? {16'd0, v[15:0]} : v;
    endfunction

    assign a = align(src1, high1, dsz);
    assign b = align(src2, high2, ext ? {1'b0, op[26]} : dsz);
    k6_alu alu (.typ(op[35:30]), .ext(op[29:26]), .dsz, .a, .b, .cf, .res, .st);
endmodule
