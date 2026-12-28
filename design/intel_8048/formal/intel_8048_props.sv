// Formal properties for Intel 8048 core (included under `ifdef FORMAL).
logic past_valid = 1'b0;
always_ff @(posedge clk) begin
  past_valid <= 1'b1;
  if (!past_valid) assume (!rst_n);
  if (past_valid) begin
    if (!$past(rst_n)) begin
      assert (pc == 12'h000 && sp == 3'd0 && !bs && !mb && !f0 && !f1 && !tf);
      assert (!ext_int_en && !tcnti_en && !in_irq && !t_run && !cnt_run);
      assert (p1_o == 8'hFF && p2_o == 8'hFF && bus_o == 8'hFF);
    end
    if (rst_n && $past(rst_n)) begin
      // PSW bit 3 is always 1
      assert (psw_o[3] == 1'b1);
      // RD# and WR# are mutually exclusive
      assert (!(!rd_n_o && !wr_n_o));
      // When EXT_ROM=1 or ea_i=1, psen_n_o is asserted active LOW
      if (EXT_ROM || ea_i) assert (!psen_n_o);
    end
    cover (rst_n && clk_en && retire_o);
    cover (rst_n && clk_en && in_irq);
    cover (rst_n && clk_en && tf);
    cover (rst_n && clk_en && bs);
    cover (rst_n && clk_en && mb);
  end
end
