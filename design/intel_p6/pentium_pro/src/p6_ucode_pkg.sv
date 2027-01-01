// Microcode words. A word is a micro-op with symbols where the instruction
// decides: "the r/m register", "the operand size", "the displacement".
// p6_xlat finds the line of an instruction, p6_urom holds the lines, and
// p6_fill puts the values in place of the symbols.
package p6_ucode_pkg;
    import p6_pkg::*;

    // Registers: 0-7 fixed, 8-13 temporaries T0-T5, then symbols
    typedef enum logic [4:0] {
        EAX = 0, ECX = 1, EDX = 2, EBX = 3, ESP = 4, EBP = 5, ESI = 6, EDI = 7,
        T0 = 8, T1 = 9, T2 = 10, T3 = 11, T4 = 12, T5 = 13,
        NO = 16, RM, RG, RO,                     // ModRM fields; bits 2-0 of the opcode
        AH, BASE, IDX,
        GI,                                      // register RG, or the immediate in opcodes 80-83, F6 and F7
        ST0, STI, STN, FT0, FT1                  // x87: top of stack, ST(rm), the slot a push fills, temporaries
    } rs_t;
    // Sizes: fixed, or W by opcode bit 0, V word or dword, S stack, A address, B = opcode bit 0 of MOVZX
    typedef enum logic [3:0] {Z0, Z1, Z2, Z3, ZW, ZV, ZS, ZA, ZB} zs_t;
    typedef struct packed {rs_t r; zs_t z;} os_t;
    // What is added to the operation code
    typedef enum logic [3:0] {
        O_, O_ALU, O_INC, O_SH, O_CC, O_BT, O_SC, O_V, O_RG0, O_OP0, O_OP3, O_REP, O_FX
    } ox_t;
    typedef enum logic [4:0] {
        N_K, N_KV,                               // constant, also times the operand size
        N_IM, N_SH, N_CC, N_FLT, N_DISP, N_TGT, N_IND, N_NIP, N_SEL,
        // From here on only in lines of more than one micro-op
        N_STEP, N_EFL, N_OFF, N_RET, N_BT, N_FFFF, N_IT, N_IT1, N_ENT, N_SELO, N_DISPS, N_SELI, N_FCW, N_FC, N_DISP8
    } ns_t;
    typedef enum logic [2:0] {F_0, F_C, F_O, F_A, F_CC, F_SH, F_FC} fs_t;   // F_0 to F_A are the flag groups themselves
    typedef enum logic [2:0] {M_, M_EA, M_SS, M_ES, M_X} ms_t;        // the operand; [a] in SS, ES, the instruction's segment

    typedef struct packed {
        port_t             port;
        logic [6:0]        op;                   // memory: bits 3-0 size symbol, bit 4 sign extension
        ox_t               ox;
        os_t               d, a, b;
        logic              bimm;
        ns_t               n;
        logic signed [5:0] k;
        logic [1:0]        fw;
        fs_t               fr;
        ms_t               m;
        logic              br;
        logic              z;                    // XOR and SUB of a register with itself
    } uw_t;

    typedef enum logic [1:0] {
        S_END,                                   // the instruction ends here
        S_NEXT,                                  // goes on at `next`
        S_LOOP,                                  // one pass of a repeated string instruction ends
        S_ENTER                                  // ENTER chooses by its level
    } seq_t;

    // Lines. The first 64 have a single micro-op, and D1 and D2 know only those
    typedef enum logic [7:0] {
        L_FAULT, L_NOP, L_ALU0, L_ALU1, L_ALUA, L_TEST, L_TESTA, L_INCO, L_INC, L_IMULI, L_IMUL, L_JCC, L_JMP, L_JCXZ, L_JIND,
        L_MOVMR, L_MOVRM, L_LD, L_LDA, L_MOVB, L_MOVV, L_MOVI, L_LEA, L_CBW, L_CWDE, L_CDQ, L_SAHF, L_LAHF, L_XLAT,
        L_DAA, L_AAA, L_CMC, L_CLC, L_STC, L_NOT, L_NEG, L_MUL8, L_SHI, L_SHC, L_SHZ, L_SET, L_BT, L_BTI, L_ZXM, L_ZXR, L_SXM, L_SX8, L_SX16, L_BSWAP, L_ARPL, L_SYS, L_SYSD, L_MOVSEG,

        L_ALU_M1 = 64, L_ALU_M, L_CMP_M, L_ADC0, L_ADC1, L_ADCA, L_ADC_M1, L_ADC_M, L_SDW, L_SDV,
        L_TEST_M, L_INC_M, L_NOT_M, L_NEG_M, L_IMULI_M, L_IMUL_M,
        L_PUSH, L_PUSHI, L_PUSH_R, L_PUSH_M, L_POP, L_POPSP, L_POPSPX, L_POP_R, L_POP_M,
        L_PUSHA, L_PUSHA2, L_PUSHA3, L_PUSHA4, L_PUSHA5, L_POPA, L_POPA2,
        L_XCHG, L_XCHG_M, L_XCHGA, L_ST, L_STA, L_STI, L_LEAX, L_PUSHF,
        L_MOVS, L_CMPS, L_ADDI, L_STOS, L_LODS, L_SCAS,
        L_RMOVS, L_RMOVS2, L_RCMPS, L_RCMPS2, L_RSTOS, L_RSTOS2, L_RLODS, L_RSCAS, L_RSCAS2,
        L_RCI, L_RCC, L_RCZ, L_SHI_M, L_SHC_M, L_SHZ_M, L_RCI_M, L_RCC_M, L_RCZ_M,
        L_RET, L_RETI, L_ENTER, L_ENTER16, L_ENTER_L, L_ENTER_F, L_ENTER_0, L_LEAVE, L_AAM, L_AAD,
        L_LOOPNE, L_LOOPE, L_LOOP, L_CALL, L_CALL_R, L_CALL_SP, L_CALL_M, L_CALL2, L_JIND_M,
        L_MUL8_M, L_MUL, L_MUL_M, L_DIV8, L_DIV8_M, L_DIV, L_DIV_M, L_DIV_M2,
        L_CMOV, L_CMOV_M, L_SET_M, L_BT32, L_BT16, L_BTR, L_BTW, L_BT32W, L_BT16W, L_BTI_M, L_BTIW_M,
        L_SHLDI, L_SHLDC, L_SHLDZ, L_SHRDI, L_SHRDC, L_SHRDZ, L_SHLDI_M, L_SHLDC_M, L_SHLDZ_M, L_SHRDI_M, L_SHRDC_M, L_SHRDZ_M,
        L_CX, L_CXA, L_CX2, L_CXA2, L_CX_M, L_CX_M2, L_BSF, L_BSF_M, L_XADD, L_XADD_M, L_XADD_M2, L_CX8, L_CX8B, L_CX8C, L_CX8D,
        L_SYSR, L_SYSA, L_SYSM, L_MOVSEG_M, L_PUSHSR, L_POPSYS, L_POPF, L_FARLD, L_FARIMM, L_RETF,
        // x87: register arithmetic (to ST0 or to ST(i), R: operands exchanged), with memory, compare, loads, stores
        L_FAR, L_FARR, L_FARI, L_FARIR, L_FAM32, L_FAM32R, L_FAM64, L_FAM64R, L_FCM, L_FCM32, L_FCM64,
        L_FLD32, L_FLD64, L_FILD16, L_FILD32, L_FILD64, L_FLDR, L_FLDC, L_FST32, L_FST64, L_FIST16, L_FIST32, L_FIST64,
        L_FSTR, L_FUN, L_FNOP, L_FSTCW,
        // ... FCOMI, FCMOV, FTST, integer operands, 80-bit operands, the status word to memory
        L_FCOMI, L_FCMOV, L_FTST, L_FXAM, L_FIAM16, L_FIAM16R, L_FIAM32, L_FIAM32R, L_FICM16, L_FICM32, L_FLD80, L_FST80, L_FST80B, L_FBLD, L_FBST, L_SYSAS, L_ARPL_M
`ifdef PENTIUM_II
        , L_MMX_LD, L_MMX_ST
`endif
    } line_t;
endpackage
