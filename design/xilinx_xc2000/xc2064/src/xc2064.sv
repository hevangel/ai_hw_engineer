// Xilinx XC2064 Logic Cell Array (1985), PLCC-68 pin profile: the complete chip.
//
// xc2064_blocks holds the configuration controller, the 160 x 71 configuration memory, the
// 64 CLBs and the 58 IOBs; xc2064_route (generated) is the programmable interconnect that
// joins their block pins as programmed in the same memory (spec section 9).
//
// Pins are modeled as a vector indexed by PLCC-68 pin number: pad_in is the level at the
// pin, pad_out/pad_oe the device driver, pad_pullup the internal weak pull-up.

module xc2064
#(
  parameter int POR_CYCLES      = 64,
  parameter int MASTER_POR_MULT = 4,
  parameter int MASTER_CCLK_DIV = 4
)(
  input  logic                 clk,          // model reference clock (internal oscillator)
  input  logic                 por_n,        // model of the internal power-on reset
  input  logic [68:1]          pad_in,
  output logic [68:1]          pad_out,
  output logic [68:1]          pad_oe,
  output logic [68:1]          pad_pullup,
  // status / observation
  output logic                 operating,
  output logic                 route_settled,
  output logic [xc2064_pkg::NUM_CLB-1:0] clb_x,
  output logic [xc2064_pkg::NUM_CLB-1:0] clb_y,
  output logic [xc2064_pkg::NUM_CLB-1:0] clb_q,
  output logic [xc2064_pkg::NUM_IOB-1:0] iob_i,
  output logic [xc2064_pkg::CFG_BITS-1:0] cfg
);

  // Internal block pins and observation-only signals.
  /* verilator lint_off UNUSEDSIGNAL */
  logic [xc2064_pkg::NUM_CLB-1:0] clb_a, clb_b, clb_c, clb_d, clb_k;
  logic [xc2064_pkg::NUM_IOB-1:0] iob_o, iob_ts;
  logic [3:0]  io_clk;
  logic        clearing, gclk, aclk;
  logic [2:0]  cfg_mode;
  logic        cfg_mem_full, gsr, gts;
  logic [23:0] cfg_length, cfg_count;
  logic [xc2064_pkg::NUM_CLB*xc2064_pkg::CLB_CFG_W-1:0] clb_cfg;
  logic [xc2064_pkg::NUM_IOB*xc2064_pkg::IOB_CFG_W-1:0] iob_cfg;
  xc2064_pkg::glb_cfg_t glb_cfg;
  logic [xc2064_pkg::NUM_SINKS*8-1:0] sink_label;
  /* verilator lint_on UNUSEDSIGNAL */

  // Crystal oscillator (1986 Design Handbook p. 1-17, Fig. 10; p. 1-26 Battery Backup): an
  // inverting amplifier from XTL2 (P43) to XTL1 (P46), associated with the ACLK buffer.
  // Selected by ACLK multiplexer code 63, it runs as soon as that code is loaded ("active
  // before configuration is complete") and drives XTL1 in place of the IOB; its connection
  // to ACLK waits for the end of configuration. In power-down XTL1 is high impedance and
  // internal operation is suspended. ASSUMPTION A17: ACLK carries the amplifier output.
  localparam int P_XTL2 = 43, P_XTL1 = 46;
  logic [68:1] blk_out, blk_oe;
  logic        osc_sel, osc, pd;
  assign osc = (operating && !pd) ? ~pad_in[P_XTL2] : 1'b1;
  always_comb begin
    pad_out = blk_out;
    pad_oe  = blk_oe;
    if (osc_sel && !pd) begin
      pad_out[P_XTL1] = ~pad_in[P_XTL2];
      pad_oe[P_XTL1]  = 1'b1;
    end
  end

  xc2064_blocks #(
    .POR_CYCLES(POR_CYCLES), .MASTER_POR_MULT(MASTER_POR_MULT), .MASTER_CCLK_DIV(MASTER_CCLK_DIV)
  ) u_blocks (
    .clk, .por_n, .route_settled, .pad_in, .pad_out(blk_out), .pad_oe(blk_oe), .pad_pullup,
    .clb_a, .clb_b, .clb_c, .clb_d, .clb_k, .clb_x, .clb_y, .clb_q,
    .iob_o, .iob_ts, .iob_i, .io_clk,
    .operating, .cfg_clearing(clearing), .cfg_mode, .cfg_mem_full, .cfg_length, .cfg_count,
    .gsr, .gts, .pd, .cfg, .clb_cfg, .iob_cfg, .glb_cfg
  );

  xc2064_route u_route (
    .clk, .rst(clearing), .cfg, .clb_x, .clb_y, .iob_i,
    .clb_a, .clb_b, .clb_c, .clb_d, .clb_k, .iob_o, .iob_ts, .io_clk, .gclk, .aclk,
    .osc, .osc_sel, .settled(route_settled), .sink_label
  );

endmodule
