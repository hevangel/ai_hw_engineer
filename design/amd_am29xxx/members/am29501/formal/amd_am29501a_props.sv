// Formal properties for the Am29501A. Included inside amd_am29501a
// under `ifdef FORMAL. Single-edge design (one posedge cp): the
// commit contract is expressed with $past-sampled pre-edge values,
// the same sound pattern the Am29332 proved with k-induction. The
// ALU arithmetic itself is verified by the lockstep vectors against
// the independent integer oracle (documented scope, testplan.md).
logic past_valid = 1'b0;
logic [7:0] past_a1 = 8'h0, past_a2 = 8'h0, past_a3 = 8'h0;
logic [7:0] past_b1 = 8'h0, past_b2 = 8'h0, past_b3 = 8'h0;
logic [28:0] past_i = 29'h0;
logic [7:0] past_mi = 8'h0, past_dio = 8'h0, past_mio = 8'h0;
logic [7:0] past_alu_y = 8'h0;

// combinational contracts: port output muxes, enables, and status pins
always @* begin
  assert (dio_oe_o == ~i_i[0]);
  if (!i_i[0]) begin
    if (i_i[3:2] == 2'b00) assert (dio_o == a2_q);
    if (i_i[3:2] == 2'b01) assert (dio_o == a3_q);
    if (i_i[3:2] == 2'b10) assert (dio_o == b2_q);
    if (i_i[3:2] == 2'b11) assert (dio_o == b3_q);
  end
  assert (mio_oe_o == ~i_i[1]);
  if (!i_i[1]) begin
    if (i_i[6:4] == 3'd0) assert (mio_o == a1_q);
    if (i_i[6:4] == 3'd1) assert (mio_o == a2_q);
    if (i_i[6:4] == 3'd2) assert (mio_o == a3_q);
    if (i_i[6:4] == 3'd3) assert (mio_o == b1_q);
    if (i_i[6:4] == 3'd4) assert (mio_o == b2_q);
    if (i_i[6:4] == 3'd5) assert (mio_o == b3_q);
    if (i_i[6:4] == 3'd6) assert (mio_o == alu_y);
    if (i_i[6:4] == 3'd7) assert (mio_o == dio_i);
  end
  assert (zero_o == ~|alu_y);
  assert (seout_o == alu_s[7]);
  // operand mux identities
  if (i_i[25:23] == 3'd6) assert (alu_r == {8{sein_i}});
  if (i_i[25:23] == 3'd7) assert (alu_r == 8'h00);
  if (i_i[28:26] == 3'd6) assert (alu_s == mi_i);
  if (i_i[28:26] == 3'd7) assert (alu_s == mio_i);
  // carry-mode overrides (Table 9)
  if (i_i[20:19] == 2'b01 || i_i[20:19] == 2'b11) begin
    assert (cout_o == 1'b0);
    assert (p_o == 1'b1);
    assert (g_o == 1'b1);
  end
  if (i_i[20:19] == 2'b10) begin
    assert (cout_o == 1'b1);
    assert (g_o == 1'b0);
  end
  if (i_i[20:19] != 2'b11) begin
    assert (ovr_o == (c7 ^ cout_int));
    assert (alu_y == sum_full[7:0]);
  end else begin
    assert (ovr_o == 1'b0);
    assert (alu_y == y_logic);
  end
end

// register commit contract via $past pre-edge values
wire [7:0] a1_exp = past_i[8] ? (past_i[7] ? past_a1 : past_b3)
                              : (past_i[7] ? past_dio : past_mi);
wire [7:0] a2_exp = past_i[10] ? (past_i[9] ? past_a2 : past_a1)
                               : (past_i[9] ? past_alu_y : past_mio);
wire [7:0] a3_exp = past_i[12] ? (past_i[11] ? past_a3 : past_a2)
                               : (past_i[11] ? past_alu_y : past_mi);
wire [7:0] b1_exp = past_i[14] ? (past_i[13] ? past_b1 : past_a3)
                               : (past_i[13] ? past_dio : past_mi);
wire [7:0] b2_exp = past_i[16] ? (past_i[15] ? past_b2 : past_b1)
                               : (past_i[15] ? past_alu_y : past_mio);
wire [7:0] b3_exp = past_i[18] ? (past_i[17] ? past_b3 : past_b2)
                               : (past_i[17] ? past_alu_y : past_mi);

always @(posedge cp) begin
  if (past_valid) begin
    assert (a1_q == a1_exp);
    assert (a2_q == a2_exp);
    assert (a3_q == a3_exp);
    assert (b1_q == b1_exp);
    assert (b2_q == b2_exp);
    assert (b3_q == b3_exp);
  end
  past_valid <= 1'b1;
  past_a1 <= a1_q;
  past_a2 <= a2_q;
  past_a3 <= a3_q;
  past_b1 <= b1_q;
  past_b2 <= b2_q;
  past_b3 <= b3_q;
  past_i <= i_i;
  past_mi <= mi_i;
  past_dio <= dio_i;
  past_mio <= mio_i;
  past_alu_y <= alu_y;
end

// cover: every operation/carry-mode class, port and register source
// classes, the operand specials, and the status-pin assertions
always @(posedge cp) begin
  if (past_valid) begin
    cover (i_i[22:21] == 2'b00 && i_i[20:19] == 2'b00);
    cover (i_i[22:21] == 2'b01 && i_i[20:19] == 2'b01);
    cover (i_i[22:21] == 2'b10 && i_i[20:19] == 2'b10);
    cover (i_i[22:21] == 2'b11 && i_i[20:19] == 2'b00);
    cover (i_i[22:21] == 2'b11 && i_i[20:19] == 2'b11);  // logic
    cover (i_i[25:23] == 3'd6);  // sign-extend operand
    cover (i_i[25:23] == 3'd7);  // zero operand
    cover (i_i[28:26] == 3'd6);  // MSP operand
    cover (i_i[28:26] == 3'd7);  // LSP operand
    cover (i_i[0] == 1'b0);      // DIO driven
    cover (i_i[0] == 1'b1);      // DIO disabled
    cover (i_i[1] == 1'b0);      // MIO driven
    cover (i_i[1] == 1'b1);      // MIO disabled
    cover (i_i[6:4] == 3'd6);    // MIO from ALU
    cover (i_i[6:4] == 3'd7);    // MIO from DI
    cover (i_i[8:7] == 2'b10);   // A1 from preceding
    cover (i_i[10:9] == 2'b01);  // A2 from ALU
    cover (i_i[18:17] == 2'b11); // B3 hold
    cover (cout_o == 1'b1);
    cover (ovr_o == 1'b1);
    cover (zero_o == 1'b1);
  end
end
