`timescale 1ns/1ps
// Type 550 DECtape control (devices 75, 76) with eight TU55 transports for
// the PDP-7.
//
// The tape engine is the one of system/pdp1_am29xx/src/pdp1_dt.sv, which
// follows SIMH's Type 550 model: SIMH's pdp18b_dt.c (PDP-7 build, the
// oracle here) and pdp1_dt.c share the status registers, motion states and
// position equations, search/read/write/read-all/write-all at 3-bit line
// resolution, header and trailer words, checksum and the complement-obverse
// transform for reverse motion. Time is counted in instructions, SIMH's
// time base. The IOT decode, the interrupt and CAF differ from the PDP-1:
//
//   75 pulse 01 MMDF skip on data flag (pulse 41: MMEF, skip on error flag);
//      02 MMRD AC <- data buffer; 04 MMWR data buffer <- AC (both clear the
//      data and block-end flags).
//   76 pulse 01 MMBF skip on block end; 02 MMRS AC <- status B (with the
//      selected unit's reverse and go bits); 44 MMSE select the unit from
//      AC<15:12>; 04 MMLC load the control (motion and function) from AC<5:0>.
//   Pulses act in the order SIMH applies them, so MMRS+MMLC loads the
//   control from the status word just read.
//   The interrupt request is data flag, block end or error (SIMH DT_UPDINT);
//   IORS bit 000200 is data flag or error. CAF is SIMH's dt_reset while
//   running (below).
//
// A due tape event is processed at an instruction boundary in two clocks
// (phase A: motion, position, flags and tape address; phase B: tape data);
// evt_o holds the microcode in its boundary-event loop for both.
//
// Units: the unit field AC<15:12> selects drive 1-7 for 1-7 and drive 0 for
// 8 (SIMH's Type 550 map); 0 and 9-15 select nothing. Each drive keeps its
// own motion state, position and pending event, as SIMH's units: a
// deselected drive keeps moving, and one deselected at speed runs off the
// reel (SIMH's DTS_OFR function), after which it reads as unattached; any
// drive driven past either end of the tape is detached the same way
// (dt_setpos). Load control with write or write-all on a write-locked drive,
// or any function on an unattached one, gives a select error.
// ASSUMPTION (A10): which drives hold a tape (att_i) and are write-locked
// (wlk_i) is fixed for a run; a drive that ran off the reel stays
// unattached. When several drives' events fall due at one boundary the
// lowest-numbered is served first (SIMH: the order they were scheduled). CAF clears both status registers and decelerates every drive that
// is accelerating or at speed; the drives are swept one per boundary-loop
// cycle at the time of the CAF, holding the processor in that loop.
//
// Tape images: 578 blocks x 256 eighteen-bit words per drive on a host
// media port addressed {drive, block * 256 + word}. Not modelled: the
// 12b/16b formats.
`ifndef PDP7_DT_SV
`define PDP7_DT_SV

module pdp7_dt (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        inst_i,        // one pulse per instruction (time base)
    input  logic        strobe_i,      // IOT execute cycle
    input  logic [5:0]  dev_i,
    input  logic [5:0]  pulse_i,       // IR & 067
    input  logic [17:0] ac_i,
    output logic [17:0] data_o,        // AC OR the device result (valid after strobe)
    output logic        skip_o,
    output logic        evt_o,         // an event is due, in phase B or a CAF sweep
    input  logic        evt_ack_i,     // boundary event cycle
    output logic        int_o,
    output logic        iors_o,        // IORS 000200
    input  logic [7:0]  att_i,         // drives with a tape mounted (host)
    input  logic [7:0]  wlk_i,         // drives write-locked
    output logic [20:0] maddr_o,       // {drive, block * 256 + word}
    input  logic [17:0] mrdata_i,
    output logic [17:0] mwdata_o,
    output logic        mwe_o,
    output logic        csum_miss_o    // diagnostic: checksum needed before ready
);
  // ---- constants (SIMH pdp1_dt.c, 18b format)
  localparam int LTIME = 12, DCTIME = 40000, ACCTIME = DCTIME - (DCTIME >> 2);
  localparam int WSIZE = 6, BSIZE = 256, TSIZE = 578, HTLIN = 30, HTWRD = 5;
  localparam int EZLIN = 8192 * 6, LPERB = HTLIN + BSIZE * WSIZE + HTLIN;
  localparam int FWDEZ = EZLIN + LPERB * TSIZE;
  localparam int BLKWD = 1, CSMWD = 4, BLKLN = 6;
  localparam int CSMFWD = 2 * HTWRD + BSIZE - CSMWD - 1;   // 261
  localparam int BLKREV = 2 * HTWRD + BSIZE - BLKWD - 1;   // 264
  localparam logic [17:0] A_STSTP = 18'o40, A_UNIT = 18'o170000;
  localparam logic [17:0] B_DTF = 18'o400000, B_BEF = 18'o200000, B_ERF = 18'o100000;
  localparam logic [17:0] B_END = 18'o040000, B_TIM = 18'o020000, B_REV = 18'o010000;
  localparam logic [17:0] B_GO = 18'o004000, B_MRK = 18'o002000, B_SEL = 18'o001000;
  localparam logic [17:0] B_ALLERR = B_END | B_TIM | B_MRK | B_SEL;
  localparam int S_STOP = 0, S_DECF = 2, S_ACCF = 4, S_ATSF = 6, S_OFR = 7;
  localparam int F_MOVE = 0, F_SRCH = 1, F_READ = 2, F_WRIT = 3, F_RALL = 5, F_WALL = 6, F_WMRK = 7;

  // SIMH's Type 550 unit map: field 1-7 -> drive 1-7, 8 -> drive 0.
  function automatic logic [3:0] umap(input logic [3:0] f);   // {valid, drive}
    if (f >= 4'd1 && f <= 4'd7) umap = {1'b1, f[2:0]};
    else if (f == 4'd8) umap = 4'b1000;
    else umap = 4'b0000;
  endfunction

  // ---- architectural state
  logic [17:0] dtsa_q, dtsb_q, dtdb_q;
  logic [17:0] st_a [8];                 // per-drive motion state (SIMH STATE)
  logic signed [31:0] pos_a [8];
  logic [31:0] lastt_a [8], evt_a [8];
  logic [7:0]  act_a, offr_q;            // event pending; detached off the reel
  logic [31:0] now_q;
  logic [17:0] data_q;
  logic        skip_q, phb_q;
  logic [20:0] maddr_q;
  logic [17:0] mwdata_q;
  logic        mrd_q, mwe_q, mrd_rev_q;
  logic [12:0] csum_blk_q, csum_want_q;  // {drive, block}
  logic        csum_valid_q, csum_run_q;
  logic [8:0]  csum_i_q;
  logic [17:0] csum_acc_q, csum_q;
  logic        csum_miss_q;
  logic        caf_pend_q;               // CAF sweep in progress
  logic [2:0]  caf_u_q;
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
  wire caf_step = caf_pend_q && evt_ack_i && !phb_q;
  wire ph_a = due && evt_ack_i && !phb_q && !caf_pend_q;
  wire ph_b = phb_q;
  assign evt_o = due || phb_q || caf_pend_q;
  assign data_o = data_q;
  assign skip_o = skip_q;
  assign int_o = (dtsb_q & (B_DTF | B_BEF | B_ERF)) != 0;
  assign iors_o = (dtsb_q & (B_ERF | B_DTF)) != 0;
  wire is_caf = dev_i == 6'o33 && pulse_i == 6'o02;
  wire dt_iot = strobe_i && (dev_i == 6'o75 || dev_i == 6'o76 || is_caf);
  assign csum_miss_o = csum_miss_q;
  assign maddr_o = (mrd_q || mwe_q) ? maddr_q : {csum_want_q, 8'd0} + 21'(csum_i_q);
  assign mwdata_o = mwdata_q;
  assign mwe_o = mwe_q && ph_b;

  // dt_setpos distance (pdp7_dt_dist) for the two drives the engine can load
  // in one cycle: the selected drive (an IOT) and the drive of a tape event or
  // of the CAF sweep. Only the first setpos after a drive is loaded sees a
  // nonzero interval, and its motion state is unchanged until then.
  wire [3:0]  sel_m = umap(dtsa_q[15:12]);
  wire [2:0]  u_sel = sel_m[2:0];
  wire [2:0]  u_cur = caf_pend_q ? caf_u_q : due_u;
  wire [31:0] t_cur = caf_pend_q ? caf_t_q : now_q;
  logic [31:0] dist_sel, dist_cur;
  pdp7_dt_dist u_dist_sel (.mot_i(st_a[u_sel][5:3]), .ut_i(now_q - lastt_a[u_sel]), .dist_o(dist_sel));
  pdp7_dt_dist u_dist_cur (.mot_i(st_a[u_cur][5:3]), .ut_i(t_cur - lastt_a[u_cur]), .dist_o(dist_cur));

  // The engine works on a set of blocking temporaries copied from the
  // registers at the top of the cycle (SIMH globals); the waiver is local.
  /* verilator lint_off BLKSEQ */
  logic [17:0] w_sa, w_sb, w_db, w_st, w_mwdata;
  logic [20:0] w_maddr;
  logic signed [31:0] w_pos;
  logic [31:0] w_lastt, w_evt, w_t, w_dist;
  logic        w_act, w_upd, w_mrd, w_mwe, w_mrev, w_cmiss, w_offr;
  logic [12:0] w_cwant;
  logic [2:0]  w_u;
  logic [7:0]  w_att;

  function automatic logic [17:0] comobv(input logic [17:0] d);
    logic [17:0] x;
    x = d ^ 18'o777777;
    comobv = {x[2:0], x[5:3], x[8:6], x[11:9], x[14:12], x[17:15]};
  endfunction
  function automatic logic [17:0] add1c(input logic [17:0] a, input logic [17:0] b);
    logic [18:0] s;
    s = {1'b0, a} + {1'b0, b};
    add1c = s[18] ? s[17:0] + 18'd1 : s[17:0];
  endfunction
  // C integer division/remainder (truncation toward zero)
  function automatic integer lin2bl(input integer p);
    lin2bl = (p - EZLIN) / LPERB;
  endfunction
  function automatic integer lin2of(input integer p);
    lin2of = (p - EZLIN) % LPERB;
  endfunction
  function automatic integer iabs(input integer v);
    iabs = v < 0 ? -v : v;
  endfunction

  // load / store one drive's registers into the working set
  task automatic ld(input logic [2:0] u, input logic [31:0] dd);
    w_u = u; w_dist = dd;
    w_st = st_a[u]; w_pos = pos_a[u]; w_lastt = lastt_a[u]; w_evt = evt_a[u]; w_act = act_a[u];
  endtask
  task automatic sv();
    st_a[w_u] <= w_st; pos_a[w_u] <= w_pos; lastt_a[w_u] <= w_lastt; evt_a[w_u] <= w_evt;
    act_a[w_u] <= w_act;
  endtask

  task automatic activate(input integer delay);
    if (!w_act) begin w_act = 1'b1; w_evt = w_t + 32'(delay); end
  endtask
  task automatic cancel();
    w_act = 1'b0;
  endtask

  // dt_setpos; w_offr reports a drive that ran off the reel (detached).
  task automatic setpos();
    logic [31:0] ut;
    logic [3:0] m;
    w_offr = 1'b0;
    ut = w_t - w_lastt;
    if (ut != 0) begin
      w_lastt = w_t;
      if (w_st[3]) w_pos = w_pos - w_dist; else w_pos = w_pos + w_dist;
      if (w_pos < 0 || w_pos > FWDEZ + EZLIN) begin     // off the reel: detach
        w_att[w_u] = 1'b0;
        w_st = '0; w_pos = 0;
        m = umap(w_sa[15:12]);
        if (m[3] && m[2:0] == w_u) begin                // selected: select error
          // SIMH dt_detach also raises DTF when it cancels a pending event of
          // the selected drive while the go bit is set
          if (w_act && (w_sa & A_STSTP) != 0) w_sb = w_sb | B_DTF;
          w_sa = w_sa & ~A_STSTP;
          w_sb = w_sb | B_ERF | B_SEL;
          w_upd = 1'b1;
        end
        cancel();
        w_offr = 1'b1;
      end
    end
  endtask

  // dt_seterr; `ours` is false when no drive is selected.
  task automatic seterr(input logic [17:0] e, input logic ours);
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
    w_upd = 1'b1;
  endtask

  task automatic newfnc(input logic [17:0] newsta);
    logic signed [31:0] oldpos;
    integer fnc, blk, newpos;
    logic dir;
    logic qrez, qfez;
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
        newpos = 0;
        if (fnc == S_OFR) begin                          // off reel
          newpos = dir ? -1000 : FWDEZ + EZLIN + 1000;
          activate(iabs(newpos - w_pos) * LTIME);
        end else if (fnc == F_MOVE) begin
          newpos = dir ? EZLIN - WSIZE : FWDEZ + WSIZE;   // dt_schedez
          activate(iabs(newpos - w_pos) * LTIME);
        end else if (fnc == F_SRCH || fnc == F_READ || fnc == F_WRIT ||
                     fnc == F_RALL || fnc == F_WALL) begin
          if (fnc == F_SRCH) begin
            if (dir) newpos = ((qfez ? TSIZE : blk) * LPERB + EZLIN) - BLKLN - WSIZE;
            else     newpos = ((qrez ? 0 : blk + 1) * LPERB + EZLIN) + BLKLN + (WSIZE - 1);
          end else if (qrez || qfez) begin
            newpos = dir ? FWDEZ - WSIZE : EZLIN + (WSIZE - 1);
          end else begin
            newpos = (w_pos / WSIZE) * WSIZE;
            if (!dir) newpos = newpos + (WSIZE - 1);
          end
          if (fnc == F_WRIT || fnc == F_WALL) begin
            w_sb = w_sb | B_DTF;
            w_upd = 1'b1;
          end
          activate(iabs(newpos - w_pos) * LTIME);
        end else begin
          seterr(B_SEL, 1'b1);
        end
      end
    end
  endtask

  task automatic newsa();
    integer prev_mot, prev_dir, new_dir, new_fnc;
    logic prev_mving, new_mving;
    prev_mot = 32'(w_st[5:3]);
    prev_mving = prev_mot != S_STOP;
    prev_dir = prev_mot & 1;
    new_mving = (w_sa & A_STSTP) != 0;
    new_dir = 32'(w_sa[4]);
    new_fnc = 32'(w_sa[2:0]);
    w_offr = 1'b0;
    if (!prev_mving && !new_mving) begin
      // stop to stop
    end else if (new_mving && !prev_mving) begin
      setpos();
      if (!w_offr) begin
        cancel();
        activate(ACCTIME);
        w_st = 18'((S_ACCF | new_dir) << 3) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
      end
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
      if (!w_offr)
        w_st = 18'((S_DECF | prev_dir) << 3) | 18'(((S_ACCF | new_dir) << 3) << 6) |
               18'((((S_ATSF | new_dir) << 3) | new_fnc) << 12);
    end else if (prev_mot < S_ACCF) begin
      setpos();
      if (!w_offr) begin
        cancel();
        activate(ACCTIME);
        w_st = 18'((S_ACCF | new_dir) << 3) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
      end
    end else if (prev_mot < S_ATSF) begin
      w_st = (w_st & 18'o77) | 18'((((S_ATSF | new_dir) << 3) | new_fnc) << 6);
    end else begin
      newfnc(18'(((S_ATSF | new_dir) << 3) | new_fnc));
    end
  endtask

  // dt_deselect of the drive in the working set
  task automatic deselect();
    integer om;
    om = 32'(w_st[5:3]);
    if (om >= S_ATSF) newfnc(18'((om << 3) | S_OFR));
    else if (om >= S_ACCF) w_st = (w_st & 18'o77) | 18'((((S_ATSF | (om & 1)) << 3) | S_OFR) << 6);
  endtask

  function automatic logic [17:0] gethdr(input integer blk, input integer relpos);
    integer wrd;
    wrd = relpos / WSIZE;
    if (wrd == BLKWD) gethdr = 18'(blk);
    else if (wrd == CSMWD) gethdr = 18'o777777;
    else if (wrd == CSMFWD) gethdr = csum_q;
    else if (wrd == BLKREV) gethdr = comobv(18'(blk));
    else gethdr = 18'd0;
  endfunction

  task automatic svc();
    integer mot, fnc, blk, wrd, relpos, ma;
    logic dir;
    logic [17:0] hdr;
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
        // detached by running off the reel
      end else if (w_pos < EZLIN || w_pos >= FWDEZ) begin
        seterr(B_END, 1'b1);
      end else begin
        blk = lin2bl(w_pos);
        w_cwant = {w_u, 10'(blk)};
        if (fnc == F_MOVE) begin
          seterr(B_END, 1'b1);
        end else if (fnc == S_OFR) begin                // off reel: detach, no visible action
          w_att[w_u] = 1'b0;
          w_st = '0; w_pos = 0;
        end else if (fnc == F_SRCH) begin
          if ((w_sb & B_DTF) != 0) seterr(B_TIM, 1'b1);
          else begin
            activate(LPERB * LTIME);
            w_db = 18'(blk);
            w_sb = w_sb | B_DTF;
            w_upd = 1'b1;
          end
        end else if (fnc == F_READ || fnc == F_RALL) begin
          if ((w_sb & B_DTF) != 0) seterr(B_TIM, 1'b1);
          else begin
            activate(WSIZE * LTIME);
            relpos = lin2of(w_pos);
            w_upd = 1'b1;
            if (relpos >= HTLIN && relpos < LPERB - HTLIN) begin
              wrd = (relpos - HTLIN) / WSIZE;
              w_maddr = {w_u, 18'(blk * BSIZE + wrd)};
              w_mrd = 1'b1;               // dtdb <- fbuf[ba] in phase B
              w_mrev = dir;
              w_sb = w_sb | B_DTF;
            end else begin
              ma = 2 * HTWRD + BSIZE - CSMWD - 1;
              wrd = relpos / WSIZE;
              if (!(fnc == F_READ && wrd != CSMWD && wrd != ma)) begin
                if (wrd == CSMFWD && !(csum_valid_q && csum_blk_q == {w_u, 10'(blk)})) w_cmiss = 1'b1;
                hdr = gethdr(blk, relpos);
                w_db = dir ? comobv(hdr) : hdr;
                if (wrd == (dir ? CSMWD : ma)) w_sb = w_sb | B_BEF;
                else w_sb = w_sb | B_DTF;
              end
            end
          end
        end else if (fnc == F_WRIT || fnc == F_WALL) begin
          if ((w_sb & B_DTF) != 0) seterr(B_TIM, 1'b1);
          else begin
            activate(WSIZE * LTIME);
            relpos = lin2of(w_pos);
            w_upd = 1'b1;
            if (relpos >= HTLIN && relpos < LPERB - HTLIN) begin
              wrd = (relpos - HTLIN) / WSIZE;
              w_maddr = {w_u, 18'(blk * BSIZE + wrd)};
              w_mwdata = dir ? comobv(w_db) : w_db;
              w_mwe = 1'b1;
              if (wrd == (dir ? 0 : BSIZE - 1)) w_sb = w_sb | B_BEF;
              else w_sb = w_sb | B_DTF;
            end else begin
              wrd = relpos / WSIZE;
              if (!(fnc == F_WRIT && wrd != CSMFWD)) w_sb = w_sb | B_DTF;
            end
          end
        end else begin
          seterr(B_SEL, 1'b1);
        end
      end
    end else begin
      seterr(B_SEL, 1'b1);
    end
  endtask

  // ---------------------------------------------------------------- engine
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    logic [17:0] dat;
    logic [3:0] m;
    logic s;
    integer fnc, mot;
    if (!rst_n_i) begin
      dtsa_q <= '0; dtsb_q <= '0; dtdb_q <= '0;
      for (int k = 0; k < 8; k++) begin
        st_a[k] <= '0; pos_a[k] <= 32'(EZLIN);       // pos: SIMH attach, beyond the leader
        lastt_a[k] <= '0; evt_a[k] <= '0;
      end
      act_a <= '0; offr_q <= '0; now_q <= '0;
      data_q <= '0; skip_q <= 1'b0; phb_q <= 1'b0; maddr_q <= '0; mwdata_q <= '0;
      mrd_q <= 1'b0; mwe_q <= 1'b0; mrd_rev_q <= 1'b0;
      csum_blk_q <= '0; csum_want_q <= '0; csum_valid_q <= 1'b0; csum_run_q <= 1'b0;
      csum_i_q <= '0; csum_acc_q <= '0; csum_q <= '0; csum_miss_q <= 1'b0;
      caf_pend_q <= 1'b0; caf_u_q <= '0; caf_t_q <= '0;
    end else begin
      phb_q <= ph_a;
      if (inst_i) now_q <= now_q + 32'd1;

      if (ph_b) begin
        if (mrd_q) dtdb_q <= mrd_rev_q ? comobv(mrdata_i) : mrdata_i;
        if (mwe_q && maddr_q[20:8] == csum_blk_q) begin csum_valid_q <= 1'b0; csum_run_q <= 1'b0; end
        mrd_q <= 1'b0; mwe_q <= 1'b0;
      end

      if (dt_iot || ph_a || caf_step) begin
        w_sa = dtsa_q; w_sb = dtsb_q; w_db = dtdb_q; w_att = att_i & ~offr_q;
        w_t = dt_iot ? now_q : t_cur; w_upd = 1'b0; w_offr = 1'b0;
        w_mrd = 1'b0; w_mwe = 1'b0; w_mrev = 1'b0; w_maddr = maddr_q; w_mwdata = mwdata_q;
        w_cwant = csum_want_q; w_cmiss = 1'b0;
        if (dt_iot) ld(u_sel, dist_sel); else ld(u_cur, dist_cur);
        dat = ac_i;
        s = 1'b0;
        if (dt_iot) begin
          m = umap(w_sa[15:12]);
          if (dev_i == 6'o75) begin
            if (pulse_i[0] && (pulse_i[5] ? (w_sb & B_ERF) != 0 : (w_sb & B_DTF) != 0)) s = 1'b1;  // MMDF / MMEF
            if (pulse_i[1]) begin                             // MMRD
              dat = w_db;
              w_sb = w_sb & ~(B_DTF | B_BEF);
            end
            if (pulse_i[2]) begin                             // MMWR
              w_db = dat;
              w_sb = w_sb & ~(B_DTF | B_BEF);
            end
          end else if (dev_i == 6'o76) begin
            if (pulse_i[0] && (w_sb & B_BEF) != 0) s = 1'b1;   // MMBF
            if (pulse_i[1]) begin                             // MMRS
              w_sb = w_sb & ~(B_REV | B_GO);
              if (m[3]) begin
                if (w_st[3]) w_sb = w_sb | B_REV;
                if (32'(w_st[5:3]) >= S_ACCF || (w_st & 18'o777700) != 0) w_sb = w_sb | B_GO;
              end
              dat = w_sb;
            end
            if (pulse_i[5] && pulse_i[2]) begin               // MMSE: select the drive
              if (m[3] && ((w_sa ^ dat) & A_UNIT) != 0) deselect();
              w_sa = (w_sa & ~A_UNIT) | (dat & A_UNIT);
              w_sb = w_sb & ~(B_DTF | B_BEF | B_ERF | B_ALLERR);
            end else if (pulse_i[2]) begin                    // MMLC: load control
              w_sa = (w_sa & ~18'o77) | (dat & 18'o77);
              w_sb = w_sb & ~(B_DTF | B_BEF | B_ERF | B_ALLERR);
              fnc = 32'(w_sa[2:0]);
              if (!m[3]) seterr(B_SEL, 1'b0);               // no drive selected
              else if (fnc >= F_WMRK || ((fnc == F_WRIT || fnc == F_WALL) && wlk_i[w_u]) ||
                       !w_att[w_u])
                seterr(B_SEL, 1'b1);
              else newsa();
            end
          end else begin                                      // CAF: clear now, sweep drives
            w_sa = '0; w_sb = '0;
            caf_pend_q <= 1'b1; caf_u_q <= '0; caf_t_q <= now_q;
          end
          skip_q <= s;
          data_q <= ac_i | dat;   // SIMH ORs the device result into AC
          dtsa_q <= w_sa; dtsb_q <= w_sb; dtdb_q <= w_db;
        end else if (caf_step) begin                          // SIMH dt_reset, running
          mot = 32'(w_st[5:3]);
          if ((mot & ~1) > S_DECF) begin
            setpos();
            if (!w_offr) begin
              cancel();
              activate(DCTIME);
              w_st = 18'((S_DECF | (mot & 1)) << 3);
            end
          end
          caf_u_q <= caf_u_q + 3'd1;
          if (caf_u_q == 3'd7) caf_pend_q <= 1'b0;
          // status A/B were cleared at the CAF; a select error from a drive
          // running off the reel here is cleared too (SIMH clears after the loop)
        end else begin
          w_act = 1'b0;                                     // event consumed
          svc();
          dtsa_q <= w_sa; dtsb_q <= w_sb; dtdb_q <= w_db;
        end
        sv();
        offr_q <= offr_q | (att_i & ~w_att);
        mrd_q <= w_mrd; mwe_q <= w_mwe; mrd_rev_q <= w_mrev; maddr_q <= w_maddr;
        mwdata_q <= w_mwdata; csum_want_q <= w_cwant;
        if (w_cmiss) csum_miss_q <= 1'b1;
      end

      // background checksum of the block under the head (needed at the
      // forward-checksum trailer word of a read)
      if (!(mrd_q || mwe_q) && !ph_a && !ph_b) begin
        if (!csum_run_q) begin
          if (!csum_valid_q || csum_blk_q != csum_want_q) begin
            csum_run_q <= 1'b1; csum_i_q <= '0; csum_acc_q <= 18'o777777;
            csum_blk_q <= csum_want_q; csum_valid_q <= 1'b0;
          end
        end else if (csum_blk_q != csum_want_q) begin
          csum_run_q <= 1'b0;
        end else if (csum_i_q == 9'd256) begin
          csum_q <= csum_acc_q ^ 18'o777777; csum_valid_q <= 1'b1; csum_run_q <= 1'b0;
        end else begin
          csum_acc_q <= add1c(csum_acc_q, mrdata_i);
          csum_i_q <= csum_i_q + 9'd1;
        end
      end
    end
  end
  /* verilator lint_on BLKSEQ */
endmodule

// dt_setpos distance for one drive: lines moved in `ut` instruction times in
// motion state `mot` (SIMH pdp18b_dt.c). A module of its own so that
// synthesis does not search the controller's control paths for sharing
// these dividers.
module pdp7_dt_dist (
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

`endif
