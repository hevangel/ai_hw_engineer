// Formal properties for amd_am29524 (parameterized over VARIANT_9525).
logic past_valid = 1'b0;
logic [7:0] sh_a0, sh_a1, sh_a2, sh_a3, sh_a4, sh_a5, sh_a6, sh_a7;
logic [7:0] sh_b0, sh_b1, sh_b2, sh_b3, sh_b4, sh_b5, sh_b6, sh_b7;

always_ff @(posedge clk_i) begin
  if (push_all) begin
    sh_a0 <= d_i;
    sh_a1 <= a0_q; sh_a2 <= a1_q; sh_a3 <= a2_q;
    sh_a4 <= a3_q; sh_a5 <= a4_q; sh_a6 <= a5_q;
    sh_b1 <= b0_q; sh_b2 <= b1_q; sh_b3 <= b2_q;
    sh_b4 <= b3_q; sh_b5 <= b4_q; sh_b6 <= b5_q;
    if (VARIANT_9525) begin
      sh_a7 <= a6_q;
      sh_b0 <= a7_q;
      sh_b7 <= b6_q;
    end else begin
      sh_b0 <= a6_q;
      sh_a7 <= 8'h00;
      sh_b7 <= 8'h00;
    end
  end else if (shift_b) begin
    sh_b0 <= d_i;
    sh_b1 <= b0_q; sh_b2 <= b1_q; sh_b3 <= b2_q;
    sh_b4 <= b3_q; sh_b5 <= b4_q; sh_b6 <= b5_q;
    if (VARIANT_9525) begin
      sh_b7 <= b6_q;
    end else begin
      sh_a7 <= 8'h00;
      sh_b7 <= 8'h00;
    end
  end else if (shift_a) begin
    sh_a0 <= d_i;
    sh_a1 <= a0_q; sh_a2 <= a1_q; sh_a3 <= a2_q;
    sh_a4 <= a3_q; sh_a5 <= a4_q; sh_a6 <= a5_q;
    if (VARIANT_9525) begin
      sh_a7 <= a6_q;
    end else begin
      sh_a7 <= 8'h00;
      sh_b7 <= 8'h00;
    end
  end
end

initial begin
  assume (sh_a0 == a0_q && sh_a1 == a1_q && sh_a2 == a2_q && sh_a3 == a3_q);
  assume (sh_a4 == a4_q && sh_a5 == a5_q && sh_a6 == a6_q && sh_a7 == a7_q);
  assume (sh_b0 == b0_q && sh_b1 == b1_q && sh_b2 == b2_q && sh_b3 == b3_q);
  assume (sh_b4 == b4_q && sh_b5 == b5_q && sh_b6 == b6_q && sh_b7 == b7_q);
end

always @* begin
  assert (a0_q == sh_a0 && a1_q == sh_a1 && a2_q == sh_a2 && a3_q == sh_a3);
  assert (a4_q == sh_a4 && a5_q == sh_a5 && a6_q == sh_a6 && a7_q == sh_a7);
  assert (b0_q == sh_b0 && b1_q == sh_b1 && b2_q == sh_b2 && b3_q == sh_b3);
  assert (b4_q == sh_b4 && b5_q == sh_b5 && b6_q == sh_b6 && b7_q == sh_b7);
  assert (y_oe_o == ~oe_i);
  case ({s3_i, s2_i, s1_i, s0_i})
    4'h0: assert (y_o == a0_q);
    4'h1: assert (y_o == a1_q);
    4'h2: assert (y_o == a2_q);
    4'h3: assert (y_o == a3_q);
    4'h4: assert (y_o == a4_q);
    4'h5: assert (y_o == a5_q);
    4'h6: assert (y_o == a6_q);
    4'h7: assert (y_o == (VARIANT_9525 ? a7_q : 8'h00));
    4'h8: assert (y_o == b0_q);
    4'h9: assert (y_o == b1_q);
    4'hA: assert (y_o == b2_q);
    4'hB: assert (y_o == b3_q);
    4'hC: assert (y_o == b4_q);
    4'hD: assert (y_o == b5_q);
    4'hE: assert (y_o == b6_q);
    4'hF: assert (y_o == (VARIANT_9525 ? b7_q : d_i));
  endcase
end

always @(posedge clk_i) begin
  if (past_valid) begin
    cover (push_all);
    cover (shift_b);
    cover (shift_a);
    cover (!push_all && !shift_b && !shift_a);
    cover ({s3_i, s2_i, s1_i, s0_i} == 4'h7 && !oe_i);
    cover ({s3_i, s2_i, s1_i, s0_i} == 4'hF && !oe_i && d_i != b6_q);
    cover (oe_i);
    cover (VARIANT_9525 ? (b7_q != 8'h00) : (b6_q != 8'h00));
  end
  past_valid <= 1'b1;
end
