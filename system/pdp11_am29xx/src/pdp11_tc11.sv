`timescale 1ns/1ps
// TC11 DECtape control (177340-177350, vector 214, BR6) with one TU56 dual
// transport (units 0 and 1). Register behaviour, motion and timing follow
// SIMH PDP11/pdp11_tc.c, the reference model:
//
// * TCCM writes start the selected unit (any write, not only GO): stop
//   all, stop selected, search, read, write, read all, write all; write
//   timing/mark (WTM) is an illegal operation, as in SIMH.
// * Each unit's motion is a state (stop, decelerating, accelerating, at
//   speed, with a direction) plus up to two queued next states. The tape
//   position is measured in lines (one line every 12 counts at speed);
//   accelerating takes 30,000 counts, decelerating 40,000 (SIMH dt_ltime,
//   dt_dctime). A unit runs off the reel past either end zone.
// * SIMH's position equations are kept exactly, without a multiplier:
//   per unit, counters advance with the instruction count since the
//   position was last brought up to date: ulin = t / 12, and the two
//   quotients ulin^2 / 5000 (accelerating) and ulin * (6666 - ulin) / 6666
//   (decelerating), each kept as quotient and remainder and advanced by
//   the numerator's step when ulin advances.
// * Block and word numbers come from a serial divider: (line - end zone)
//   by 1596 lines per block in 10 steps, then the line within the block by
//   6 lines per word in 9 steps.
// * Data moves one word per word time by NPR through the memory port; the
//   tape image lives on the host side of a word port (tap_*), 18 bits a
//   word (SIMH's buffer), answered in the next cycle.
//
// While it brings a unit up to date and acts on a command or a tape event,
// the control holds the processor (hold_o), so, as in SIMH, the effects
// land between two counts (see A13). A register write is acted on at once;
// a tape event starts only while the processor sits at its service check
// before the next fetch, where SIMH processes its due events (A19).
//
// ASSUMPTION A17: one TU56 (units 0 and 1); units 2-7 read as not attached
// (select error), as SIMH's are with nothing attached to them. No write
// lock. A unit runs off the reel only past the ends of its tape; it then
// reads as not attached until the bench reattaches (power-up).
// ASSUMPTION A18: the motion counters stop at the longest acceleration
// (2,500 lines) and deceleration (3,333 lines); SIMH's equations are never
// asked for longer ones, because each motion ends with an event at exactly
// that time. A read stores 0 in TCST's extended-data bits (SIMH takes them
// from the buffer word indexed by the memory address, always 0 in 16-bit
// format).
// ASSUMPTION A19: an event that falls due during an instruction is
// processed when the processor reaches the service check before the next
// fetch (input svc_i), so a register poll in that instruction still sees
// the old state, as in SIMH's loop (events, then interrupts, then fetch).
`ifndef PDP11_TC11_SV
`define PDP11_TC11_SV

module pdp11_tc11 #(
    parameter int NDT = 2
) (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        bus_reset_i,
    input  logic [15:0] addr_i,
    input  logic        rd_i,
    input  logic        we_i,
    input  logic        byte_i,
    input  logic [15:0] wdata_i,
    output logic [15:0] rdata_o,
    output logic        hit_o,
    input  logic        count_i,
    input  logic        svc_i,         // processor at its between-instructions check
    output logic        req_o,
    input  logic        ack_i,
    // processor hold and NPR memory port
    input  logic        defer_i,              // another controller is moving data
    output logic        hold_o,
    input  logic [17:0] mem_bytes_i,
    output logic [14:0] dma_addr_o,           // word address
    output logic        dma_we_o,
    output logic [15:0] dma_wdata_o,
    input  logic [15:0] dma_rdata_i,
    // tape images
    input  logic [7:0]  att_i,                // unit attached
    output logic [2:0]  tap_unit_o,
    output logic [17:0] tap_addr_o,           // block * 256 + word
    output logic        tap_rd_o,
    output logic        tap_we_o,
    output logic [17:0] tap_wdata_o,
    input  logic [17:0] tap_rdata_i
);
  // ------------------------------------------------------------ constants
  localparam int EZLIN = 8192 * 6;                  // end zone, lines
  localparam int HTLIN = 30, WSIZE = 6, BSIZE = 256, TSIZE = 578;
  localparam int LPERB = HTLIN + BSIZE * WSIZE + HTLIN;   // 1596
  localparam int FWDEZ = EZLIN + LPERB * TSIZE;     // 971640
  localparam int BLKLN = 6, CSMLN = 24;
  localparam int CTIME = 100, DCTIME = 40000, ACCTIME = DCTIME - (DCTIME >> 2);
  localparam logic [15:0] STA_END = 16'o100000, STA_PAR = 16'o040000, STA_MRK = 16'o020000,
                          STA_ILO = 16'o010000, STA_SEL = 16'o004000, STA_BLKM = 16'o002000,
                          STA_DATM = 16'o001000, STA_NXM = 16'o000400, STA_UPS = 16'o000200;
  localparam logic [15:0] STA_ALLERR = 16'o177400;
  localparam logic [15:0] CSR_ERR = 16'o100000, CSR_DIR = 16'o004000, CSR_DONE = 16'o000200,
                          CSR_IE = 16'o000100, CSR_GO = 16'o000001, CSR_RW = 16'o117576;
  localparam int F_STOP = 0, F_SRCH = 1, F_READ = 2, F_RALL = 3, F_SSEL = 4, F_WMRK = 5,
                 F_WRIT = 6, F_WALL = 7, F_OFR = 5;
  localparam int M_STOP = 0, M_DECF = 2, M_ACCF = 4, M_ATSF = 6;

  // --------------------------------------------------------------- state
  logic [15:0] tcst, tccm, tcwc, tcba, tcdt;
  logic        int_q, subst_q;
  logic [17:0] st_q   [NDT];            // fnc[2:0] mot[5:3], 2nd [11:6], 3rd [17:12]
  logic signed [22:0] pos_q [NDT];
  logic [23:0] rem_q  [NDT];            // event countdown
  logic        act_q  [NDT];
  logic        off_q  [NDT];            // ran off the reel
  // motion counters since the last position update (SIMH LASTT)
  logic        mvd_q  [NDT];            // any count since
  logic [3:0]  sub_q  [NDT];
  logic [20:0] ulin_q [NDT];
  logic [10:0] aq_q   [NDT], dq_q [NDT];
  logic [12:0] ar_q   [NDT], dr_q [NDT];
  logic [6:0]  trem_q;
  logic        tact_q;

  wire [2:0] sel_u = tccm[10:8];
  function automatic logic att(input int u);
    att = (u < NDT) && att_i[u] && !off_q[u];
  endfunction

  // ------------------------------------------------------------ registers
  assign hit_o = (addr_i[15:4] == 12'(16'o177340 >> 4)) && (addr_i[3:1] <= 3'd4);   // 177340-177350
  wire [2:0] rsel = addr_i[3:1];
  logic sel_ups;
  always_comb begin
    sel_ups = 1'b0;
    for (int u = 0; u < NDT; u++) if (sel_u == 3'(u) && st_q[u][5:4] == 2'b11) sel_ups = 1'b1;
    unique case (rsel)
      3'd0: rdata_o = sel_ups ? (tcst | STA_UPS) : (tcst & ~STA_UPS);
      3'd1: rdata_o = ((tcst & STA_ALLERR) != 16'd0) ? (tccm | CSR_ERR) : (tccm & ~CSR_ERR);
      3'd2: rdata_o = tcwc;
      3'd3: rdata_o = tcba;
      default: rdata_o = tcdt;
    endcase
  end
  assign req_o = int_q;

  // ------------------------------------------------------ position update
  // delta[u]: lines moved since the last update (SIMH dt_setpos).
  logic [20:0] delta [NDT];
  always_comb
    for (int u = 0; u < NDT; u++)
      unique case (st_q[u][5:4])
        2'b01: delta[u] = 21'(dq_q[u]);
        2'b10: delta[u] = 21'(aq_q[u]);
        2'b11: delta[u] = ulin_q[u];
        default: delta[u] = 21'd0;
      endcase

  function automatic logic signed [22:0] upd_pos(input int u);
    upd_pos = !mvd_q[u] ? pos_q[u] :
              st_q[u][3] ? pos_q[u] - 23'(delta[u]) : pos_q[u] + 23'(delta[u]);
  endfunction

  // ------------------------------------------------------------ sequencer
  typedef enum logic [3:0] {
    Q_IDLE, Q_DIVB, Q_DIVW, Q_RUN, Q_TRD, Q_TRDX, Q_MRD, Q_CSUMX
  } q_t;
  q_t qs;
  logic [1:0]  trig_q;                  // 0 TCCM write, 1 unit event, 2 timer, 3 bus reset
  logic [2:0]  tu_q;                    // event unit
  logic [15:0] wd_q;                    // TCCM write data
  logic        wb_q, wodd_q;
  logic [19:0] dvd_q;                   // dividend (line - end zone)
  logic [11:0] drem_q;
  logic [9:0]  blk_q;
  logic [3:0]  dcnt_q;
  logic [10:0] relpos_q;
  logic [8:0]  wq_q;                    // relpos / 6 (0-265)
  // transfer requested by the procedure
  typedef enum logic [2:0] {
    X_NONE, X_READ, X_WRIT, X_WZERO, X_RALL, X_RHDR, X_WALL
  } x_t;
  x_t          xk_q;
  logic [17:0] xma_q;
  logic        xnxm_q, xdir_q;
  logic [7:0]  ci_q;
  logic [5:0]  cs_q;

  // An event is due when its countdown has run out. SIMH processes due
  // events at the top of its instruction loop, after the instruction whose
  // count made them due, so an event starts only while the processor sits
  // at its between-instructions service check (held there until the event
  // is done, so a request it raises is taken before the next fetch).
  logic due_u, due_t;
  logic [2:0] due_n;
  always_comb begin
    due_u = 1'b0; due_n = 3'd0;
    for (int u = NDT - 1; u >= 0; u--)
      if (act_q[u] && rem_q[u] == 24'd0) begin due_u = 1'b1; due_n = 3'(u); end
    due_t = tact_q && trem_q == 7'd0;
  end
  wire start_evt = (qs == Q_IDLE) && (due_u || due_t) && svc_i && !defer_i;
  assign hold_o = (qs != Q_IDLE) || start_evt;

  // Position the divider works on: the event unit brought up to date
  // (one line on if it does not move and the event starts a new function),
  // or the unit a TCCM write selects.
  function automatic logic signed [22:0] div_pos(input int u, input logic newf, input logic dir);
    logic signed [22:0] p;
    p = upd_pos(u);
    if (newf && p == pos_q[u]) p = dir ? p - 23'sd1 : p + 23'sd1;
    div_pos = p;
  endfunction

  // ---------------------------------------------- working copies (P1)
  /* verilator lint_off BLKSEQ */
  logic [15:0] w_tcst, w_tccm, w_tcwc, w_tcba, w_tcdt;
  logic        w_int, w_sub;
  logic [17:0] w_st  [NDT];
  logic signed [22:0] w_pos [NDT];
  logic [23:0] w_rem [NDT];
  logic        w_act [NDT], w_clr [NDT], w_off [NDT];
  logic [6:0]  w_trem;
  logic        w_tact;
  x_t          w_xk;
  logic [17:0] w_xba, w_xdat, w_xma;
  logic        w_xnxm, w_xdir, w_xcs;

  function automatic logic [23:0] ltime(input logic signed [22:0] a, input logic signed [22:0] b);
    logic signed [22:0] d;
    logic [23:0] m;
    d = a - b;
    m = {1'b0, (d < 0) ? 23'(-d) : 23'(d)};
    ltime = (m << 3) + (m << 2);              // lines * 12
  endfunction
  function automatic logic [17:0] comobv(input logic [17:0] d);
    logic [17:0] x;
    x = d ^ 18'o777777;
    comobv = {x[2:0], x[5:3], x[8:6], x[11:9], x[14:12], x[17:15]};
  endfunction

  task automatic activate(input int u, input logic [23:0] n);
    if (!w_act[u]) begin w_act[u] = 1'b1; w_rem[u] = n; end
  endtask
  // A void function, not a task: setpos (a function) calls it, and IEEE
  // 1800-2023 13.4 forbids functions to call tasks.
  function automatic void timer(input logic [6:0] n);
    if (!w_tact) begin w_tact = 1'b1; w_trem = n; end
  endfunction
  task automatic setdone();
    if ((w_tccm & (CSR_DONE | CSR_IE)) == CSR_IE) w_int = 1'b1;
    w_tccm = w_tccm | CSR_DONE;
  endtask

  // dt_setpos: 1 if the unit ran off the reel (its state is then cleared).
  function automatic logic setpos(input int u);
    setpos = 1'b0;
    if (mvd_q[u] && !w_clr[u]) begin
      w_clr[u] = 1'b1;
      w_pos[u] = upd_pos(u);
      if (w_pos[u] < 0 || w_pos[u] > 23'(FWDEZ + EZLIN)) begin
        w_off[u] = 1'b1;
        w_st[u] = 18'd0; w_pos[u] = 23'sd0; w_act[u] = 1'b0;
        setpos = 1'b1;
        if (sel_u == 3'(u) && w_tccm[3:1] != 3'(F_STOP)) begin
          // dt_seterr on the stopped unit
          w_tcst = w_tcst | STA_SEL;
          w_tccm = w_tccm | CSR_ERR;
          if ((w_tccm & CSR_DONE) == 16'd0) timer(7'(CTIME));
        end
      end
    end
  endfunction

  task automatic seterr(input int u, input logic [15:0] e);
    logic [2:0] mot;
    w_tcst = w_tcst | e;
    w_tccm = w_tccm | CSR_ERR;
    if ((w_tccm & CSR_DONE) == 16'd0) timer(7'(CTIME));
    if (u < NDT) begin
      mot = w_st[u][5:3];
      if (mot >= 3'(M_ACCF)) begin
        w_act[u] = 1'b0;
        if (!setpos(u)) begin
          activate(u, 24'(DCTIME));
          w_st[u] = {12'd0, 3'(M_DECF) | {2'b00, mot[0]}, 3'd0};
        end
      end else begin
        w_st[u] = {12'd0, mot, 3'd0};
      end
    end
  endtask

  task automatic stopunit(input int u);
    logic [2:0] mot;
    mot = w_st[u][5:3];
    if (mot != 3'(M_STOP)) begin
      if (mot[2:1] != 2'b01) begin
        if (!setpos(u)) begin
          w_act[u] = 1'b0;
          activate(u, 24'(DCTIME));
          w_st[u] = {12'd0, 2'b01, mot[0], 3'd0};
        end
      end else begin
        w_st[u] = {12'd0, 2'b01, mot[0], 3'd0};
      end
    end
  endtask

  task automatic schedez(input int u, input logic dir);
    activate(u, ltime(dir ? 23'(EZLIN - WSIZE) : 23'(FWDEZ + WSIZE), w_pos[u]));
  endtask

  // dt_newfnc. The block number and the line within the block come from the
  // divider, which worked on this unit's updated position (div_pos).
  task automatic newfnc(input int u, input logic [17:0] newsta);
    logic signed [22:0] oldpos, newpos, base;
    logic [2:0] fnc;
    logic dir, qrez, qfez, ok;
    oldpos = w_pos[u];
    if (!setpos(u)) begin
      w_st[u] = newsta;
      fnc = newsta[2:0];
      dir = newsta[3];
      if (oldpos == w_pos[u]) w_pos[u] = dir ? w_pos[u] - 23'sd1 : w_pos[u] + 23'sd1;
      qrez = w_pos[u] < 23'(EZLIN);
      qfez = w_pos[u] >= 23'(FWDEZ);
      base = w_pos[u] - 23'(relpos_q);          // first line of this block
      if (dir ? qrez : qfez) begin
        seterr(u, STA_END);
      end else begin
        w_sub = 1'b0;
        w_act[u] = 1'b0;
        ok = 1'b1;
        newpos = 23'sd0;
        unique case (fnc)
          3'(F_OFR): newpos = dir ? -23'sd1000 : 23'(FWDEZ + EZLIN + 1000);
          3'(F_SRCH):
            if (dir) newpos = (qfez ? 23'(FWDEZ) : base) - 23'(BLKLN + WSIZE);
            else     newpos = (qrez ? 23'(EZLIN) : base + 23'(LPERB)) + 23'(BLKLN + WSIZE - 1);
          3'(F_READ), 3'(F_WRIT):
            if (qrez || qfez) begin
              newpos = dir ? 23'(FWDEZ - HTLIN - WSIZE) : 23'(EZLIN + HTLIN + WSIZE - 1);
            end else if (relpos_q >= 11'(HTLIN) && relpos_q < 11'(LPERB - HTLIN)) begin
              seterr(u, STA_BLKM);
              ok = 1'b0;
            end else if (dir) begin
              newpos = (relpos_q >= 11'(LPERB - HTLIN) ? base + 23'(LPERB) : base) - 23'(HTLIN + WSIZE);
            end else begin
              newpos = (relpos_q < 11'(HTLIN) ? base : base + 23'(LPERB)) + 23'(HTLIN + WSIZE - 1);
            end
          3'(F_RALL), 3'(F_WALL): begin
            if (qrez || qfez) begin
              newpos = dir ? 23'(FWDEZ - WSIZE) : 23'(EZLIN + WSIZE - 1);
            end else if (dir ? (relpos_q < 11'(LPERB - CSMLN)) : (relpos_q >= 11'(CSMLN))) begin
              seterr(u, STA_BLKM);
              ok = 1'b0;
            end else begin
              newpos = dir ? base + 23'(LPERB - CSMLN - WSIZE) : base + 23'(CSMLN + WSIZE - 1);
            end
            if (ok && fnc == 3'(F_WALL)) timer(7'(CTIME));
          end
          default: begin
            seterr(u, STA_SEL);
            ok = 1'b0;
          end
        endcase
        if (ok) activate(u, ltime(newpos, w_pos[u]));
      end
    end
  endtask

  task automatic newsa(input logic [15:0] newf);
    int u;
    logic [2:0] pm, nf;
    logic nd;
    u = {29'd0, newf[10:8]};
    if (!att(u)) begin
      seterr(u, STA_SEL);
    end else begin
      pm = w_st[u][5:3];
      nf = newf[3:1];
      nd = (newf & CSR_DIR) != 16'd0;
      if (nf == 3'(F_SSEL)) begin
        timer(7'(CTIME));
        stopunit(u);
      end else if (pm == 3'(M_STOP) || (pm[0] == nd && pm < 3'(M_ACCF))) begin
        // start, or restart a decelerating unit in the same direction
        if (!setpos(u)) begin
          w_act[u] = 1'b0;
          activate(u, 24'(ACCTIME));
          w_st[u] = {6'd0, 2'b11, nd, nf, 2'b10, nd, 3'd0};
        end
      end else if (pm[0] != nd) begin                   // reverse
        stopunit(u);
        w_st[u] = {2'b11, nd, nf, 2'b10, nd, 3'd0, w_st[u][5:0]};
      end else if (pm < 3'(M_ATSF)) begin               // accelerating
        w_st[u] = {6'd0, 2'b11, nd, nf, w_st[u][5:0]};
      end else begin
        newfnc(u, {12'd0, 2'b11, nd, nf});
      end
    end
  endtask

  task automatic deselect(input logic [15:0] oldf);
    int u;
    logic [2:0] om;
    u = {29'd0, oldf[10:8]};
    if (u < NDT) begin
      om = w_st[u][5:3];
      if (om >= 3'(M_ATSF)) newfnc(u, {12'd0, om, 3'(F_OFR)});
      else if (om >= 3'(M_ACCF)) w_st[u] = {6'd0, 2'b11, om[0], 3'(F_OFR), w_st[u][5:0]};
    end
  endtask

  // TCCM write (SIMH dt_wr case 1).
  task automatic tccm_write(input logic [15:0] din, input logic bw, input logic odd);
    logic [15:0] data, oldc;
    logic [2:0] fnc;
    int u;
    oldc = w_tccm;
    data = !bw ? din : odd ? {din[7:0], w_tccm[7:0]} : {w_tccm[15:8], din[7:0]};
    if ((data & CSR_IE) == 16'd0) w_int = 1'b0;
    else if ((w_tccm & (CSR_DONE | CSR_IE)) == CSR_DONE && (data & CSR_GO) == 16'd0) w_int = 1'b1;
    w_tccm = (w_tccm & ~CSR_RW) | (data & CSR_RW);
    if ((data & CSR_GO) != 16'd0) begin
      w_tcst = w_tcst & ~STA_ALLERR;
      w_tccm = w_tccm & ~(CSR_ERR | CSR_DONE);
    end else if ((data & CSR_ERR) == 16'd0 && (!bw || odd)) begin
      w_tcst = w_tcst & ~STA_ALLERR;
      w_tccm = w_tccm & ~CSR_ERR;
    end
    if (oldc[10:8] != w_tccm[10:8]) deselect(oldc);
    u = {29'd0, w_tccm[10:8]};
    fnc = w_tccm[3:1];
    if (fnc == 3'(F_STOP)) begin
      timer(7'(CTIME));
      for (int i = 0; i < NDT; i++) stopunit(i);
    end else begin
      if (fnc == 3'(F_WMRK)) seterr(u, STA_ILO);
      if ((w_tccm & CSR_ERR) != 16'd0) begin
        if (u < NDT) stopunit(u);
        setdone();
      end else begin
        newsa(w_tccm);
      end
    end
  endtask

  // Unit service (SIMH dt_svc). Data words move afterwards (w_xk).
  task automatic svc(input int u);
    logic [2:0] mot, fnc;
    logic dir, z;
    logic [17:0] ma, ba;
    logic [7:0] wrd;
    mot = w_st[u][5:3];
    dir = mot[0];
    fnc = w_st[u][2:0];
    w_act[u] = 1'b0;
    unique case (mot[2:1])
      2'b01: begin                                      // decelerating
        if (!setpos(u)) begin
          w_st[u] = w_st[u] >> 6;
          if (w_st[u] != 18'd0) activate(u, 24'(ACCTIME));
        end
      end
      2'b10: newfnc(u, w_st[u] >> 6);                   // accelerating
      2'b11: begin                                      // at speed
        if (!setpos(u)) begin
          if (w_pos[u] < 23'(EZLIN) || w_pos[u] >= 23'(FWDEZ)) begin
            seterr(u, STA_END);
          end else begin
            wrd = 8'(wq_q - 9'd5);                      // (relpos - 30) / 6
            ba = {blk_q, wrd};
            ma = {w_tccm[5:4], w_tcba};
            z = relpos_q >= 11'(HTLIN) && relpos_q < 11'(LPERB - HTLIN);
            unique case (fnc)
              3'(F_SRCH): begin
                w_tcdt = 16'(blk_q);
                schedez(u, dir);
                setdone();
              end
              3'(F_OFR): begin
                w_off[u] = 1'b1;
                w_st[u] = 18'd0; w_pos[u] = 23'sd0;
              end
              3'(F_READ), 3'(F_WRIT): begin
                if (fnc == 3'(F_WRIT) && w_sub) begin
                  w_xk = X_WZERO; w_xba = ba;
                end else if (fnc == 3'(F_READ) && w_sub) begin
                  w_xk = X_NONE;
                end else begin
                  w_xk = (fnc == 3'(F_READ)) ? X_READ : X_WRIT;
                  w_xba = ba; w_xma = ma;
                  w_xnxm = ma >= mem_bytes_i;
                  if (fnc == 3'(F_READ)) w_tcst = w_tcst & ~16'd3;
                end
                if (w_xk != X_NONE && w_xk != X_WZERO && w_xnxm) begin
                  seterr(u, STA_NXM);
                end else begin
                  if (w_xk == X_READ || w_xk == X_WRIT) begin
                    w_tcwc = w_tcwc + 16'd1;
                    w_tcba = w_tcba + 16'd2;
                    if (w_tcba <= 16'd1) w_tccm[5:4] = w_tccm[5:4] + 2'd1;
                    if (w_tcwc == 16'd0) w_sub = 1'b1;
                  end else if (fnc == 3'(F_WRIT) && w_tcwc == 16'd0) begin
                    w_sub = 1'b1;
                  end
                  if (wrd != (dir ? 8'd0 : 8'd255)) activate(u, 24'(WSIZE * 12));
                  else if (w_sub) begin
                    schedez(u, dir);
                    setdone();
                  end else activate(u, 24'((2 * HTLIN + WSIZE) * 12));
                end
              end
              3'(F_RALL): begin
                if ((w_tccm & CSR_DONE) != 16'd0) begin
                  seterr(u, STA_DATM);
                end else begin
                  w_xdir = dir;
                  if (z) begin
                    w_xk = X_RALL; w_xba = ba;
                  end else begin
                    w_xk = X_RHDR;
                    w_xba = {blk_q, 8'd0};
                    w_xdat = (wq_q == 9'd1) ? 18'(blk_q) :
                             (wq_q == 9'd4) ? 18'o77 :
                             (wq_q == 9'(2 * 5 + BSIZE - 1 - 1)) ? comobv(18'(blk_q)) : 18'd0;
                    w_xcs = (wq_q == 9'(2 * 5 + BSIZE - 4 - 1));
                  end
                  activate(u, 24'(WSIZE * 12));
                  setdone();
                end
              end
              default: begin                            // F_WALL
                if ((w_tccm & CSR_DONE) != 16'd0) begin
                  seterr(u, STA_DATM);
                end else begin
                  if (z) begin
                    w_xk = X_WALL; w_xba = ba;
                    w_xdat = {w_tcst[1:0], w_tcdt};
                    if (dir) w_xdat = comobv(w_xdat);
                  end
                  activate(u, 24'(WSIZE * 12));
                  setdone();
                end
              end
            endcase
          end
        end
      end
      default: seterr(u, STA_SEL);
    endcase
  endtask

  task automatic load_w();
    w_tcst = tcst; w_tccm = tccm; w_tcwc = tcwc; w_tcba = tcba; w_tcdt = tcdt;
    w_int = int_q; w_sub = subst_q;
    for (int u = 0; u < NDT; u++) begin
      w_st[u] = st_q[u]; w_pos[u] = pos_q[u]; w_rem[u] = rem_q[u];
      w_act[u] = act_q[u]; w_clr[u] = 1'b0; w_off[u] = off_q[u];
    end
    w_trem = trem_q; w_tact = tact_q;
    w_xk = X_NONE; w_xba = 18'd0; w_xdat = 18'd0; w_xma = 18'd0;
    w_xnxm = 1'b0; w_xdir = 1'b0; w_xcs = 1'b0;
  endtask

  // ------------------------------------------------------------ the clock
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      tcst <= 16'd0; tccm <= CSR_DONE; tcwc <= 16'd0; tcba <= 16'd0; tcdt <= 16'd0;
      int_q <= 1'b0; subst_q <= 1'b0;
      for (int u = 0; u < NDT; u++) begin
        st_q[u] <= 18'd0; pos_q[u] <= 23'(EZLIN); rem_q[u] <= 24'd0; act_q[u] <= 1'b0;
        off_q[u] <= 1'b0; mvd_q[u] <= 1'b0; sub_q[u] <= 4'd0; ulin_q[u] <= 21'd0;
        aq_q[u] <= 11'd0; ar_q[u] <= 13'd0; dq_q[u] <= 11'd0; dr_q[u] <= 13'd0;
      end
      trem_q <= 7'd0; tact_q <= 1'b0;
      qs <= Q_IDLE; trig_q <= 2'd0; tu_q <= 3'd0; wd_q <= 16'd0; wb_q <= 1'b0; wodd_q <= 1'b0;
      dvd_q <= 20'd0; drem_q <= 12'd0; blk_q <= 10'd0; dcnt_q <= 4'd0; relpos_q <= 11'd0;
      wq_q <= 9'd0; xk_q <= X_NONE;
      xma_q <= 18'd0; xnxm_q <= 1'b0; xdir_q <= 1'b0; ci_q <= 8'd0; cs_q <= 6'd0;
      tap_unit_o <= 3'd0; tap_addr_o <= 18'd0; tap_rd_o <= 1'b0; tap_we_o <= 1'b0;
      tap_wdata_o <= 18'd0;
    end else begin
      tap_rd_o <= 1'b0;
      tap_we_o <= 1'b0;
      if (ack_i) int_q <= 1'b0;

      // Time: counts run the event countdowns and the motion counters.
      if (count_i) begin
        for (int u = 0; u < NDT; u++) begin
          if (act_q[u] && rem_q[u] != 24'd0) rem_q[u] <= rem_q[u] - 24'd1;
          mvd_q[u] <= 1'b1;
          if (sub_q[u] == 4'd11) begin
            sub_q[u] <= 4'd0;
            if (ulin_q[u] != 21'h1fffff) ulin_q[u] <= ulin_q[u] + 21'd1;
            if (ulin_q[u] < 21'(ACCTIME / 12)) begin    // + (2 ulin + 1)
              logic [13:0] r;
              r = 14'(ar_q[u]) + 14'({ulin_q[u][11:0], 1'b1});
              if (r >= 14'd5000) begin ar_q[u] <= 13'(r - 14'd5000); aq_q[u] <= aq_q[u] + 11'd1; end
              else ar_q[u] <= 13'(r);
            end
            if (ulin_q[u] < 21'(DCTIME / 12)) begin     // + (6665 - 2 ulin)
              logic [13:0] r;
              r = 14'(dr_q[u]) + 14'd6665 - 14'({ulin_q[u][12:0], 1'b0});
              if (r >= 14'd6666) begin dr_q[u] <= 13'(r - 14'd6666); dq_q[u] <= dq_q[u] + 11'd1; end
              else dr_q[u] <= 13'(r);
            end
          end else begin
            sub_q[u] <= sub_q[u] + 4'd1;
          end
        end
        if (tact_q && trem_q != 7'd0) trem_q <= trem_q - 7'd1;
      end

      // Register reads with side effects.
      if (rd_i && hit_o) begin
        if (rsel == 3'd0) tcst <= sel_ups ? (tcst | STA_UPS) : (tcst & ~STA_UPS);
        if (rsel == 3'd1) tccm <= ((tcst & STA_ALLERR) != 16'd0) ? (tccm | CSR_ERR) : (tccm & ~CSR_ERR);
        if (rsel == 3'd4) begin
          for (int u = 0; u < NDT; u++)
            if (sel_u == 3'(u) && st_q[u][2:0] == 3'(F_RALL)) begin
              int_q <= 1'b0; tccm <= tccm & ~CSR_DONE;
            end
        end
      end

      // Register writes: TCCM starts the sequencer.
      if (we_i && hit_o) begin
        unique case (rsel)
          3'd0: if (!(byte_i && addr_i[0])) tcst <= (tcst & ~16'd3) | (wdata_i & 16'd3);
          3'd1: begin
            wd_q <= wdata_i; wb_q <= byte_i; wodd_q <= addr_i[0];
            trig_q <= 2'd0;
            begin
              int u;
              logic [15:0] nc;
              nc = !byte_i ? wdata_i : addr_i[0] ? {wdata_i[7:0], tccm[7:0]} : {tccm[15:8], wdata_i[7:0]};
              u = {29'd0, nc[10:8]};
              if (u < NDT) dvd_q <= 20'(div_pos(u, 1'b1, nc[11]) - 23'(EZLIN));
              else dvd_q <= 20'd0;
            end
            qs <= Q_DIVB;
          end
          3'd2: tcwc <= byte_i ? {8'd0, wdata_i[7:0]} : wdata_i;
          3'd3: tcba <= byte_i ? {8'd0, wdata_i[7:0]} : wdata_i;
          default: begin
            for (int u = 0; u < NDT; u++)
              if (sel_u == 3'(u) && st_q[u][2:0] == 3'(F_WALL)) begin
                int_q <= 1'b0; tccm <= tccm & ~CSR_DONE;
              end
            tcdt <= byte_i ? {8'd0, wdata_i[7:0]} : wdata_i;
          end
        endcase
      end

      unique case (qs)
        Q_IDLE: begin
          if (bus_reset_i) begin
            trig_q <= 2'd3;
            qs <= Q_RUN;
          end else if (start_evt) begin
            if (due_u) begin
              int u;
              u = {29'd0, due_n};
              trig_q <= 2'd1; tu_q <= due_n;
              dvd_q <= 20'(div_pos(u, st_q[u][5:4] == 2'b10, st_q[u][9]) - 23'(EZLIN));
              qs <= Q_DIVB;
            end else begin
              trig_q <= 2'd2;
              qs <= Q_RUN;
            end
          end
          dcnt_q <= 4'd0;
          drem_q <= 12'd0;
        end

        // (line - end zone) / 1596, ten quotient bits (the quotient of a
        // line on the tape is below 578).
        Q_DIVB: begin
          logic [12:0] r;
          if (dcnt_q == 4'd0) r = {3'd0, dvd_q[19:10]};
          else r = {drem_q, dvd_q[5'd10 - {1'b0, dcnt_q}]};
          if (dcnt_q == 4'd0) begin
            drem_q <= 12'(r);
            dcnt_q <= 4'd1;
          end else begin
            if (r >= 13'(LPERB)) begin
              drem_q <= 12'(r - 13'(LPERB));
              blk_q <= {blk_q[8:0], 1'b1};
            end else begin
              drem_q <= 12'(r);
              blk_q <= {blk_q[8:0], 1'b0};
            end
            if (dcnt_q == 4'd10) begin
              dcnt_q <= 4'd0;
              qs <= Q_DIVW;
            end else dcnt_q <= dcnt_q + 4'd1;
          end
        end

        // relpos / 6, nine quotient bits.
        Q_DIVW: begin
          logic [3:0] r;
          if (dcnt_q == 4'd0) begin
            relpos_q <= 11'(drem_q);
            drem_q <= {10'd0, drem_q[10:9]};
            dcnt_q <= 4'd1;
          end else begin
            r = {drem_q[2:0], relpos_q[4'd9 - dcnt_q]};
            if (r >= 4'd6) begin
              drem_q <= {9'd0, 3'(r - 4'd6)};
              wq_q <= {wq_q[7:0], 1'b1};
            end else begin
              drem_q <= {9'd0, r[2:0]};
              wq_q <= {wq_q[7:0], 1'b0};
            end
            if (dcnt_q == 4'd9) qs <= Q_RUN;
            else dcnt_q <= dcnt_q + 4'd1;
          end
        end

        // The procedure, in one cycle.
        Q_RUN: begin
          load_w();
          unique case (trig_q)
            2'd0: tccm_write(wd_q, wb_q, wodd_q);
            2'd1: svc({29'd0, tu_q});
            2'd2: begin w_tact = 1'b0; setdone(); end
            default: begin                                  // RESET (dt_reset)
              for (int u = 0; u < NDT; u++)
                if (w_st[u][5:4] >= 2'b10) begin
                  if (!setpos(u)) begin
                    w_act[u] = 1'b0;
                    activate(u, 24'(DCTIME));
                    w_st[u] = {12'd0, 2'b01, w_st[u][3], 3'd0};
                  end
                end
              w_tcst = 16'd0; w_tcwc = 16'd0; w_tcba = 16'd0; w_tcdt = 16'd0;
              w_tccm = CSR_DONE; w_int = 1'b0;
            end
          endcase
          tcst <= w_tcst; tccm <= w_tccm; tcwc <= w_tcwc; tcba <= w_tcba; tcdt <= w_tcdt;
          int_q <= w_int; subst_q <= w_sub;
          for (int u = 0; u < NDT; u++) begin
            st_q[u] <= w_st[u]; pos_q[u] <= w_pos[u]; rem_q[u] <= w_rem[u];
            act_q[u] <= w_act[u]; off_q[u] <= w_off[u];
            if (w_clr[u]) begin
              mvd_q[u] <= 1'b0; sub_q[u] <= 4'd0; ulin_q[u] <= 21'd0;
              aq_q[u] <= 11'd0; ar_q[u] <= 13'd0; dq_q[u] <= 11'd0; dr_q[u] <= 13'd0;
            end
          end
          trem_q <= w_trem; tact_q <= w_tact;
          xk_q <= w_xk; xma_q <= w_xma; xnxm_q <= w_xnxm; xdir_q <= w_xdir;
          tap_unit_o <= tu_q; tap_addr_o <= w_xba;
          unique case (w_xk)
            X_READ, X_RALL: begin tap_rd_o <= 1'b1; qs <= Q_TRD; end
            X_WRIT: qs <= Q_MRD;
            X_WZERO: begin tap_we_o <= 1'b1; tap_wdata_o <= 18'd0; tcdt <= 16'd0; qs <= Q_IDLE; end
            X_WALL: begin tap_we_o <= 1'b1; tap_wdata_o <= w_xdat; qs <= Q_IDLE; end
            X_RHDR: if (w_xcs) begin
                      tap_rd_o <= 1'b1; ci_q <= 8'd0; cs_q <= 6'o77; qs <= Q_CSUMX;
                    end else begin
                      tcdt <= 16'(w_xdir ? comobv(w_xdat) : w_xdat);
                      tcst <= (w_tcst & ~16'd3) | 16'((w_xdir ? comobv(w_xdat) : w_xdat) >> 16);
                      qs <= Q_IDLE;
                    end
            default: qs <= Q_IDLE;
          endcase
        end

        Q_TRD: qs <= Q_TRDX;                              // tape word on tap_rdata_i
        Q_TRDX: begin
          if (xk_q == X_READ) begin
            tcdt <= tap_rdata_i[15:0];                    // memory write below
          end else begin                                  // read all, data zone
            logic [17:0] d;
            d = xdir_q ? comobv(tap_rdata_i) : tap_rdata_i;
            tcdt <= d[15:0];
            tcst <= (tcst & ~16'd3) | {14'd0, d[17:16]};
          end
          qs <= Q_IDLE;
        end
        Q_MRD: begin                                      // write: memory word to tape
          tcdt <= dma_rdata_i;
          tap_we_o <= 1'b1;
          tap_wdata_o <= {2'b00, dma_rdata_i};
          qs <= Q_IDLE;
        end

        // Read-all checksum word: dt_csum over the block's 256 words.
        Q_CSUMX: begin
          logic [17:0] w;
          logic [5:0] c;
          logic [17:0] d;
          w = ~tap_rdata_i;
          c = cs_q ^ w[17:12] ^ w[11:6] ^ w[5:0];
          cs_q <= c;
          ci_q <= ci_q + 8'd1;
          if (ci_q == 8'd255) begin
            d = {c, 12'd0};
            if (xdir_q) d = comobv(d);
            tcdt <= d[15:0];
            tcst <= (tcst & ~16'd3) | {14'd0, d[17:16]};
            qs <= Q_IDLE;
          end else begin
            tap_addr_o <= tap_addr_o + 18'd1;
            tap_rd_o <= 1'b1;
          end
        end
        default: qs <= Q_IDLE;
      endcase
    end
  end
  /* verilator lint_on BLKSEQ */

  // Memory port: a read stores the tape word, a write fetches memory.
  assign dma_addr_o = xma_q[15:1];
  assign dma_we_o = (qs == Q_TRDX) && (xk_q == X_READ) && !xnxm_q;
  assign dma_wdata_o = tap_rdata_i[15:0];
endmodule

`endif
