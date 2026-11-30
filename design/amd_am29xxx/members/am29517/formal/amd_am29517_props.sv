// Formal properties for the Am29517. Included inside amd_am29517 under
// `ifdef FORMAL. The commit contract uses a structural shadow: a copy
// of the DUT's flop structure driven by the same clock/enable and the
// same (independently recomputed) D expressions — any behavioral
// divergence between the DUT and the shadow is caught at the clock
// edge, and the equality is 1-inductive. The combinational
// multiply/FA/round path is asserted against the recomputed reference
// continuously; it is additionally verified by the lockstep vectors
// against the independent integer oracle (testplan.md).
logic past_valid = 1'b0;

// combinational contracts: mode-conditional exact multiply, FA
// transform, RND add, feedthrough mux, and the port mux/enable.
// Each multiply is isolated in its own typed wire: a ternary mixing
// signed and unsigned branches corrupts the signed context in yosys
// elaboration (the DUT uses if/else statements, the reference uses
// these wires — same arithmetic, independent elaboration).
wire signed [15:0] sx = $signed(x_q);
wire signed [15:0] sy = $signed(y_q);
wire signed [16:0] sxu = $signed({1'b0, x_q});
wire signed [16:0] syu = $signed({1'b0, y_q});
wire signed [31:0] prod_tt = sx * sy;
wire signed [31:0] prod_tu = sx * syu;
wire signed [31:0] prod_ut = sxu * sy;
wire [31:0] prod_uu = x_q * y_q;
wire [31:0] ref_prod = (xm_q && ym_q) ? prod_tt[31:0]
                       : (xm_q) ? prod_tu[31:0]
                       : (ym_q) ? prod_ut[31:0]
                       : prod_uu[31:0];
wire [31:0] ref_shifted = fa_i ? ref_prod[31:0]
                               : {ref_prod[30:15], ref_prod[31],
                                  ref_prod[14:0]};
wire [31:0] ref_rounded = ref_shifted
                          + (rnd_q ? 32'h0000_8000 : 32'b0);
wire [15:0] ref_msp_c = ref_rounded[31:16];
wire [15:0] ref_lsp_c = ref_rounded[15:0];
wire [15:0] ref_msp_vis = ft_i ? ref_msp_c : msp_q;
wire [15:0] ref_lsp_vis = ft_i ? ref_lsp_c : lsp_q;

always @* begin
  assert (msp_vis == ref_msp_vis);
  assert (lsp_vis == ref_lsp_vis);
  assert (p_oe_o == ~oep_i);
  assert (y_oe_o == ~oel_i);
  if (!oep_i) begin
    assert (p_o == (msp_sel_i ? ref_lsp_vis : ref_msp_vis));
  end
  if (!oel_i) begin
    assert (y_o == ref_lsp_vis);
  end
end

// structural shadow: same clock/enable-to-D structure as the DUT
// registers, with the MSP/LSP shadow capturing the recomputed
// reference path
logic [15:0] sh_x, sh_y, sh_msp, sh_lsp;
logic        sh_xm, sh_ym, sh_rnd;

always_ff @(posedge clk_i) begin
  if (!enx_ni) begin
    sh_x <= x_i;
    sh_xm <= xm_i;
    sh_rnd <= rnd_i;
  end
  if (!eny_ni) begin
    sh_y <= y_i;
    sh_ym <= ym_i;
    sh_rnd <= rnd_i;
  end
  if (!enp_ni) begin
    sh_msp <= ref_msp_c;
    sh_lsp <= ref_lsp_c;
  end
end

// align the shadow's power-up with the DUT's (arbitrary) initial state
// so the equality assertion holds from step 0; the contract is that
// equal starting states stay equal under the commit rules — any
// commit-logic divergence between the DUT and the shadow breaks it
initial begin
  assume (sh_x == x_q);
  assume (sh_y == y_q);
  assume (sh_msp == msp_q);
  assume (sh_lsp == lsp_q);
  assume (sh_xm == xm_q);
  assume (sh_ym == ym_q);
  assume (sh_rnd == rnd_q);
end

always @(posedge clk_i) begin
  if (past_valid) begin
    assert (x_q == sh_x);
    assert (xm_q == sh_xm);
    assert (y_q == sh_y);
    assert (ym_q == sh_ym);
    assert (rnd_q == sh_rnd);
    assert (msp_q == sh_msp);
    assert (lsp_q == sh_lsp);
  end
  past_valid <= 1'b1;
end

// cover: operand-mode combos, FA both values, rounding, feedthrough,
// port mux/enable combos, and the enable classes
always @(posedge clk_i) begin
  if (past_valid) begin
    cover (xm_q && ym_q);
    cover (xm_q && !ym_q);
    cover (!xm_q && ym_q);
    cover (!xm_q && !ym_q);
    cover (fa_i);
    cover (!fa_i && xm_q && ym_q);
    cover (rnd_q);
    cover (ft_i);
    cover (msp_sel_i);
    cover (!msp_sel_i);
    cover (!oep_i);
    cover (!oel_i);
    cover (!enx_ni);
    cover (!eny_ni);
    cover (!enp_ni);
    cover (enx_ni && eny_ni && enp_ni);
  end
end
