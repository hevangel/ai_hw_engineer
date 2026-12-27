// Included by ti_sn76489an under `ifdef FORMAL.
  logic f_past_valid = 1'b0;
  always_ff @(posedge clk) f_past_valid <= 1'b1;
  always_ff @(posedge clk) if (!f_past_valid) assume (!rst_n);

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && $past(rst_n)) begin
      assert (busy <= 6'd32);
      assert (ready_o == (busy == 6'd0));
      assert (lfsr != 15'd0);                   // noise can never lock up
      assert (audio_o <= 16'd32764);            // four channels at full level
      if (att[0] == 4'hF && att[1] == 4'hF && att[2] == 4'hF && att[3] == 4'hF)
        assert (audio_o == 16'd0);
      if ($past(we_i)) assert (!ready_o);
      // Without a chip clock the outputs hold.
      if (!$past(ce_i) && !$past(we_i)) assert (chan_o == $past(chan_o));

      cover (we_i);
      cover (chan_o != 4'd0);
      cover (audio_o != 16'd0);
    end
  end
