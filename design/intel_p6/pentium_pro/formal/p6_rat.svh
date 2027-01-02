// The accepted prefix must fit every queue, including a group with
// two or three memory operations of the same kind.
always_comb begin
    logic [2:0] loads, stores;
    assert (!(partial_stall && resource_stall));
    if (partial_stall || resource_stall) assert (q_pop < q_n && !clear && !restart);
    loads = 0; stores = 0;
    assert (q_pop <= q_n && 7'(q_pop) <= room);
    if (clear || restart || wait_clear || !adv) assert (q_pop == 0);
    for (int i = 0; i < 3; i++) if (2'(i) < q_pop) begin
        if (q[i].port == P_NONE && q[i].fault) assert (q_pop == 2'(i+1));
        loads += 3'(q[i].port == P_LD);
        stores += 3'(q[i].port == P_STA);
        assert (ra[i].ok && rb[i].ok && rf[i].ok);
        // A full register written in the preceding slot must bypass the old map.
        if (i > 0 && q[i-1].d.v && q[i-1].d.sz == 2 && !q[i-1].d.hi &&
            q[i].a.v && !q[i].a.hi && q[i].a.r == q[i-1].d.r)
            assert (ra[i].in && ra[i].tag == add(tail, 2'(i-1)));
    end
    assert (5'(loads) <= lb_room && 5'(stores) <= sb_room);
end
