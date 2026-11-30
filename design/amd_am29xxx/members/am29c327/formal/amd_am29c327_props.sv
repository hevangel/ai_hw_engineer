// Formal properties for AMD Am29C327 wrapper, included inside amd_am29c327
// under `ifdef FORMAL.
//
// Proves the 8 input bus demux modes (M16..M14) with dual-edge RT/ST temp
// capture (M15=0 negedge, M15=1 posedge), enable/hold contracts across R, S, I,
// F, Status, Mode, RF[0..7], flow-through vs 1-pipe/2-pipe MAC mux & T
// override (M20..M19), FSEL MSW/LSW output mux, OEF/OES/SLAVE pad controls,
// and Master/Slave error comparator.

// Deterministic alternating clock schedule for clk2fflogic (step 0: 0, step 1: 1, ...)
logic fml_past_valid = 1'b0;
logic fml_clk_prev   = 1'b0;
always @($global_clock) begin
  fml_past_valid <= 1'b1;
  fml_clk_prev   <= clk_i;
end
always @* begin
  if (!fml_past_valid) assume (clk_i == 1'b0);
  else                 assume (clk_i == ~fml_clk_prev);
end

logic        exp_neg_valid = 1'b0;
logic [31:0] exp_rt_neg = 32'h0, exp_st_neg = 32'h0;

logic        exp_pos_valid = 1'b0;
logic [31:0] exp_rt_pos = 32'h0, exp_st_pos = 32'h0;
logic [31:0] exp_mode   = 32'h0;
logic [63:0] exp_r      = 64'h0, exp_s      = 64'h0, exp_f = 64'h0;
logic        exp_rp     = 1'b0,  exp_sp     = 1'b0;
logic [29:0] exp_i      = 30'h0;
logic [6:0]  exp_status = 7'h0;

logic [29:0] exp_s1_instr = 30'h0, exp_s2_instr = 30'h0;
logic [63:0] exp_s1_pw = 64'h0, exp_s1_qw = 64'h0, exp_s1_tw = 64'h0;
logic        exp_s1_pp = 1'b0,  exp_s1_qp = 1'b0,  exp_s1_tp = 1'b0;
logic [63:0] exp_s2_pw = 64'h0, exp_s2_qw = 64'h0, exp_s2_tw = 64'h0;
logic        exp_s2_pp = 1'b0,  exp_s2_qp = 1'b0,  exp_s2_tp = 1'b0;

(* anyconst *) logic [2:0] sym_rf_idx;
logic [63:0] exp_rf_slot  = 64'h0;
logic        exp_rfp_slot = 1'b0;
wire [63:0]  prop_f_mux   = mode_q[17] ? `AR_WORD(alu_res) : f_q;

// Combinational datapath, pipeline mux, output split, and comparator contracts.
always @* begin
  assert (rt_eff == (mode_q[15] ? rt_pos_q : rt_neg_q));
  assert (st_eff == (mode_q[15] ? st_pos_q : st_neg_q));

  case (mode_q[16:14])
    3'd0, 3'd2: begin
      assert (r_next == {r_i, rt_eff});
      assert (s_next == {s_i, st_eff});
    end
    3'd1, 3'd3: begin
      assert (r_next == {rt_eff, r_i});
      assert (s_next == {st_eff, s_i});
    end
    3'd4, 3'd6: begin
      assert (r_next == {rt_eff, st_eff});
      assert (s_next == {r_i, s_i});
    end
    default: begin
      assert (r_next == {r_i, s_i});
      assert (s_next == {rt_eff, st_eff});
    end
  endcase

  if (!mode_q[20]) begin
    assert (alu_instr == i_q);
    assert (alu_pw == pw_cur && alu_qw == qw_cur && alu_tw == tw_cur);
    assert (alu_pp == pp_cur && alu_qp == qp_cur && alu_tp == tp_cur);
    assert (!alu_t_ov_valid);
  end else if (mode_pl2 && s2_is_mac) begin
    assert (alu_instr == s2_instr_q);
    assert (alu_pw == s2_pw_q && alu_qw == s2_qw_q && alu_tw == s2_tw_q);
    assert (alu_pp == s2_pp_q && alu_qp == s2_qp_q && alu_tp == s2_tp_q);
    assert (!alu_t_ov_valid);
  end else if (mode_pl1 && s1_is_mac) begin
    assert (alu_instr == s1_instr_q);
    assert (alu_pw == s1_pw_q && alu_qw == s1_qw_q && alu_tw == s1_tw_q);
    assert (alu_pp == s1_pp_q && alu_qp == s1_qp_q && alu_tp == s1_tp_q);
    assert (alu_t_ov_valid);
  end else begin
    assert (alu_instr == s1_instr_q);
    assert (alu_pw == s1_pw_q && alu_qw == s1_qw_q && alu_tw == s1_tw_q);
    assert (alu_pp == s1_pp_q && alu_qp == s1_qp_q && alu_tp == s1_tp_q);
    assert (!alu_t_ov_valid);
  end

  assert (f_o == (fsel_i ? prop_f_mux[63:32] : prop_f_mux[31:0]));
  assert (flags_o == (mode_q[18] ? `AR_FLAGS(alu_res) : status_q));
  assert (f_oe_o == (slave_n_i && !oef_n_i));
  assert (flags_oe_o == (slave_n_i && !oes_n_i));
  assert (mserr_o == ((!oef_n_i && (f_ext_i != f_o)) ||
                      (!oes_n_i && (flags_ext_i != flags_o))));
end

// Negative-edge temp register shadow check (M15=0 path).
always @(negedge clk_i) begin
  if (exp_neg_valid) begin
    assert (rt_neg_q == exp_rt_neg);
    assert (st_neg_q == exp_st_neg);
  end
  exp_neg_valid <= 1'b1;
  exp_rt_neg    <= r_i;
  exp_st_neg    <= s_i;
end

// Positive-edge register, mode, pipeline, and RF commit shadow check.
always @(posedge clk_i) begin
  if (exp_pos_valid) begin
    assert (rt_pos_q   == exp_rt_pos);
    assert (st_pos_q   == exp_st_pos);
    assert (mode_q     == exp_mode);
    assert (r_q        == exp_r);
    assert (rp_q       == exp_rp);
    assert (s_q        == exp_s);
    assert (sp_q       == exp_sp);
    assert (i_q        == exp_i);
    assert (f_q        == exp_f);
    assert (status_q   == exp_status);
    assert (s1_instr_q == exp_s1_instr);
    assert (s1_pw_q    == exp_s1_pw);
    assert (s1_qw_q    == exp_s1_qw);
    assert (s1_tw_q    == exp_s1_tw);
    assert (s1_pp_q    == exp_s1_pp);
    assert (s1_qp_q    == exp_s1_qp);
    assert (s1_tp_q    == exp_s1_tp);
    assert (s2_instr_q == exp_s2_instr);
    assert (s2_pw_q    == exp_s2_pw);
    assert (s2_qw_q    == exp_s2_qw);
    assert (s2_tw_q    == exp_s2_tw);
    assert (s2_pp_q    == exp_s2_pp);
    assert (s2_qp_q    == exp_s2_qp);
    assert (s2_tp_q    == exp_s2_tp);
    assert (rf_q[sym_rf_idx]  == exp_rf_slot);
    assert (rfp_q[sym_rf_idx] == exp_rfp_slot);
  end

  exp_pos_valid <= 1'b1;
  exp_rt_pos    <= r_i;
  exp_st_pos    <= s_i;
  exp_mode      <= (`IN_CO(i_q) == 5'b11111) ? r_i : mode_q;
  exp_r         <= !enr_n_i ? r_next : r_q;
  exp_rp        <= !enr_n_i ? sdr_i  : rp_q;
  exp_s         <= !ens_n_i ? s_next : s_q;
  exp_sp        <= !ens_n_i ? sds_i  : sp_q;
  exp_i         <= !eni_n_i ? {instr_i[4:0], instr_i[5], instr_i[13:6], sdf_i, rm_i, psel_i, qsel_i, tsel_i} : i_q;

  exp_s1_instr  <= i_q;
  exp_s1_pw     <= pw_cur;
  exp_s1_qw     <= qw_cur;
  exp_s1_tw     <= tw_cur;
  exp_s1_pp     <= pp_cur;
  exp_s1_qp     <= qp_cur;
  exp_s1_tp     <= tp_cur;

  exp_s2_instr  <= s1_instr_q;
  exp_s2_pw     <= s1_pw_q;
  exp_s2_qw     <= s1_qw_q;
  exp_s2_tw     <= s1_is_mac ? tw_cur : s1_tw_q;
  exp_s2_pp     <= s1_pp_q;
  exp_s2_qp     <= s1_qp_q;
  exp_s2_tp     <= s1_is_mac ? tp_cur : s1_tp_q;

  exp_f         <= !enf_n_i ? `AR_WORD(alu_res) : f_q;
  exp_status    <= `AR_FLAGS(alu_res);
  if (!enrf_n_i && rfsel_i == sym_rf_idx) begin
    exp_rf_slot  <= `AR_WORD(alu_res);
    exp_rfp_slot <= `AR_SINGLE(alu_res);
  end else begin
    exp_rf_slot  <= rf_q[sym_rf_idx];
    exp_rfp_slot <= rfp_q[sym_rf_idx];
  end

  if (exp_pos_valid) begin
    // Cover all 8 input bus demux configurations, temp edges, pipeline modes, FT, pads, MSERR.
    cover (mode_q[16:14] == 3'd0 && exp_neg_valid);
    cover (mode_q[16:14] == 3'd1);
    cover (mode_q[16:14] == 3'd2);
    cover (mode_q[16:14] == 3'd3);
    cover (mode_q[16:14] == 3'd4);
    cover (mode_q[16:14] == 3'd5);
    cover (mode_q[16:14] == 3'd6);
    cover (mode_q[16:14] == 3'd7);
    cover (`IN_CO(i_q) == 5'b11111);
    cover (!mode_q[20] && mode_q[17] && mode_q[18]);
    cover (mode_pl1 && s1_is_mac && alu_t_ov_valid);
    cover (mode_pl2 && s2_is_mac);
    cover (fsel_i && f_oe_o && flags_oe_o && !mserr_o);
    cover (!fsel_i && mserr_o && !slave_n_i);
  end
end
