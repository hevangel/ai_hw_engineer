`timescale 1ns/1ps
// PDP-1 standard console and I/O devices: paper-tape reader and punch,
// typewriter, Type 30 point-plot display, program flags, sequence-break
// control and the check-status word.
//
// Functional models only (spec.md A11): no electromechanical timing, no
// punched-tape mechanics and no analog CRT. Host queues provide tape words
// and keyboard characters; the machine's wait states are its own.
`ifndef PDP1_IO_SV
`define PDP1_IO_SV

module pdp1_io (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [17:0] tw_i,
    input  logic [5:0]  ss_i,
    // Device strobe from the microcode.
    input  logic        dev_strobe_i,
    input  logic        tick_i,
    input  logic [17:0] ctl_i,          // Spacewar! control boxes (IOT 11)
    input  logic        pen_en_i,       // light pen over the screen
    input  logic [9:0]  pen_x_i,        // pen position, display coordinates 0..1022
    input  logic [9:0]  pen_y_i,
    input  logic        dt_req_i,
    input  logic        drp_sel_i,      // 1 = Type 23 parallel drum on IOT 61-63 (SIMH "set drp enabled")
    input  logic        inst_i,         // one pulse per instruction fetch (drum time base)
    input  logic        drp_go_i,       // the processor is at the event word (EVT)
    output logic        drp_hold_o,     // a drum event is due or a transfer is running
    output logic        io_skip_o,
    output logic        drm_dma_o,
    output logic [15:0] drm_addr_o,
    output logic [17:0] drm_wdata_o,
    output logic        drm_we_o,
    input  logic [17:0] drm_rdata_i,
    output logic [16:0] drm_maddr_o,
    input  logic [17:0] drm_mrdata_i,
    output logic [17:0] drm_mwdata_o,
    output logic        drm_mwe_o,
    input  logic [5:0]  dev_i,
    input  logic [5:0]  pulse_i,
    input  logic        iot_wait_i,     // IR bit 5 (the IOT's "i" bit)
    output logic        rdr_busy_o,     // reader assembling a frame or word
    output logic        tti_flag_o,     // keyboard character waiting (tyi with wait)
    input  logic [17:0] io_i,
    input  logic [17:0] ac_i,
    output logic [17:0] devdata_o,
    input  logic        kbd_valid_i,
    input  logic [17:0] kbd_data_i,
    output logic        kbd_pop_o,
    input  logic        tape_valid_i,
    input  logic [17:0] tape_data_i,
    output logic        tape_pop_o,
    output logic [17:0] tty_data_o,
    output logic        tty_stb_o,
    output logic [17:0] punch_data_o,
    output logic        punch_stb_o,
    output logic [7:0]  lpt_char_o,
    output logic        lpt_stb_o,
    output logic        lpt_busy_o,
    output logic [9:0]  dpy_x_o,
    output logic [9:0]  dpy_y_o,
    output logic [2:0]  dpy_int_o,
    output logic        dpy_stb_o,
    input  logic [5:0]  flag_set_i,
    input  logic [5:0]  flag_clr_i,
    output logic [5:0]  flag_o,
    input  logic        sbs_set_i,
    input  logic        sbs_clr_i,
    output logic        sbs_enb_o,
    input  logic        sbs_req_i,
    output logic        sbs_pending_o,
    input  logic        sbs_ack_i,
    input  logic        sbs_dbk_i,
    input  logic [3:0]  sbs_dbk_lvl_i,
    input  logic        sbs16_i,        // 1 = 16-channel sequence break (SIMH default), 0 = one channel
    output logic [3:0]  sbs_lvl_o,      // level being entered (block at 4*lvl)
    output logic        sbs_on_o,
    output logic [17:0] status_o
);

  localparam logic [5:0] DEV_READER  = 6'o01;
  localparam logic [5:0] DEV_READER2 = 6'o02;
  localparam logic [5:0] DEV_TTO     = 6'o03;
  localparam logic [5:0] DEV_TTI     = 6'o04;
  localparam logic [5:0] DEV_PUNCH   = 6'o05;
  localparam logic [5:0] DEV_PUNCH2  = 6'o06;
  localparam logic [5:0] DEV_DPY     = 6'o07;
  localparam logic [5:0] DEV_CONTROL = 6'o11;
  localparam logic [5:0] DEV_READBUF = 6'o30;
  localparam logic [5:0] DEV_STATUS  = 6'o33;
  localparam logic [5:0] DEV_LPT     = 6'o45;
  localparam logic [5:0] DEV_CLOCK   = 6'o32;
  logic        lpt_busy_d, drm_fin_c;
  logic [17:0] cks;
  logic        sbs_dev_req;     // device completion break requests (SIMH dev_req_int)
  logic [15:0] clk_cnt_q;   // 1 ms counter, 0..59999 (SIMH Type 32 model)
  localparam logic [5:0] DEV_LSM     = 6'o54;
  localparam logic [5:0] DEV_ESM     = 6'o55;
  localparam logic [5:0] DEV_CBS     = 6'o56;

  logic [17:0] tty_q, punch_q;
  logic        tty_stb_q, punch_stb_q;
  logic        ptp_flag_q, lpn_flag_q;   // punch done, light pen (PDP-1 CKS bits 4, 0)
  // Paper-tape reader. The host supplies 8-bit frames. rpa (IOT 01) reads
  // one frame; rpb (IOT 02) assembles three frames that have channel 8
  // punched, six bits each, skipping frames without it. A completion pulse
  // (IR bits 5 and 6 differ: rpa i / rpb i) returns the word to IO at once
  // and leaves the reader flag clear; without one the reader sets its flag
  // (CKS bit 1) and requests a break, and rrb (IOT 30) reads the buffer and
  // clears the flag. As SIMH pdp1_stddev.c ptr()/ptr_svc().
  logic        rdr_busy_q, rdr_bin_q, rdr_cpls_q, ptr_flag_q;
  logic [1:0]  rdr_cnt_q;
  logic [17:0] rdr_buf_q;
  logic        rdr_done_req, rdr_sel_q;
  logic        rdr_busy_d;
  always_ff @(posedge clk_i or negedge rst_n_i)
    if (!rst_n_i) rdr_busy_d <= 1'b0; else rdr_busy_d <= rdr_busy_q;
  assign rdr_done_req = rdr_busy_d && !rdr_busy_q && !rdr_cpls_q;
  logic [9:0]  dpy_x_q, dpy_y_q;
  logic [2:0]  dpy_int_q;
  logic        dpy_stb_q;
  logic        sbs_enb_q;
  logic        sbs_pend_q;
  logic        sbs_ip_q;     // break in progress (SIMH SB_IP): blocks further breaks until dismissed
  logic [5:0]  flag_q;
  logic        kbd_pop_q, tape_pop_q;
  logic [17:0] devdata_q;
  logic [9:0]  dpy_x_c, dpy_y_c;

  assign flag_o = flag_q;
  assign sbs_enb_o = sbs_enb_q;
  // 16-channel system (SIMH sbs_enb/sbs_req/sbs_act; level 0 = bit 15 = highest).
  logic [15:0] sbs16_enb_q, sbs16_req_q, sbs16_act_q;
  logic [4:0]  ffo_req, ffo_act;
  function automatic logic [4:0] ffo16(input logic [15:0] m);
    ffo16 = 5'd16;
    for (int k = 15; k >= 0; k--) if (m[k] && ffo16 == 5'd16) ffo16 = 5'(15 - k);
  endfunction
  assign ffo_req = ffo16(sbs16_req_q);
  assign ffo_act = ffo16(sbs16_act_q);
  function automatic logic [15:0] lvl_mask(input logic [3:0] l);
    lvl_mask = 16'h8000 >> l;
  endfunction
  assign sbs_pending_o = sbs16_i ? (sbs_enb_q && ffo_req != 5'd16 && ffo_req < ffo_act)
                                 : (sbs_pend_q && sbs_enb_q && !sbs_ip_q);
  assign sbs_lvl_o = sbs16_i ? ffo_req[3:0] : 4'd0;
  assign sbs_on_o = sbs16_i ? sbs_enb_q : (sbs_enb_q | sbs_pend_q | sbs_ip_q);
  assign tty_data_o = tty_q;
  assign tty_stb_o = tty_stb_q;
  assign punch_data_o = punch_q;
  assign rdr_busy_o = rdr_busy_q;
  // Typewriter keyboard (SIMH tti_svc): the host offers one six-bit FIO-DEC
  // code at a time, paced as a typist (or SIMH's keyboard poll) would; the
  // code goes into the keyboard buffer, sets the keyboard flag (status bit
  // 3), sets program flag 1 and requests a break. tyi returns the buffer
  // and clears the flag. A code offered before the last is read replaces
  // it, as in SIMH.
  logic [5:0] tti_buf_q;
  logic       tti_flag_q;
  wire        kbd_acc = kbd_valid_i && !kbd_pop_q;
  assign tti_flag_o = tti_flag_q;
  assign punch_stb_o = punch_stb_q;
  assign dpy_x_o = dpy_x_q;
  assign dpy_y_o = dpy_y_q;
  assign dpy_int_o = dpy_int_q;
  assign dpy_stb_o = dpy_stb_q;
  assign kbd_pop_o = kbd_pop_q;
  assign tape_pop_o = tape_pop_q;
  // After a reader IOT the processor loads IO from here: the assembled word
  // with a completion pulse, IO unchanged without one.
  assign devdata_o = rdr_sel_q ? (rdr_cpls_q ? rdr_buf_q : io_i) : devdata_q;


  // Type 30 point plot: X from AC<8:17>, Y from IO<8:17>. The -511..+511 to
  // 0..1022 conversion follows the ten-bit DAC range as implemented by the
  // independent SIMH Type 30 model.
  function automatic logic [9:0] dac_scale(input logic [9:0] value);
    if (value[9]) begin
      dac_scale = {1'b0, value[8:0]};          // SIMH: x ^= 01000 (clear the sign)
    end else begin
      dac_scale = value + 10'd511;
    end
  endfunction

  assign dpy_x_c = dac_scale(ac_i[17:8]);
  // Light pen (SIMH display_point): a plotted point within a 4-pixel radius of
  // the pen on the half-resolution screen sets program flag 3.
  logic        pen_hit;
  logic signed [10:0] pen_dx, pen_dy;
  assign pen_dx = {2'b00, dpy_x_c[9:1]} - {2'b00, pen_x_i[9:1]};
  assign pen_dy = {2'b00, dpy_y_c[9:1]} - {2'b00, pen_y_i[9:1]};
  assign pen_hit = dev_strobe_i && dev_i == DEV_DPY && pen_en_i &&
                   (32'(pen_dx * pen_dx) + 32'(pen_dy * pen_dy) <= 32'd16);
  assign dpy_y_c = dac_scale(io_i[17:8]);

  // ------------------------------------------------------- Type 64 line printer
  // IOT 45: pulse<5:3> = 1 fill (IO -> three characters), 2 space (count in
  // pulse<2:0>), 0 print. Print and space stream ASCII to the host one
  // character per clock; the IOT microcode waits while busy, which stands in
  // for the completion pulse. Translation table and format control follow the
  // SIMH Type 64 model.
  function automatic logic [7:0] lpt_trans(input logic [5:0] c);
    unique case (c)
      6'd0: lpt_trans = 8'h20;
      6'd1: lpt_trans = 8'h31;
      6'd2: lpt_trans = 8'h32;
      6'd3: lpt_trans = 8'h33;
      6'd4: lpt_trans = 8'h34;
      6'd5: lpt_trans = 8'h35;
      6'd6: lpt_trans = 8'h36;
      6'd7: lpt_trans = 8'h37;
      6'd8: lpt_trans = 8'h38;
      6'd9: lpt_trans = 8'h39;
      6'd10: lpt_trans = 8'h27;
      6'd11: lpt_trans = 8'h7e;
      6'd12: lpt_trans = 8'h23;
      6'd13: lpt_trans = 8'h56;
      6'd14: lpt_trans = 8'h5e;
      6'd15: lpt_trans = 8'h3c;
      6'd16: lpt_trans = 8'h30;
      6'd17: lpt_trans = 8'h2f;
      6'd18: lpt_trans = 8'h53;
      6'd19: lpt_trans = 8'h54;
      6'd20: lpt_trans = 8'h55;
      6'd21: lpt_trans = 8'h56;
      6'd22: lpt_trans = 8'h57;
      6'd23: lpt_trans = 8'h58;
      6'd24: lpt_trans = 8'h59;
      6'd25: lpt_trans = 8'h5a;
      6'd26: lpt_trans = 8'h22;
      6'd27: lpt_trans = 8'h2c;
      6'd28: lpt_trans = 8'h3e;
      6'd29: lpt_trans = 8'h5e;
      6'd30: lpt_trans = 8'h2d;
      6'd31: lpt_trans = 8'h3f;
      6'd32: lpt_trans = 8'h40;
      6'd33: lpt_trans = 8'h4a;
      6'd34: lpt_trans = 8'h4b;
      6'd35: lpt_trans = 8'h4c;
      6'd36: lpt_trans = 8'h4d;
      6'd37: lpt_trans = 8'h4e;
      6'd38: lpt_trans = 8'h4f;
      6'd39: lpt_trans = 8'h50;
      6'd40: lpt_trans = 8'h51;
      6'd41: lpt_trans = 8'h52;
      6'd42: lpt_trans = 8'h24;
      6'd43: lpt_trans = 8'h3d;
      6'd44: lpt_trans = 8'h2d;
      6'd45: lpt_trans = 8'h29;
      6'd46: lpt_trans = 8'h2d;
      6'd47: lpt_trans = 8'h28;
      6'd48: lpt_trans = 8'h5f;
      6'd49: lpt_trans = 8'h41;
      6'd50: lpt_trans = 8'h42;
      6'd51: lpt_trans = 8'h43;
      6'd52: lpt_trans = 8'h44;
      6'd53: lpt_trans = 8'h45;
      6'd54: lpt_trans = 8'h46;
      6'd55: lpt_trans = 8'h47;
      6'd56: lpt_trans = 8'h48;
      6'd57: lpt_trans = 8'h49;
      6'd58: lpt_trans = 8'h2a;
      6'd59: lpt_trans = 8'h2e;
      6'd60: lpt_trans = 8'h2b;
      6'd61: lpt_trans = 8'h5d;
      6'd62: lpt_trans = 8'h7c;
      6'd63: lpt_trans = 8'h5b;
      default: lpt_trans = 8'h20;
    endcase
  endfunction

  logic [17:0] lpt_buf [0:39];
  logic [5:0]  lpt_bptr_q;
  logic [5:0]  lpt_hi_q;      // words filled (<= 40)
  logic        lpt_ovr_q;
  logic        lpt_busy_q;
  logic [1:0]  lpt_ph_q;
  logic [5:0]  lpt_idx_q, lpt_end_q;
  logic [5:0]  lpt_nl_q;      // newlines left to emit (space)
  logic        lpt_cr_q;      // overprint CR pending
  logic        lpt_ff_q;
  logic        lpt_prt_q;     // printing buffer
  logic [7:0]  lpt_char_q;
  logic        lpt_stb_q;
  logic        lpt_pnt_q, lpt_spc_q;   // print done, space done (PDP-1 CKS bits 14, 15)
  logic [17:0] lpt_word;
  logic [5:0]  lpt_sel;
  assign lpt_word = lpt_buf[lpt_idx_q < 6'd40 ? lpt_idx_q : 6'd0];
  always_comb begin
    unique case (lpt_ph_q)
      2'd0: lpt_sel = lpt_word[17:12];
      2'd1: lpt_sel = lpt_word[11:6];
      default: lpt_sel = lpt_word[5:0];
    endcase
  end
  assign lpt_char_o = lpt_char_q;
  assign lpt_stb_o = lpt_stb_q;
  assign lpt_busy_o = lpt_busy_q;

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      lpt_bptr_q <= 6'd0; lpt_hi_q <= 6'd0; lpt_ovr_q <= 1'b0; lpt_busy_q <= 1'b0;
      lpt_ph_q <= 2'd0; lpt_idx_q <= 6'd0; lpt_end_q <= 6'd0; lpt_nl_q <= 6'd0;
      lpt_cr_q <= 1'b0; lpt_ff_q <= 1'b0; lpt_prt_q <= 1'b0;
      lpt_char_q <= 8'd0; lpt_stb_q <= 1'b0;
      lpt_pnt_q <= 1'b0; lpt_spc_q <= 1'b0;
    end else begin
      lpt_stb_q <= 1'b0;
      if (dev_strobe_i && dev_i == DEV_LPT && !lpt_busy_q) begin
        if (pulse_i[5:3] == 3'd1) begin
          if (lpt_bptr_q < 6'd40) begin
            lpt_buf[lpt_bptr_q] <= io_i;
            if (lpt_bptr_q + 6'd1 > lpt_hi_q) lpt_hi_q <= lpt_bptr_q + 6'd1;
          end
          lpt_bptr_q <= lpt_bptr_q + 6'd1;   // 6-bit: wraps at 64
        end else if (pulse_i[5:3] == 3'd2) begin
          lpt_busy_q <= 1'b1;
          lpt_prt_q <= 1'b0;
          lpt_spc_q <= 1'b0;
          lpt_ff_q <= (pulse_i[2:0] == 3'd7);
          lpt_nl_q <= (pulse_i[2:0] == 3'd0) ? 6'd1 : (pulse_i[2:0] == 3'd1) ? 6'd2 :
                      (pulse_i[2:0] == 3'd2) ? 6'd3 : (pulse_i[2:0] == 3'd3) ? 6'd6 :
                      (pulse_i[2:0] == 3'd4) ? 6'd11 : (pulse_i[2:0] == 3'd5) ? 6'd22 :
                      (pulse_i[2:0] == 3'd6) ? 6'd33 : 6'd0;
          lpt_ovr_q <= 1'b0;
        end else if (pulse_i[5:3] == 3'd0) begin
          lpt_busy_q <= 1'b1;
          lpt_prt_q <= 1'b1;
          lpt_pnt_q <= 1'b0;
          lpt_cr_q <= lpt_ovr_q;
          lpt_idx_q <= 6'd0;
          lpt_ph_q <= 2'd0;
          lpt_end_q <= lpt_hi_q;
          lpt_nl_q <= 6'd0; lpt_ff_q <= 1'b0;
        end
      end else if (lpt_busy_q) begin
        if (lpt_prt_q) begin
          if (lpt_cr_q) begin
            lpt_char_q <= 8'h0d; lpt_stb_q <= 1'b1; lpt_cr_q <= 1'b0;
          end else if (lpt_idx_q < lpt_end_q) begin
            lpt_char_q <= lpt_trans(lpt_sel); lpt_stb_q <= 1'b1;
            if (lpt_ph_q == 2'd2) begin lpt_ph_q <= 2'd0; lpt_idx_q <= lpt_idx_q + 6'd1; end
            else lpt_ph_q <= lpt_ph_q + 2'd1;
          end else begin
            lpt_busy_q <= 1'b0; lpt_prt_q <= 1'b0; lpt_pnt_q <= 1'b1;
            lpt_bptr_q <= 6'd0; lpt_hi_q <= 6'd0; lpt_ovr_q <= 1'b1;
          end
        end else if (lpt_ff_q) begin
          lpt_char_q <= 8'h0c; lpt_stb_q <= 1'b1; lpt_ff_q <= 1'b0;
        end else if (lpt_nl_q != 6'd0) begin
          lpt_char_q <= 8'h0a; lpt_stb_q <= 1'b1; lpt_nl_q <= lpt_nl_q - 6'd1;
        end else begin
          lpt_busy_q <= 1'b0; lpt_spc_q <= 1'b1;
        end
      end
    end
  end

  // ------------------------------------------------ Type 24 serial drum
  // IOT 61 (pulse 1 = DRD, 11 = DWR) loads the memory address and direction
  // from IO; IOT 62 (DBL loads sector from IO<9 bits>, DCN keeps it) starts a
  // 256-word transfer through the memory host port, one word per clock; IOT 63
  // skips when done, IOT 64 skips when no error (DSP, pulse 11, always).
  logic [15:0] drm_ma_q;   // SIMH drm_ma, 16 bits (AMASK)
  logic [8:0]  drm_da_q;
  logic        drm_wr_q, drm_run_q, drm_done_q, drm_err_q;
  logic [7:0]  drm_i_q;
  // Type 23 parallel drum (pdp1_drp.sv), selected instead of the Type 24 as
  // SIMH enables one or the other.
  logic        drp_busy, drp_req, drp_dma, drp_we, drp_mwe;
  logic [8:0]  drp_pos;
  logic [15:0] drp_addr;
  logic [17:0] drp_wdata, drp_mwdata;
  logic [16:0] drp_maddr;
  pdp1_drp drp (
      .clk_i(clk_i), .rst_n_i(rst_n_i), .inst_i(inst_i), .go_i(drp_go_i), .hold_o(drp_hold_o),
      .strobe_i(dev_strobe_i && drp_sel_i), .dev_i(dev_i), .pulse_i(pulse_i), .io_i(io_i),
      .pos_o(drp_pos), .busy_o(drp_busy), .req_o(drp_req),
      .dma_o(drp_dma), .addr_o(drp_addr), .wdata_o(drp_wdata), .we_o(drp_we), .rdata_i(drm_rdata_i),
      .maddr_o(drp_maddr), .mrdata_i(drm_mrdata_i), .mwdata_o(drp_mwdata), .mwe_o(drp_mwe));
  assign drm_dma_o = drp_sel_i ? drp_dma : drm_run_q;
  assign drm_addr_o = drp_sel_i ? drp_addr : drm_ma_q;
  assign drm_wdata_o = drp_sel_i ? drp_wdata : drm_mrdata_i;
  assign drm_we_o = drp_sel_i ? drp_we : (drm_run_q && !drm_wr_q);
  assign drm_maddr_o = drp_sel_i ? drp_maddr : {drm_da_q, drm_i_q};
  assign drm_mwdata_o = drp_sel_i ? drp_mwdata : drm_rdata_i;
  assign drm_mwe_o = drp_sel_i ? drp_mwe : (drm_run_q && drm_wr_q);
  always_comb begin
    io_skip_o = 1'b0;
    if (!drp_sel_i) begin
      if (dev_i == 6'o63) io_skip_o = drm_done_q;
      else if (dev_i == 6'o64) io_skip_o = !drm_err_q || pulse_i[3];
    end
  end
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      drm_ma_q <= 16'd0; drm_da_q <= 9'd0; drm_wr_q <= 1'b0; drm_run_q <= 1'b0;
      drm_done_q <= 1'b0; drm_err_q <= 1'b0; drm_i_q <= 8'd0;
    end else if (drm_run_q) begin
      drm_ma_q <= drm_ma_q + 16'd1;
      drm_i_q <= drm_i_q + 8'd1;
      if (drm_i_q == 8'd255) begin
        drm_run_q <= 1'b0; drm_done_q <= 1'b1; drm_da_q <= drm_da_q + 9'd1;
      end
    end else if (dev_strobe_i && !drp_sel_i && (pulse_i == 6'o01 || pulse_i == 6'o11)) begin
      if (dev_i == 6'o61) begin
        drm_ma_q <= io_i[15:0]; drm_wr_q <= pulse_i[3];
      end else if (dev_i == 6'o62) begin
        if (!pulse_i[3]) drm_da_q <= io_i[8:0];
        drm_done_q <= 1'b0; drm_err_q <= 1'b0; drm_run_q <= 1'b1; drm_i_q <= 8'd0;
      end
    end
  end

  // Check-status word (CKS), at the original positions (SIMH iosta; PDP-1
  // bit n is bit 17-n here): reader word available (bit 1), keyboard
  // character available (bit 3), serial drum done (bit 5), sequence break
  // on (bit 6: the enable only, SIMH SB_ON; a request or a break in
  // progress with the system off does not show), printer print done (bit 14) and space done (bit 15),
  // parallel drum busy (bit 17). The typewriter and punch have no
  // mechanical timing (A11): the typewriter's output-done flag (bit 2) is
  // always set, as SIMH's is between characters, and the punch-done flag
  // (bit 4) is set by the punch IOT itself (clear from power-up until the
  // first punch, as SIMH's). The light-pen flag (bit 0) shows whether the
  // pen saw the last point plotted (A14).
  assign cks = {lpn_flag_q, ptr_flag_q, 1'b1, tti_flag_q, ptp_flag_q, drm_done_q, sbs_enb_q,
                7'd0, lpt_pnt_q, lpt_spc_q, 1'b0, drp_busy};
  assign status_o = cks;

  always_ff @(posedge clk_i or negedge rst_n_i)
    if (!rst_n_i) lpt_busy_d <= 1'b0; else lpt_busy_d <= lpt_busy_q;
  assign drm_fin_c = drm_run_q && drm_i_q == 8'd255;
  // SIMH stddev: typewriter output and punch completions and keyboard input
  // request a break, and so does the reader when a word completes without
  // a completion pulse.
  assign sbs_dev_req = (lpt_busy_d && !lpt_busy_q) || drm_fin_c || drp_req || dt_req_i || rdr_done_req ||
                       tty_stb_q || punch_stb_q || kbd_acc ||
                       (tick_i && (((clk_cnt_q + 16'd1) & 16'd31) == 16'd0));

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      tty_q <= 18'd0;
      punch_q <= 18'd0;
      tty_stb_q <= 1'b0;
      punch_stb_q <= 1'b0;
      ptp_flag_q <= 1'b0; lpn_flag_q <= 1'b0;
      dpy_x_q <= 10'd511;
      dpy_y_q <= 10'd511;
      dpy_int_q <= 3'd0;
      dpy_stb_q <= 1'b0;
      sbs_enb_q <= 1'b0;
      sbs_pend_q <= 1'b0;
      sbs_ip_q <= 1'b0;
      sbs16_enb_q <= 16'd0; sbs16_req_q <= 16'd0; sbs16_act_q <= 16'd0;
      flag_q <= 6'd0;
      kbd_pop_q <= 1'b0;
      tti_buf_q <= 6'd0; tti_flag_q <= 1'b0;
      tape_pop_q <= 1'b0;
      devdata_q <= 18'd0;
      rdr_busy_q <= 1'b0; rdr_bin_q <= 1'b0; rdr_cpls_q <= 1'b0; ptr_flag_q <= 1'b0;
      rdr_cnt_q <= 2'd0; rdr_buf_q <= 18'd0; rdr_sel_q <= 1'b0;
      clk_cnt_q <= 16'd0;
    end else begin
      if (tick_i) clk_cnt_q <= (clk_cnt_q == 16'd59999) ? 16'd0 : clk_cnt_q + 16'd1;
      tty_stb_q <= 1'b0;
      punch_stb_q <= 1'b0;
      dpy_stb_q <= 1'b0;
      kbd_pop_q <= 1'b0;
      tape_pop_q <= 1'b0;
      flag_q <= (flag_q & ~flag_clr_i) | flag_set_i | {3'b000, pen_hit, 1'b0, kbd_acc};
      if (kbd_acc) begin
        tti_buf_q <= kbd_data_i[5:0];
        tti_flag_q <= 1'b1;
        kbd_pop_q <= 1'b1;
      end
      if (dev_strobe_i) rdr_sel_q <= (dev_i == DEV_READER || dev_i == DEV_READER2);
      // Reader: take one frame every other clock (the pop takes a cycle).
      if (rdr_busy_q && tape_valid_i && !tape_pop_q) begin
        tape_pop_q <= 1'b1;
        if (!rdr_bin_q) begin
          rdr_buf_q <= {10'd0, tape_data_i[7:0]};
          rdr_busy_q <= 1'b0;
          if (!rdr_cpls_q) ptr_flag_q <= 1'b1;
        end else if (tape_data_i[7]) begin
          rdr_buf_q <= {rdr_buf_q[11:0], tape_data_i[5:0]};
          rdr_cnt_q <= rdr_cnt_q - 2'd1;
          if (rdr_cnt_q == 2'd1) begin
            rdr_busy_q <= 1'b0;
            if (!rdr_cpls_q) ptr_flag_q <= 1'b1;
          end
        end
      end

      if (sbs_set_i) sbs_enb_q <= 1'b1;
      if (sbs_clr_i) sbs_enb_q <= 1'b0;
      if (sbs_req_i || sbs_dev_req) begin
        sbs_pend_q <= 1'b1;
        // devices and the host request level 0; only an enabled level latches
        if (sbs16_enb_q[15]) sbs16_req_q[15] <= 1'b1;
      end
      if (sbs_ack_i) begin
        sbs_pend_q <= 1'b0; sbs_ip_q <= 1'b1;
        sbs16_req_q[15 - ffo_req[3:0]] <= 1'b0;
        sbs16_act_q[15 - ffo_req[3:0]] <= 1'b1;
      end
      if (sbs_dbk_i) begin
        sbs_ip_q <= 1'b0;
        sbs16_act_q <= sbs16_act_q & ~lvl_mask(sbs_dbk_lvl_i);
      end

      if (dev_strobe_i) begin
        unique case (dev_i)
          DEV_READER, DEV_READER2: begin
            if (!(dev_i == DEV_READER && pulse_i[4:0] != 5'd0)) begin
              rdr_busy_q <= 1'b1;
              rdr_bin_q  <= (dev_i == DEV_READER2);
              rdr_cnt_q  <= (dev_i == DEV_READER2) ? 2'd3 : 2'd1;
              rdr_buf_q  <= 18'd0;
              rdr_cpls_q <= iot_wait_i ^ pulse_i[5];
              ptr_flag_q <= 1'b0;
            end
          end
          DEV_READBUF: begin
            devdata_q  <= rdr_buf_q;
            ptr_flag_q <= 1'b0;
          end
          DEV_TTO: begin
            tty_q <= io_i;
            tty_stb_q <= 1'b1;
          end
          DEV_TTI: begin
            devdata_q <= {12'd0, tti_buf_q};
            tti_flag_q <= 1'b0;
          end
          DEV_PUNCH, DEV_PUNCH2: begin
            // ppa punches IO bits 10-17 as a frame; ppb punches IO bits 0-5
            // with channel 8 (SIMH ptp()).
            punch_q <= (dev_i == DEV_PUNCH2) ? {10'd0, 2'b10, io_i[17:12]} : {10'd0, io_i[7:0]};
            punch_stb_q <= 1'b1;
            ptp_flag_q <= 1'b1;     // no punch timing (A11): done at once
          end
          DEV_DPY: begin
            dpy_x_q <= dpy_x_c;
            dpy_y_q <= dpy_y_c;
            dpy_int_q <= pulse_i[2:0];
            dpy_stb_q <= 1'b1;
            lpn_flag_q <= pen_hit;
          end
          DEV_CONTROL: devdata_q <= ctl_i;
          // IOT 62 leaves IO alone except DRA on the parallel drum
          6'o62: devdata_q <= (drp_sel_i && pulse_i[4]) ? {9'd0, drp_pos} : io_i;
          DEV_CLOCK: devdata_q <= {2'd0, clk_cnt_q};
          DEV_STATUS: begin
            devdata_q <= cks;
          end
          DEV_ESM: sbs_enb_q <= 1'b1;
          DEV_LSM: sbs_enb_q <= 1'b0;
          DEV_CBS: begin
            sbs_enb_q <= 1'b0; sbs_pend_q <= 1'b0; sbs_ip_q <= 1'b0;
            sbs16_enb_q <= 16'd0; sbs16_req_q <= 16'd0; sbs16_act_q <= 16'd0;
          end
          6'o50: if (sbs16_i) sbs16_enb_q <= sbs16_enb_q & ~lvl_mask(pulse_i[3:0]);   // DSC
          6'o51: if (sbs16_i) sbs16_enb_q <= sbs16_enb_q | lvl_mask(pulse_i[3:0]);    // ASC
          6'o52: if (sbs16_i) sbs16_req_q <= sbs16_req_q | lvl_mask(pulse_i[3:0]);    // ISB
          6'o53: if (sbs16_i) sbs16_enb_q <= 16'd0;                                    // CAC
          default: ;
        endcase
      end
    end
  end

endmodule

`endif
