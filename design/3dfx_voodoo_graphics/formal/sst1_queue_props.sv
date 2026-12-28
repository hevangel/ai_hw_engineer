logic past_valid = 0;
always_ff @(posedge clk) begin
    past_valid <= 1;
    if (!past_valid) assume(!rst_n);
    if (past_valid) begin
        assert(used <= 64);
        assert(wr - rd == used[5:0]);
        assert(!(full && empty));
        if (!$past(rst_n)) assert(empty);
        else begin
            if ($past(!empty && !pop)) begin
                assert(!empty);
                assert($stable({head_addr,head_data,head_be}));
            end
            if ($past(push && (empty || (pop && used == 1))))
                assert({head_addr,head_data,head_be} == $past({addr,data,be}));
            if ($past(full && !pop)) assert(full);
        end
        cover(rst_n && !empty && push && pop);
        cover(rst_n && !empty && !pop && used >= 3);
    end
end
