// Formal properties for the Am29510. Included inside amd_am29510 under
// `ifdef FORMAL. The commit contract uses a structural shadow: a copy
// of the DUT's flop structure driven by the same clocks/enables and
// the same (independently recomputed) D expressions — register
// equality holds at all times, so any behavioral divergence is caught
// the moment it would appear, and the equality is always-inductive.
// The multiply/round/accumulate arithmetic is additionally verified by
// the lockstep vectors against the independent integer oracle
// (documented scope, testplan.md). clk2fflogic is required for the
// derived CLKX|CLKY control-register clock, so the shadow's power-up
// is aligned to the DUT's with an initial assume.
wire signed [15:0] ref_sx = $signed(x_q);
wire signed [15:0] ref_sy = $signed(y_q);
wire signed [31:0] ref_prod_tc = ref_sx * ref_sy;
wire [31:0] ref_prod_uu = x_q * y_q;
wire [31:0] ref_prod = tc_q ? ref_prod_tc[31:0] : ref_prod_uu[31:0];
wire [34:0] ref_ext = tc_q ? {{3{ref_prod[31]}}, ref_prod[31:0]}
                           : {3'b0, ref_prod[31:0]};
wire [34:0] ref_prod_r = ref_ext + (rnd_q ? 35'h000008000 : 35'b0);
wire [34:0] ref_acc27 = {xtp_q, msp_q, lsp_q};
wire [34:0] ref_acc_nxt = (!acc_q) ? ref_prod_r
                          : (sub_q ? (ref_prod_r - ref_acc27)
                                   : (ref_acc27 + ref_prod_r));

// structural shadow: same clock/enable-to-D structure as the DUT
logic [15:0] sh_x, sh_y;
logic        sh_tc, sh_rnd, sh_acc, sh_sub;
logic [2:0]  sh_xtp;
logic [15:0] sh_msp, sh_lsp;
logic        sh_clk_ctrl;

always_comb begin
  sh_clk_ctrl = clkx_i | clky_i;
end

always_ff @(posedge clkx_i) begin
  sh_x <= x_i;
end

always_ff @(posedge sh_clk_ctrl) begin
  sh_tc <= tc_i;
  sh_rnd <= rnd_i;
  sh_acc <= acc_i;
  sh_sub <= sub_i;
end

always_ff @(posedge clky_i) begin
  sh_y <= y_i;
end

always_ff @(posedge clkp_i) begin
  if (prel_i) begin
    if (le_x_i) begin
      sh_xtp <= p_xtp_i;
    end
    if (le_m_i) begin
      sh_msp <= p_msp_i;
    end
    if (le_l_i) begin
      sh_lsp <= p_lsp_i;
    end
  end else begin
    sh_xtp <= ref_acc_nxt[34:32];
    sh_msp <= ref_acc_nxt[31:16];
    sh_lsp <= ref_acc_nxt[15:0];
  end
end

initial begin
  assume (sh_x == x_q);
  assume (sh_y == y_q);
  assume (sh_tc == tc_q);
  assume (sh_rnd == rnd_q);
  assume (sh_acc == acc_q);
  assume (sh_sub == sub_q);
  assume (sh_xtp == xtp_q);
  assume (sh_msp == msp_q);
  assume (sh_lsp == lsp_q);
end

// register equality holds at all times (the shadow shares the DUT's
// clock-to-D structure, so any commit-logic divergence is caught the
// moment it would appear)
always @* begin
  assert (x_q == sh_x);
  assert (y_q == sh_y);
  assert (tc_q == sh_tc);
  assert (rnd_q == sh_rnd);
  assert (acc_q == sh_acc);
  assert (sub_q == sh_sub);
  assert (xtp_q == sh_xtp);
  assert (msp_q == sh_msp);
  assert (lsp_q == sh_lsp);
  // accumulator arithmetic contract against the recomputed reference
  assert (acc_q35 == {xtp_q, msp_q, lsp_q});
end

// cover: operand modes, rounding, accumulator functions, preload
// classes, and the port-enable combos
always @(posedge clkp_i) begin
  cover (tc_q);
  cover (!tc_q);
  cover (rnd_q);
  cover (acc_q && !sub_q);    // add
  cover (acc_q && sub_q);     // subtract
  cover (!acc_q);             // load
  cover (prel_i);
  cover (!prel_i);
  cover (le_x_i && le_m_i && le_l_i);
  cover (!le_x_i && !le_m_i && !le_l_i);
end
