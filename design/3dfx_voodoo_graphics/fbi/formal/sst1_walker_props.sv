// Included inside sst1_walker with FORMAL defined.
logic past_valid = 0;
always_ff @(posedge clk) begin
    past_valid <= 1;
    if (!past_valid)
        assume(!rst_n);
    else if (!$past(rst_n))
        assert(!active);
    else if (!$past(active)) begin
        assert(active == $past(start && xmin < xmax && ymin < ymax));
        if (active) begin
            assert(x == $past(xmin) && y == $past(ymin));
            assert(left == x && right + 1'b1 == $past(xmax));
            assert(bottom + 1'b1 == $past(ymax));
        end
    end else begin
        assert($stable({left, right, bottom}));
        if (!$past(step))
            assert(active && $stable({x,y}));
        else if (!$past(row_end))
            assert(active && x == $past(x) + 1'b1 && y == $past(y));
        else if ($past(y < bottom))
            assert(active && x == left && y == $past(y) + 1'b1);
        else
            assert(!active);
    end
    if (past_valid && active) begin
        assert(left <= x && x <= right && y <= bottom);
        assert(right < 1023 && bottom < 1023);
        cover(rst_n && !step);
        cover(rst_n && step && row_end && y < bottom);
        cover(rst_n && step && row_end && y == bottom);
    end
end
