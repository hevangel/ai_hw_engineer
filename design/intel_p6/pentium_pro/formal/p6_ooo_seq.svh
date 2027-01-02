// Exercise all three rename lanes, RS backpressure and ROB wrap together.
// Inputs and prior state are arbitrary. Check arithmetic only when the
// previous head and occupancy were in range.
logic recovered, valid_head, advanced, check_count, serialized;
logic [1:0] accepted;
logic [6:0] next_room;
tag_t prev_tail;
always_ff @(posedge clk) begin
    valid_head <= !rst_n || head < 6'(ROB_N);
    recovered <= !rst_n || clear;
    advanced <= rst_n && !clear && !restart && q_pop != 0 && tail < 6'(ROB_N);
    check_count <= rst_n && !clear && !restart && room <= 7'(ROB_N) && head < 6'(ROB_N);
    next_room <= room - 7'(q_pop) + 7'(rt_v[0]) + 7'(rt_v[1]) + 7'(rt_v[2]);
    accepted <= q_pop;
    prev_tail <= tail;
    serialized <= 0;
    for (int i = 0; i < 3; i++)
        if (rst_n && 2'(i) < q_pop && q[i].port == P_NONE && q[i].fault)
            serialized <= 1;
end
always_comb begin
    if (recovered) begin
        assert (empty && rt_v == 0);
        // A clear keeps the retirement pointer. Only reset repairs an
        // arbitrary, out-of-range pointer from the unconstrained sample.
        if (valid_head) assert (head == tail && head < 6'(ROB_N));
        for (int p = 0; p < 5; p++) assert (!iss[p].v);
    end
    if (serialized) assert (q_pop == 0);
    if (check_count) assert (room == next_room && room <= 7'(ROB_N));
    if (advanced) begin
        for (int i = 0; i < 3; i++) begin
            assert (s_v[i] == (2'(i) < accepted));
            if (s_v[i]) begin
                assert (in[i].v && in[i].tag < 6'(ROB_N));
                assert (7'(in[i].tag) + (in[i].tag < prev_tail ? 7'(ROB_N) : 7'd0)
                        == 7'(prev_tail) + 7'(i));
            end
        end
    end
end
