// Reset and clear remove all entries. A granted slot cannot be
// reused in that same clock, even when a new group is accepted.
logic was_clear;
logic [RS_N-1:0] issued;
always_ff @(posedge clk) begin
    was_clear <= clear || !rst_n;
    issued <= gone;
end
always_comb begin
    if (was_clear) assert (vld == 0 && gone == 0);
    assert ((vld & issued) == 0);
end
