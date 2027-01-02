logic past_valid = 0;
always_ff @(posedge clk) begin
    past_valid <= 1;
    if (!past_valid) assume(!rst_n);
    if (past_valid) begin
        assert(phase <= PRECHARGE);
        assert(used <= 4);
        assert(tail-head == used[1:0]);
        assert(!(ready && fetched));
        assert(!dq_oe || (oe_n && !we_n && !ras_n));
        if (!oe_n) assert(we_n && !ras_n && cas_n == 0);
        if (refreshing || ras_n) assert(cas_n == 8'hff);
        if (display || refreshing) assert(mask == 0);
        if (!$past(rst_n)) begin
            assert(phase == IDLE);
            assert(used == 0 && !overflow);
        end else begin
            if (phase == ROW) begin
                assert($past(grant));
                assert(ma == $past(ma));
                if (display) assert($past(dequeue));
                else if (!refreshing)
                    assert({fetched_addr,mask,dq_out} == $past({addr,lanes,wdata}));
            end
            if (phase == SAMPLE) begin
                assert($past(phase) == ACCESS);
                assert($stable({ma,fetched_addr,mask,dq_out,display,refreshing}));
                if (rst_n && !refreshing) assert(ready || fetched);
            end
            if (phase == PRECHARGE) assert($past(phase) == SAMPLE);
        end
        cover(fetched);
        cover(ready && |mask);
        cover(ready && !(|mask));
        cover(overflow);
    end
end
