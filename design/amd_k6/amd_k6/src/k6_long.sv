// Long decoder: one instruction of up to eleven bytes, up to four operations.
// It takes the long class, and the short class (other than MMX and x87) when a
// short decoder cannot: no predecode information, or more than seven bytes.
module k6_long
    import k6_pkg::*;
#(
    parameter bit M8 = 1'b0         // Model 8, the K6-2
) (
    input  logic [10:0][7:0] b,
    input  logic             mrm,
    input  env_t             env,
    input  logic [31:0]      next,
    output op_t [3:0]        ops,
    output logic [3:0]       len,
    output logic             branch,
    output logic             ccdep,
    // For the vectoring decoder
    output logic [31:0]      imm,
    output op_t              lea,      // LEA t6 with the operand address
    output logic [31:0]      disp,
    output logic [3:0]       seg       // effective segment of the operand
);
    op_t [1:0]   s;
    logic [1:0]  sv;
    logic        f, mem;
    logic [7:0]  op, m;
    logic [1:0]  isf, dsz, asz, ssz;
    logic [3:0]  base, index;
    logic [4:0]  rm;
    logic [7:0]  step;
    logic [31:0] below;
    logic        scc;

    k6_opgen #(.M8(M8)) gen (.bytes(b), .mrm, .env, .next, .ops(s), .v(sv), .f, .op, .m, .imm, .len, .isf,
        .seg, .base, .index, .disp, .branch, .ccdep(scc));

    assign mem  = m[7:6] != 2'b11;
    assign dsz  = !op[0] ? B1 : env.d32 ? B4 : B2;
    assign asz  = env.a32 ? B4 : B2;
    assign ssz  = env.s32 ? B4 : B2;
    assign rm   = {2'b00, m[2:0]};
    assign step = !op[0] ? 8'd1 : env.d32 ? 8'd4 : 8'd2;    // string element
    assign below = env.d32 ? -32'd4 : -32'd2;
    assign lea  = mem_op(M_LEA, isf, seg, asz, B4, T6, base, index, disp);

    function automatic op_t ea_op(logic [3:0] typ, logic [4:0] data);
        return mem_op(typ, isf, seg, asz, dsz, data, base, index, disp);
    endfunction

    function automatic op_t push(logic [4:0] data);
        return mem_op(M_STUPD, 2'd0, SS, ssz, env.d32 ? B4 : B2, data, 4'd4, 4'd15, below);
    endfunction

    function automatic op_t bump(logic [4:0] r);             // SI or DI
        return reg_op(env.df ? R_SUB : R_ADD, 4'd0, dsz == B1, asz, r, r, step, 1'b0, 1'b1);
    endfunction

    always_comb begin
        ops   = {NOOP, NOOP, sv[1] ? s[1] : NOOP, s[0]};
        ccdep = scc;
        if (!f) case (op) inside
            [8'h00:8'h3f]:
                if (op[2:1] == 2'b11) begin                             // PUSH ES, PUSH DS
                    ops[0] = reg_op(R_RDSEG, {2'b00, op[4:3]}, 1'b1, B4, T8, T0, {3'd0, T0});
                    ops[1] = push(T8);
                end else if (mem && !op[2] && !op[1] && op[5:3] != 3'd7) begin
                    ops[0].op[35:32] = M_LDST;
                    ops[2] = ea_op(M_ST, T8);
                end
            8'h68, 8'h6a: begin                                         // PUSH immediate
                ops[0] = limm(T2, imm);
                ops[1] = push(T2);
            end
            8'h80, 8'h81, 8'h83:
                if (mem && m[5:3] != 3'd7) begin
                    // AMD lists alux for the short immediate
                    ops[0].op[35:32] = M_LDST;
                    if (op[1]) ops[1].op[25] = 1'b1;
                    ops[2] = ea_op(M_ST, T8);
                end
            8'h8c: ops[0] = reg_op(R_RDSEG, {1'b0, m[5:3]}, 1'b1, env.d32 ? B4 : B2, rm, T0, {3'd0, T0});
            8'h8f:                                                      // POP memory
                if (mem) begin
                    // The address uses the ESP after the increment, but ESP changes last,
                    // in AMD's order: the store can fault.
                    // ASSUMPTION: a 16-bit stack that wraps at just this POP, with a
                    // 32-bit address on ESP, is not handled.
                    ops[0] = mem_op(M_LD, 2'd0, SS, ssz, dsz, T8, 4'd4, 4'd15, 32'd0);
                    ops[1] = mem_op(M_ST, isf, seg, asz, dsz, T8, base, index, disp + (base == 4'd4 ? 32'(step) : 32'd0));
                    ops[2] = reg_op(R_ADD, 4'd0, 1'b0, ssz, SP, SP, env.d32 ? 8'd4 : 8'd2, 1'b0, 1'b1);
                end
            [8'h91:8'h97]: begin                                        // XCHG
                ops[0] = reg_op(R_MOV, 4'd0, 1'b0, env.d32 ? B4 : B2, T8, T0, 8'd0);
                ops[1] = reg_op(R_MOV, 4'd0, 1'b0, env.d32 ? B4 : B2, 5'd0, T0, {5'd0, op[2:0]});
                ops[2] = reg_op(R_MOV, 4'd0, 1'b0, env.d32 ? B4 : B2, {2'b00, op[2:0]}, T0, {3'd0, T8});
            end
            8'ha4, 8'ha5: begin                                         // MOVS
                ops[0] = mem_op(M_LD, 2'd0, env.seg_v ? {1'b0, env.seg} : DS, asz, dsz, T8, 4'd6, 4'd15, 32'd0);
                ops[1] = mem_op(M_ST, 2'd0, ES, asz, dsz, T8, 4'd7, 4'd15, 32'd0);
                ops[2] = bump(5'd6);
                ops[3] = bump(5'd7);
            end
            8'ha8, 8'ha9:                                               // TEST accumulator
                ops[0] = reg_op(R_AND, ST_ALL, dsz == B1, dsz, T0, 5'd0, 8'd0, 1'b1, 1'b1, 1'b1, imm);
            8'haa, 8'hab: begin                                         // STOS
                ops[0] = mem_op(M_ST, 2'd0, ES, asz, dsz, 5'd0, 4'd7, 4'd15, 32'd0);
                ops[1] = bump(5'd7);
                if (M8) ops[1].op[25] = 1'b1;                           // DS2 table 14: alux
            end
            8'hac, 8'had: begin                                         // LODS
                ops[0] = mem_op(M_LD, 2'd0, env.seg_v ? {1'b0, env.seg} : DS, asz, dsz, 5'd0, 4'd6, 4'd15, 32'd0);
                ops[1] = bump(5'd6);
            end
            8'hc6, 8'hc7:                                               // MOV memory, immediate
                if (mem) begin
                    ops[0] = limm(T2, imm);
                    ops[1] = ea_op(M_ST, T2);
                end
            8'hc9: begin                                                // LEAVE
                ops[0] = reg_op(R_MOV, 4'd0, 1'b0, ssz, SP, T0, 8'd5);
                ops[1] = mem_op(M_LD, 2'd0, SS, ssz, env.d32 ? B4 : B2, 5'd5, 4'd4, 4'd15, 32'd0);
                ops[2] = reg_op(R_ADD, 4'd0, 1'b0, ssz, SP, SP, env.d32 ? 8'd4 : 8'd2, 1'b0, 1'b1);
            end
            8'hf6, 8'hf7:
                if (m[5:3] == 3'd0) begin                               // TEST
                    ops[0] = reg_op(R_AND, ST_ALL, dsz == B1, dsz, T0, mem ? T8 : rm, 8'd0, 1'b1, 1'b1, 1'b1, imm);
                    if (mem) begin
                        ops[1] = ops[0];
                        ops[0] = ea_op(M_LD, T8);
                    end
                end
            8'hfe, 8'hff:
                if (m[5:4] == 2'b11) begin                              // PUSH memory
                    ops[0] = ea_op(M_LD, T8);
                    ops[1] = push(T8);
                end else begin                                          // INC, DEC
                    ops[0] = ea_op(M_LDST, T8);
                    ops[1] = reg_op(m[3] ? R_SUB : R_ADD, ST_NC, dsz == B1, dsz, T8, T8, 8'd1, 1'b1, 1'b1);
                    ops[2] = ea_op(M_ST, T8);
                end
            default: ;
        endcase
    end
endmodule
