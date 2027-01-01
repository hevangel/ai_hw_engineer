// MECTL: the entry point into the microcode for an instruction of the vector path, in the clock of ALIGN1.
//
// Bit 8 separates instructions with a memory operand, and string instructions with a repeat prefix, from the others,
// so that the microcode need not test for them. The numbers are ours; AMD's are not published.
module k7_mectl
    import k7_pkg::*;
(
    input  insn_t      in,
    output logic [8:0] entry
);
    typedef enum logic [7:0] {
        V_AAA, V_AAD, V_AAM, V_AAS, V_DAA, V_DAS, V_ARPL, V_BOUND, V_CALLN, V_CALLF, V_CLD, V_CLI, V_STD, V_STI, V_CMPS,
        V_LODS, V_MOVS, V_SCAS, V_STOS, V_INS, V_OUTS, V_ENTER, V_LEAVE, V_IMUL3, V_IN, V_INDX, V_OUT, V_OUTDX, V_JCXZ,
        V_LOOP, V_LOOPE, V_LOOPNE, V_JMPF, V_LAHF, V_SAHF, V_LFP, V_LEA16, V_MOVFSR, V_MOVTSR, V_POPR, V_POPM, V_POPS,
        V_POPA, V_POPF, V_PUSHS, V_PUSHA, V_PUSHF, V_RETN, V_RETNI, V_RETF, V_RETFI, V_XCHG, V_XCHGA, V_XLAT, V_HLT,
        V_INT3, V_INT, V_INTO, V_IRET, V_INT1, V_BSF, V_BSR, V_BT, V_BTS, V_BTR, V_BTC, V_CLTS, V_CMPXCHG, V_CMPXCHG8B,
        V_CPUID, V_IMUL2, V_INVD, V_WBINVD, V_LAR, V_LSL, V_MOVFCR, V_MOVFDR, V_MOVTCR, V_MOVTDR, V_RDMSR, V_WRMSR,
        V_RDPMC, V_RDTSC, V_SHLD, V_SHRD, V_SYSCALL, V_SYSRET, V_SYSENTER, V_SYSEXIT, V_XADD, V_RSM, V_MOVDT, V_MOVDF,
        V_MASKMOVQ, V_PEXTRW, V_PINSRW, V_PMOVMSKB, V_SFENCE, V_SLDT, V_STR, V_LLDT, V_LTR, V_VERR, V_VERW, V_SGDT,
        V_SIDT, V_LGDT, V_LIDT, V_SMSW, V_LMSW, V_INVLPG, V_BTSI, V_BTRI, V_BTCI, V_CALLR, V_CALLFM, V_JMPFM, V_PUSHM,
        V_MUL, V_IMUL, V_DIV, V_IDIV, V_RCL, V_RCR, V_FCMOV, V_FCOMI, V_FUCOMI, V_FIARITH, V_FCLEX, V_FINIT, V_FSTSWA,
        V_FLDENV, V_FLDCW, V_FSTENV, V_FSTCW, V_FLD80, V_FSTP80, V_FRSTOR, V_FSAVE, V_FSTSWM, V_FBLD, V_FBSTP, V_FXAM,
        V_F2XM1, V_FYL2X, V_FPTAN, V_FPATAN, V_FXTRACT, V_FYL2XP1, V_FSINCOS, V_FRNDINT, V_FSCALE, V_FSIN, V_FCOS
    } entry_t;

    logic [16:0][7:0] w;
    logic [7:0]       op, m;
    logic             two, rep, reg_form;
    entry_t           n;
    always_comb begin
        w   = 136'(in.b) >> {in.npfx, 3'd0};
        two = w[0] == 8'h0f;
        op  = two ? w[1] : w[0];
        m   = operand(two, op, two ? w[2] : w[1]);
        reg_form = m[7:6] == 2'b11;
        rep = 1'b0;
        for (int i = 0; i < 15; i++) if (4'(i) < in.npfx && in.b[i][7:1] == 7'h79) rep = 1'b1;
        n = V_AAA;
        if (two)
            case (op) inside
                8'hbc: n = V_BSF;
                8'hbd: n = V_BSR;
                8'ha3: n = V_BT;
                8'hab: n = V_BTS;
                8'hb3: n = V_BTR;
                8'hbb: n = V_BTC;
                8'h06: n = V_CLTS;
                8'hb0, 8'hb1: n = V_CMPXCHG;
                8'hc7: n = V_CMPXCHG8B;
                8'ha2: n = V_CPUID;
                8'haf: n = V_IMUL2;
                8'h08: n = V_INVD;
                8'h09: n = V_WBINVD;
                8'h02: n = V_LAR;
                8'h03: n = V_LSL;
                8'hb2, 8'hb4, 8'hb5: n = V_LFP;
                8'h20: n = V_MOVFCR;
                8'h21: n = V_MOVFDR;
                8'h22: n = V_MOVTCR;
                8'h23: n = V_MOVTDR;
                8'ha1, 8'ha9: n = V_POPS;
                8'ha0, 8'ha8: n = V_PUSHS;
                8'h32: n = V_RDMSR;
                8'h30: n = V_WRMSR;
                8'h33: n = V_RDPMC;
                8'h31: n = V_RDTSC;
                8'ha4, 8'ha5: n = V_SHLD;
                8'hac, 8'had: n = V_SHRD;
                8'h05: n = V_SYSCALL;
                8'h07: n = V_SYSRET;
                8'h34: n = V_SYSENTER;
                8'h35: n = V_SYSEXIT;
                8'hc0, 8'hc1: n = V_XADD;
                8'haa: n = V_RSM;
                8'h6e: n = V_MOVDT;
                8'h7e: n = V_MOVDF;
                8'hf7: n = V_MASKMOVQ;
                8'hc5: n = V_PEXTRW;
                8'hc4: n = V_PINSRW;
                8'hd7: n = V_PMOVMSKB;
                8'hae: n = V_SFENCE;
                8'h00: case (m[5:3])
                    3'd0: n = V_SLDT;
                    3'd1: n = V_STR;
                    3'd2: n = V_LLDT;
                    3'd3: n = V_LTR;
                    3'd4: n = V_VERR;
                    3'd5: n = V_VERW;
                    default: ;
                endcase
                8'h01: case (m[5:3])
                    3'd0: n = V_SGDT;
                    3'd1: n = V_SIDT;
                    3'd2: n = V_LGDT;
                    3'd3: n = V_LIDT;
                    3'd4: n = V_SMSW;
                    3'd6: n = V_LMSW;
                    3'd7: n = V_INVLPG;
                    default: ;
                endcase
                8'hba: case (m[5:3])
                    3'd5: n = V_BTSI;
                    3'd6: n = V_BTRI;
                    3'd7: n = V_BTCI;
                    default: ;
                endcase
                default: ;
            endcase
        else
            case (op) inside
                8'h37: n = V_AAA;
                8'hd5: n = V_AAD;
                8'hd4: n = V_AAM;
                8'h3f: n = V_AAS;
                8'h27: n = V_DAA;
                8'h2f: n = V_DAS;
                8'h63: n = V_ARPL;
                8'h62: n = V_BOUND;
                8'he8: n = V_CALLN;
                8'h9a: n = V_CALLF;
                8'hfc: n = V_CLD;
                8'hfa: n = V_CLI;
                8'hfd: n = V_STD;
                8'hfb: n = V_STI;
                8'ha6, 8'ha7: n = V_CMPS;
                8'hac, 8'had: n = V_LODS;
                8'ha4, 8'ha5: n = V_MOVS;
                8'hae, 8'haf: n = V_SCAS;
                8'haa, 8'hab: n = V_STOS;
                8'h6c, 8'h6d: n = V_INS;
                8'h6e, 8'h6f: n = V_OUTS;
                8'hc8: n = V_ENTER;
                8'hc9: n = V_LEAVE;
                8'h69, 8'h6b: n = V_IMUL3;
                8'he4, 8'he5: n = V_IN;
                8'hec, 8'hed: n = V_INDX;
                8'he6, 8'he7: n = V_OUT;
                8'hee, 8'hef: n = V_OUTDX;
                8'he3: n = V_JCXZ;
                8'he2: n = V_LOOP;
                8'he1: n = V_LOOPE;
                8'he0: n = V_LOOPNE;
                8'hea: n = V_JMPF;
                8'h9f: n = V_LAHF;
                8'h9e: n = V_SAHF;
                8'hc4, 8'hc5: n = V_LFP;
                8'h8d: n = V_LEA16;
                8'h8c: n = V_MOVFSR;
                8'h8e: n = V_MOVTSR;
                [8'h58:8'h5f]: n = V_POPR;
                8'h8f: n = V_POPM;
                8'h07, 8'h17, 8'h1f: n = V_POPS;
                8'h61: n = V_POPA;
                8'h9d: n = V_POPF;
                8'h06, 8'h0e, 8'h16, 8'h1e: n = V_PUSHS;
                8'h60: n = V_PUSHA;
                8'h9c: n = V_PUSHF;
                8'hc3: n = V_RETN;
                8'hc2: n = V_RETNI;
                8'hcb: n = V_RETF;
                8'hca: n = V_RETFI;
                8'h86, 8'h87: n = V_XCHG;
                [8'h91:8'h97]: n = V_XCHGA;
                8'hd7: n = V_XLAT;
                8'hf4: n = V_HLT;
                8'hcc: n = V_INT3;
                8'hcd: n = V_INT;
                8'hce: n = V_INTO;
                8'hcf: n = V_IRET;
                8'hf1: n = V_INT1;
                8'hff: case (m[5:3])
                    3'd2: n = V_CALLR;
                    3'd3: n = V_CALLFM;
                    3'd5: n = V_JMPFM;
                    3'd6: n = V_PUSHM;
                    default: ;
                endcase
                8'hf6, 8'hf7: case (m[5:3])
                    3'd4: n = V_MUL;
                    3'd5: n = V_IMUL;
                    3'd6: n = V_DIV;
                    3'd7: n = V_IDIV;
                    default: ;
                endcase
                8'hc0, 8'hc1, 8'hd2, 8'hd3: case (m[5:3])
                    3'd2: n = V_RCL;
                    3'd3: n = V_RCR;
                    default: ;
                endcase
                8'hda: n = reg_form ? V_FCMOV : V_FIARITH;
                8'hde: n = V_FIARITH;
                8'hd9: if (reg_form) case (m)
                        8'he5: n = V_FXAM;
                        8'hf0: n = V_F2XM1;
                        8'hf1: n = V_FYL2X;
                        8'hf2: n = V_FPTAN;
                        8'hf3: n = V_FPATAN;
                        8'hf4: n = V_FXTRACT;
                        8'hf9: n = V_FYL2XP1;
                        8'hfb: n = V_FSINCOS;
                        8'hfc: n = V_FRNDINT;
                        8'hfd: n = V_FSCALE;
                        8'hfe: n = V_FSIN;
                        8'hff: n = V_FCOS;
                        default: ;
                    endcase else case (m[5:3])
                        3'd4: n = V_FLDENV;
                        3'd5: n = V_FLDCW;
                        3'd6: n = V_FSTENV;
                        3'd7: n = V_FSTCW;
                        default: ;
                    endcase
                8'hdb: if (reg_form) n = !m[5] ? V_FCMOV : m == 8'he2 ? V_FCLEX : m == 8'he3 ? V_FINIT : m[4] ? V_FCOMI : V_FUCOMI;
                    else case (m[5:3])
                        3'd5: n = V_FLD80;
                        3'd7: n = V_FSTP80;
                        default: ;
                    endcase
                8'hdd: case (m[5:3])
                        3'd4: n = V_FRSTOR;
                        3'd6: n = V_FSAVE;
                        3'd7: n = V_FSTSWM;
                        default: ;
                    endcase
                8'hdf: if (reg_form) n = m == 8'he0 ? V_FSTSWA : m[4] ? V_FCOMI : V_FUCOMI; else case (m[5:3])
                        3'd4: n = V_FBLD;
                        3'd6: n = V_FBSTP;
                        default: ;
                    endcase
                default: ;
            endcase
        entry[7:0] = n;
        entry[8]   = n inside {V_CMPS, V_LODS, V_MOVS, V_SCAS, V_STOS, V_INS, V_OUTS} ? rep : has_modrm(two, op) && !reg_form;
    end
endmodule
