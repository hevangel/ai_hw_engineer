// Finds the microcode line of an instruction, and what kind of branch it is.
module p6_xlat
    import p6_pkg::*, p6_ucode_pkg::*;
(
    /* verilator lint_off UNUSEDSIGNAL */
    input  insn_t      x,
    input  sys_t       sys,
    /* verilator lint_on UNUSEDSIGNAL */
    output line_t      l,
    output logic [9:0] flt,                      // vector for L_FAULT
    output logic       br, direct,               // a branch; its target is known now
    output logic [4:0] fx,                       // x87: the operation of the arithmetic lines
    output fpa_t       fa,                       // ... and what happens to the stack
    output logic [31:0] fc,                      // ... a constant, as a single
    output btype_t     bt
);
    localparam logic [9:0] V_NOTYET = V_SYS;
    function automatic logic [9:0] sy(input logic [2:0] f, input logic [3:0] op);
        return V_SYS | {3'b0, f, op};
    endfunction
    logic m, z, two, w8, rep;
    logic [2:0] f;
    // The operation of an integer-operand opcode (DA and DE), as for D8
    task automatic rev_int(input logic [2:0] rg);
        case (rg)
            0: fx = FX_ADD;
            1: fx = FX_MUL;
            2, 3: fx = FX_COM;
            4, 5: fx = FX_SUB;
            default: fx = FX_DIV;
        endcase
    endtask
    always_comb begin
        m = x.mem; w8 = !x.op[0]; rep = x.rep != 0; z = x.imm[4:0] == 0;
        l = L_FAULT; flt = 6; br = 0; direct = 0; bt = BT_COND;
        fx = FX_ADD; fa = FA_NONE; fc = 0;
        f = x.op[7] ? x.rg : x.op[5:3];          // operation of an ALU opcode
        two = f == 2 || f == 3;                  // needs the carry: ADC, SBB, also RCL, RCR
        // Check the complete byte span, including prefixes, before decoding.
        if (x.la - sys.base[1] > sys.limit[1]) flt = 13;
        else if (x.pf) flt = 14;
        else if (x.nla - sys.base[1] - 32'd1 > sys.limit[1] ||
                 x.nla - sys.base[1] - 32'd1 < x.la - sys.base[1]) flt = 13;
        else if (!x.tb && ((x.op[7:3] == 5'b11011 && (sys.em || sys.ts)) ||
                           (x.op == 8'h9b && sys.mp && sys.ts))) flt = 7;
        else if (x.bad) flt = 13;
        else if (!x.tb && sys.efl[17] && sys.efl[13:12] != 3 && (!sys.vme || x.os) && x.op[7:1] == 7'h4e) flt = 13;
        else if (!x.tb) case (x.op) inside
            [8'h00:8'h3f], [8'h80:8'h83]: if (!x.op[7] && x.op[2:1] == 3) begin
                if (x.op[5] && x.op[0]) l = x.op[4] ? L_AAA : L_DAA;
                else if (x.op[5]) flt = V_NOTYET;
                else if (x.op[0]) begin l = L_POPSYS; flt = sy(x.op[5:3], SY_POPSR); end
                else l = L_PUSHSR;
            end else if (!x.op[7] && x.op[2]) l = two ? L_ADCA : L_ALUA;
            else if (!x.op[7] && x.op[1]) l = m ? (two ? L_ADC_M1 : L_ALU_M1) : two ? L_ADC1 : L_ALU1;
            else l = m ? (two ? L_ADC_M : f == 7 ? L_CMP_M : L_ALU_M) : two ? L_ADC0 : L_ALU0;
            [8'h40:8'h4f]: l = L_INCO;
            [8'h50:8'h57]: l = L_PUSH;
            [8'h58:8'h5f]: l = x.op[2:0] != 4 ? L_POP : !x.os && sys.ss32 ? L_POPSPX : L_POPSP;
            8'h60: l = L_PUSHA;
            // ASSUMPTION P13: a page fault in the middle leaves the registers
            // already read changed; ESP is not, so that POPA can be repeated
            8'h61: l = L_POPA;
            8'h62: if (m) begin l = L_SYSA; flt = V_BOUND; end
            8'h63: if (sys.pe && !sys.efl[17]) l = m ? L_ARPL_M : L_ARPL;
            [8'h6c:8'h6f]: begin
                l = L_SYS;
                flt = V_STRIO | {6'b0, 1'b1, x.op[1], !x.op[0] ? 2'd1 : x.os ? 2'd3 : 2'd2};
            end
            8'h68, 8'h6a: l = L_PUSHI;
            8'h69, 8'h6b: l = m ? L_IMULI_M : L_IMULI;
            [8'h70:8'h7f]: begin l = L_JCC; br = 1; direct = 1; end
            8'h84, 8'h85: l = m ? L_TEST_M : L_TEST;
            8'h86, 8'h87: l = m ? L_XCHG_M : L_XCHG;
            8'h88, 8'h89: l = m ? L_ST : L_MOVMR;
            8'h8a, 8'h8b: l = m ? L_LD : L_MOVRM;
            8'h8c: if (x.rg < 6) l = m ? L_MOVSEG_M : L_MOVSEG;
            8'h8e: if (x.rg < 6 && x.rg != 1) begin l = m ? L_SYSM : L_SYSR; flt = sy(x.rg, SY_MOVSR); end
            8'hc4, 8'hc5: if (m) begin l = L_FARLD; flt = sy(x.op[0] ? 3'd3 : 3'd0, SY_LSEG); end
            8'h9a: begin l = L_FARIMM; flt = sy(1, SY_CALLF); end
            8'hea: begin l = L_FARIMM; flt = sy(1, SY_JMPF); end
            8'hca, 8'hcb: begin l = L_RETF; flt = sy(1, SY_RETF); end
            8'h8d: if (m) l = x.os && !x.as ? L_LEAX : L_LEA;
            8'h8f: if (x.rg == 0) l = m ? L_POP_M : x.rm == 4 ? L_POPSPX : L_POP_R;
            8'h90, 8'hfc, 8'hfd: l = L_NOP;      // the decoder keeps the direction flag
            [8'h91:8'h97]: l = L_XCHGA;
            8'h98: l = x.os ? L_CWDE : L_CBW;
            8'h99: l = L_CDQ;
            8'h9c: l = L_PUSHF;
            8'h9d: begin l = L_POPF; flt = sy(SX_POPF, 0); end
            8'h9e: l = L_SAHF;
            8'h9f: l = L_LAHF;
            8'ha0, 8'ha1: l = L_LDA;
            8'ha2, 8'ha3: l = L_STA;
            8'ha4, 8'ha5: l = rep ? L_RMOVS : L_MOVS;
            8'ha6, 8'ha7: l = rep ? L_RCMPS : L_CMPS;
            8'haa, 8'hab: l = rep ? L_RSTOS : L_STOS;
            8'hac, 8'had: l = rep ? L_RLODS : L_LODS;
            8'hae, 8'haf: l = rep ? L_RSCAS : L_SCAS;
            8'ha8, 8'ha9: l = L_TESTA;
            [8'hb0:8'hb7]: l = L_MOVB;
            [8'hb8:8'hbf]: l = L_MOVV;
            8'hc0, 8'hc1, 8'hd0, 8'hd1: if (!x.op[4] && z) l = m ? (two ? L_RCZ_M : L_SHZ_M) : two ? L_RCZ : L_SHZ;
                else l = m ? (two ? L_RCI_M : L_SHI_M) : two ? L_RCI : L_SHI;
            8'hd2, 8'hd3: l = m ? (two ? L_RCC_M : L_SHC_M) : two ? L_RCC : L_SHC;
            8'hc2, 8'hc3: begin l = x.op[0] ? L_RET : L_RETI; br = 1; bt = BT_RET; end
            8'hc6, 8'hc7: if (x.rg == 0) l = m ? L_STI : L_MOVI;
            8'hc8: l = sys.ss32 ? L_ENTER : L_ENTER16;
            8'hc9: l = L_LEAVE;
            8'hcc: flt = V_SOFT | 10'd3;
            8'hcd: flt = V_SOFT | {2'b0, x.imm[7:0]};
            8'hce: begin l = L_SYS; flt = V_INTO; end
            8'hcf: begin l = L_SYS; flt = sy(0, SY_IRET); end
            8'hfa: begin l = L_SYS; flt = sy(0, SY_CLI); end
            8'hfb: begin l = L_SYS; flt = sy(0, SY_STI); end
            8'hd4: l = L_AAM;
            8'hd5: l = L_AAD;
            8'hd7: l = L_XLAT;
            8'he0: begin l = L_LOOPNE; br = 1; direct = 1; end
            8'he1: begin l = L_LOOPE; br = 1; direct = 1; end
            8'he2: begin l = L_LOOP; br = 1; direct = 1; end
            8'he3: begin l = L_JCXZ; br = 1; direct = 1; end
            [8'he4:8'he7], [8'hec:8'hef]: begin
                l = L_SYS;
                flt = V_IO | {6'b0, x.op[3], x.op[1], !x.op[0] ? 2'd1 : x.os ? 2'd3 : 2'd2};
            end
            8'he8: begin l = L_CALL; br = 1; direct = 1; bt = BT_CALL; end
            8'he9, 8'heb: begin l = L_JMP; br = 1; direct = 1; bt = BT_JUMP; end
            8'hf4: flt = V_HLT;
            8'hf5: l = L_CMC;
            8'hf8: l = L_CLC;
            8'hf9: l = L_STC;
            8'hf6, 8'hf7: case (x.rg)
                0, 1: l = m ? L_TEST_M : L_TEST;
                2: l = m ? L_NOT_M : L_NOT;
                3: l = m ? L_NEG_M : L_NEG;
                4, 5: l = w8 ? (m ? L_MUL8_M : L_MUL8) : m ? L_MUL_M : L_MUL;
                default: l = w8 ? (m ? L_DIV8_M : L_DIV8) : m ? L_DIV_M : L_DIV;
            endcase
            8'hfe, 8'hff: if (x.rg[2:1] == 0) l = m ? L_INC_M : L_INC;
            else if (!w8) case (x.rg)
                2: begin l = m ? L_CALL_M : x.rm == 4 ? L_CALL_SP : L_CALL_R; br = 1; bt = BT_CALL; end
                4: begin l = m ? L_JIND_M : L_JIND; br = 1; bt = BT_JUMP; end
                6: l = m ? L_PUSH_M : L_PUSH_R;
                7: ;
                default: if (m) begin l = L_FARLD; flt = sy(1, x.rg == 3 ? SY_CALLF : SY_JMPF); end
            endcase
            // x87 (V2). Not yet: 80-bit memory operands, integer operands of
            // the arithmetic, transcendentals, environment
            8'hd8, 8'hdc: begin
                logic rev, to_i;
                to_i = !x.mem && x.op[2];
                // FSUBR and FDIVR; with the destination ST(i) the encodings are exchanged
                rev = x.rg[2] && (x.rg[0] != to_i);
                case (x.rg)
                    0: fx = FX_ADD;
                    1: fx = FX_MUL;
                    2, 3: fx = FX_COM;
                    4, 5: fx = FX_SUB;
                    default: fx = FX_DIV;
                endcase
                if (x.rg == 2 || x.rg == 3) begin
                    l = x.mem ? (x.op[2] ? L_FCM64 : L_FCM32) : L_FCM;
                    if (x.rg == 3) fa = FA_POP;
                end else if (x.mem) l = x.op[2] ? (rev ? L_FAM64R : L_FAM64) : rev ? L_FAM32R : L_FAM32;
                else l = to_i ? (rev ? L_FARIR : L_FARI) : rev ? L_FARR : L_FAR;
            end
            8'hde: if (x.mem) begin              // integer operand of 16 bits
                    rev_int(x.rg);
                    if (x.rg == 2 || x.rg == 3) begin l = L_FICM16; if (x.rg == 3) fa = FA_POP; end
                    else l = x.rg[2] && x.rg[0] ? L_FIAM16R : L_FIAM16;
                end else if (x.rg == 3 && x.rm == 1) begin l = L_FCM; fx = FX_COM; fa = FA_POP2; end     // FCOMPP
                else if (x.rg != 2 && x.rg != 3) begin
                    fx = x.rg == 0 ? FX_ADD : x.rg == 1 ? FX_MUL : x.rg[2:1] == 2 ? FX_SUB : FX_DIV;
                    l = x.rg[2] && !x.rg[0] ? L_FARIR : L_FARI; fa = FA_POP;
                end
            8'hda: if (x.mem) begin              // integer operand of 32 bits
                    rev_int(x.rg);
                    if (x.rg == 2 || x.rg == 3) begin l = L_FICM32; if (x.rg == 3) fa = FA_POP; end
                    else l = x.rg[2] && x.rg[0] ? L_FIAM32R : L_FIAM32;
                end else if (x.rg == 5 && x.rm == 1) begin l = L_FCM; fx = FX_UCOM; fa = FA_POP2; end
                else if (x.rg < 4) begin         // FCMOVB, E, BE, U
                    l = L_FCMOV; fc = x.rg == 0 ? 32'd2 : x.rg == 1 ? 32'd4 : x.rg == 2 ? 32'd6 : 32'd10;
                end else flt = V_NOTYET;
            8'hd9: if (x.mem) case (x.rg)
                    0: begin l = L_FLD32; fa = FA_PUSH; end
                    2: l = L_FST32;
                    3: begin l = L_FST32; fa = FA_POP; end
                    4: begin l = L_SYSAS; flt = V_SYS | V_FENV | 10'h20; end           // FLDENV
                    5: begin l = L_SYSM; flt = sy(SX_FLDCW, 0); end
                    6: begin l = L_SYSAS; flt = V_SYS | V_FENV; end                     // FNSTENV
                    7: l = L_FSTCW;
                    default: flt = V_NOTYET;
                endcase else case (x.rg)
                    0: begin l = L_FLDR; fa = FA_PUSH; end
                    1: begin l = L_FNOP; fa = FA_XCH; end
                    default: case ({x.rg, x.rm}) inside
                        6'o20: l = L_FNOP;
                        6'o40: begin l = L_FUN; fx = FX_CHS; end
                        6'o41: begin l = L_FUN; fx = FX_ABS; end
                        6'o44: l = L_FTST;
                        6'o66: begin l = L_FNOP; fa = FA_DEC; end                                    // FDECSTP
                        6'o67: begin l = L_FNOP; fa = FA_INC; end                                    // FINCSTP
                        6'o45: l = L_FXAM;
                        6'o50: begin l = L_FLDC; fa = FA_PUSH; fc = 32'h3f800000; end                // FLD1
                        6'o56: begin l = L_FLDC; fa = FA_PUSH; end                                   // FLDZ
                        [6'o51:6'o55], [6'o60:6'o65], 6'o70, 6'o71, 6'o73, [6'o75:6'o77]: begin
                            l = L_SYS; flt = V_MATH | {5'b0, x.rg[1:0], x.rm};
                        end
                        6'o72: begin l = L_FUN; fx = FX_SQRT; end
                        6'o74: begin l = L_FUN; fx = FX_RND; end
                        default: flt = V_NOTYET;
                    endcase
                endcase
            8'hdd: if (x.mem) case (x.rg)
                    0: begin l = L_FLD64; fa = FA_PUSH; end
                    2: l = L_FST64;
                    3: begin l = L_FST64; fa = FA_POP; end
                    4: begin l = L_SYSAS; flt = V_SYS | V_FENV | 10'h30; end           // FRSTOR
                    6: begin l = L_SYSAS; flt = V_SYS | V_FENV | 10'h10; end           // FNSAVE
                    7: begin l = L_SYSAS; flt = sy(SX_FSTSWM, 0); end
                    default: flt = V_NOTYET;
                endcase else case (x.rg)
                    0: begin l = L_FNOP; fa = FA_FREE; end
                    2: l = L_FSTR;
                    3: begin l = L_FSTR; fa = FA_POP; end
                    4: begin l = L_FCM; fx = FX_UCOM; end
                    5: begin l = L_FCM; fx = FX_UCOM; fa = FA_POP; end
                    default: flt = V_NOTYET;
                endcase
            8'hdb: if (x.mem) case (x.rg)
                    0: begin l = L_FILD32; fa = FA_PUSH; end
                    2: l = L_FIST32;
                    3: begin l = L_FIST32; fa = FA_POP; end
                    5: begin l = L_FLD80; fa = FA_PUSH; end
                    7: begin l = L_FST80; fa = FA_POP; end
                    default: flt = V_NOTYET;
                endcase else if (x.rg < 4) begin // FCMOVNB, NE, NBE, NU
                    l = L_FCMOV; fc = x.rg == 0 ? 32'd3 : x.rg == 1 ? 32'd5 : x.rg == 2 ? 32'd7 : 32'd11;
                end else if (x.rg == 5) begin l = L_FCOMI; fx = FX_UCOMI; end
                else if (x.rg == 6) begin l = L_FCOMI; fx = FX_COMI; end
                else if (x.rg == 4 && x.rm == 2) begin l = L_SYS; flt = sy(SX_FNCLEX, 0); end
                else if (x.rg == 4 && x.rm == 3) begin l = L_SYS; flt = sy(SX_FNINIT, 0); end
                else flt = V_NOTYET;
            8'hdf: if (x.mem) case (x.rg)
                    0: begin l = L_FILD16; fa = FA_PUSH; end
                    2: l = L_FIST16;
                    3: begin l = L_FIST16; fa = FA_POP; end
                    4: begin l = L_FBLD; fa = FA_PUSH; end
                    6: begin l = L_FBST; fa = FA_POP; end
                    5: begin l = L_FILD64; fa = FA_PUSH; end
                    7: begin l = L_FIST64; fa = FA_POP; end
                    default: flt = V_NOTYET;
                endcase else if (x.rg == 4 && x.rm == 0) begin l = L_SYS; flt = sy(SX_FSTSW, 0); end
                else if (x.rg == 5) begin l = L_FCOMI; fx = FX_UCOMI; fa = FA_POP; end
                else if (x.rg == 6) begin l = L_FCOMI; fx = FX_COMI; fa = FA_POP; end
                else flt = V_NOTYET;
            8'h9b: l = L_FNOP;                   // FWAIT: checked by the reorder buffer
            8'hd6, 8'hf1: ;
            default: flt = V_NOTYET;
        endcase else case (x.op) inside
`ifdef PENTIUM_II
            8'h34, 8'h35: begin l = L_SYS; flt = V_SEP; end
            [8'h60:8'h6b], 8'h6e, 8'h6f, [8'h71:8'h77], 8'h7e, 8'h7f,
            [8'hd1:8'hd3], 8'hd5, 8'hd8, 8'hd9, [8'hdb:8'hdd], 8'hdf,
            8'he1, 8'he2, 8'he5, 8'he8, 8'he9, [8'heb:8'hed], 8'hef,
            [8'hf1:8'hf3], 8'hf5, [8'hf8:8'hfa], [8'hfc:8'hfe]: begin
                // ASSUMPTION: reject REP and operand-size overrides until verified on C0.
                if (sys.em || rep || x.os != sys.cs32 ||
                    (x.op inside {[8'h71:8'h73]} && (m || !(x.rg inside {2,4,6}) ||
                     (x.op == 8'h73 && x.rg == 4)))) flt = 6;
                else if (sys.ts) flt = 7;
                else begin
                    l = !m ? L_SYS : x.op inside {8'h7e, 8'h7f} ? L_MMX_ST : L_MMX_LD;
                    flt = V_MMX;
                end
            end
`endif
            8'ha2: begin l = L_SYS; flt = V_CPUID; end
            [8'h30:8'h33]: begin l = L_SYS; flt = V_WRMSR + 10'(x.op[1:0]); end
            8'h06: begin l = L_SYS; flt = sy(SX_CLTS, 0); end
            8'h08, 8'h09: begin l = L_SYS; flt = x.op[0] ? V_WBINVD : V_INVD; end
            [8'h18:8'h1f]: l = L_NOP;   // reserved NOPs, also the long NOP 1F
            8'h0b, 8'hff: ;
            // LLDT, LTR, LGDT, LIDT, INVLPG, MOV CR
            8'h00: if (x.rg <= 1) begin
                    l = x.mem ? L_SYSA : L_SYSD;
                    flt = (x.rg[0] ? V_STR : V_SLDT) | (x.mem ? 10'd8 : 10'd0);
                end else if (x.rg inside {3'd2, 3'd3}) begin l = x.mem ? L_SYSM : L_SYSR; flt = sy({2'b0, !x.rg[0]}, SY_LTR); end
                else if (x.rg inside {3'd4, 3'd5}) begin
                    l = x.mem ? L_SYSM : L_SYSR; flt = x.rg[0] ? V_VERW : V_VERR;
                end
            8'h02, 8'h03: begin
                l = x.mem ? L_SYSM : L_SYSR; flt = x.op[0] ? V_LSL : V_LAR;
            end
            8'h01: if (x.mem && x.rg <= 1) begin
                    l = L_SYSA; flt = x.rg[0] ? V_SIDT : V_SGDT;
                end else if (x.rg == 4) begin
                    l = x.mem ? L_SYSA : L_SYSD; flt = V_SMSW | (x.mem ? 10'd8 : 10'd0);
                end else if (x.rg == 6) begin
                    l = x.mem ? L_SYSM : L_SYSR; flt = V_LMSW;
                end else if (x.mem && x.rg inside {3'd2, 3'd3, 3'd7}) begin
                    l = L_SYSA; flt = sy(x.seg, x.rg == 2 ? SY_LGDT : x.rg == 3 ? SY_LIDT : SY_INVLPG);
                end else flt = V_NOTYET;
            8'ha0, 8'ha8: l = L_PUSHSR;
            8'ha1, 8'ha9: begin l = L_POPSYS; flt = sy(x.op[5:3], SY_POPSR); end
            8'hb2, 8'hb4, 8'hb5: if (x.mem) begin l = L_FARLD; flt = sy(x.op[2:0], SY_LSEG); end
            8'h21: if (!x.mem) begin l = L_SYSD; flt = V_FROM_DR | 10'(x.rg); end
            8'h23: if (!x.mem) begin l = L_SYSR; flt = V_TO_DR | 10'(x.rg); end
            8'h20: if (!x.mem) begin l = L_SYSD; flt = sy(x.rg, SY_MOVFCR); end
            8'h22: if (!x.mem) begin l = L_SYSR; flt = sy(x.rg, SY_MOVTCR); end
            [8'h40:8'h4f]: l = m ? L_CMOV_M : L_CMOV;
            [8'h80:8'h8f]: begin l = L_JCC; br = 1; direct = 1; end
            [8'h90:8'h9f]: l = m ? L_SET_M : L_SET;
            8'ha3, 8'hab, 8'hb3, 8'hbb: l = !m ? L_BT : x.op[4:3] == 0 ? (x.os ? L_BT32 : L_BT16) : x.os ? L_BT32W : L_BT16W;
            8'hba: if (x.rg[2]) l = !m ? L_BTI : x.rg[1:0] == 0 ? L_BTI_M : L_BTIW_M;
            8'ha4: l = m ? (z ? L_SHLDZ_M : L_SHLDI_M) : z ? L_SHLDZ : L_SHLDI;
            8'hac: l = m ? (z ? L_SHRDZ_M : L_SHRDI_M) : z ? L_SHRDZ : L_SHRDI;
            8'ha5: l = m ? L_SHLDC_M : L_SHLDC;
            8'had: l = m ? L_SHRDC_M : L_SHRDC;
            8'haf: l = m ? L_IMUL_M : L_IMUL;
            8'hb0, 8'hb1: l = m ? L_CX_M : x.rm == 0 ? L_CXA : L_CX;
            8'hb6, 8'hb7: l = m ? L_ZXM : L_ZXR;
            8'hbe, 8'hbf: l = m ? L_SXM : x.op[0] ? L_SX16 : L_SX8;
            8'hbc, 8'hbd: l = m ? L_BSF_M : L_BSF;
            8'hc0, 8'hc1: l = m ? L_XADD_M : L_XADD;
            8'hc7: if (x.rg == 1 && m) l = L_CX8;
            [8'hc8:8'hcf]: l = L_BSWAP;
            default: flt = V_NOTYET;
        endcase
        // V3 7.1.2.2. Check the decoded form so register destinations,
        // BT without modification, and comparisons cannot acquire LOCK#.
        // Preserve earlier length, segment and instruction-fetch faults.
        if (x.lock && !(l inside {L_ALU_M, L_ADC_M, L_INC_M, L_NOT_M, L_NEG_M,
                L_XCHG_M, L_XADD_M, L_CX_M, L_CX8, L_BT16W, L_BT32W, L_BTIW_M}) &&
                !(l == L_FAULT && flt inside {10'd13,10'd14})) begin
            l = L_FAULT; flt = 6; br = 0; direct = 0; fa = FA_NONE;
        end
    end
endmodule
