// Combinational formal assertions and cover points for amd_am29526/27/28/29.
always @* begin
  // Three-state output enable contract (ABL-008)
  assert (f_oe_o == ((~e1_n_i) & e2_i & e3_i));

  // Datasheet p. 7-67 sample landmarks & full-table Q15 sign invariants
  if (!IS_COS && !IS_LSB) begin
    // Am29526: -sin(theta) MS byte
    if (a_i == 11'd0)    assert (f_o == 8'h00);
    if (a_i == 11'd512)  assert (f_o == 8'hA5);
    if (a_i == 11'd1024) assert (f_o == 8'h80);
    if (a_i == 11'd1536) assert (f_o == 8'hA5);
    if (a_i == 11'd2047) assert (f_o == 8'hFF);
    if (a_i != 11'd0)    assert (f_o[7] == 1'b1);
  end else if (!IS_COS && IS_LSB) begin
    // Am29527: -sin(theta) LS byte
    if (a_i == 11'd0)    assert (f_o == 8'h00);
    if (a_i == 11'd512)  assert (f_o == 8'h7E);
    if (a_i == 11'd1024) assert (f_o == 8'h00);
    if (a_i == 11'd1536) assert (f_o == 8'h7E);
    if (a_i == 11'd2047) assert (f_o == 8'hCE);
  end else if (IS_COS && !IS_LSB) begin
    // Am29528: -cos(theta) MS byte
    if (a_i == 11'd0)    assert (f_o == 8'h80);
    if (a_i == 11'd512)  assert (f_o == 8'hA5);
    if (a_i == 11'd1024) assert (f_o == 8'h00);
    if (a_i == 11'd1536) assert (f_o == 8'h5A);
    if (a_i == 11'd2047) assert (f_o == 8'h7F);
    if (a_i < 11'd1024)       assert (f_o[7] == 1'b1);
    else if (a_i == 11'd1024) assert (f_o == 8'h00);
    else                      assert (f_o[7] == 1'b0);
  end else begin
    // Am29529: -cos(theta) LS byte
    if (a_i == 11'd0)    assert (f_o == 8'h00);
    if (a_i == 11'd512)  assert (f_o == 8'h7E);
    if (a_i == 11'd1024) assert (f_o == 8'h00);
    if (a_i == 11'd1536) assert (f_o == 8'h82);
    if (a_i == 11'd2047) assert (f_o == 8'hFF);
  end

  // Non-vacuous combinational reachability covers
  cover (f_oe_o == 1'b1 && a_i == 11'd512);
  cover (f_oe_o == 1'b0 && e1_n_i);
  cover (f_oe_o == 1'b0 && !e2_i);
  cover (f_oe_o == 1'b0 && !e3_i);
  cover (a_i == 11'd2047 && f_oe_o);
end
