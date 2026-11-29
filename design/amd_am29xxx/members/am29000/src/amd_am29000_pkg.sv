// AMD Am29000 Streamlined Instruction Processor — shared package.
//
// Primary contract: Am29000 Data Sheet, Publication # 09075 Rev. C
// Amendment 0 (November 1989), 1990 29K Family Data Book pp. 1-3..1-111,
// plus 1987 Am29000 User's Manual for detailed instruction semantics.

package amd_am29000_pkg;

  // Boolean constants (Figure 45/46/Section 4.3.3)
  localparam logic [31:0] TRUE_WORD  = 32'h8000_0000;
  localparam logic [31:0] FALSE_WORD = 32'h0000_0000;

  // Special-Purpose Register indices (Figure 6, p. 1-41)
  localparam logic [7:0] SPR_VAB  = 8'd0;
  localparam logic [7:0] SPR_OPS  = 8'd1;
  localparam logic [7:0] SPR_CPS  = 8'd2;
  localparam logic [7:0] SPR_CFG  = 8'd3;
  localparam logic [7:0] SPR_CHA  = 8'd4;
  localparam logic [7:0] SPR_CHD  = 8'd5;
  localparam logic [7:0] SPR_CHC  = 8'd6;
  localparam logic [7:0] SPR_RBP  = 8'd7;
  localparam logic [7:0] SPR_TMC  = 8'd8;
  localparam logic [7:0] SPR_TMR  = 8'd9;
  localparam logic [7:0] SPR_PC0  = 8'd10;
  localparam logic [7:0] SPR_PC1  = 8'd11;
  localparam logic [7:0] SPR_PC2  = 8'd12;
  localparam logic [7:0] SPR_MMUC = 8'd13;
  localparam logic [7:0] SPR_LRU  = 8'd14;

  localparam logic [7:0] SPR_IPC  = 8'd128;
  localparam logic [7:0] SPR_IPA  = 8'd129;
  localparam logic [7:0] SPR_IPB  = 8'd130;
  localparam logic [7:0] SPR_Q    = 8'd131;
  localparam logic [7:0] SPR_SR   = 8'd132;
  localparam logic [7:0] SPR_BPR  = 8'd133;
  localparam logic [7:0] SPR_FCR  = 8'd134;
  localparam logic [7:0] SPR_MC   = 8'd135;
  localparam logic [7:0] SPR_FPE  = 8'd160;
  localparam logic [7:0] SPR_INTE = 8'd161;
  localparam logic [7:0] SPR_FPS  = 8'd162;
  localparam logic [7:0] SPR_EXOP = 8'd164;

  // CPS bit masks and reset value (Figure 8, p. 1-42; Figure 67, p. 1-99)
  localparam int CPS_DA_BIT = 0;
  localparam int CPS_DI_BIT = 1;
  localparam int CPS_SM_BIT = 4;
  localparam int CPS_PI_BIT = 5;
  localparam int CPS_PD_BIT = 6;
  localparam int CPS_WM_BIT = 7;
  localparam int CPS_RE_BIT = 8;
  localparam int CPS_LK_BIT = 9;
  localparam int CPS_FZ_BIT = 10;
  localparam int CPS_TU_BIT = 11;
  localparam int CPS_TP_BIT = 12;
  localparam int CPS_TE_BIT = 13;
  localparam int CPS_IP_BIT = 14;
  localparam int CPS_CA_BIT = 15;
  localparam logic [31:0] CPS_RESET_VAL = 32'h0000_0173;

  // CFG bit positions (Figure 9, p. 1-43)
  localparam int CFG_CD_BIT = 0;
  localparam int CFG_CP_BIT = 1;
  localparam int CFG_BO_BIT = 2;
  localparam int CFG_RV_BIT = 3;
  localparam int CFG_VF_BIT = 4;
  localparam int CFG_DW_BIT = 5;

  // STAT[2:0] encodings (p. 1-19)
  localparam logic [2:0] STAT_HALT_STEP = 3'b000;
  localparam logic [2:0] STAT_PIPE_HOLD = 3'b001;
  localparam logic [2:0] STAT_LOAD_TEST = 3'b010;
  localparam logic [2:0] STAT_WAIT_MODE = 3'b011;
  localparam logic [2:0] STAT_IRET      = 3'b100;
  localparam logic [2:0] STAT_TRAP      = 3'b101;
  localparam logic [2:0] STAT_NONSEQ    = 3'b110;
  localparam logic [2:0] STAT_EXEC      = 3'b111;

  // Trap vector numbers (Figure 54, p. 1-77)
  localparam logic [7:0] VEC_ILLEGAL_OPCODE      = 8'd0;
  localparam logic [7:0] VEC_UNALIGNED_ACCESS    = 8'd1;
  localparam logic [7:0] VEC_OUT_OF_RANGE        = 8'd2;
  localparam logic [7:0] VEC_COPROC_NOT_PRESENT  = 8'd3;
  localparam logic [7:0] VEC_COPROC_EXCEPTION    = 8'd4;
  localparam logic [7:0] VEC_PROTECTION_VIOL     = 8'd5;
  localparam logic [7:0] VEC_INST_ACCESS_EXC     = 8'd6;
  localparam logic [7:0] VEC_DATA_ACCESS_EXC     = 8'd7;
  localparam logic [7:0] VEC_USER_ITLB_MISS      = 8'd8;
  localparam logic [7:0] VEC_USER_DTLB_MISS      = 8'd9;
  localparam logic [7:0] VEC_SUP_ITLB_MISS       = 8'd10;
  localparam logic [7:0] VEC_SUP_DTLB_MISS       = 8'd11;
  localparam logic [7:0] VEC_ITLB_PROT_VIOL      = 8'd12;
  localparam logic [7:0] VEC_DTLB_PROT_VIOL      = 8'd13;
  localparam logic [7:0] VEC_TIMER               = 8'd14;
  localparam logic [7:0] VEC_TRACE               = 8'd15;
  localparam logic [7:0] VEC_INTR0               = 8'd16;
  localparam logic [7:0] VEC_INTR1               = 8'd17;
  localparam logic [7:0] VEC_INTR2               = 8'd18;
  localparam logic [7:0] VEC_INTR3               = 8'd19;
  localparam logic [7:0] VEC_TRAP0               = 8'd20;
  localparam logic [7:0] VEC_TRAP1               = 8'd21;
  /* verilator lint_off UNUSEDPARAM */
  localparam logic [7:0] VEC_FP_EXCEPTION        = 8'd22;
  /* verilator lint_on UNUSEDPARAM */

endpackage
