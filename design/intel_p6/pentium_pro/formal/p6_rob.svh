// Retirement is an in-order prefix. Interrupt and recovery controls
// are arbitrary, including simultaneous exceptions and mispredictions.
always_comb begin
    assert (rt_v == 0 || rt_v == 1 || rt_v == 3 || rt_v == 7);
    assert (7'(rn) <= cnt);
    if (fault || refetch) assert (clear && rt_v == 0);
    if (fp_abort) begin
        assert (clear && rt_v == 0 && !fault);
        if (head < 6'(ROB_N)) begin
            assert (|(rob[head].fx[9:5] & ~fp_mask[4:0]));
            if (!(|(rob[head].fx[7:5] & ~fp_mask[2:0])))
                assert (rou[head].op[4:0] inside {FX_ST32, FX_ST64});
        end
    end
    if (replay && bnd && !hold && cnt != 0) assert (refetch);
    if (clear) assert (!restart);
    if (hold && bnd) assert (rt_v == 0);
    if (head < 6'(ROB_N)) begin
        for (int i = 0; i < 3; i++) if (rt_v[i]) begin
            assert (rt_tag[i] < 6'(ROB_N));
            assert (rob[rt_tag[i]].done && !rob[rt_tag[i]].fault);
            if (rt_u[i].fp_wait && |(fsw[10:5] & ~fp_mask))
                assert (!fp_ne && !ignne_n);
            if (rt_u[i].fp_record && rt_u[i].port == P_0 && rt_u[i].op[6:5] == 2'b11 &&
                |(rob[rt_tag[i]].fx[10:5] & ~fp_mask)) begin
                assert (!(|(rob[rt_tag[i]].fx[7:5] & ~fp_mask[2:0])));
                for (int j = i+1; j < 3; j++)
                    if (rt_v[j] && rt_u[j].fp_wait) assert (!fp_ne && !ignne_n);
            end
            if (rt_u[i].br && rob[rt_tag[i]].bad) begin
                assert (branch_miss && clear);
                assert (taken_miss == rob[rt_tag[i]].taken);
            end
            if (i != 0) assert (!rob[rt_tag[i]].taken);
            if (rt_u[i].check_br != 0) begin
                assert (7'(i) + 7'(rt_u[i].check_br) < cnt);
                assert (rob[add(rt_tag[i], 7'(rt_u[i].check_br))].done);
                assert (!rob[add(rt_tag[i], 7'(rt_u[i].check_br))].fault);
            end
        end
    end
end
