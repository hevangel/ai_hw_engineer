// PDP-7 Am29xx reconstruction: shared constants.
//
// Numeric conventions: an 18-bit word is `logic [17:0]`, bit 17 is the sign
// (DEC bit 0). An instruction word has IR[17:14] = opcode, IR[13] =
// indirect, IR[12:0] = address within the current 8K field. Addresses are
// 15 bits (32K words with the extend-mode option).
//
// Included inside each module body. Values must match scripts/ucasm.py.

  // D-bus sources.
  localparam logic [4:0] D_ZERO = 5'd0;
  localparam logic [4:0] D_ONE = 5'd1;
  localparam logic [4:0] D_ONES18 = 5'd2;
  localparam logic [4:0] D_MB = 5'd3;
  localparam logic [4:0] D_MEM = 5'd4;
  localparam logic [4:0] D_EA = 5'd5;
  localparam logic [4:0] D_EA1 = 5'd6;
  localparam logic [4:0] D_PC = 5'd7;
  localparam logic [4:0] D_IR = 5'd8;
  localparam logic [4:0] D_SR = 5'd9;
  localparam logic [4:0] D_IMM = 5'd10;
  localparam logic [4:0] D_JMSW = 5'd11;
  localparam logic [4:0] D_DEVDATA = 5'd12;
  localparam logic [4:0] D_NSC = 5'd13;
  localparam logic [4:0] D_SHF = 5'd14;
  localparam logic [4:0] D_CAL20 = 5'd15;
  localparam logic [4:0] D_CY = 5'd16;

  // Conditions (6 bits; 32 + n tests IR bit n).
  localparam logic [5:0] CC_FALSE = 6'd0;
  localparam logic [5:0] CC_TRUE = 6'd1;
  localparam logic [5:0] CC_IND = 6'd2;
  localparam logic [5:0] CC_AUTOIDX = 6'd3;
  localparam logic [5:0] CC_INT = 6'd4;
  localparam logic [5:0] CC_HALTED = 6'd5;
  localparam logic [5:0] CC_ROT = 6'd6;
  localparam logic [5:0] CC_Y_ZERO = 6'd7;
  localparam logic [5:0] CC_Y18 = 6'd8;
  localparam logic [5:0] CC_IO_SKIP = 6'd9;
  localparam logic [5:0] CC_SC_LAST = 6'd10;
  localparam logic [5:0] CC_SC_GT1 = 6'd11;
  localparam logic [5:0] CC_SC_ZERO = 6'd12;
  localparam logic [5:0] CC_T = 6'd13;
  localparam logic [5:0] CC_MQ0 = 6'd14;
  localparam logic [5:0] CC_NORM = 6'd15;
  localparam logic [5:0] CC_SGN = 6'd16;
  localparam logic [5:0] CC_SGNXLI = 6'd17;
  localparam logic [5:0] CC_EVT = 6'd18;
  localparam logic [5:0] CC_CLKT = 6'd19;

  // Slice register-file words.
  localparam logic [2:0] REG_AC = 3'd0;
  localparam logic [2:0] REG_MQ = 3'd1;

  // Am2901 destination codes used by the microcode.
  localparam logic [2:0] DEST_RAMA = 3'd2;  // RAM[B] <- F, Y <- A
  localparam logic [2:0] DEST_RAMF = 3'd3;  // RAM[B] <- F, Y <- F

  // Shift network.
  localparam logic [1:0] SHF_L = 2'd1;
  localparam logic [1:0] SHF_R = 2'd2;
  localparam logic [2:0] FILL_ZERO = 3'd0;
  localparam logic [2:0] FILL_L = 3'd1;
  localparam logic [2:0] FILL_AC0 = 3'd2;
  localparam logic [2:0] FILL_MQ17 = 3'd3;
  localparam logic [2:0] FILL_LINIT = 3'd4;
  localparam logic [2:0] FILL_NOT_T = 3'd5;

  // Memory-address sources.
  localparam logic [1:0] MA_D = 2'd1;
  localparam logic [1:0] MA_EA = 2'd2;
  localparam logic [1:0] MA_PC = 2'd3;

  // Link operations.
  localparam logic [3:0] LOP_CLR = 4'd1;
  localparam logic [3:0] LOP_SET = 4'd2;
  localparam logic [3:0] LOP_TGL18 = 4'd3;
  localparam logic [3:0] LOP_Y18 = 4'd4;
  localparam logic [3:0] LOP_SHF = 4'd5;
  localparam logic [3:0] LOP_OVF = 4'd6;
  localparam logic [3:0] LOP_OPRL = 4'd7;
  localparam logic [3:0] LOP_AC17 = 4'd8;

  localparam logic [1:0] SC_LOAD = 2'd1;
  localparam logic [1:0] SC_DEC = 2'd2;
