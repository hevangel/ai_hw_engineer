// Shared SPARC V8 + Ross hyperSPARC (RT620 / RT625 CMTU) definitions.
// Included inside modules for Yosys 0.33 native SystemVerilog compatibility
// (no `import pkg::*;` required) and inside rt620_rt625_pkg.sv.

    // Implementation identity (PSR[31:24]) per Linux ross.h/cpu.c & NetBSD cpu.c
    localparam logic [3:0] HYPERSPARC_IMPL        = 4'h1; // Cypress / ROSS Technology
    localparam logic [3:0] HYPERSPARC_VER_DEFAULT = 4'hF; // RT620 (4'hE for RT625/RT626 variant)
    localparam logic [7:0] HYPERSPARC_MMU_IMPLVER = 8'h17; // RT625/RT626 SRMMU impl=1, ver=7

    // RT625/RT626 SRMMU register masks
    localparam logic [31:0] HS_CTPR_MASK = 32'hFFFF_FFC0;
    localparam logic [31:0] HS_CTXR_MASK = 32'h0000_FFFF; // 65,536 contexts
    localparam logic [31:0] HS_SFSR_MASK = 32'hFFFF_FFFF;
    localparam logic [31:0] HS_AFSR_MASK = 32'hFFFF_FFFF;
    localparam logic [31:0] HS_TRCR_MASK = 32'hFFFF_FFFF;

    // hyperSPARC MCR bit positions per Linux arch/sparc/include/asm/ross.h
    localparam int HS_MCR_ME  = 0;
    localparam int HS_MCR_NF  = 1;
    localparam int HS_MCR_CE  = 8;
    localparam int HS_MCR_CM  = 10;
    localparam int HS_MCR_MR  = 11;
    localparam int HS_MCR_CS  = 12;
    localparam int HS_MCR_C   = 13;
    localparam int HS_MCR_BM  = 14;
    localparam int HS_MCR_WBE = 19;
    localparam int HS_MCR_SE  = 20;
    localparam int HS_MCR_CWR = 21;

    // Instruction format op[31:30]
    localparam logic [1:0] OP_FMT2 = 2'b00;
    localparam logic [1:0] OP_CALL = 2'b01;
    localparam logic [1:0] OP_ALU  = 2'b10;
    localparam logic [1:0] OP_LDST = 2'b11;

    // Format 2 op2[24:22]
    localparam logic [2:0] OP2_UNIMP = 3'b000;
    localparam logic [2:0] OP2_BICC  = 3'b010;
    localparam logic [2:0] OP2_SETHI = 3'b100;
    localparam logic [2:0] OP2_FBFCC = 3'b110;
    localparam logic [2:0] OP2_CBCCC = 3'b111;

    // Format 3 ALU op3[24:19] (op == 2'b10)
    localparam logic [5:0] OP3_ADD      = 6'h00;
    localparam logic [5:0] OP3_AND      = 6'h01;
    localparam logic [5:0] OP3_OR       = 6'h02;
    localparam logic [5:0] OP3_XOR      = 6'h03;
    localparam logic [5:0] OP3_SUB      = 6'h04;
    localparam logic [5:0] OP3_ANDN     = 6'h05;
    localparam logic [5:0] OP3_ORN      = 6'h06;
    localparam logic [5:0] OP3_XNOR     = 6'h07;
    localparam logic [5:0] OP3_ADDX     = 6'h08;
    localparam logic [5:0] OP3_UMUL     = 6'h0A;
    localparam logic [5:0] OP3_SMUL     = 6'h0B;
    localparam logic [5:0] OP3_SUBX     = 6'h0C;
    localparam logic [5:0] OP3_UDIV     = 6'h0E;
    localparam logic [5:0] OP3_SDIV     = 6'h0F;

    localparam logic [5:0] OP3_ADDCC    = 6'h10;
    localparam logic [5:0] OP3_ANDCC    = 6'h11;
    localparam logic [5:0] OP3_ORCC     = 6'h12;
    localparam logic [5:0] OP3_XORCC    = 6'h13;
    localparam logic [5:0] OP3_SUBCC    = 6'h14;
    localparam logic [5:0] OP3_ANDNCC   = 6'h15;
    localparam logic [5:0] OP3_ORNCC    = 6'h16;
    localparam logic [5:0] OP3_XNORCC   = 6'h17;
    localparam logic [5:0] OP3_ADDXCC   = 6'h18;
    localparam logic [5:0] OP3_UMULCC   = 6'h1A;
    localparam logic [5:0] OP3_SMULCC   = 6'h1B;
    localparam logic [5:0] OP3_SUBXCC   = 6'h1C;
    localparam logic [5:0] OP3_UDIVCC   = 6'h1E;
    localparam logic [5:0] OP3_SDIVCC   = 6'h1F;

    localparam logic [5:0] OP3_TADDCC   = 6'h20;
    localparam logic [5:0] OP3_TSUBCC   = 6'h21;
    localparam logic [5:0] OP3_TADDCCTV = 6'h22;
    localparam logic [5:0] OP3_TSUBCCTV = 6'h23;
    localparam logic [5:0] OP3_MULSCC   = 6'h24;
    localparam logic [5:0] OP3_SLL      = 6'h25;
    localparam logic [5:0] OP3_SRL      = 6'h26;
    localparam logic [5:0] OP3_SRA      = 6'h27;

    localparam logic [5:0] OP3_RDASR    = 6'h28; // rs1==0 -> RDY, rs1==15 -> STBAR, rs1==31 -> RD %iccr
    localparam logic [5:0] OP3_RDPSR    = 6'h29;
    localparam logic [5:0] OP3_RDWIM    = 6'h2A;
    localparam logic [5:0] OP3_RDTBR    = 6'h2B;

    localparam logic [5:0] OP3_WRASR    = 6'h30; // rd==0 -> WRY, rd==31 -> WR %iccr
    localparam logic [5:0] OP3_WRPSR    = 6'h31;
    localparam logic [5:0] OP3_WRWIM    = 6'h32;
    localparam logic [5:0] OP3_WRTBR    = 6'h33;

    localparam logic [5:0] OP3_FPOP1    = 6'h34;
    localparam logic [5:0] OP3_FPOP2    = 6'h35;
    localparam logic [5:0] OP3_CPOP1    = 6'h36;
    localparam logic [5:0] OP3_CPOP2    = 6'h37;

    localparam logic [5:0] OP3_JMPL     = 6'h38;
    localparam logic [5:0] OP3_RETT     = 6'h39;
    localparam logic [5:0] OP3_TICC     = 6'h3A;
    localparam logic [5:0] OP3_FLUSH    = 6'h3B;
    localparam logic [5:0] OP3_SAVE     = 6'h3C;
    localparam logic [5:0] OP3_RESTORE  = 6'h3D;

    // Format 3 Load/Store op3[24:19] (op == 2'b11)
    localparam logic [5:0] OP3_LD       = 6'h00;
    localparam logic [5:0] OP3_LDUB     = 6'h01;
    localparam logic [5:0] OP3_LDUH     = 6'h02;
    localparam logic [5:0] OP3_LDD      = 6'h03;
    localparam logic [5:0] OP3_ST       = 6'h04;
    localparam logic [5:0] OP3_STB      = 6'h05;
    localparam logic [5:0] OP3_STH      = 6'h06;
    localparam logic [5:0] OP3_STD      = 6'h07;
    localparam logic [5:0] OP3_LDSB     = 6'h09;
    localparam logic [5:0] OP3_LDSH     = 6'h0A;
    localparam logic [5:0] OP3_LDSTUB   = 6'h0D;
    localparam logic [5:0] OP3_SWAP     = 6'h0F;

    localparam logic [5:0] OP3_LDA      = 6'h10;
    localparam logic [5:0] OP3_LDUBA    = 6'h11;
    localparam logic [5:0] OP3_LDUHA    = 6'h12;
    localparam logic [5:0] OP3_LDDA     = 6'h13;
    localparam logic [5:0] OP3_STA      = 6'h14;
    localparam logic [5:0] OP3_STBA     = 6'h15;
    localparam logic [5:0] OP3_STHA     = 6'h16;
    localparam logic [5:0] OP3_STDA     = 6'h17;
    localparam logic [5:0] OP3_LDSBA    = 6'h19;
    localparam logic [5:0] OP3_LDSHA    = 6'h1A;
    localparam logic [5:0] OP3_LDSTUBA  = 6'h1D;
    localparam logic [5:0] OP3_SWAPA    = 6'h1F;

    // Trap types (TBR.tt[7:0]) per SPARC V8 Manual Table 7-1
    localparam logic [7:0] TT_INST_ACCESS_EX = 8'h01;
    localparam logic [7:0] TT_ILLEGAL_INST   = 8'h02;
    localparam logic [7:0] TT_PRIV_INST      = 8'h03;
    localparam logic [7:0] TT_FP_DISABLED    = 8'h04;
    localparam logic [7:0] TT_WIN_OVERFLOW   = 8'h05;
    localparam logic [7:0] TT_WIN_UNDERFLOW  = 8'h06;
    localparam logic [7:0] TT_MEM_ALIGN      = 8'h07;
    localparam logic [7:0] TT_DATA_ACCESS_EX = 8'h09;
    localparam logic [7:0] TT_TAG_OVERFLOW   = 8'h0A;
    localparam logic [7:0] TT_CP_DISABLED    = 8'h24;
    localparam logic [7:0] TT_UNIMP_FLUSH    = 8'h25;
    localparam logic [7:0] TT_DIV_ZERO       = 8'h2A;

    // Address Space Identifiers (ASI) — Ross hyperSPARC RT625/RT626 CMTU
    localparam logic [7:0] ASI_M_FLUSH_PROBE  = 8'h03;
    localparam logic [7:0] ASI_M_MMUREGS      = 8'h04;
    localparam logic [7:0] ASI_USER_INST      = 8'h08;
    localparam logic [7:0] ASI_SUPER_INST     = 8'h09;
    localparam logic [7:0] ASI_USER_DATA      = 8'h0A;
    localparam logic [7:0] ASI_SUPER_DATA     = 8'h0B;
    localparam logic [7:0] ASI_M_BYPASS       = 8'h20;
    localparam logic [7:0] ASI_M_FLUSH_IWHOLE = 8'h31; // ASI_HICACHECLR

    // SRMMU fault types (SFSR.FT[2:0])
    localparam logic [2:0] SRMMU_FT_NONE   = 3'd0;
    localparam logic [2:0] SRMMU_FT_INVAL  = 3'd1;
    localparam logic [2:0] SRMMU_FT_PROT   = 3'd2;
    localparam logic [2:0] SRMMU_FT_PRIV   = 3'd3;
    localparam logic [2:0] SRMMU_FT_TRANS  = 3'd4;

    // Integer condition code evaluator (icc = {N, Z, V, C})
    function automatic logic eval_icc(input logic [3:0] cond, input logic [3:0] icc);
        logic n, z, v, c;
        begin
            n = icc[3];
            z = icc[2];
            v = icc[1];
            c = icc[0];
            case (cond)
                4'b0000: eval_icc = 1'b0;           // BN
                4'b0001: eval_icc = z;              // BE
                4'b0010: eval_icc = z | (n ^ v);    // BLE
                4'b0011: eval_icc = n ^ v;          // BL
                4'b0100: eval_icc = c | z;          // BLEU
                4'b0101: eval_icc = c;              // BCS
                4'b0110: eval_icc = n;              // BNEG
                4'b0111: eval_icc = v;              // BVS
                4'b1000: eval_icc = 1'b1;           // BA
                4'b1001: eval_icc = ~z;             // BNE
                4'b1010: eval_icc = ~(z | (n ^ v)); // BG
                4'b1011: eval_icc = ~(n ^ v);       // BGE
                4'b1100: eval_icc = ~(c | z);       // BGU
                4'b1101: eval_icc = ~c;             // BCC
                4'b1110: eval_icc = ~n;             // BPOS
                4'b1111: eval_icc = ~v;             // BVC
                default: eval_icc = 1'b0;
            endcase
        end
    endfunction

    // SPARC V8 Reference MMU Appendix H Table H-6 permission matrix
    function automatic logic [2:0] srmmu_check_perm(input logic [2:0] at, input logic [2:0] acc);
        begin
            case (at)
                3'd0: begin
                    case (acc)
                        3'd4:          srmmu_check_perm = SRMMU_FT_PROT;
                        3'd6, 3'd7:    srmmu_check_perm = SRMMU_FT_PRIV;
                        default:       srmmu_check_perm = SRMMU_FT_NONE;
                    endcase
                end
                3'd1: begin
                    case (acc)
                        3'd4:          srmmu_check_perm = SRMMU_FT_PROT;
                        default:       srmmu_check_perm = SRMMU_FT_NONE;
                    endcase
                end
                3'd2: begin
                    case (acc)
                        3'd2, 3'd3, 3'd4: srmmu_check_perm = SRMMU_FT_NONE;
                        3'd6, 3'd7:       srmmu_check_perm = SRMMU_FT_PRIV;
                        default:          srmmu_check_perm = SRMMU_FT_PROT;
                    endcase
                end
                3'd3: begin
                    case (acc)
                        3'd2, 3'd3, 3'd4, 3'd6, 3'd7: srmmu_check_perm = SRMMU_FT_NONE;
                        default:                      srmmu_check_perm = SRMMU_FT_PROT;
                    endcase
                end
                3'd4: begin
                    case (acc)
                        3'd1, 3'd3:    srmmu_check_perm = SRMMU_FT_NONE;
                        3'd6, 3'd7:    srmmu_check_perm = SRMMU_FT_PRIV;
                        default:       srmmu_check_perm = SRMMU_FT_PROT;
                    endcase
                end
                3'd5: begin
                    case (acc)
                        3'd1, 3'd3, 3'd5, 3'd7: srmmu_check_perm = SRMMU_FT_NONE;
                        default:                srmmu_check_perm = SRMMU_FT_PROT;
                    endcase
                end
                3'd6: begin
                    case (acc)
                        3'd3:          srmmu_check_perm = SRMMU_FT_NONE;
                        3'd6, 3'd7:    srmmu_check_perm = SRMMU_FT_PRIV;
                        default:       srmmu_check_perm = SRMMU_FT_PROT;
                    endcase
                end
                3'd7: begin
                    case (acc)
                        3'd3, 3'd7:    srmmu_check_perm = SRMMU_FT_NONE;
                        default:       srmmu_check_perm = SRMMU_FT_PROT;
                    endcase
                end
                default: srmmu_check_perm = SRMMU_FT_NONE;
            endcase
        end
    endfunction
