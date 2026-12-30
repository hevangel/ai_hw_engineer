// Recovery discards every slot even with simultaneous writeback.
// Retirement moves the head modulo the physical size of the ROB.
logic was_clear, was_reset;
tag_t old_head;
logic [1:0] retired;
always_ff @(posedge clk) begin
    was_clear <= clear || !rst_n;
    was_reset <= !rst_n;
    old_head <= head;
    retired <= rn;
end
always_comb begin
    if (was_clear) assert (cnt == 0 && head == tail && bnd && rt_v == 0);
    if (was_reset) assert (head == 0);
    else if (old_head < 6'(ROB_N)) begin
        assert (head < 6'(ROB_N));
        assert (7'(head) + (head < old_head ? 7'(ROB_N) : 7'd0) == 7'(old_head) + 7'(retired));
    end
end
