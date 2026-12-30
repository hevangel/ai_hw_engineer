// Operations of a short decodable instruction: at most two that execute, and
// for CALL a LIMM in front. Used by the short decoders and the long decoder.
module k6_opgen
    import k6_pkg::*;
#(
    parameter bit M8 = 1'b0         // Model 8, the K6-2
) (
    input  logic [10:0][7:0] bytes,  // the instruction without prefixes
    input  logic             mrm,    // it has a mod r/m byte
    input  env_t             env,
    input  logic [31:0]      next,   // logical address of the next instruction
    output op_t [1:0]        ops,
    output logic [1:0]       v,
    // Shared with the long decoder
    output logic             f,
    output logic [7:0]       op,
    output logic [7:0]       m,
    output logic [31:0]      imm,    // sign-extended
    output logic [3:0]       len,
    output logic [1:0]       isf,
    output logic [3:0]       seg, base, index,
    output logic [31:0]      disp,
    // Attributes for the validation logic
    output logic             branch, // ends the decode cycle
    output logic             ccdep   // reads the status flags
);
    logic [2:0]  ml, il;
    logic [3:0]  at;
    logic [31:0] raw;
    logic [1:0]  dsz, asz, ssz;
    logic        mem, wide;
    logic [4:0]  rg, rm, opr;
    logic [7:0]  sib;
    logic [15:0][7:0] b;

    assign b = {40'd0, bytes};

    assign f   = b[0] == 8'h0f;
    assign op  = f ? b[1] : b[0];
    assign m   = f ? b[2] : b[1];
    assign sib = f ? b[3] : b[2];
    assign mem = m[7:6] != 2'b11;
    // MOV to and from control, debug and test registers ignores the mod field
    assign ml  = !mrm ? 3'd0 : f && op[7:3] == 5'h04 ? 3'd1 : modrm_len(m, sib[2:0], env.a32);
    assign il  = imm_len(f, op, m[5:3], env.a32, env.d32, M8);
    assign at  = 4'd1 + 4'(f) + 4'(ml);
    assign len = at + 4'(il);

    // Immediate bytes follow; a direct address of A0h to A3h is not extended
    assign raw = {b[at+3], b[at+2], b[at+1], b[at]};
    always_comb begin
        unique case (il)
            3'd1: imm = {{24{raw[7]}}, raw[7:0]};
            3'd2: imm = {{16{raw[15] && op[7:2] != 6'h28}}, raw[15:0]};
            default: imm = raw;
        endcase
    end

    assign wide = op[0];
    assign dsz  = !wide ? B1 : env.d32 ? B4 : B2;
    assign asz  = env.a32 ? B4 : B2;
    assign ssz  = env.s32 ? B4 : B2;
    assign rg   = {2'b00, m[5:3]};
    assign rm   = {2'b00, m[2:0]};
    assign opr  = {2'b00, op[2:0]};

    // Address: @(base + index << isf + disp)
    always_comb begin
        logic sib_v;
        logic [3:0] p;
        sib_v = env.a32 && m[2:0] == 3'd4;
        p     = 4'd2 + 4'(f) + 4'(sib_v);
        isf   = 2'd0;
        index = 4'd15;
        disp  = 32'd0;
        if (env.a32) begin
            base = {1'b0, sib_v ? sib[2:0] : m[2:0]};
            if (m[7:6] == 2'b00 && base == 4'd5) base = 4'd15;
            if (sib_v && sib[5:3] != 3'd4) begin
                index = {1'b0, sib[5:3]};
                isf   = sib[7:6];
            end
            if (m[7:6] == 2'b10 || (m[7:6] == 2'b00 && base == 4'd15))
                disp = {b[p+3], b[p+2], b[p+1], b[p]};
        end else begin
            unique case (m[2:0])
                3'd0: begin base = 4'd3; index = 4'd6; end
                3'd1: begin base = 4'd3; index = 4'd7; end
                3'd2: begin base = 4'd5; index = 4'd6; end
                3'd3: begin base = 4'd5; index = 4'd7; end
                3'd4: base = 4'd6;
                3'd5: base = 4'd7;
                3'd6: base = m[7:6] == 2'b00 ? 4'd15 : 4'd5;
                3'd7: base = 4'd3;
            endcase
            if (m[7:6] == 2'b10 || (m[7:6] == 2'b00 && base == 4'd15))
                disp = {16'd0, b[p+1], b[p]};
        end
        if (m[7:6] == 2'b01) disp = {{24{b[p][7]}}, b[p]};
        seg = env.seg_v ? {1'b0, env.seg} : base inside {4'd4, 4'd5} ? SS : DS;
    end

    function automatic op_t ea_op(logic [3:0] typ, logic [1:0] size, logic [4:0] data);
        return mem_op(typ, isf, seg, asz, size, data, base, index, disp);
    endfunction

    // Arithmetic group 0 to 7: ADD OR ADC SBB AND SUB XOR CMP
    function automatic op_t alu(logic [2:0] n, logic x, logic [4:0] dst, logic [4:0] src1,
            logic [7:0] src2, logic i);
        logic [5:0] t;
        unique case (n)
            3'd0: t = R_ADD;
            3'd1: t = R_MOV;
            3'd2: t = R_ADC;
            3'd3: t = R_SBB;
            3'd4: t = R_AND;
            3'd6: t = R_XOR;
            default: t = R_SUB;
        endcase
        // Byte operations and those that read flags or shift need unit X
        return reg_op(t, ST_ALL, x || dsz == B1 || n[2:1] == 2'b01, dsz, n == 3'd7 ? T0 : dst,
            src1, src2, 1'b1, i, i, imm);
    endfunction

    always_comb begin
        ops    = {NOOP, NOOP};
        v      = 2'b01;
        branch = 1'b0;
        ccdep  = 1'b0;
        if (f) begin
            if (op[7:4] == 4'h8) begin                                  // Jcc
                ops[0] = brcond({1'b1, op[3:0]});
                branch = 1'b1;
            end else if (op[7:3] == 5'b11001) begin                     // BSWAP
                ops[0] = reg_op(R_BSWAP, 4'd0, 1'b0, B4, opr, T0, {3'd0, opr});
            end else if (M8 && is_3dnow(f, op)) begin
                // The suffix byte stands where MMX has its opcode
                ops[0] = ea_op(M_LDM, F8, 5'd8);
                ops[1] = mm_op(imm[7:0], rg, 5'd8);
                v = 2'b11;
                if (!mem) begin
                    ops[0] = mm_op(imm[7:0], rg, rm);
                    v = 2'b01;
                end
            end else if (!is_mmx(f, op)) begin                          // MOVZX, MOVSX
                ops[0] = ea_op(M_LD, wide ? B2 : B1, T8);
                ops[1] = reg_op(op[3] ? R_SEXT : R_ZEXT, {3'd0, wide}, 1'b0, env.d32 ? B4 : B2,
                    rg, T0, {3'd0, mem ? T8 : rm});
                v = 2'b11;
                if (!mem) begin
                    ops[0] = ops[1];
                    v = 2'b01;
                end
            end else if (op == 8'h6e) begin                             // MOVD mm, r/m32
                ops[0] = ea_op(M_LDM, F4, rg);
                if (M8 && !mem) begin
                    // One operation of a multimedia unit: a MOVQ of 32 bits (bit 25) from an integer register (bit 22)
                    ops[0] = mm_op(8'h6f, rg, rm, 1'b0, 3'd1);
                    ops[0].op[25] = 1'b1;
                end else if (!mem) begin
                    // Through emulation memory: AMD lists a store and an mload
                    ops[0] = mem_op(M_ST, 2'd0, EM, B4, B4, rm, 4'd15, 4'd15, 32'd0);
                    ops[1] = mem_op(M_LDM, 2'd0, EM, B4, F4, rg, 4'd15, 4'd15, 32'd0);
                    v = 2'b11;
                end
            end else if (op == 8'h7e) begin                             // MOVD r/m32, mm
                ops[0] = ea_op(M_STM, F4, rg);
                if (!mem) begin
                    ops[0] = mem_op(M_STM, 2'd0, EM, B4, F4, rg, 4'd15, 4'd15, 32'd0);
                    ops[1] = mem_op(M_LD, 2'd0, EM, B4, B4, rm, 4'd15, 4'd15, 32'd0);
                    v = 2'b11;
                end
            end else if (op == 8'h7f) begin                             // MOVQ r/m64, mm
                ops[0] = mem ? ea_op(M_STM, F8, rg) : mm_op(8'h6f, rm, rg);
            end else if (op[7:2] == 6'h1c && op[1:0] != 2'd0) begin     // shift by immediate
                ops[0] = mm_op(op, rm, 5'd0, 1'b1, m[5:3], imm[7:0]);
            end else if (mem && op == 8'h6f) begin                      // MOVQ mm, m64
                ops[0] = ea_op(M_LDM, F8, rg);
            end else if (mem) begin
                // PUNPCKL reads four bytes only
                ops[0] = ea_op(M_LDM, op inside {[8'h60:8'h62]} ? F4 : F8, 5'd8);
                ops[1] = mm_op(op, rg, 5'd8);
                v = 2'b11;
            end else begin
                ops[0] = mm_op(op, rg, rm);
            end
        end else case (op) inside
            [8'h00:8'h3f]: begin
                ccdep = op[5:4] == 2'b01;                               // ADC, SBB
                if (op[2])                                              // accumulator, immediate
                    ops[0] = alu(op[5:3], 1'b0, 5'd0, 5'd0, 8'd0, 1'b1);
                else if (!mem)
                    ops[0] = op[1] ? alu(op[5:3], 1'b0, rg, rg, {3'd0, rm}, 1'b0) :
                        alu(op[5:3], 1'b0, rm, rm, {3'd0, rg}, 1'b0);
                else begin
                    ops[0] = ea_op(M_LD, dsz, T8);
                    ops[1] = op[1] ? alu(op[5:3], 1'b0, rg, rg, {3'd0, T8}, 1'b0) :
                        alu(op[5:3], 1'b0, T8, T8, {3'd0, rg}, 1'b0);
                    v = 2'b11;
                end
            end
            [8'h40:8'h4f]:                                              // INC, DEC
                ops[0] = reg_op(op[3] ? R_SUB : R_ADD, ST_NC, 1'b0, env.d32 ? B4 : B2, opr, opr,
                    8'd1, 1'b1, 1'b1);
            [8'h50:8'h57]:                                              // PUSH
                ops[0] = mem_op(M_STUPD, 2'd0, SS, ssz, env.d32 ? B4 : B2, opr, 4'd4, 4'd15,
                    env.d32 ? -32'd4 : -32'd2);
            [8'h58:8'h5f], 8'h8f: begin                                 // POP
                logic [4:0] dst;
                dst    = op[7] ? rm : opr;
                ops[0] = mem_op(M_LD, 2'd0, SS, ssz, env.d32 ? B4 : B2, dst, 4'd4, 4'd15, 32'd0);
                ops[1] = reg_op(R_ADD, 4'd0, 1'b0, ssz, SP, SP, env.d32 ? 8'd4 : 8'd2, 1'b0, 1'b1);
                v = 2'b11;
                if (dst == SP) begin
                    // The loaded value must win: add first, then load below ESP
                    ops[0] = ops[1];
                    ops[1] = mem_op(M_LD, 2'd0, SS, ssz, env.d32 ? B4 : B2, SP, 4'd4, 4'd15,
                        env.d32 ? -32'd4 : -32'd2);
                end
            end
            [8'h70:8'h7f]: begin
                ops[0] = brcond({1'b1, op[3:0]});
                branch = 1'b1;
            end
            8'h80, 8'h81, 8'h83: begin
                ccdep  = m[5:4] == 2'b01;
                ops[0] = alu(m[5:3], op[1] && !mem && m[5:3] != 3'd7, rm, rm, 8'd0, 1'b1);
                if (mem) begin
                    ops[1] = alu(m[5:3], 1'b0, T8, T8, 8'd0, 1'b1);
                    ops[0] = ea_op(M_LD, dsz, T8);
                    v = 2'b11;
                end
            end
            8'h84, 8'h85: ops[0] = alu(3'd4, 1'b0, T0, rm, {3'd0, rg}, 1'b0);   // TEST
            8'h88, 8'h89: ops[0] = mem ? ea_op(M_ST, dsz, rg) :
                reg_op(R_MOV, 4'd0, dsz == B1, dsz, rm, T0, {3'd0, rg});
            8'h8a, 8'h8b: ops[0] = mem ? ea_op(M_LD, dsz, rg) :
                reg_op(R_MOV, 4'd0, dsz == B1, dsz, rg, T0, {3'd0, rm});
            8'h8d: ops[0] = ea_op(M_LEA, dsz, rg);
            [8'ha0:8'ha3]:
                ops[0] = mem_op(op[1] ? M_ST : M_LD, 2'd0, env.seg_v ? {1'b0, env.seg} : DS, asz, dsz,
                    5'd0, 4'd15, 4'd15, imm);
            [8'hb0:8'hbf]: ops[0] = ldk(op[3] ? (env.d32 ? B4 : B2) : B1, opr, imm);
            8'hc6, 8'hc7: ops[0] = ldk(dsz, rm, imm);
            8'hc0, 8'hc1, [8'hd0:8'hd3]:                                // shifts
                ops[0] = reg_op(m[5:3] == 3'd4 ? R_SLL : m[5:3] == 3'd5 ? R_SRL : R_SRA, ST_ALL, 1'b1,
                    dsz, rm, rm, op[4] ? 8'd1 : imm[7:0], 1'b1, op[4:1] != 4'b1001);
            [8'hd8:8'hdf]: begin
                ops[0] = fp_op(op[2:0], m, 1'b0);
                if (mem && op[1:0] == 2'b01 && !m[5] && m[4]) begin
                    // FST and FSTP: the store unit converts; data register bit 0: pop
                    ops[0] = ea_op(M_STF, op[2] ? F8 : F4, {4'd0, m[3]});
                    ops[0].op[11:4] = m;                                // for the opcode register
                end else if (mem) begin
                    logic [1:0] size;
                    size = op[2:0] == 3'd4 || (op[2:0] == 3'd7 && m[5]) || op[2:0] == 3'd5 ? F8 :
                        op[2:1] == 2'b11 ? F2 : F4;
                    ops[1] = fp_op(op[2:0], m, 1'b1);
                    v = 2'b11;
                    if (op[1:0] == 2'b11 && m[4]) begin
                        // FIST and FISTP convert, then the store unit takes the result
                        ops[0] = fp_op(op[2:0], m, 1'b0);
                        ops[1] = ea_op(M_STF, size, 5'd8);
                    end else
                        ops[0] = ea_op(M_LDF, size, 5'd8);
                end
            end
            8'he2: begin                                                // LOOP
                ops[0] = reg_op(R_SUB, ST_E, 1'b0, asz, 5'd1, 5'd1, 8'd1, 1'b1, 1'b1);
                ops[1] = brcond(CC_NEZF);
                v      = 2'b11;
                branch = 1'b1;
            end
            8'he8: begin                                                // CALL
                ops[0] = limm(T2, next);
                ops[1] = mem_op(M_STUPD, 2'd0, SS, ssz, env.d32 ? B4 : B2, T2, 4'd4, 4'd15,
                    env.d32 ? -32'd4 : -32'd2);
                v      = 2'b11;
                branch = 1'b1;
            end
            8'he9, 8'heb: begin
                ops[0] = brcond(CC_TRUE);
                branch = 1'b1;
            end
            8'hf6, 8'hf7: ops[0] = m[3] ?                               // NEG, NOT
                reg_op(R_SUB, ST_ALL, dsz == B1, dsz, rm, T0, {3'd0, rm}, 1'b1) :
                reg_op(R_XOR, 4'd0, dsz == B1, dsz, rm, rm, 8'hff, 1'b0, 1'b1);
            default: ;                                                  // NOP
        endcase
    end
endmodule
