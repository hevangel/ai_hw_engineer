// DEC CVAX 78034 (DC341) Combinational Instruction Decoder
// All 1-byte (0x00..0xFF) and 2-byte (0xFD) opcodes cross-verified against SIMH VAX V3.8-1.
// MicroVAX subset: MOVC3/MOVC5 implemented in hardware; decimal, extended string,
// CRC, EDITPC, and H_floating opcodes trap to SCB 0xC8 (Emulated Instruction).

module dec_78034_decode (
    input  logic        is_fd,
    input  logic [7:0]  opcode,
    output dec_cvax_pkg::dec_info_t info
);
    import dec_cvax_pkg::*;

    // sub_op encodings for CLS_SYS
    // 0=HALT, 1=NOP, 2=REI, 3=BPT, 4=XFC, 5=LDPCTX, 6=SVPCTX,
    // 7=PROBER, 8=PROBEW, 9=BISPSW, 10=BICPSW, 11=MOVPSL, 12=MTPR, 13=MFPR,
    // 14=CHMK, 15=CHME, 16=CHMS, 17=CHMU

    // sub_op encodings for CLS_BRANCH
    // 0=BRB, 1=BRW, 2=JMP, 3=BNEQ, 4=BEQL, 5=BGTR, 6=BLEQ, 7=BGEQ, 8=BLSS,
    // 9=BGTRU, 10=BLEQU, 11=BVC, 12=BVS, 13=BGEQU/BCC, 14=BLSSU/BCS,
    // 15=BLBS, 16=BLBC, 17=BBS, 18=BBC, 19=BBSS, 20=BBCS, 21=BBSC, 22=BBCC,
    // 23=BBSSI, 24=BBCCI

    // sub_op encodings for CLS_LOOP
    // 0=AOBLSS, 1=AOBLEQ, 2=SOBGEQ, 3=SOBGTR,
    // 4=ACBB, 5=ACBW, 6=ACBL, 7=ACBF, 8=ACBD, 9=ACBG

    // sub_op encodings for CLS_SUBR / CLS_CALL / CLS_STACKR / CLS_STR / CLS_QUEUE
    // SUBR:   0=BSBB, 1=BSBW, 2=JSB, 3=RSB
    // CALL:   0=CALLG, 1=CALLS, 2=RET
    // STACKR: 0=PUSHR, 1=POPR
    // STR:    0=MOVC3, 1=MOVC5
    // QUEUE:  0=INSQUE, 1=REMQUE, 2=INSQHI, 3=INSQTI, 4=REMQHI, 5=REMQTI

    // Helper macros for compact, readable table entries
    task automatic set_ops0(input op_class_e cls, input logic [5:0] sop, input logic priv = 1'b0);
        info.valid = 1'b1; info.op_class = cls; info.sub_op = sop; info.num_ops = 3'd0; info.privileged = priv;
    endtask

    task automatic set_ops1(input op_class_e cls, input logic [5:0] sop,
                            input access_e a0, input dtype_e d0, input logic priv = 1'b0);
        info.valid = 1'b1; info.op_class = cls; info.sub_op = sop; info.num_ops = 3'd1; info.privileged = priv;
        info.acc0 = a0; info.dt0 = d0;
    endtask

    task automatic set_ops2(input op_class_e cls, input logic [5:0] sop,
                            input access_e a0, input dtype_e d0,
                            input access_e a1, input dtype_e d1, input logic priv = 1'b0);
        info.valid = 1'b1; info.op_class = cls; info.sub_op = sop; info.num_ops = 3'd2; info.privileged = priv;
        info.acc0 = a0; info.dt0 = d0;
        info.acc1 = a1; info.dt1 = d1;
    endtask

    task automatic set_ops3(input op_class_e cls, input logic [5:0] sop,
                            input access_e a0, input dtype_e d0,
                            input access_e a1, input dtype_e d1,
                            input access_e a2, input dtype_e d2,
                            input logic is3 = 1'b0, input logic priv = 1'b0);
        info.valid = 1'b1; info.op_class = cls; info.sub_op = sop; info.num_ops = 3'd3;
        info.is_3op = is3; info.privileged = priv;
        info.acc0 = a0; info.dt0 = d0;
        info.acc1 = a1; info.dt1 = d1;
        info.acc2 = a2; info.dt2 = d2;
    endtask

    task automatic set_ops4(input op_class_e cls, input logic [5:0] sop,
                            input access_e a0, input dtype_e d0,
                            input access_e a1, input dtype_e d1,
                            input access_e a2, input dtype_e d2,
                            input access_e a3, input dtype_e d3);
        info.valid = 1'b1; info.op_class = cls; info.sub_op = sop; info.num_ops = 3'd4;
        info.acc0 = a0; info.dt0 = d0;
        info.acc1 = a1; info.dt1 = d1;
        info.acc2 = a2; info.dt2 = d2;
        info.acc3 = a3; info.dt3 = d3;
    endtask

    task automatic set_ops5(input op_class_e cls, input logic [5:0] sop,
                            input access_e a0, input dtype_e d0,
                            input access_e a1, input dtype_e d1,
                            input access_e a2, input dtype_e d2,
                            input access_e a3, input dtype_e d3,
                            input access_e a4, input dtype_e d4);
        info.valid = 1'b1; info.op_class = cls; info.sub_op = sop; info.num_ops = 3'd5;
        info.acc0 = a0; info.dt0 = d0;
        info.acc1 = a1; info.dt1 = d1;
        info.acc2 = a2; info.dt2 = d2;
        info.acc3 = a3; info.dt3 = d3;
        info.acc4 = a4; info.dt4 = d4;
    endtask

    task automatic set_ops6(input op_class_e cls, input logic [5:0] sop,
                            input access_e a0, input dtype_e d0,
                            input access_e a1, input dtype_e d1,
                            input access_e a2, input dtype_e d2,
                            input access_e a3, input dtype_e d3,
                            input access_e a4, input dtype_e d4,
                            input access_e a5, input dtype_e d5);
        info.valid = 1'b1; info.op_class = cls; info.sub_op = sop; info.num_ops = 3'd6;
        info.acc0 = a0; info.dt0 = d0;
        info.acc1 = a1; info.dt1 = d1;
        info.acc2 = a2; info.dt2 = d2;
        info.acc3 = a3; info.dt3 = d3;
        info.acc4 = a4; info.dt4 = d4;
        info.acc5 = a5; info.dt5 = d5;
    endtask

    // FPU sub_op matches dec_78134_pkg::fpu_op_e
    localparam logic [5:0] F_ADD    = 6'd1;
    localparam logic [5:0] F_SUB    = 6'd2;
    localparam logic [5:0] F_MUL    = 6'd3;
    localparam logic [5:0] F_DIV    = 6'd4;
    localparam logic [5:0] F_CMP    = 6'd5;
    localparam logic [5:0] F_TST    = 6'd6;
    localparam logic [5:0] F_MOV    = 6'd7;
    localparam logic [5:0] F_MNEG   = 6'd8;
    localparam logic [5:0] F_CVTIF  = 6'd9;
    localparam logic [5:0] F_CVTFI  = 6'd10;
    localparam logic [5:0] F_CVTRFL = 6'd11;
    localparam logic [5:0] F_CVTFF  = 6'd12;
    localparam logic [5:0] F_EMOD   = 6'd13;

    always_comb begin
        info = '0;
        info.op_class = CLS_RESERVED;

        if (!is_fd) begin
            case (opcode)
                // System / control
                8'h00: set_ops0(CLS_SYS, 6'd0, 1'b1);   // HALT (priv)
                8'h01: set_ops0(CLS_SYS, 6'd1);         // NOP
                8'h02: set_ops0(CLS_SYS, 6'd2);         // REI
                8'h03: set_ops0(CLS_SYS, 6'd3);         // BPT
                8'h04: set_ops0(CLS_CALL, 6'd2);        // RET
                8'h05: set_ops0(CLS_SUBR, 6'd3);        // RSB
                8'h06: set_ops0(CLS_SYS, 6'd5, 1'b1);   // LDPCTX
                8'h07: set_ops0(CLS_SYS, 6'd6, 1'b1);   // SVPCTX

                // Emulated decimal / CRC
                8'h08, 8'h09, 8'h0B: begin
                    info.valid = 1'b1; info.is_emulated = 1'b1; info.op_class = CLS_EMULATED;
                end

                8'h0A: set_ops6(CLS_INDEX, 6'd0, ACC_R,DT_L, ACC_R,DT_L, ACC_R,DT_L, ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_L); // INDEX
                8'h0C: set_ops3(CLS_SYS, 6'd7, ACC_R,DT_B, ACC_R,DT_W, ACC_A,DT_B); // PROBER
                8'h0D: set_ops3(CLS_SYS, 6'd8, ACC_R,DT_B, ACC_R,DT_W, ACC_A,DT_B); // PROBEW
                8'h0E: set_ops2(CLS_QUEUE, 6'd0, ACC_A,DT_B, ACC_A,DT_B); // INSQUE
                8'h0F: set_ops2(CLS_QUEUE, 6'd1, ACC_A,DT_B, ACC_W,DT_L); // REMQUE

                // Branches / JSB / JMP
                8'h10: set_ops1(CLS_SUBR,   6'd0,  ACC_BB, DT_B); // BSBB
                8'h11: set_ops1(CLS_BRANCH, 6'd0,  ACC_BB, DT_B); // BRB
                8'h12: set_ops1(CLS_BRANCH, 6'd3,  ACC_BB, DT_B); // BNEQ
                8'h13: set_ops1(CLS_BRANCH, 6'd4,  ACC_BB, DT_B); // BEQL
                8'h14: set_ops1(CLS_BRANCH, 6'd5,  ACC_BB, DT_B); // BGTR
                8'h15: set_ops1(CLS_BRANCH, 6'd6,  ACC_BB, DT_B); // BLEQ
                8'h16: set_ops1(CLS_SUBR,   6'd2,  ACC_A,  DT_B); // JSB
                8'h17: set_ops1(CLS_BRANCH, 6'd2,  ACC_A,  DT_B); // JMP
                8'h18: set_ops1(CLS_BRANCH, 6'd7,  ACC_BB, DT_B); // BGEQ
                8'h19: set_ops1(CLS_BRANCH, 6'd8,  ACC_BB, DT_B); // BLSS
                8'h1A: set_ops1(CLS_BRANCH, 6'd9,  ACC_BB, DT_B); // BGTRU
                8'h1B: set_ops1(CLS_BRANCH, 6'd10, ACC_BB, DT_B); // BLEQU
                8'h1C: set_ops1(CLS_BRANCH, 6'd11, ACC_BB, DT_B); // BVC
                8'h1D: set_ops1(CLS_BRANCH, 6'd12, ACC_BB, DT_B); // BVS
                8'h1E: set_ops1(CLS_BRANCH, 6'd13, ACC_BB, DT_B); // BGEQU/BCC
                8'h1F: set_ops1(CLS_BRANCH, 6'd14, ACC_BB, DT_B); // BLSSU/BCS

                // Emulated decimal / extended strings (CVAX implements CMPC3/5, LOCC, SKPC, SCANC, SPANC in hardware)
                8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h25, 8'h26, 8'h27,
                8'h2E, 8'h2F,
                8'h34, 8'h35, 8'h36, 8'h37, 8'h38, 8'h39,
                8'hF8, 8'hF9: begin
                    info.valid = 1'b1; info.is_emulated = 1'b1; info.op_class = CLS_EMULATED;
                end

                // CVAX hardware string instructions
                8'h28: set_ops3(CLS_STR, 6'd0, ACC_R,DT_W, ACC_A,DT_B, ACC_A,DT_B); // MOVC3
                8'h2C: set_ops5(CLS_STR, 6'd1, ACC_R,DT_W, ACC_A,DT_B, ACC_R,DT_B, ACC_R,DT_W, ACC_A,DT_B); // MOVC5
                8'h29: set_ops3(CLS_STR, 6'd2, ACC_R,DT_W, ACC_A,DT_B, ACC_A,DT_B); // CMPC3
                8'h2D: set_ops5(CLS_STR, 6'd3, ACC_R,DT_W, ACC_A,DT_B, ACC_R,DT_B, ACC_R,DT_W, ACC_A,DT_B); // CMPC5
                8'h3A: set_ops3(CLS_STR, 6'd4, ACC_R,DT_B, ACC_R,DT_W, ACC_A,DT_B); // LOCC
                8'h3B: set_ops3(CLS_STR, 6'd5, ACC_R,DT_B, ACC_R,DT_W, ACC_A,DT_B); // SKPC
                8'h2A: set_ops4(CLS_STR, 6'd6, ACC_R,DT_W, ACC_A,DT_B, ACC_A,DT_B, ACC_R,DT_B); // SCANC
                8'h2B: set_ops4(CLS_STR, 6'd7, ACC_R,DT_W, ACC_A,DT_B, ACC_A,DT_B, ACC_R,DT_B); // SPANC

                8'h30: set_ops1(CLS_SUBR,   6'd1, ACC_BW, DT_W); // BSBW
                8'h31: set_ops1(CLS_BRANCH, 6'd1, ACC_BW, DT_W); // BRW
                8'h32: set_ops2(CLS_ALU2, {1'b0, ALU_CVT},  ACC_R,DT_W, ACC_W,DT_L); // CVTWL
                8'h33: set_ops2(CLS_ALU2, {1'b0, ALU_CVT},  ACC_R,DT_W, ACC_W,DT_B); // CVTWB
                8'h3C: set_ops2(CLS_ALU2, {1'b0, ALU_MOVZ}, ACC_R,DT_W, ACC_W,DT_L); // MOVZWL
                8'h3D: set_ops4(CLS_LOOP, 6'd5, ACC_R,DT_W, ACC_R,DT_W, ACC_M,DT_W, ACC_BW,DT_W); // ACBW
                8'h3E: set_ops2(CLS_MOVA,  6'd0, ACC_A,DT_W, ACC_W,DT_L); // MOVAW
                8'h3F: set_ops1(CLS_PUSHA, 6'd0, ACC_A,DT_W);             // PUSHAW

                // F_floating (0x40..0x56)
                8'h40: begin set_ops2(CLS_FPU, F_ADD, ACC_R,DT_F, ACC_M,DT_F); info.fp_fmt = 2'd0; end
                8'h41: begin set_ops3(CLS_FPU, F_ADD, ACC_R,DT_F, ACC_R,DT_F, ACC_W,DT_F, 1'b1); info.fp_fmt = 2'd0; end
                8'h42: begin set_ops2(CLS_FPU, F_SUB, ACC_R,DT_F, ACC_M,DT_F); info.fp_fmt = 2'd0; end
                8'h43: begin set_ops3(CLS_FPU, F_SUB, ACC_R,DT_F, ACC_R,DT_F, ACC_W,DT_F, 1'b1); info.fp_fmt = 2'd0; end
                8'h44: begin set_ops2(CLS_FPU, F_MUL, ACC_R,DT_F, ACC_M,DT_F); info.fp_fmt = 2'd0; end
                8'h45: begin set_ops3(CLS_FPU, F_MUL, ACC_R,DT_F, ACC_R,DT_F, ACC_W,DT_F, 1'b1); info.fp_fmt = 2'd0; end
                8'h46: begin set_ops2(CLS_FPU, F_DIV, ACC_R,DT_F, ACC_M,DT_F); info.fp_fmt = 2'd0; end
                8'h47: begin set_ops3(CLS_FPU, F_DIV, ACC_R,DT_F, ACC_R,DT_F, ACC_W,DT_F, 1'b1); info.fp_fmt = 2'd0; end
                8'h48: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_F, ACC_W,DT_B); info.fp_fmt = 2'd0; end
                8'h49: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_F, ACC_W,DT_W); info.fp_fmt = 2'd0; end
                8'h4A: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_F, ACC_W,DT_L); info.fp_fmt = 2'd0; end
                8'h4B: begin set_ops2(CLS_FPU, F_CVTRFL, ACC_R,DT_F, ACC_W,DT_L); info.fp_fmt = 2'd0; end
                8'h4C: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_B, ACC_W,DT_F); info.fp_fmt = 2'd0; end
                8'h4D: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_W, ACC_W,DT_F); info.fp_fmt = 2'd0; end
                8'h4E: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_L, ACC_W,DT_F); info.fp_fmt = 2'd0; end
                8'h4F: begin set_ops4(CLS_LOOP, 6'd7, ACC_R,DT_F, ACC_R,DT_F, ACC_M,DT_F, ACC_BW,DT_W); info.fp_fmt = 2'd0; end // ACBF
                8'h50: begin set_ops2(CLS_FPU, F_MOV,  ACC_R,DT_F, ACC_W,DT_F); info.fp_fmt = 2'd0; end
                8'h51: begin set_ops2(CLS_FPU, F_CMP,  ACC_R,DT_F, ACC_R,DT_F); info.fp_fmt = 2'd0; end
                8'h52: begin set_ops2(CLS_FPU, F_MNEG, ACC_R,DT_F, ACC_W,DT_F); info.fp_fmt = 2'd0; end
                8'h53: begin set_ops1(CLS_FPU, F_TST,  ACC_R,DT_F); info.fp_fmt = 2'd0; end
                8'h54: begin set_ops5(CLS_FPU, F_EMOD, ACC_R,DT_F, ACC_R,DT_B, ACC_R,DT_F, ACC_W,DT_L, ACC_W,DT_F); info.fp_fmt = 2'd0; end
                8'h55: begin set_ops3(CLS_POLY, 6'd0,  ACC_R,DT_F, ACC_R,DT_W, ACC_A,DT_B); info.fp_fmt = 2'd0; end // POLYF
                8'h56: begin set_ops2(CLS_FPU, F_CVTFF, ACC_R,DT_F, ACC_W,DT_D); info.fp_fmt = 2'd1; end // CVTFD

                8'h58: set_ops2(CLS_ADAWI, 6'd0, ACC_R,DT_W, ACC_M,DT_W); // ADAWI
                8'h5C: set_ops2(CLS_QUEUE, 6'd2, ACC_A,DT_B, ACC_A,DT_Q); // INSQHI
                8'h5D: set_ops2(CLS_QUEUE, 6'd3, ACC_A,DT_B, ACC_A,DT_Q); // INSQTI
                8'h5E: set_ops2(CLS_QUEUE, 6'd4, ACC_A,DT_Q, ACC_W,DT_L); // REMQHI
                8'h5F: set_ops2(CLS_QUEUE, 6'd5, ACC_A,DT_Q, ACC_W,DT_L); // REMQTI

                // D_floating (0x60..0x76)
                8'h60: begin set_ops2(CLS_FPU, F_ADD, ACC_R,DT_D, ACC_M,DT_D); info.fp_fmt = 2'd1; end
                8'h61: begin set_ops3(CLS_FPU, F_ADD, ACC_R,DT_D, ACC_R,DT_D, ACC_W,DT_D, 1'b1); info.fp_fmt = 2'd1; end
                8'h62: begin set_ops2(CLS_FPU, F_SUB, ACC_R,DT_D, ACC_M,DT_D); info.fp_fmt = 2'd1; end
                8'h63: begin set_ops3(CLS_FPU, F_SUB, ACC_R,DT_D, ACC_R,DT_D, ACC_W,DT_D, 1'b1); info.fp_fmt = 2'd1; end
                8'h64: begin set_ops2(CLS_FPU, F_MUL, ACC_R,DT_D, ACC_M,DT_D); info.fp_fmt = 2'd1; end
                8'h65: begin set_ops3(CLS_FPU, F_MUL, ACC_R,DT_D, ACC_R,DT_D, ACC_W,DT_D, 1'b1); info.fp_fmt = 2'd1; end
                8'h66: begin set_ops2(CLS_FPU, F_DIV, ACC_R,DT_D, ACC_M,DT_D); info.fp_fmt = 2'd1; end
                8'h67: begin set_ops3(CLS_FPU, F_DIV, ACC_R,DT_D, ACC_R,DT_D, ACC_W,DT_D, 1'b1); info.fp_fmt = 2'd1; end
                8'h68: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_D, ACC_W,DT_B); info.fp_fmt = 2'd1; end
                8'h69: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_D, ACC_W,DT_W); info.fp_fmt = 2'd1; end
                8'h6A: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_D, ACC_W,DT_L); info.fp_fmt = 2'd1; end
                8'h6B: begin set_ops2(CLS_FPU, F_CVTRFL, ACC_R,DT_D, ACC_W,DT_L); info.fp_fmt = 2'd1; end
                8'h6C: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_B, ACC_W,DT_D); info.fp_fmt = 2'd1; end
                8'h6D: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_W, ACC_W,DT_D); info.fp_fmt = 2'd1; end
                8'h6E: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_L, ACC_W,DT_D); info.fp_fmt = 2'd1; end
                8'h6F: begin set_ops4(CLS_LOOP, 6'd8, ACC_R,DT_D, ACC_R,DT_D, ACC_M,DT_D, ACC_BW,DT_W); info.fp_fmt = 2'd1; end // ACBD
                8'h70: begin set_ops2(CLS_FPU, F_MOV,  ACC_R,DT_D, ACC_W,DT_D); info.fp_fmt = 2'd1; end
                8'h71: begin set_ops2(CLS_FPU, F_CMP,  ACC_R,DT_D, ACC_R,DT_D); info.fp_fmt = 2'd1; end
                8'h72: begin set_ops2(CLS_FPU, F_MNEG, ACC_R,DT_D, ACC_W,DT_D); info.fp_fmt = 2'd1; end
                8'h73: begin set_ops1(CLS_FPU, F_TST,  ACC_R,DT_D); info.fp_fmt = 2'd1; end
                8'h74: begin set_ops5(CLS_FPU, F_EMOD, ACC_R,DT_D, ACC_R,DT_B, ACC_R,DT_D, ACC_W,DT_L, ACC_W,DT_D); info.fp_fmt = 2'd1; end
                8'h75: begin set_ops3(CLS_POLY, 6'd1,  ACC_R,DT_D, ACC_R,DT_W, ACC_A,DT_B); info.fp_fmt = 2'd1; end // POLYD
                8'h76: begin set_ops2(CLS_FPU, F_CVTFF, ACC_R,DT_D, ACC_W,DT_F); info.fp_fmt = 2'd0; end // CVTDF

                // Shifts / EMUL / EDIV / Quad moves
                8'h78: set_ops3(CLS_SHIFT, {1'b0, ALU_ASHL}, ACC_R,DT_B, ACC_R,DT_L, ACC_W,DT_L); // ASHL
                8'h79: set_ops3(CLS_SHIFT, {1'b0, ALU_ASHQ}, ACC_R,DT_B, ACC_R,DT_Q, ACC_W,DT_Q); // ASHQ
                8'h7A: set_ops4(CLS_EMUL, 6'd0, ACC_R,DT_L, ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_Q); // EMUL
                8'h7B: set_ops4(CLS_EDIV, 6'd0, ACC_R,DT_L, ACC_R,DT_Q, ACC_W,DT_L, ACC_W,DT_L); // EDIV
                8'h7C: set_ops1(CLS_MOVQ,  6'd1, ACC_W,DT_Q); // CLRQ
                8'h7D: set_ops2(CLS_MOVQ,  6'd0, ACC_R,DT_Q, ACC_W,DT_Q); // MOVQ
                8'h7E: set_ops2(CLS_MOVA,  6'd0, ACC_A,DT_Q, ACC_W,DT_L); // MOVAQ
                8'h7F: set_ops1(CLS_PUSHA, 6'd0, ACC_A,DT_Q); // PUSHAQ

                // Byte operations (0x80..0x9F)
                8'h80: set_ops2(CLS_ALU2, {1'b0, ALU_ADD},  ACC_R,DT_B, ACC_M,DT_B);
                8'h81: set_ops3(ALU_CLS3, {1'b0, ALU_ADD},  ACC_R,DT_B, ACC_R,DT_B, ACC_W,DT_B, 1'b1);
                8'h82: set_ops2(CLS_ALU2, {1'b0, ALU_SUB},  ACC_R,DT_B, ACC_M,DT_B);
                8'h83: set_ops3(ALU_CLS3, {1'b0, ALU_SUB},  ACC_R,DT_B, ACC_R,DT_B, ACC_W,DT_B, 1'b1);
                8'h84: set_ops2(CLS_MUL_I, 6'd0, ACC_R,DT_B, ACC_M,DT_B);
                8'h85: set_ops3(CLS_MUL_I, 6'd0, ACC_R,DT_B, ACC_R,DT_B, ACC_W,DT_B, 1'b1);
                8'h86: set_ops2(CLS_DIV_I, 6'd0, ACC_R,DT_B, ACC_M,DT_B);
                8'h87: set_ops3(CLS_DIV_I, 6'd0, ACC_R,DT_B, ACC_R,DT_B, ACC_W,DT_B, 1'b1);
                8'h88: set_ops2(CLS_ALU2, {1'b0, ALU_BIS},  ACC_R,DT_B, ACC_M,DT_B);
                8'h89: set_ops3(ALU_CLS3, {1'b0, ALU_BIS},  ACC_R,DT_B, ACC_R,DT_B, ACC_W,DT_B, 1'b1);
                8'h8A: set_ops2(CLS_ALU2, {1'b0, ALU_BIC},  ACC_R,DT_B, ACC_M,DT_B);
                8'h8B: set_ops3(ALU_CLS3, {1'b0, ALU_BIC},  ACC_R,DT_B, ACC_R,DT_B, ACC_W,DT_B, 1'b1);
                8'h8C: set_ops2(CLS_ALU2, {1'b0, ALU_XOR},  ACC_R,DT_B, ACC_M,DT_B);
                8'h8D: set_ops3(ALU_CLS3, {1'b0, ALU_XOR},  ACC_R,DT_B, ACC_R,DT_B, ACC_W,DT_B, 1'b1);
                8'h8E: set_ops2(CLS_ALU2, {1'b0, ALU_MNEG}, ACC_R,DT_B, ACC_W,DT_B);
                8'h8F: set_ops3(CLS_CASE, 6'd0, ACC_R,DT_B, ACC_R,DT_B, ACC_R,DT_B); // CASEB
                8'h90: set_ops2(CLS_ALU2, {1'b0, ALU_MOV},  ACC_R,DT_B, ACC_W,DT_B);
                8'h91: set_ops2(CLS_ALU2, {1'b0, ALU_CMP},  ACC_R,DT_B, ACC_R,DT_B);
                8'h92: set_ops2(CLS_ALU2, {1'b0, ALU_MCOM}, ACC_R,DT_B, ACC_W,DT_B);
                8'h93: set_ops2(CLS_ALU2, {1'b0, ALU_BIT},  ACC_R,DT_B, ACC_R,DT_B);
                8'h94: set_ops1(CLS_ALU1, {1'b0, ALU_CLR},  ACC_W,DT_B);
                8'h95: set_ops1(CLS_ALU1, {1'b0, ALU_TST},  ACC_R,DT_B);
                8'h96: set_ops1(CLS_ALU1, {1'b0, ALU_INC},  ACC_M,DT_B);
                8'h97: set_ops1(CLS_ALU1, {1'b0, ALU_DEC},  ACC_M,DT_B);
                8'h98: set_ops2(CLS_ALU2, {1'b0, ALU_CVT},  ACC_R,DT_B, ACC_W,DT_L); // CVTBL
                8'h99: set_ops2(CLS_ALU2, {1'b0, ALU_CVT},  ACC_R,DT_B, ACC_W,DT_W); // CVTBW
                8'h9A: set_ops2(CLS_ALU2, {1'b0, ALU_MOVZ}, ACC_R,DT_B, ACC_W,DT_L); // MOVZBL
                8'h9B: set_ops2(CLS_ALU2, {1'b0, ALU_MOVZ}, ACC_R,DT_B, ACC_W,DT_W); // MOVZBW
                8'h9C: set_ops3(CLS_SHIFT, {1'b0, ALU_ROTL}, ACC_R,DT_B, ACC_R,DT_L, ACC_W,DT_L); // ROTL
                8'h9D: set_ops4(CLS_LOOP, 6'd4, ACC_R,DT_B, ACC_R,DT_B, ACC_M,DT_B, ACC_BW,DT_W); // ACBB
                8'h9E: set_ops2(CLS_MOVA,  6'd0, ACC_A,DT_B, ACC_W,DT_L); // MOVAB
                8'h9F: set_ops1(CLS_PUSHA, 6'd0, ACC_A,DT_B);             // PUSHAB

                // Word operations (0xA0..0xBF)
                8'hA0: set_ops2(CLS_ALU2, {1'b0, ALU_ADD},  ACC_R,DT_W, ACC_M,DT_W);
                8'hA1: set_ops3(ALU_CLS3, {1'b0, ALU_ADD},  ACC_R,DT_W, ACC_R,DT_W, ACC_W,DT_W, 1'b1);
                8'hA2: set_ops2(CLS_ALU2, {1'b0, ALU_SUB},  ACC_R,DT_W, ACC_M,DT_W);
                8'hA3: set_ops3(ALU_CLS3, {1'b0, ALU_SUB},  ACC_R,DT_W, ACC_R,DT_W, ACC_W,DT_W, 1'b1);
                8'hA4: set_ops2(CLS_MUL_I, 6'd1, ACC_R,DT_W, ACC_M,DT_W);
                8'hA5: set_ops3(CLS_MUL_I, 6'd1, ACC_R,DT_W, ACC_R,DT_W, ACC_W,DT_W, 1'b1);
                8'hA6: set_ops2(CLS_DIV_I, 6'd1, ACC_R,DT_W, ACC_M,DT_W);
                8'hA7: set_ops3(CLS_DIV_I, 6'd1, ACC_R,DT_W, ACC_R,DT_W, ACC_W,DT_W, 1'b1);
                8'hA8: set_ops2(CLS_ALU2, {1'b0, ALU_BIS},  ACC_R,DT_W, ACC_M,DT_W);
                8'hA9: set_ops3(ALU_CLS3, {1'b0, ALU_BIS},  ACC_R,DT_W, ACC_R,DT_W, ACC_W,DT_W, 1'b1);
                8'hAA: set_ops2(CLS_ALU2, {1'b0, ALU_BIC},  ACC_R,DT_W, ACC_M,DT_W);
                8'hAB: set_ops3(ALU_CLS3, {1'b0, ALU_BIC},  ACC_R,DT_W, ACC_R,DT_W, ACC_W,DT_W, 1'b1);
                8'hAC: set_ops2(CLS_ALU2, {1'b0, ALU_XOR},  ACC_R,DT_W, ACC_M,DT_W);
                8'hAD: set_ops3(ALU_CLS3, {1'b0, ALU_XOR},  ACC_R,DT_W, ACC_R,DT_W, ACC_W,DT_W, 1'b1);
                8'hAE: set_ops2(CLS_ALU2, {1'b0, ALU_MNEG}, ACC_R,DT_W, ACC_W,DT_W);
                8'hAF: set_ops3(CLS_CASE, 6'd1, ACC_R,DT_W, ACC_R,DT_W, ACC_R,DT_W); // CASEW
                8'hB0: set_ops2(CLS_ALU2, {1'b0, ALU_MOV},  ACC_R,DT_W, ACC_W,DT_W);
                8'hB1: set_ops2(CLS_ALU2, {1'b0, ALU_CMP},  ACC_R,DT_W, ACC_R,DT_W);
                8'hB2: set_ops2(CLS_ALU2, {1'b0, ALU_MCOM}, ACC_R,DT_W, ACC_W,DT_W);
                8'hB3: set_ops2(CLS_ALU2, {1'b0, ALU_BIT},  ACC_R,DT_W, ACC_R,DT_W);
                8'hB4: set_ops1(CLS_ALU1, {1'b0, ALU_CLR},  ACC_W,DT_W);
                8'hB5: set_ops1(CLS_ALU1, {1'b0, ALU_TST},  ACC_R,DT_W);
                8'hB6: set_ops1(CLS_ALU1, {1'b0, ALU_INC},  ACC_M,DT_W);
                8'hB7: set_ops1(CLS_ALU1, {1'b0, ALU_DEC},  ACC_M,DT_W);
                8'hB8: set_ops1(CLS_SYS, 6'd9,  ACC_R,DT_W); // BISPSW
                8'hB9: set_ops1(CLS_SYS, 6'd10, ACC_R,DT_W); // BICPSW
                8'hBA: set_ops1(CLS_STACKR, 6'd1, ACC_R,DT_W); // POPR
                8'hBB: set_ops1(CLS_STACKR, 6'd0, ACC_R,DT_W); // PUSHR
                8'hBC: set_ops1(CLS_SYS, 6'd14, ACC_R,DT_W); // CHMK
                8'hBD: set_ops1(CLS_SYS, 6'd15, ACC_R,DT_W); // CHME
                8'hBE: set_ops1(CLS_SYS, 6'd16, ACC_R,DT_W); // CHMS
                8'hBF: set_ops1(CLS_SYS, 6'd17, ACC_R,DT_W); // CHMU

                // Longword operations (0xC0..0xDF)
                8'hC0: set_ops2(CLS_ALU2, {1'b0, ALU_ADD},  ACC_R,DT_L, ACC_M,DT_L);
                8'hC1: set_ops3(ALU_CLS3, {1'b0, ALU_ADD},  ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_L, 1'b1);
                8'hC2: set_ops2(CLS_ALU2, {1'b0, ALU_SUB},  ACC_R,DT_L, ACC_M,DT_L);
                8'hC3: set_ops3(ALU_CLS3, {1'b0, ALU_SUB},  ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_L, 1'b1);
                8'hC4: set_ops2(CLS_MUL_I, 6'd2, ACC_R,DT_L, ACC_M,DT_L);
                8'hC5: set_ops3(CLS_MUL_I, 6'd2, ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_L, 1'b1);
                8'hC6: set_ops2(CLS_DIV_I, 6'd2, ACC_R,DT_L, ACC_M,DT_L);
                8'hC7: set_ops3(CLS_DIV_I, 6'd2, ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_L, 1'b1);
                8'hC8: set_ops2(CLS_ALU2, {1'b0, ALU_BIS},  ACC_R,DT_L, ACC_M,DT_L);
                8'hC9: set_ops3(ALU_CLS3, {1'b0, ALU_BIS},  ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_L, 1'b1);
                8'hCA: set_ops2(CLS_ALU2, {1'b0, ALU_BIC},  ACC_R,DT_L, ACC_M,DT_L);
                8'hCB: set_ops3(ALU_CLS3, {1'b0, ALU_BIC},  ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_L, 1'b1);
                8'hCC: set_ops2(CLS_ALU2, {1'b0, ALU_XOR},  ACC_R,DT_L, ACC_M,DT_L);
                8'hCD: set_ops3(ALU_CLS3, {1'b0, ALU_XOR},  ACC_R,DT_L, ACC_R,DT_L, ACC_W,DT_L, 1'b1);
                8'hCE: set_ops2(CLS_ALU2, {1'b0, ALU_MNEG}, ACC_R,DT_L, ACC_W,DT_L);
                8'hCF: set_ops3(CLS_CASE, 6'd2, ACC_R,DT_L, ACC_R,DT_L, ACC_R,DT_L); // CASEL
                8'hD0: set_ops2(CLS_ALU2, {1'b0, ALU_MOV},  ACC_R,DT_L, ACC_W,DT_L);
                8'hD1: set_ops2(CLS_ALU2, {1'b0, ALU_CMP},  ACC_R,DT_L, ACC_R,DT_L);
                8'hD2: set_ops2(CLS_ALU2, {1'b0, ALU_MCOM}, ACC_R,DT_L, ACC_W,DT_L);
                8'hD3: set_ops2(CLS_ALU2, {1'b0, ALU_BIT},  ACC_R,DT_L, ACC_R,DT_L);
                8'hD4: set_ops1(CLS_ALU1, {1'b0, ALU_CLR},  ACC_W,DT_L);
                8'hD5: set_ops1(CLS_ALU1, {1'b0, ALU_TST},  ACC_R,DT_L);
                8'hD6: set_ops1(CLS_ALU1, {1'b0, ALU_INC},  ACC_M,DT_L);
                8'hD7: set_ops1(CLS_ALU1, {1'b0, ALU_DEC},  ACC_M,DT_L);
                8'hD8: set_ops2(CLS_ALU2, {1'b0, ALU_ADWC}, ACC_R,DT_L, ACC_M,DT_L);
                8'hD9: set_ops2(CLS_ALU2, {1'b0, ALU_SBWC}, ACC_R,DT_L, ACC_M,DT_L);
                8'hDA: set_ops2(CLS_SYS, 6'd12, ACC_R,DT_L, ACC_R,DT_L, 1'b1); // MTPR
                8'hDB: set_ops2(CLS_SYS, 6'd13, ACC_R,DT_L, ACC_W,DT_L, 1'b1); // MFPR
                8'hDC: set_ops1(CLS_SYS, 6'd11, ACC_W,DT_L); // MOVPSL
                8'hDD: set_ops1(CLS_PUSHL, 6'd0, ACC_R,DT_L); // PUSHL
                8'hDE: set_ops2(CLS_MOVA,  6'd0, ACC_A,DT_L, ACC_W,DT_L); // MOVAL
                8'hDF: set_ops1(CLS_PUSHA, 6'd0, ACC_A,DT_L); // PUSHAL

                // Bit branches & variable-length bit fields (0xE0..0xF7)
                8'hE0: set_ops3(CLS_BRANCH, 6'd17, ACC_R,DT_L, ACC_V,DT_B, ACC_BB,DT_B); // BBS
                8'hE1: set_ops3(CLS_BRANCH, 6'd18, ACC_R,DT_L, ACC_V,DT_B, ACC_BB,DT_B); // BBC
                8'hE2: set_ops3(CLS_BRANCH, 6'd19, ACC_R,DT_L, ACC_V,DT_B, ACC_BB,DT_B); // BBSS
                8'hE3: set_ops3(CLS_BRANCH, 6'd20, ACC_R,DT_L, ACC_V,DT_B, ACC_BB,DT_B); // BBCS
                8'hE4: set_ops3(CLS_BRANCH, 6'd21, ACC_R,DT_L, ACC_V,DT_B, ACC_BB,DT_B); // BBSC
                8'hE5: set_ops3(CLS_BRANCH, 6'd22, ACC_R,DT_L, ACC_V,DT_B, ACC_BB,DT_B); // BBCC
                8'hE6: set_ops3(CLS_BRANCH, 6'd23, ACC_R,DT_L, ACC_V,DT_B, ACC_BB,DT_B); // BBSSI
                8'hE7: set_ops3(CLS_BRANCH, 6'd24, ACC_R,DT_L, ACC_V,DT_B, ACC_BB,DT_B); // BBCCI
                8'hE8: set_ops2(CLS_BRANCH, 6'd15, ACC_R,DT_L, ACC_BB,DT_B); // BLBS
                8'hE9: set_ops2(CLS_BRANCH, 6'd16, ACC_R,DT_L, ACC_BB,DT_B); // BLBC
                8'hEA: set_ops4(CLS_BITF, {1'b0, ALU_FFS},   ACC_R,DT_L, ACC_R,DT_B, ACC_V,DT_B, ACC_W,DT_L); // FFS
                8'hEB: set_ops4(CLS_BITF, {1'b0, ALU_FFC},   ACC_R,DT_L, ACC_R,DT_B, ACC_V,DT_B, ACC_W,DT_L); // FFC
                8'hEC: set_ops4(CLS_BITF, {1'b0, ALU_CMPV},  ACC_R,DT_L, ACC_R,DT_B, ACC_V,DT_B, ACC_R,DT_L); // CMPV
                8'hED: set_ops4(CLS_BITF, {1'b0, ALU_CMPZV}, ACC_R,DT_L, ACC_R,DT_B, ACC_V,DT_B, ACC_R,DT_L); // CMPZV
                8'hEE: set_ops4(CLS_BITF, {1'b0, ALU_EXTV},  ACC_R,DT_L, ACC_R,DT_B, ACC_V,DT_B, ACC_W,DT_L); // EXTV
                8'hEF: set_ops4(CLS_BITF, {1'b0, ALU_EXTZV}, ACC_R,DT_L, ACC_R,DT_B, ACC_V,DT_B, ACC_W,DT_L); // EXTZV
                8'hF0: set_ops4(CLS_BITF, {1'b0, ALU_INSV},  ACC_R,DT_L, ACC_R,DT_L, ACC_R,DT_B, ACC_V,DT_B); // INSV
                8'hF1: set_ops4(CLS_LOOP, 6'd6, ACC_R,DT_L, ACC_R,DT_L, ACC_M,DT_L, ACC_BW,DT_W); // ACBL
                8'hF2: set_ops3(CLS_LOOP, 6'd0, ACC_R,DT_L, ACC_M,DT_L, ACC_BB,DT_B); // AOBLSS
                8'hF3: set_ops3(CLS_LOOP, 6'd1, ACC_R,DT_L, ACC_M,DT_L, ACC_BB,DT_B); // AOBLEQ
                8'hF4: set_ops2(CLS_LOOP, 6'd2, ACC_M,DT_L, ACC_BB,DT_B);             // SOBGEQ
                8'hF5: set_ops2(CLS_LOOP, 6'd3, ACC_M,DT_L, ACC_BB,DT_B);             // SOBGTR
                8'hF6: set_ops2(CLS_ALU2, {1'b0, ALU_CVT}, ACC_R,DT_L, ACC_W,DT_B);   // CVTLB
                8'hF7: set_ops2(CLS_ALU2, {1'b0, ALU_CVT}, ACC_R,DT_L, ACC_W,DT_W);   // CVTLW
                8'hFA: set_ops2(CLS_CALL, 6'd0, ACC_A,DT_B, ACC_A,DT_B);              // CALLG
                8'hFB: set_ops2(CLS_CALL, 6'd1, ACC_R,DT_L, ACC_A,DT_B);              // CALLS
                8'hFC: set_ops0(CLS_SYS, 6'd4);                                       // XFC
                default: begin
                    info.valid = 1'b0; info.op_class = CLS_RESERVED;
                end
            endcase
        end else begin
            // 0xFD two-byte opcode map
            case (opcode)
                8'h33: begin set_ops2(CLS_FPU, F_CVTFF, ACC_R,DT_G, ACC_W,DT_F); info.fp_fmt = 2'd0; end // CVTGF
                8'h40: begin set_ops2(CLS_FPU, F_ADD,   ACC_R,DT_G, ACC_M,DT_G); info.fp_fmt = 2'd2; end // ADDG2
                8'h41: begin set_ops3(CLS_FPU, F_ADD,   ACC_R,DT_G, ACC_R,DT_G, ACC_W,DT_G, 1'b1); info.fp_fmt = 2'd2; end // ADDG3
                8'h42: begin set_ops2(CLS_FPU, F_SUB,   ACC_R,DT_G, ACC_M,DT_G); info.fp_fmt = 2'd2; end // SUBG2
                8'h43: begin set_ops3(CLS_FPU, F_SUB,   ACC_R,DT_G, ACC_R,DT_G, ACC_W,DT_G, 1'b1); info.fp_fmt = 2'd2; end // SUBG3
                8'h44: begin set_ops2(CLS_FPU, F_MUL,   ACC_R,DT_G, ACC_M,DT_G); info.fp_fmt = 2'd2; end // MULG2
                8'h45: begin set_ops3(CLS_FPU, F_MUL,   ACC_R,DT_G, ACC_R,DT_G, ACC_W,DT_G, 1'b1); info.fp_fmt = 2'd2; end // MULG3
                8'h46: begin set_ops2(CLS_FPU, F_DIV,   ACC_R,DT_G, ACC_M,DT_G); info.fp_fmt = 2'd2; end // DIVG2
                8'h47: begin set_ops3(CLS_FPU, F_DIV,   ACC_R,DT_G, ACC_R,DT_G, ACC_W,DT_G, 1'b1); info.fp_fmt = 2'd2; end // DIVG3
                8'h48: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_G, ACC_W,DT_B); info.fp_fmt = 2'd2; end // CVTGB
                8'h49: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_G, ACC_W,DT_W); info.fp_fmt = 2'd2; end // CVTGW
                8'h4A: begin set_ops2(CLS_FPU, F_CVTFI,  ACC_R,DT_G, ACC_W,DT_L); info.fp_fmt = 2'd2; end // CVTGL
                8'h4B: begin set_ops2(CLS_FPU, F_CVTRFL, ACC_R,DT_G, ACC_W,DT_L); info.fp_fmt = 2'd2; end // CVTRGL
                8'h4C: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_B, ACC_W,DT_G); info.fp_fmt = 2'd2; end // CVTBG
                8'h4D: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_W, ACC_W,DT_G); info.fp_fmt = 2'd2; end // CVTWG
                8'h4E: begin set_ops2(CLS_FPU, F_CVTIF,  ACC_R,DT_L, ACC_W,DT_G); info.fp_fmt = 2'd2; end // CVTLG
                8'h4F: begin set_ops4(CLS_LOOP, 6'd9, ACC_R,DT_G, ACC_R,DT_G, ACC_M,DT_G, ACC_BW,DT_W); info.fp_fmt = 2'd2; end // ACBG
                8'h50: begin set_ops2(CLS_FPU, F_MOV,   ACC_R,DT_G, ACC_W,DT_G); info.fp_fmt = 2'd2; end // MOVG
                8'h51: begin set_ops2(CLS_FPU, F_CMP,   ACC_R,DT_G, ACC_R,DT_G); info.fp_fmt = 2'd2; end // CMPG
                8'h52: begin set_ops2(CLS_FPU, F_MNEG,  ACC_R,DT_G, ACC_W,DT_G); info.fp_fmt = 2'd2; end // MNEGG
                8'h53: begin set_ops1(CLS_FPU, F_TST,   ACC_R,DT_G); info.fp_fmt = 2'd2; end // TSTG
                8'h54: begin set_ops5(CLS_FPU, F_EMOD,  ACC_R,DT_G, ACC_R,DT_W, ACC_R,DT_G, ACC_W,DT_L, ACC_W,DT_G); info.fp_fmt = 2'd2; end // EMODG
                8'h55: begin set_ops3(CLS_POLY, 6'd2,   ACC_R,DT_G, ACC_R,DT_W, ACC_A,DT_B); info.fp_fmt = 2'd2; end // POLYG
                8'h99: begin set_ops2(CLS_FPU, F_CVTFF, ACC_R,DT_F, ACC_W,DT_G); info.fp_fmt = 2'd2; end // CVTFG

                // H_floating & octaword opcodes trap to SCB 0xC8 on CVAX 78034
                8'h32, 8'h56,
                8'h60, 8'h61, 8'h62, 8'h63, 8'h64, 8'h65, 8'h66, 8'h67,
                8'h68, 8'h69, 8'h6A, 8'h6B, 8'h6C, 8'h6D, 8'h6E, 8'h6F,
                8'h70, 8'h71, 8'h72, 8'h73, 8'h74, 8'h75, 8'h76,
                8'h7C, 8'h7D, 8'h7E, 8'h7F, 8'h98: begin
                    info.valid = 1'b1; info.is_emulated = 1'b1; info.op_class = CLS_EMULATED;
                end

                default: begin
                    info.valid = 1'b0; info.op_class = CLS_RESERVED;
                end
            endcase
        end
    end
endmodule
