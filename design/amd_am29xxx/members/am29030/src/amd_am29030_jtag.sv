// IEEE Std 1149.1-1990 (JTAG) TAP Controller for AMD 29K 2-Bus & Microcontroller Family
module amd_am29030_jtag #(
  parameter logic [31:0] IDCODE = 32'h0002_9030
) (
  input  logic tck_i,
  input  logic trst_n_i,
  input  logic tms_i,
  input  logic tdi_i,
  output logic tdo_o,
  output logic tdo_oe_o
);

  typedef enum logic [3:0] {
    TLR    = 4'd0,  RTI    = 4'd1,
    SEL_DR = 4'd2,  CAP_DR = 4'd3,  SH_DR  = 4'd4,  EX1_DR = 4'd5,
    PAU_DR = 4'd6,  EX2_DR = 4'd7,  UPD_DR = 4'd8,
    SEL_IR = 4'd9,  CAP_IR = 4'd10, SH_IR  = 4'd11, EX1_IR = 4'd12,
    PAU_IR = 4'd13, EX2_IR = 4'd14, UPD_IR = 4'd15
  } tap_e;

  tap_e        state_q, state_d;
  logic [3:0]  ir_shift_q, ir_q;
  logic [31:0] dr_id_q;
  logic        dr_byp_q;

  always_comb begin
    case (state_q)
      TLR:    state_d = tms_i ? TLR    : RTI;
      RTI:    state_d = tms_i ? SEL_DR : RTI;
      SEL_DR: state_d = tms_i ? SEL_IR : CAP_DR;
      CAP_DR: state_d = tms_i ? EX1_DR : SH_DR;
      SH_DR:  state_d = tms_i ? EX1_DR : SH_DR;
      EX1_DR: state_d = tms_i ? UPD_DR : PAU_DR;
      PAU_DR: state_d = tms_i ? EX2_DR : PAU_DR;
      EX2_DR: state_d = tms_i ? UPD_DR : SH_DR;
      UPD_DR: state_d = tms_i ? SEL_DR : RTI;
      SEL_IR: state_d = tms_i ? TLR    : CAP_IR;
      CAP_IR: state_d = tms_i ? EX1_IR : SH_IR;
      SH_IR:  state_d = tms_i ? EX1_IR : SH_IR;
      EX1_IR: state_d = tms_i ? UPD_IR : PAU_IR;
      PAU_IR: state_d = tms_i ? EX2_IR : PAU_IR;
      EX2_IR: state_d = tms_i ? UPD_IR : SH_IR;
      UPD_IR: state_d = tms_i ? SEL_DR : RTI;
    endcase
  end

  always_ff @(posedge tck_i or negedge trst_n_i) begin
    if (!trst_n_i) begin
      state_q    <= TLR;
      ir_shift_q <= 4'b0001;
      ir_q       <= 4'b0001; // IDCODE on reset
      dr_id_q    <= IDCODE;
      dr_byp_q   <= 1'b0;
    end else begin
      state_q <= state_d;
      if (state_q == TLR) begin
        ir_q <= 4'b0001;
      end else if (state_q == CAP_IR) begin
        ir_shift_q <= 4'b0001;
      end else if (state_q == SH_IR) begin
        ir_shift_q <= {tdi_i, ir_shift_q[3:1]};
      end else if (state_q == UPD_IR) begin
        ir_q <= ir_shift_q;
      end

      if (state_q == CAP_DR) begin
        dr_id_q  <= IDCODE;
        dr_byp_q <= 1'b0;
      end else if (state_q == SH_DR) begin
        dr_id_q  <= {tdi_i, dr_id_q[31:1]};
        dr_byp_q <= tdi_i;
      end
    end
  end

  assign tdo_oe_o = (state_q == SH_DR) || (state_q == SH_IR);
  assign tdo_o    = (state_q == SH_IR) ? ir_shift_q[0] :
                    (ir_q == 4'b0001)  ? dr_id_q[0]    : dr_byp_q;

endmodule
