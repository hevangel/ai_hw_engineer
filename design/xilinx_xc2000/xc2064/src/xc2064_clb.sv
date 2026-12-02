// Xilinx XC2064 Configurable Logic Block (CLB).
//
// Data-sheet behavior (1986 Design Handbook pp. 1-11..1-13, Figs. 4-6):
//   * four general inputs A, B, C, D and a clock input K; outputs X and Y;
//   * combinatorial section: one function of four variables, two functions of three
//     variables, or two 3-variable functions dynamically selected by input B; the
//     variables are chosen from A, B, C, D and the storage output Q, never Q and D in one
//     function;
//   * storage element: edge-triggered D flip-flop or level-sensitive D latch, data from F,
//     clock/enable from K, C or G with programmable sense, asynchronous active-high SET
//     (from A or F) and RESET (from D or G), RESET dominant, reset by the chip RESET pin
//     and the configuration initialization;
//   * X and Y each select F, G or Q.
// Encodings and the remaining choices that the data sheet does not state are listed in
// spec/spec.md section 7 (ASSUMPTION ledger A1-A7).

module xc2064_clb
(
  input  xc2064_pkg::clb_cfg_t cfg,
  input  logic     gsr,      // global storage reset (initialization, RESET pin, PWRDWN)
  // Through the interconnect, CLB outputs can reach CLB inputs (real feedback paths).
  /* verilator lint_off UNOPTFLAT */
  input  logic     a,
  input  logic     b,
  input  logic     c,
  input  logic     d,
  input  logic     k,
  /* verilator lint_on UNOPTFLAT */
  output logic     x,
  output logic     y,
  // The storage output Q is a function variable and the latch is transparent while its
  // enable is active, so Q -> F -> latch -> Q is a real combinational loop of the device.
  /* verilator lint_off UNOPTFLAT */
  output logic     q         // storage output, exported for observation
  /* verilator lint_on UNOPTFLAT */
);


  /* verilator lint_off UNOPTFLAT */
  logic q_s;                // storage output (internal net, formal cut point)
  logic f_i1, f_i2, f_i3, g_i1, g_i2, g_i3;
  logic lut_f_out, lut_g_out, merged, f_out, g_out;
  /* verilator lint_on UNOPTFLAT */

  // Function-variable multiplexers. ASSUMPTION A1: if both C and D selections of the
  // third variable are programmed, C is used (not produced by XACT).
  always_comb begin
    f_i1 = cfg.f_in1_a ? a : b;
    f_i2 = cfg.f_in2_b ? b : c;
    f_i3 = cfg.f_in3_c ? c : (cfg.f_in3_d ? d : q_s);
    g_i1 = cfg.g_in1_a ? a : b;
    g_i2 = cfg.g_in2_b ? b : c;
    g_i3 = cfg.g_in3_c ? c : (cfg.g_in3_d ? d : q_s);
    lut_f_out = cfg.lut_f[{f_i3, f_i2, f_i1}];
    lut_g_out = cfg.lut_g[{g_i3, g_i2, g_i1}];
    // ASSUMPTION A2: B = 1 selects the F table, B = 0 the G table. Pinned for Base F by
    // the XACT TEST1 four-variable functions; extended to Base FGM.
    merged = b ? lut_f_out : lut_g_out;
    f_out  = cfg.sep_fg ? lut_f_out : merged;
    g_out  = cfg.sep_fg ? lut_g_out : merged;
  end

  // Storage clock. ASSUMPTION A3: the effective clock is
  //   (C or K-pin source) XOR clk_inv XOR (source is G),
  // the flip-flop captures on its rising edge and the latch is transparent while it is low.
  // These relations reproduce every Q/CLK combination in XACT TEST1.LCA. ASSUMPTION A4:
  // K-pin multiplexer code 0 selects the CLB's own G function.
  logic k_is_g, clk_src, eff_clk, set_req, res_req, set_q, res_q;

  always_comb begin
    k_is_g  = (cfg.k_mux == 2'b00);
    clk_src = cfg.clk_sel_c ? c : (k_is_g ? g_out : k);
    // ASSUMPTION A5: a disabled clock never clocks the flip-flop and holds the latch closed.
    if (cfg.clk_en)
      eff_clk = clk_src ^ cfg.clk_inv ^ (~cfg.clk_sel_c & k_is_g);
    else
      eff_clk = cfg.latch;
    set_req = cfg.set_en & (cfg.set_sel_f ? f_out : a);
    res_req = cfg.res_en & (cfg.res_sel_g ? g_out : d);
    res_q   = gsr | res_req;
    set_q   = set_req & ~res_q;                    // reset is dominant
  end

  logic ff_q, lat_q;

  always_ff @(posedge eff_clk or posedge res_q or posedge set_q) begin
    if (res_q)      ff_q <= 1'b0;
    else if (set_q) ff_q <= 1'b1;
    else            ff_q <= f_out;
  end

  always_latch begin
    if (res_q)         lat_q = 1'b0;
    else if (set_q)    lat_q = 1'b1;
    else if (!eff_clk) lat_q = f_out;
  end

  assign q_s = cfg.latch ? lat_q : ff_q;
  assign q   = q_s;

  // ASSUMPTION A6: with both the G and F/Q selections of an output programmed, G drives
  // the output (not produced by XACT).
  assign x = cfg.x_sel_g ? g_out : (cfg.x_sel_f ? f_out : q_s);
  assign y = cfg.y_sel_g ? g_out : (cfg.y_sel_f ? f_out : q_s);

`ifdef FORMAL
  // Properties for formal/xc2064.sby. The device has a real loop Q -> F -> storage -> Q,
  // so each task cuts one side of it with a yosys cutpoint (see plans/formal_plan.md).
  logic f_past_valid = 1'b0;
  always @($global_clock) f_past_valid <= 1'b1;

`ifndef XC2064_FORMAL_STORE
  // Task clb_func (Q cut): function generator and output selection.
  always_comb begin
    // Base FG gives two 3-variable tables; otherwise input B selects between them.
    if (cfg.sep_fg) assert (f_out == lut_f_out && g_out == lut_g_out);
    else            assert (f_out == g_out && f_out == (b ? lut_f_out : lut_g_out));
    // Each table is addressed by its three selected variables, Q never together with D.
    assert (lut_f_out == cfg.lut_f[{cfg.f_in3_c ? c : (cfg.f_in3_d ? d : q),
                                    cfg.f_in2_b ? b : c, cfg.f_in1_a ? a : b}]);
    assert (lut_g_out == cfg.lut_g[{cfg.g_in3_c ? c : (cfg.g_in3_d ? d : q),
                                    cfg.g_in2_b ? b : c, cfg.g_in1_a ? a : b}]);
    // Outputs select G, F or the storage output.
    assert (x == (cfg.x_sel_g ? g_out : (cfg.x_sel_f ? f_out : q)));
    assert (y == (cfg.y_sel_g ? g_out : (cfg.y_sel_f ? f_out : q)));
  end
`endif

`ifndef XC2064_FORMAL_FUNC
  // Task clb_store (F and G cut): storage element.
  always_comb begin
    // Asynchronous RESET dominates SET; both override clocking.
    if (gsr || (cfg.res_en && (cfg.res_sel_g ? g_out : d))) assert (q == 1'b0);
    else if (cfg.set_en && (cfg.set_sel_f ? f_out : a)) assert (q == 1'b1);
    // A transparent latch passes F.
    else if (cfg.latch && !eff_clk) assert (q == f_out);
    // A disabled clock is constant.
    if (!cfg.clk_en) assert (eff_clk == cfg.latch);
  end

  always @($global_clock) begin
    if (f_past_valid && !cfg.latch && !res_q && !set_q && !$past(res_q) && !$past(set_q)) begin
      // The flip-flop takes F on a rising effective clock and holds otherwise.
      if ($rose(eff_clk)) assert (q == $past(f_out));
      else                assert (q == $past(q));
    end
    if (f_past_valid && cfg.latch && eff_clk && $past(eff_clk) && !res_q && !set_q &&
        !$past(res_q) && !$past(set_q))
      assert (q == $past(q));
    // Reachability.
    cover (f_past_valid && !cfg.latch && $rose(eff_clk) && q && !$past(q) && !set_q);
    cover (f_past_valid && cfg.latch && !eff_clk && q && !$past(q) && !set_q);
    cover (f_past_valid && set_q && q && !$past(q));
    cover (f_past_valid && res_q && !gsr && !q && $past(q));
    cover (f_past_valid && !cfg.clk_sel_c && cfg.k_mux == 2'b00 && cfg.clk_en && $rose(eff_clk) && !cfg.latch);
  end
`endif
`endif

endmodule
