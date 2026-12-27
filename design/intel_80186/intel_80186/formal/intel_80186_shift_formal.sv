`timescale 1ns / 1ps
module intel_80186_shift_formal (
    input  logic        clk,
    input  logic        wide_i,
    input  logic [2:0]  kind_i,
    input  logic [15:0] value_i,
    input  logic [15:0] flags_i,
    input  logic [7:0]  raw_cnt_i,
    output logic [15:0] value_o,
    output logic [15:0] flags_o
);
  logic [15:0] shl_val, shl_flg;

  intel_80186_shift dut (.*);
  intel_80186_shift ref_shl (
      .wide_i(wide_i), .kind_i(3'd4), .value_i(value_i), .flags_i(flags_i),
      .value_o(shl_val), .flags_o(shl_flg)
  );

  logic [4:0] masked_cnt;
  logic [15:0] arch_val, arch_flg;
  assign masked_cnt = raw_cnt_i[4:0];
  assign arch_val   = (masked_cnt == 5'd0) ? (wide_i ? value_i : {8'h00, value_i[7:0]}) : value_o;
  assign arch_flg   = (masked_cnt == 5'd0) ? ((flags_i & 16'h0FD5) | 16'hF002) : flags_o;

  logic sign_in, sign_out;
  logic past_valid = 1'b0;
  assign sign_in  = wide_i ? value_i[15] : value_i[7];
  assign sign_out = wide_i ? value_o[15] : value_o[7];

  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    assert (flags_o[15:12] == 4'hF);
    if (!wide_i) assert (value_o[15:8] == 8'h00);
    // 80186 /6 MUST match SHL (/4) identically for all inputs
    if (kind_i == 3'd6) begin
      assert (value_o == shl_val);
      assert (flags_o == shl_flg);
    end
    // Bit-step exactness
    case (kind_i)
      3'd0: assert (flags_o[0] == sign_in && flags_o[11] == (sign_out ^ flags_o[0]));
      3'd1: assert (flags_o[0] == value_i[0] && flags_o[11] == (sign_in ^ value_i[0]));
      3'd2: assert (flags_o[0] == sign_in && value_o[0] == flags_i[0] && flags_o[11] == (sign_out ^ flags_o[0]));
      3'd3: assert (flags_o[0] == value_i[0] && sign_out == flags_i[0] && flags_o[11] == (sign_in ^ flags_i[0]));
      3'd4, 3'd6: assert (flags_o[0] == sign_in && value_o[0] == 1'b0 && flags_o[11] == (sign_out ^ flags_o[0]));
      3'd5: assert (flags_o[0] == value_i[0] && sign_out == 1'b0 && flags_o[11] == sign_in);
      3'd7: assert (flags_o[0] == value_i[0] && sign_out == sign_in && flags_o[11] == 1'b0);
    endcase
    // Masking count == 0 (e.g. raw_cnt=0x20) leaves value & flags untouched
    if (raw_cnt_i[4:0] == 5'd0) begin
      assert (arch_val == (wide_i ? value_i : {8'h00, value_i[7:0]}));
      assert (arch_flg == ((flags_i & 16'h0FD5) | 16'hF002));
    end

    cover (past_valid && kind_i == 3'd6 && wide_i && flags_o[0]);
    cover (past_valid && raw_cnt_i == 8'h20 && flags_i[0]);
    cover (past_valid && kind_i == 3'd7 && !wide_i && value_i[7] && flags_o[7]);
    cover (past_valid && kind_i == 3'd3 && wide_i && flags_o[11]);
  end
endmodule
