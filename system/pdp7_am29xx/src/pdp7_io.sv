`timescale 1ns/1ps
// PDP-7 standard I/O: real-time clock (device 00), paper-tape reader (01) and
// punch (02), console teleprinter keyboard (03) and printer (04), IORS,
// program interrupt control and the device status word.
//
// Semantics follow SIMH pdp18b_stddev.c / pdp18b_cpu.c (PDP-7 build): the
// IOT pulse bits 001/002/004 act independently and in that order, IR bit
// 010 has already cleared AC (the microcode does it), each device returns AC
// with its data ORed in, and a skip request is returned separately.
//
// Time base: one tick per instruction (SIMH sim_interval). A device started
// at instruction t completes at the boundary before instruction t + wait + 1;
// the microcode visits EV0 at every boundary where a completion is due, so
// the flag is up before the interrupt test and the next fetch, as in SIMH.
//
// The teleprinter takes 1000 instructions for the first character after
// power-up and 100 for each later one: SIMH's console output routine sets
// the unit's wait to SERIAL_OUT_WAIT once a character has gone out.
//
// The clock is a host tick input (SIMH runs it from the wall clock, so no
// instruction-exact comparison exists); while CLON is in effect each tick
// makes the microcode increment location 7 and the overflow sets the flag.
// The keyboard flag is raised by the host bridge, which has already applied
// the SIMH KSR conversion (upper case, mark parity).
`ifndef PDP7_IO_SV
`define PDP7_IO_SV

module pdp7_io #(
    parameter int PTR_WAIT = 100,
    parameter int PTP_WAIT = 100,
    parameter int TTO_WAIT = 1000,   // first character after power-up
    parameter int TTO_WAIT2 = 100    // after a character (SIMH sim_putchar_s)
) (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        inst_i,        // one pulse per instruction (xct pass)
    input  logic        strobe_i,      // IOT execute cycle
    input  logic [17:0] ir_i,
    input  logic [17:0] ac_i,          // AC after the optional clear
    input  logic        ion_i,
    input  logic        evt_ack_i,     // boundary event cycle
    input  logic        y_zero_i,      // clock increment result was zero
    input  logic        drm_done_i,    // Type 24 drum done (pdp7_drm.sv)
    input  logic        lpt_done_i,    // Type 647 printer done (pdp7_lpt.sv)
    input  logic        lpt_err_i,     // Type 647 printer error status
    input  logic        dt_int_i,      // Type 550 DECtape interrupt request (pdp7_dt.sv)
    input  logic        dt_iors_i,     // Type 550 DECtape IORS bit (data flag or error)
    input  logic [11:0] dpy_dac_i,     // Type 340 display address (pdp7_dpy.sv)
    input  logic        dpy_vedge_i,   // Type 340 status: vertical edge, light-pen hit,
    input  logic        dpy_lphit_i,   //   horizontal edge, stopped
    input  logic        dpy_hedge_i,
    input  logic        dpy_stop_i,
    output logic        evt_o,         // an event is due at this boundary
    output logic        clk_inc_o,     // the due event includes a clock increment
    output logic [17:0] data_o,        // AC | device data, valid after strobe
    output logic        skip_o,
    output logic        int_o,         // any interrupt request (SIMH int_pend)
    // host side
    input  logic        tick_i,
    input  logic        kbd_valid_i,
    input  logic [7:0]  kbd_data_i,
    output logic        kbd_pop_o,
    input  logic        tape_valid_i,
    input  logic [7:0]  tape_data_i,
    output logic        tape_pop_o,
    output logic [7:0]  tty_data_o,
    output logic        tty_stb_o,
    output logic [7:0]  punch_data_o,
    output logic        punch_stb_o
);

  logic [31:0] now_q;
  logic        clk_flag_q, clk_on_q, tick_q;
  logic        ptr_flag_q, ptr_act_q;
  logic [31:0] ptr_evt_q;
  logic [4:0]  ptr_state_q;
  logic [17:0] ptr_buf_q;
  logic        ptp_flag_q, ptp_act_q;
  logic [31:0] ptp_evt_q;
  logic [7:0]  ptp_buf_q;
  logic        tti_flag_q;
  logic [7:0]  tti_buf_q;
  logic        tto_flag_q, tto_act_q, tto_sent_q;
  logic [31:0] tto_evt_q;
  logic [7:0]  tto_buf_q;

  wire [5:0] dev = ir_i[11:6];
  wire [5:0] pulse = {ir_i[5:4], 1'b0, ir_i[2:0]};   // IR & 067
  wire ptr_due = ptr_act_q && (now_q >= ptr_evt_q);
  wire ptp_due = ptp_act_q && (now_q >= ptp_evt_q);
  wire tto_due = tto_act_q && (now_q >= tto_evt_q);

  assign evt_o = ptr_due || ptp_due || tto_due || tick_q;
  assign clk_inc_o = tick_q && clk_on_q;
  assign int_o = clk_flag_q || ptr_flag_q || ptp_flag_q || tti_flag_q || tto_flag_q || drm_done_i ||
                 lpt_done_i || dt_int_i;

  logic [17:0] iors;
  // Bit 000001 is the drum's done flag (SIMH IOS_DRM), bit 000200 the
  // DECtape's data flag or error (SIMH IOS_DTA).
  // Bits 000004 and 000002 are the Type 647 line printer's done flag and
  // error status (SIMH IOS_LPT, IOS_LPT1); with no printer fitted the error
  // reads 1, as SIMH's unattached printer (lp647_err).
  // ASSUMPTION A7: bit 7 (002000) is clock enable, as in the PDP-7 Users
  // Handbook (F-75, Figure 16) and as DEC's CONTEST II checks after CLON.
  // SIMH defines IOS_CLKON but never reports it.
  assign iors = {ion_i, ptr_flag_q, ptp_flag_q, tti_flag_q, tto_flag_q, 1'b0,
                 clk_flag_q, clk_on_q, 8'd0, 2'b00} |
                {10'd0, dt_iors_i, 4'd0, lpt_done_i, lpt_err_i, drm_done_i};

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      now_q <= '0;
      clk_flag_q <= 1'b0; clk_on_q <= 1'b0; tick_q <= 1'b0;
      ptr_flag_q <= 1'b0; ptr_act_q <= 1'b0; ptr_evt_q <= '0; ptr_state_q <= '0; ptr_buf_q <= '0;
      ptp_flag_q <= 1'b0; ptp_act_q <= 1'b0; ptp_evt_q <= '0; ptp_buf_q <= '0;
      tti_flag_q <= 1'b0; tti_buf_q <= '0;
      tto_flag_q <= 1'b0; tto_act_q <= 1'b0; tto_evt_q <= '0; tto_buf_q <= '0;
      tto_sent_q <= 1'b0;
      data_o <= '0; skip_o <= 1'b0;
      kbd_pop_o <= 1'b0; tape_pop_o <= 1'b0; tty_stb_o <= 1'b0; punch_stb_o <= 1'b0;
      tty_data_o <= '0; punch_data_o <= '0;
    end else begin
      kbd_pop_o <= 1'b0; tape_pop_o <= 1'b0; tty_stb_o <= 1'b0; punch_stb_o <= 1'b0;
      if (inst_i) now_q <= now_q + 32'd1;
      if (tick_i) tick_q <= 1'b1;

      // Keyboard: the host bridge paces characters; a waiting character is
      // taken into the buffer whenever the flag is down.
      if (kbd_valid_i && !tti_flag_q && !kbd_pop_o) begin
        tti_buf_q <= kbd_data_i;
        tti_flag_q <= 1'b1;
        kbd_pop_o <= 1'b1;
      end

      // ------------------------------------------------ boundary events
      if (evt_ack_i) begin
        if (tick_q) begin
          tick_q <= tick_i;
          if (clk_on_q && y_zero_i) clk_flag_q <= 1'b1;
        end
        if (ptr_due) begin
          // SIMH ptr_svc: with no tape the reader stalls (no flag).
          if (tape_valid_i) begin
            tape_pop_o <= 1'b1;
            if (ptr_state_q == 5'd0) begin
              ptr_buf_q <= {10'd0, tape_data_i};
              ptr_flag_q <= 1'b1;
              ptr_act_q <= 1'b0;
            end else if (tape_data_i[7]) begin
              ptr_buf_q <= ptr_buf_q | ({12'd0, tape_data_i[5:0]} << (ptr_state_q - 5'd6));
              ptr_state_q <= ptr_state_q - 5'd6;
              if (ptr_state_q == 5'd6) begin
                ptr_flag_q <= 1'b1;
                ptr_act_q <= 1'b0;
              end else ptr_evt_q <= now_q + 32'(PTR_WAIT);
            end else begin
              ptr_evt_q <= now_q + 32'(PTR_WAIT);
            end
          end else ptr_act_q <= 1'b0;
        end
        if (ptp_due) begin
          ptp_flag_q <= 1'b1;
          ptp_act_q <= 1'b0;
          punch_data_o <= ptp_buf_q;
          punch_stb_o <= 1'b1;
        end
        if (tto_due) begin
          tto_flag_q <= 1'b1;
          tto_act_q <= 1'b0;
          tto_sent_q <= 1'b1;
          tty_data_o <= tto_buf_q;
          tty_stb_o <= 1'b1;
        end
      end

      // ------------------------------------------------------- IOTs
      if (strobe_i) begin
        logic [17:0] d;
        logic        s;
        d = ac_i;
        s = 1'b0;
        unique case (dev)
          6'o00: begin   // clock (ION/IOF are decoded by the processor)
            if (pulse != 6'o02 && pulse != 6'o42) begin
              if (pulse[0] && clk_flag_q) s = 1'b1;
              if (pulse[2]) begin
                clk_flag_q <= 1'b0;
                clk_on_q <= pulse[5];
              end
            end
          end
          6'o01: begin   // paper-tape reader
            if (pulse[0] && ptr_flag_q) s = 1'b1;
            if (pulse[1]) begin
              d = d | ptr_buf_q;
              ptr_flag_q <= 1'b0;
            end
            if (pulse[2]) begin
              ptr_state_q <= pulse[5] ? 5'd18 : 5'd0;
              ptr_flag_q <= 1'b0;
              ptr_buf_q <= '0;
              if (!ptr_act_q) begin
                ptr_act_q <= 1'b1;
                ptr_evt_q <= now_q + 32'(PTR_WAIT);
              end
            end
          end
          6'o02: begin   // paper-tape punch
            if (pulse[0] && ptp_flag_q) s = 1'b1;
            if (pulse[1]) ptp_flag_q <= 1'b0;
            if (pulse[2]) begin
              ptp_flag_q <= 1'b0;
              ptp_buf_q <= pulse[5] ? {2'b10, d[5:0]} : d[7:0];
              if (!ptp_act_q) begin
                ptp_act_q <= 1'b1;
                ptp_evt_q <= now_q + 32'(PTP_WAIT);
              end
            end
          end
          6'o03: begin   // keyboard, IORS
            if (pulse[0] && tti_flag_q) s = 1'b1;
            if (pulse[1]) begin
              d = d | {10'd0, tti_buf_q};
              tti_flag_q <= 1'b0;
            end
            if (pulse[2]) d = d | iors;
          end
          6'o04: begin   // teleprinter
            if (pulse[0] && tto_flag_q) s = 1'b1;
            if (pulse[1]) tto_flag_q <= 1'b0;
            if (pulse[2]) begin
              tto_buf_q <= d[7:0];
              if (!tto_act_q) begin
                tto_act_q <= 1'b1;
                tto_evt_q <= now_q + (tto_sent_q ? 32'(TTO_WAIT2) : 32'(TTO_WAIT));
              end
            end
          end
          // Type 340 display: skips and the address read; the display's
          // own state changes are in pdp7_dpy.sv.
          6'o05: begin
            if (pulse[0] && dpy_vedge_i) s = 1'b1;
            if (pulse[1]) d = d | {6'd0, dpy_dac_i};
          end
          6'o06: if (pulse[0] && dpy_stop_i) s = 1'b1;
          6'o07: if (pulse[0] && dpy_lphit_i) s = 1'b1;
          6'o10: if (pulse[0] && dpy_hedge_i) s = 1'b1;   // pulse 02: no Type 347 save register
          6'o61: if (pulse[0] && drm_done_i) s = 1'b1;   // DRSF
          6'o62: if (pulse[0]) s = 1'b1;                 // DRSN: the drum has no errors (A8)
          6'o65: if (pulse[0] && lpt_done_i) s = 1'b1;   // LPSF
          6'o66: if (pulse[0] && lpt_err_i) s = 1'b1;    // LPSE
          6'o33: begin   // skip / CAF
            if (pulse == 6'o01 || pulse == 6'o41) s = 1'b1;
            else if (pulse == 6'o02) begin   // CAF: reset_all(1)
              clk_flag_q <= 1'b0;
              ptr_state_q <= '0; ptr_buf_q <= '0; ptr_flag_q <= 1'b0; ptr_act_q <= 1'b0;
              ptp_buf_q <= '0; ptp_flag_q <= 1'b0; ptp_act_q <= 1'b0;
              tti_flag_q <= 1'b0;
              tto_buf_q <= '0; tto_flag_q <= 1'b0; tto_act_q <= 1'b0;
            end
          end
          default: ;
        endcase
        data_o <= d;
        skip_o <= s;
      end
    end
  end

endmodule

`endif
