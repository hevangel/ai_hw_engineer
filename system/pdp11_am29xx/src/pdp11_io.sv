`timescale 1ns/1ps
// Unibus devices of the baseline 11/20: the KL11 console teletype
// (DL11-compatible registers at 177560-177566, vectors 060/064, BR4) and the
// KW11-L line clock (177546, vector 100, BR6). Register behaviour follows
// SIMH pdp11_stddev.c, the independent reference model.
//
// Timing reference: the microcode raises count_i where SIMH decrements its
// instruction counter (each instruction fetch and each WAIT idle pass), so
// "the output completes 100 counts after the buffer write" (SIMH
// SERIAL_OUT_WAIT) is reproduced exactly. tty_fast_i shortens that for the
// panel. The keyboard is a host FIFO taken when the receiver is not done.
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
    output logic        tty_stb_o
);

  logic       tti_done, tti_ie, tti_req;
  logic [7:0] tti_buf;
  logic       tto_done, tto_ie, tto_req, tto_busy;
  logic [7:0] tto_buf;
  logic       clk_done, clk_ie, clk_req;
  logic [31:0] now_q, tto_due;

  wire sel_tks = addr_i[15:1] == 15'(16'o177560 >> 1);
  wire sel_tkb = addr_i[15:1] == 15'(16'o177562 >> 1);
  wire sel_tps = addr_i[15:1] == 15'(16'o177564 >> 1);
  wire sel_tpb = addr_i[15:1] == 15'(16'o177566 >> 1);
  wire sel_lks = addr_i[15:1] == 15'(16'o177546 >> 1);
  // Byte writes to the odd (high) byte of a CSR change nothing (SIMH).
  wire even = !byte_i || !addr_i[0];

  assign hit_o = sel_tks | sel_tkb | sel_tps | sel_tpb | sel_lks;

  always_comb begin
    rdata_o = 16'd0;
    if (sel_tks) rdata_o = {8'd0, tti_done, tti_ie, 6'd0};
    if (sel_tkb) rdata_o = {8'd0, tti_buf};
    if (sel_tps) rdata_o = {8'd0, tto_done, tto_ie, 6'd0};
    if (sel_tpb) rdata_o = {8'd0, tto_buf};
    if (sel_lks) rdata_o = {8'd0, clk_done, clk_ie, 6'd0};
  end

  // Bus request priority: BR6 (clock) above BR4; within BR4 the SIMH
  // interrupt-bit order TTI, TTO.
  always_comb begin
    irq_level_o = 3'd0;
    irq_vec_o = 8'd0;
    if (clk_req) begin irq_level_o = 3'd6; irq_vec_o = 8'o100; end
    else if (tti_req) begin irq_level_o = 3'd4; irq_vec_o = 8'o060; end
    else if (tto_req) begin irq_level_o = 3'd4; irq_vec_o = 8'o064; end
  end

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      tti_done <= 1'b0; tti_ie <= 1'b0; tti_req <= 1'b0; tti_buf <= 8'd0;
      tto_done <= 1'b1; tto_ie <= 1'b0; tto_req <= 1'b0; tto_busy <= 1'b0; tto_buf <= 8'd0;
      clk_done <= 1'b1; clk_ie <= 1'b0; clk_req <= 1'b0;
      now_q <= 32'd0; tto_due <= 32'd0;
      kbd_pop_o <= 1'b0; tty_stb_o <= 1'b0; tty_data_o <= 8'd0;
    end else begin
      kbd_pop_o <= 1'b0;
      tty_stb_o <= 1'b0;
      now_q <= now_q + {31'd0, count_i};

      // Interrupt acknowledge clears the request flip-flop (SIMH get_vector).
      if (int_ack_i) begin
        if (irq_vec_o == 8'o100) clk_req <= 1'b0;
        if (irq_vec_o == 8'o060) tti_req <= 1'b0;
        if (irq_vec_o == 8'o064) tto_req <= 1'b0;
      end

      // Teleprinter completion.
      if (tto_busy && now_q >= tto_due) begin
        tto_busy <= 1'b0;
        tto_done <= 1'b1;
        if (tto_ie) tto_req <= 1'b1;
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
      end
      // A write to either byte of the printer buffer starts output; only an
      // even-byte or word write loads the character (SIMH tto_wr).
      if (we_i && sel_tpb) begin
        if (even) tto_buf <= wdata_i[7:0];
        tto_done <= 1'b0;
        tto_req <= 1'b0;
        tto_busy <= 1'b1;
        tto_due <= now_q + (tty_fast_i ? 32'd4 : 32'(TTO_WAIT));
      end

      if (bus_reset_i) begin
        tti_done <= 1'b0; tti_ie <= 1'b0; tti_req <= 1'b0; tti_buf <= 8'd0;
        tto_done <= 1'b1; tto_ie <= 1'b0; tto_req <= 1'b0; tto_busy <= 1'b0; tto_buf <= 8'd0;
        clk_done <= 1'b1; clk_ie <= 1'b0; clk_req <= 1'b0;
      end
    end
  end

endmodule

`endif
