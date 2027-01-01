// Check the base case and preservation of bus control invariants.
// Read tags come from the five L2 miss slots. Only an outstanding probe
// may receive a snoop reply. All response codes and delays are arbitrary.
logic legal, check_step, was_reset, held_req, held_data, failed;
logic [2:0] expected_credits, old_id, error_id;
logic [35:3] old_pa, error_pa;
logic old_own, old_intervention, deferred_failure, error_own;
logic [4:0] track_read;
phase_t next_phase [5];
logic [1:0] next_count [5];
logic [35:3] saved_pa [5];
logic [4:0] saved_own;
logic [1:0] old_beat;
logic [63:0] old_data;
logic expect_wb, expect_send;
logic [35:5] expected_victim;
logic [255:0] expected_line;
logic [1:0] expected_beat;
logic [2:0] wb_steps, steps_left;
logic had_wb;
logic issue_turn, credit_turn;
logic [4:0] waiting_issue, waiting_credit;
logic [2:0] issue_distance [5], credit_distance [5];

// Count the positions before a particular tag, including empty ones.
// New arrivals cannot increase this distance for a waiting tag.
function automatic logic [2:0] distance(input logic [2:0] first, tag);
    return tag >= first ? tag - first : (3'd5 - first) + tag;
endfunction

// From acceptance, drain one older address if necessary, select and
// grant the writeback address, then deliver the four beats. Count only
// clocks on which the required external handshake can advance.
always_comb begin
    if (!wb) wb_steps = 0;
    else if (sending) wb_steps = 3'd4 - 3'(beat);
    else if (!pending) wb_steps = 6;
    else wb_steps = write_line ? 5 : 7;
end

always_comb begin
    legal = credits <= 3'(IOQ) && !(probing && (wb || sending));
    legal &= issue_first < 5 && credit_first < 5;
    if (pending) legal &= active == 5 ? wb && !sending :
                          active < 5 && phase[active] == QUEUED;
    for (int i = 0; i < 5; i++) begin
        legal &= phase[i] inside {FREE, QUEUED, SENT, DEFERRED, RETURNING, REISSUE};
        if (phase[i] == RETURNING) legal &= count[i] != 0;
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
    // Save all four words so a returning read cannot corrupt a later beat.
    had_wb <= wb;
    steps_left <= wb_steps - 3'(sending ? data_ready : (!pending || grant));
    expect_wb <= (bwb_v && bwb_ready) || (wb && !finish_write);
    expected_victim <= wb ? victim : bwb_pa;
    expected_line <= wb ? line : bwb_d;
    expect_send <= (req && grant && write_line) || (wb && data_v && !finish_write);
    expected_beat <= data_v ? beat + 2'(data_ready) : 0;
    expected_credits <= credits + 3'(reserve) - 3'(defer_line || finish_read) - 3'(finish_write);
    was_reset <= !rst_n;
    check_step <= rst_n && legal && (!brq_v || brq_id < 5) && (!bsr_v || probing);
    held_req <= req && !grant;
    old_id <= id; old_pa <= pa; old_own <= own;
    held_data <= data_v && !data_ready;
    old_data <= data_out; old_beat <= beat; old_intervention <= intervention;
    issue_turn <= !pending && (!wb || sending);
    credit_turn <= credits < 3'(IOQ);
    for (int i = 0; i < 5; i++) begin
        waiting_issue[i] <= phase[i] == QUEUED && !(pending && active == 3'(i));
        waiting_credit[i] <= phase[i] == REISSUE;
        issue_distance[i] <= distance(issue_first, 3'(i));
        credit_distance[i] <= distance(credit_first, 3'(i));
        // Follow each request from admission through its last beat.
        // Other tags and invalid responses must leave this slot alone.
        track_read[i] <= phase[i] != FREE || (brq_v && brq_ready && brq_id == 3'(i));
        saved_pa[i] <= phase[i] == FREE ? brq_pa : address[i];
        saved_own[i] <= phase[i] == FREE ? brq_own : exclusive[i];
        next_phase[i] <= phase[i];
        next_count[i] <= count[i];
        case (phase[i])
            FREE: begin
                next_phase[i] <= QUEUED;
                next_count[i] <= 0;
            end
            QUEUED: if (req && grant && id == 3'(i)) next_phase[i] <= SENT;
            REISSUE: if (retry == 3'(i) && credits < 3'(IOQ)) next_phase[i] <= QUEUED;
            default: if (rsp && rid == 3'(i)) begin
                if (response == 0) begin
                    next_count[i] <= count[i] + 1;
                    if (count[i] == 3) next_phase[i] <= FREE;
                    else if (phase[i] == DEFERRED) next_phase[i] <= RETURNING;
                end else if (count[i] == 0) begin
                    if (phase[i] == SENT) next_phase[i] <= response == 2 ? DEFERRED : QUEUED;
                    else if (response == 3) next_phase[i] <= REISSUE;
                end
            end
        endcase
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
        assert (brs_v == (rsp && rid < 5 && response == 0 &&
                          phase[rid] inside {SENT, DEFERRED, RETURNING}));
        if (req && !write_line) begin
            assert (id < 5 && phase[id] == QUEUED);
            assert (pa == address[id] && own == exclusive[id]);
        end
        if (brs_v) begin
            assert (brs_id == rid && brs_d == data_in && brs_shared == shared_line);
            assert (brs_chunk == (address[rid][4:3] ^ count[rid]));
        end
        if (wb || probing || sending) assert (!snoop_ready);
        if (wb) begin
            assert (!bwb_ready && !bsn_v);
            if (victim == brq_pa[35:5]) assert (!brq_ready);
            if (req && write_line) assert (pa == {victim, 2'b00} && own);
        end
        if (retry != 7 || credits == 3'(IOQ)) assert (!bwb_ready && !brq_ready);
    end
    if (check_step) begin
        assert (legal && credits == expected_credits);
        assert (wb == expect_wb);
        if (had_wb) assert (wb_steps == steps_left);
        if (expect_wb) begin
            assert (victim == expected_victim && line == expected_line);
            assert (data_v == expect_send && !intervention);
            if (expect_send) begin
                assert (beat == expected_beat);
                assert (data_out == expected_line[64*expected_beat +: 64]);
            end
        end
        if (held_req) assert (req && id == old_id && pa == old_pa && own == old_own);
        if (held_data) assert (data_v && beat == old_beat && data_out == old_data &&
                               intervention == old_intervention);
        for (int i = 0; i < 5; i++) begin
            if (waiting_issue[i] && !(req && id == 3'(i))) begin
                assert (phase[i] == QUEUED);
                if (issue_turn) begin
                    assert (req && !write_line && distance(issue_first, 3'(i)) < issue_distance[i]);
                end else begin
                    assert (distance(issue_first, 3'(i)) == issue_distance[i]);
                end
            end
            if (waiting_credit[i] && phase[i] != QUEUED) begin
                assert (phase[i] == REISSUE);
                if (credit_turn) begin
                    assert (distance(credit_first, 3'(i)) < credit_distance[i]);
                end else begin
                    assert (distance(credit_first, 3'(i)) == credit_distance[i]);
                end
            end
            if (track_read[i]) begin
                assert (phase[i] == next_phase[i] && count[i] == next_count[i]);
                assert (address[i] == saved_pa[i] && exclusive[i] == saved_own[i]);
            end else begin
                assert (phase[i] == FREE);
            end
        end
        if (failed) begin
            assert (phase[error_id] == (deferred_failure ? REISSUE : QUEUED));
            assert (address[error_id] == error_pa && exclusive[error_id] == error_own);
            assert (!(brs_v && brs_id == error_id));
        end
    end
end
