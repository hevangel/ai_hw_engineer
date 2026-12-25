// Formal properties for Intel 82231 (included under `ifdef FORMAL).
logic pv = 1'b0;
always_ff @(posedge clk) begin
  pv <= 1'b1;
  if (!pv) assume (!rst_n);
  if (pv) begin
    if (!$past(rst_n)) begin
      assert (port61_q == 8'h00 && !speaker_out_o);
    end
    if (rst_n) begin
      // Speaker gated off whenever port61[1]==0
      if (!port61_q[1]) assert (!speaker_out_o);
      // DMA page write readback
      if ($past(rst_n && io_wr_i && page_sel)) begin
        assert (page_reg[$past(io_addr_i[3:0])] == $past(io_wdata_i));
      end
    end
    cover (rst_n && speaker_out_o);
    cover (rst_n && io_wr_i && page_sel);
    cover (rst_n && refresh_toggle);
  end
end
