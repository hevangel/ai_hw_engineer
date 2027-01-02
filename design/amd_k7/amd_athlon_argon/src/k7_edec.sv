// EDEC: the MacroOp of one instruction. For the vector path, its operands for the microcode.
//
// Pipes and operations follow OPT tables 19 to 24, fields specification 7.4.
module k7_edec
    import k7_pkg::*;
(
    input  dec_t  in,
    input  mode_t mode,
    output mop_t  mop
);
    // Register `n` as an operand of one byte
    function automatic reg_t breg(logic [2:0] n);
        return {3'd0, n[1:0]};
    endfunction

    logic [7:0]  op, m;
    logic [2:0]  x, rm;
    logic        mem, wide, shift0;
    logic [31:0] imm;                       // extended by its sign
    always_comb begin
        op   = in.op;
        m    = in.m;
        x    = m[5:3];
        rm   = m[2:0];
        mem  = has_modrm(in.two, op) && m[7:6] != 2'b11;
        wide = op[0];
        unique case (in.ilen)
            3'd1:    imm = 32'($signed(in.imm[7:0]));
            3'd2:    imm = 32'($signed(in.imm[15:0]));
            3'd3:    imm = 32'(in.imm[23:0]);
            default: imm = in.imm[31:0];
        endcase
        // A far pointer with an offset of 16 bits
        if (!in.two && op inside {8'h9a, 8'hea} && !in.d32) imm = 32'(in.imm[15:0]);
        shift0 = 1'b0;

        mop      = '0;
        mop.v    = in.v;
        mop.op   = I_NONE;
        mop.sz   = in.d32 ? 2'd2 : 2'd1;
        mop.imm  = imm;
        mop.a32  = in.a32;
        mop.disp = in.disp;
        mop.cc   = op[3:0];

        // ---- Address ----
        if (mem) begin
            mop.agu = 1'b1;
            if (in.a32) begin
                mop.basev = !(m[7:6] == 2'b00 && (rm == 3'd4 ? in.sib[2:0] : rm) == 3'd5);
                mop.base  = 5'(rm == 3'd4 ? in.sib[2:0] : rm);
                mop.idxv  = rm == 3'd4 && in.sib[5:3] != 3'd4;
                mop.idx   = 5'(in.sib[5:3]);
                mop.scale = rm == 3'd4 ? in.sib[7:6] : 2'd0;
                mop.seg   = mop.basev && mop.base inside {R_SP, R_BP} ? 3'd2 : 3'd3;
            end else begin
                mop.basev = !(m[7:6] == 2'b00 && rm == 3'd6);
                mop.base  = !rm[2] ? (rm[1] ? R_BP : 5'd3) : rm == 3'd4 ? 5'd6 : rm == 3'd5 ? 5'd7 : rm == 3'd6 ? R_BP : 5'd3;
                mop.idxv  = !rm[2];
                mop.idx   = rm[0] ? 5'd7 : 5'd6;
                mop.seg   = mop.basev && mop.base == R_BP ? 3'd2 : 3'd3;
            end
            if (in.segv) mop.seg = in.seg;
        end
        if (in.vec && !mem) mop.seg = in.segv ? in.seg : 3'd3;      // strings, XLAT
        mop.msz = 3'(mop.sz);

        // ---- Registers of the usual formats; also what microcode gets ----
        if (!in.two && !wide && (op < 8'h40 || op inside {8'h6c, 8'h6e, [8'h80:8'h8a], [8'ha0:8'hae], 8'hc0, 8'hc6,
                8'hd0, 8'hd2, 8'he4, 8'he6, 8'hec, 8'hee, 8'hf6, 8'hfe}) || in.two && op inside {8'hb0, 8'hb6, 8'hbe, 8'hc0}) begin
            mop.sz = 2'd0; mop.msz = 3'd0;
        end
        mop.a = mop.sz == 2'd0 ? breg(x) : 5'(x);
        mop.b = mop.sz == 2'd0 ? breg(rm) : 5'(rm);
        mop.ah = mop.sz == 2'd0 && x[2];
        mop.bh = mop.sz == 2'd0 && rm[2];

        // ---- Direct path ----
        if (!in.vec) begin
            if (in.two && !is_mmx(in.two, op)) begin
                case (op) inside
                    8'h0d, 8'h18: begin                         // prefetches
                        mop.op  = I_PREF;
                        // ASSUMPTION A17: the unused encodings
                        if (op[4]) begin
                            mop.cc = 4'(x);
                            if (x[2] || !mem) begin mop.nop = 1'b1; mop.agu = 1'b0; end
                        end else mop.cc = x == 3'd1 ? 4'd5 : 4'd4;
                    end
                    [8'h40:8'h4f]: begin
                        mop.op = I_CMOV; mop.fr = cc_flags(op[3:0]);
                        mop.dv = 1'b1; mop.d = mop.a; mop.av = 1'b1;
                        mop.mb = mem; mop.bv = !mem; mop.ld = mem;
                    end
                    [8'h80:8'h8f]: begin mop.op = I_JCC; mop.fr = cc_flags(op[3:0]); end
                    [8'h90:8'h9f]: begin
                        mop.op = I_SET; mop.fr = cc_flags(op[3:0]);
                        mop.sz = 2'd0; mop.msz = 3'd0;
                        mop.dv = !mem; mop.d = breg(rm); mop.dh = rm[2];
                        mop.av = !mem; mop.a = breg(rm); mop.ah = rm[2];
                        mop.st = mem;
                    end
                    8'ha3, 8'hba: begin                         // BT
                        mop.op = I_BT; mop.fw = 6'b000001;
                        mop.bv = !op[4]; mop.b = 5'(x); mop.bi = op[4];
                        mop.ma = mem; mop.ld = mem; mop.av = !mem; mop.a = 5'(rm);
                    end
                    8'hb6, 8'hb7, 8'hbe, 8'hbf: begin
                        mop.op = op[3] ? I_MOVSX : I_MOVZX;
                        mop.ssz = op[0]; mop.msz = 3'(op[0]);
                        mop.sz = in.d32 ? 2'd2 : 2'd1;
                        mop.dv = 1'b1; mop.d = 5'(x);
                        mop.av = !in.d32; mop.a = 5'(x); mop.ah = 1'b0;
                        mop.mb = mem; mop.bv = !mem; mop.ld = mem;
                        mop.b  = op[0] ? 5'(rm) : breg(rm); mop.bh = !op[0] && rm[2];
                    end
                    default: begin                              // BSWAP
                        mop.op = I_BSWAP;
                        mop.dv = 1'b1; mop.d = 5'(op[2:0]);
                        mop.av = !in.d32; mop.a = 5'(op[2:0]);
                        mop.bv = 1'b1; mop.b = 5'(op[2:0]);
                    end
                endcase
            end else if (!in.two) begin
                case (op) inside
                    8'b00??_????: begin                         // arithmetic
                        mop.op = iop_t'({3'd0, op[5:3]});
                        if (op[2]) begin
                            mop.a = R_AX; mop.ah = 1'b0; mop.av = 1'b1; mop.bi = 1'b1;
                        end else if (op[1]) begin
                            mop.av = 1'b1; mop.bv = !mem; mop.mb = mem; mop.ld = mem;
                        end else begin
                            {mop.b, mop.bh, mop.a, mop.ah} = {mop.a, mop.ah, mop.b, mop.bh};
                            mop.bv = 1'b1; mop.av = !mem; mop.ma = mem; mop.ld = mem;
                        end
                        mop.dv = !(mop.op == I_CMP || mop.ma);
                        mop.st = mop.ma && mop.op != I_CMP;
                        mop.d  = mop.a; mop.dh = mop.ah;
                        mop.fw = '1;
                        if (mop.op inside {I_ADC, I_SBB}) mop.fr = 6'b000001;
                    end
                    [8'h40:8'h4f]: begin
                        mop.op = op[3] ? I_DEC : I_INC; mop.fw = 6'b111110;
                        mop.dv = 1'b1; mop.av = 1'b1; mop.d = 5'(op[2:0]); mop.a = 5'(op[2:0]);
                    end
                    [8'h50:8'h57], 8'h68, 8'h6a: begin          // PUSH
                        mop.op = I_MOV;
                        mop.bv = !op[5]; mop.b = 5'(op[2:0]); mop.bi = op[5];
                        mop.agu = 1'b1; mop.st = 1'b1; mop.push = 1'b1;
                        mop.seg = 3'd2; mop.basev = 1'b1; mop.base = R_SP; mop.a32 = mode.ss32;
                        mop.disp = in.d32 ? -32'd4 : -32'd2;
                    end
                    [8'h70:8'h7f]: begin mop.op = I_JCC; mop.fr = cc_flags(op[3:0]); end
                    [8'h80:8'h83]: begin                        // arithmetic with a constant. ASSUMPTION A15: 82h
                        mop.op = iop_t'({3'd0, x}); mop.bi = 1'b1;
                        mop.a = mop.b; mop.ah = mop.bh; mop.av = !mem; mop.ma = mem; mop.ld = mem;
                        mop.dv = !(mop.op == I_CMP || mem); mop.d = mop.a; mop.dh = mop.ah;
                        mop.st = mem && mop.op != I_CMP;
                        mop.fw = '1;
                        if (mop.op inside {I_ADC, I_SBB}) mop.fr = 6'b000001;
                    end
                    8'h84, 8'h85: begin
                        mop.op = I_TEST; mop.fw = '1;
                        {mop.b, mop.bh, mop.a, mop.ah} = {mop.a, mop.ah, mop.b, mop.bh};
                        mop.bv = 1'b1; mop.av = !mem; mop.ma = mem; mop.ld = mem;
                    end
                    8'h88, 8'h89: begin
                        mop.op = I_MOV;
                        {mop.b, mop.bh, mop.a, mop.ah} = {mop.a, mop.ah, mop.b, mop.bh};
                        mop.bv = 1'b1; mop.st = mem;
                        mop.dv = !mem; mop.d = mop.a; mop.dh = mop.ah;
                        mop.av = !mem && mop.sz != 2'd2;
                    end
                    8'h8a, 8'h8b: begin
                        mop.op = I_MOV; mop.bv = !mem; mop.mb = mem; mop.ld = mem;
                        mop.dv = 1'b1; mop.d = mop.a; mop.dh = mop.ah; mop.av = mop.sz != 2'd2;
                    end
                    8'h8d: begin mop.op = I_LEA; mop.dv = 1'b1; mop.d = 5'(x); end
                    8'h90: mop.nop = 1'b1;
                    8'h98: begin                                // CBW, CWDE
                        mop.op = I_MOVSX; mop.ssz = in.d32;
                        mop.dv = 1'b1; mop.d = R_AX; mop.av = !in.d32; mop.a = R_AX;
                        mop.bv = 1'b1; mop.b = R_AX;
                    end
                    8'h99: begin                                // CWD, CDQ
                        mop.op = I_SIGN;
                        mop.dv = 1'b1; mop.d = R_DX; mop.av = !in.d32; mop.a = R_DX;
                        mop.bv = 1'b1; mop.b = R_AX;
                    end
                    8'h9b: begin mop.op = I_WAIT; mop.nop = 1'b1; end
                    [8'ha0:8'ha3]: begin
                        mop.op = I_MOV;
                        mop.agu = 1'b1; mop.seg = in.segv ? in.seg : 3'd3;
                        mop.disp = in.a32 ? in.imm[31:0] : 32'(in.imm[15:0]);
                        mop.a = R_AX; mop.b = R_AX; mop.d = R_AX;
                        mop.dv = !op[1]; mop.ld = !op[1]; mop.mb = !op[1]; mop.av = !op[1] && mop.sz != 2'd2;
                        mop.st = op[1]; mop.bv = op[1];
                    end
                    8'ha8, 8'ha9: begin
                        mop.op = I_TEST; mop.fw = '1; mop.av = 1'b1; mop.a = R_AX; mop.bi = 1'b1;
                    end
                    [8'hb0:8'hbf]: begin
                        mop.op = I_MOV; mop.bi = 1'b1; mop.dv = 1'b1;
                        if (!op[3]) mop.sz = 2'd0;
                        mop.d  = op[3] ? 5'(op[2:0]) : breg(op[2:0]);
                        mop.dh = !op[3] && op[2];
                        mop.a  = mop.d; mop.ah = mop.dh; mop.av = mop.sz != 2'd2;
                    end
                    8'hc0, 8'hc1, [8'hd0:8'hd3]: begin          // shifts. ASSUMPTION A15: extension 6 is SHL
                        mop.op = x == 3'd6 ? I_SHL : iop_t'({3'd1, x});
                        mop.a = mop.b; mop.ah = mop.bh; mop.av = !mem; mop.ma = mem; mop.ld = mem; mop.st = mem;
                        mop.dv = !mem; mop.d = mop.a; mop.dh = mop.ah;
                        mop.fw = x[2] ? 6'b111111 : 6'b100001;  // rotates leave S, Z, A and P
                        mop.bi = !(op[4] && op[1]);
                        mop.bv = op[4] && op[1]; mop.b = R_CX; mop.bh = 1'b0;
                        if (op[4]) mop.imm = 32'd1;
                        shift0 = mop.bi && mop.imm[4:0] == 5'd0;
                        // A count in CL can be 0; then the flags stay
                        if (mop.bv) mop.fr = mop.fw;
                        if (x[2:1] == 2'b01) mop.fr.c = 1'b1;
                        if (shift0) mop.fw = '0;
                        mop.ssz = x[2:1] == 2'b01 && !(op[4] && !op[1]);    // 5 clocks
                    end
                    8'hc6, 8'hc7: begin
                        mop.op = I_MOV; mop.bi = 1'b1; mop.st = mem;
                        mop.dv = !mem; mop.d = mop.b; mop.dh = mop.bh;
                        mop.a = mop.b; mop.ah = mop.bh; mop.av = !mem && mop.sz != 2'd2;
                    end
                    8'he9, 8'heb: mop.op = I_JMP;
                    8'hf5: begin mop.op = I_CMC; mop.fr = 6'b000001; mop.fw = 6'b000001; end
                    8'hf6, 8'hf7: begin                         // TEST, NOT, NEG
                        mop.op = !x[1] ? I_TEST : x[0] ? I_NEG : I_NOT;
                        mop.fw = mop.op == I_NOT ? '0 : '1;
                        mop.bi = !x[1];
                        mop.a = mop.b; mop.ah = mop.bh; mop.av = !mem; mop.ma = mem; mop.ld = mem;
                        mop.st = mem && x[1]; mop.dv = !mem && x[1]; mop.d = mop.a; mop.dh = mop.ah;
                    end
                    8'hf8: begin mop.op = I_CLC; mop.fw = 6'b000001; end
                    8'hf9: begin mop.op = I_STC; mop.fw = 6'b000001; end
                    8'hfe, 8'hff:
                        if (x[2]) begin mop.op = I_JMPR; mop.bv = !mem; mop.mb = mem; mop.ld = mem; end
                        else begin
                            mop.op = x[0] ? I_DEC : I_INC; mop.fw = 6'b111110;
                            mop.a = mop.b; mop.ah = mop.bh; mop.av = !mem; mop.ma = mem; mop.ld = mem; mop.st = mem;
                            mop.dv = !mem; mop.d = mop.a; mop.dh = mop.ah;
                        end
                    default: ;
                endcase
            end
            mop.lock = in.lock && mop.ld && mop.st;
        end

        // ---- MMX, 3DNow! (FC_MMX, FC_NOW) ----
        if (is_mmx(in.two, op) && !in.vec) begin
            mop.fp  = 1'b1;
            mop.fc  = op == 8'h0f ? FC_NOW : FC_MMX;
            mop.fop = op == 8'h0f ? in.imm[7:0] : op;
            mop.pipe = P_ALU;
            mop.fdv = 1'b1; mop.fd = 4'(x);
            mop.fav = 1'b1; mop.fa = 4'(x);
            mop.fbv = !mem; mop.fb = 4'(rm); mop.mb = mem; mop.ld = mem;
            mop.msz = 3'd3;
            case (op) inside
                8'h0e, 8'h77: begin                             // FEMMS, EMMS
                    {mop.fdv, mop.fav, mop.fbv} = '0; mop.pipe = P_ANY;
                end
                8'h0f: begin
                    // Operations on the source alone
                    if (mop.fop inside {8'h0c, 8'h0d, 8'h1c, 8'h1d, 8'h96, 8'h97, 8'hbb}) mop.fav = 1'b0;
                    if (mop.fop inside {8'h96, 8'h97, 8'ha6, 8'ha7, 8'hb4, 8'hb6, 8'hb7}) mop.pipe = P_MUL;
                    else if (!(mop.fop inside {8'hbb, 8'hbf})) mop.pipe = P_ADD;
                end
                8'h60, 8'h61, 8'h62: if (mem) mop.msz = 3'd2;
                8'h6e, 8'h6f: begin
                    mop.fav = 1'b0; if (!op[0]) mop.msz = 3'd2;
                    if (mem) mop.pipe = P_ANY;
                end
                8'h70: mop.fav = 1'b0;
                8'h71, 8'h72, 8'h73: begin                      // the operations with a register as count
                    mop.fop = {x == 3'd2 ? 4'hd : x == 3'd4 ? 4'he : 4'hf, op[3:0]};
                    mop.fd = 4'(rm); mop.fa = 4'(rm); mop.fbv = 1'b0; mop.bi = 1'b1;
                end
                8'h7e, 8'h7f, 8'he7: begin                      // stores, and MOVQ between registers
                    mop.fav = 1'b0; mop.fbv = 1'b1; mop.fb = 4'(x); mop.mb = 1'b0; mop.ld = 1'b0; mop.st = mem;
                    mop.fdv = !mem; mop.fd = 4'(rm);
                    if (mem) mop.pipe = P_ST;
                    else mop.fop = 8'h6f;
                    if (op == 8'h7e) mop.msz = 3'd2;
                end
                8'hd5, 8'he4, 8'he5, 8'hf5: mop.pipe = P_MUL;
                8'hf6: mop.pipe = P_ADD;
                default: ;
            endcase
        end

        // ---- x87 ----
        if (!in.two && op[7:3] == 5'b11011 && !in.vec) begin
            mop.fp = 1'b1;
            mop.fc = FC_X87;
            mop.bi = 1'b0;
            if (!op[0]) begin                                   // D8, DA, DC, DE: arithmetic
                mop.pipe = x[2:0] == 3'd1 || x[2:1] == 2'b11 ? P_MUL : P_ADD;
                mop.fav = 1'b1; mop.fa = 4'd0;
                mop.fbv = !mem; mop.fb = 4'(rm); mop.mb = mem; mop.ld = mem; mop.msz = op[2] ? 3'd3 : 3'd2;
                unique case (x)
                    3'd0:       mop.fop = F_ADD;
                    3'd1:       mop.fop = F_MUL;
                    3'd2, 3'd3: mop.fop = F_COM;
                    3'd4, 3'd5: mop.fop = F_SUB;
                    3'd6, 3'd7: mop.fop = F_DIV;
                endcase
                mop.fsw = mop.fop == F_COM;
                mop.fdv = !mop.fsw;
                mop.fd  = op[2] && !mem ? 4'(rm) : 4'd0;
                mop.fpop = {1'b0, op[1] || (mop.fsw && x[0])};
                if (mop.fsw && op[1]) begin                     // FCOMPP, FUCOMPP
                    mop.fpop = 2'd2; mop.fb = 4'd1;
                    if (!op[2]) begin mop.fop = F_UCOM; mop.pipe = P_ADD; end
                end
                if (op == 8'hda) begin                          // FUCOMPP is E9h
                    mop.fop = F_UCOM; mop.pipe = P_ADD; mop.fsw = 1'b1; mop.fdv = 1'b0; mop.fpop = 2'd2; mop.fb = 4'd1;
                end
                // The reverse operations. With ST(i) as result x[0] has the other meaning: DC E8h is ST(i) - ST(0)
                if (x[2] && x[0] && op != 8'hda) begin
                    mop.fav = !mem; mop.fa = 4'(rm); mop.ma = mem; mop.fbv = 1'b1; mop.fb = 4'd0; mop.mb = 1'b0;
                end
            end else if (mem) begin                             // D9, DB, DD, DF: loads and stores
                mop.fop = x == 3'd0 || x == 3'd5 ? (op[1] ? F_ILD : F_LD) : op[1] ? F_IST : F_LD;
                mop.pipe = P_ST;
                mop.msz = x[2] ? 3'd3 : op[2:1] == 2'd3 ? 3'd1 : op[2:1] == 2'd2 ? 3'd3 : 3'd2;
                if (x == 3'd0 || x == 3'd5) begin
                    mop.ld = 1'b1; mop.mb = 1'b1; mop.fpush = 1'b1; mop.fdv = 1'b1;
                    if (!op[1]) mop.pipe = P_ANY;
                end else begin
                    mop.st = 1'b1; mop.fbv = 1'b1; mop.fb = 4'd0; mop.fpop = {1'b0, x[0]};
                    if (!op[1]) mop.fop = F_ST;
                end
            end else begin
                mop.pipe = P_ANY;
                unique case (op[2:1])
                    2'd0:
                        if (!x[2]) begin
                            mop.fbv = x != 3'd2; mop.fb = 4'(rm);
                            if (x == 3'd0) begin mop.fop = F_MOV; mop.pipe = P_ALU; mop.fpush = 1'b1; mop.fdv = 1'b1; end
                            else if (x == 3'd1) begin mop.fop = F_XCH; mop.fav = 1'b1; mop.fdv = 1'b1; end
                            else mop.fop = F_NOP;
                        end else begin
                            mop.fdv = 1'b1; mop.fbv = 1'b1;     // on ST(0)
                            case (m[4:0])
                                5'h00: begin mop.fop = F_CHS; mop.pipe = P_MUL; end
                                5'h01: begin mop.fop = F_ABS; mop.pipe = P_MUL; end
                                5'h04: begin mop.fop = F_TST; mop.pipe = P_ADD; mop.fdv = 1'b0; mop.fbv = 1'b0;
                                             mop.fav = 1'b1; mop.fsw = 1'b1; end
                                5'h15, 5'h18: begin             // FPREM1, FPREM
                                    mop.fop = m[3] ? F_PREM : F_PREM1; mop.pipe = P_MUL;
                                    mop.fav = 1'b1; mop.fb = 4'd1; mop.fsw = 1'b1;
                                end
                                5'h16, 5'h17: begin mop.fop = m[0] ? F_INC : F_DEC; mop.fdv = 1'b0; mop.fbv = 1'b0; end
                                5'h1a: begin mop.fop = F_SQRT; mop.pipe = P_MUL; end
                                default: begin                  // the constants, by number
                                    mop.fop = F_CONST; mop.pipe = P_ST; mop.fbv = 1'b0; mop.fpush = 1'b1;
                                    mop.imm = 32'(rm);
                                end
                            endcase
                        end
                    2'd1: mop.fop = F_NOP;                      // ASSUMPTION A13: FENI, FDISI, FSETPM
                    2'd2:
                        if (x[2]) begin                         // FUCOM
                            mop.fop = F_UCOM; mop.pipe = P_ADD; mop.fsw = 1'b1;
                            mop.fav = 1'b1; mop.fbv = 1'b1; mop.fb = 4'(rm); mop.fpop = {1'b0, x[0]};
                        end else if (x[1]) begin                // FST ST(i)
                            mop.fop = F_MOV; mop.pipe = P_ALU; mop.fdv = 1'b1; mop.fd = 4'(rm); mop.fbv = 1'b1;
                            mop.fpop = {1'b0, x[0]};
                        end else begin mop.fop = F_FREE; mop.fd = 4'(rm); end
                    2'd3: begin mop.fop = F_FREE; mop.fd = 4'(rm); mop.fpop = 2'd1; end
                endcase
            end
        end

        // ---- What stops the instruction ----
        mop.exc = in.exc;
        if (in.exc == X_NONE) begin
            if (!in.two && op[7:3] == 5'b11011) begin
                if (mode.em || mode.ts) mop.exc = X_NM;
            end else if (is_mmx(in.two, op)) begin
                // ASSUMPTION A19: MOVNTQ and its like obey EM and TS as MMX instructions do
                if (mode.em || (op == 8'h0f && !known_3dnow(in.imm[7:0]))) mop.exc = X_UD;
                else if (mode.ts) mop.exc = X_NM;
            end else if (!in.two && op == 8'h9b && mode.mp && mode.ts) mop.exc = X_NM;
            // Segment and control registers that do not exist
            if (!in.two && ((op == 8'h8c && x > 3'd5) || (op == 8'h8e && (x > 3'd5 || x == 3'd1)))) mop.exc = X_UD;
            if (in.two && op inside {8'h20, 8'h22} && !(x inside {3'd0, 3'd2, 3'd3, 3'd4})) mop.exc = X_UD;
            // Protected mode (specification 8.10). SYSRET looks at EFER first and is left to the microcode
            if ((!mode.pe || mode.vm) && (in.two ? op inside {8'h00, 8'h02, 8'h03} : op == 8'h63)) mop.exc = X_UD;
            if (mode.pe && mode.cpl != 2'd0 && mop.exc == X_NONE &&
                (in.two ? op inside {8'h06, 8'h08, 8'h09, [8'h20:8'h23], 8'h30, 8'h32, 8'h35} || (op == 8'h00 && x inside {3'd2, 3'd3}) ||
                          (op == 8'h01 && x inside {3'd2, 3'd3, 3'd6, 3'd7}) : op == 8'hf4)) mop.exc = X_GP;
        end
        if (mop.exc != X_NONE) begin
            mop.nop = 1'b1; mop.fp = 1'b0;
            {mop.dv, mop.av, mop.bv, mop.agu, mop.ld, mop.st, mop.push, mop.lock} = '0;
            {mop.fdv, mop.fav, mop.fbv, mop.fpush, mop.fpop, mop.fsw, mop.fr, mop.fw} = '0;
        end
    end
endmodule
