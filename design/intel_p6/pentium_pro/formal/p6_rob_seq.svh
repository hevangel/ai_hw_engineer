`ifndef CHECK_INIT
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

`else
// Dedicated reset proof with arbitrary prior architectural state.
logic was_warm;
logic [7:0][DW-1:0] old_fp;
logic [10:0] old_fsw;
always_ff @(posedge clk) begin
    was_warm <= warm;
    old_fp <= rrf[23:16];
    old_fsw <= fsw;
end
always_comb begin
    assert (head == 0 && cnt == 0 && bnd);
    assert (rrf[23:16] == (was_warm ? old_fp : '0));
    assert (fsw == (was_warm ? old_fsw : '0));
    assert (rrf[1:0] == 0 && rrf[7:3] == 0);
    assert (rrf[2] == (POWER_ON ? DW'(32'h617) : '0));
end
`endif
