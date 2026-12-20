// Formal properties for the Am29337. Included inside amd_am29337 under
// `ifdef FORMAL. Single-edge design (one posedge cp): the commit
// contract is expressed with $past-sampled pre-edge values, the same
// sound pattern the Am29501A proved with k-induction. The comparator
// arithmetic is additionally verified by the lockstep vectors against
// the independent integer oracle (documented scope, testplan.md).
logic past_valid = 1'b0;
logic [15:0] past_l = 16'h0, past_u = 16'h0;
logic        past_enl = 1'b0, past_enu = 1'b0;
logic [15:0] past_d = 16'h0;

// combinational contracts: the Table 1 carry semantics, the
// signed/unsigned selection, and the Table 2 OOB gate — checked
// against independently recomputed comparisons
wire ref_lt_l = signed_i ? ($signed(l_q) <  $signed(d_i)) : (l_q <  d_i);
wire ref_le_l = signed_i ? ($signed(l_q) <= $signed(d_i)) : (l_q <= d_i);
wire ref_lt_u = signed_i ? ($signed(d_i) <  $signed(u_q)) : (d_i <  u_q);
wire ref_le_u = signed_i ? ($signed(d_i) <= $signed(u_q)) : (d_i <= u_q);
wire ref_col = cil_i ? ref_le_l : ref_lt_l;
wire ref_cou = ciu_i ? ref_le_u : ref_lt_u;

always @* begin
  assert (col_o == ref_col);
  assert (cou_o == ref_cou);
  assert (oob_o == !(ref_col && ref_cou));
end

// limit register capture: active-HIGH enables at the CP rising edge
wire [15:0] l_exp = past_enl ? past_d : past_l;
wire [15:0] u_exp = past_enu ? past_d : past_u;

always @(posedge cp) begin
  if (past_valid) begin
    assert (l_q == l_exp);
    assert (u_q == u_exp);
  end
  past_valid <= 1'b1;
  past_l <= l_q;
  past_u <= u_q;
  past_enl <= enl_i;
  past_enu <= enu_i;
  past_d <= d_i;
end

// cover: every Table 1 row, both compare modes, the region outcomes,
// both load enables and their combination
always @(posedge cp) begin
  if (past_valid) begin
    cover (cil_i == 1'b0 && ciu_i == 1'b0);
    cover (cil_i == 1'b0 && ciu_i == 1'b1);
    cover (cil_i == 1'b1 && ciu_i == 1'b0);
    cover (cil_i == 1'b1 && ciu_i == 1'b1);
    cover (signed_i == 1'b1);
    cover (signed_i == 1'b0);
    cover (col_o == 1'b1 && cou_o == 1'b1);   // in bounds
    cover (col_o == 1'b0 && cou_o == 1'b1);   // at/below lower
    cover (col_o == 1'b1 && cou_o == 1'b0);   // at/above upper
    cover (col_o == 1'b0 && cou_o == 1'b0);   // impossible combination
    cover (oob_o == 1'b1);
    cover (enl_i == 1'b1);
    cover (enu_i == 1'b1);
    cover (enl_i == 1'b1 && enu_i == 1'b1);
    cover (enl_i == 1'b0 && enu_i == 1'b0);   // both hold
  end
end
