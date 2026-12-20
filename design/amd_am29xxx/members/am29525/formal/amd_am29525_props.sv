// Top-level checks confirming Am29525 exposes A7 (slot 7) and B7 (slot 15)
always @* begin
  assert (y_oe_o == ~oe_i);
  if ({s3_i, s2_i, s1_i, s0_i} == 4'h7) assert (y_o == form_a7_o);
  if ({s3_i, s2_i, s1_i, s0_i} == 4'hF) assert (y_o == form_b7_o);
end

always @(posedge clk_i) begin
  cover (form_a7_o != 8'h00);
  cover (form_b7_o != 8'h00);
end
