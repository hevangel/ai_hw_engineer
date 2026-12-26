// Formal property wrapper for DEC MicroVAX 78032 ALU (dec_78032_alu)
module dec_78032_alu_props (
    input logic [4:0]  alu_op,
    input logic [2:0]  src_dt,
    input logic [2:0]  dst_dt,
    input logic [63:0] op_a,
    input logic [63:0] op_b,
    input logic [63:0] op_c,
    input logic [3:0]  cc_in
);
    import dec_vax_pkg::*;

    logic [63:0] res;
    logic [3:0]  cc_out;
    logic        int_ovf;
    logic        resop_fault;

    dec_78032_alu dut (
        .alu_op     (alu_op),
        .src_dt     (src_dt),
        .dst_dt     (dst_dt),
        .op_a       (op_a),
        .op_b       (op_b),
        .op_c       (op_c),
        .cc_in      (cc_in),
        .res        (res),
        .cc_out     (cc_out),
        .int_ovf    (int_ovf),
        .resop_fault(resop_fault)
    );

`ifdef FORMAL
    always_comb begin
        assume(dst_dt == DT_B || dst_dt == DT_W || dst_dt == DT_L);
        assume(src_dt == DT_B || src_dt == DT_W || src_dt == DT_L);

        // ADDL: exact 32-bit two's complement sum, carry, overflow, N, Z
        if (alu_op == ALU_ADD && dst_dt == DT_L) begin
            logic [32:0] s;
            s = {1'b0, op_a[31:0]} + {1'b0, op_b[31:0]};
            assert(res[31:0] == s[31:0]);
            assert(cc_out[0] == s[32]);
            assert(cc_out[3] == s[31]);
            assert(cc_out[2] == (s[31:0] == 32'd0));
            assert(cc_out[1] == ((op_a[31] == op_b[31]) && (s[31] != op_a[31])));
            assert(int_ovf == cc_out[1]);
        end

        // SUBL: C=1 denotes BORROW (unsigned(op_b) < unsigned(op_a))
        if (alu_op == ALU_SUB && dst_dt == DT_L) begin
            logic [32:0] d;
            d = {1'b0, op_b[31:0]} - {1'b0, op_a[31:0]};
            assert(res[31:0] == d[31:0]);
            assert(cc_out[0] == d[32]);
            assert(cc_out[3] == d[31]);
            assert(cc_out[2] == (d[31:0] == 32'd0));
            assert(cc_out[1] == ((op_b[31] != op_a[31]) && (d[31] != op_b[31])));
        end

        // Logical ops preserve C and clear V
        if ((alu_op == ALU_BIS || alu_op == ALU_BIC || alu_op == ALU_XOR) && dst_dt == DT_L) begin
            assert(cc_out[1] == 1'b0);
            assert(cc_out[0] == cc_in[0]);
            assert(!int_ovf);
        end

        // MNEGL: C = (result != 0), V only on 0x80000000
        if (alu_op == ALU_MNEG && dst_dt == DT_L) begin
            assert(res[31:0] == (32'd0 - op_a[31:0]));
            assert(cc_out[0] == (res[31:0] != 32'd0));
            assert(cc_out[1] == (op_a[31:0] == 32'h8000_0000));
        end

        // EXTV/EXTZV size > 32 raises reserved operand fault
        if ((alu_op == ALU_EXTV || alu_op == ALU_EXTZV) && op_b[7:0] > 8'd32) begin
            assert(resop_fault);
        end

        // CMP: exact VAX semantics N=(src1 LSS src2), Z=(src1 EQL src2), V=0, C=(src1 LSSU src2)
        if (alu_op == ALU_CMP) begin
            assert(cc_out[1] == 1'b0);
            if (dst_dt == DT_B) begin
                assert(cc_out[3] == ($signed(op_b[7:0]) < $signed(op_a[7:0])));
                assert(cc_out[2] == (op_b[7:0] == op_a[7:0]));
                assert(cc_out[0] == (op_b[7:0] < op_a[7:0]));
            end else if (dst_dt == DT_W) begin
                assert(cc_out[3] == ($signed(op_b[15:0]) < $signed(op_a[15:0])));
                assert(cc_out[2] == (op_b[15:0] == op_a[15:0]));
                assert(cc_out[0] == (op_b[15:0] < op_a[15:0]));
            end else begin
                assert(cc_out[3] == ($signed(op_b[31:0]) < $signed(op_a[31:0])));
                assert(cc_out[2] == (op_b[31:0] == op_a[31:0]));
                assert(cc_out[0] == (op_b[31:0] < op_a[31:0]));
            end
        end

        // Cover non-vacuous scenarios
        cover(alu_op == ALU_ADD && dst_dt == DT_L && int_ovf && cc_out[0]);
        cover(alu_op == ALU_SUB && dst_dt == DT_L && cc_out[0] && cc_out[1]);
        cover(alu_op == ALU_MNEG && dst_dt == DT_L && cc_out[1]);
        cover(alu_op == ALU_EXTV && resop_fault);
        cover(alu_op == ALU_EXTZV && op_b[7:0] == 8'd12 && cc_out[2] == 1'b0);
        cover(alu_op == ALU_BIS && dst_dt == DT_L && cc_in[0] && cc_out[0]);
        cover(alu_op == ALU_CMP && dst_dt == DT_L && ($signed(op_b[31:0]) < $signed(op_a[31:0])) && (32'(op_b[31:0] - op_a[31:0]) < 32'h8000_0000));
    end
`endif
endmodule
