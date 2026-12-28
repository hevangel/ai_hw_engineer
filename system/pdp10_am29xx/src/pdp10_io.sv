`timescale 1ns/1ps
// KA10 I/O bus devices other than the processor's own APR and PI:
//   100 PTP  paper-tape punch  (SIMH kx10_pt.c)
//   104 PTR  paper-tape reader (SIMH kx10_pt.c)
//   120 CTY  console teletype (SIMH kx10_cty.c)
//   124 LPT  LP10 line printer controller (SIMH kx10_lp.c); the printer
//            mechanism (columns, line and page formatting) is the host's
//   250      RP10 disk control on a DF10 data channel (pdp10_rp10.sv,
//            SIMH kx10_dp.c, kx10_df.c)
//   320/324  TD10 DECtape control (pdp10_td10.sv, SIMH kx10_dt.c)
//
// Device numbers are the 7-bit field of an I/O instruction (bits 3-9), i.e.
// the octal device code divided by 4. Timing uses SIMH's time base: one
// count per executed instruction, per effective-address step and per core
// reference (the microcode raises count_i where SIMH decrements
// sim_interval). A device completion falls due a fixed number of counts
// after it starts, and, as SIMH processes its event queue only at the top
// of the instruction loop and after an effective-address step, it happens
// only on a tick word (evchk_i), counting that word's own tick. A start
// counts from the time SIMH calls the device: a DATAO (and BLKO) has
// already read its word from memory, so the start time includes that word's
// count (now_ev); a DATAI, CONI and CONO call the device before any memory
// write, so it does not (now_q). As SIMH's sim_activate, starting a unit
// that is already busy does not move its completion.
//
// The reader's tape is host memory addressed by the reader's position. While
// a read is in progress the reader looks ahead from its position and gets
// both answers ready: the next frame (ASCII mode) and the next six frames
// with the eighth hole punched, others skipped (binary mode). When the read
// completes, the mode in the status register at that moment picks one and
// the position moves past the frames it used, as SIMH's ptr_svc reads.
`ifndef PDP10_IO_SV
`define PDP10_IO_SV

module pdp10_io #(
    parameter int CTY_WAIT = 10000,
    parameter int PT_WAIT  = 10000,
    parameter int LP_WAIT  = 100
) (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [2:0]  op_i,
    input  logic [6:0]  dev_i,
    input  logic [35:0] wdata_i,
    output logic [35:0] rdata_o,
    output logic        rkeep_o,        // DATAI leaves the word as it was (0,,E)
    output logic [6:0]  pi_o,
    input  logic        kbd_valid_i,
    input  logic [7:0]  kbd_data_i,
    output logic        kbd_pop_o,
    output logic [7:0]  tty_data_o,
    output logic        tty_stb_o,
    input  logic        tape_att_i,     // a tape is in the reader
    input  logic        punch_att_i,    // the punch has tape
    input  logic        rdin_end_i,     // READ IN finished: reader as SIMH's boot leaves it
    output logic [31:0] tape_addr_o,    // frame the reader looks at
    input  logic        tape_valid_i,   // tape_addr_o is on the tape
    input  logic [7:0]  tape_data_i,
    output logic [7:0]  punch_data_o,
    output logic        punch_stb_o,
    input  logic        lpt_att_i,      // paper in the printer
    output logic        lpt_stb_o,      // one character to the printer
    output logic [6:0]  lpt_data_o,
    output logic        lpt_clr_o,      // clear the line being assembled
    input  logic [7:0]  dt_att_i,       // DECtape units with a tape mounted
    output logic [19:0] dt_rd_addr_o,   // {unit, block, word} to read
    input  logic [35:0] dt_rd_data_i,   // that word, a cycle later
    output logic        dt_wr_o,
    output logic [19:0] dt_wr_addr_o,
    output logic [35:0] dt_wr_data_o,
    input  logic [7:0]  dp_att_i,       // RP03 drives with a pack
    input  logic [7:0]  dp_wprt_i,      // write-protected drives
    output logic [26:0] dp_rd_addr_o,   // {drive, word} to read
    input  logic [35:0] dp_rd_data_i,   // that word, a cycle later
    output logic        dp_wr_o,
    output logic [26:0] dp_wr_addr_o,
    output logic [35:0] dp_wr_data_o,
    output logic [17:0] ch_addr_o,      // DF10 core port
    input  logic [35:0] ch_rdata_i,
    output logic        ch_we_o,
    output logic [35:0] ch_wdata_o,
    input  logic [18:0] mem_size_i,
    output logic        ch_busy_o,      // the channel holds the processor
    input  logic        tty_fast_i,     // front panel: 100-count teletype
    input  logic [1:0]  count_i,
    input  logic        evchk_i         // a tick word: SIMH's event check
);

  `include "pdp10_defs.svh"

  localparam logic [6:0] DEV_PTP = 7'o020;
  localparam logic [6:0] DEV_PTR = 7'o021;
  localparam logic [6:0] DEV_CTY = 7'o024;
  localparam logic [6:0] DEV_LPT = 7'o025;

  // CTY status bits (CONI).
  logic [2:0]  cty_pia;
  logic        tel_rdy, tel_bsy, key_rdy, key_bsy, key_tst, cty_irq;
  logic [6:0]  tel_data;
  logic [7:0]  key_data;
  logic [31:0] now_q, tel_due;
  wire [31:0]  now_ev = now_q + 32'(count_i);   // time at this word's check

  wire cty = (dev_i == DEV_CTY);
  wire ptp = (dev_i == DEV_PTP);
  wire ptr = (dev_i == DEV_PTR);
  wire lpt = (dev_i == DEV_LPT);

  // LP10 status: done PIA 0-2, error PIA 3-5, DONE 6, BUSY 7, ERROR 8,
  // CLEAR 10 (held until the clear completes). CONI also reports a
  // 96-character printer (bit 10) and ERROR when there is no paper.
  logic [10:0] lp_st;
  logic        lp_irq, lp_act;
  logic [2:0]  lp_lvl;
  logic [31:0] lp_due;
  logic [34:0] lp_buf;               // five 7-bit characters, first at the top
  logic [2:0]  lp_emit;              // characters still to hand to the printer

  // Paper tape status (CONI): PIA 0-2, DONE 3, BUSY 4, BINARY 5; the punch
  // reports NO TAPE in bit 6, the reader TAPE in bit 8.
  logic [5:0]  pp_st, pr_st;
  logic        pp_notape, pr_tape;
  logic        pp_irq, pr_irq;
  logic [2:0]  pp_lvl, pr_lvl;       // level latched when the request was raised
  logic        pp_act, pr_act;
  logic [31:0] pp_due, pr_due;
  logic [7:0]  pp_chr;
  logic [35:0] pr_word;              // CHL,,CHR
  // Reader position and look-ahead.
  logic [31:0] pr_pos, la_pos, b_end;
  logic        la_run, la_first, a_eof, b_eof;
  logic [7:0]  a_frame;
  logic [2:0]  b_left;
  logic [35:0] b_word;
  assign tape_addr_o = la_pos;

  logic [35:0] dt_rdata;
  logic        dt_sel, dt_keep, dt_firq, dt_dirq;
  logic [2:0]  dt_flvl, dt_dlvl;
  logic [35:0] dp_rdata;
  logic        dp_sel, dp_irq;
  logic [2:0]  dp_lvl;
  pdp10_rp10 rp10 (
      .clk_i(clk_i), .rst_n_i(rst_n_i), .op_i(op_i), .dev_i(dev_i), .wdata_i(wdata_i),
      .rdata_o(dp_rdata), .sel_o(dp_sel), .irq_o(dp_irq), .lvl_o(dp_lvl),
      .att_i(dp_att_i), .wprt_i(dp_wprt_i), .rd_addr_o(dp_rd_addr_o), .rd_data_i(dp_rd_data_i),
      .wr_o(dp_wr_o), .wr_addr_o(dp_wr_addr_o), .wr_data_o(dp_wr_data_o),
      .ch_addr_o(ch_addr_o), .ch_rdata_i(ch_rdata_i), .ch_we_o(ch_we_o), .ch_wdata_o(ch_wdata_o),
      .mem_size_i(mem_size_i), .now_i(now_q), .count_i(count_i), .evchk_i(evchk_i),
      .busy_o(ch_busy_o));

  pdp10_td10 td10 (
      .clk_i(clk_i), .rst_n_i(rst_n_i), .op_i(op_i), .dev_i(dev_i), .wdata_i(wdata_i),
      .rdata_o(dt_rdata), .sel_o(dt_sel), .rkeep_o(dt_keep),
      .firq_o(dt_firq), .flvl_o(dt_flvl), .dirq_o(dt_dirq), .dlvl_o(dt_dlvl),
      .att_i(dt_att_i), .rd_addr_o(dt_rd_addr_o), .rd_data_i(dt_rd_data_i),
      .wr_o(dt_wr_o), .wr_addr_o(dt_wr_addr_o), .wr_data_o(dt_wr_data_o),
      .now_i(now_q), .count_i(count_i), .evchk_i(evchk_i));

  always_comb begin
    rdata_o = 36'd0;
    rkeep_o = 1'b0;
    if (cty) begin
      if (op_i == IOF_DATAI) rdata_o = {28'd0, 1'b0, key_data[6:0]};
      else rdata_o = {24'd0, key_tst, 4'd0, key_bsy, key_rdy, tel_bsy, tel_rdy, cty_pia};
    end else if (lpt) begin
      if (op_i != IOF_DATAI) rdata_o = {25'd0, 1'b1, 1'b0, lp_st[8] | !lpt_att_i, lp_st[7:0]};
    end else if (ptp) begin
      if (op_i != IOF_DATAI) rdata_o = {29'd0, pp_notape, pp_st};
    end else if (dt_sel) begin
      rdata_o = dt_rdata;
      rkeep_o = dt_keep;
    end else if (dp_sel) begin
      rdata_o = dp_rdata;
    end else if (ptr) begin
      if (op_i == IOF_DATAI) begin
        if (pr_st[3]) rdata_o = pr_word;
        else rkeep_o = 1'b1;          // SIMH leaves AR alone when not DONE
      end else rdata_o = {27'd0, pr_tape, 2'd0, pr_st};
    end
  end

  always_comb begin
    pi_o = 7'd0;
    if (cty_irq && cty_pia != 3'd0) pi_o[7 - cty_pia] = 1'b1;
    if (pp_irq && pp_lvl != 3'd0) pi_o[7 - pp_lvl] = 1'b1;
    if (pr_irq && pr_lvl != 3'd0) pi_o[7 - pr_lvl] = 1'b1;
    if (lp_irq && lp_lvl != 3'd0) pi_o[7 - lp_lvl] = 1'b1;
    if (dt_firq && dt_flvl != 3'd0) pi_o[7 - dt_flvl] = 1'b1;
    if (dt_dirq && dt_dlvl != 3'd0) pi_o[7 - dt_dlvl] = 1'b1;
    if (dp_irq && dp_lvl != 3'd0) pi_o[7 - dp_lvl] = 1'b1;
  end


  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      cty_pia <= 3'd0; tel_rdy <= 1'b0; tel_bsy <= 1'b0; key_rdy <= 1'b0;
      key_bsy <= 1'b0; key_tst <= 1'b0; cty_irq <= 1'b0; tel_data <= 7'd0;
      key_data <= 8'd0; now_q <= 32'd0; tel_due <= 32'd0;
      tty_stb_o <= 1'b0; tty_data_o <= 8'd0; kbd_pop_o <= 1'b0;
      pp_st <= 6'd0; pr_st <= 6'd0; pp_notape <= 1'b0; pr_tape <= 1'b0;
      pp_irq <= 1'b0; pr_irq <= 1'b0; pp_lvl <= 3'd0; pr_lvl <= 3'd0;
      pp_act <= 1'b0; pr_act <= 1'b0; pp_due <= 32'd0; pr_due <= 32'd0;
      pp_chr <= 8'd0; pr_word <= 36'd0; punch_stb_o <= 1'b0; punch_data_o <= 8'd0;
      lp_st <= 11'o100; lp_irq <= 1'b0; lp_act <= 1'b0; lp_lvl <= 3'd0; lp_due <= 32'd0;
      lp_buf <= 35'd0; lp_emit <= 3'd0; lpt_stb_o <= 1'b0; lpt_data_o <= 7'd0; lpt_clr_o <= 1'b0;
      pr_pos <= 32'd0; la_pos <= 32'd0; b_end <= 32'd0; la_run <= 1'b0; la_first <= 1'b0;
      a_eof <= 1'b0; b_eof <= 1'b0; a_frame <= 8'd0; b_left <= 3'd0; b_word <= 36'd0;
    end else begin
      tty_stb_o <= 1'b0;
      kbd_pop_o <= 1'b0;
      punch_stb_o <= 1'b0;
      lpt_stb_o <= 1'b0;
      lpt_clr_o <= 1'b0;
      now_q <= now_q + 32'(count_i);

      // Reader look-ahead, one frame per cycle.
      if (la_run) begin
        la_first <= 1'b0;
        if (!tape_valid_i) begin
          if (la_first) a_eof <= 1'b1;
          b_eof <= 1'b1;
          b_end <= la_pos;
          la_run <= 1'b0;
        end else begin
          if (la_first) a_frame <= tape_data_i;
          if (tape_data_i[7]) begin
            b_word <= {b_word[29:0], tape_data_i[5:0]};
            b_left <= b_left - 3'd1;
            if (b_left == 3'd1) begin b_end <= la_pos + 32'd1; la_run <= 1'b0; end
          end
          la_pos <= la_pos + 32'd1;
        end
      end
      // Reader completion (SIMH ptr_svc).
      if (evchk_i && pr_act && now_ev >= pr_due) begin
        pr_act <= 1'b0;
        pr_st[4] <= 1'b0;
        pr_st[3] <= 1'b1;
        if (pr_st[2:0] != 3'd0) begin pr_irq <= 1'b1; pr_lvl <= pr_st[2:0]; end
        if (tape_att_i) begin
          if (pr_st[5]) begin
            pr_word <= b_word;
            pr_pos <= b_end;
            if (b_eof) pr_tape <= 1'b0;
          end else begin
            pr_word <= {28'd0, a_eof ? 8'd0 : a_frame};
            if (a_eof) pr_tape <= 1'b0;
            else pr_pos <= pr_pos + 32'd1;
          end
        end
      end
      // Punch completion (SIMH ptp_svc).
      if (evchk_i && pp_act && now_ev >= pp_due) begin
        pp_act <= 1'b0;
        pp_st[4] <= 1'b0;
        pp_st[3] <= 1'b1;
        if (pp_st[2:0] != 3'd0) begin pp_irq <= 1'b1; pp_lvl <= pp_st[2:0]; end
        if (!punch_att_i) pp_notape <= 1'b1;
        else begin
          punch_data_o <= pp_chr;
          punch_stb_o <= 1'b1;
        end
      end
      // Printer: hand the word's characters over one per cycle.
      if (lp_emit != 3'd0) begin
        lpt_data_o <= lp_buf[34:28];
        lpt_stb_o <= 1'b1;
        lp_buf <= {lp_buf[27:0], 7'd0};
        lp_emit <= lp_emit - 3'd1;
      end
      // Printer completion (SIMH lpt_svc).
      if (evchk_i && lp_act && now_ev >= lp_due) begin
        lp_act <= 1'b0;
        if (!lpt_att_i) begin
          lp_st[8] <= 1'b1;
          if (lp_st[5:3] != 3'd0) begin lp_irq <= 1'b1; lp_lvl <= lp_st[5:3]; end
        end else begin
          if (lp_st[10]) begin
            lpt_clr_o <= 1'b1;
            lp_st[10] <= 1'b0;
            lp_st[8] <= 1'b0;
          end else begin
            lp_emit <= 3'd5;
          end
          lp_st[7] <= 1'b0;
          lp_st[6] <= 1'b1;
          if (lp_st[2:0] != 3'd0) begin lp_irq <= 1'b1; lp_lvl <= lp_st[2:0]; end
        end
      end

      // READ IN leaves the reader busy in binary mode with a read just
      // started, as SIMH's ptr_boot does.
      if (rdin_end_i) begin
        pr_st <= 6'o60;
        pr_tape <= tape_att_i;
        pr_irq <= 1'b0;
        pr_word <= 36'd0;
        pr_act <= 1'b1;
        pr_due <= now_q + 32'(PT_WAIT);
      end

      if (lpt) begin
        unique case (op_i)
          IOF_CONO: begin
            logic [10:0] n;
            logic        irq;
            logic [2:0]  lvl;
            n = {lp_st[10] | wdata_i[10], 2'b00, wdata_i[7:0]};
            if (wdata_i[10]) begin n[6] = 1'b0; n[7] = 1'b1; end
            irq = 1'b0; lvl = lp_lvl;
            if (!lpt_att_i) begin
              n[8] = 1'b1;
              if (n[5:3] != 3'd0) begin irq = 1'b1; lvl = n[5:3]; end
            end
            if (n[6] && n[2:0] != 3'd0) begin irq = 1'b1; lvl = n[2:0]; end
            lp_st <= n;
            lp_irq <= irq;
            lp_lvl <= lvl;
            if (wdata_i[10] && !lp_act) begin lp_act <= 1'b1; lp_due <= now_q + 32'(LP_WAIT); end
          end
          IOF_DATAO: begin
            if (lp_st[6]) begin
              lp_buf <= wdata_i[35:1];
              lp_st[6] <= 1'b0;
              lp_st[7] <= 1'b1;
              lp_irq <= 1'b0;
              if (!lp_act) begin lp_act <= 1'b1; lp_due <= now_ev + 32'(LP_WAIT); end
            end
          end
          default: ;
        endcase
      end

      if (ptp) begin
        unique case (op_i)
          IOF_CONO: begin
            pp_irq <= 1'b0;
            pp_st <= wdata_i[5:0];
            pp_notape <= !punch_att_i;
            if (wdata_i[4]) begin
              pp_chr <= 8'd0;
              if (!pp_act) begin pp_act <= 1'b1; pp_due <= now_q + 32'(PT_WAIT); end
            end
            if (wdata_i[3] && wdata_i[2:0] != 3'd0) begin pp_irq <= 1'b1; pp_lvl <= wdata_i[2:0]; end
          end
          IOF_DATAO: begin
            if (!pp_st[4]) begin
              pp_chr <= pp_st[5] ? {2'b10, wdata_i[5:0]} : wdata_i[7:0];
              pp_st[4] <= 1'b1;
              pp_st[3] <= 1'b0;
              pp_irq <= 1'b0;
              if (!pp_act) begin pp_act <= 1'b1; pp_due <= now_ev + 32'(PT_WAIT); end
            end
          end
          default: ;
        endcase
      end

      if (ptr) begin
        unique case (op_i)
          IOF_CONO: begin
            pr_irq <= 1'b0;
            pr_st <= wdata_i[5:0];
            if (tape_att_i) pr_tape <= 1'b1;
            if (wdata_i[4]) begin
              pr_word <= 36'd0;
              if (!pr_act) begin
                pr_act <= 1'b1; pr_due <= now_q + 32'(PT_WAIT);
                la_run <= tape_att_i; la_first <= 1'b1; la_pos <= pr_pos;
                a_eof <= 1'b0; b_eof <= 1'b0; b_left <= 3'd6; b_word <= 36'd0;
              end
            end
            if (wdata_i[3] && wdata_i[2:0] != 3'd0) begin pr_irq <= 1'b1; pr_lvl <= wdata_i[2:0]; end
          end
          IOF_DATAI: begin
            if (pr_st[3]) begin
              pr_st[3] <= 1'b0;
              pr_irq <= 1'b0;
              if (!pr_act) begin
                pr_act <= 1'b1; pr_due <= now_q + 32'(PT_WAIT);
                la_run <= tape_att_i; la_first <= 1'b1; la_pos <= pr_pos;
                a_eof <= 1'b0; b_eof <= 1'b0; b_left <= 3'd6; b_word <= 36'd0;
              end
            end
            pr_st[4] <= 1'b1;
          end
          default: ;
        endcase
      end

      // Output completion.
      if (evchk_i && tel_bsy && now_ev >= tel_due) begin
        if (tel_data != 7'd0) begin
          tty_data_o <= {1'b0, tel_data};
          tty_stb_o <= 1'b1;
        end
        tel_bsy <= 1'b0;
        tel_rdy <= 1'b1;
        cty_irq <= 1'b1;
      end
      // Keyboard: the host presents a character; it becomes ready when the
      // previous one has been read.
      if (kbd_valid_i && !key_rdy && !kbd_pop_o) begin
        key_data <= kbd_data_i;
        key_rdy <= 1'b1;
        cty_irq <= 1'b1;
        kbd_pop_o <= 1'b1;
      end

      if (cty) begin
        unique case (op_i)
          IOF_CONO: begin
            logic tr, tb, kr, kb;
            cty_pia <= wdata_i[2:0];
            tr = tel_rdy & ~wdata_i[7];
            tb = tel_bsy & ~wdata_i[8];
            kr = key_rdy & ~wdata_i[9];
            kb = key_bsy & ~wdata_i[10];
            tr = tr | wdata_i[3];
            tb = tb | wdata_i[4];
            kr = kr | wdata_i[5];
            kb = kb | wdata_i[6];
            key_tst <= key_tst | wdata_i[11];
            tel_rdy <= tr; tel_bsy <= tb; key_rdy <= kr; key_bsy <= kb;
            cty_irq <= tr | kr;
          end
          IOF_DATAI: begin
            key_rdy <= 1'b0;
            if (!tel_rdy) cty_irq <= 1'b0;
          end
          IOF_DATAO: begin
            tel_data <= wdata_i[6:0];
            tel_rdy <= 1'b0;
            tel_bsy <= 1'b1;
            if (!key_rdy) cty_irq <= 1'b0;
            tel_due <= now_ev + (tty_fast_i ? 32'd100 : 32'(CTY_WAIT));
          end
          default: ;
        endcase
      end
    end
  end

endmodule

`endif
