// AMD Am29C334 CMOS 64x18 four-port dual-access register file, digital model.
//
// Source: AMD "Am29C334 CMOS Four-Port Dual-Access Register File"
// (Preliminary, Publication #08786, Rev. B, Amendment /0, December 1987),
// pages 2-76..2-93 of the 1988 Am29C300/29300 Data Book.
//
// PIPE = 1 (pipe_n_i = 1): Non-Pipelined Mode (BD003022), functionally
//   compatible with the bipolar Am29334 — asynchronous byte-lane RAM
//   latches, read/write address muxes on WEAC/WEBC, and transparent/hold
//   output latches on LEA/LEB.
//
// PIPE = 0 (pipe_n_i = 0): Pipelined Mode (BD007021, WF023310) —
//   WEAC/WEBC become positive-edge clocks CLKA/CLKB, LEA/LEB are ignored,
//   YA/YB become edge-triggered output registers, and independent per-byte
//   forwarding comparators bypass live DA/DB pins around the RAM write path
//   when ARA/ARB matches AWA/AWB during an active byte write.
//
// ASSUMPTION: PIPE is hardwired static HIGH or LOW per datasheet p. 2-83;
//   dynamic switching does not transfer contents between ram_np and ram_p.
module amd_am29c334 #(
  parameter int WORDS = 64
) (
  input  logic [5:0]  ara_i, awa_i, arb_i, awb_i,
  input  logic [17:0] da_i, db_i,
  output logic [17:0] ya_o, yb_o,
  output logic        ya_oe_o, yb_oe_o,
  input  logic        lea_i, leb_i,
  input  logic        oea_n_i, oeb_n_i,
  input  logic        wea_c_n_i, wea_l_n_i, wea_h_n_i,
  input  logic        web_c_n_i, web_l_n_i, web_h_n_i,
  input  logic        pipe_n_i
`ifdef FORMAL
  , input logic fml_clk_i
`endif
);

  localparam int AW = 18;

  // =========================================================================
  // Mode 1: Non-Pipelined Mode (PIPE = 1, flow-through + output latches)
  // =========================================================================
  logic [8:0] ram_np_l [0:WORDS-1];
  logic [8:0] ram_np_h [0:WORDS-1];

  wire np_a_we_l = pipe_n_i && !wea_c_n_i && !wea_l_n_i;
  wire np_a_we_h = pipe_n_i && !wea_c_n_i && !wea_h_n_i;
  wire np_b_we_l = pipe_n_i && !web_c_n_i && !web_l_n_i;
  wire np_b_we_h = pipe_n_i && !web_c_n_i && !web_h_n_i;

  genvar g;
  generate
    for (g = 0; g < WORDS; g = g + 1) begin : g_np_cell
      always_latch begin
        if (np_a_we_l && awa_i == 6'(g))      ram_np_l[g] = da_i[8:0];
        else if (np_b_we_l && awb_i == 6'(g)) ram_np_l[g] = db_i[8:0];
      end
      always_latch begin
        if (np_a_we_h && awa_i == 6'(g))      ram_np_h[g] = da_i[17:9];
        else if (np_b_we_h && awb_i == 6'(g)) ram_np_h[g] = db_i[17:9];
      end
    end
  endgenerate

  wire [5:0]    np_rama   = wea_c_n_i ? ara_i : awa_i;
  wire [5:0]    np_ramb   = web_c_n_i ? arb_i : awb_i;
  wire [AW-1:0] np_ram_qa = {ram_np_h[np_rama], ram_np_l[np_rama]};
  wire [AW-1:0] np_ram_qb = {ram_np_h[np_ramb], ram_np_l[np_ramb]};

  logic [AW-1:0] ya_latch_q, yb_latch_q;
  always_latch begin
    if (pipe_n_i && lea_i) ya_latch_q = np_ram_qa;
    if (pipe_n_i && leb_i) yb_latch_q = np_ram_qb;
  end

  // =========================================================================
  // Mode 2: Pipelined Mode (PIPE = 0, CLKA/CLKB clocked + byte forwarding)
  // Dual-clock XOR Live Value Table (LVT) lets CLKA and CLKB operate either
  // locked or independently without multi-driver or delta-glitch hazards.
  // ASSUMPTION: simultaneous same-cell-same-byte writes on concurrent edges
  // are undefined per p. 2-83 and deterministically flip LVT priority.
  // =========================================================================
  logic [8:0] ram_pa_l [0:WORDS-1];
  logic [8:0] ram_pa_h [0:WORDS-1];
  logic [8:0] ram_pb_l [0:WORDS-1];
  logic [8:0] ram_pb_h [0:WORDS-1];
  logic       lvt_a_l  [0:WORDS-1];
  logic       lvt_a_h  [0:WORDS-1];
  logic       lvt_b_l  [0:WORDS-1];
  logic       lvt_b_h  [0:WORDS-1];

  always_ff @(posedge wea_c_n_i) begin
    if (!pipe_n_i) begin
      if (!wea_l_n_i) begin
        ram_pa_l[awa_i] <= da_i[8:0];
        lvt_a_l[awa_i]  <= ~lvt_b_l[awa_i];
      end
      if (!wea_h_n_i) begin
        ram_pa_h[awa_i] <= da_i[17:9];
        lvt_a_h[awa_i]  <= ~lvt_b_h[awa_i];
      end
    end
  end

  always_ff @(posedge web_c_n_i) begin
    if (!pipe_n_i) begin
      if (!web_l_n_i) begin
        ram_pb_l[awb_i] <= db_i[8:0];
        lvt_b_l[awb_i]  <= lvt_a_l[awb_i];
      end
      if (!web_h_n_i) begin
        ram_pb_h[awb_i] <= db_i[17:9];
        lvt_b_h[awb_i]  <= lvt_a_h[awb_i];
      end
    end
  end

  wire [8:0] ram_pa_read_l = (lvt_a_l[ara_i] ^ lvt_b_l[ara_i]) ? ram_pa_l[ara_i] : ram_pb_l[ara_i];
  wire [8:0] ram_pa_read_h = (lvt_a_h[ara_i] ^ lvt_b_h[ara_i]) ? ram_pa_h[ara_i] : ram_pb_h[ara_i];
  wire [8:0] ram_pb_read_l = (lvt_a_l[arb_i] ^ lvt_b_l[arb_i]) ? ram_pa_l[arb_i] : ram_pb_l[arb_i];
  wire [8:0] ram_pb_read_h = (lvt_a_h[arb_i] ^ lvt_b_h[arb_i]) ? ram_pa_h[arb_i] : ram_pb_h[arb_i];

  // Per-byte forwarding comparators (BD007021, p. 2-76 / 2-84)
  wire fwd_aa_l = !wea_l_n_i && (awa_i == ara_i);
  wire fwd_ba_l = !web_l_n_i && (awb_i == ara_i);
  wire fwd_aa_h = !wea_h_n_i && (awa_i == ara_i);
  wire fwd_ba_h = !web_h_n_i && (awb_i == ara_i);

  wire fwd_bb_l = !web_l_n_i && (awb_i == arb_i);
  wire fwd_ab_l = !wea_l_n_i && (awa_i == arb_i);
  wire fwd_bb_h = !web_h_n_i && (awb_i == arb_i);
  wire fwd_ab_h = !wea_h_n_i && (awa_i == arb_i);

  wire [8:0] mux_a_l = fwd_aa_l ? da_i[8:0]  : (fwd_ba_l ? db_i[8:0]  : ram_pa_read_l);
  wire [8:0] mux_a_h = fwd_aa_h ? da_i[17:9] : (fwd_ba_h ? db_i[17:9] : ram_pa_read_h);
  wire [8:0] mux_b_l = fwd_bb_l ? db_i[8:0]  : (fwd_ab_l ? da_i[8:0]  : ram_pb_read_l);
  wire [8:0] mux_b_h = fwd_bb_h ? db_i[17:9] : (fwd_ab_h ? da_i[17:9] : ram_pb_read_h);

  logic [AW-1:0] ya_pipe_q, yb_pipe_q;
  always_ff @(posedge wea_c_n_i) begin
    if (!pipe_n_i) ya_pipe_q <= {mux_a_h, mux_a_l};
  end
  always_ff @(posedge web_c_n_i) begin
    if (!pipe_n_i) yb_pipe_q <= {mux_b_h, mux_b_l};
  end

  assign ya_oe_o = !oea_n_i;
  assign yb_oe_o = !oeb_n_i;
  assign ya_o    = pipe_n_i ? ya_latch_q : ya_pipe_q;
  assign yb_o    = pipe_n_i ? yb_latch_q : yb_pipe_q;

`ifdef FORMAL
  `include "amd_am29c334_props.sv"
`endif
endmodule
