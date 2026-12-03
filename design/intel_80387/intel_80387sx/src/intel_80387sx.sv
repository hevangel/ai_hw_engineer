// Intel 80387SX: the 80387 behind the 16-bit 386SX coprocessor bus.
//
// Host interface (386SX side, Intel386 SX datasheet 240187 coprocessor
// interface; 80387SX datasheet 240225 bus operation):
//   NPS1# = M/IO# (I/O cycles), NPS2 = A23, CMD0# = A2, ADS#, W/R#, D15-D0,
//   READY# (system), READYO# (387SX ready output, routed to READY# by the
//   board), PEREQ, BUSY#, ERROR#.
//   8000F8h/8000FAh (CMD0# = 0): opcode write, status read
//   8000FCh/8000FEh (CMD0# = 1): operand data
// The 386 moves the opcode word and each operand doubleword as two 16-bit
// cycles, low half first; the status word is one cycle. The architectural
// part (intel_80387_cpi around the shared x87 controller, VARIANT 2) is the
// same as the 387DX's and is reused unchanged.
//
// ASSUMPTION: P4. The 387SX has no A1 input, so it pairs the two halves of
// a doubleword by order: the first opcode or data cycle after a completed
// pair is the low half, the next one the high half. Status reads do not
// take part in the pairing.
// ASSUMPTION: P5. READYO# is asserted in the first T2 of every 387SX cycle
// (no wait states); the 387SX's own READYO# wait-state timing and STEN are
// not modelled (P3).
module intel_80387sx (
    input  logic        clk,
    input  logic        rst_n,
    // 386SX bus
    input  logic        ads_n,
    input  logic        w_r,        // W/R#: 1 = write
    input  logic        nps1_n,     // M/IO#
    input  logic        nps2,       // A23
    input  logic        cmd0_n,     // A2
    input  logic        ready_n,    // system READY#
    input  logic [15:0] d_i,
    output logic [15:0] d_o,
    output logic        d_oe,
    output logic        readyo_n,
    output logic        pereq_o,
    output logic        busy_n_o,
    output logic        error_n_o,
    // State for observation
    output logic [15:0] cw_o, sw_o, tw_o,
    output logic [639:0] regs_o
);
  // Cycle tracking: every bus cycle (to know which cycle READY# ends) and
  // one pipelined successor (NA#). ADS# is sampled at the end of T1 (or of a
  // T2 for a pipelined address), so a tracked cycle is always in T2.
  logic cur_on, cur_sel, cur_wr, cur_cmd;
  logic nxt_on, nxt_sel, nxt_wr, nxt_cmd;
  logic sel;
  assign sel = !nps1_n && nps2;

  // Pairing of 16-bit halves (P4).
  logic hi;
  logic [15:0] lo_q;

  // Strobes to the architectural part.
  logic wr_s, rd_s, cmd_s;
  logic [31:0] wd_s;
  logic [31:0] rdata;
  logic [15:0] status;

  intel_80387_cpi u_cpi (
      .clk(clk), .rst_n(rst_n), .wr_i(wr_s), .rd_i(rd_s), .cmd_i(cmd_s), .wdata_i(wd_s),
      .rdata_o(rdata), .status_o(status), .pereq_o(pereq_o), .busy_n_o(busy_n_o),
      .error_n_o(error_n_o), .cw_o(cw_o), .sw_o(sw_o), .tw_o(tw_o), .regs_o(regs_o));

  assign readyo_n = !(cur_on && cur_sel);
  assign d_oe = cur_on && cur_sel && !cur_wr;
  assign d_o = cur_cmd ? status : (hi ? rdata[31:16] : rdata[15:0]);

  logic done;
  assign done = cur_on && !ready_n;

  always_ff @(posedge clk) begin
    wr_s <= 1'b0; rd_s <= 1'b0;
    if (!rst_n) begin
      cur_on <= 1'b0; cur_sel <= 1'b0; cur_wr <= 1'b0; cur_cmd <= 1'b0;
      nxt_on <= 1'b0; nxt_sel <= 1'b0; nxt_wr <= 1'b0; nxt_cmd <= 1'b0;
      hi <= 1'b0; lo_q <= 16'b0; cmd_s <= 1'b0; wd_s <= 32'b0;
    end else begin
      // End of one of our cycles: hand a completed doubleword to the core.
      if (done && cur_sel && !(cur_cmd && !cur_wr)) begin
        if (!hi) begin
          hi <= 1'b1;
          if (cur_wr) lo_q <= d_i;
        end else begin
          hi <= 1'b0;
          cmd_s <= cur_cmd;
          if (cur_wr) begin wr_s <= 1'b1; wd_s <= {d_i, lo_q}; end
          else rd_s <= 1'b1;
        end
      end
      // Cycle sequencing (ADS# in T2 of a cycle is a pipelined address).
      if (done) begin
        if (nxt_on) begin
          cur_on <= 1'b1; cur_sel <= nxt_sel; cur_wr <= nxt_wr; cur_cmd <= nxt_cmd;
          nxt_on <= 1'b0;
        end else if (!ads_n) begin
          // Address issued in the last T2 (NA#): the next state is its T2.
          cur_on <= 1'b1; cur_sel <= sel; cur_wr <= w_r; cur_cmd <= !cmd0_n;
        end else cur_on <= 1'b0;
      end else if (cur_on) begin
        if (!ads_n) begin
          nxt_on <= 1'b1; nxt_sel <= sel; nxt_wr <= w_r; nxt_cmd <= !cmd0_n;
        end
      end else if (!ads_n) begin
        // ADS# in T1: the next state is T2.
        cur_on <= 1'b1; cur_sel <= sel; cur_wr <= w_r; cur_cmd <= !cmd0_n;
      end
    end
  end
endmodule
