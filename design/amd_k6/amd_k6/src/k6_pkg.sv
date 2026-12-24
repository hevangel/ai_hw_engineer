// RISC86 operations and x86 opcode properties of the AMD-K6.
//
// Operation formats: US patent 5,926,642 (RISC86 Instruction Set), figures 6A
// to 6E as described in its text. "Own" marks encodings that it does not give.
package k6_pkg;

    // An operation as it enters the scheduler. `val` holds a large immediate or
    // displacement, or the result of a LIMM; the scheduler keeps it in DestVal.
    typedef struct packed {
        logic [37:0] op;
        logic [31:0] val;
    } op_t;

    // Operation class, bits 37:36, and 35 where that is a class bit
    localparam logic [1:0] ID_REG = 2'b00, ID_LDST = 2'b01, ID_LIMM = 2'b11;
    localparam logic [2:0] ID_FP = 3'b100, ID_SPEC = 3'b101;

    // RegOp types
    localparam logic [5:0] R_ADD = 6'h00, R_MOV = 6'h02, R_ADC = 6'h04, R_SBB = 6'h06,
        R_AND = 6'h08, R_SUB = 6'h0a, R_XOR = 6'h0c,
        R_SLL = 6'h10, R_SRL = 6'h12, R_SRA = 6'h1a,
        R_SEXT = 6'h22, R_ZEXT = 6'h23, // the patent prints 22h for both
        R_BSWAP = 6'h36,                // own; EXT of R_SEXT and R_ZEXT: source size, own
        R_RDSEG = 6'h30;                // RDxxx; EXT selects the segment register

    // LdStOp types
    localparam logic [3:0] M_LD = 4'h0, M_LDF = 4'h1, M_LDST = 4'h2, M_LDM = 4'h3,
        M_ST = 4'h8, M_STF = 4'h9, M_STUPD = 4'ha, M_STM = 4'hb, M_LEA = 4'hf;

    // Sizes of operands and addresses
    localparam logic [1:0] B1 = 2'd0, B2 = 2'd1, B4 = 2'd2;
    // Sizes of LDF, STF, LDM and STM
    localparam logic [1:0] F2 = 2'd1, F4 = 2'd2, F8 = 2'd3;

    // Registers. Byte operations use 0 to 3 for AL to BL and 4 to 7 for AH to BH.
    localparam logic [4:0] SP = 5'd4, T1 = 5'd8, T2 = 5'd9, T6 = 5'd13, T7 = 5'd14,
        T0 = 5'd15, T8 = 5'd16;

    // Segment registers: 0 to 5 as in x86
    localparam logic [3:0] ES = 4'd0, CS = 4'd1, SS = 4'd2, DS = 4'd3, MS = 4'd11;

    // Status groups that a RegOp changes: {EZF ECF, OF, SF ZF AF PF, CF}
    localparam logic [3:0] ST_ALL = 4'b0111, ST_NC = 4'b0110, ST_E = 4'b1000;

    localparam logic [4:0] CC_TRUE = 5'b00000, CC_NEZF = 5'b00101;

    // src2 is a register, or with i an immediate: 8 bits signed, or val with li
    function automatic op_t reg_op(logic [5:0] typ, logic [3:0] ext, logic r1, logic [1:0] dsz,
            logic [4:0] dst, logic [4:0] src1, logic [7:0] src2,
            logic ss = 1'b0, logic i = 1'b0, logic li = 1'b0, logic [31:0] val = 32'd0);
        return '{{ID_REG, typ, ext, r1, 1'b0, dsz, dst, src1, 1'b0, li, ss, i, src2}, val};
    endfunction

    // Bit 16 (LD) is always set: the displacement is in val, also a short one.
    function automatic op_t mem_op(logic [3:0] typ, logic [1:0] isf, logic [3:0] seg,
            logic [1:0] asz, logic [1:0] dsz, logic [4:0] data, logic [3:0] base,
            logic [3:0] index, logic [31:0] disp);
        return '{{ID_LDST, typ, isf, seg, asz, dsz, data, 1'b1, base, 8'd0, index}, disp};
    endfunction

    // The destination is 4 bits wide: only registers 0 to 15 can be loaded.
    // Bit 37:36 = 11. A byte or word destination uses LDK instead.
    function automatic op_t limm(logic [4:0] dst, logic [31:0] val);
        return '{{ID_LIMM, val[31:16], dst[3:0], val[15:0]}, val};
    endfunction

    function automatic op_t ldk(logic [1:0] dsz, logic [4:0] dst, logic [31:0] val);
        return '{{ID_SPEC, 4'b1000, 5'd0, 2'b00, dsz, dst, val[16:0]}, val};
    endfunction

    function automatic op_t brcond(logic [4:0] cc);
        return '{{ID_SPEC, 4'b0000, cc, 26'd0}, 32'd0};
    endfunction

    // Own: multimedia operation. The scratch register is number 8.
    function automatic op_t mm_op(logic [7:0] code, logic [4:0] dst, logic [4:0] src2,
            logic i = 1'b0, logic [2:0] grp = 3'd0, logic [7:0] imm = 8'd0);
        return '{{ID_FP, 1'b1, code, 1'b0, grp, dst, dst, 3'b000, i, i ? imm : {3'd0, src2}}, 32'd0};
    endfunction

    // Own: x87 operation: D8h to DFh by its low bits, and the second byte.
    // With `mem` the operand comes from, or goes to, the scratch register.
    function automatic op_t fp_op(logic [2:0] esc, logic [7:0] sub, logic mem);
        return '{{ID_FP, 1'b0, 2'b00, esc, sub, mem, 20'd0}, 32'd0};
    endfunction

    localparam op_t NOOP = {ID_LIMM, 16'd0, 4'd15, 16'd0, 32'd0};

    // Five predecode bits per byte: distance to the next instruction (0: not a
    // short decodable start), length depends on the D bit, has a mod r/m byte
    typedef struct packed {
        logic [2:0] len;
        logic       ddep;
        logic       modrm;
    } pre_t;

    // Decode classes of data sheet tables 10 to 12
    typedef enum logic [1:0] {VEC, LONG, SHORT} cls_t;

    // Prefixes and operating mode that apply to one instruction
    typedef struct packed {
        logic       a32;     // effective address size
        logic       d32;     // effective operand size
        logic       s32;     // B bit of the stack segment
        logic       seg_v;   // segment override
        logic [2:0] seg;
        logic       df;      // direction flag
    } env_t;

    // Exceptions that the decoder itself raises, in place of an instruction
    typedef enum logic [2:0] {X_NONE, X_FETCH, X_LONG, X_LOCK, X_NA, X_FPERR, X_UD} exc_t;

    function automatic logic is_prefix(logic [7:0] b);
        return b inside {8'h26, 8'h2e, 8'h36, 8'h3e, [8'h64:8'h67], 8'hf0, 8'hf2, 8'hf3};
    endfunction

    // For a two-byte opcode `f` is 1 and `op` is the byte after 0Fh.
    function automatic logic has_modrm(logic f, logic [7:0] op);
        if (f)
            return !(op inside {[8'h05:8'h0b], [8'h30:8'h37], 8'h77, [8'h80:8'h8f],
                                [8'ha0:8'ha2], [8'ha8:8'haa], [8'hc8:8'hcf]});
        return (op < 8'h40 && !op[2]) ||
            op inside {8'h62, 8'h63, 8'h69, 8'h6b, [8'h80:8'h8f], 8'hc0, 8'hc1, [8'hc4:8'hc7],
                       [8'hd0:8'hd3], [8'hd8:8'hdf], 8'hf6, 8'hf7, 8'hfe, 8'hff};
    endfunction

    // Bytes of mod r/m, SIB and displacement
    function automatic logic [2:0] modrm_len(logic [7:0] m, logic [2:0] sib_base, logic a32);
        logic sib;
        sib = a32 && m[2:0] == 3'd4;
        unique case (m[7:6])
            2'b11: return 3'd1;
            2'b01: return sib ? 3'd3 : 3'd2;
            2'b10: return !a32 ? 3'd3 : sib ? 3'd6 : 3'd5;
            2'b00:
                if (!a32) return m[2:0] == 3'd6 ? 3'd3 : 3'd1;
                else if (sib) return sib_base == 3'd5 ? 3'd6 : 3'd2;
                else return m[2:0] == 3'd5 ? 3'd5 : 3'd1;
        endcase
    endfunction

    // Bytes of immediate data, including direct addresses and branch distances
    function automatic logic [2:0] imm_len(logic f, logic [7:0] op, logic [2:0] ext,
            logic a32, logic d32);
        logic [2:0] z;
        z = d32 ? 3'd4 : 3'd2;
        if (f)
            return op[7:4] == 4'h8 ? z :
                op inside {8'h71, 8'h72, 8'h73, 8'ha4, 8'hac, 8'hba} ? 3'd1 : 3'd0;
        if (op < 8'h40)
            return op[2:0] == 3'd4 ? 3'd1 : op[2:0] == 3'd5 ? z : 3'd0;
        case (op) inside
            8'h68, 8'h69, 8'h81, 8'ha9, [8'hb8:8'hbf], 8'hc7, 8'he8, 8'he9: return z;
            8'h6a, 8'h6b, [8'h70:8'h7f], 8'h80, 8'h82, 8'h83, 8'ha8, [8'hb0:8'hb7], 8'hc0, 8'hc1,
            8'hc6, 8'hcd, 8'hd4, 8'hd5, [8'he0:8'he7], 8'heb: return 3'd1;
            [8'ha0:8'ha3]: return a32 ? 3'd4 : 3'd2;
            8'hc2, 8'hca: return 3'd2;
            8'hc8: return 3'd3;
            8'h9a, 8'hea: return z + 3'd2;
            8'hf6: return ext < 3'd2 ? 3'd1 : 3'd0;
            8'hf7: return ext < 3'd2 ? z : 3'd0;
            default: return 3'd0;
        endcase
    endfunction

    // An MMX instruction that the first short decoder takes (all but EMMS)
    function automatic logic is_mmx(logic f, logic [7:0] op);
        return f && op inside {[8'h60:8'h6b], 8'h6e, 8'h6f, [8'h71:8'h76], 8'h7e, 8'h7f,
            [8'hd1:8'hd3], 8'hd5, 8'hd8, 8'hd9, [8'hdb:8'hdd], 8'hdf, 8'he1, 8'he2, 8'he5, 8'he8,
            8'he9, [8'heb:8'hed], 8'hef, [8'hf1:8'hf3], 8'hf5, [8'hf8:8'hfa], [8'hfc:8'hfe]};
    endfunction

    function automatic logic is_esc(logic f, logic [7:0] op);
        return !f && op[7:3] == 5'b11011;
    endfunction

    // Class by opcode and mod r/m byte. An invalid encoding is VEC.
    function automatic cls_t op_class(logic f, logic [7:0] op, logic [7:0] m);
        logic mem;
        logic [2:0] ext;
        mem = m[7:6] != 2'b11;
        ext = m[5:3];
        if (f) begin
            case (op) inside
                [8'h80:8'h8f], 8'hb6, 8'hb7, 8'hbe, 8'hbf: return SHORT;
                [8'hc8:8'hcf]: return LONG;
                8'h71, 8'h72: return !mem && ext inside {3'd2, 3'd4, 3'd6} ? SHORT : VEC;
                8'h73: return !mem && ext inside {3'd2, 3'd6} ? SHORT : VEC;
                default: return is_mmx(f, op) ? SHORT : VEC;
            endcase
        end
        if (op < 8'h40 && op[2:0] < 3'd6)
            return op[5:3] != 3'd7 && !op[2] && !op[1] && mem ? LONG : SHORT;
        case (op) inside
            8'h06, 8'h1e, 8'h68, 8'h6a, [8'h91:8'h97], 8'ha4, 8'ha5, [8'ha8:8'had], 8'hc9: return LONG;
            [8'h40:8'h5f], [8'h70:8'h7f], [8'h88:8'h8b], 8'h90, [8'ha0:8'ha3], [8'hb0:8'hbf],
            8'he2, 8'he8, 8'he9, 8'heb: return SHORT;
            8'h80, 8'h81: return mem && ext != 3'd7 ? LONG : SHORT;
            8'h83: return mem || ext == 3'd7 ? LONG : SHORT;
            8'h84, 8'h85: return mem ? VEC : SHORT;
            8'h8c: return !mem && ext < 3'd6 ? LONG : VEC;
            8'h8d: return mem ? SHORT : VEC;
            8'h8f, 8'hc6, 8'hc7: return ext != 3'd0 ? VEC : mem ? LONG : SHORT;
            8'hc0, 8'hc1, [8'hd0:8'hd3]: return !mem && ext inside {3'd4, 3'd5, 3'd7} ? SHORT : VEC;
            8'hf6, 8'hf7: return ext == 3'd0 ? LONG : !mem && ext inside {3'd2, 3'd3} ? SHORT : VEC;
            8'hfe: return mem && ext < 3'd2 ? LONG : VEC;
            8'hff: return mem && ext inside {3'd0, 3'd1, 3'd6} ? LONG : VEC;
            [8'hd8:8'hdf]: return esc_short(op[2:0], m) ? SHORT : VEC;
            default: return VEC;
        endcase
    endfunction

    // x87 instructions of table 11 that are not vector decoded
    function automatic logic esc_short(logic [2:0] esc, logic [7:0] m);
        if (m[7:6] != 2'b11)
            unique case (esc)
                3'd0, 3'd2, 3'd4, 3'd6: return 1'b1;
                3'd1, 3'd3, 3'd5: return m[5:3] inside {3'd0, 3'd2, 3'd3};
                3'd7: return m[5:3] inside {3'd0, 3'd2, 3'd3, 3'd5, 3'd7};
            endcase
        unique case (esc)
            3'd0: return 1'b1;
            3'd1: return m[7:4] == 4'hc || m inside {8'hd0, 8'he0, 8'he1, 8'he4, 8'he5, [8'he8:8'hee],
                      8'hf0, 8'hf1, 8'hf3, [8'hf5:8'hfa], [8'hfc:8'hff]};
            3'd2: return m == 8'he9;
            3'd3, 3'd7: return 1'b0;
            3'd4: return m[5:4] != 2'b01;
            3'd5: return m[5:3] inside {3'd0, 3'd2, 3'd3, 3'd4, 3'd5};
            3'd6: return m[5:4] != 2'b01 || m == 8'hd9;
        endcase
    endfunction

    // Instructions that LOCK may precede
    function automatic logic lockable(logic f, logic [7:0] op, logic [7:0] m);
        if (m[7:6] == 2'b11) return 1'b0;
        if (f)
            return op inside {8'hab, 8'hb3, 8'hbb, 8'hb0, 8'hb1, 8'hc0, 8'hc1} ||
                (op == 8'hba && m[5:3] > 3'd4) || (op == 8'hc7 && m[5:3] == 3'd1);
        if (op < 8'h38) return op[2:1] == 2'b00;
        return op inside {8'h86, 8'h87} || (op[7:2] == 6'h20 && m[5:3] != 3'd7) ||
            (op[7:1] == 7'h7f && m[5:3] < 3'd2) || (op[7:1] == 7'h7b && m[5:3] inside {3'd2, 3'd3});
    endfunction

endpackage
