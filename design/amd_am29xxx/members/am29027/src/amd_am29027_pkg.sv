// Am29027 arithmetic accelerator — shared definitions.
//
// Contract: Am29027 datasheet, Publication # 09114 Rev. C Amendment /0
// (October 1989), 1990 29K Family Data Book pages 1-111..1-183.
package amd_am29027_pkg;

  // operand kinds (internal)
  typedef enum logic [2:0] {
    K_NUM   = 3'd0,  // finite nonzero, mant in [1,2), radix-2
    K_ZERO  = 3'd1,
    K_INF   = 3'd2,
    K_NANQ  = 3'd3,  // quiet NaN / IEEE quiet NaN result
    K_NANS  = 3'd4,  // signaling NaN
    K_RES   = 3'd5   // DEC reserved operand
  } kind_e;

  // data format selector (single/double variant of the PFF/AFF code)
  typedef enum logic [2:0] {
    F_IEEE_SP = 3'd0,
    F_IEEE_DP = 3'd1,
    F_DEC_F   = 3'd2,
    F_DEC_D   = 3'd3,
    F_DEC_G   = 3'd4,
    F_IBM_SP  = 3'd5,
    F_IBM_DP  = 3'd6
  } fmt_e;

  // internal operand: exact fixed-point mantissa with 56 fraction bits
  // (IBM double precision width) plus the kind and signed exponent.
  // value = (-1)^sign * mant * 2^exp with mant in [1,2) for K_NUM.
  localparam int MANTW = 56;
  typedef struct packed {
    logic [2:0]          kind;
    logic                sign;
    logic signed [12:0]  exp;
    logic [MANTW-1:0]    mant;   // 1.xxx (MSB set for K_NUM)
  } fpint_t;

  // ALU request
  typedef struct packed {
    logic [4:0]  co;
    logic        if_int;
    logic [1:0]  sip, siq, sit, sif;
    logic        ipr, rpr;
    logic [3:0]  pms, qms, tms;
    logic        rf;
    logic [2:0]  rfs;
  } instr_t;

  // ALU result
  typedef struct packed {
    logic [63:0] word;      // register-formatted result
    logic        single;    // result precision (1 = single)
    logic [6:0]  flags;     // F6..F0
    logic [5:0]  exc;       // {Z,X,U,V,R,I} status-report vector
  } alres_t;

  // mode register fields subset used by the ALU
  typedef struct packed {
    logic [2:0]  rms;
    logic [1:0]  mf;
    logic        ms;
    logic        bu, bs, su, trp, ap, sat;
    logic [1:0]  aff, pff;
  } modealu_t;

  // PFF/AFF code + precision -> format
  function automatic fmt_e fmt_for(input logic [1:0] pff, input logic single);
    case (pff)
      2'd0: return single ? F_IEEE_SP : F_IEEE_DP;
      2'd1: return single ? F_DEC_F   : F_DEC_D;
      2'd2: return single ? F_DEC_F   : F_DEC_G;
      default: return single ? F_IBM_SP : F_IBM_DP;
    endcase
  endfunction

  function automatic logic fmt_is_ieee(input fmt_e f);
    return f == F_IEEE_SP || f == F_IEEE_DP;
  endfunction

  function automatic logic fmt_is_dec(input fmt_e f);
    return f == F_DEC_F || f == F_DEC_D || f == F_DEC_G;
  endfunction

  function automatic logic fmt_is_ibm(input fmt_e f);
    return f == F_IBM_SP || f == F_IBM_DP;
  endfunction

  function automatic logic fmt_is_single(input fmt_e f);
    return f == F_IEEE_SP || f == F_DEC_F || f == F_IBM_SP;
  endfunction

  function automatic int unsigned fmt_expbits(input fmt_e f);
    case (f)
      F_IEEE_SP, F_DEC_F, F_DEC_D: return 8;
      F_IEEE_DP, F_DEC_G: return 11;
      default: return 7;  // IBM
    endcase
  endfunction

  function automatic int unsigned fmt_fracbits(input fmt_e f);
    case (f)
      F_IEEE_SP, F_DEC_F: return 23;
      F_IEEE_DP, F_DEC_G: return 52;
      F_DEC_D: return 55;
      F_IBM_SP: return 24;
      default: return 56; // F_IBM_DP
    endcase
  endfunction

  function automatic logic signed [12:0] fmt_bias(input fmt_e f);
    case (f)
      F_IEEE_SP: return 127;
      F_IEEE_DP: return 1023;
      F_DEC_F, F_DEC_D: return 128;
      F_DEC_G: return 1024;
      default: return 64; // IBM
    endcase
  endfunction

  function automatic logic signed [14:0] fmt_min_exp(input fmt_e f);
    // minimum scientific exponent of a normal number (mant in [1,2)):
    // IBM's smallest normalized value is 0.1 x 16^0 = 16^-65 = 2^-260
    case (f)
      F_IEEE_SP: return -126;
      F_IEEE_DP: return -1022;
      F_DEC_F, F_DEC_D: return -128;
      F_DEC_G: return -1024;
      default: return -260; // IBM
    endcase
  endfunction

  function automatic logic signed [14:0] fmt_max_exp(input fmt_e f);
    // maximum scientific exponent of a finite number (mant in [1,2)):
    // the largest biased exponent field minus the bias and the 0.1f
    // placement for DEC (the field form holds mant/2, so DEC loses one
    // more power of two than the field count suggests)
    case (f)
      F_IEEE_SP: return 127;
      F_IEEE_DP: return 1023;
      F_DEC_F, F_DEC_D: return 126;
      F_DEC_G: return 1022;
      default: return 251; // IBM: characteristic 127 -> < 16^63 = 2^252
    endcase
  endfunction

  function automatic logic signed [14:0] fmt_trap_shift(input fmt_e f);
    return (f == F_IEEE_SP) ? 192 : 1536;
  endfunction

  // rounding modes (mode register RMS)
  localparam logic [2:0] RM_NEAR_EVEN = 3'd0,
                         RM_MINUS_INF = 3'd1,
                         RM_PLUS_INF  = 3'd2,
                         RM_ZERO      = 3'd3,
                         RM_NEAR_DEC  = 3'd4,
                         RM_AWAY      = 3'd5;

endpackage
