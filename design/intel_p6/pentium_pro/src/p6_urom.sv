// The microcode: lines of up to N micro-ops. D1 and D2 have N = 1 and only
// the first 64 lines. Micro-op counts follow OPT appendix C and the FOG
// tables. ASSUMPTION P6: Intel did not publish the microcode; this one is new.
//
// Rules: a store's address is checked before the instruction changes a
// register or a flag. A branch is the last micro-op, except the exits of
// repeated string instructions.
/* verilator lint_off SIMILARNAME */
module p6_urom
    import p6_pkg::*, p6_ucode_pkg::*;
#(parameter int N = 4) (
    input  line_t       l,
    output uw_t [N-1:0] w,
    output logic [2:0]  n,                       // micro-ops in this line
    output seq_t        seq,
    output line_t       next
);
    // Operation, operands. The size of d is also the operation size without a destination
    function automatic uw_t A(input port_t p, input xop_t op, input ox_t ox, input os_t d, a, b, input logic [1:0] fw = 0, input fs_t fr = F_0);
        uw_t t;
        t = '0; t.port = p; t.op = op; t.ox = ox; t.d = d; t.a = a; t.b = b; t.fw = fw; t.fr = fr;
        return t;
    endfunction
    function automatic uw_t I(input port_t p, input xop_t op, input ox_t ox, input os_t d, a, input ns_t im, input logic signed [5:0] k = 0,
                              input logic [1:0] fw = 0, input fs_t fr = F_0);
        uw_t t;
        t = A(p, op, ox, d, a, '{NO, Z0}, fw, fr); t.bimm = 1; t.n = im; t.k = k;
        return t;
    endfunction
    function automatic uw_t MOV(input os_t d, b);
        return A(P_01, X_MOV, O_, d, '{NO, Z0}, b);
    endfunction
    // Selection by a condition; a carries the flags
    function automatic uw_t SEL(input os_t d, a, b, input ns_t im, input logic signed [5:0] k);
        uw_t t;
        t = A(P_01, X_CMOV, O_, d, a, b); t.n = im; t.k = k;
        return t;
    endfunction
    // The memory operand, and [a + k * operand size]
    function automatic uw_t EA(input port_t p, input os_t d, input zs_t z, input ns_t im = N_DISP);
        uw_t t;
        t = A(p, X_ADD, O_, d, '{BASE, Z0}, '{IDX, Z0}); t.op = {3'b0, z}; t.n = im; t.m = M_EA;
        return t;
    endfunction
    function automatic uw_t RA(input port_t p, input os_t d, input zs_t z, input os_t a, input ms_t m, input ns_t im = N_K, input logic signed [5:0] k = 0);
        uw_t t;
        t = A(p, X_ADD, O_, d, a, '{NO, Z0}); t.op = {3'b0, z}; t.n = im; t.k = k; t.m = m;
        return t;
    endfunction
    function automatic uw_t SD(input os_t b);
        return A(P_STD, X_ADD, O_, '{NO, Z0}, '{NO, Z0}, b);
    endfunction
    function automatic uw_t SI(input ns_t im);
        return I(P_STD, X_ADD, O_, '{NO, Z0}, '{NO, Z0}, im);
    endfunction
    function automatic uw_t J(input logic [6:0] op, input ox_t ox, input os_t a, input ns_t im, input fs_t fr = F_0, input logic br = 1);
        uw_t t;
        t = A(P_1, X_JMP, ox, '{NO, Z2}, a, '{NO, Z0}, 0, fr); t.op = op; t.n = im; t.br = br;
        return t;
    endfunction
    function automatic uw_t ZR(input uw_t i);
        uw_t t;
        t = i; t.z = 1;
        return t;
    endfunction
    function automatic uw_t SXD(input uw_t i);
        uw_t t;
        t = i; t.op[4] = 1;
        return t;
    endfunction
    function automatic uw_t LEA(input os_t d);
        uw_t t;
        t = A(P_0, X_LEA, O_SC, d, '{BASE, Z0}, '{IDX, Z0}); t.n = N_DISP;
        return t;
    endfunction
    // x87: the operation that the instruction names, and a fixed conversion
    function automatic uw_t FP(input os_t d, a, b);
        uw_t t;
        t = A(P_0, X_ADD, O_FX, d, a, b);
        return t;
    endfunction
    function automatic uw_t CV(input logic [4:0] fx, input os_t d, a);
        uw_t t;
        t = A(P_0, X_ADD, O_, d, a, '{NO, Z0}); t.op = X_FP + {2'b0, fx};
        return t;
    endfunction
    // Frequent operands and micro-ops
    localparam os_t NO0 = '{NO, Z0}, NO2 = '{NO, Z2}, NOW = '{NO, ZW}, NOV = '{NO, ZV};
    localparam os_t RMW = '{RM, ZW}, RMV = '{RM, ZV}, RGW = '{RG, ZW}, RGV = '{RG, ZV}, ROV = '{RO, ZV}, AXW = '{EAX, ZW}, AXV = '{EAX, ZV}, DXV = '{EDX, ZV};
    localparam os_t SPS = '{ESP, ZS}, CXA = '{ECX, ZA}, SIA = '{ESI, ZA}, DIA = '{EDI, ZA}, CL = '{ECX, Z0}, GIW = '{GI, ZW};
    localparam os_t T0W = '{T0, ZW}, T0V = '{T0, ZV}, T1W = '{T1, ZW}, T1V = '{T1, ZV}, T2W = '{T2, ZW}, T12 = '{T1, Z2}, T22 = '{T2, Z2}, T52 = '{T5, Z2};
    localparam uw_t LDW = EA(P_LD, T0W, ZW), LDV = EA(P_LD, T0V, ZV), STW = EA(P_STA, NO0, ZW), STV = EA(P_STA, NO0, ZV);
    localparam uw_t PSH = RA(P_STA, NO0, ZV, SPS, M_SS, N_KV, -1), SPD = I(P_01, X_ADD, O_, SPS, SPS, N_KV, -1);
    localparam uw_t PPT = RA(P_LD, T0V, ZV, SPS, M_SS), SPU = I(P_01, X_ADD, O_, SPS, SPS, N_KV, 1);
    localparam uw_t SIS = I(P_01, X_ADD, O_, SIA, SIA, N_STEP), DIS = I(P_01, X_ADD, O_, DIA, DIA, N_STEP), CXD = I(P_01, X_ADD, O_, CXA, CXA, N_K, -1);
    localparam uw_t LSI = RA(P_LD, T0W, ZW, SIA, M_X), SDI = RA(P_STA, NO0, ZW, DIA, M_ES), LDI = RA(P_LD, T1W, ZW, DIA, M_ES);
    localparam uw_t EXZ = J(X_JZ, O_, CXA, N_NIP, F_0, 0), EXF = J(7'd68, O_REP, NO0, N_NIP, F_O, 0);   // F3 ends at not equal
    localparam uw_t JIT = J(X_JIND, O_, T0V, N_IND);
    localparam uw_t CPS = A(P_01, X_CMP, O_, NOW, T0W, T1W, 3), CPA = A(P_01, X_CMP, O_, NOW, AXW, T1W, 3);
    localparam uw_t HDX = A(P_01, X_HIGH, O_, DXV, T1V, NO0);
    localparam uw_t SARB = I(P_0, X_SAR, O_, T1V, RGV, N_BT), LEAB = A(P_0, X_LEA, O_V, T22, T22, T12);
    localparam uw_t LDB = RA(P_LD, T0V, ZV, '{T2, ZA}, M_X), STB = RA(P_STA, NO0, ZV, '{T2, ZA}, M_X), BTB = A(P_01, X_BT, O_BT, T0V, T0V, RGV, 1);
    localparam uw_t CATL = A(P_0, X_CAT, O_, T1V, RMV, RGV), CATR = A(P_0, X_CAT, O_, T1V, RGV, RMV);
    localparam uw_t CATLM = A(P_0, X_CAT, O_, T1V, T0V, RGV), CATRM = A(P_0, X_CAT, O_, T1V, RGV, T0V);
    // Flags into a temporary, for operations with two registers and flags
    function automatic uw_t CC(input port_t p, input os_t d, a, input fs_t fr);
        return A(p, X_CC, O_, d, a, NO0, 0, fr);
    endfunction

    /* verilator lint_off UNUSEDSIGNAL */
    uw_t [3:0] t;
    /* verilator lint_on UNUSEDSIGNAL */
    // One line
    function automatic uw_t [3:0] W(input uw_t a, input uw_t b = '0, input uw_t c = '0, input uw_t d = '0);
        return {d, c, b, a};
    endfunction

    logic [1:0] c;                               // micro-ops - 1
    always_comb begin
        t = '0; c = 0; seq = S_END; next = L_SDW;
        case (l)
            L_NOP: t = W(MOV(NO2, NO0));
            L_ALU0: t = W(ZR(A(P_01, X_ADD, O_ALU, RMW, RMW, GIW, 3)));
            L_ALU1: t = W(ZR(A(P_01, X_ADD, O_ALU, RGW, RGW, RMW, 3)));
            L_ALUA: t = W(I(P_01, X_ADD, O_ALU, AXW, AXW, N_IM, 0, 3));
            L_TEST: t = W(A(P_01, X_AND, O_, NOW, RMW, GIW, 3));
            L_TESTA: t = W(I(P_01, X_AND, O_, NOW, AXW, N_IM, 0, 3));
            L_INCO: t = W(I(P_01, X_ADD, O_INC, ROV, ROV, N_K, 1, 2));
            L_INC: t = W(I(P_01, X_ADD, O_INC, RMW, RMW, N_K, 1, 2));
            L_IMULI: t = W(I(P_0, X_IMUL, O_, RGV, RMV, N_IM, 0, 3));
            L_IMUL: t = W(A(P_0, X_IMUL, O_, RGV, RGV, RMV, 3));
            L_JCC: t = W(J(X_JCC, O_CC, NO0, N_TGT, F_CC));
            L_JMP: t = W(J(X_JMP, O_, NO0, N_TGT));
            L_JCXZ: t = W(J(X_JZ, O_, CXA, N_TGT));
            L_JIND: t = W(J(X_JIND, O_, RMV, N_IND));
            L_MOVMR: t = W(MOV(RMW, RGW));
            L_MOVRM: t = W(MOV(RGW, RMW));
            L_LD: t = W(EA(P_LD, RGW, ZW));
            L_LDA: t = W(EA(P_LD, AXW, ZW));
            L_MOVB: t = W(I(P_01, X_MOV, O_, '{RO, Z0}, NO0, N_IM));
            L_MOVV: t = W(I(P_01, X_MOV, O_, ROV, NO0, N_IM));
            L_MOVI: t = W(I(P_01, X_MOV, O_, RMW, NO0, N_IM));
            L_LEA: t = W(LEA(RGV));
            L_CBW: t = W(A(P_01, X_SX8, O_, '{EAX, Z1}, NO0, '{EAX, Z0}));
            L_CWDE: t = W(A(P_01, X_SX16, O_, '{EAX, Z2}, NO0, '{EAX, Z1}));
            L_CDQ: t = W(I(P_0, X_SAR, O_, DXV, AXV, N_K, 31));
            L_SAHF: t = W(A(P_01, X_SAHF, O_, NO0, '{AH, Z0}, NO0, 3, F_O));
            L_LAHF: t = W(I(P_01, X_RDF, O_, '{AH, Z0}, NO0, N_K, 0, 0, F_A));
            L_XLAT: begin t = W(RA(P_LD, '{EAX, Z0}, Z0, '{EBX, ZA}, M_X)); t[0].b = '{EAX, Z0}; end
            L_DAA: t = W(A(P_0, X_DAA, O_OP3, '{EAX, Z0}, '{EAX, Z0}, NO0, 3, F_A));
            L_AAA: t = W(A(P_0, X_AAA, O_OP3, '{EAX, Z1}, '{EAX, Z1}, NO0, 3, F_A));
            L_CMC: t = W(A(P_01, X_CMC, O_, NO2, NO0, NO0, 1, F_C));
            L_CLC: t = W(I(P_01, X_ADD, O_, NO2, NO0, N_K, 0, 1));
            L_STC: t = W(I(P_01, X_SUB, O_, NO2, NO0, N_K, 1, 1));      // 0 - 1 borrows
            L_NOT: t = W(A(P_01, X_NOT, O_, RMW, RMW, NO0));
            L_NEG: t = W(A(P_01, X_SUB, O_, RMW, NO0, RMW, 3));
            L_MUL8: t = W(A(P_0, X_MUL8, O_RG0, '{EAX, Z1}, '{EAX, Z0}, '{RM, Z0}, 3));
            L_SHI: t = W(I(P_0, X_ROL, O_SH, RMW, RMW, N_SH, 0, 3, F_SH));
            L_SHC: t = W(A(P_0, X_ROL, O_SH, RMW, RMW, CL, 3, F_A));
            L_SHZ: t = W(I(P_0, X_OR, O_, RMW, RMW, N_K));
            L_SET: t = W(I(P_01, X_SET, O_, '{RM, Z0}, NO0, N_CC, 0, 0, F_CC));
            L_BT: t = W(A(P_01, X_BT, O_BT, RMV, RMV, RGV, 1));
            L_BTI: t = W(I(P_01, X_BT, O_BT, RMV, RMV, N_IM, 0, 1));
            L_ZXM: t = W(EA(P_LD, RGV, ZB));
            L_ZXR: t = W(MOV(RGV, '{RM, ZB}));
            L_SXM: t = W(SXD(EA(P_LD, RGV, ZB)));
            L_SX8: t = W(A(P_01, X_SX8, O_, RGV, NO0, '{RM, Z0}));
            L_SX16: t = W(A(P_01, X_SX16, O_, RGV, NO0, '{RM, Z1}));
            L_ARPL: t = W(A(P_01, X_ARPL, O_, '{RM, Z1}, '{RM, Z1}, '{RG, Z1}, 2, F_O));
            L_BSWAP: t = W(A(P_01, X_BSWAP, O_, '{RO, Z2}, '{RO, Z2}, NO0));
            L_SYS: begin t = W(A(P_NONE, X_ADD, O_, NOV, NO0, NO0)); t[0].n = N_FLT; end   // d.sz: the operand size
            L_SYSD: begin t = W(A(P_NONE, X_ADD, O_, '{RM, Z2}, NO0, NO0)); t[0].n = N_FLT; end
            L_MOVSEG: t = W(I(P_01, X_MOV, O_, RMV, NO0, N_SEL));
            default: begin t = W(A(P_NONE, X_ADD, O_, NO0, NO0, NO0)); t[0].n = N_FLT; end   // L_FAULT
        endcase
        if (N > 1 && l >= L_ALU_M1) case (l)
`ifdef PENTIUM_II
            // ASSUMPTION: a waiting no-op precedes the memory address.
            // Device reads require the head, so #MF can cancel them.
            // The decoder supplies the width and mapped MM registers.
            L_MMX_LD: begin c = 2; t = W(MOV(NO2, NO0), EA(P_LD, '{FT0, Z3}, Z3), MOV(NO2, NO0)); end
            L_MMX_ST: begin c = 2; t = W(MOV(NO2, NO0), EA(P_STA, NO0, Z3), SD(NO0)); end
`endif
            L_ALU_M1: begin c = 1; t = W(LDW, A(P_01, X_ADD, O_ALU, RGW, RGW, T0W, 3)); end
            L_ALU_M: begin c = 3; t = W(LDW, STW, A(P_01, X_ADD, O_ALU, T0W, T0W, GIW, 3), SD(T0W)); end
            L_CMP_M: begin c = 1; t = W(LDW, A(P_01, X_CMP, O_, NOW, T0W, GIW, 3)); end
            L_ARPL_M: begin
                c = 3;
                t = W(EA(P_LD, '{T0, Z1}, Z1), EA(P_STA, NO0, Z1),
                      A(P_01, X_ARPL, O_, '{T0, Z1}, '{T0, Z1}, '{RG, Z1}, 2, F_O), SD('{T0, Z1}));
            end
            L_ADC0: begin c = 1; t = W(CC(P_01, T22, RMW, F_C), A(P_01, X_ADD, O_ALU, RMW, T2W, GIW, 3)); end
            L_ADC1: begin c = 1; t = W(CC(P_01, T22, RGW, F_C), A(P_01, X_ADD, O_ALU, RGW, T2W, RMW, 3)); end
            L_ADCA: begin c = 1; t = W(CC(P_01, T22, AXW, F_C), I(P_01, X_ADD, O_ALU, AXW, T2W, N_IM, 0, 3)); end
            L_ADC_M1: begin c = 2; t = W(LDW, CC(P_01, T22, RGW, F_C), A(P_01, X_ADD, O_ALU, RGW, T2W, T0W, 3)); end
            L_ADC_M: begin c = 3; seq = S_NEXT; t = W(LDW, STW, CC(P_01, T22, T0W, F_C), A(P_01, X_ADD, O_ALU, T0W, T2W, GIW, 3)); end
            L_SDW: t = W(SD(T0W));
            L_SDV: t = W(SD(T0V));
            L_TEST_M: begin c = 1; t = W(LDW, A(P_01, X_AND, O_, NOW, T0W, GIW, 3)); end
            L_INC_M: begin c = 3; t = W(LDW, STW, I(P_01, X_ADD, O_INC, T0W, T0W, N_K, 1, 2), SD(T0W)); end
            L_NOT_M: begin c = 3; t = W(LDW, STW, A(P_01, X_NOT, O_, T0W, T0W, NO0), SD(T0W)); end
            L_NEG_M: begin c = 3; t = W(LDW, STW, A(P_01, X_SUB, O_, T0W, NO0, T0W, 3), SD(T0W)); end
            L_IMULI_M: begin c = 1; t = W(LDV, I(P_0, X_IMUL, O_, RGV, T0V, N_IM, 0, 3)); end
            L_IMUL_M: begin c = 1; t = W(LDV, A(P_0, X_IMUL, O_, RGV, RGV, T0V, 3)); end
            L_PUSH: begin c = 2; t = W(PSH, SD(ROV), SPD); end
            L_PUSHI: begin c = 2; t = W(PSH, SI(N_IM), SPD); end
            L_PUSH_R: begin c = 2; t = W(PSH, SD(RMV), SPD); end
            L_PUSH_M: begin c = 3; t = W(LDV, PSH, SD(T0V), SPD); end
            L_POP: begin c = 1; t = W(RA(P_LD, ROV, ZV, SPS, M_SS), SPU); end
            L_POPSP: begin c = 1; t = W(PPT, MOV('{ESP, ZV}, T0V)); end
            L_POPSPX: begin c = 2; t = W(PPT, SPU, MOV('{ESP, ZV}, T0V)); end
            L_POP_R: begin c = 1; t = W(RA(P_LD, RMV, ZV, SPS, M_SS), SPU); end
            L_POP_M: begin c = 3; t = W(PPT, EA(P_STA, NO0, ZV, N_OFF), SD(T0V), SPU); end   // the address uses ESP after the increment
            L_PUSHA: begin c = 3; seq = S_NEXT; next = L_PUSHA2; t = W(PSH, SD(AXV), RA(P_STA, NO0, ZV, SPS, M_SS, N_KV, -2), SD('{ECX, ZV})); end
            L_PUSHA2: begin c = 3; seq = S_NEXT; next = L_PUSHA3; t = W(RA(P_STA, NO0, ZV, SPS, M_SS, N_KV, -3), SD(DXV), RA(P_STA, NO0, ZV, SPS, M_SS, N_KV, -4), SD('{EBX, ZV})); end
            L_PUSHA3: begin c = 3; seq = S_NEXT; next = L_PUSHA4; t = W(RA(P_STA, NO0, ZV, SPS, M_SS, N_KV, -5), SD('{ESP, ZV}), RA(P_STA, NO0, ZV, SPS, M_SS, N_KV, -6), SD('{EBP, ZV})); end
            L_PUSHA4: begin c = 3; seq = S_NEXT; next = L_PUSHA5; t = W(RA(P_STA, NO0, ZV, SPS, M_SS, N_KV, -7), SD('{ESI, ZV}), RA(P_STA, NO0, ZV, SPS, M_SS, N_KV, -8), SD('{EDI, ZV})); end
            L_PUSHA5: t = W(I(P_01, X_ADD, O_, SPS, SPS, N_KV, -8));
            L_POPA: begin c = 3; seq = S_NEXT; next = L_POPA2;
                t = W(RA(P_LD, '{EDI, ZV}, ZV, SPS, M_SS), RA(P_LD, '{ESI, ZV}, ZV, SPS, M_SS, N_KV, 1), RA(P_LD, '{EBP, ZV}, ZV, SPS, M_SS, N_KV, 2), RA(P_LD, '{EBX, ZV}, ZV, SPS, M_SS, N_KV, 4)); end
            L_POPA2: begin c = 3; t = W(RA(P_LD, DXV, ZV, SPS, M_SS, N_KV, 5), RA(P_LD, '{ECX, ZV}, ZV, SPS, M_SS, N_KV, 6), RA(P_LD, AXV, ZV, SPS, M_SS, N_KV, 7), I(P_01, X_ADD, O_, SPS, SPS, N_KV, 8)); end
            L_XCHG: begin c = 2; t = W(MOV(T0W, RMW), MOV(RMW, RGW), MOV(RGW, T0W)); end
            L_XCHG_M: begin c = 3; t = W(LDW, STW, SD(RGW), MOV(RGW, T0W)); end
            L_XCHGA: begin c = 2; t = W(MOV(T0V, AXV), MOV(AXV, ROV), MOV(ROV, T0V)); end
            L_ST: begin c = 1; t = W(STW, SD(RGW)); end
            L_STA: begin c = 1; t = W(STW, SD(AXW)); end
            L_STI: begin c = 1; t = W(STW, SI(N_IM)); end
            L_LEAX: begin c = 1; t = W(LEA('{T0, ZA}), MOV(RGV, T0V)); end
            L_PUSHF: begin c = 3; t = W(I(P_01, X_RDF, O_, '{T0, Z2}, NO0, N_EFL, 0, 0, F_A), PSH, SD(T0V), SPD); end
            L_MOVS: begin c = 3; seq = S_NEXT; next = L_ADDI; t = W(LSI, SDI, SD(T0W), SIS); end
            L_CMPS: begin c = 3; seq = S_NEXT; next = L_ADDI; t = W(LSI, LDI, CPS, SIS); end
            L_ADDI: t = W(DIS);
            L_STOS: begin c = 2; t = W(SDI, SD(AXW), DIS); end
            L_LODS: begin c = 1; t = W(RA(P_LD, AXW, ZW, SIA, M_X), SIS); end
            L_SCAS: begin c = 2; t = W(LDI, CPA, DIS); end
            L_RMOVS: begin c = 3; seq = S_NEXT; next = L_RMOVS2; t = W(EXZ, LSI, SDI, SD(T0W)); end
            L_RMOVS2: begin c = 2; seq = S_LOOP; next = L_RMOVS; t = W(SIS, DIS, CXD); end
            L_RCMPS: begin c = 3; seq = S_NEXT; next = L_RCMPS2; t = W(EXZ, LSI, LDI, CPS); end
            L_RCMPS2: begin c = 3; seq = S_LOOP; next = L_RCMPS; t = W(SIS, DIS, CXD, EXF); end
            L_RSTOS: begin c = 3; seq = S_NEXT; next = L_RSTOS2; t = W(EXZ, SDI, SD(AXW), DIS); end
            L_RSTOS2: begin seq = S_LOOP; next = L_RSTOS; t = W(CXD); end
            L_RLODS: begin c = 3; seq = S_LOOP; next = L_RLODS; t = W(EXZ, RA(P_LD, AXW, ZW, SIA, M_X), SIS, CXD); end
            L_RSCAS: begin c = 3; seq = S_NEXT; next = L_RSCAS2; t = W(EXZ, LDI, CPA, DIS); end
            L_RSCAS2: begin c = 1; seq = S_LOOP; next = L_RSCAS; t = W(CXD, EXF); end
            L_RCI: begin c = 1; t = W(CC(P_0, T22, RMW, F_A), I(P_0, X_ROL, O_SH, RMW, T2W, N_SH, 0, 3, F_SH)); end
            L_RCC: begin c = 1; t = W(CC(P_0, T22, RMW, F_A), A(P_0, X_ROL, O_SH, RMW, T2W, CL, 3, F_A)); end
            L_RCZ: begin c = 1; t = W(CC(P_0, T22, RMW, F_A), I(P_0, X_OR, O_, RMW, RMW, N_K)); end
            L_SHI_M: begin c = 3; t = W(LDW, STW, I(P_0, X_ROL, O_SH, T0W, T0W, N_SH, 0, 3, F_SH), SD(T0W)); end
            L_SHC_M: begin c = 3; t = W(LDW, STW, A(P_0, X_ROL, O_SH, T0W, T0W, CL, 3, F_A), SD(T0W)); end
            L_SHZ_M: begin c = 3; t = W(LDW, STW, I(P_0, X_OR, O_, T0W, T0W, N_K), SD(T0W)); end
            L_RCI_M: begin c = 3; seq = S_NEXT; t = W(LDW, STW, CC(P_0, T22, T0W, F_A), I(P_0, X_ROL, O_SH, T0W, T2W, N_SH, 0, 3, F_SH)); end
            L_RCC_M: begin c = 3; seq = S_NEXT; t = W(LDW, STW, CC(P_0, T22, T0W, F_A), A(P_0, X_ROL, O_SH, T0W, T2W, CL, 3, F_A)); end
            L_RCZ_M: begin c = 3; seq = S_NEXT; t = W(LDW, STW, CC(P_0, T22, T0W, F_A), I(P_0, X_OR, O_, T0W, T0W, N_K)); end
            L_RET: begin c = 2; t = W(PPT, SPU, JIT); end
            L_RETI: begin c = 2; t = W(PPT, I(P_01, X_ADD, O_, SPS, SPS, N_RET), JIT); end
            // ENTER: T1 is the new frame pointer. The pass number is the level reached
            L_ENTER, L_ENTER16: begin
                c = l == L_ENTER ? 2'd2 : 2'd3; seq = S_ENTER;
                t = W(PSH, SD('{EBP, ZV}), I(P_01, X_ADD, O_, T12, '{ESP, Z2}, N_KV, -1), I(P_01, X_AND, O_, T12, T12, N_FFFF));
            end
            L_ENTER_L: begin c = 2; seq = S_ENTER; t = W(RA(P_LD, T0V, ZV, '{EBP, ZS}, M_SS, N_IT), RA(P_STA, NO0, ZV, SPS, M_SS, N_IT1), SD(T0V)); end
            L_ENTER_F: begin c = 3; t = W(RA(P_STA, NO0, ZV, SPS, M_SS, N_IT1), SD(T1V), MOV('{EBP, ZV}, T1V), I(P_01, X_ADD, O_, SPS, SPS, N_ENT)); end
            L_ENTER_0: begin c = 1; t = W(MOV('{EBP, ZV}, T1V), I(P_01, X_ADD, O_, SPS, SPS, N_ENT)); end
            L_LEAVE: begin c = 2; t = W(RA(P_LD, T0V, ZV, '{EBP, ZS}, M_SS), I(P_01, X_ADD, O_, SPS, '{EBP, ZS}, N_KV, 1), MOV('{EBP, ZV}, T0V)); end
            L_AAM: begin c = 2; t = W(I(P_0, X_DIV, O_, '{T0, Z0}, '{EAX, Z0}, N_IM), I(P_0, X_ROL, O_, '{EAX, Z1}, '{T0, Z1}, N_K, 8), A(P_01, X_OR, O_, NO0, '{EAX, Z0}, NO0, 3)); end
            L_AAD: begin c = 2; t = W(I(P_0, X_MUL8, O_, '{T0, Z1}, '{AH, Z0}, N_IM), A(P_01, X_ADD, O_, '{EAX, Z0}, '{EAX, Z0}, '{T0, Z0}, 3), I(P_01, X_MOV, O_, '{AH, Z0}, NO0, N_K)); end
            L_LOOPNE: begin c = 2; t = W(CXD, CC(P_01, '{T0, Z2}, CXA, F_O), J(X_JNZNE, O_, '{T0, Z2}, N_TGT)); end
            L_LOOPE: begin c = 2; t = W(CXD, CC(P_01, '{T0, Z2}, CXA, F_O), J(X_JNZE, O_, '{T0, Z2}, N_TGT)); end
            L_LOOP: begin c = 1; t = W(CXD, J(X_JNZ, O_, CXA, N_TGT)); end
            L_CALL: begin c = 3; t = W(PSH, SI(N_NIP), SPD, J(X_JMP, O_, NO0, N_TGT)); end
            L_CALL_R: begin c = 3; t = W(PSH, SI(N_NIP), SPD, J(X_JIND, O_, RMV, N_IND)); end
            L_CALL_SP: begin c = 3; seq = S_NEXT; next = L_CALL2; t = W(MOV(T0V, RMV), PSH, SI(N_NIP), SPD); end
            L_CALL_M: begin c = 3; seq = S_NEXT; next = L_CALL2; t = W(LDV, PSH, SI(N_NIP), SPD); end
            L_CALL2: t = W(JIT);
            L_JIND_M: begin c = 1; t = W(LDV, JIT); end
            L_MUL8_M: begin c = 1; t = W(LDW, A(P_0, X_MUL8, O_RG0, '{EAX, Z1}, '{EAX, Z0}, '{T0, Z0}, 3)); end
            L_MUL: begin c = 2; t = W(A(P_0, X_MUL, O_RG0, T1V, AXV, RMV, 3), MOV(AXV, T1V), HDX); end
            L_MUL_M: begin c = 3; t = W(LDW, A(P_0, X_MUL, O_RG0, T1V, AXV, T0V, 3), MOV(AXV, T1V), HDX); end
            L_DIV8: begin c = 1; t = W(A(P_0, X_DIV, O_RG0, '{T1, Z0}, '{EAX, Z1}, '{RM, Z0}), MOV('{EAX, Z1}, '{T1, Z1})); end
            L_DIV8_M: begin c = 2; t = W(LDW, A(P_0, X_DIV, O_RG0, '{T1, Z0}, '{EAX, Z1}, '{T0, Z0}), MOV('{EAX, Z1}, '{T1, Z1})); end
            L_DIV: begin c = 3; t = W(A(P_0, X_CAT, O_, T1V, DXV, AXV), A(P_0, X_DIV, O_RG0, T1V, T1V, RMV), MOV(AXV, T1V), HDX); end
            L_DIV_M: begin c = 3; seq = S_NEXT; next = L_DIV_M2; t = W(LDW, A(P_0, X_CAT, O_, T1V, DXV, AXV), A(P_0, X_DIV, O_RG0, T1V, T1V, T0V), MOV(AXV, T1V)); end
            L_DIV_M2: t = W(HDX);
            L_CMOV: begin c = 1; t = W(CC(P_01, T12, RGV, F_CC), SEL(RGV, T1V, RMV, N_CC, 0)); end
            L_CMOV_M: begin c = 2; t = W(LDV, CC(P_01, T12, RGV, F_CC), SEL(RGV, T1V, T0V, N_CC, 0)); end
            L_SET_M: begin c = 2; t = W(I(P_01, X_SET, O_, '{T0, Z0}, NO0, N_CC, 0, 0, F_CC), EA(P_STA, NO0, Z0), SD('{T0, Z0})); end
            // The bit offset reaches outside the operand
            L_BT32, L_BT32W: begin c = 2; seq = S_NEXT; next = l == L_BT32 ? L_BTR : L_BTW; t = W(SARB, LEA(T22), LEAB); end
            L_BT16, L_BT16W: begin c = 3; seq = S_NEXT; next = l == L_BT16 ? L_BTR : L_BTW; t = W(SARB, A(P_01, X_SX16, O_, T12, NO0, '{T1, Z1}), LEA(T22), LEAB); end
            L_BTR: begin c = 1; t = W(LDB, BTB); end
            L_BTW: begin c = 3; t = W(LDB, STB, BTB, SD(T0V)); end
            L_BTI_M: begin c = 1; t = W(LDV, I(P_01, X_BT, O_BT, T0V, T0V, N_IM, 0, 1)); end
            L_BTIW_M: begin c = 3; t = W(LDV, STV, I(P_01, X_BT, O_BT, T0V, T0V, N_IM, 0, 1), SD(T0V)); end
            L_SHLDI: begin c = 1; t = W(CATL, I(P_0, X_SHLD, O_, RMV, T1V, N_IM, 0, 3)); end
            L_SHLDC: begin c = 1; t = W(CATL, A(P_0, X_SHLD, O_, RMV, T1V, CL, 3, F_A)); end
            L_SHLDZ: begin c = 1; t = W(CATL, MOV(RMV, RMV)); end
            L_SHRDI: begin c = 1; t = W(CATR, I(P_0, X_SHRD, O_, RMV, T1V, N_IM, 0, 3)); end
            L_SHRDC: begin c = 1; t = W(CATR, A(P_0, X_SHRD, O_, RMV, T1V, CL, 3, F_A)); end
            L_SHRDZ: begin c = 1; t = W(CATR, MOV(RMV, RMV)); end
            L_SHLDI_M: begin c = 3; seq = S_NEXT; next = L_SDV; t = W(LDV, STV, CATLM, I(P_0, X_SHLD, O_, T0V, T1V, N_IM, 0, 3)); end
            L_SHLDC_M: begin c = 3; seq = S_NEXT; next = L_SDV; t = W(LDV, STV, CATLM, A(P_0, X_SHLD, O_, T0V, T1V, CL, 3, F_A)); end
            L_SHLDZ_M: begin c = 3; seq = S_NEXT; next = L_SDV; t = W(LDV, STV, CATLM, MOV(T0V, T0V)); end
            L_SHRDI_M: begin c = 3; seq = S_NEXT; next = L_SDV; t = W(LDV, STV, CATRM, I(P_0, X_SHRD, O_, T0V, T1V, N_IM, 0, 3)); end
            L_SHRDC_M: begin c = 3; seq = S_NEXT; next = L_SDV; t = W(LDV, STV, CATRM, A(P_0, X_SHRD, O_, T0V, T1V, CL, 3, F_A)); end
            L_SHRDZ_M: begin c = 3; seq = S_NEXT; next = L_SDV; t = W(LDV, STV, CATRM, MOV(T0V, T0V)); end
            // CMPXCHG. If the accumulator is the destination too, the comparison was equal
            L_CX, L_CXA: begin c = 3; seq = S_NEXT; next = l == L_CX ? L_CX2 : L_CXA2; t = W(MOV(T0W, RMW), A(P_01, X_CMP, O_, NOW, AXW, T0W, 3), CC(P_01, T12, T0W, F_O), CC(P_01, T22, AXW, F_O)); end
            L_CX2: begin c = 1; t = W(SEL(RMW, T1W, RGW, N_K, 4), SEL(AXW, T2W, T0W, N_K, 5)); end
            L_CXA2: t = W(SEL(RMW, T1W, RGW, N_K, 4));
            L_CX_M: begin c = 3; seq = S_NEXT; next = L_CX_M2; t = W(LDW, STW, A(P_01, X_CMP, O_, NOW, AXW, T0W, 3), CC(P_01, T12, T0W, F_O)); end
            L_CX_M2: begin c = 3; t = W(CC(P_01, T22, AXW, F_O), SEL(T1W, T1W, RGW, N_K, 4), SD(T1W), SEL(AXW, T2W, T0W, N_K, 5)); end
            L_BSF: begin c = 1; t = W(MOV(T0V, RMV), A(P_0, X_BSF, O_OP0, RGV, RGV, T0V, 2, F_O)); end
            L_BSF_M: begin c = 1; t = W(LDV, A(P_0, X_BSF, O_OP0, RGV, RGV, T0V, 2, F_O)); end
            L_XADD: begin c = 3; t = W(MOV(T1W, RMW), A(P_01, X_ADD, O_, T2W, RMW, RGW, 3), MOV(RGW, T1W), MOV(RMW, T2W)); end
            L_XADD_M: begin c = 3; seq = S_NEXT; next = L_XADD_M2; t = W(LDW, STW, MOV(T1W, T0W), A(P_01, X_ADD, O_, T2W, T0W, RGW, 3)); end
            L_XADD_M2: begin c = 1; t = W(SD(T2W), MOV(RGW, T1W)); end
            L_CX8: begin c = 3; seq = S_NEXT; next = L_CX8B;
                t = W(EA(P_LD, '{T0, Z3}, Z3), EA(P_STA, NO0, Z3), A(P_01, X_HIGH, O_, T12, '{T0, Z2}, NO0), A(P_01, X_XOR, O_, T22, '{T0, Z2}, '{EAX, Z2})); end
            L_CX8B: begin c = 3; seq = S_NEXT; next = L_CX8C;
                t = W(A(P_01, X_XOR, O_, '{T3, Z2}, T12, '{EDX, Z2}), A(P_01, X_ZF, O_, NO2, T22, '{T3, Z2}, 2, F_O), A(P_0, X_CAT, O_, '{T4, Z2}, '{ECX, Z2}, '{EBX, Z2}), CC(P_01, T52, '{T0, Z3}, F_O)); end
            L_CX8C: begin c = 3; seq = S_NEXT; next = L_CX8D;
                t = W(SEL('{T4, Z3}, '{T5, Z3}, '{T4, Z3}, N_K, 4), SD('{T4, Z3}), CC(P_01, T52, '{EAX, Z2}, F_O), SEL('{EAX, Z2}, T52, '{T0, Z2}, N_K, 5)); end
            L_CX8D: begin c = 1; t = W(CC(P_01, T52, '{EDX, Z2}, F_O), SEL('{EDX, Z2}, T52, T12, N_K, 5)); end
            // System instructions: the operand into T0, then the micro-op that p6_sys takes
            L_SYSR: begin c = 1; t = W(MOV('{T0, Z2}, '{RM, Z2}), A(P_NONE, X_ADD, O_, NO0, NO0, NO0)); t[1].n = N_FLT; end
            L_SYSA: begin c = 1; t = W(LEA('{T0, ZA}), A(P_NONE, X_ADD, O_, NOV, NO0, NO0)); t[1].n = N_FLT; end
            L_SYSM: begin c = 1; t = W(EA(P_LD, '{T0, Z1}, Z1), A(P_NONE, X_ADD, O_, NO0, NO0, NO0)); t[1].n = N_FLT; end
            L_MOVSEG_M: begin c = 1; t = W(EA(P_STA, NO0, Z1), SI(N_SEL)); end
            L_PUSHSR: begin c = 2; t = W(PSH, SI(N_SELO), SPD); end
            L_POPSYS: begin c = 1; t = W(RA(P_LD, T0V, ZV, SPS, M_SS), A(P_NONE, X_ADD, O_, NOV, NO0, NO0)); t[1].n = N_FLT; end
            L_POPF: begin c = 1; t = W(RA(P_LD, T0V, ZV, SPS, M_SS), A(P_NONE, X_ADD, O_, NOV, NO0, NO0)); t[1].n = N_FLT; end
            // A far pointer in memory: the offset into T0, the selector into T1
            L_FARLD: begin c = 2; t = W(EA(P_LD, T0V, ZV), EA(P_LD, '{T1, Z1}, Z1, N_DISPS), A(P_NONE, X_ADD, O_, RGV, NO0, NO0)); t[2].n = N_FLT; end
            L_FARIMM: begin c = 2; t = W(I(P_01, X_MOV, O_, T0V, NO0, N_IM), I(P_01, X_MOV, O_, '{T1, Z2}, NO0, N_SELI), A(P_NONE, X_ADD, O_, NOV, NO0, NO0)); t[2].n = N_FLT; end
            L_RETF: begin c = 1; t = W(I(P_01, X_MOV, O_, '{T0, Z2}, NO0, N_IM), A(P_NONE, X_ADD, O_, NOV, NO0, NO0)); t[1].n = N_FLT; end
            L_FAR: t = W(FP('{ST0, Z0}, '{ST0, Z0}, '{STI, Z0}));
            L_FARR: t = W(FP('{ST0, Z0}, '{STI, Z0}, '{ST0, Z0}));
            L_FARI: t = W(FP('{STI, Z0}, '{STI, Z0}, '{ST0, Z0}));
            L_FARIR: t = W(FP('{STI, Z0}, '{ST0, Z0}, '{STI, Z0}));
            L_FCM: t = W(FP(NO0, '{ST0, Z0}, '{STI, Z0}));
            L_FAM32, L_FAM32R, L_FAM64, L_FAM64R: begin
                c = 2;
                t = W(EA(P_LD, '{FT0, l == L_FAM32 || l == L_FAM32R ? Z2 : Z3}, l == L_FAM32 || l == L_FAM32R ? Z2 : Z3),
                      CV(l == L_FAM32 || l == L_FAM32R ? FX_LD32 : FX_LD64, '{FT1, Z0}, '{FT0, Z0}),
                      l == L_FAM32 || l == L_FAM64 ? FP('{ST0, Z0}, '{ST0, Z0}, '{FT1, Z0}) : FP('{ST0, Z0}, '{FT1, Z0}, '{ST0, Z0}));
            end
            L_FCM32: begin c = 2; t = W(EA(P_LD, '{FT0, Z2}, Z2), CV(FX_LD32, '{FT1, Z0}, '{FT0, Z0}), FP(NO0, '{ST0, Z0}, '{FT1, Z0})); end
            L_FCM64: begin c = 2; t = W(EA(P_LD, '{FT0, Z3}, Z3), CV(FX_LD64, '{FT1, Z0}, '{FT0, Z0}), FP(NO0, '{ST0, Z0}, '{FT1, Z0})); end
            L_FLD32: begin c = 1; t = W(EA(P_LD, '{FT0, Z2}, Z2), CV(FX_LD32, '{STN, Z0}, '{FT0, Z0})); end
            L_FLD64: begin c = 1; t = W(EA(P_LD, '{FT0, Z3}, Z3), CV(FX_LD64, '{STN, Z0}, '{FT0, Z0})); end
            L_FILD16: begin c = 1; t = W(SXD(EA(P_LD, '{FT0, Z1}, Z1)), CV(FX_ILD, '{STN, Z0}, '{FT0, Z0})); end
            L_FILD32: begin c = 1; t = W(EA(P_LD, '{FT0, Z2}, Z2), CV(FX_ILD, '{STN, Z0}, '{FT0, Z0})); end
            L_FILD64: begin c = 1; t = W(EA(P_LD, '{FT0, Z3}, Z3), CV(FX_ILD64, '{STN, Z0}, '{FT0, Z0})); end
            L_FLDR: t = W(CV(FX_ST80, '{STN, Z0}, '{ST0, Z0}));         // the source is ST(i), see p6_fill
            L_FLDC: begin t = W(CV(FX_LD32, '{STN, Z0}, NO0)); t[0].bimm = 1; t[0].n = N_FC; end
            L_FST32: begin c = 2; t = W(CV(FX_ST32, '{FT0, Z0}, '{ST0, Z0}), EA(P_STA, NO0, Z2), SD('{FT0, Z0})); end
            L_FST64: begin c = 2; t = W(CV(FX_ST64, '{FT0, Z0}, '{ST0, Z0}), EA(P_STA, NO0, Z3), SD('{FT0, Z0})); end
            L_FIST16: begin c = 2; t = W(CV(FX_IST16, '{FT0, Z0}, '{ST0, Z0}), EA(P_STA, NO0, Z1), SD('{FT0, Z0})); end
            L_FIST32: begin c = 2; t = W(CV(FX_IST32, '{FT0, Z0}, '{ST0, Z0}), EA(P_STA, NO0, Z2), SD('{FT0, Z0})); end
            L_FIST64: begin c = 2; t = W(CV(FX_IST64, '{FT0, Z0}, '{ST0, Z0}), EA(P_STA, NO0, Z3), SD('{FT0, Z0})); end
            L_FSTR: t = W(CV(FX_ST80, '{STI, Z0}, '{ST0, Z0}));
            L_FUN: t = W(FP('{ST0, Z0}, '{ST0, Z0}, NO0));
            L_FNOP: t = W(MOV(NO2, NO0));
            L_FSTCW: begin c = 1; t = W(EA(P_STA, NO0, Z1), SI(N_FCW)); end
            L_FCOMI: begin t = W(FP(NO0, '{ST0, Z0}, '{STI, Z0})); t[0].fw = 3; end
            L_FCMOV: begin t = W(CV(FX_CMOV, '{ST0, Z0}, '{ST0, Z0})); t[0].b = '{STI, Z0}; t[0].n = N_FC; t[0].fr = F_FC; end
            L_FTST: begin t = W(CV(FX_COM, NO0, '{ST0, Z0})); t[0].bimm = 1; t[0].n = N_K; end      // with +0.0
            L_FXAM: t = W(CV(FX_XAM, NO0, '{ST0, Z0}));
            L_FIAM16, L_FIAM16R, L_FIAM32, L_FIAM32R: begin
                c = 2;
                t = W(l == L_FIAM16 || l == L_FIAM16R ? SXD(EA(P_LD, '{FT0, Z1}, Z1)) : EA(P_LD, '{FT0, Z2}, Z2), CV(FX_ILD, '{FT1, Z0}, '{FT0, Z0}),
                      l == L_FIAM16 || l == L_FIAM32 ? FP('{ST0, Z0}, '{ST0, Z0}, '{FT1, Z0}) : FP('{ST0, Z0}, '{FT1, Z0}, '{ST0, Z0}));
            end
            L_FICM16: begin c = 2; t = W(SXD(EA(P_LD, '{FT0, Z1}, Z1)), CV(FX_ILD, '{FT1, Z0}, '{FT0, Z0}), FP(NO0, '{ST0, Z0}, '{FT1, Z0})); end
            L_FICM32: begin c = 2; t = W(EA(P_LD, '{FT0, Z2}, Z2), CV(FX_ILD, '{FT1, Z0}, '{FT0, Z0}), FP(NO0, '{ST0, Z0}, '{FT1, Z0})); end
            L_FLD80, L_FBLD: begin
                c = 2; t = W(EA(P_LD, '{FT0, Z3}, Z3), EA(P_LD, '{FT1, Z1}, Z1, N_DISP8), CV(l == L_FBLD ? FX_BLD : FX_JOIN, '{STN, Z0}, '{FT0, Z0}));
                t[2].b = '{FT1, Z0};
            end
            // The stack pops after the second line, so both see the same ST0
            // FBSTP converts once. FT1 holds the packed result, FT0 the sign and high digits.
            L_FBST: begin
                c = 3; seq = S_NEXT; next = L_FST80B;
                t = W(CV(FX_BST, '{FT1, Z0}, '{ST0, Z0}), CV(FX_HIGH, '{FT0, Z0}, '{FT1, Z0}),
                      EA(P_STA, NO0, Z3), SD('{FT1, Z0}));
            end
            L_FST80: begin c = 2; seq = S_NEXT; next = L_FST80B; t = W(CV(FX_HIGH, '{FT0, Z0}, '{ST0, Z0}), EA(P_STA, NO0, Z3), SD('{ST0, Z0})); end
            L_FST80B: begin c = 1; t = W(EA(P_STA, NO0, Z1, N_DISP8), SD('{FT0, Z0})); end
            L_SYSAS: begin c = 1; t = W(LEA('{T0, ZA}), A(P_NONE, X_ADD, O_, NOV, NO0, NO0)); t[1].n = N_FLT; t[1].m = M_EA; end
            default: ;
        endcase
    end
    assign n = {1'b0, c} + 3'd1;
    assign w = t[N-1:0];
endmodule
