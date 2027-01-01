// Check one edge from arbitrary state. Track a lost turn at each
// arbitration point independently of the implementation's update logic.
logic had_reset, expect_fetch, expect_miss;
logic lookup_turn, code_waiting;
always_comb begin
    lookup_turn = take && !free_sn && free_i;
    code_waiting = mh[4].v && !mh[4].sent && !(wbv && wbpa == mh[4].pa[35:5]);
end

always_ff @(posedge clk) begin
    had_reset <= !rst_n;
    expect_fetch <= advance ? irq_v && !irq_ready && (fetch_due || lookup_turn) : fetch_due;
    expect_miss <= (brq_v && brq_ready) ? (code_waiting && brq_id != 4) : miss_due;
end

always_comb begin
    if (had_reset) begin
        assert (!fetch_due && !miss_due);
    end else begin
        assert (fetch_due == expect_fetch && miss_due == expect_miss);
    end
    assert ($onehot0({bsn_ready, rq_ready, ev_ready, irq_ready}));
    assert (bsn_ready == (take && free_sn));
    if (irq_ready) assert (lookup_turn);
    if (lookup_turn) begin
        assert (irq_ready || rq_ready || ev_ready);
        if (fetch_due) assert (irq_ready);
    end
    if (brq_v) begin
        assert (brq_id < 5 && mh[brq_id].v && !mh[brq_id].sent);
        assert (brq_pa == mh[brq_id].pa && brq_own == mh[brq_id].own);
        assert (!wbv || wbpa != brq_pa[35:5]);
    end
    if (!advance) begin
        assert (!(bsn_ready || rq_ready || ev_ready || irq_ready));
        assert (!(brq_v || bwb_v || rs_v || irs_v || sn_v));
    end
    if (advance && code_waiting) begin
        assert (brq_v);
        if (miss_due) assert (brq_id == 4);
    end
end
