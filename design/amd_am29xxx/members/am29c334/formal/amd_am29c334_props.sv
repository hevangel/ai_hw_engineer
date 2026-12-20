// Formal properties for the Am29C334. Included inside amd_am29c334 under
// `ifdef FORMAL. Uses fml_clk_i for the timebase and tracks watched-cell
// invariants in both Non-Pipelined (PIPE=1) and Pipelined (PIPE=0) modes.
logic past_valid = 0;

(* anyconst *) logic [5:0] watched_a;
(* anyconst *) logic [5:0] watched_b;

// Static PIPE configuration (datasheet p. 2-83): once chosen at step 0,
// PIPE does not toggle mid-operation.
always @($global_clock) begin
  past_valid <= 1'b1;
  if (past_valid) assume(pipe_n_i == $past(pipe_n_i));
end

// ---------------------------------------------------------------------------
// Mode 1: Non-Pipelined shadows (PIPE = 1)
// ---------------------------------------------------------------------------
logic [8:0] np_sh_l_a, np_sh_h_a, np_sh_l_b, np_sh_h_b;
always_latch begin
  if (np_a_we_l && awa_i == watched_a)      np_sh_l_a = da_i[8:0];
  else if (np_b_we_l && awb_i == watched_a) np_sh_l_a = db_i[8:0];
  if (np_a_we_h && awa_i == watched_a)      np_sh_h_a = da_i[17:9];
  else if (np_b_we_h && awb_i == watched_a) np_sh_h_a = db_i[17:9];
  if (np_a_we_l && awa_i == watched_b)      np_sh_l_b = da_i[8:0];
  else if (np_b_we_l && awb_i == watched_b) np_sh_l_b = db_i[8:0];
  if (np_a_we_h && awa_i == watched_b)      np_sh_h_b = da_i[17:9];
  else if (np_b_we_h && awb_i == watched_b) np_sh_h_b = db_i[17:9];
end

// ---------------------------------------------------------------------------
// Mode 2: Pipelined shadows (PIPE = 0)
// ---------------------------------------------------------------------------
logic [8:0] p_sh_pa_l_a, p_sh_pa_h_a, p_sh_pb_l_a, p_sh_pb_h_a;
logic       p_sh_lvt_al_a, p_sh_lvt_ah_a, p_sh_lvt_bl_a, p_sh_lvt_bh_a;
logic [AW-1:0] sh_ya_pipe_q, sh_yb_pipe_q;

always_ff @(posedge wea_c_n_i) begin
  if (!pipe_n_i) begin
    if (!wea_l_n_i && awa_i == watched_a) begin
      p_sh_pa_l_a   <= da_i[8:0];
      p_sh_lvt_al_a <= ~p_sh_lvt_bl_a;
    end
    if (!wea_h_n_i && awa_i == watched_a) begin
      p_sh_pa_h_a   <= da_i[17:9];
      p_sh_lvt_ah_a <= ~p_sh_lvt_bh_a;
    end
    sh_ya_pipe_q <= {mux_a_h, mux_a_l};
  end
end

always_ff @(posedge web_c_n_i) begin
  if (!pipe_n_i) begin
    if (!web_l_n_i && awb_i == watched_a) begin
      p_sh_pb_l_a   <= db_i[8:0];
      p_sh_lvt_bl_a <= p_sh_lvt_al_a;
    end
    if (!web_h_n_i && awb_i == watched_a) begin
      p_sh_pb_h_a   <= db_i[17:9];
      p_sh_lvt_bh_a <= p_sh_lvt_ah_a;
    end
    sh_yb_pipe_q <= {mux_b_h, mux_b_l};
  end
end

// ---------------------------------------------------------------------------
// Combinational assertions: OE, address muxes, latch transparency, forwarding
// ---------------------------------------------------------------------------
always @* begin
  assume(watched_a < 6'(WORDS));
  assume(watched_b < 6'(WORDS));
  assume(ara_i < 6'(WORDS));
  assume(awa_i < 6'(WORDS));
  assume(arb_i < 6'(WORDS));
  assume(awb_i < 6'(WORDS));
  assert(ya_oe_o == !oea_n_i);
  assert(yb_oe_o == !oeb_n_i);
  assert(ya_o == (pipe_n_i ? ya_latch_q : ya_pipe_q));
  assert(yb_o == (pipe_n_i ? yb_latch_q : yb_pipe_q));

  // Non-pipelined mux and transparent latch guarantees
  assert(np_rama == (wea_c_n_i ? ara_i : awa_i));
  assert(np_ramb == (web_c_n_i ? arb_i : awb_i));
  if (pipe_n_i && lea_i) assert(ya_latch_q == np_ram_qa);
  if (pipe_n_i && leb_i) assert(yb_latch_q == np_ram_qb);

  // Per-byte forwarding comparators (BD007021)
  if (!wea_l_n_i && awa_i == ara_i)       assert(mux_a_l == da_i[8:0]);
  else if (!web_l_n_i && awb_i == ara_i)  assert(mux_a_l == db_i[8:0]);
  else                                    assert(mux_a_l == ram_pa_read_l);

  if (!wea_h_n_i && awa_i == ara_i)       assert(mux_a_h == da_i[17:9]);
  else if (!web_h_n_i && awb_i == ara_i)  assert(mux_a_h == db_i[17:9]);
  else                                    assert(mux_a_h == ram_pa_read_h);

  if (!web_l_n_i && awb_i == arb_i)       assert(mux_b_l == db_i[8:0]);
  else if (!wea_l_n_i && awa_i == arb_i)  assert(mux_b_l == da_i[8:0]);
  else                                    assert(mux_b_l == ram_pb_read_l);

  if (!web_h_n_i && awb_i == arb_i)       assert(mux_b_h == db_i[17:9]);
  else if (!wea_h_n_i && awa_i == arb_i)  assert(mux_b_h == da_i[17:9]);
  else                                    assert(mux_b_h == ram_pb_read_h);
end

// State invariants across every formal step (enables 1-step k-induction)
always @* begin
  if (!past_valid) begin
    assume(ram_np_l[watched_a] == np_sh_l_a);
    assume(ram_np_h[watched_a] == np_sh_h_a);
    assume(ram_np_l[watched_b] == np_sh_l_b);
    assume(ram_np_h[watched_b] == np_sh_h_b);
    assume(ram_pa_l[watched_a] == p_sh_pa_l_a);
    assume(ram_pa_h[watched_a] == p_sh_pa_h_a);
    assume(ram_pb_l[watched_a] == p_sh_pb_l_a);
    assume(ram_pb_h[watched_a] == p_sh_pb_h_a);
    assume(lvt_a_l[watched_a]  == p_sh_lvt_al_a);
    assume(lvt_a_h[watched_a]  == p_sh_lvt_ah_a);
    assume(lvt_b_l[watched_a]  == p_sh_lvt_bl_a);
    assume(lvt_b_h[watched_a]  == p_sh_lvt_bh_a);
    assume(ya_pipe_q == sh_ya_pipe_q);
    assume(yb_pipe_q == sh_yb_pipe_q);
  end else begin
    assert(ram_np_l[watched_a] == np_sh_l_a);
    assert(ram_np_h[watched_a] == np_sh_h_a);
    assert(ram_np_l[watched_b] == np_sh_l_b);
    assert(ram_np_h[watched_b] == np_sh_h_b);
    assert(ram_pa_l[watched_a] == p_sh_pa_l_a);
    assert(ram_pa_h[watched_a] == p_sh_pa_h_a);
    assert(ram_pb_l[watched_a] == p_sh_pb_l_a);
    assert(ram_pb_h[watched_a] == p_sh_pb_h_a);
    assert(lvt_a_l[watched_a]  == p_sh_lvt_al_a);
    assert(lvt_a_h[watched_a]  == p_sh_lvt_ah_a);
    assert(lvt_b_l[watched_a]  == p_sh_lvt_bl_a);
    assert(lvt_b_h[watched_a]  == p_sh_lvt_bh_a);
    assert(ya_pipe_q == sh_ya_pipe_q);
    assert(yb_pipe_q == sh_yb_pipe_q);
  end
end

// Reachable covers across both Non-Pipelined and Pipelined modes
always @* begin
  // Non-pipelined
  cover(pipe_n_i && np_a_we_l && !np_a_we_h);
  cover(pipe_n_i && !np_a_we_l && np_a_we_h);
  cover(pipe_n_i && np_a_we_l && np_a_we_h);
  cover(pipe_n_i && lea_i && !wea_c_n_i && np_rama == awa_i && ya_oe_o);
  cover(pipe_n_i && !lea_i && ya_oe_o);
  cover(pipe_n_i && np_a_we_l && np_b_we_l && awa_i == awb_i);
  // Pipelined forwarding & mixed-byte & LE immunity & split clocks
  cover(!pipe_n_i && fwd_aa_l && !fwd_aa_h && ya_oe_o);
  cover(!pipe_n_i && !fwd_aa_l && fwd_ba_l && ya_oe_o);
  cover(!pipe_n_i && !fwd_aa_h && fwd_ba_h && ya_oe_o);
  cover(!pipe_n_i && fwd_bb_l && yb_oe_o);
  cover(!pipe_n_i && !fwd_bb_l && fwd_ab_l && yb_oe_o);
  cover(!pipe_n_i && fwd_aa_l && fwd_ba_h && !lea_i && ya_oe_o);
  cover(!pipe_n_i && !fwd_aa_l && !fwd_ba_l && !fwd_aa_h && !fwd_ba_h && ya_oe_o);
  cover(!pipe_n_i && wea_c_n_i != web_c_n_i);
  cover(!ya_oe_o && !yb_oe_o);
end
