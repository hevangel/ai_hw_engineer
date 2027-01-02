// Allocation must work even for sparse groups and a fragmented station.
always_comb begin
    if (take) for (int i = 0; i < 3; i++) if (want[i]) begin
        assert (slot[i] < 5'(RS_N) && !vld[slot[i]]);
        for (int j = 0; j < i; j++) if (want[j]) assert (slot[i] != slot[j]);
    end
    for (int p = 0; p < 5; p++) begin
        if (clear || !ready[p]) assert (!iss[p].v);
        assert ((grant[p] & ~rdy) == 0);
        for (int j = 0; j < p; j++) assert ((grant[p] & grant[j]) == 0);
    end
end
