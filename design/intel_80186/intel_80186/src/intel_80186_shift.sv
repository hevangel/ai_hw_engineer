`timescale 1ns / 1ps
// One 80186 shift/rotate bit-step. Caller masks shift count with 5'h1F
// and leaves operand/flags untouched when masked count == 0.
// Subop 3'd6 (SETMO on 8086) is an exact SHL/SAL alias (3'd4) on 80186.
module intel_80186_shift (
    input  logic        wide_i,
    input  logic [2:0]  kind_i,
    input  logic [15:0] value_i,
    input  logic [15:0] flags_i,
    output logic [15:0] value_o,
    output logic [15:0] flags_o
);
  logic sign_bit, carry;
  logic [2:0] norm_kind;
  logic [15:0] in_val;

  always_comb begin
    in_val    = wide_i ? value_i : {8'b0, value_i[7:0]};
    norm_kind = (kind_i == 3'd6) ? 3'd4 : kind_i;
    sign_bit  = wide_i ? in_val[15] : in_val[7];
    carry     = norm_kind[0] ? in_val[0] : sign_bit;
    value_o   = in_val;
    case (norm_kind)
      3'd0: value_o = (in_val << 1) | {15'b0, sign_bit};  // ROL
      3'd1: value_o = (in_val >> 1) | (wide_i ? {in_val[0], 15'b0} : {8'b0, in_val[0], 7'b0});  // ROR
      3'd2: value_o = (in_val << 1) | {15'b0, flags_i[0]};  // RCL
      3'd3: value_o = (in_val >> 1) | (wide_i ? {flags_i[0], 15'b0} : {8'b0, flags_i[0], 7'b0});  // RCR
      3'd4: value_o = in_val << 1;  // SHL/SAL (and /6 alias)
      3'd5: value_o = in_val >> 1;  // SHR
      3'd7: value_o = (in_val >> 1) | (wide_i ? {sign_bit, 15'b0} : {8'b0, sign_bit, 7'b0});  // SAR
      default: value_o = in_val;
    endcase
    if (!wide_i) value_o[15:8] = 8'b0;
    flags_o = (flags_i & 16'h0FD5) | 16'hF002;
    flags_o[0] = carry;
    case (norm_kind)
      3'd0, 3'd2, 3'd4: flags_o[11] = (wide_i ? value_o[15] : value_o[7]) ^ carry;
      3'd1:             flags_o[11] = sign_bit ^ value_i[0];
      3'd3:             flags_o[11] = sign_bit ^ flags_i[0];
      3'd5:             flags_o[11] = sign_bit;
      default:          flags_o[11] = 1'b0;
    endcase
    if (norm_kind >= 3'd4) begin
      flags_o[2] = ~^value_o[7:0];
      flags_o[6] = (value_o == 16'd0);
      flags_o[7] = wide_i ? value_o[15] : value_o[7];
    end
  end
endmodule
