// Formal properties for the Am29027. Included inside amd_am29027 under
// `ifdef FORMAL. Single-clock design; the properties assert the
// datasheet's combinational and registered-output contracts (the CDA
// rule, EXCP level, pad enables, the read F-bus word selection and the
// 30-word save-state sequence recomputed from the internal state) and
// cover the transaction/lifecycle events. The ALU arithmetic itself is
// verified by the lockstep vectors against the independent exact-
// rational oracle (documented scope, testplan.md).

// reset assumed asserted at the start of the trace
logic past_valid = 1'b0;
always @(posedge clk_i) begin
  past_valid <= 1'b1;
end
initial assume (!reset_n_i);

// ------------------------------------------------------------ combinational contracts
always @* begin
  if (past_valid) begin
    // pad enables: all status outputs three-state on slave/oe
    assert (cda_oe_o == (!slave_i && !oe_i));
    assert (drdy_oe_o == (!slave_i && !oe_i));
    assert (derr_oe_o == (!slave_i && !oe_i));
    assert (excp_oe_o == (!slave_i && !oe_i));
    assert (mserr_o == 1'b0);
    assert (f_oe_o == (f_oe_q && !slave_i && !oe_i));

    // CDA rule (datasheet CDA section): High iff halted, or an
    // operation in progress with a completely specified pending op
    if (!slave_i && !oe_i) begin
      if (halted_q)
        assert (cda_q == 1'b1);
      else if (op_active_q && status_q[10] && spec_complete())
        assert (cda_q == 1'b1);
      else
        assert (cda_q == 1'b0);
    end

    // EXCP level: active when an unmasked exception exists and EX=1
    if (!slave_i && !oe_i) begin
      assert (excp_q == !((status_q[6]) && mode_q[46]));
    end

    // read F-bus word: the presented word must equal the registered
    // source for the outstanding read
    if (f_oe_q && read_out_valid_q && !slave_i && !oe_i) begin
      if (read_out_opt_q == 3'b000)
        assert (fbus_q == Freg_q[63:32]);
      if (read_out_opt_q == 3'b001)
        assert (fbus_q == Freg_q[31:0]);
      if (read_out_opt_q == 3'b010)
        assert (fbus_q == {25'b0, flags_q});
      if (read_out_opt_q == 3'b011)
        assert (fbus_q == {21'b0, status_q});
    end

    // save-state sequence: the presented word matches the state source
    // for the current pointer
    if (save_active_q && f_oe_q && read_out_valid_q &&
        read_out_opt_q == 3'b100 && !slave_i && !oe_i) begin
      if (save_idx_q == 5'd0) assert (fbus_q == I_q);
      if (save_idx_q == 5'd1) assert (fbus_q == IT_q);
      if (save_idx_q == 5'd2) assert (fbus_q == R_q[31:0]);
      if (save_idx_q == 5'd3) assert (fbus_q == R_q[63:32]);
      if (save_idx_q == 5'd4) assert (fbus_q == S_q[31:0]);
      if (save_idx_q == 5'd5) assert (fbus_q == S_q[63:32]);
      if (save_idx_q == 5'd6) assert (fbus_q == RT_q[31:0]);
      if (save_idx_q == 5'd7) assert (fbus_q == RT_q[63:32]);
      if (save_idx_q == 5'd8) assert (fbus_q == ST_q[31:0]);
      if (save_idx_q == 5'd9) assert (fbus_q == ST_q[63:32]);
      if (save_idx_q == 5'd10) assert (fbus_q == {21'b0, status_q});
      if (save_idx_q == 5'd11) assert (fbus_q == prec_q);
      if (save_idx_q == 5'd12) assert (fbus_q == RF_q[0][31:0]);
      if (save_idx_q == 5'd13) assert (fbus_q == RF_q[0][63:32]);
      if (save_idx_q == 5'd14) assert (fbus_q == RF_q[1][31:0]);
      if (save_idx_q == 5'd15) assert (fbus_q == RF_q[1][63:32]);
      if (save_idx_q == 5'd16) assert (fbus_q == RF_q[2][31:0]);
      if (save_idx_q == 5'd17) assert (fbus_q == RF_q[2][63:32]);
      if (save_idx_q == 5'd18) assert (fbus_q == RF_q[3][31:0]);
      if (save_idx_q == 5'd19) assert (fbus_q == RF_q[3][63:32]);
      if (save_idx_q == 5'd20) assert (fbus_q == RF_q[4][31:0]);
      if (save_idx_q == 5'd21) assert (fbus_q == RF_q[4][63:32]);
      if (save_idx_q == 5'd22) assert (fbus_q == RF_q[5][31:0]);
      if (save_idx_q == 5'd23) assert (fbus_q == RF_q[5][63:32]);
      if (save_idx_q == 5'd24) assert (fbus_q == RF_q[6][31:0]);
      if (save_idx_q == 5'd25) assert (fbus_q == RF_q[6][63:32]);
      if (save_idx_q == 5'd26) assert (fbus_q == RF_q[7][31:0]);
      if (save_idx_q == 5'd27) assert (fbus_q == RF_q[7][63:32]);
      if (save_idx_q == 5'd28) assert (fbus_q == mode_q[31:0]);
      if (save_idx_q == 5'd29) assert (fbus_q == mode_q[63:32]);
    end
  end
end

// ------------------------------------------------------------ covers
logic [7:0] cov = 8'b0;
always @(posedge clk_i) begin
  if (past_valid && !slave_i && !oe_i) begin
    // transaction types
    if (dreqt1_i && binv_i && !dreq_i && !rw_i) begin
      if (opt_i == 3'b000) cov[0] <= 1'b1;  // write operand R
      if (opt_i == 3'b001) cov[1] <= 1'b1;  // write operand S
      if (opt_i == 3'b010) cov[2] <= 1'b1;  // write operands R,S
      if (opt_i == 3'b011) cov[3] <= 1'b1;  // write mode
      if (opt_i == 3'b100) cov[4] <= 1'b1;  // write status
      if (opt_i == 3'b101) cov[5] <= 1'b1;  // write precisions
      if (opt_i == 3'b110) cov[6] <= 1'b1;  // write instruction
      if (opt_i == 3'b111) cov[7] <= 1'b1;  // advance temps
    end
  end
end

cover property (@(posedge clk_i) past_valid && cov[7]);
cover property (@(posedge clk_i) past_valid && cov[3]);
cover property (@(posedge clk_i) past_valid && cov[6] && dreqt0_i);

// operation lifecycle
cover property (@(posedge clk_i) past_valid && op_active_q &&
                !mode_q[20]);                       // flow-through run
cover property (@(posedge clk_i) past_valid && op_active_q &&
                mode_q[20]);                        // pipeline run
cover property (@(posedge clk_i) past_valid && halted_q);  // halt on error
cover property (@(posedge clk_i) past_valid && read_out_valid_q &&
                read_out_opt_q == 3'b100);          // save state running
cover property (@(posedge clk_i) past_valid && save_active_q &&
                save_idx_q == 5'd29);               // save last word
cover property (@(posedge clk_i) past_valid && read_out_valid_q &&
                read_out_opt_q == 3'b001 && lsb_armed_q);  // LSBs armed
cover property (@(posedge clk_i) past_valid && op_active_q &&
                dummy_q);                            // retimed op
