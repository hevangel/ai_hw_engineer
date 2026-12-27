// DEC CVAX 78034 (DC341) Architectural Package
// Sources:
//   DEC VAX Architecture Reference Manual (EY-3459E-DP, 1987)
//   Dobberpuhl, Supnik, & Witek, Digital Technical Journal 1(2), March 1986
//   SCB vectors and opcodes cross-verified against SIMH VAX V3.8-1 (/usr/bin/vax).

package dec_cvax_pkg;

    /* verilator lint_off UNUSEDPARAM */
    // PSL bit positions
    localparam int PSL_C         = 0;
    localparam int PSL_V         = 1;
    localparam int PSL_Z         = 2;
    localparam int PSL_N         = 3;
    localparam int PSL_T         = 4;
    localparam int PSL_IV        = 5;
    localparam int PSL_FU        = 6;
    localparam int PSL_DV        = 7;
    localparam int PSL_IPL_LO    = 16;
    localparam int PSL_PRVMOD_LO = 22;
    localparam int PSL_CURMOD_LO = 24;
    localparam int PSL_IS        = 26;
    localparam int PSL_FPD       = 27;
    localparam int PSL_TP        = 30;
    localparam int PSL_CM        = 31;

    // Access modes
    localparam logic [1:0] MODE_K = 2'd0;
    localparam logic [1:0] MODE_E = 2'd1;
    localparam logic [1:0] MODE_S = 2'd2;
    localparam logic [1:0] MODE_U = 2'd3;

    // CVAX 78034 IPR addresses
    localparam logic [7:0] IPR_KSP    = 8'd0;
    localparam logic [7:0] IPR_ESP    = 8'd1;
    localparam logic [7:0] IPR_SSP    = 8'd2;
    localparam logic [7:0] IPR_USP    = 8'd3;
    localparam logic [7:0] IPR_ISP    = 8'd4;
    localparam logic [7:0] IPR_P0BR   = 8'd8;
    localparam logic [7:0] IPR_P0LR   = 8'd9;
    localparam logic [7:0] IPR_P1BR   = 8'd10;
    localparam logic [7:0] IPR_P1LR   = 8'd11;
    localparam logic [7:0] IPR_SBR    = 8'd12;
    localparam logic [7:0] IPR_SLR    = 8'd13;
    localparam logic [7:0] IPR_PCBB   = 8'd16;
    localparam logic [7:0] IPR_SCBB   = 8'd17;
    localparam logic [7:0] IPR_IPL    = 8'd18;
    localparam logic [7:0] IPR_ASTLVL = 8'd19;
    localparam logic [7:0] IPR_SIRR   = 8'd20;
    localparam logic [7:0] IPR_SISR   = 8'd21;
    localparam logic [7:0] IPR_ICCS   = 8'd24;
    localparam logic [7:0] IPR_CADR   = 8'd37;
    localparam logic [7:0] IPR_MSER   = 8'd39;
    localparam logic [7:0] IPR_MAPEN  = 8'd56;
    localparam logic [7:0] IPR_TBIA   = 8'd57;
    localparam logic [7:0] IPR_TBIS   = 8'd58;
    localparam logic [7:0] IPR_SID    = 8'd62;
    localparam logic [7:0] IPR_TBCHK  = 8'd63;

    // CVAX 78034 SID constant (verified on host SIMH /usr/bin/vax KA655)
    localparam logic [31:0] CVAX_SID = 32'h0A00_0006;

    // Canonical VAX SCB vector offsets (EY-3459E-DP Table 5-1, verified vs SIMH)
    localparam logic [9:0] SCB_PRIVINST = 10'h010;
    localparam logic [9:0] SCB_XFC      = 10'h014;
    localparam logic [9:0] SCB_RESOP    = 10'h018;
    localparam logic [9:0] SCB_RESADDR  = 10'h01C;
    localparam logic [9:0] SCB_ACV      = 10'h020;
    localparam logic [9:0] SCB_TNV      = 10'h024;
    localparam logic [9:0] SCB_TRACE    = 10'h028;
    localparam logic [9:0] SCB_BPT      = 10'h02C;
    localparam logic [9:0] SCB_ARITH    = 10'h034;
    localparam logic [9:0] SCB_CHMK     = 10'h040;
    localparam logic [9:0] SCB_CHME     = 10'h044;
    localparam logic [9:0] SCB_CHMS     = 10'h048;
    localparam logic [9:0] SCB_CHMU     = 10'h04C;
    localparam logic [9:0] SCB_SWI_BASE = 10'h080;
    localparam logic [9:0] SCB_EMUL     = 10'h0C8;

    // Arithmetic exception type codes (pushed on SCB_ARITH)
    localparam logic [31:0] ARITH_INT_OVF  = 32'd1;
    localparam logic [31:0] ARITH_INT_DIVZ = 32'd2;
    localparam logic [31:0] ARITH_FLT_OVF  = 32'd8;
    localparam logic [31:0] ARITH_FLT_DIVZ = 32'd9;
    localparam logic [31:0] ARITH_FLT_UVF  = 32'd10;
    /* verilator lint_on UNUSEDPARAM */

    // Operand access types
    typedef enum logic [2:0] {
        ACC_NONE = 3'd0,
        ACC_R    = 3'd1,
        ACC_W    = 3'd2,
        ACC_M    = 3'd3,
        ACC_A    = 3'd4,
        ACC_V    = 3'd5,   // variable-length bit field base (reg or mem address)
        ACC_BB   = 3'd6,   // byte branch displacement
        ACC_BW   = 3'd7    // word branch displacement
    } access_e;

    // Operand data types
    typedef enum logic [2:0] {
        DT_B = 3'd0,  // 1 byte
        DT_W = 3'd1,  // 2 bytes
        DT_L = 3'd2,  // 4 bytes
        DT_Q = 3'd3,  // 8 bytes
        DT_F = 3'd4,  // 4 bytes (F_floating)
        DT_D = 3'd5,  // 8 bytes (D_floating)
        DT_G = 3'd6   // 8 bytes (G_floating)
    } dtype_e;

    // Integer ALU operations
    typedef enum logic [4:0] {
        ALU_NOP   = 5'd0,
        ALU_ADD   = 5'd1,
        ALU_ADWC  = 5'd2,
        ALU_SUB   = 5'd3,
        ALU_SBWC  = 5'd4,
        ALU_INC   = 5'd5,
        ALU_DEC   = 5'd6,
        ALU_CMP   = 5'd7,
        ALU_TST   = 5'd8,
        ALU_MOV   = 5'd9,
        ALU_CLR   = 5'd10,
        ALU_MNEG  = 5'd11,
        ALU_MCOM  = 5'd12,
        ALU_BIS   = 5'd13,
        ALU_BIC   = 5'd14,
        ALU_XOR   = 5'd15,
        ALU_BIT   = 5'd16,
        ALU_CVT   = 5'd17,
        ALU_MOVZ  = 5'd18,
        ALU_ASHL  = 5'd19,
        ALU_ASHQ  = 5'd20,
        ALU_ROTL  = 5'd21,
        ALU_EXTV  = 5'd22,
        ALU_EXTZV = 5'd23,
        ALU_INSV  = 5'd24,
        ALU_CMPV  = 5'd25,
        ALU_CMPZV = 5'd26,
        ALU_FFS   = 5'd27,
        ALU_FFC   = 5'd28,
        ALU_INDEX = 5'd29
    } alu_op_e;

    // High-level instruction execution class
    typedef enum logic [4:0] {
        CLS_NONE     = 5'd0,
        CLS_ALU2     = 5'd1,   // 2-op ALU (dst=op1, src=op0) or 1-op (op0)
        ALU_CLS3     = 5'd2,   // 3-op ALU (dst=op2, src1=op0, src2=op1)
        CLS_ALU1     = 5'd3,   // 1-op modify/write/read (CLR/TST/INC/DEC)
        CLS_MOVQ     = 5'd4,   // MOVQ / CLRQ
        CLS_MOVA     = 5'd5,   // MOVA{B,W,L,Q}
        CLS_PUSHA    = 5'd6,   // PUSHA{B,W,L,Q}
        CLS_PUSHL    = 5'd7,   // PUSHL
        CLS_MUL_I    = 5'd8,   // MUL{B,W,L}{2,3}
        CLS_DIV_I    = 5'd9,   // DIV{B,W,L}{2,3}
        CLS_EMUL     = 5'd10,  // EMUL
        CLS_EDIV     = 5'd11,  // EDIV
        CLS_SHIFT    = 5'd12,  // ASHL/ASHQ/ROTL
        CLS_BITF     = 5'd13,  // EXTV/EXTZV/INSV/CMPV/CMPZV/FFS/FFC
        CLS_BRANCH   = 5'd14,  // BRB/BRW/JMP/Bcc/BLBS/BLBC/BB*
        CLS_LOOP     = 5'd15,  // AOB*/SOB*/ACB*
        CLS_CASE     = 5'd16,  // CASE{B,W,L}
        CLS_SUBR     = 5'd17,  // BSBB/BSBW/JSB/RSB
        CLS_CALL     = 5'd18,  // CALLG/CALLS/RET
        CLS_STACKR   = 5'd19,  // PUSHR/POPR
        CLS_STR      = 5'd20,  // MOVC3/MOVC5
        CLS_QUEUE    = 5'd21,  // INSQUE/REMQUE/INSQHI/INSQTI/REMQHI/REMQTI
        CLS_SYS      = 5'd22,  // HALT/NOP/BPT/XFC/CHM*/REI/LDPCTX/SVPCTX/MTPR/MFPR/PROBE*/PSW
        CLS_FPU      = 5'd23,  // F/D/G floating-point via dec_78134
        CLS_POLY     = 5'd24,  // POLYF/POLYD/POLYG
        CLS_INDEX    = 5'd25,  // INDEX
        CLS_ADAWI    = 5'd26,  // ADAWI
        CLS_EMULATED = 5'd27,  // MicroVAX SCB 0xC8 emulated instruction
        CLS_RESERVED = 5'd28   // SCB 0x10 reserved/illegal instruction
    } op_class_e;

    typedef struct packed {
        logic        valid;
        logic        is_emulated;
        logic        privileged;
        op_class_e   op_class;
        logic [5:0]  sub_op;
        logic [2:0]  num_ops;
        logic [2:0]  acc0, acc1, acc2, acc3, acc4, acc5;
        logic [2:0]  dt0,  dt1,  dt2,  dt3,  dt4,  dt5;
        logic [1:0]  fp_fmt;    // 0=F, 1=D, 2=G
        logic        is_3op;
    } dec_info_t;

    // Return byte width of dtype_e
    function automatic logic [3:0] dt_bytes(input logic [2:0] dt);
        case (dt)
            DT_B:    dt_bytes = 4'd1;
            DT_W:    dt_bytes = 4'd2;
            DT_L:    dt_bytes = 4'd4;
            DT_Q:    dt_bytes = 4'd8;
            DT_F:    dt_bytes = 4'd4;
            DT_D:    dt_bytes = 4'd8;
            DT_G:    dt_bytes = 4'd8;
            default: dt_bytes = 4'd4;
        endcase
    endfunction

    // Expand 6-bit VAX floating short literal (0..63) to F/D/G 64-bit encoding
    function automatic logic [63:0] fp_short_lit(
        input logic [5:0] lit,
        input logic [2:0] dt
    );
        logic [15:0] w0;
        if (dt == DT_G) begin
            w0 = {1'b0, 11'd1024 + {8'd0, lit[5:3]}, lit[2:0], 1'b0};
            fp_short_lit = {48'd0, w0};
        end else begin
            w0 = {1'b0, 8'd128 + {5'd0, lit[5:3]}, lit[2:0], 4'd0};
            fp_short_lit = {48'd0, w0};
        end
    endfunction

endpackage
