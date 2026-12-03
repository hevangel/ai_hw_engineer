// Included inside intel_8080_native under FORMAL. Pin-level machine-cycle contract of the
// native top (manual pp. 2-6..2-14, Table 2-1 status words). Input assumptions are explicit:
// READY is never low for three consecutive clocks and HOLD is never high for more than five
// consecutive clocks (bounded-progress environment), RESET is applied for the first clocks.
`ifdef FORMAL
  logic fv_past_valid = 0;
  logic [1:0] fv_rst_cycles = 0;
  logic fv_rdy1 = 1, fv_rdy2 = 1;
  logic [2:0] fv_hold_run = 0;
  logic fv_wr_done = 0, fv_stepped = 0, fv_last_ei = 0, fv_xthl_hi = 0;
  logic [5:0] fv_nosync = 0;

  function automatic logic fv_legal_status(input logic [7:0] s);
    fv_legal_status = s == 8'ha2 || s == 8'h82 || s == 8'h86 || s == 8'h00 || s == 8'h04 ||
        s == 8'h42 || s == 8'h10 || s == 8'h8a || s == 8'h23 || s == 8'h2b || s == 8'h03;
  endfunction
  function automatic logic fv_alias(input logic [7:0] b);
    fv_alias = b == 8'h08 || b == 8'h10 || b == 8'h18 || b == 8'h20 || b == 8'h28 || b == 8'h30 ||
        b == 8'h38 || b == 8'hcb || b == 8'hd9 || b == 8'hdd || b == 8'hed || b == 8'hfd;
  endfunction

  always_ff @(posedge clk) begin
    fv_past_valid <= 1'b1;
    if (fv_rst_cycles < 2'd2) begin assume (reset_i); fv_rst_cycles <= fv_rst_cycles + 2'd1; end
    // environment: bounded waits and bounded hold requests
    fv_rdy2 <= fv_rdy1; fv_rdy1 <= ready_i;
    assume (ready_i || fv_rdy1 || fv_rdy2 || reset_i);
    fv_hold_run <= hold_i ? (fv_hold_run == 3'd7 ? 3'd7 : fv_hold_run + 3'd1) : 3'd0;
    assume (!(hold_i && fv_hold_run >= 3'd5));
    // bookkeeping for sequence properties
    if (wr_n_o && fv_past_valid && $past(!wr_n_o)) fv_wr_done <= 1'b1;
    if (core_step) fv_stepped <= 1'b1;
    if (sync_o) begin fv_wr_done <= 1'b0; fv_stepped <= 1'b0; end
    if (retire_o) fv_last_ei <= op_q == 8'hfb;
    if (sync_o || hlda_o || ts == S_TWH || reset_q) fv_nosync <= 6'd0; else fv_nosync <= fv_nosync + 6'd1;
    if (ts == S_T3 && wr_cyc && op_q == 8'he3 && !m1_cyc && mc == 3'd4) fv_xthl_hi <= 1'b1;
    if (m1_cyc && ts == S_T3) fv_xthl_hi <= 1'b0;

    if (fv_past_valid && !reset_q && !$past(reset_q)) begin
      // ---- legal T-state progression
      if ($past(ts) == S_RST) assert (ts == S_T1 || ts == S_RST);
      if ($past(ts) == S_T1) assert (ts == S_T2);
      if ($past(ts) == S_T2 || $past(ts) == S_TW) assert (ts == S_T3 || ts == S_TW || ts == S_TWH);
      if ($past(ts) == S_T3) assert (ts == S_T4 || ts == S_T1 || ts == S_TH || ts == S_TI);
      if ($past(ts) == S_T4) assert (ts == S_T5 || ts == S_T1 || ts == S_TH || ts == S_TI);
      if ($past(ts) == S_T5) assert (ts == S_T1 || ts == S_TH || ts == S_TI);
      if ($past(ts) == S_TI) assert (ts == S_TI || ts == S_T1 || ts == S_TH);
      if ($past(ts) == S_TH) assert (ts == S_TH || ts == S_T1 || ts == S_TI || ts == S_TWH);
      if ($past(ts) == S_TWH) assert (ts == S_TWH || ts == S_T1 || ts == S_TH);
      assert (ts <= S_TWH);
      // TW only after READY low in T2/TW; T3 only after READY high
      if (($past(ts) == S_T2 || $past(ts) == S_TW) && !$past(halt_cyc)) assert (ts == ($past(ready_i) ? S_T3 : S_TW));
      // ---- SYNC only in T1, one state long, status driven
      assert (sync_o == (ts == S_T1));
      if ($past(sync_o)) assert (!sync_o && ts == S_T2);
      // ---- HLDA rises only at legal boundaries, with a HOLD request behind it
      if (hlda_o && !$past(hlda_o)) begin
        assert ($past(hold_i) || $past(hold_lat));
        assert (($past(ts) == S_T2 || $past(ts) == S_TW) && !wr_cyc && ts == S_T3 ||
                $past(ts) == S_T3 || $past(ts) == S_TI || $past(ts) == S_TWH);
      end
      if ($past(hlda_o) && !hlda_o) assert ($past(ts) == S_TH && !$past(hold_i));
      if ($past(ts == S_TH && !hold_i)) assert (!hlda_o);
      // ---- bus float: only from the second HLDA state, with every strobe idle
      if (float_q) assert (hlda_o);
      if (ts == S_T1 || ts == S_T2 || ts == S_TWH || ts == S_RST) assert (!hlda_o);
      if (ts == S_TH) assert (hlda_o);
      // invariants of the HOLD latch (needed for induction)
      if (hold_lat) assert (ts == S_T3 || ts == S_T4 || ts == S_T5 || ts == S_TI);
      if (hold_lat && ts != S_T3) assert (hlda_o);
      if (hold_lat && ts == S_T3) assert (hlda_o || wr_cyc);
      if (!a_oe_o) assert (hlda_o && $past(hlda_o));
      if (hlda_o && $past(hlda_o)) assert (!a_oe_o && !d_oe_o && !sync_o && !dbin_o && wr_n_o);
      // ---- no write repeat: WR_n falls once per write cycle
      assert (!(!wr_n_o && fv_wr_done));
      // ---- one core transfer per machine cycle (bounded check: history variable)
`ifndef FV_PROVE
      assert (!(core_step && fv_stepped && !sync_o));
`endif
      // ---- INTA never directly after EI (bounded check only: needs a core-internal invariant)
`ifndef FV_PROVE
      if (ts == S_T1 && (d_o == 8'h23 || d_o == 8'h2b)) assert (!(retire_o ? op_q == 8'hfb : fv_last_ei));
`endif
      // ---- HALT wake
      if ($past(ts == S_TWH && !hold_i && irq_la)) assert (ts == S_T1);
      if ($past(ts == S_TWH) && ts == S_T1) assert ($past(c_req || irq_la));
      // ---- progress under the bounded READY/HOLD environment
`ifndef FV_PROVE
      assert (fv_nosync < 6'd24);
`endif
    end
    if (fv_past_valid && !reset_q) begin
      // ---- status byte and data bus ownership
      if (ts == S_T1) begin
        assert (fv_legal_status(d_o));
        assert (d_oe_o == !float_q);
        assert (a_oe_o == !float_q);
      end
      if (ts == S_T1 && halt_new) assert (d_o == 8'h8a);
      if (ts == S_T1 && irq_la && !halt_new && !c_req) assert (d_o == 8'h23 || d_o == 8'h2b);
      // ---- sequencer prediction equals the core's own BOUNDARY decision. When T1 starts
      // with the core still in BOUNDARY, t1_status is computed from int_q/INTE/EI delay/halt
      // in parallel with the core; on the next edge the core must request exactly that cycle
      // (fetch A2h or INTA 23h/2Bh), or stay idle for the predicted halt cycle.
      // Bounded check (BMC depth 32 from reset): induction would need the core-internal
      // EI-delay/opcode correspondence. tb_native and tb_software -DNATIVE repeat this check
      // on every T1 of every native simulation (pin_predict_check).
`ifndef FV_PROVE
      if (fv_past_valid && $past(!reset_q) && $past(ts == S_T1 && !c_req)) begin
        // halt cycle: the core stays halted, or (INT already pending) has begun the 2Bh INTA
        if ($past(halt_new)) assert ((!c_req && c_halted) || (c_req && c_status == 8'h2b));
        else assert (c_req && c_status == $past(t1_status) && c_addr == $past(c_addr) &&
                     c_intack == $past(t1_status[0]));
      end
`endif
      if (ts == S_T1 && c_req) assert (d_o == c_status);
      // induction strengthening for the prediction check: a halt cycle runs T1, T2, TWH
      // (with TH for HOLD) while the core stays halted or holds its 2Bh INTA request
      assert (halt_cyc == halt_seen);
      if (halt_seen && ts != S_T1) assert (ts == S_T2 || ts == S_TWH || ts == S_TH);
      if (halt_seen) assert ((!c_req && c_halted) || (c_req && c_status == 8'h2b));
      if (d_oe_o) assert (ts == S_T1 || wr_cyc);
      if (d_oe_o && ts != S_T1) assert (d_o == wd_q);
      // ---- strobe windows and the cycle type latched at T1
      if (ts != S_T1 && ts != S_RST) begin
        assert (fv_legal_status(st_q));
        assert (wr_cyc == !st_q[1]);
        assert (halt_cyc == (st_q == 8'h8a));
        assert (m1_cyc == st_q[5]);
      end
      if (!wr_n_o) assert (wr_cyc && (ts == S_TW || ts == S_T3));
      if (dbin_o) assert (!wr_cyc && !halt_cyc && (ts == S_T2 || ts == S_TW || ts == S_T3));
      assert (!(dbin_o && !wr_n_o));
      assert (wait_o == (ts == S_TW || ts == S_TWH));
      if (ts == S_T2 || ts == S_TW || ts == S_T3) assert (!float_q || hlda_o);
      // ---- address stable from T1 through T3
      if (fv_past_valid && $past(!reset_q) && a_oe_o && $past(a_oe_o)) begin
        if ($past(ts == S_T1) || $past(ts == S_T2) || $past(ts == S_TW)) begin
          if (ts == S_T2 || ts == S_TW || ts == S_T3) assert (a_o == $past(a_o));
        end
      end
      // ---- aliases decode to canonical encodings (state equivalence is proven in the core)
      assert (!fv_alias(op_q));
      assert (n5_q == m1_five(op_q));
      assert (dad_q == is_dad(op_q));
      // ---- XTHL manual order (bounded check: the address ties the pin cycle to the core state)
`ifndef FV_PROVE
      if (ts == S_T3 && wr_cyc && op_q == 8'he3 && !m1_cyc && mc == 3'd4) begin
        assert (a_o == sp_o + 16'd1 && d_o == regs_o[15:8]);
      end
      if (ts == S_T3 && wr_cyc && op_q == 8'he3 && !m1_cyc && mc == 3'd5) begin
        assert (a_o == sp_o && d_o == regs_o[7:0]);
        assert (fv_xthl_hi);
      end
`endif
    end
    // ---- covers: every cycle type, waits, back-to-back cycles, hold/release, HALT wake
    if (fv_past_valid && !reset_q) begin
      cover (ts == S_T1 && d_o == 8'ha2);
      cover (ts == S_T1 && d_o == 8'h82);
      cover (ts == S_T1 && d_o == 8'h86);
      cover (ts == S_T1 && d_o == 8'h00);
      cover (ts == S_T1 && d_o == 8'h04);
      cover (ts == S_T1 && d_o == 8'h42);
      cover (ts == S_T1 && d_o == 8'h10);
      cover (ts == S_T1 && d_o == 8'h8a);
      cover (ts == S_T1 && d_o == 8'h23);
      cover (ts == S_T1 && d_o == 8'h2b);
      cover (ts == S_T1 && d_o == 8'h03);
      cover (ts == S_TW);
      cover (ts == S_T1 && $past(ts) == S_T3);
      cover (ts == S_T1 && $past(ts) == S_T4);
      cover (ts == S_T1 && $past(ts) == S_T5);
      cover (ts == S_TI);
      cover (ts == S_TH && !hold_i);
      cover (hlda_o && $past(hlda_o));
      cover ($past(hlda_o) && !hlda_o);
      cover (ts == S_TH && resume_halt);
      cover (ts == S_T1 && $past(ts) == S_TWH && d_o == 8'h2b);
      cover (ts == S_T3 && wr_cyc && op_q == 8'he3 && !m1_cyc && mc == 3'd5);
      cover (ts == S_T3 && m1_cyc && st_q == 8'h23 && d_i == 8'he3);
      cover (ts == S_T3 && m1_cyc && st_q == 8'h23 && d_i == 8'hcd);
      cover (ts == S_T3 && wr_cyc && ts == S_T3 && !ready_i);
    end
  end
`endif
