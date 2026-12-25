// Fujitsu MB86900 (SPARC V7) combinational 32-bit ALU
// Implements integer arithmetic, logical, shift, tagged add/sub, and MULSCC step.

module mb86900_alu (
    input  logic [5:0]  op3,
    input  logic [31:0] op1,
    input  logic [31:0] op2,
    input  logic [31:0] y_in,
    input  logic [3:0]  icc_in,
    output logic [31:0] result,
    output logic [3:0]  icc_out,
    output logic        wr_icc,
    output logic        wr_y,
    output logic [31:0] y_out,
    output logic        tag_overflow,
    output logic        alu_valid
);
`include "mb86900_defs.svh"
    logic        n_in, z_in, v_in, c_in;
    logic [32:0] add_tmp, sub_tmp;
    logic [31:0] mulscc_src1, mulscc_src2;
    logic [32:0] mulscc_sum;
    logic        tag_err;
    logic        signed_ovf_add, signed_ovf_sub, signed_ovf_mulscc;

    assign {n_in, z_in, v_in, c_in} = icc_in;

    // Helper for MULSCC per SPARC V7/V8 Manual B.10:
    // Operand 1 is ((N ^ V) << 31) | (rs1 >> 1)
    // Operand 2 is (Y[0] == 1) ? op2 : 0
    // New Y is (rs1[0] << 31) | (Y >> 1)
    assign mulscc_src1 = {n_in ^ v_in, op1[31:1]};
    assign mulscc_src2 = y_in[0] ? op2 : 32'd0;
    assign mulscc_sum  = {1'b0, mulscc_src1} + {1'b0, mulscc_src2};
    assign signed_ovf_mulscc = (mulscc_src1[31] == mulscc_src2[31]) && (mulscc_sum[31] != mulscc_src1[31]);

    assign tag_err = (op1[1:0] != 2'b00) || (op2[1:0] != 2'b00);

    always_comb begin
        result       = 32'd0;
        icc_out      = icc_in;
        wr_icc       = 1'b0;
        wr_y         = 1'b0;
        y_out        = y_in;
        tag_overflow = 1'b0;
        alu_valid    = 1'b1;
        add_tmp      = 33'd0;
        sub_tmp      = 33'd0;
        signed_ovf_add = 1'b0;
        signed_ovf_sub = 1'b0;

        case (op3)
            OP3_ADD, OP3_ADDCC: begin
                add_tmp        = {1'b0, op1} + {1'b0, op2};
                result         = add_tmp[31:0];
                signed_ovf_add = (op1[31] == op2[31]) && (result[31] != op1[31]);
                if (op3 == OP3_ADDCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, signed_ovf_add, add_tmp[32]};
                end
            end

            OP3_ADDX, OP3_ADDXCC: begin
                add_tmp        = {1'b0, op1} + {1'b0, op2} + {32'd0, c_in};
                result         = add_tmp[31:0];
                signed_ovf_add = (op1[31] == op2[31]) && (result[31] != op1[31]);
                if (op3 == OP3_ADDXCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, signed_ovf_add, add_tmp[32]};
                end
            end

            OP3_SUB, OP3_SUBCC: begin
                sub_tmp        = {1'b0, op1} - {1'b0, op2};
                result         = sub_tmp[31:0];
                signed_ovf_sub = (op1[31] != op2[31]) && (result[31] != op1[31]);
                if (op3 == OP3_SUBCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, signed_ovf_sub, sub_tmp[32]};
                end
            end

            OP3_SUBX, OP3_SUBXCC: begin
                sub_tmp        = {1'b0, op1} - {1'b0, op2} - {32'd0, c_in};
                result         = sub_tmp[31:0];
                signed_ovf_sub = (op1[31] != op2[31]) && (result[31] != op1[31]);
                if (op3 == OP3_SUBXCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, signed_ovf_sub, sub_tmp[32]};
                end
            end

            OP3_AND, OP3_ANDCC: begin
                result = op1 & op2;
                if (op3 == OP3_ANDCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, 1'b0, 1'b0};
                end
            end

            OP3_ANDN, OP3_ANDNCC: begin
                result = op1 & ~op2;
                if (op3 == OP3_ANDNCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, 1'b0, 1'b0};
                end
            end

            OP3_OR, OP3_ORCC: begin
                result = op1 | op2;
                if (op3 == OP3_ORCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, 1'b0, 1'b0};
                end
            end

            OP3_ORN, OP3_ORNCC: begin
                result = op1 | ~op2;
                if (op3 == OP3_ORNCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, 1'b0, 1'b0};
                end
            end

            OP3_XOR, OP3_XORCC: begin
                result = op1 ^ op2;
                if (op3 == OP3_XORCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, 1'b0, 1'b0};
                end
            end

            OP3_XNOR, OP3_XNORCC: begin
                result = ~(op1 ^ op2);
                if (op3 == OP3_XNORCC) begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, 1'b0, 1'b0};
                end
            end

            OP3_TADDCC, OP3_TADDCCTV: begin
                add_tmp        = {1'b0, op1} + {1'b0, op2};
                result         = add_tmp[31:0];
                signed_ovf_add = (op1[31] == op2[31]) && (result[31] != op1[31]);
                if (op3 == OP3_TADDCCTV && (signed_ovf_add || tag_err)) begin
                    tag_overflow = 1'b1;
                    wr_icc       = 1'b0;
                end else begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, signed_ovf_add | tag_err, add_tmp[32]};
                end
            end

            OP3_TSUBCC, OP3_TSUBCCTV: begin
                sub_tmp        = {1'b0, op1} - {1'b0, op2};
                result         = sub_tmp[31:0];
                signed_ovf_sub = (op1[31] != op2[31]) && (result[31] != op1[31]);
                if (op3 == OP3_TSUBCCTV && (signed_ovf_sub || tag_err)) begin
                    tag_overflow = 1'b1;
                    wr_icc       = 1'b0;
                end else begin
                    wr_icc  = 1'b1;
                    icc_out = {result[31], result == 32'd0, signed_ovf_sub | tag_err, sub_tmp[32]};
                end
            end

            OP3_MULSCC: begin
                result  = mulscc_sum[31:0];
                wr_icc  = 1'b1;
                icc_out = {result[31], result == 32'd0, signed_ovf_mulscc, mulscc_sum[32]};
                wr_y    = 1'b1;
                y_out   = {op1[0], y_in[31:1]};
            end

            OP3_SLL: result = op1 << op2[4:0];
            OP3_SRL: result = op1 >> op2[4:0];
            OP3_SRA: result = $unsigned($signed(op1) >>> op2[4:0]);

            default: alu_valid = 1'b0;
        endcase
    end

endmodule
