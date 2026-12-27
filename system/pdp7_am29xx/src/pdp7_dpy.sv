`timescale 1ns/1ps
// Type 340 precision incremental display with the Type 341 interface and
// the Type 342 symbol generator (devices 05, 06, 07, 10). The oracle is
// SIMH's pdp18b_dpy.c, which uses display/type340.c (PDP-7 build: Type 342
// on, Type 343 and Type 347 off).
//
//   05 pulse 01 skip on vertical edge; 02 OR the display address (DAC) into
//      AC; 04 clear the light-pen hit and resume.
//   06 pulse 01 skip on stopped; 02 DAC <- 0; 04 DAC <- AC<6:17> and resume
//      (both 02 and 04 also clear the status and return to parameter mode).
//   07 pulse 01 skip on light-pen hit; 04 clear all status.
//   10 pulse 01 skip on horizontal edge; 02 OR the address save register
//      into AC (0: no Type 347).
//
// The display fetches its own words from core (field 0, 12-bit DAC) through
// a separate read port (the PDP-7's data channel). It executes one word per
// service time; SIMH services the display every 100 us. ASSUMPTION (A11):
// the service time is WAIT instructions (57: 100 us at the PDP-7's 1.75 us
// cycle). SIMH converts the 100 us with its calibrated host rate, so the
// interleaving of display words with processor instructions is not
// reproducible there. The comparison is therefore of the plotted points and
// the final state, not of timing. As in SIMH, a word is fetched only while
// no status bit is set: a stop, an edge violation or a light-pen hit holds
// the display until the processor clears it (06 pulse 04 or 07 pulse 04).
//
// Modes (inst<2:4>): parameter, point, slave, character, vector, vector
// continue, increment, subroutine. Vectors are drawn as SIMH's lineTwoStep
// draws them: the two end points, then four points per step, two from each
// end inwards. ASSUMPTION (A12): the 340's analogue vector generator is not
// documented closely enough to model, and the comparison needs SIMH's dot
// order. The step tables below were checked against lineTwoStep on 2.36
// million vectors (every vector of up to 300 raster units in x and y, plus
// 2 million random ones) and match it dot for dot, in order. Edge flags
// raised during a word become visible to the processor when the word ends
// (SIMH executes a word at once). ASSUMPTION (A13): no light pen (Type 370)
// is fitted, so the light-pen hit flag never sets.
`ifndef PDP7_DPY_SV
`define PDP7_DPY_SV

module pdp7_dpy #(
    parameter int WAIT = 57
) (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        inst_i,        // one pulse per instruction
    input  logic        strobe_i,      // IOT execute cycle
    input  logic [5:0]  dev_i,
    input  logic [5:0]  pulse_i,       // IR & 067
    input  logic [17:0] ac_i,
    output logic [11:0] maddr_o,       // display word address (field 0)
    input  logic [17:0] mrdata_i,      // core word at maddr_o, same cycle
    output logic [11:0] dac_o,
    output logic        vedge_o,
    output logic        hedge_o,
    output logic        lphit_o,
    output logic        stopped_o,
    output logic        pt_stb_o,      // one plotted point
    output logic [9:0]  pt_x_o,
    output logic [9:0]  pt_y_o,
    output logic [2:0]  pt_int_o
);
  `include "pdp7_dpy_font.svh"

  localparam logic [2:0] M_PARAM = 3'd0, M_POINT = 3'd1, M_SLAVE = 3'd2, M_CHAR = 3'd3,
                         M_VECTOR = 3'd4, M_VCONT = 3'd5, M_INCR = 3'd6, M_SUBR = 3'd7;
  localparam logic [3:0] C_LF = 4'o01, C_CR = 4'o02, C_UC = 4'o03, C_LC = 4'o04, C_ESC = 4'o05,
                         C_NSPC = 4'o06, C_D = 4'o07, C_BS = 4'o10, C_SUB = 4'o11, C_SUP = 4'o12;
  typedef enum logic [3:0] {S_IDLE, S_EXEC, S_VSETUP, S_LINE, S_INCR, S_CSETUP, S_CDOTS, S_CPOST}
      state_t;
  // Line phases.
  localparam logic [1:0] L_P0 = 2'd0, L_P1 = 2'd1, L_ITER = 2'd2, L_EXT = 2'd3;

  state_t      state_q;
  logic [11:0] dac_q;
  logic [2:0]  mode_q, int_q;
  logic [1:0]  scale_q;            // scale = 1 << scale_q
  logic        lp_ena_q, shift_q;
  logic signed [15:0] xpos_q, ypos_q;
  logic        st_stop_q, st_stopint_q, st_vedge_q, st_hedge_q, st_lphit_q;
  logic        pend_v_q, pend_h_q;  // edge flags raised by the current word
  logic        act_q;
  logic [31:0] now_q, due_q;
  logic [17:0] inst_q;
  // vector / line
  logic signed [15:0] a0_q, b0_q, a1_q, b1_q;
  logic signed [17:0] d_q, c_q, incr1_q, incr2_q;
  logic        sw_q, sneg_q, tneg_q, bra_q, zero_q;
  logic [9:0]  len_q;
  logic [1:0]  ext_q, k_q, lp_q;
  logic        vflag_q;             // the vector met an edge
  // increment / character
  logic [1:0]  ni_q;
  logic [6:0]  ch_q;
  logic [3:0]  cf_q;
  logic [2:0]  col_q, row_q;

  wire status_zero = !(st_stop_q || st_stopint_q || st_vedge_q || st_hedge_q || st_lphit_q);
  wire due = act_q && now_q >= due_q;
  assign maddr_o = dac_q;
  assign dac_o = dac_q;
  assign vedge_o = st_vedge_q;
  assign hedge_o = st_hedge_q;
  assign lphit_o = st_lphit_q;
  assign stopped_o = st_stop_q;

  wire signed [15:0] sc = 16'sd1 <<< scale_q;
  wire signed [15:0] sc_w = 16'sd6 <<< scale_q;     // character width x scale
  wire signed [15:0] sc_h = 16'sd11 <<< scale_q;    // character height x scale

  // Line pattern for the current step (lineTwoStep's four cases).
  localparam logic [1:0] P_FLAT = 2'd0, P_DIAG = 2'd1, P_KNEE = 2'd2, P_STEEP = 2'd3;
  logic [1:0] pat;
  always_comb begin
    if (bra_q) pat = d_q < 0 ? P_FLAT : (d_q < c_q ? P_DIAG : P_KNEE);
    else       pat = d_q > 0 ? P_STEEP : (d_q < c_q ? P_DIAG : P_KNEE);
  end
  wire fb0 = pat == P_KNEE || pat == P_STEEP;   // minor step on the first dot
  wire fb1 = pat == P_DIAG || pat == P_STEEP;   // minor step on the second dot
  // Minor steps of the up to three extra dots at the end.
  logic eb0, eb1, eb2;
  always_comb begin
    if (bra_q) begin
      if (d_q < 0) {eb0, eb1, eb2} = 3'b000;
      else if (d_q < c_q) {eb0, eb1, eb2} = 3'b010;
      else {eb0, eb1, eb2} = 3'b101;
    end else begin
      if (d_q > 0) {eb0, eb1, eb2} = 3'b111;
      else if (d_q < c_q) {eb0, eb1, eb2} = 3'b010;
      else {eb0, eb1, eb2} = {2'b10, d_q > c_q};
    end
  end
  wire signed [15:0] s_step = sneg_q ? -16'sd1 : 16'sd1;
  wire signed [15:0] t_step = tneg_q ? -16'sd1 : 16'sd1;

  wire [47:0] font = dpy_font(ch_q);

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      state_q <= S_IDLE;
      dac_q <= '0; mode_q <= M_PARAM; int_q <= '0; scale_q <= '0; lp_ena_q <= 1'b0; shift_q <= 1'b0;
      xpos_q <= '0; ypos_q <= '0;
      st_stop_q <= 1'b0; st_stopint_q <= 1'b0; st_vedge_q <= 1'b0; st_hedge_q <= 1'b0;
      st_lphit_q <= 1'b0; pend_v_q <= 1'b0; pend_h_q <= 1'b0;
      act_q <= 1'b0; now_q <= '0; due_q <= '0; inst_q <= '0;
      a0_q <= '0; b0_q <= '0; a1_q <= '0; b1_q <= '0;
      d_q <= '0; c_q <= '0; incr1_q <= '0; incr2_q <= '0;
      sw_q <= 1'b0; sneg_q <= 1'b0; tneg_q <= 1'b0; bra_q <= 1'b0; zero_q <= 1'b0;
      len_q <= '0; ext_q <= '0; k_q <= '0; lp_q <= '0; vflag_q <= 1'b0;
      ni_q <= '0; ch_q <= '0; cf_q <= '0; col_q <= '0; row_q <= '0;
      pt_stb_o <= 1'b0; pt_x_o <= '0; pt_y_o <= '0; pt_int_o <= '0;
    end else begin
      // Blocking temporaries: one dot request and the end of a word.
      logic              pv, fin, esc;
      logic signed [15:0] px, py;
      logic signed [15:0] nx, ny, na, nb;
      logic              fv, fh;
      pv = 1'b0; px = '0; py = '0; fin = 1'b0; esc = 1'b0; fv = 1'b0; fh = 1'b0;
      pt_stb_o <= 1'b0;
      if (inst_i) now_q <= now_q + 32'd1;

      unique case (state_q)
        S_IDLE: if (due) begin
          due_q <= now_q + 32'(WAIT);
          if (status_zero) begin
            inst_q <= mrdata_i;
            pend_v_q <= 1'b0; pend_h_q <= 1'b0;
            state_q <= S_EXEC;
          end
        end

        S_EXEC: begin
          unique case (mode_q)
            M_PARAM: begin
              mode_q <= inst_q[15:13];
              if (inst_q[12]) lp_ena_q <= inst_q[11];
              if (inst_q[3]) int_q <= inst_q[2:0];
              if (inst_q[6]) scale_q <= inst_q[5:4];
              if (inst_q[10]) begin
                st_stop_q <= 1'b1;
                if (inst_q[9]) st_stopint_q <= 1'b1;
              end
              fin = 1'b1;
            end
            M_POINT: begin
              mode_q <= inst_q[15:13];
              if (inst_q[12]) lp_ena_q <= inst_q[11];
              nx = xpos_q; ny = ypos_q;
              if (inst_q[16]) ny = {6'd0, inst_q[9:0]};
              else nx = {6'd0, inst_q[9:0]};
              xpos_q <= nx; ypos_q <= ny;
              if (inst_q[10]) begin pv = 1'b1; px = nx; py = ny; end
              fin = 1'b1;
            end
            M_SLAVE: begin
              mode_q <= inst_q[15:13];
              st_stop_q <= 1'b1;
              fin = 1'b1;
            end
            M_SUBR: begin     // no Type 347: stop without a data request
              st_stop_q <= 1'b1;
              fin = 1'b1;
            end
            M_CHAR: begin ni_q <= 2'd0; state_q <= S_CSETUP; end
            M_INCR: begin ni_q <= 2'd0; state_q <= S_INCR; end
            default: state_q <= S_VSETUP;   // vector, vector continue
          endcase
        end

        S_VSETUP: begin
          logic signed [16:0] ddx, ddy;
          logic signed [17:0] adx, ady;
          logic signed [15:0] mx, my, x1, y1;
          logic               f_h, f_v, swp;
          mx = {9'd0, inst_q[6:0]} <<< scale_q;
          my = {9'd0, inst_q[14:8]} <<< scale_q;
          f_h = 1'b0; f_v = 1'b0;
          if (inst_q[7]) begin
            x1 = xpos_q - mx;
            if (x1 < 0) begin x1 = 0; f_h = 1'b1; end
          end else begin
            x1 = xpos_q + mx;
            if (x1 > 1023) begin x1 = 1023; f_h = 1'b1; end
          end
          if (inst_q[15]) begin
            y1 = ypos_q - my;
            if (y1 < 0) begin y1 = 0; f_v = 1'b1; end
          end else begin
            y1 = ypos_q + my;
            if (y1 > 1023) begin y1 = 1023; f_v = 1'b1; end
          end
          // vector(): the clamp on x reports HEDGE, on y VEDGE. Through
          // fh/fv so that a word ending here commits them.
          if (f_h) fh = 1'b1;
          if (f_v) fv = 1'b1;
          vflag_q <= f_h || f_v;
          xpos_q <= x1; ypos_q <= y1;
          // lineTwoStep set-up in major (a) / minor (b) terms.
          ddx = 17'(x1) - 17'(xpos_q);
          ddy = 17'(y1) - 17'(ypos_q);
          adx = ddx < 0 ? 18'(-ddx) : 18'(ddx);
          ady = ddy < 0 ? 18'(-ddy) : 18'(ddy);
          swp = !(adx > ady);
          sw_q <= swp;
          a0_q <= swp ? ypos_q : xpos_q;  b0_q <= swp ? xpos_q : ypos_q;
          a1_q <= swp ? y1 : x1;          b1_q <= swp ? x1 : y1;
          sneg_q <= swp ? ddy < 0 : ddx < 0;
          tneg_q <= swp ? ddx < 0 : ddy < 0;
          begin
            logic signed [17:0] da, db, i2, cc, i1;
            da = swp ? ady : adx;
            db = swp ? adx : ady;
            zero_q <= da == 0 && db == 0;
            len_q <= 10'((da - 18'sd1) >>> 2);
            ext_q <= 2'(da - 18'sd1);
            i2 = (db <<< 2) - (da <<< 1);
            cc = i2 < 0 ? db <<< 1 : (db - da) <<< 1;
            i1 = cc <<< 1;
            bra_q <= i2 < 0;
            c_q <= cc; incr1_q <= i1; incr2_q <= i2;
            d_q <= i2 < 0 ? i1 - da : i1 + da;
          end
          if (inst_q[16]) begin
            lp_q <= L_P0;
            state_q <= S_LINE;
          end else if (mode_q == M_VCONT) begin
            if (f_h || f_v) begin esc = 1'b1; fin = 1'b1; end
          end else begin
            esc = inst_q[17] || f_h || f_v;
            fin = 1'b1;
          end
        end

        S_LINE: begin
          logic ldone;
          ldone = 1'b0;
          unique case (lp_q)
            L_P0: begin
              pv = 1'b1; na = a0_q; nb = b0_q;
              if (zero_q) ldone = 1'b1;
              else lp_q <= L_P1;
            end
            L_P1: begin
              pv = 1'b1; na = a1_q; nb = b1_q;
              k_q <= 2'd0;
              if (len_q != 0) lp_q <= L_ITER;
              else if (ext_q != 0) lp_q <= L_EXT;
              else ldone = 1'b1;
            end
            L_ITER: begin
              pv = 1'b1;
              unique case (k_q)
                2'd0: begin na = a0_q + s_step; nb = fb0 ? b0_q + t_step : b0_q; a0_q <= na; b0_q <= nb; end
                2'd1: begin na = a0_q + s_step; nb = fb1 ? b0_q + t_step : b0_q; a0_q <= na; b0_q <= nb; end
                2'd2: begin na = a1_q - s_step; nb = fb0 ? b1_q - t_step : b1_q; a1_q <= na; b1_q <= nb; end
                default: begin
                  na = a1_q - s_step; nb = fb1 ? b1_q - t_step : b1_q; a1_q <= na; b1_q <= nb;
                  d_q <= d_q + ((bra_q ? pat == P_FLAT : pat == P_STEEP) ? incr1_q : incr2_q);
                  len_q <= len_q - 10'd1;
                  if (len_q == 10'd1) begin
                    if (ext_q != 0) lp_q <= L_EXT;
                    else ldone = 1'b1;
                  end
                end
              endcase
              k_q <= k_q + 2'd1;
            end
            default: begin   // extra dots
              pv = 1'b1;
              unique case (k_q)
                2'd0: begin na = a0_q + s_step; nb = eb0 ? b0_q + t_step : b0_q; a0_q <= na; b0_q <= nb;
                            if (ext_q == 2'd1) ldone = 1'b1; end
                2'd1: begin na = a0_q + s_step; nb = eb1 ? b0_q + t_step : b0_q; a0_q <= na; b0_q <= nb;
                            if (ext_q == 2'd2) ldone = 1'b1; end
                default: begin na = a1_q - s_step; nb = eb2 ? b1_q - t_step : b1_q; a1_q <= na; b1_q <= nb;
                            ldone = 1'b1; end
              endcase
              k_q <= k_q + 2'd1;
            end
          endcase
          px = sw_q ? nb : na;
          py = sw_q ? na : nb;
          if (ldone) begin
            if (mode_q == M_VCONT) begin
              if (vflag_q) begin esc = 1'b1; fin = 1'b1; end
              else state_q <= S_VSETUP;
            end else begin
              esc = inst_q[17] || vflag_q;
              fin = 1'b1;
            end
          end
        end

        S_INCR: begin
          logic [3:0] nib;
          logic       e;
          nib = inst_q[15 - 4 * ni_q -: 4];
          nx = xpos_q; ny = ypos_q; e = 1'b0;
          if (nib[3]) begin
            if (nib[2]) begin
              nx = xpos_q - sc;
              if (nx < 0) begin nx = 0; fv = 1'b1; e = 1'b1; end
            end else begin
              nx = xpos_q + sc;
              if (nx > 1023) begin nx = 1023; fv = 1'b1; e = 1'b1; end
            end
          end
          if (!e && nib[1]) begin
            if (nib[0]) begin
              ny = ypos_q - sc;
              if (ny < 0) begin ny = 0; fh = 1'b1; e = 1'b1; end
            end else begin
              ny = ypos_q + sc;
              if (ny > 1023) begin ny = 1023; fh = 1'b1; e = 1'b1; end
            end
          end
          xpos_q <= nx; ypos_q <= ny;
          if (!e && inst_q[16]) begin pv = 1'b1; px = nx; py = ny; end
          if (e || ni_q == 2'd3) begin esc = e || inst_q[17]; fin = 1'b1; end
          else ni_q <= ni_q + 2'd1;
        end

        S_CSETUP: begin
          logic [6:0]  c7;
          logic [47:0] fw;
          logic [3:0]  f;
          logic        nextc;
          c7 = {shift_q, inst_q[17 - 6 * ni_q -: 6]};
          fw = dpy_font(c7);
          f = fw[3:0];
          ch_q <= c7; cf_q <= f;
          nextc = 1'b1;
          unique case (f)
            C_LF: begin
              ny = ypos_q - sc_h;
              if (ny < 0) begin ny = 0; fh = 1'b1; end
              ypos_q <= ny;
            end
            C_CR: xpos_q <= '0;
            C_UC: shift_q <= 1'b0;
            C_LC: shift_q <= 1'b1;
            C_ESC: begin nextc = 1'b0; esc = 1'b1; fin = 1'b1; end
            C_SUB: ypos_q <= ypos_q - (16'sd3 <<< scale_q);
            C_SUP: ypos_q <= ypos_q + (16'sd3 <<< scale_q);
            default: begin
              if (f == C_NSPC && xpos_q >= sc_w) xpos_q <= xpos_q - sc_w;
              if (f == C_D) ypos_q <= ypos_q - (16'sd2 <<< scale_q);
              col_q <= '0; row_q <= '0;
              nextc = 1'b0;
              state_q <= S_CDOTS;
            end
          endcase
          if (nextc) begin
            if (ni_q == 2'd2) fin = 1'b1;
            else ni_q <= ni_q + 2'd1;
          end
        end

        S_CDOTS: begin
          logic [7:0] colbits;
          colbits = font[47 - 8 * col_q -: 8];
          if (colbits[row_q + 3'd1]) begin
            pv = 1'b1;
            px = xpos_q + ({13'd0, col_q} <<< scale_q);
            py = ypos_q + ({13'd0, row_q} <<< scale_q);
          end
          if (row_q == 3'd6) begin
            row_q <= '0;
            if (col_q == 3'd4) state_q <= S_CPOST;
            else col_q <= col_q + 3'd1;
          end else row_q <= row_q + 3'd1;
        end

        S_CPOST: begin
          nx = cf_q == C_BS ? xpos_q - sc_w : xpos_q + sc_w;
          if (cf_q == C_D) ypos_q <= ypos_q + (16'sd2 <<< scale_q);
          if (nx > 1023) begin nx = 1023; fv = 1'b1; end
          xpos_q <= nx;
          if (ni_q == 2'd2) fin = 1'b1;
          else begin ni_q <= ni_q + 2'd1; state_q <= S_CSETUP; end
        end

        default: state_q <= S_IDLE;
      endcase

      // point(): a dot off the raster is not shown and raises VEDGE (x) or
      // HEDGE (y).
      if (pv) begin
        if (px < 0 || px > 1023) fv = 1'b1;
        else if (py < 0 || py > 1023) fh = 1'b1;
        else begin
          pt_stb_o <= 1'b1;
          pt_x_o <= px[9:0];
          pt_y_o <= py[9:0];
          pt_int_o <= int_q;
        end
      end
      if (fv) pend_v_q <= 1'b1;
      if (fh) pend_h_q <= 1'b1;

      // End of a word: escape to parameter mode, flags to status, next word.
      if (fin) begin
        if (esc) mode_q <= M_PARAM;
        if (pend_v_q || fv) st_vedge_q <= 1'b1;
        if (pend_h_q || fh) st_hedge_q <= 1'b1;
        dac_q <= dac_q + 12'd1;
        state_q <= S_IDLE;
      end

      // ------------------------------------------------------------ IOTs
      if (strobe_i) begin
        unique case (dev_i)
          6'o05: if (pulse_i[2]) begin
            st_lphit_q <= 1'b0;
            act_q <= 1'b1; due_q <= now_q;
          end
          6'o06: begin
            if (pulse_i[1] || pulse_i[2]) begin   // ty340_set_dac
              dac_q <= pulse_i[2] ? ac_i[11:0] : 12'd0;
              mode_q <= M_PARAM;
              st_stop_q <= 1'b0; st_stopint_q <= 1'b0; st_vedge_q <= 1'b0;
              st_hedge_q <= 1'b0; st_lphit_q <= 1'b0;
            end
            if (pulse_i[2]) begin act_q <= 1'b1; due_q <= now_q; end
          end
          6'o07: if (pulse_i[2]) begin
            st_stop_q <= 1'b0; st_stopint_q <= 1'b0; st_vedge_q <= 1'b0;
            st_hedge_q <= 1'b0; st_lphit_q <= 1'b0;
          end
          6'o33: if (pulse_i == 6'o02) begin   // CAF: dpy_reset, ty340_reset
            state_q <= S_IDLE;
            act_q <= 1'b0;
            xpos_q <= '0; ypos_q <= '0; mode_q <= M_PARAM; scale_q <= '0; shift_q <= 1'b0;
            st_stop_q <= 1'b0; st_stopint_q <= 1'b0; st_vedge_q <= 1'b0;
            st_hedge_q <= 1'b0; st_lphit_q <= 1'b0;
          end
          default: ;
        endcase
      end
    end
  end

endmodule

`endif
