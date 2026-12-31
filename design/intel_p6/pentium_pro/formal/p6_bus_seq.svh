// Check the base case and preservation of bus control invariants.
// Read tags come from the five L2 miss slots. Only an outstanding probe
// may receive a snoop reply. All response codes and delays are arbitrary.
logic legal, check_step, was_reset, held_req, held_data, failed;
logic [2:0] expected_credits, old_id, error_id;
logic [35:3] old_pa, error_pa;
logic old_own, old_intervention, deferred_failure, error_own;
logic [4:0] deferred_slot;
logic [35:3] saved_pa [5];
logic [4:0] saved_own;
logic [1:0] old_beat;
logic [63:0] old_data;

always_comb begin
    legal = credits <= 3'(IOQ) && !(probing && (wb || sending));
    if (pending) legal &= active == 5 ? wb && !sending :
                          active < 5 && phase[active] == QUEUED;
    for (int i = 0; i < 5; i++) begin
        legal &= phase[i] inside {FREE, QUEUED, SENT, DEFERRED, RETURNING, REISSUE};
        if (phase[i] inside {QUEUED, DEFERRED, REISSUE}) legal &= count[i] == 0;
    end
end

always_ff @(posedge clk) begin
    logic reserve, defer_line, finish_read, finish_write;
    reserve = (brq_v && brq_ready) || (bwb_v && bwb_ready) ||
              (retry != 7 && credits < 3'(IOQ));
    defer_line = rsp && response == 2 && rid < 5 && phase[rid] == SENT && count[rid] == 0;
    finish_read = brs_v && phase[rid] == SENT && count[rid] == 3;
    finish_write = data_v && data_ready && wb && beat == 3;
    expected_credits <= credits + 3'(reserve) - 3'(defer_line || finish_read) - 3'(finish_write);
    was_reset <= !rst_n;
    check_step <= rst_n && legal && (!brq_v || brq_id < 5) && (!bsr_v || probing);
    held_req <= req && !grant;
    old_id <= id; old_pa <= pa; old_own <= own;
    held_data <= data_v && !data_ready;
    old_data <= data_out; old_beat <= beat; old_intervention <= intervention;
    for (int i = 0; i < 5; i++) begin
        deferred_slot[i] <= phase[i] == DEFERRED && !(rsp && rid == 3'(i));
        saved_pa[i] <= address[i]; saved_own[i] <= exclusive[i];
    end
    failed <= bus_error;
    error_own <= exclusive[rid];
    error_id <= rid; error_pa <= bus_error_pa;
    deferred_failure <= rid < 5 && phase[rid] == DEFERRED;
end

always_comb begin
    if (was_reset) begin
        assert (legal && credits == 0 && !req && !data_v && !probing);
        for (int i = 0; i < 5; i++) assert (phase[i] == FREE);
    end
    if (legal) begin
        assert (!(brs_v && bus_error));
        if (brs_v) assert (rid < 5 && response == 0);
        if (wb || probing || sending) assert (!snoop_ready);
        if (retry != 7 || credits == 3'(IOQ)) assert (!bwb_ready && !brq_ready);
    end
    if (check_step) begin
        assert (legal && credits == expected_credits);
        if (held_req) assert (req && id == old_id && pa == old_pa && own == old_own);
        if (held_data) assert (data_v && beat == old_beat && data_out == old_data &&
                               intervention == old_intervention);
        for (int i = 0; i < 5; i++) if (deferred_slot[i]) begin
            assert (phase[i] == DEFERRED);
            assert (address[i] == saved_pa[i] && exclusive[i] == saved_own[i]);
        end
        if (failed) begin
            assert (phase[error_id] == (deferred_failure ? REISSUE : QUEUED));
            assert (address[error_id] == error_pa && exclusive[error_id] == error_own);
            assert (!(brs_v && brs_id == error_id));
        end
    end
end
