// Xilinx XC2064 Logic Cell Array -- shared constants and decoded configuration types.
//
// Sources: Xilinx, "Programmable Gate Array Design Handbook", first edition (1986),
// XC2064/XC2018 data sheet pp. 1-8..1-35 (array size, 160 x 71 configuration frames,
// configuration modes, CLB/IOB structure). Bit placement of the decoded fields comes from
// the third-party XC2064 bit map (see ../references/README.md and scripts/gen_cfg_map.py).

package xc2064_pkg;

  localparam int FRAMES      = 160;              // configuration data frames (1986 Fig. 13)
  localparam int FRAME_BITS  = 71;               // data bits per frame (1986 Fig. 13)
  localparam int CFG_BITS    = FRAMES * FRAME_BITS;
  localparam int NUM_CLB     = 64;               // 8 x 8 CLB matrix
  localparam int NUM_IOB     = 58;               // user I/O blocks
  localparam int LEN_BITS    = 24;               // length count width
  /* verilator lint_off UNUSEDPARAM */  // used by the full chip only
  localparam int NUM_SINKS   = 442;              // interconnect sinks: 64 x A-D,K, 58 x O,T, GCLK, ACLK, 4 I/O clocks
  /* verilator lint_on UNUSEDPARAM */

  // Configuration modes, encoded as {M2, M1, M0} (1986 Fig. 14; XC2000 pin table).
  localparam logic [2:0] MODE_MASTER_SERIAL = 3'b000;
  localparam logic [2:0] MODE_MASTER_LOW    = 3'b100;
  localparam logic [2:0] MODE_MASTER_HIGH   = 3'b110;
  localparam logic [2:0] MODE_PERIPHERAL    = 3'b101;
  localparam logic [2:0] MODE_SLAVE         = 3'b111;

  // Decoded CLB configuration. All fields are in logical (active-high) form; the
  // generated map xc2064_cfg_map applies the stored-bit polarity.
  typedef struct packed {
    logic [7:0] lut_f;      // F table, indexed {in3, in2, in1}
    logic [7:0] lut_g;      // G table, indexed {in3, in2, in1}
    logic       f_in1_a;    // F variable 1: 1 = A, 0 = B
    logic       f_in2_b;    // F variable 2: 1 = B, 0 = C
    logic       f_in3_c;    // F variable 3: C (has priority over f_in3_d)
    logic       f_in3_d;    // F variable 3: D; neither set selects storage output Q
    logic       g_in1_a;
    logic       g_in2_b;
    logic       g_in3_c;
    logic       g_in3_d;
    logic       sep_fg;     // 1: two independent 3-input functions (Base FG)
                            // 0: B input selects between the two tables (Base F / FGM)
    logic       latch;      // 1: level-sensitive latch, 0: edge-triggered flip-flop
    logic       clk_en;     // storage element clock enabled
    logic       clk_sel_c;  // clock/enable from input C (else K-pin multiplexer)
    logic       clk_inv;    // stored clock-inversion control
    logic [1:0] k_mux;      // K-pin multiplexer code; 2'b00 selects the internal G function
    logic       set_en;
    logic       set_sel_f;  // set source: 1 = F, 0 = A
    logic       res_en;
    logic       res_sel_g;  // reset source: 1 = G, 0 = D
    logic       x_sel_g;    // X output = G (priority)
    logic       x_sel_f;    // X output = F (else Q)
    logic       y_sel_g;
    logic       y_sel_f;
  } clb_cfg_t;

  localparam int CLB_CFG_W = 39;   // $bits(clb_cfg_t), checked by tb_top

  // Decoded IOB configuration.
  typedef struct packed {
    logic in_reg;           // 1: registered input (I = Q), 0: direct pad input
    logic tri_ctl;          // output buffer controlled by the TS (T) block pin
    logic buf_on;           // output buffer permanently on (when tri_ctl is 0)
  } iob_cfg_t;

  localparam int IOB_CFG_W = 3;    // $bits(iob_cfg_t), checked by tb_top

  // Device-wide option bits.
  typedef struct packed {
    logic done_pullup;      // DONE/PROG internal pull-up enabled
    logic ttl_inputs;       // 1 = TTL thresholds, 0 = CMOS thresholds
    logic readback_en;      // readback enabled (readback itself is not modeled)
    logic readback_once;    // single (vs unlimited) readback when enabled
  } glb_cfg_t;

  // PLCC-68 package pin of IOB index i (IOB_PIN[7*i +: 7]), in ascending pin order (XC2000 data
  // sheet "XC2064 Configuration Pin Assignments": pins 1, 10, 18, 25, 26, 35, 44, 45, 52 and
  // 60 are dedicated or power pins, the remaining 58 are user I/O).
  localparam logic [NUM_IOB*7-1:0] IOB_PIN = {
    7'd68, 7'd67, 7'd66, 7'd65, 7'd64, 7'd63, 7'd62, 7'd61, 7'd59, 7'd58,
    7'd57, 7'd56, 7'd55, 7'd54, 7'd53, 7'd51, 7'd50, 7'd49, 7'd48, 7'd47,
    7'd46, 7'd43, 7'd42, 7'd41, 7'd40, 7'd39, 7'd38, 7'd37, 7'd36, 7'd34,
    7'd33, 7'd32, 7'd31, 7'd30, 7'd29, 7'd28, 7'd27, 7'd24, 7'd23, 7'd22,
    7'd21, 7'd20, 7'd19, 7'd17, 7'd16, 7'd15, 7'd14, 7'd13, 7'd12, 7'd11,
    7'd9, 7'd8, 7'd7, 7'd6, 7'd5, 7'd4, 7'd3, 7'd2
  };

  // Die edge (0 top, 1 right, 2 bottom, 3 left; IOBs on one edge share a clock, 1986
  // Handbook p. 1-11) of IOB index i (IOB_EDGE[2*i +: 2]) (third-party die map, Shirriff iob.js): top P61-P68 and P2-P9,
  // right P46-P59, bottom P27-P43, left P11-P24.
  localparam logic [NUM_IOB*2-1:0] IOB_EDGE = {
    2'd0, 2'd0, 2'd0, 2'd0, 2'd0, 2'd0, 2'd0, 2'd0, 2'd1, 2'd1, 2'd1, 2'd1, 2'd1, 2'd1, 2'd1, 2'd1,
    2'd1, 2'd1, 2'd1, 2'd1, 2'd1, 2'd2, 2'd2, 2'd2, 2'd2, 2'd2, 2'd2, 2'd2, 2'd2, 2'd2, 2'd2, 2'd2,
    2'd2, 2'd2, 2'd2, 2'd2, 2'd2, 2'd3, 2'd3, 2'd3, 2'd3, 2'd3, 2'd3, 2'd3, 2'd3, 2'd3, 2'd3, 2'd3,
    2'd3, 2'd3, 2'd0, 2'd0, 2'd0, 2'd0, 2'd0, 2'd0, 2'd0, 2'd0
  };

endpackage
