// Am29C327 CMOS double-precision floating-point processor — shared constants
// and packed bit-field slices (plain Yosys-0.71-compatible SystemVerilog).
//
// Contract: AMD Am29C327 datasheet (Advance Information, Pub# 09418 Rev. B,
// November 1987), 1988 Am29C300/29300 Data Book pages 4-133..4-174.

localparam logic [2:0] K_NUM  = 3'd0,
                       K_ZERO = 3'd1,
                       K_INF  = 3'd2,
                       K_NANQ = 3'd3,
                       K_NANS = 3'd4,
                       K_RES  = 3'd5;

localparam logic [2:0] F_IEEE_SP = 3'd0,
                       F_IEEE_DP = 3'd1,
                       F_DEC_F   = 3'd2,
                       F_DEC_D   = 3'd3,
                       F_DEC_G   = 3'd4,
                       F_IBM_SP  = 3'd5,
                       F_IBM_DP  = 3'd6;

localparam logic [2:0] RM_NEAR_EVEN = 3'd0,
                       RM_MINUS_INF = 3'd1,
                       RM_PLUS_INF  = 3'd2,
                       RM_ZERO      = 3'd3,
                       RM_NEAR_DEC  = 3'd4,
                       RM_AWAY      = 3'd5;

localparam int MANTW = 56;
localparam int MW    = 62;
localparam int AW    = 256;
localparam int FW    = 118;
localparam int FB    = 56;

// Packed instr_t [29:0]
`define IN_CO(x)     x[29:25]
`define IN_IF_INT(x) x[24]
`define IN_SIP(x)    x[23:22]
`define IN_SIQ(x)    x[21:20]
`define IN_SIT(x)    x[19:18]
`define IN_SIF(x)    x[17:16]
`define IN_RPR(x)    x[15]
`define IN_RMS(x)    x[14:12]
`define IN_PMS(x)    x[11:8]
`define IN_QMS(x)    x[7:4]
`define IN_TMS(x)    x[3:0]

// Packed alres_t [71:0]
`define AR_WORD(x)   x[71:8]
`define AR_SINGLE(x) x[7]
`define AR_FLAGS(x)  x[6:0]

// Packed modealu_t [15:0]
`define MA_RMS(x)    x[15:13]
`define MA_MF(x)     x[12:11]
`define MA_MS(x)     x[10]
`define MA_BU(x)     x[9]
`define MA_BS(x)     x[8]
`define MA_SU(x)     x[7]
`define MA_TRP(x)    x[6]
`define MA_AP(x)     x[5]
`define MA_SAT(x)    x[4]
`define MA_AFF(x)    x[3:2]
`define MA_PFF(x)    x[1:0]

// Packed op_t [87:0]
`define OP_KIND(x)   x[87:85]
`define OP_SIGN(x)   x[84]
`define OP_DEN(x)    x[83]
`define OP_EXP_L(x)  x[82:70]
`define OP_EXP(x)    $signed(x[82:70])
`define OP_EF(x)     x[69:62]
`define OP_FRAC(x)   x[61:0]

// Packed wres_t [145:0]
`define WR_KIND(x)   x[145:143]
`define WR_SIGN(x)   x[142]
`define WR_EXP_L(x)  x[141:127]
`define WR_EXP(x)    $signed(x[141:127])
`define WR_EF(x)     x[126:119]
`define WR_FRAC(x)   x[118:1]
`define WR_STICKY(x) x[0]

// Packed fpout_t [76:0]
`define FO_WORD(x)   x[76:13]
`define FO_FV(x)     x[12:0]
