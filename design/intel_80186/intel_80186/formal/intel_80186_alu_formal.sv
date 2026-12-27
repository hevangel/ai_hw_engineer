`timescale 1ns / 1ps
module intel_80186_alu_formal (
    input  logic        clk,
    input  logic        wide_i,
    input  logic [2:0]  kind_i,
    input  logic [15:0] lhs_i,
    input  logic [15:0] rhs_i,
    input  logic [15:0] flags_i,
    output logic [15:0] value_o,
    output logic [15:0] flags_o
);
  intel_80186_alu dut (.*);

  logic [16:0] ref_a, ref_b, ref_res;
  logic        ref_sub, ref_arith, ref_cin, ref_sa, ref_sb, ref_sr;
  logic        past_valid = 1'b0;

  always_comb begin
    ref_a     = {1'b0, wide_i ? lhs_i : {8'h00, lhs_i[7:0]}};
    ref_b     = {1'b0, wide_i ? rhs_i : {8'h00, rhs_i[7:0]}};
    ref_sub   = (kind_i == 3'd3) || (kind_i == 3'd5) || (kind_i == 3'd7);
    ref_arith = (kind_i == 3'd0) || (kind_i == 3'd2) || ref_sub;
    ref_cin   = ((kind_i == 3'd2) || (kind_i == 3'd3)) && flags_i[0];
    case (kind_i)
      3'd0, 3'd2: ref_res = ref_a + ref_b + {16'd0, ref_cin};
      3'd1:       ref_res = ref_a | ref_b;
      3'd4:       ref_res = ref_a & ref_b;
      3'd6:       ref_res = ref_a ^ ref_b;
      default:    ref_res = ref_a - ref_b - {16'd0, ref_cin};
    endcase
    ref_sa = wide_i ? lhs_i[15] : lhs_i[7];
    ref_sb = wide_i ? rhs_i[15] : rhs_i[7];
    ref_sr = wide_i ? value_o[15] : value_o[7];
  end

  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    assert (value_o == (wide_i ? ref_res[15:0] : {8'h00, ref_res[7:0]}));
    assert (flags_o[15:12] == 4'hF);
    assert (flags_o[1] == 1'b1 && flags_o[3] == 1'b0 && flags_o[5] == 1'b0);
    assert (flags_o[0] == (ref_arith && (wide_i ? ref_res[16] : ref_res[8])));
    assert (flags_o[2] == ~^value_o[7:0]);
    assert (flags_o[6] == (value_o == 16'd0));
    assert (flags_o[7] == ref_sr);
    if (ref_arith) assert (flags_o[4] == (lhs_i[4] ^ rhs_i[4] ^ value_o[4]));
    else           assert (flags_o[4] == flags_i[4]);
    assert (flags_o[11] == (ref_arith && (ref_sa ^ ref_sr) && (ref_sub ? (ref_sa ^ ref_sb) : !(ref_sa ^ ref_sb))));

    cover (past_valid && !wide_i && kind_i == 3'd0 && flags_o[0] && flags_o[11]);
    cover (past_valid &&  wide_i && kind_i == 3'd5 && flags_o[0] && flags_o[11]);
    cover (past_valid &&  wide_i && kind_i == 3'd2 && flags_i[0] && flags_o[0]);
    cover (past_valid && !wide_i && kind_i == 3'd3 && flags_i[0] && flags_o[11]);
    cover (past_valid &&  kind_i == 3'd6 && flags_o[6]);
  end
endmodule
