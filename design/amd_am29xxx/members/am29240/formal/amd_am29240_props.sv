// Formal properties for AMD Am29240 / Am29243 / Am29245
logic f240_past_valid = 1'b0;
always @(posedge clk) f240_past_valid <= 1'b1;

always @(*) begin
  if (!f240_past_valid) assume(!rst_n);
  if (!rst_n) begin
    assert(req_n_o == 1'b1);
    assert(id_oe_o == 1'b0);
    assert(rom_cs_n_o == 4'b1111);
    assert(ras_n_o == 4'b1111);
    assert(pia_cs_n_o == 6'b111111);
    assert(bst_q == B_IDLE);
  end
  if (!test_n_i || !bgrt_n_o) begin
    assert(req_n_o == 1'b1);
    assert(id_oe_o == 1'b0);
  end
  if (id_oe_o) begin
    assert(!is_inst_o);
    assert(!rw_n_o);
  end
  assert(!((rom_cs_n_o != 4'b1111) && (ras_n_o != 4'b1111)));
  assert(!((rom_cs_n_o != 4'b1111) && (pia_cs_n_o != 6'b111111)));
  assert(!((ras_n_o != 4'b1111) && (pia_cs_n_o != 6'b111111)));
  if (!HAS_VIDEO) assert(vid_active_o == 1'b0);
  if (!HAS_DCACHE) assert(dcache_hit_o == 1'b0);
end

always @(posedge clk) begin
  if (f240_past_valid && rst_n) begin
    cover(!req_n_o && is_inst_o);
    cover(!req_n_o && !is_inst_o);
    cover(id_oe_o);
    cover(rom_cs_n_o != 4'b1111);
  end
end
