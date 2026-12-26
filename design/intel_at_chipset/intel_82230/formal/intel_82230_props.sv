// Formal properties for Intel 82230 (included under `ifdef FORMAL).
logic pv = 1'b0;
always_ff @(posedge clk) begin
  pv <= 1'b1;
  if (!pv) assume (!rst_n);
  if (pv) begin
    assert (reset_o == !rst_n);
    if (!$past(rst_n)) begin
      assert (!coproc_irq13_o && nmi_mask_o);
    end
    if (rst_n) begin
      // Memory and I/O read/write strobes never collide
      assert (!(!mrdc_n_o && !mwtc_n_o));
      assert (!(!iorc_n_o && !iowc_n_o));
      assert (!(!mrdc_n_o && !iorc_n_o));
      // When NMI is masked, NMI output stays LOW
      if (nmi_mask_o) assert (!nmi_o);
    end
    cover (rst_n && coproc_irq13_o);
    cover (rst_n && !mrdc_n_o);
    cover (rst_n && !iowc_n_o);
    cover (rst_n && nmi_o);
  end
end
