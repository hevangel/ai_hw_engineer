// Xilinx XC2064 Logic Cell Array (1985): configuration, memory, CLBs, IOBs and pins.
// The full chip is xc2064.sv, which adds the interconnect (xc2064_route).
//
// Contents: configuration controller and 160 x 71 configuration memory, 64 CLBs and 58
// IOBs decoded from that memory. The programmable interconnect (switch matrices, PIPs,
// long lines, direct connections, global/alternate buffers and repowering buffers) is NOT
// decoded from the bitstream in this profile: the CLB block pins (A-D, K, X, Y), the IOB
// block pins (O, TS, I) and the four edge I/O clocks are exposed as "fabric" ports, and a
// testbench or harness supplies the connectivity (spec section 3.3).
//
// Pins are modeled as a vector indexed by PLCC-68 pin number: pad_in is the level at the
// pin, pad_out/pad_oe the device driver, pad_pullup the internal weak pull-up.

module xc2064_blocks
#(
  parameter int POR_CYCLES      = 64,
  parameter int MASTER_POR_MULT = 4,
  parameter int MASTER_CCLK_DIV = 4
)(
  input  logic                 clk,          // model reference clock (internal oscillator)
  input  logic                 por_n,        // model of the internal power-on reset
  input  logic                 route_settled, // tie 1 when no interconnect model is attached
  input  logic [68:1]          pad_in,
  output logic [68:1]          pad_out,
  output logic [68:1]          pad_oe,
  output logic [68:1]          pad_pullup,
  // Block pins. With the interconnect attached, CLB outputs feed CLB inputs through the routing:
  // a real combinational feedback path of the device.
  input  logic [xc2064_pkg::NUM_CLB-1:0]   clb_a,
  input  logic [xc2064_pkg::NUM_CLB-1:0]   clb_b,
  input  logic [xc2064_pkg::NUM_CLB-1:0]   clb_c,
  input  logic [xc2064_pkg::NUM_CLB-1:0]   clb_d,
  input  logic [xc2064_pkg::NUM_CLB-1:0]   clb_k,
  output logic [xc2064_pkg::NUM_CLB-1:0]   clb_x,
  output logic [xc2064_pkg::NUM_CLB-1:0]   clb_y,
  output logic [xc2064_pkg::NUM_CLB-1:0]   clb_q,
  input  logic [xc2064_pkg::NUM_IOB-1:0]   iob_o,
  input  logic [xc2064_pkg::NUM_IOB-1:0]   iob_ts,
  output logic [xc2064_pkg::NUM_IOB-1:0]   iob_i,
  input  logic [3:0]           io_clk,       // top, right, bottom, left
  // status / observation
  output logic                 operating,
  output logic                 cfg_clearing,
  output logic [2:0]           cfg_mode,
  output logic                 cfg_mem_full,
  output logic [xc2064_pkg::LEN_BITS-1:0]  cfg_length,
  output logic [xc2064_pkg::LEN_BITS-1:0]  cfg_count,
  output logic                 gsr,
  output logic                 gts,
  output logic                 pd,
  output logic [xc2064_pkg::CFG_BITS-1:0]  cfg,
  output logic [xc2064_pkg::NUM_CLB*xc2064_pkg::CLB_CFG_W-1:0] clb_cfg,  // flat clb_cfg_t array
  output logic [xc2064_pkg::NUM_IOB*xc2064_pkg::IOB_CFG_W-1:0] iob_cfg,  // flat iob_cfg_t array
  output xc2064_pkg::glb_cfg_t             glb_cfg
);


  // PLCC-68 dedicated and configuration pins (XC2000 data sheet, XC2064 pin table).
  localparam int P_PWRDWN = 10, P_M1 = 25, P_M0 = 26, P_M2 = 27, P_HDC = 28, P_LDC = 30;
  localparam int P_RESET = 44, P_DONE = 45, P_RCLK = 57, P_DIN = 58, P_DOUT = 59, P_CCLK = 60;
  localparam int P_CS0 = 50, P_CS1 = 51, P_CS2 = 54, P_WRT = 56;
  // D7..D0 and A15..A0 for the parallel master modes.
  localparam logic [8*7-1:0]  D_PIN = {7'd41, 7'd42, 7'd48, 7'd50, 7'd51, 7'd54, 7'd56, 7'd58};
  localparam logic [16*7-1:0] A_PIN = {7'd65, 7'd67, 7'd2, 7'd4, 7'd6, 7'd8, 7'd9, 7'd7,
                                        7'd5, 7'd3, 7'd68, 7'd66, 7'd64, 7'd63, 7'd62, 7'd61};

  logic [7:0]  d_bus;
  logic [15:0] addr;
  logic        cclk_out, cclk_oe, dout, addr_oe, rclk, cfg_pins_oe, done_drive_low;
  logic        rdata, rdata_oe;
  /* verilator lint_off UNUSEDSIGNAL */
  logic        rb_active;                  // observed by the testbench
  /* verilator lint_on UNUSEDSIGNAL */

  always_comb
    for (int n = 0; n < 8; n++) d_bus[n] = pad_in[D_PIN[7*n +: 7]];

  xc2064_config #(
    .POR_CYCLES(POR_CYCLES), .MASTER_POR_MULT(MASTER_POR_MULT), .MASTER_CCLK_DIV(MASTER_CCLK_DIV)
  ) u_config (
    .clk, .por_n,
    .pwrdwn_n(pad_in[P_PWRDWN]), .reset_n(pad_in[P_RESET]),
    .m0(pad_in[P_M0]), .m1(pad_in[P_M1]), .m2(pad_in[P_M2]),
    .done_in(pad_in[P_DONE]), .cclk_in(pad_in[P_CCLK]), .din(pad_in[P_DIN]), .d_in(d_bus),
    .cs0_n(pad_in[P_CS0]), .cs1_n(pad_in[P_CS1]), .cs2(pad_in[P_CS2]), .wrt_n(pad_in[P_WRT]),
    .cclk_out, .cclk_oe, .dout, .addr, .addr_oe, .rclk, .cfg_pins_oe, .done_drive_low,
    .cfg, .gsr, .gts, .pd, .operating, .mode(cfg_mode),
    .route_settled, .rb_en(glb_cfg.readback_en), .rb_once(glb_cfg.readback_once),
    .rdata, .rdata_oe, .rb_active, .clearing(cfg_clearing), .mem_full(cfg_mem_full), .length_count(cfg_length), .clk_count(cfg_count)
  );

  xc2064_cfg_map u_map (.cfg, .clb_cfg, .iob_cfg, .glb_cfg);

  for (genvar n = 0; n < xc2064_pkg::NUM_CLB; n++) begin : g_clb
    xc2064_clb u_clb (
      .cfg(clb_cfg[n*xc2064_pkg::CLB_CFG_W +: xc2064_pkg::CLB_CFG_W]), .gsr,
      .a(clb_a[n]), .b(clb_b[n]), .c(clb_c[n]), .d(clb_d[n]), .k(clb_k[n]),
      .x(clb_x[n]), .y(clb_y[n]), .q(clb_q[n])
    );
  end

  logic [xc2064_pkg::NUM_IOB-1:0] iob_pad_out, iob_pad_oe;

  for (genvar n = 0; n < xc2064_pkg::NUM_IOB; n++) begin : g_iob
    xc2064_iob u_iob (
      .cfg(iob_cfg[n*xc2064_pkg::IOB_CFG_W +: xc2064_pkg::IOB_CFG_W]), .gsr, .gts, .pd, .io_clk(io_clk[xc2064_pkg::IOB_EDGE[2*n +: 2]]),
      .pad_in(pad_in[xc2064_pkg::IOB_PIN[7*n +: 7]]), .o(iob_o[n]), .ts(iob_ts[n]), .i(iob_i[n]),
      .pad_out(iob_pad_out[n]), .pad_oe(iob_pad_oe[n])
    );
  end

  always_comb begin
    pad_out    = '0;
    pad_oe     = '0;
    pad_pullup = '0;
    for (int n = 0; n < xc2064_pkg::NUM_IOB; n++) begin
      pad_out[xc2064_pkg::IOB_PIN[7*n +: 7]]    = iob_pad_out[n];
      pad_oe[xc2064_pkg::IOB_PIN[7*n +: 7]]     = iob_pad_oe[n];
      pad_pullup[xc2064_pkg::IOB_PIN[7*n +: 7]] = cfg_pins_oe;    // weak pull-up until the end of configuration
    end
    if (cfg_pins_oe) begin
      pad_out[P_HDC]  = 1'b1;  pad_oe[P_HDC]  = 1'b1;
      pad_out[P_LDC]  = 1'b0;  pad_oe[P_LDC]  = 1'b1;
      pad_out[P_DOUT] = dout;  pad_oe[P_DOUT] = 1'b1;
    end
    if (addr_oe) begin
      for (int n = 0; n < 16; n++) begin
        pad_out[A_PIN[7*n +: 7]] = addr[n];
        pad_oe[A_PIN[7*n +: 7]]  = 1'b1;
      end
      pad_out[P_RCLK] = rclk;  pad_oe[P_RCLK] = 1'b1;
    end
    pad_out[P_CCLK]    = cclk_out;
    pad_oe[P_CCLK]     = cclk_oe;
    pad_pullup[P_CCLK] = 1'b1;
    pad_out[P_DONE]    = 1'b0;               // open drain
    pad_oe[P_DONE]     = done_drive_low;
    pad_pullup[P_DONE] = glb_cfg.done_pullup & operating;
    pad_pullup[P_M2]   = cfg_pins_oe;
    pad_out[P_M1]      = rdata;              // M1/RDATA during readback
    pad_oe[P_M1]       = rdata_oe;
  end

endmodule
