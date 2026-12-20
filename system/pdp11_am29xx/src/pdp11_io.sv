`timescale 1ns/1ps
// Unibus devices of the baseline 11/20: the KL11 console teletype
// (DL11-compatible registers at 177560-177566, vectors 060/064, BR4) and the
// KW11-L line clock (177546, vector 100, BR6), and the PC11 high-speed
// paper-tape reader (177550-177552, vector 070) and punch (177554-177556,
// vector 074), both BR4. Register behaviour follows SIMH pdp11_stddev.c and
// pdp11_pt.c, the independent reference model.
//
// Timing reference: the microcode raises count_i where SIMH decrements its
// instruction counter (each instruction fetch and each WAIT idle pass), so
// "the output completes 100 counts after the buffer write" (SIMH
// SERIAL_OUT_WAIT) is reproduced exactly. tty_fast_i shortens that for the
// panel. The keyboard is a host FIFO taken when the receiver is not done.
// The paper-tape reader asks the host for the next byte when its read
// completes (SERIAL_IN_WAIT, 100 counts after GO); the punch hands the host
// a byte 100 counts after a buffer write. "Attached" inputs say whether a
// tape is mounted: without one the device reports ERR at once, as SIMH does.
// The LP11 line printer (177514-177516, vector 200, BR4) follows SIMH
// pdp11_lp.c: a character is printed at the next instruction boundary, CR,
// LF and FF after 100 counts; DONE and ERR are set when it is printed, ERR
// cleared again when paper is loaded (the host output is attached).
// ASSUMPTION A6: 100-count completion times as SIMH; keyboard and line clock
// are host-timed and not in lockstep with SIMH's wall-clock sources.
// ASSUMPTION A11: PC11 register semantics as SIMH pdp11_pt.c.
`ifndef PDP11_IO_SV
`define PDP11_IO_SV

module pdp11_io #(
    parameter int TTO_WAIT = 100
) (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        bus_reset_i,    // RESET instruction / console START
    input  logic [15:0] addr_i,
    input  logic        rd_i,           // read strobe (side effects)
    input  logic        we_i,
    input  logic        byte_i,
    input  logic [15:0] wdata_i,        // byte writes: the byte in [7:0]
    output logic [15:0] rdata_o,
    output logic        hit_o,          // address decodes to a device register
    output logic [2:0]  irq_level_o,    // highest pending bus request (0 = none)
    output logic [7:0]  irq_vec_o,
    input  logic        int_ack_i,      // acknowledge the request on irq_vec_o
    input  logic        count_i,
    input  logic        tick_i,
    input  logic        tty_fast_i,
    input  logic        kbd_valid_i,
    input  logic [7:0]  kbd_data_i,
    output logic        kbd_pop_o,
    output logic [7:0]  tty_data_o,
    output logic        tty_stb_o,
    input  logic        ptr_attached_i, // a tape is mounted in the reader
    input  logic        ptr_valid_i,    // the next tape byte is available
    input  logic [7:0]  ptr_data_i,
    output logic        ptr_pop_o,      // the reader took ptr_data_i
    input  logic        ptp_attached_i, // the punch has tape
    output logic [7:0]  ptp_data_o,
    output logic        ptp_stb_o,
    input  logic        lpt_attached_i, // the printer has paper
    output logic [6:0]  lpt_data_o,
    output logic        lpt_stb_o
);

  logic       tti_done, tti_ie, tti_req;
  logic [7:0] tti_buf;
  logic       tto_done, tto_ie, tto_req, tto_busy;
  logic [7:0] tto_buf;
  logic       clk_done, clk_ie, clk_req;
  logic [31:0] now_q, tto_due;
  // PC11: CSR bits ERR 15, BUSY 11 (reader), DONE 7, IE 6, GO 0 (reader).
  logic       ptr_err, ptr_busy, ptr_done, ptr_ie, ptr_req;
  logic [7:0] ptr_buf;
  logic [31:0] ptr_due;
  logic       ptp_err, ptp_busy, ptp_done, ptp_ie, ptp_req;
  logic [7:0] ptp_buf;
  logic [31:0] ptp_due;
  // LP11: CSR bits ERR 15, DONE 7, IE 6.
  logic       lpt_err, lpt_busy, lpt_done, lpt_ie, lpt_req;
  logic [6:0] lpt_buf;
  logic [31:0] lpt_due;

  wire sel_tks = addr_i[15:1] == 15'(16'o177560 >> 1);
  wire sel_tkb = addr_i[15:1] == 15'(16'o177562 >> 1);
  wire sel_tps = addr_i[15:1] == 15'(16'o177564 >> 1);
  wire sel_tpb = addr_i[15:1] == 15'(16'o177566 >> 1);
  wire sel_lks = addr_i[15:1] == 15'(16'o177546 >> 1);
  wire sel_prs = addr_i[15:1] == 15'(16'o177550 >> 1);
  wire sel_prb = addr_i[15:1] == 15'(16'o177552 >> 1);
  wire sel_pps = addr_i[15:1] == 15'(16'o177554 >> 1);
  wire sel_ppb = addr_i[15:1] == 15'(16'o177556 >> 1);
  wire sel_lps = addr_i[15:1] == 15'(16'o177514 >> 1);
  wire sel_lpb = addr_i[15:1] == 15'(16'o177516 >> 1);
  // Byte writes to the odd (high) byte of a CSR change nothing (SIMH).
  wire even = !byte_i || !addr_i[0];

  assign hit_o = sel_tks | sel_tkb | sel_tps | sel_tpb | sel_lks |
                 sel_prs | sel_prb | sel_pps | sel_ppb | sel_lps | sel_lpb;

  always_comb begin
    rdata_o = 16'd0;
    if (sel_tks) rdata_o = {8'd0, tti_done, tti_ie, 6'd0};
    if (sel_tkb) rdata_o = {8'd0, tti_buf};
    if (sel_tps) rdata_o = {8'd0, tto_done, tto_ie, 6'd0};
    if (sel_tpb) rdata_o = {8'd0, tto_buf};
    if (sel_lks) rdata_o = {8'd0, clk_done, clk_ie, 6'd0};
    if (sel_prs) rdata_o = {ptr_err, 3'd0, ptr_busy, 3'd0, ptr_done, ptr_ie, 6'd0};
    if (sel_prb) rdata_o = {8'd0, ptr_buf};
    if (sel_pps) rdata_o = {ptp_err, 7'd0, ptp_done, ptp_ie, 6'd0};
    if (sel_ppb) rdata_o = {8'd0, ptp_buf};
    if (sel_lps) rdata_o = {lpt_err, 7'd0, lpt_done, lpt_ie, 6'd0};
    if (sel_lpb) rdata_o = {9'd0, lpt_buf};
  end

  // The microcode counts an instruction at its fetch, SIMH counts it when
  // it ends: a 100-count wait set by instruction W ends between W+100 and
  // W+101. DONE shows from W+101 on (due = W+101), and the request is
  // already up while W+100 runs so the interrupt comes ahead of W+101; an
  // acknowledge of that early request finishes the service at once.
  // The teleprinter, paper-tape reader and punch work the same way.
  wire tto_early = tto_busy && tto_ie && (now_q + 32'd1 >= tto_due);
  wire tto_acked = int_ack_i && irq_vec_o == 8'o064;
  wire ptr_early = ptr_busy && ptr_ie && (now_q + 32'd1 >= ptr_due);
  wire ptr_acked = int_ack_i && irq_vec_o == 8'o070;
  wire ptp_early = ptp_busy && ptp_ie && (now_q + 32'd1 >= ptp_due);
  wire ptp_acked = int_ack_i && irq_vec_o == 8'o074;
  wire lpt_early = lpt_busy && lpt_ie && (now_q + 32'd1 >= lpt_due);
  wire lpt_acked = int_ack_i && irq_vec_o == 8'o200;

  // Bus request priority: BR6 (clock) above BR4; within BR4 the SIMH
  // interrupt-bit order TTI, TTO, PTR, PTP, LPT.
  always_comb begin
    irq_level_o = 3'd0;
    irq_vec_o = 8'd0;
    if (clk_req) begin irq_level_o = 3'd6; irq_vec_o = 8'o100; end
    else if (tti_req) begin irq_level_o = 3'd4; irq_vec_o = 8'o060; end
    else if (tto_req || tto_early) begin irq_level_o = 3'd4; irq_vec_o = 8'o064; end
    else if (ptr_req || ptr_early) begin irq_level_o = 3'd4; irq_vec_o = 8'o070; end
    else if (ptp_req || ptp_early) begin irq_level_o = 3'd4; irq_vec_o = 8'o074; end
    else if (lpt_req || lpt_early) begin irq_level_o = 3'd4; irq_vec_o = 8'o200; end
  end

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      tti_done <= 1'b0; tti_ie <= 1'b0; tti_req <= 1'b0; tti_buf <= 8'd0;
      tto_done <= 1'b1; tto_ie <= 1'b0; tto_req <= 1'b0; tto_busy <= 1'b0; tto_buf <= 8'd0;
      clk_done <= 1'b1; clk_ie <= 1'b0; clk_req <= 1'b0;
      now_q <= 32'd0; tto_due <= 32'd0;
      kbd_pop_o <= 1'b0; tty_stb_o <= 1'b0; tty_data_o <= 8'd0;
      ptr_err <= 1'b1; ptr_busy <= 1'b0; ptr_done <= 1'b0; ptr_ie <= 1'b0; ptr_req <= 1'b0;
      ptr_buf <= 8'd0; ptr_due <= 32'd0; ptr_pop_o <= 1'b0;
      ptp_err <= 1'b1; ptp_busy <= 1'b0; ptp_done <= 1'b1; ptp_ie <= 1'b0; ptp_req <= 1'b0;
      ptp_buf <= 8'd0; ptp_due <= 32'd0; ptp_stb_o <= 1'b0; ptp_data_o <= 8'd0;
      lpt_err <= 1'b1; lpt_busy <= 1'b0; lpt_done <= 1'b1; lpt_ie <= 1'b0; lpt_req <= 1'b0;
      lpt_buf <= 7'd0; lpt_due <= 32'd0; lpt_stb_o <= 1'b0; lpt_data_o <= 7'd0;
    end else begin
      lpt_stb_o <= 1'b0;
      kbd_pop_o <= 1'b0;
      tty_stb_o <= 1'b0;
      ptr_pop_o <= 1'b0;
      ptp_stb_o <= 1'b0;
      now_q <= now_q + {31'd0, count_i};

      // Interrupt acknowledge clears the request flip-flop (SIMH get_vector).
      if (int_ack_i) begin
        if (irq_vec_o == 8'o100) clk_req <= 1'b0;
        if (irq_vec_o == 8'o060) tti_req <= 1'b0;
        if (irq_vec_o == 8'o064) tto_req <= 1'b0;
        if (irq_vec_o == 8'o070) ptr_req <= 1'b0;
        if (irq_vec_o == 8'o074) ptp_req <= 1'b0;
        if (irq_vec_o == 8'o200) lpt_req <= 1'b0;
      end

      // Reader service (SIMH ptr_svc): ERR and the interrupt first; a byte,
      // if there is one, then sets DONE and clears ERR. At the end of the
      // tape ERR stays set.
      if (ptr_busy && (now_q >= ptr_due || ptr_acked)) begin
        ptr_busy <= 1'b0;
        ptr_err <= 1'b1;
        if (ptr_ie && !ptr_acked) ptr_req <= 1'b1;
        if (ptr_attached_i && ptr_valid_i) begin
          ptr_done <= 1'b1;
          ptr_err <= 1'b0;
          ptr_buf <= ptr_data_i;
          ptr_pop_o <= 1'b1;
        end
      end

      // Punch service (SIMH ptp_svc): DONE, ERR and the interrupt; the byte
      // goes out and ERR clears when tape is fitted.
      if (ptp_busy && (now_q >= ptp_due || ptp_acked)) begin
        ptp_busy <= 1'b0;
        ptp_done <= 1'b1;
        ptp_err <= !ptp_attached_i;
        if (ptp_ie && !ptp_acked) ptp_req <= 1'b1;
        if (ptp_attached_i) begin
          ptp_data_o <= ptp_buf;
          ptp_stb_o <= 1'b1;
        end
      end

      // Teleprinter completion.
      if (tto_busy && (now_q >= tto_due || tto_acked)) begin
        tto_busy <= 1'b0;
        tto_done <= 1'b1;
        if (tto_ie && !tto_acked) tto_req <= 1'b1;
        tty_data_o <= tto_buf;
        tty_stb_o <= 1'b1;
      end

      // Keyboard: take a character when the receiver is not done.
      if (kbd_valid_i && !tti_done && !kbd_pop_o) begin
        tti_buf <= kbd_data_i;
        tti_done <= 1'b1;
        if (tti_ie) tti_req <= 1'b1;
        kbd_pop_o <= 1'b1;
      end

      // Line clock tick.
      if (tick_i) begin
        clk_done <= 1'b1;
        if (clk_ie) clk_req <= 1'b1;
      end

      if (rd_i && sel_tkb) begin
        tti_done <= 1'b0;
        tti_req <= 1'b0;
      end
      if (rd_i && sel_prb) begin
        ptr_done <= 1'b0;
        ptr_req <= 1'b0;
      end

      if (we_i && even) begin
        if (sel_tks) begin
          if (!wdata_i[6]) tti_req <= 1'b0;
          else if (tti_done && !tti_ie) tti_req <= 1'b1;
          tti_ie <= wdata_i[6];
        end
        if (sel_tps) begin
          if (!wdata_i[6]) tto_req <= 1'b0;
          else if (tto_done && !tto_ie) tto_req <= 1'b1;
          tto_ie <= wdata_i[6];
        end
        if (sel_lks) begin
          clk_ie <= wdata_i[6];
          if (!wdata_i[7]) clk_done <= 1'b0;
          if (!wdata_i[6] || !(clk_done && wdata_i[7])) clk_req <= 1'b0;
        end
        if (sel_prs) begin
          if (!wdata_i[6]) ptr_req <= 1'b0;
          else if (!ptr_ie && (ptr_err || ptr_done)) ptr_req <= 1'b1;
          ptr_ie <= wdata_i[6];
          if (wdata_i[0]) begin           // GO: read the next frame
            ptr_done <= 1'b0;
            ptr_busy <= 1'b1;
            ptr_req <= 1'b0;
            ptr_due <= now_q + (ptr_attached_i ? 32'd101 : 32'd0);
          end
        end
        if (sel_pps) begin
          if (!wdata_i[6]) ptp_req <= 1'b0;
          else if (!ptp_ie && (ptp_err || ptp_done)) ptp_req <= 1'b1;
          ptp_ie <= wdata_i[6];
        end
      end
      // Printer service (SIMH lpt_svc): DONE, ERR and the interrupt; with
      // paper the character goes out and ERR clears.
      if (lpt_busy && (now_q >= lpt_due || lpt_acked)) begin
        lpt_busy <= 1'b0;
        lpt_done <= 1'b1;
        lpt_err <= !lpt_attached_i;
        if (lpt_ie && !lpt_acked) lpt_req <= 1'b1;
        if (lpt_attached_i) begin
          lpt_data_o <= lpt_buf;
          lpt_stb_o <= 1'b1;
        end
      end
      // Printer CSR: the even byte only; IE set with DONE requests.
      if (we_i && sel_lps && even) begin
        if (!wdata_i[6]) lpt_req <= 1'b0;
        else if (lpt_done && !lpt_ie) lpt_req <= 1'b1;
        lpt_ie <= wdata_i[6];
      end
      // Printer buffer: either byte starts printing, an even write loads the
      // character (7 bits). CR, LF, FF take 100 counts, others none.
      if (we_i && sel_lpb) begin
        logic [6:0] ch;
        ch = even ? wdata_i[6:0] : lpt_buf;
        lpt_buf <= ch;
        lpt_done <= 1'b0;
        lpt_req <= 1'b0;
        lpt_busy <= 1'b1;
        lpt_due <= now_q + ((ch == 7'o15 || ch == 7'o14 || ch == 7'o12) ? 32'd101 : 32'd0);
      end
      // Punch buffer: either byte starts a punch cycle, an even write loads
      // the byte (SIMH ptp_wr).
      if (we_i && sel_ppb) begin
        if (even) ptp_buf <= wdata_i[7:0];
        ptp_done <= 1'b0;
        ptp_req <= 1'b0;
        ptp_busy <= 1'b1;
        ptp_due <= now_q + (ptp_attached_i ? 32'd101 : 32'd0);
      end
      // A write to either byte of the printer buffer starts output; only an
      // even-byte or word write loads the character (SIMH tto_wr).
      if (we_i && sel_tpb) begin
        if (even) tto_buf <= wdata_i[7:0];
        tto_done <= 1'b0;
        tto_req <= 1'b0;
        tto_busy <= 1'b1;
        tto_due <= now_q + (tty_fast_i ? 32'd4 : 32'(TTO_WAIT + 1));
      end

      if (bus_reset_i) begin
        tti_done <= 1'b0; tti_ie <= 1'b0; tti_req <= 1'b0; tti_buf <= 8'd0;
        tto_done <= 1'b1; tto_ie <= 1'b0; tto_req <= 1'b0; tto_busy <= 1'b0; tto_buf <= 8'd0;
        clk_done <= 1'b1; clk_ie <= 1'b0; clk_req <= 1'b0;
        ptr_err <= !ptr_attached_i; ptr_busy <= 1'b0; ptr_done <= 1'b0; ptr_ie <= 1'b0;
        ptr_req <= 1'b0; ptr_buf <= 8'd0;
        ptp_err <= !ptp_attached_i; ptp_busy <= 1'b0; ptp_done <= 1'b1; ptp_ie <= 1'b0;
        ptp_req <= 1'b0; ptp_buf <= 8'd0;
        lpt_err <= !lpt_attached_i; lpt_busy <= 1'b0; lpt_done <= 1'b1; lpt_ie <= 1'b0;
        lpt_req <= 1'b0; lpt_buf <= 7'd0;
      end
    end
  end

endmodule

`endif
