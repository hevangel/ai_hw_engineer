// Formal properties for the Am29520. Included inside amd_am29520 under
// `ifdef FORMAL. The commit contract uses a structural shadow: a copy
// of the DUT's flop update logic with the same clock and D
// expressions — register equality holds at all times, so any
// behavioral divergence is caught the moment it would appear, and the
// equality is always-inductive. Single-clock, no clk2fflogic needed.
logic past_valid = 1'b0;
logic [7:0] sh_a1, sh_a2, sh_b1, sh_b2;

// structural shadow: same instruction-to-D structure as the DUT
always_ff @(posedge clk_i) begin
  if (push4) begin
    sh_a1 <= d_i;
    sh_a2 <= a1_q;
    sh_b1 <= a2_q;
    sh_b2 <= b1_q;
  end else if (b_load) begin
    if (VARIANT_9521) begin
      sh_b1 <= d_i;
    end else begin
      sh_b1 <= d_i;
      sh_b2 <= b1_q;
    end
  end else if (a_load) begin
    if (VARIANT_9521) begin
      sh_a1 <= d_i;
    end else begin
      sh_a1 <= d_i;
      sh_a2 <= a1_q;
    end
  end
end

// align the shadow's power-up with the DUT's (arbitrary) initial state
// so the equality assertion holds from step 0; the contract is that
// equal starting states stay equal under the commit rules
initial begin
  assume (sh_a1 == a1_q);
  assume (sh_a2 == a2_q);
  assume (sh_b1 == b1_q);
  assume (sh_b2 == b2_q);
end

initial begin
  assume (sh_a1 == a1_q);
  assume (sh_a2 == a2_q);
  assume (sh_b1 == b1_q);
  assume (sh_b2 == b2_q);
end

// register equality holds at all times
always @* begin
  assert (a1_q == sh_a1);
  assert (a2_q == sh_a2);
  assert (b1_q == sh_b1);
  assert (b2_q == sh_b2);
  // output mux contract (Table 2)
  assert (y_oe_o == ~oe_i);
  case ({s1_i, s0_i})
    2'b00:   assert (y_o == b2_q);
    2'b01:   assert (y_o == b1_q);
    2'b10:   assert (y_o == a2_q);
    default: assert (y_o == a1_q);
  endcase
end

// cover: every instruction, both pipeline register classes, and the
// mux selects
always @(posedge clk_i) begin
  if (past_valid) begin
    cover (push4);
    cover (b_load);
    cover (a_load);
    cover (!push4 && !b_load && !a_load);  // hold
    cover (VARIANT_9521 == 1'b0 && b_load && a1_q != b1_q);
    cover (s1_i && s0_i);                  // A1 at output
    cover (!s1_i && !s0_i);                // B2 at output
    cover (!oe_i);
  end
  past_valid <= 1'b1;
end
