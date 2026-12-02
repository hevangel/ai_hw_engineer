// Formal top-level wrappers for formal/xc2064.sby. The properties live inline in the RTL
// under `ifdef FORMAL; these wrappers only bind free (anyconst/anyseq) stimulus and leave
// the 11,360-bit configuration memory unobserved so that it is pruned.
`ifdef FORMAL
module xc2064_clb_formal
(
  input logic gsr, a, b, c, d, k
);

  (* anyconst *) xc2064_pkg::clb_cfg_t cfg;
  logic x, y, q;
  // Encodings that XACT never produces (spec A1, A6) are excluded.
  always_comb begin
    assume (!(cfg.f_in3_c && cfg.f_in3_d));
    assume (!(cfg.g_in3_c && cfg.g_in3_d));
  end
  xc2064_clb dut (.cfg, .gsr, .a, .b, .c, .d, .k, .x, .y, .q);
endmodule

module xc2064_config_formal
(
  input logic       clk, por_n, pwrdwn_n, reset_n, m0, m1, m2, done_in, cclk_in, din, route_settled, rb_en, rb_once,
  input logic [7:0] d_in,
  input logic       cs0_n, cs1_n, cs2, wrt_n
);

  logic             cclk_out, cclk_oe, dout, addr_oe, rclk, cfg_pins_oe, done_drive_low;
  logic             gsr, gts, pd, operating, mem_full, clearing, rdata, rdata_oe, rb_active;
  logic [15:0]      addr;
  logic [2:0]       mode;
  logic [23:0]      length_count, clk_count;
  logic [xc2064_pkg::CFG_BITS-1:0] cfg;
  xc2064_config #(.POR_CYCLES(2), .MASTER_POR_MULT(2), .MASTER_CCLK_DIV(1)) dut (.*);
endmodule
`endif
