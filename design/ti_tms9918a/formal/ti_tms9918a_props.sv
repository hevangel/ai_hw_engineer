// Included by ti_tms9918a under `ifdef FORMAL.
  logic f_past_valid = 1'b0;
  always_ff @(posedge clk) f_past_valid <= 1'b1;
  always_ff @(posedge clk) if (!f_past_valid) assume (!rst_n);

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && $past(rst_n)) begin
      assert (hc <= H_LAST);
      assert (vc <= V_LAST);
      assert (sp_count <= 3'd4);
      // Only the CPU slot writes VRAM, and only for a pending write.
      if (vram_we_o) assert (phase && pend && pend_we);
      // The interrupt is exactly F gated by IE.
      assert (int_n_o == !(f_int && regs[1][5]));
      // A CPU access never waits more than one pixel.
      if ($past(pend) && $past(phase) && !$past(cpu_rd_i) && !$past(cpu_wr_i))
        assert (!pend);
      // Outside the picture and when blanked the output is the backdrop.
      if (!active_o || !display_on) assert (color_o == regs[7][3:0]);
      // A status read clears the flags unless the frame ends on that clock.
      if ($past(cpu_rd_i) && !$past(cpu_wr_i) && $past(mode_i) && !$past(frame_o))
        assert (!f_int);

      cover (vram_we_o);
      cover (cpu_rd_i && mode_i);
      cover (display_on && active_o && regs[7][3:0] != 4'd0);
    end
  end
