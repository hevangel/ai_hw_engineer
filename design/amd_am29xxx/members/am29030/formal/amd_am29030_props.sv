// Formal properties for AMD Am29030 / Am29035 two-bus interface & I-cache
logic f030_past_valid = 1'b0;
always @(posedge clk) f030_past_valid <= 1'b1;

always @(*) begin
  if (!f030_past_valid) assume(!rst_n);
  if (!rst_n) begin
    assert(req_n_o == 1'b1);
    assert(id_oe_o == 1'b0);
    assert(icache_hit_o == 1'b0);
    assert(bst_q == B_IDLE);
  end
  if (!test_n_i || !bgrt_n_o) begin
    assert(req_n_o == 1'b1);
    assert(id_oe_o == 1'b0);
  end
  // Write data OE only active on data writes, never instruction fetches
  if (id_oe_o) begin
    assert(!is_inst_o);
    assert(!rw_n_o);
  end
end

always @(posedge clk) begin
  if (f030_past_valid && rst_n) begin
    cover(!req_n_o && is_inst_o);
    cover(!req_n_o && !is_inst_o);
    cover(id_oe_o);
  end
end
