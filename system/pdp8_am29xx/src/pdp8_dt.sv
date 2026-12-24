// TC08 DECtape control (devices 076, 077) with eight TU56 transports.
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
// Units 0-7 each have their own motion state, position and pending event,
// as SIMH's units: a deselected unit keeps moving, and one deselected at
// speed runs off the reel (SIMH's DTS_OFR function), after which it reads as
// unattached; any unit driven past either end of the tape is detached the
// same way (dt_setpos). A write or write-all on a write-locked unit gives a
// select error. ASSUMPTION (A13): when two units' events fall due at the
// same boundary, the lower-numbered unit is served first (SIMH serves them
// in the order they were scheduled).
//
// CAF (dt_reset while running) clears status A and B and decelerates every
// unit that is accelerating or at speed; a unit already past the end of the
// tape is detached instead. The engine sweeps units 0-7 one per clock with
// the time of the CAF, holding the processor at its boundary meanwhile.
//
// Not modelled: the 18b/16b formats, memory fields above 0 (a transfer
// outside field 0 is dropped, as SIMH's MEM_ADDR_OK does in a 4K machine).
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
    input  logic [7:0]  att_i,           // units attached (by the host)
    input  logic [7:0]  wlk_i,           // units write-locked
    // data break to core memory
    output logic        dma_we_o,
    output logic [11:0] dma_waddr_o,
    output logic [11:0] dma_wdata_o,
    output logic        dma_re_o,
    output logic [11:0] dma_raddr_o,
    input  logic [11:0] dma_rdata_i,
    // tape medium (word-addressed, 12-bit words)
    output logic [20:0] media_addr_o,    // unit * 190146 + word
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
  logic [17:0] st_a [8];               // per-unit motion state (SIMH STATE)
  logic [1:0]  sub_q;
  logic signed [31:0] pos_a [8];       // per-unit position in lines
  logic [31:0] lastt_a [8], evt_a [8];
  logic [31:0] now_q;
  logic [7:0]  act_a;                  // per-unit event pending
  logic [7:0]  offr_q;                 // detached by running off the reel
  logic [2:0]  cur_q;                  // unit of the event in progress
  logic [11:0] data_q;
  logic        skip_q;

  // ---- event engine
  typedef enum logic [3:0] {
    E_IDLE, E_RWC, E_RCA, E_RCAX, E_SVC, E_CSUM, E_WWC, E_WCA, E_MEDRD, E_MEMRD, E_MEMRDX,
    E_MEMWR, E_MEDWR, E_CAF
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
  wire caf = (iot_ph_i == 2'd1) && (dev == 6'o00) && (pulse == 3'o7);
  logic        caf_pend_q;
  logic [31:0] caf_t_q;
  logic [7:0] due_v;
  logic [2:0] due_u;
  always_comb begin
    due_u = 3'd0;
    for (int k = 7; k >= 0; k--) begin
      due_v[k] = act_a[k] && (now_q >= evt_a[k]);
      if (due_v[k]) due_u = 3'(k);
    end
  end
  wire due = |due_v;

  assign hold_o = (es != E_IDLE) || due || caf_pend_q;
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
  assign media_addr_o = 21'(cur_q) * 21'(TSIZE * BSIZE) +
                        ((es == E_CSUM) ? 21'(cs_base_q) + 21'(cs_i_q) : 21'(ba_q));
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

  // dt_setpos distance (pdp8_dt_dist): lines moved since the unit's last update. Only the
  // first setpos after a unit is loaded sees a nonzero interval (it then sets
  // lastt to now), and the motion state is unchanged until that call, so the
  // distance is computed once per loaded unit (old and new unit of an IOT,
  // the unit of a tape event) rather than at every setpos call site.
  wire [2:0]  u_old = dtsa_q[11:9];
  wire [2:0]  ac_iot = y_i[11:9] | (pulse[0] ? dtsa_q[11:9] : 3'd0);
  wire [2:0]  u_new = (pulse[1] ? 3'd0 : dtsa_q[11:9]) ^ (pulse[2] ? ac_iot : 3'd0);
  logic [31:0] dist_old;
  pdp8_dt_dist u_dist_old (.mot_i(st_a[u_old][5:3]), .ut_i(now_q - lastt_a[u_old]), .dist_o(dist_old));
  logic [31:0] dist_new;
  pdp8_dt_dist u_dist_new (.mot_i(st_a[u_new][5:3]), .ut_i(now_q - lastt_a[u_new]), .dist_o(dist_new));
  wire [31:0] t_cur = (es == E_CAF) ? caf_t_q : now_q;
  logic [31:0] dist_cur;
  pdp8_dt_dist u_dist_cur (.mot_i(st_a[cur_q][5:3]), .ut_i(t_cur - lastt_a[cur_q]), .dist_o(dist_cur));

  // The engine works on blocking temporaries copied from the registers at
  // the top of the cycle (the SIMH globals); the waiver is local.
  /* verilator lint_off BLKSEQ */
  logic [11:0] w_sa, w_sb, w_wc, w_ca, w_ma, w_dat;
  logic [17:0] w_st, w_ba;
  logic [1:0]  w_sub, w_csu;
  logic signed [31:0] w_pos;
  logic [31:0] w_lastt, w_evt, w_t;
  logic        w_act, w_st_m, w_wr_m, w_med, w_mem, w_rev;
  // the unit being worked on, the attached units and the off-reel result
  integer      w_u;
  logic [7:0]  w_att;
  logic        w_offr;
  integer      w_dist;
  // copies of the per-unit registers
  logic [17:0] c_st [8];
  logic signed [31:0] c_pos [8];
  logic [31:0] c_lastt [8], c_evt [8];
  logic [7:0]  c_act;

  task automatic cp_in();
    for (int k = 0; k < 8; k++) begin
      c_st[k] = st_a[k]; c_pos[k] = pos_a[k]; c_lastt[k] = lastt_a[k]; c_evt[k] = evt_a[k];
    end
    c_act = act_a;
    w_att = att_i & ~offr_q;
  endtask
  task automatic ld(input integer u, input integer dd);
    w_u = u; w_dist = dd;
    w_st = c_st[u]; w_pos = c_pos[u]; w_lastt = c_lastt[u]; w_evt = c_evt[u]; w_act = c_act[u];
  endtask
  task automatic sv();
    c_st[w_u] = w_st; c_pos[w_u] = w_pos; c_lastt[w_u] = w_lastt; c_evt[w_u] = w_evt;
    c_act[w_u] = w_act;
  endtask

  task automatic activate(input integer delay);
    if (!w_act) begin w_act = 1'b1; w_evt = w_t + 32'(delay); end
  endtask
  task automatic cancel();
    w_act = 1'b0;
  endtask

  task automatic setpos();
    logic [31:0] ut;
    integer d;
    w_offr = 1'b0;
    ut = w_t - w_lastt;
    if (ut != 0) begin
      w_lastt = w_t;
      d = w_dist;                                       // movdist() at ld()
      if (w_st[3]) w_pos = w_pos - d; else w_pos = w_pos + d;
      if (w_pos < 0 || w_pos > FWDEZ + EZLIN) begin   // off the reel: detach
        w_att[w_u] = 1'b0;
        w_st = '0; w_pos = 0;
        if (w_u == 32'(w_sa[11:9])) begin              // selected: select error
          w_sa = w_sa & ~A_STSTP;
          w_sb = w_sb | B_ERF | B_SEL;
        end
        w_offr = 1'b1;
      end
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
        if (!w_offr) begin
          activate(DCTIME);
          w_st = 18'((S_DECF | (mot & 1)) << 3);
        end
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
    if (!w_offr) begin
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
      end else if (fnc == 7) begin                       // off reel
        newpos = dir ? -1000 : FWDEZ + EZLIN + 1000;
      end else begin
        seterr(B_SEL, 1'b1);
        ok = 1'b0;
      end
      if (ok) activate(iabs(newpos - w_pos) * LTIME);
    end
    end
  endtask

  task automatic newsa();
    integer prev_mot, prev_dir, new_dir, new_fnc;
    logic prev_mving, new_mving;
    w_offr = 1'b0;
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
      if (!w_offr) begin cancel(); activate(ACCTIME); end
      if (!w_offr) w_st = 18'((S_ACCF | new_dir) << 3) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
    end else if (prev_mving && !new_mving) begin
      if ((prev_mot & ~1) != S_DECF) begin
        setpos();
        if (!w_offr) begin cancel(); activate(DCTIME); end
      end
      if (!w_offr) w_st = 18'((S_DECF | prev_dir) << 3);
    end else if (prev_dir != new_dir) begin
      if ((prev_mot & ~1) != S_DECF) begin
        setpos();
        if (!w_offr) begin cancel(); activate(DCTIME); end
      end
      if (!w_offr) w_st = 18'((S_DECF | prev_dir) << 3) | 18'(((S_ACCF | new_dir) << 3) << 6) |
             18'((((S_ATSF | new_dir) << 3) | new_fnc) << 12);
    end else if (prev_mot < S_ACCF) begin
      setpos();
      if (!w_offr) begin cancel(); activate(ACCTIME); end
      if (!w_offr) w_st = 18'((S_ACCF | new_dir) << 3) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
    end else if (prev_mot < S_ATSF) begin
      w_st = (w_st & 18'o77) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
    end else begin
      newfnc(18'(((S_ATSF | new_dir) << 3) | new_fnc));
    end
  endtask

  // dt_deselect: a unit deselected at speed runs off the reel; one still
  // accelerating does so once at speed.
  task automatic deselect();
    integer om;
    om = 32'(w_st[5:3]);
    if (om >= S_ATSF) newfnc(18'((om << 3) | 7));
    else if (om >= S_ACCF) w_st = (w_st & 18'o77) | 18'((((S_ATSF | (om & 1)) << 3) | 7) << 6);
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
      if (!w_offr) begin
        w_st = w_st >> 6;
        if (w_st != 0) activate(ACCTIME);
      end
    end else if ((mot & ~1) == S_ACCF) begin
      newfnc(w_st >> 6);
    end else if ((mot & ~1) == S_ATSF) begin
      setpos();
      if (w_offr) begin
      end else if (w_pos < EZLIN || w_pos >= FWDEZ) begin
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
          7: begin                                        // off reel: detach
            w_att[w_u] = 1'b0;
            w_st = '0; w_pos = 0;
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
      dtsa_q <= '0; dtsb_q <= '0; sub_q <= '0; now_q <= '0;
      for (int k = 0; k < 8; k++) begin
        st_a[k] <= '0; pos_a[k] <= 32'(EZLIN);              // pos: SIMH attach, beyond the leader
        lastt_a[k] <= '0; evt_a[k] <= '0;
      end
      act_a <= '0; offr_q <= '0; cur_q <= '0; caf_pend_q <= 1'b0; caf_t_q <= '0;
      data_q <= '0; skip_q <= 1'b0; es <= E_IDLE;
      wc_q <= '0; ca_q <= '0; st_q <= 1'b0; wr_q <= 1'b0; med_src_q <= 1'b0;
      mem_src_q <= 1'b0; rev_q <= 1'b0; cs_use_q <= '0; ma_q <= '0; dat_q <= '0;
      ba_q <= '0; cs_base_q <= '0; cs_i_q <= '0; cs_q <= '0; ma_ok_q <= 1'b0;
    end else begin
      if (inst_i) now_q <= now_q + 32'd1;

      // ---- IOTs (dt76 / dt77), on the strobe phase with AC on y_i
      if (iot_ph_i == 2'd1 && (sel76 || sel77)) begin
        w_sa = dtsa_q; w_sb = dtsb_q; w_sub = sub_q; w_t = now_q;
        cp_in();
        ld(32'(dtsa_q[11:9]), dist_old);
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
            if (((old_sa ^ w_sa) & A_UNIT) != 0) begin       // dt_deselect(old)
              deselect();
              sv();
              ld(32'(w_sa[11:9]), dist_new);
            end
            ours = w_att[w_u];
            if (32'(w_sa[5:3]) >= F_WMRK ||
                ((32'(w_sa[5:3]) == F_WRIT || 32'(w_sa[5:3]) == F_WALL) && wlk_i[w_u]))
              seterr(B_SEL, ours);
            else if (!ours) seterr(B_SEL, 1'b0);
            else newsa();
            sv();
          end
        end else begin
          skip_q <= pulse[0] && ((w_sb & (B_ERF | B_DTF)) != 0);   // DTSF
          if (pulse[1]) ac = ac | w_sb;                     // DTRB
          data_q <= w_sb;
          if (pulse[2]) w_sb = (w_sb & ~B_MEX) | (ac & B_MEX);     // DTLB
        end
        dtsa_q <= w_sa; dtsb_q <= w_sb; sub_q <= w_sub;
        for (int k = 0; k < 8; k++) begin
          st_a[k] <= c_st[k]; pos_a[k] <= c_pos[k]; lastt_a[k] <= c_lastt[k]; evt_a[k] <= c_evt[k];
        end
        act_a <= c_act;
        offr_q <= offr_q | (att_i & ~w_att);
      end

      // ---- CAF: clear status now, decelerate the units in the E_CAF sweep
      if (caf) begin
        dtsa_q <= '0; dtsb_q <= '0;
        caf_pend_q <= 1'b1; caf_t_q <= now_q;
      end

      // ---- tape event at the instruction boundary
      case (es)
        E_IDLE:
          if (caf_pend_q) begin cur_q <= 3'd0; caf_pend_q <= 1'b0; es <= E_CAF; end
          else if (due && bnd_i) begin cur_q <= due_u; es <= E_RWC; end
        E_CAF: begin                                        // dt_reset, unit cur_q
          w_sa = dtsa_q; w_sb = dtsb_q; w_t = caf_t_q;      // status is not written back
          cp_in();
          ld(32'(cur_q), dist_cur);
          if ((32'(w_st[5:3]) & ~1) > S_DECF) begin
            setpos();
            if (!w_offr) begin
              cancel();
              activate(DCTIME);
              w_st = 18'((S_DECF | 32'(w_st[3])) << 3);
            end
          end
          sv();
          st_a[cur_q] <= c_st[cur_q]; pos_a[cur_q] <= c_pos[cur_q];
          lastt_a[cur_q] <= c_lastt[cur_q]; evt_a[cur_q] <= c_evt[cur_q];
          act_a[cur_q] <= c_act[cur_q];
          offr_q <= offr_q | (att_i & ~w_att);
          cur_q <= cur_q + 3'd1;
          if (cur_q == 3'd7) es <= E_IDLE;
        end
        E_RWC: es <= E_RCA;
        E_RCA: begin wc_q <= dma_rdata_i; es <= E_RCAX; end
        E_RCAX: begin ca_q <= dma_rdata_i; es <= E_SVC; end
        E_SVC: begin
          w_sa = dtsa_q; w_sb = dtsb_q; w_sub = sub_q; w_t = now_q;
          cp_in();
          ld(32'(cur_q), dist_cur);
          w_act = 1'b0;                                     // event consumed
          w_wc = wc_q; w_ca = ca_q; w_ma = ma_q; w_ba = ba_q; w_dat = 12'd0;
          w_st_m = 1'b0; w_wr_m = 1'b0; w_med = 1'b0; w_mem = 1'b0; w_rev = 1'b0;
          w_csu = 2'd0;
          svc();
          sv();
          dtsa_q <= w_sa; dtsb_q <= w_sb; sub_q <= w_sub;
          for (int k = 0; k < 8; k++) begin
            st_a[k] <= c_st[k]; pos_a[k] <= c_pos[k]; lastt_a[k] <= c_lastt[k]; evt_a[k] <= c_evt[k];
          end
          act_a <= c_act;
          offr_q <= offr_q | (att_i & ~w_att);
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

// dt_setpos distance for one unit: lines moved in `ut` instruction times in
// motion state `mot` (SIMH pdp8_dt.c). A module of its own so that synthesis
// does not search the controller's control paths for sharing these dividers.
module pdp8_dt_dist (
    input  logic [2:0]  mot_i,
    input  logic [31:0] ut_i,
    output logic [31:0] dist_o
);
  localparam int LTIME = 12, DCTIME = 40000, ACCTIME = DCTIME - (DCTIME >> 2);
  localparam int S_DECF = 2, S_ACCF = 4, S_ATSF = 6;
  logic [31:0] ulin;
  always_comb begin
    ulin = ut_i / LTIME;
    case (32'(mot_i) & ~1)
      S_DECF: dist_o = ((ulin * 32'(DCTIME / LTIME) * 2) - (ulin * ulin)) / 32'(2 * (DCTIME / LTIME));
      S_ACCF: dist_o = (ulin * ulin) / 32'(2 * (ACCTIME / LTIME));
      S_ATSF: dist_o = ulin;
      default: dist_o = '0;
    endcase
  end
endmodule
