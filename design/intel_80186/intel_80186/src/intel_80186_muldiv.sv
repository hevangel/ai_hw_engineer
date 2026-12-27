`timescale 1ns / 1ps
// Intel 80186 multiply/divide unit:
// - MUL and IMUL (unary via F6/F7 and 3-operand immediate via 69h/6Bh)
// - Restoring iterative DIV / IDIV / AAM with 80186 expanded signed IDIV
//   quotient bounds (-128..+127 for 8-bit, -32768..+32767 for 16-bit).
module intel_80186_muldiv (
    input  logic        clk,
    input  logic        clk_en,
    input  logic        rst_n,
    input  logic        start_i,
    input  logic        aam_i,
    input  logic        wide_i,
    input  logic [1:0]  kind_i,        // 0=MUL, 1=IMUL, 2=DIV, 3=IDIV
    input  logic [15:0] lhs_i,         // Multiplicand (usually AX, or r/m16 for IMUL imm)
    input  logic [15:0] operand_i,     // Multiplier or Divisor
    input  logic [15:0] dx_i,          // Upper dividend for 16-bit DIV/IDIV
    input  logic [7:0]  aam_divisor_i,
    output logic [15:0] ax_o,
    output logic [15:0] dx_o,
    output logic        carry_o,
    output logic        divide_error_o,
    output logic        divide_done_o,
    output logic [7:0]  aam_quotient_o,
    output logic [7:0]  aam_remainder_o
);
  logic [31:0] product;
  logic signed [31:0] signed_product;
  logic [31:0] quotient, start_magnitude;
  logic [16:0] remainder, start_divisor;
  logic [15:0] divisor;
  logic [5:0] steps;
  logic busy, valid, div_wide, div_signed, negate_quotient, negate_remainder;
  logic [16:0] shifted;
  logic signed [32:0] signed_quotient;
  logic signed [16:0] signed_remainder;
  logic signed [32:0] start_dividend;
  logic signed [16:0] start_signed_divisor;
  logic start_signed;

  always_comb begin
    start_signed = !aam_i && (kind_i == 2'd3);
    start_dividend = aam_i ? 33'(lhs_i[7:0]) :
        start_signed ? (wide_i ? $signed({dx_i[15], dx_i, lhs_i}) : $signed({{17{lhs_i[15]}}, lhs_i})) :
        (wide_i ? $signed({1'b0, dx_i, lhs_i}) : $signed({17'b0, lhs_i}));
    start_signed_divisor = aam_i ? 17'(aam_divisor_i) :
        start_signed ? (wide_i ? $signed({operand_i[15], operand_i}) : $signed({{9{operand_i[7]}}, operand_i[7:0]})) :
        (wide_i ? $signed({1'b0, operand_i}) : $signed({9'b0, operand_i[7:0]}));
    start_magnitude = (start_dividend < 0) ? 32'(-start_dividend) : 32'(start_dividend);
    start_divisor = (start_signed_divisor < 0) ? 17'(-start_signed_divisor) : 17'(start_signed_divisor);
  end

  assign shifted = {remainder[15:0], quotient[31]};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      quotient <= 32'd0;
      remainder <= 17'd0;
      divisor <= 16'd0;
      steps <= 6'd0;
      busy <= 1'b0;
      valid <= 1'b0;
      div_wide <= 1'b0;
      div_signed <= 1'b0;
      negate_quotient <= 1'b0;
      negate_remainder <= 1'b0;
    end else if (clk_en) begin
      if (start_i) begin
        quotient <= start_magnitude;
        remainder <= 17'd0;
        divisor <= start_divisor[15:0];
        steps <= 6'd32;
        busy <= 1'b1;
        valid <= 1'b0;
        div_wide <= wide_i && !aam_i;
        div_signed <= start_signed;
        negate_quotient <= (start_dividend < 0) != (start_signed_divisor < 0);
        negate_remainder <= (start_dividend < 0);
      end else if (busy) begin
        if (shifted >= {1'b0, divisor}) begin
          remainder <= shifted - {1'b0, divisor};
          quotient <= {quotient[30:0], 1'b1};
        end else begin
          remainder <= shifted;
          quotient <= {quotient[30:0], 1'b0};
        end
        steps <= steps - 6'd1;
        if (steps == 6'd1) begin
          busy <= 1'b0;
          valid <= 1'b1;
        end
      end
    end
  end

  assign divide_done_o = valid && !busy && !start_i;
  assign aam_quotient_o = quotient[7:0];
  assign aam_remainder_o = remainder[7:0];

  always_comb begin
    product = wide_i ? (32'(lhs_i) * 32'(operand_i)) : (32'(lhs_i[7:0]) * 32'(operand_i[7:0]));
    signed_product = wide_i ?
        ($signed(lhs_i) * $signed(operand_i)) : ($signed(lhs_i[7:0]) * $signed(operand_i[7:0]));
    signed_quotient = negate_quotient ? -$signed({1'b0, quotient}) : $signed({1'b0, quotient});
    signed_remainder = negate_remainder ? -$signed(remainder) : $signed(remainder);
    ax_o = lhs_i;
    dx_o = dx_i;
    carry_o = 1'b0;
    divide_error_o = 1'b0;
    case (kind_i)
      2'd0: begin
        ax_o = product[15:0];
        if (wide_i) dx_o = product[31:16];
        carry_o = wide_i ? (product[31:16] != 16'd0) : (product[15:8] != 8'd0);
      end
      2'd1: begin
        ax_o = signed_product[15:0];
        if (wide_i) dx_o = signed_product[31:16];
        carry_o = wide_i ?
            (signed_product != $signed({{16{signed_product[15]}}, signed_product[15:0]})) :
            (signed_product != $signed({{24{signed_product[7]}}, signed_product[7:0]}));
      end
      2'd2: begin
        divide_error_o = (divisor == 16'd0) || (div_wide ? (quotient > 32'd65535) : (quotient > 32'd255));
        if (!divide_error_o) begin
          ax_o = div_wide ? quotient[15:0] : {remainder[7:0], quotient[7:0]};
          if (div_wide) dx_o = remainder[15:0];
        end
      end
      2'd3: begin
        // Intel 80186 IDIV accepts full two's complement range -32768..+32767 / -128..+127.
        divide_error_o = (divisor == 16'd0) || (div_wide ?
            (signed_quotient < -33'sd32768 || signed_quotient > 33'sd32767) :
            (signed_quotient < -33'sd128 || signed_quotient > 33'sd127));
        if (!divide_error_o) begin
          ax_o = div_wide ? signed_quotient[15:0] : {signed_remainder[7:0], signed_quotient[7:0]};
          if (div_wide) dx_o = signed_remainder[15:0];
        end
      end
    endcase
  end

  logic unused_muldiv;
  assign unused_muldiv = ^{div_signed, start_divisor[16], signed_remainder[16]};
endmodule
