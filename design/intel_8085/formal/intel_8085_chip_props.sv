// Formal properties for Intel 8085 native multiplexed-bus chip wrapper.
logic pv = 1'b0;
always_ff @(posedge x1_i) begin
  pv <= 1'b1;
  if (!pv) assume (!reset_in_n_i);
  if (pv) begin
    assert (reset_out_o == !rst_n);
    if (!$past(reset_in_n_i)) assert (!clk_out_o && reset_out_o);
    // RD# and WR# are never asserted simultaneously
    assert (!(!rd_n_o && !wr_n_o));
    // ALE only asserts during T1
    if (ale_o) assert (tstate == T1 && bus_owned);
    // HLDA tri-states bus pins
    if (hlda_o) assert (!ad_oe_o && !a_hi_oe_o && !rd_oe_o && !wr_oe_o && !io_m_oe_o && !s_oe_o);
    // Wait state holds bus address and control stable
    if (reset_in_n_i && $past(reset_in_n_i && clk_out_q && rst_n_q && tstate == T3 && !ready_i)) begin
      assert (tstate == T3);
      assert ($stable({lat_addr, lat_wdata, lat_write, lat_io, lat_intack}));
    end
    cover (rst_n && ale_o);
    cover (rst_n && !rd_n_o);
    cover (rst_n && !wr_n_o);
    cover (rst_n && hlda_o);
  end
end
