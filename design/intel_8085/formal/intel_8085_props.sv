// Formal properties for Intel 8085 core (included under `ifdef FORMAL).
logic past_valid = 1'b0;
always_ff @(posedge clk) begin
  past_valid <= 1'b1;
  if (!past_valid) assume (!rst_n);
  if (past_valid) begin
    if (!$past(rst_n)) begin
      assert (pc == 16'h0000);
      assert (!inte_o && !halted_o && !hlda_o && !fault_o);
      assert (mask_75 && mask_65 && mask_55);
      assert (!rst75_latch && !trap_latch && !sod_q);
    end
    if (rst_n && $past(rst_n) && clk_en && $past(clk_en)) begin
      // PSW reserved bits invariant
      assert (flags_o[5] == 1'b0 && flags_o[3] == 1'b0 && flags_o[1] == 1'b1);
      // HLDA drops bus request
      if (hlda_o) assert (!bus_req_o);
      // Wait state preserves core state
      if ($past(bus_req_o && !bus_ready_i && !hlda_o)) begin
        assert ($stable({state, pc, sp, a, b, c, d, e, h, l}));
      end
      // RIM packs exact 8-bit status
      if ($past(state == DECODE && op == 8'h20 && !hlda_o)) begin
        assert (a == {$past(sid_i), $past(rst75_latch), $past(rst65_i), $past(rst55_i),
                      $past(inte_o), $past(mask_75), $past(mask_65), $past(mask_55)});
      end
      // SIM updates SOD only when SDE (A[6]) is 1
      if ($past(state == DECODE && op == 8'h30 && !a[6] && !hlda_o)) begin
        assert (sod_q == $past(sod_q));
      end
      // SIM updates masks only when MSE (A[3]) is 1
      if ($past(state == DECODE && op == 8'h30 && !a[3] && !hlda_o)) begin
        assert ({mask_75, mask_65, mask_55} == $past({mask_75, mask_65, mask_55}));
      end
      // Never enter internal fault state
      assert (!fault_o);
    end
    // Non-vacuity covers
    cover (rst_n && clk_en && state == DECODE && op == 8'h20); // RIM
    cover (rst_n && clk_en && state == DECODE && op == 8'h30); // SIM
    cover (rst_n && clk_en && sod_o);
    cover (rst_n && clk_en && trap_latch);
    cover (rst_n && clk_en && rst75_latch);
    cover (rst_n && clk_en && hlda_o);
    cover (rst_n && clk_en && retire_o);
  end
end
