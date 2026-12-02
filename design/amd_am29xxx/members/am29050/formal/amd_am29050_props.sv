// Formal properties for AMD Am29050 top-level bus & control invariants.
// Included inside amd_am29050.sv under `ifdef FORMAL.

logic formal_past_valid = 1'b0;
always @(posedge clk) begin
  formal_past_valid <= 1'b1;
end

// Assume reset is asserted on initial cycle
always @(*) begin
  if (!formal_past_valid) begin
    assume(!rst_n);
  end
end

// Combinational safety invariants (hold in every state & for k-induction)
always @(*) begin
  // Reset pin and key SPR defaults
  if (!rst_n) begin
    assert(cps_q == CPS_RESET_VAL[15:0]);
    assert(cfg_q == 6'b000001);
    assert(chc_q[0] == 1'b0);
    assert(ireq_n_o  == 1'b1);
    assert(pia_n_o   == 1'b1);
    assert(ibreq_n_o == 1'b1);
    assert(dreq_n_o  == 1'b1);
    assert(pda_n_o   == 1'b1);
    assert(dbreq_n_o == 1'b1);
    assert(bgrt_n_o  == 1'b1);
    assert(binv_n_o  == 1'b1);
    assert(lock_n_o  == 1'b1);
    assert(bus_oe_o  == 1'b0);
    assert(mserr_n_o == 1'b1);
    assert(rsn_q == 8'd0);
    assert(rmc0_q == 32'd0);
    assert(rmc1_q == 32'd0);
    assert(ibc0_q == 32'd0);
    assert(ibc1_q == 32'd0);
    assert(cc_acc_q == 32'd0);
    assert(fpu_wait_q == 1'b0);
  end

  // TEST_n=0 forces bus/data/stat outputs high-Z, while MSERR_n remains active
  if (!test_n_i) begin
    assert(bus_oe_o  == 1'b0);
    assert(d_oe_o    == 1'b0);
    assert(stat_oe_o == 1'b0);
  end
  assert(mserr_n_o == !(ms_chk_en_i && rst_n && !bgrt_q && (a_o != ms_chk_a_i)));

  // Three-state / bus grant exclusion: no internal address requests when BGRT_n=0
  if (!bgrt_n_o) begin
    assert(ireq_n_o == 1'b1);
    assert(pia_n_o  == 1'b1);
    assert(dreq_n_o == 1'b1);
    assert(pda_n_o  == 1'b1);
    assert(bus_oe_o == 1'b0);
    assert(d_oe_o   == 1'b0);
  end

  // Shared A[31:0] mutex: data requests and instruction requests never assert concurrently
  assert(!((!dreq_n_o || !pda_n_o) && (!ireq_n_o || !pia_n_o)));
  assert(!(!dreq_n_o && !pda_n_o));
  assert(!(!ireq_n_o && !pia_n_o));

  // Instruction Prefetch Buffer capacity invariant (0..4)
  assert(ipb_cnt_q <= 3'd4);

  // Parameterized member invariants (e.g. Am29005: no MMU, no BTC)
  if (!HAS_MMU) begin
    assert(if_need_itlb == 1'b0);
    assert(exec_need_dtlb == 1'b0);
    assert(mpgm_o == 2'b00);
  end
  if (!HAS_BTC) begin
    assert(branch_btc_hit == 1'b0);
  end
end

// Sequential invariants & liveness covers
always @(posedge clk) begin
  if (formal_past_valid && rst_n && $past(rst_n)) begin
    // LOCK_n blocks transition from bus-owned (!bgrt) to granted (bgrt)
    if ($past(!bgrt_q) && ($past(lock_n_o) == 1'b0)) begin
      assert(bgrt_q == 1'b0);
    end

    // WARN falling edge unmaskable trap entry contract
    if ($past(reset_exit_done_q) && $past(warn_lat_q)) begin
      assert(ops_q == $past(cps_q));
      assert(cps_q == CPS_RESET_VAL[15:0]);
      assert(pc1_q == 32'h0000_0010);
      assert(pc0_q == 32'h0000_0014);
      assert(stat_q == STAT_TRAP);
    end
  end

  if (formal_past_valid && rst_n) begin
    cover(stat_q == STAT_EXEC);
    cover(!ireq_n_o);
    cover(!dreq_n_o);
    cover(!ibreq_n_o);
    cover(!bgrt_n_o);
    cover(stat_q == STAT_TRAP);
    cover(ipb_cnt_q == 3'd4);
  end
end
