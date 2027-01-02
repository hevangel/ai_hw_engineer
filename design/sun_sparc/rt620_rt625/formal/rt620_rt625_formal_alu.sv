// Formal verification harness for rt620_rt625_alu and eval_icc
module rt620_rt625_formal_alu (
    input logic        clk,
    input logic [5:0]  op3,
    input logic [31:0] op1,
    input logic [31:0] op2,
    input logic [31:0] y_in,
    input logic [3:0]  icc_in,
    input logic [3:0]  cond
);
`include "rt620_rt625_defs.svh"

    logic [31:0] result, y_out;
    logic [3:0]  icc_out;
    logic        wr_icc, wr_y, tag_overflow, alu_valid;

    rt620_rt625_alu dut (
        .op3          (op3),
        .op1          (op1),
        .op2          (op2),
        .y_in         (y_in),
        .icc_in       (icc_in),
        .result       (result),
        .icc_out      (icc_out),
        .wr_icc       (wr_icc),
        .wr_y         (wr_y),
        .y_out        (y_out),
        .tag_overflow (tag_overflow),
        .alu_valid    (alu_valid)
    );

    wire [32:0] add_ref = {1'b0, op1} + {1'b0, op2};
    wire [32:0] sub_ref = {1'b0, op1} - {1'b0, op2};
    wire        add_ovf = (op1[31] == op2[31]) && (add_ref[31] != op1[31]);
    wire        sub_ovf = (op1[31] != op2[31]) && (sub_ref[31] != op1[31]);
    wire        tag_err = (op1[1:0] != 2'b00) || (op2[1:0] != 2'b00);

    always @(posedge clk) begin
        // ADD / ADDcc
        if (op3 == OP3_ADD) begin
            assert(alu_valid && !wr_icc && !wr_y && !tag_overflow);
            assert(result == add_ref[31:0]);
        end
        if (op3 == OP3_ADDCC) begin
            assert(alu_valid && wr_icc && !wr_y && !tag_overflow);
            assert(result == add_ref[31:0]);
            assert(icc_out == {add_ref[31], add_ref[31:0] == 32'd0, add_ovf, add_ref[32]});
        end

        // SUB / SUBcc
        if (op3 == OP3_SUB) begin
            assert(alu_valid && !wr_icc && !wr_y && !tag_overflow);
            assert(result == sub_ref[31:0]);
        end
        if (op3 == OP3_SUBCC) begin
            assert(alu_valid && wr_icc && !wr_y && !tag_overflow);
            assert(result == sub_ref[31:0]);
            assert(icc_out == {sub_ref[31], sub_ref[31:0] == 32'd0, sub_ovf, sub_ref[32]});
        end

        // TADDcc / TADDccTV
        if (op3 == OP3_TADDCC) begin
            assert(alu_valid && wr_icc && !tag_overflow);
            assert(icc_out[1] == (add_ovf || tag_err));
        end
        if (op3 == OP3_TADDCCTV) begin
            assert(alu_valid);
            assert(tag_overflow == (add_ovf || tag_err));
            assert(wr_icc == !(add_ovf || tag_err));
        end

        // TSUBcc / TSUBccTV
        if (op3 == OP3_TSUBCC) begin
            assert(alu_valid && wr_icc && !tag_overflow);
            assert(icc_out[1] == (sub_ovf || tag_err));
        end
        if (op3 == OP3_TSUBCCTV) begin
            assert(alu_valid);
            assert(tag_overflow == (sub_ovf || tag_err));
            assert(wr_icc == !(sub_ovf || tag_err));
        end

        // MULSCC writes Y shift-in
        if (op3 == OP3_MULSCC) begin
            assert(alu_valid && wr_icc && wr_y && !tag_overflow);
            assert(y_out == {op1[0], y_in[31:1]});
        end

        // SPARC V8 MUL/DIV are NOT handled by combinational ALU
        if (op3 == OP3_UMUL || op3 == OP3_SMUL || op3 == OP3_UDIV || op3 == OP3_SDIV ||
            op3 == OP3_UMULCC || op3 == OP3_SMULCC || op3 == OP3_UDIVCC || op3 == OP3_SDIVCC) begin
            assert(!alu_valid);
        end

        // Complementary eval_icc conditions (cond ^ 4'b1000 is exact negation)
        assert(eval_icc(cond, icc_in) == ~eval_icc(cond ^ 4'b1000, icc_in));
        assert(eval_icc(4'b1000, icc_in) == 1'b1); // BA
        assert(eval_icc(4'b0000, icc_in) == 1'b0); // BN

        // Cover checks
        cover(op3 == OP3_TADDCCTV && tag_overflow);
        cover(op3 == OP3_TSUBCCTV && tag_overflow);
        cover(op3 == OP3_ADDCC && add_ovf && add_ref[32]);
        cover(op3 == OP3_MULSCC && y_in[0] && op1[0]);
    end
endmodule
