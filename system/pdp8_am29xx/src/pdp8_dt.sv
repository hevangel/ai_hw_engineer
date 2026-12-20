// TC08 DECtape control (devices 076, 077) with one TU56 transport (unit 0).
//
//   076: DTRA 6761 (AC |= status A), DTCA 6762 (clear A), DTXA 6764
//        (A ^= AC, clear the error/DECtape flags unless AC<10>/<11>, AC = 0)
//   077: DTSF 6771 (skip on error or DECtape flag), DTRB 6772 (AC |= status B),
//        DTLB 6774 (memory field into B, AC = 0)
//
// Behaviour follows SIMH PDP8/pdp8_dt.c: status registers A/B, the motion
// states (stop, accelerate, at speed, decelerate) with SIMH's position
// equations, search/read/write/read-all/write-all at line resolution, the
// three-cycle data break through the word count (7754) and current address
// (7755) in core, header/trailer words with the checksum, and the
// complement-obverse transform for reverse motion. Tape image: 12b format,
// 1474 blocks x 129 words, on a host media port.
//
// Time is counted in instructions, the SIMH time base (one tick per
// instruction fetch). A due tape event is processed at the instruction
// boundary: hold_o keeps the processor in its boundary loop while the
// engine runs its memory and media cycles, so, as in SIMH, the event's
// effects land before the next interrupt test and fetch.
//
// Not modelled: units 1-7 (they read as unattached and give a select error,
// as SIMH does when only DT0 is attached), deselecting a moving unit and
// running off the reel (SIMH "off reel"), write lock, the 18b/16b formats,
// memory fields above 0 (a transfer outside field 0 is dropped, as SIMH's
// MEM_ADDR_OK does in a 4K machine), CAF.
`timescale 1ns/1ps
module pdp8_dt (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [11:0] ir_i,
    input  logic [1:0]  iot_ph_i,
    input  logic [11:0] y_i,
    output logic [11:0] iot_data_o,
    output logic        iot_data_we_o,
    output logic        iot_clr_ac_o,
    output logic        iot_skip_o,
    output logic        int_req_o,
    input  logic        inst_i,          // one pulse per instruction fetch
    input  logic        bnd_i,           // processor is at its boundary test
    output logic        hold_o,          // keep the processor at the boundary
    input  logic        att_i,           // unit 0 attached
    // data break to core memory
    output logic        dma_we_o,
    output logic [11:0] dma_waddr_o,
    output logic [11:0] dma_wdata_o,
    output logic        dma_re_o,
    output logic [11:0] dma_raddr_o,
    input  logic [11:0] dma_rdata_i,
    // tape medium (word-addressed, 12-bit words)
    output logic [17:0] media_addr_o,
    input  logic [11:0] media_rdata_i,
    output logic [11:0] media_wdata_o,
    output logic        media_we_o
);
  // ---- constants (SIMH pdp8_dt.c, 12b format)
  localparam int LTIME = 12, DCTIME = 40000, ACCTIME = DCTIME - (DCTIME >> 2);
  localparam int WSIZE = 4, BSIZE = 129, TSIZE = 1474, HTLIN = 30;
  localparam int EZLIN = 8192 * 6, LPERB = HTLIN + BSIZE * WSIZE + HTLIN;
  localparam int FWDEZ = EZLIN + LPERB * TSIZE;
  localparam int BLKLN = 6;
  localparam logic [11:0] A_UNIT = 12'o7000, A_FWDRV = 12'o0400, A_STSTP = 12'o0200;
  localparam logic [11:0] A_MODE = 12'o0100, A_ENB = 12'o0004, A_CERF = 12'o0002;
  localparam logic [11:0] A_CDTF = 12'o0001, A_RW = 12'o7774;
  localparam logic [11:0] B_ERF = 12'o4000, B_MRK = 12'o2000, B_END = 12'o1000;
  localparam logic [11:0] B_SEL = 12'o0400, B_PAR = 12'o0200, B_TIM = 12'o0100;
  localparam logic [11:0] B_MEX = 12'o0070, B_DTF = 12'o0001;
  localparam logic [11:0] B_ALLERR = B_ERF | B_MRK | B_END | B_SEL | B_PAR | B_TIM;
  localparam int S_STOP = 0, S_DECF = 2, S_ACCF = 4, S_ATSF = 6;
  localparam int F_MOVE = 0, F_SRCH = 1, F_READ = 2, F_RALL = 3, F_WRIT = 4, F_WALL = 5, F_WMRK = 6;
  localparam logic [1:0] O_WCO = 2'd1, O_SOB = 2'd2;
  localparam logic [11:0] WC_ADDR = 12'o7754, CA_ADDR = 12'o7755;

  // ---- architectural state
  logic [11:0] dtsa_q, dtsb_q;
  logic [17:0] state_q;
  logic [1:0]  sub_q;
  logic signed [31:0] pos_q;
  logic [31:0] lastt_q, now_q, evt_q;
  logic        act_q;
  logic [11:0] data_q;
  logic        skip_q;

  // ---- event engine
  typedef enum logic [3:0] {
    E_IDLE, E_RWC, E_RCA, E_RCAX, E_SVC, E_CSUM, E_WWC, E_WCA, E_MEDRD, E_MEMRD, E_MEMRDX,
    E_MEMWR, E_MEDWR
  } estate_t;
  estate_t es;
  logic [11:0] wc_q, ca_q;            // core copies of 7754/7755
  logic        st_q;                  // the event stores a word into core
  logic        wr_q;                  // the event writes a word to tape
  logic        med_src_q;             // store source: tape word (else dat_q)
  logic        mem_src_q;             // tape write source: core word (else dat_q)
  logic        rev_q;                 // complement-obverse the transferred word
  logic [1:0]  cs_use_q;              // 0 none, 1 csum<<6, 2 comobv(csum)<<6
  logic [11:0] ma_q, dat_q;
  logic [17:0] ba_q, cs_base_q;
  logic [7:0]  cs_i_q;
  logic [5:0]  cs_q;
  logic        ma_ok_q;

  wire [5:0] dev = ir_i[8:3];
  wire [2:0] pulse = ir_i[2:0];
  wire sel76 = (dev == 6'o76), sel77 = (dev == 6'o77);
  wire due = act_q && (now_q >= evt_q);

  assign hold_o = (es != E_IDLE) || due;
  assign int_req_o = ((dtsa_q & A_ENB) != 0) && ((dtsb_q & (B_ERF | B_DTF)) != 0);
  assign iot_skip_o = (iot_ph_i == 2'd2) && sel77 && skip_q;
  assign iot_data_o = data_q;
  assign iot_data_we_o = (iot_ph_i == 2'd2) &&
                         ((sel76 && pulse[0] && !pulse[2]) || (sel77 && pulse[1] && !pulse[2]));
  assign iot_clr_ac_o = (iot_ph_i == 2'd1) && (sel76 || sel77) && pulse[2];

  assign dma_re_o    = (es == E_RWC) || (es == E_RCA) || (es == E_MEMRD);
  assign dma_raddr_o = (es == E_RWC) ? WC_ADDR : (es == E_RCA) ? CA_ADDR : ma_q;
  assign dma_we_o    = (es == E_WWC) || (es == E_WCA) || (es == E_MEMWR);
  assign dma_waddr_o = (es == E_WWC) ? WC_ADDR : (es == E_WCA) ? CA_ADDR : ma_q;
  assign dma_wdata_o = (es == E_WWC) ? wc_q : (es == E_WCA) ? ca_q : dat_q;
  assign media_addr_o = (es == E_CSUM) ? cs_base_q + 18'(cs_i_q) : ba_q;
  assign media_wdata_o = dat_q;
  assign media_we_o  = (es == E_MEDWR);

  function automatic logic [11:0] comobv(input logic [11:0] d);
    logic [11:0] x;
    x = d ^ 12'o7777;
    comobv = {x[2:0], x[5:3], x[8:6], x[11:9]};
  endfunction
  function automatic integer lin2bl(input integer p);
    lin2bl = (p - EZLIN) / LPERB;
  endfunction
  function automatic integer lin2of(input integer p);
    lin2of = (p - EZLIN) % LPERB;
  endfunction
  function automatic integer lin2wd(input integer p);
    lin2wd = (lin2of(p) - HTLIN) / WSIZE;
  endfunction
  function automatic integer blk2ln(input integer b);
    blk2ln = b * LPERB + EZLIN;
  endfunction
  function automatic integer iabs(input integer v);
    iabs = v < 0 ? -v : v;
  endfunction

  // The engine works on blocking temporaries copied from the registers at
  // the top of the cycle (the SIMH globals); the waiver is local.
  /* verilator lint_off BLKSEQ */
  logic [11:0] w_sa, w_sb, w_wc, w_ca, w_ma, w_dat;
  logic [17:0] w_st, w_ba;
  logic [1:0]  w_sub, w_csu;
  logic signed [31:0] w_pos;
  logic [31:0] w_lastt, w_evt, w_t;
  logic        w_act, w_st_m, w_wr_m, w_med, w_mem, w_rev;

  task automatic activate(input integer delay);
    if (!w_act) begin w_act = 1'b1; w_evt = w_t + 32'(delay); end
  endtask
  task automatic cancel();
    w_act = 1'b0;
  endtask

  task automatic setpos();
    logic [31:0] ut, ulin;
    integer mot, d;
    ut = w_t - w_lastt;
    if (ut != 0) begin
      w_lastt = w_t;
      mot = 32'(w_st[5:3]);
      d = 0;
      case (mot & ~1)
        S_DECF: begin
          ulin = ut / LTIME;
          d = 32'(((ulin * 32'(DCTIME / LTIME) * 2) - (ulin * ulin)) / 32'(2 * (DCTIME / LTIME)));
        end
        S_ACCF: begin
          ulin = ut / LTIME;
          d = 32'((ulin * ulin) / 32'(2 * (ACCTIME / LTIME)));
        end
        S_ATSF: d = 32'(ut / LTIME);
        default: d = 0;
      endcase
      if (mot[0]) w_pos = w_pos - d; else w_pos = w_pos + d;
    end
  endtask

  // dt_seterr; `ours` is false for an unattached unit, whose state is stop.
  task automatic seterr(input logic [11:0] e, input logic ours);
    integer mot;
    w_sa = w_sa & ~A_STSTP;
    w_sb = w_sb | B_ERF | e;
    if (ours) begin
      mot = 32'(w_st[5:3]);
      if (mot >= S_ACCF) begin
        cancel();
        setpos();
        activate(DCTIME);
        w_st = 18'((S_DECF | (mot & 1)) << 3);
      end else begin
        w_st = 18'(mot << 3);
      end
    end
  endtask

  task automatic schedez(input logic dir);
    integer newpos;
    newpos = dir ? EZLIN - WSIZE : FWDEZ + WSIZE;
    activate(iabs(newpos - w_pos) * LTIME);
  endtask

  task automatic newfnc(input logic [17:0] newsta);
    logic signed [31:0] oldpos;
    integer fnc, blk, newpos, relpos;
    logic dir, qrez, qfez, ok;
    oldpos = w_pos;
    setpos();
    w_st = newsta;
    fnc = 32'(w_st[2:0]);
    dir = w_st[3];
    if (oldpos == w_pos) w_pos = dir ? w_pos - 1 : w_pos + 1;
    blk = lin2bl(w_pos);
    qrez = w_pos < EZLIN;
    qfez = w_pos >= FWDEZ;
    if (dir ? qrez : qfez) begin
      seterr(B_END, 1'b1);
    end else begin
      cancel();
      w_sub = O_SOB;
      ok = 1'b1;
      newpos = 0;
      if (fnc == F_MOVE) begin
        schedez(dir);
        ok = 1'b0;
      end else if (fnc == F_SRCH) begin
        if (dir) newpos = blk2ln(qfez ? TSIZE : blk) - BLKLN - WSIZE;
        else     newpos = blk2ln(qrez ? 0 : blk + 1) + BLKLN + (WSIZE - 1);
      end else if (fnc == F_WRIT || fnc == F_READ || fnc == F_RALL || fnc == F_WALL) begin
        if (qrez || qfez) begin
          newpos = dir ? FWDEZ - HTLIN - WSIZE : EZLIN + HTLIN + (WSIZE - 1);
        end else begin
          relpos = lin2of(w_pos);
          if (relpos >= HTLIN && relpos < LPERB - HTLIN) begin
            seterr(B_SEL, 1'b1);
            ok = 1'b0;
          end else if (dir) begin
            newpos = blk2ln(relpos >= LPERB - HTLIN ? blk + 1 : blk) - HTLIN - WSIZE;
          end else begin
            newpos = blk2ln(relpos < HTLIN ? blk : blk + 1) + HTLIN + (WSIZE - 1);
          end
        end
      end else begin
        seterr(B_SEL, 1'b1);
        ok = 1'b0;
      end
      if (ok) activate(iabs(newpos - w_pos) * LTIME);
    end
  endtask

  task automatic newsa();
    integer prev_mot, prev_dir, new_dir, new_fnc;
    logic prev_mving, new_mving;
    prev_mot = 32'(w_st[5:3]);
    prev_mving = prev_mot != S_STOP;
    prev_dir = prev_mot & 1;
    new_mving = (w_sa & A_STSTP) != 0;
    new_dir = 32'((w_sa & A_FWDRV) != 0);
    new_fnc = 32'(w_sa[5:3]);
    if (!prev_mving && !new_mving) begin
      // stop to stop
    end else if (new_mving && !prev_mving) begin
      setpos();
      cancel();
      activate(ACCTIME);
      w_st = 18'((S_ACCF | new_dir) << 3) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
    end else if (prev_mving && !new_mving) begin
      if ((prev_mot & ~1) != S_DECF) begin
        setpos();
        cancel();
        activate(DCTIME);
      end
      w_st = 18'((S_DECF | prev_dir) << 3);
    end else if (prev_dir != new_dir) begin
      if ((prev_mot & ~1) != S_DECF) begin
        setpos();
        cancel();
        activate(DCTIME);
      end
      w_st = 18'((S_DECF | prev_dir) << 3) | 18'(((S_ACCF | new_dir) << 3) << 6) |
             18'((((S_ATSF | new_dir) << 3) | new_fnc) << 12);
    end else if (prev_mot < S_ACCF) begin
      setpos();
      cancel();
      activate(ACCTIME);
      w_st = 18'((S_ACCF | new_dir) << 3) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
    end else if (prev_mot < S_ATSF) begin
      w_st = (w_st & 18'o77) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
    end else begin
      newfnc(18'(((S_ATSF | new_dir) << 3) | new_fnc));
    end
  endtask

  // Header/trailer word for read-all (dt_gethdr). A checksum word returns 0
  // here and sets w_csu; the engine then computes the checksum and stores it.
  task automatic gethdr(input integer blk, input integer relpos_in, input logic dir);
    integer relpos;
    relpos = relpos_in;
    if (relpos >= HTLIN) relpos = relpos - WSIZE * BSIZE;
    w_dat = 12'd0;
    if (dir) begin
      case (relpos / WSIZE)
        6:  w_dat = 12'o0077;
        2:  w_dat = comobv(12'((blk & 'o77) << 6));
        1:  w_dat = comobv(12'(blk >> 6));
        12: w_dat = 12'(blk >> 6);
        11: w_dat = 12'((blk & 'o77) << 6);
        7:  w_csu = 2'd2;
        default: w_dat = 12'o7777;
      endcase
    end else begin
      case (relpos / WSIZE)
        8:  w_csu = 2'd1;
        12: w_dat = comobv(12'((blk & 'o77) << 6));
        13: w_dat = comobv(12'(blk >> 6));
        2:  w_dat = 12'(blk >> 6);
        3:  w_dat = 12'((blk & 'o77) << 6);
        7:  w_dat = 12'o0077;
        default: w_dat = 12'd0;
      endcase
    end
  endtask

  // dt_svc with WC/CA from core in w_wc/w_ca. The core and tape transfers it
  // asks for are left in w_st_m (store w_dat or the tape word at w_ma) and
  // w_wr_m (write w_dat or the core word at w_ma to tape word w_ba).
  task automatic svc();
    integer mot, fnc, blk, wrd, relpos;
    logic dir;
    mot = 32'(w_st[5:3]);
    dir = w_st[3];
    fnc = 32'(w_st[2:0]);
    if ((mot & ~1) == S_DECF) begin
      setpos();
      w_st = w_st >> 6;
      if (w_st != 0) activate(ACCTIME);
    end else if ((mot & ~1) == S_ACCF) begin
      newfnc(w_st >> 6);
    end else if ((mot & ~1) == S_ATSF) begin
      setpos();
      if (w_pos < EZLIN || w_pos >= FWDEZ) begin
        seterr(B_END, 1'b1);
      end else begin
        blk = lin2bl(w_pos);
        w_ba = 18'(blk * BSIZE);
        case (fnc)
          F_MOVE: seterr(B_END, 1'b1);
          F_SRCH: begin
            if ((w_sb & B_DTF) != 0) seterr(B_TIM, 1'b1);
            else begin
              activate(LPERB * LTIME);
              w_wc = w_wc + 12'd1;
              w_ma = w_ca;
              if ((w_sa & A_MODE) == 0 || w_wc == 12'd0) w_sb = w_sb | B_DTF;
              w_dat = 12'(blk);
              w_st_m = 1'b1;
            end
          end
          F_READ: begin
            wrd = lin2wd(w_pos);
            if (w_sub == O_SOB && (w_sb & B_DTF) != 0) begin
              seterr(B_TIM, 1'b1);
            end else if (w_sub == (O_WCO | O_SOB)) begin
              if (wrd == (dir ? 0 : BSIZE)) seterr(B_TIM, 1'b1);
              else activate(WSIZE * LTIME);
            end else begin
              if (w_sub != O_WCO) begin                    // SOB or normal read
                w_sub = 2'd0;
                w_wc = w_wc + 12'd1;
                w_ca = w_ca + 12'd1;
                if (w_wc == 12'd0) w_sub = O_WCO;
                w_ma = w_ca;
                w_ba = 18'(blk * BSIZE + wrd);
                w_med = 1'b1;
                w_rev = dir;
                w_st_m = 1'b1;
              end
              if (wrd != (dir ? 0 : BSIZE - 1)) activate(WSIZE * LTIME);
              else begin
                w_sub = w_sub | O_SOB;
                activate((2 * HTLIN + WSIZE) * LTIME);
                if ((w_sa & A_MODE) == 0 || w_sub == (O_WCO | O_SOB)) w_sb = w_sb | B_DTF;
              end
            end
          end
          F_WRIT: begin
            wrd = lin2wd(w_pos);
            if (w_sub == O_SOB && (w_sb & B_DTF) != 0) begin
              seterr(B_TIM, 1'b1);
            end else if (w_sub == (O_WCO | O_SOB)) begin
              schedez(dir);
            end else begin
              if (w_sub != O_WCO) begin
                w_sub = 2'd0;
                w_wc = w_wc + 12'd1;
                w_ca = w_ca + 12'd1;
              end
              w_ma = w_ca;
              w_ba = 18'(blk * BSIZE + wrd);
              w_wr_m = 1'b1;
              w_mem = (w_sub == 2'd0);                    // else write zero
              w_dat = 12'd0;
              w_rev = dir;
              if (w_wc == 12'd0) w_sub = O_WCO;
              if (wrd != (dir ? 0 : BSIZE - 1)) activate(WSIZE * LTIME);
              else begin
                w_sub = w_sub | O_SOB;
                activate((2 * HTLIN + WSIZE) * LTIME);
                if ((w_sa & A_MODE) == 0 || w_wc == 12'd0) w_sb = w_sb | B_DTF;
              end
            end
          end
          F_RALL: begin
            if (w_sub == 2'd0 || w_sub == O_SOB) begin
              if ((w_sb & B_DTF) != 0) seterr(B_TIM, 1'b1);
              else begin
                relpos = lin2of(w_pos);
                w_wc = w_wc + 12'd1;
                w_ca = w_ca + 12'd1;
                if (w_wc == 12'd0) w_sub = O_WCO;
                w_ma = w_ca;
                if (relpos >= HTLIN && relpos < LPERB - HTLIN) begin
                  w_ba = 18'(blk * BSIZE + lin2wd(w_pos));
                  w_med = 1'b1;
                  w_rev = dir;
                end else begin
                  gethdr(blk, relpos, dir);
                end
                w_st_m = 1'b1;
                activate(WSIZE * LTIME);
                if ((w_sa & A_MODE) == 0 || w_sub == O_WCO) w_sb = w_sb | B_DTF;
              end
            end else begin
              schedez(dir);
            end
          end
          F_WALL: begin
            if (w_sub == 2'd0 || w_sub == O_SOB) begin
              if ((w_sb & B_DTF) != 0) seterr(B_TIM, 1'b1);
              else begin
                relpos = lin2of(w_pos);
                w_wc = w_wc + 12'd1;
                w_ca = w_ca + 12'd1;
                w_ma = w_ca;
                if (relpos >= HTLIN && relpos < LPERB - HTLIN) begin
                  w_ba = 18'(blk * BSIZE + lin2wd(w_pos));
                  w_wr_m = 1'b1;
                  w_mem = 1'b1;
                  w_rev = dir;
                end
                activate(WSIZE * LTIME);
                if (w_wc == 12'd0) w_sub = O_WCO;
                if ((w_sa & A_MODE) == 0 || w_wc == 12'd0) w_sb = w_sb | B_DTF;
              end
            end else begin
              schedez(dir);
            end
          end
          default: seterr(B_SEL, 1'b1);
        endcase
      end
    end else begin
      seterr(B_SEL, 1'b1);
    end
  endtask

  // ---------------------------------------------------------------- engine
  // Clocked on the falling edge like the other PDP-8 devices: the strobe
  // cycle's Y bus still carries the accumulator there, and the core's DMA
  // read (also on the falling edge) is captured one state after it is asked.
  always_ff @(negedge clk_i or negedge rst_n_i) begin
    logic [11:0] ac, old_sa;
    logic ours;
    if (!rst_n_i) begin
      dtsa_q <= '0; dtsb_q <= '0; state_q <= '0; sub_q <= '0;
      pos_q <= 32'(EZLIN); lastt_q <= '0; now_q <= '0; evt_q <= '0; act_q <= 1'b0;  // pos: SIMH attach, beyond the leader
      data_q <= '0; skip_q <= 1'b0; es <= E_IDLE;
      wc_q <= '0; ca_q <= '0; st_q <= 1'b0; wr_q <= 1'b0; med_src_q <= 1'b0;
      mem_src_q <= 1'b0; rev_q <= 1'b0; cs_use_q <= '0; ma_q <= '0; dat_q <= '0;
      ba_q <= '0; cs_base_q <= '0; cs_i_q <= '0; cs_q <= '0; ma_ok_q <= 1'b0;
    end else begin
      if (inst_i) now_q <= now_q + 32'd1;

      // ---- IOTs (dt76 / dt77), on the strobe phase with AC on y_i
      if (iot_ph_i == 2'd1 && (sel76 || sel77)) begin
        w_sa = dtsa_q; w_sb = dtsb_q; w_st = state_q; w_pos = pos_q; w_sub = sub_q;
        w_lastt = lastt_q; w_evt = evt_q; w_act = act_q; w_t = now_q;
        ac = y_i;
        if (sel76) begin
          old_sa = w_sa;
          if (pulse[0]) ac = ac | w_sa;                     // DTRA
          data_q <= old_sa;
          if (pulse[1] || pulse[2]) begin
            if (pulse[1]) w_sa = 12'd0;                     // DTCA
            if (pulse[2]) begin                             // DTXA
              if ((ac & A_CERF) == 0) w_sb = w_sb & ~B_ALLERR;
              if ((ac & A_CDTF) == 0) w_sb = w_sb & ~B_DTF;
              w_sa = w_sa ^ (ac & A_RW);
            end
            ours = ((w_sa & A_UNIT) == 12'd0) && att_i;
            if (32'(w_sa[5:3]) >= F_WMRK) seterr(B_SEL, ours);
            else if (!ours) seterr(B_SEL, 1'b0);
            else newsa();
          end
        end else begin
          skip_q <= pulse[0] && ((w_sb & (B_ERF | B_DTF)) != 0);   // DTSF
          if (pulse[1]) ac = ac | w_sb;                     // DTRB
          data_q <= w_sb;
          if (pulse[2]) w_sb = (w_sb & ~B_MEX) | (ac & B_MEX);     // DTLB
        end
        dtsa_q <= w_sa; dtsb_q <= w_sb; state_q <= w_st; pos_q <= w_pos; sub_q <= w_sub;
        lastt_q <= w_lastt; evt_q <= w_evt; act_q <= w_act;
      end

      // ---- tape event at the instruction boundary
      case (es)
        E_IDLE: if (due && bnd_i) es <= E_RWC;
        E_RWC: es <= E_RCA;
        E_RCA: begin wc_q <= dma_rdata_i; es <= E_RCAX; end
        E_RCAX: begin ca_q <= dma_rdata_i; es <= E_SVC; end
        E_SVC: begin
          w_sa = dtsa_q; w_sb = dtsb_q; w_st = state_q; w_pos = pos_q; w_sub = sub_q;
          w_lastt = lastt_q; w_evt = evt_q; w_t = now_q;
          w_act = 1'b0;                                     // event consumed
          w_wc = wc_q; w_ca = ca_q; w_ma = ma_q; w_ba = ba_q; w_dat = 12'd0;
          w_st_m = 1'b0; w_wr_m = 1'b0; w_med = 1'b0; w_mem = 1'b0; w_rev = 1'b0;
          w_csu = 2'd0;
          svc();
          dtsa_q <= w_sa; dtsb_q <= w_sb; state_q <= w_st; pos_q <= w_pos; sub_q <= w_sub;
          lastt_q <= w_lastt; evt_q <= w_evt; act_q <= w_act;
          wc_q <= w_wc; ca_q <= w_ca; ma_q <= w_ma; ba_q <= w_ba; dat_q <= w_dat;
          st_q <= w_st_m; wr_q <= w_wr_m; med_src_q <= w_med; mem_src_q <= w_mem;
          rev_q <= w_rev; cs_use_q <= w_csu;
          ma_ok_q <= (w_sb & B_MEX) == 0;
          cs_base_q <= 18'(lin2bl(w_pos) * BSIZE);
          cs_i_q <= '0; cs_q <= 6'o77;
          es <= (w_csu != 2'd0) ? E_CSUM : E_WWC;
        end
        E_CSUM: begin                                       // dt_csum
          if (cs_i_q == 8'(BSIZE)) begin
            // reverse: comobv(csum) << 6, of which the 12-bit word keeps 077 << 6
            dat_q <= (cs_use_q == 2'd1) ? {cs_q, 6'd0} : 12'o7700;
            es <= E_WWC;
          end else begin
            cs_q <= cs_q ^ ~media_rdata_i[11:6] ^ ~media_rdata_i[5:0];
            cs_i_q <= cs_i_q + 8'd1;
          end
        end
        E_WWC: es <= E_WCA;
        E_WCA: es <= (st_q && med_src_q) ? E_MEDRD : (wr_q && mem_src_q) ? E_MEMRD :
                     (st_q && ma_ok_q) ? E_MEMWR : wr_q ? E_MEDWR : E_IDLE;
        E_MEDRD: begin
          dat_q <= rev_q ? comobv(media_rdata_i) : media_rdata_i;
          es <= ma_ok_q ? E_MEMWR : E_IDLE;
        end
        E_MEMRD: es <= E_MEMRDX;
        E_MEMRDX: begin
          dat_q <= rev_q ? comobv(ma_ok_q ? dma_rdata_i : 12'd0) : (ma_ok_q ? dma_rdata_i : 12'd0);
          es <= E_MEDWR;
        end
        E_MEMWR: es <= E_IDLE;
        E_MEDWR: es <= E_IDLE;
        default: es <= E_IDLE;
      endcase
      // A tape write of zero (write after word-count overflow) still takes
      // the complement-obverse in reverse, as SIMH does.
      if (es == E_WCA && wr_q && !mem_src_q && rev_q) dat_q <= comobv(dat_q);
    end
  end
  /* verilator lint_on BLKSEQ */
endmodule
