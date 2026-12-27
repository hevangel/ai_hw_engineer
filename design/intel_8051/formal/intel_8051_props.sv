// Formal properties for Intel 8051 core (included under `ifdef FORMAL).
logic past_valid = 1'b0;
always_ff @(posedge clk) begin
  past_valid <= 1'b1;
  if (!past_valid) assume (!rst_n);
  if (past_valid) begin
    if (!$past(rst_n)) begin
      assert (pc == 16'h0000 && sp == 8'h07 && acc == 8'h00 && b_reg == 8'h00);
      assert (ie == 8'h00 && ip == 8'h00 && tcon == 8'h00 && scon == 8'h00);
      assert (p0_o == 8'hFF && p1_o == 8'hFF && p2_o == 8'hFF && p3_o == 8'hFF);
      assert (irq_level == 2'd0);
    end
    if (rst_n) begin
      // Parity bit PSW.0 always reflects even parity of ACC
      assert (psw_o[0] == (^acc));
      // External XRAM RD# and WR# are mutually exclusive
      assert (!(!rd_n_o && !wr_n_o));
      // PSEN# active low in EXT_ROM mode
      if (EXT_ROM) assert (!psen_n_o);
    end
    cover (rst_n && clk_en && retire_o);
    cover (rst_n && clk_en && tx_valid_o);
    cover (rst_n && clk_en && irq_level != 2'd0);
    cover (rst_n && clk_en && tcon[5]); // TF0 overflow
  end
end
