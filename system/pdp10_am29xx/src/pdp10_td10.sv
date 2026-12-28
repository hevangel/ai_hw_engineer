`timescale 1ns/1ps
// TD10 DECtape control (devices 320 DTC and 324 DTS) with eight TU55/TU56
// transports, following SIMH's kx10_dt.c, the oracle.
//
// The tape image is host memory, one 36-bit word per (unit, block, word):
// 578 blocks of 128 words, as SIMH's 18b/36b format. A read asks for the
// word at a registered address and loads it one cycle later; a write is a
// one-cycle strobe. Each transport moves through SIMH's states: end zone,
// block number, checksum, 128 data words, checksum, block number, with
// SIMH's times (15,000 counts per word, 30,000 per mark word, 150,000 for
// the end zone, start, stop and turn-around).
//
// Status register A (CONI 320, set by CONO 320): flag PIA 0-2, data PIA
// 3-5, function 6-8, unit 9-11, reverse 15, forward 16. Status register B
// (CONI/CONO 324): the 36-bit register of kx10_dt.c, enables in bits 30-35
// for the flags in bits 12-17; CONI adds FLAG REQUEST (bit 1). The data
// request interrupt (device 324) uses the data PIA, everything else the
// flag PIA.
//
// Event timing follows the rest of the I/O (pdp10_io.sv): a unit's service
// falls due a number of counts after it was scheduled and runs at the next
// tick word. ASSUMPTION: when two transports fall due at the same check,
// SIMH runs them in queue order; here the lower unit number goes first and
// the second runs in the next cycle (the word after a tick never counts),
// so both still precede the interrupt check. A third in the same check
// runs at the next tick.
`ifndef PDP10_TD10_SV
`define PDP10_TD10_SV

module pdp10_td10 (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [2:0]  op_i,
    input  logic [6:0]  dev_i,
    input  logic [35:0] wdata_i,
    output logic [35:0] rdata_o,
    output logic        sel_o,          // dev_i is 320 or 324
    output logic        rkeep_o,        // DATAI 324: no data
    output logic        firq_o,         // flag request (device 320)
    output logic [2:0]  flvl_o,
    output logic        dirq_o,         // data request (device 324)
    output logic [2:0]  dlvl_o,
    input  logic [7:0]  att_i,          // a tape is on the transport
    output logic [19:0] rd_addr_o,      // {unit, block, word}
    input  logic [35:0] rd_data_i,      // word at rd_addr_o, a cycle later
    output logic        wr_o,
    output logic [19:0] wr_addr_o,
    output logic [35:0] wr_data_o,
    input  logic [31:0] now_i,          // count before this word
    input  logic [1:0]  count_i,
    input  logic        evchk_i
);

  `include "pdp10_defs.svh"

  localparam logic [6:0] DEV_DTC = 7'o064;    // 320
  localparam logic [6:0] DEV_DTS = 7'o065;    // 324

  localparam int WRDTIM = 15000;

  // Function codes (status A bits 6-8).
  localparam logic [2:0] F_MOVE = 3'd0, F_RALL = 3'd1, F_SRCH = 3'd2, F_READ = 3'd3,
                         F_WMRK = 3'd4, F_WALL = 3'd5, F_WBLK = 3'd6, F_WRIT = 3'd7;
  // Transport states.
  localparam logic [2:0] S_FEND = 3'd0, S_FBLK = 3'd1, S_FCHK = 3'd2, S_BLOCK = 3'd3,
                         S_RCHK = 3'd4, S_RBLK = 3'd5, S_REND = 3'd7;

  // Status register B bits.
  localparam logic [35:0] B_PARENB = 36'o400000000000, B_TIMENB = 36'o200000000000,
                          B_JOBENB = 36'o100000000000, B_ILLENB = 36'o040000000000,
                          B_ENDENB = 36'o020000000000, B_MISENB = 36'o010000000000,
                          B_DLY = 36'o004000000000, B_ACT = 36'o002000000000,
                          B_SPD = 36'o001000000000, B_BLK = 36'o000400000000,
                          B_REV = 36'o000200000000, B_DAT = 36'o000100000000,
                          B_FIN = 36'o000040000000, B_CHK = 36'o000020000000,
                          B_IDL = 36'o000010000000, B_BLKRD = 36'o000004000000,
                          B_STOP = 36'o000001000000, B_PAR = 36'o000000400000,
                          B_MIS = 36'o000000200000, B_DONE = 36'o000000100000,
                          B_ILL = 36'o000000040000, B_END = 36'o000000020000,
                          B_BLKMIS = 36'o000000010000, B_INCBLK = 36'o000000001000,
                          B_MRKERR = 36'o000000000200, B_SELERR = 36'o000000000100,
                          B_FLGREQ = 36'o000000000002, B_DATREQ = 36'o000000000001;
  localparam logic [35:0] B_ERRS = B_PAR | B_MIS | B_ILL | B_END | B_INCBLK | B_MRKERR;
  // Status register A bits.
  localparam logic [17:0] A_RVDRV = 18'o100000, A_FWDRV = 18'o200000;

  logic [17:0] dtsa;
  logic [35:0] dtsb, dtdb;
  logic        firq, dirq;
  logic [2:0]  flvl, dlvl;
  logic        ld_pend;            // dtdb takes rd_data_i this cycle

  // Per transport: SIMH's CMD (function, stop/start/reverse requests) and
  // DSTATE (state, motion, direction, word, block), and its event.
  logic [2:0]  u_fnc   [8];
  logic        u_fstop [8];
  logic        u_fstart[8];
  logic        u_frev  [8];
  logic [2:0]  u_st    [8];
  logic        u_mot   [8];
  logic        u_rev   [8];
  logic [6:0]  u_wrd   [8];
  logic [9:0]  u_blk   [8];
  logic        u_act   [8];
  logic [31:0] u_due   [8];

  wire [31:0] now_ev = now_i + 32'(count_i);
  wire [2:0]  cur    = dtsa[11:9];

  // A check window: the tick word and the word after it.
  logic        chk_q;
  logic [31:0] chk_now_q;
  wire         chk_open = evchk_i || chk_q;
  wire [31:0]  chk_now  = evchk_i ? now_ev : chk_now_q;

  // Lowest unit due in this window.
  logic       svc;
  logic [2:0] su;
  always_comb begin
    svc = 1'b0;
    su = 3'd0;
    for (int i = 7; i >= 0; i--)
      if (chk_open && u_act[i] && chk_now >= u_due[i]) begin
        svc = 1'b1;
        su = 3'(i);
      end
  end

  assign sel_o   = (dev_i == DEV_DTC) || (dev_i == DEV_DTS);
  assign firq_o  = firq;
  assign flvl_o  = flvl;
  assign dirq_o  = dirq;
  assign dlvl_o  = dlvl;

  always_comb begin
    rdata_o = 36'd0;
    rkeep_o = 1'b0;
    if (dev_i == DEV_DTC) begin
      if (op_i == IOF_DATAI) rdata_o = dtdb;
      else rdata_o = {18'd0, dtsa};
    end else if (dev_i == DEV_DTS) begin
      if (op_i == IOF_DATAI) rkeep_o = 1'b1;
      else rdata_o = dtsb | (((dtsb & 36'o770000 & (dtsb >> 18)) != 36'd0) ? B_FLGREQ : 36'd0);
    end
  end

  wire io = (op_i != IOF_NONE) && sel_o;

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      dtsa <= 18'd0; dtsb <= 36'd0; dtdb <= 36'd0;
      firq <= 1'b0; dirq <= 1'b0; flvl <= 3'd0; dlvl <= 3'd0;
      ld_pend <= 1'b0; chk_q <= 1'b0; chk_now_q <= 32'd0;
      rd_addr_o <= 20'd0; wr_o <= 1'b0; wr_addr_o <= 20'd0; wr_data_o <= 36'd0;
      for (int i = 0; i < 8; i++) begin
        u_fnc[i] <= F_MOVE; u_fstop[i] <= 1'b0; u_fstart[i] <= 1'b0; u_frev[i] <= 1'b0;
        u_st[i] <= S_FEND; u_mot[i] <= 1'b0; u_rev[i] <= 1'b0; u_wrd[i] <= 7'd0;
        u_blk[i] <= 10'd0; u_act[i] <= 1'b0; u_due[i] <= 32'd0;
      end
    end else begin
      wr_o <= 1'b0;
      ld_pend <= 1'b0;
      if (ld_pend) dtdb <= rd_data_i;
      chk_q <= evchk_i;
      if (evchk_i) chk_now_q <= now_ev;

      if (io) begin
        // ---------------------------------------------------------- I/O
        logic [17:0] a;
        logic [35:0] b;
        logic        fi, di;
        logic [2:0]  fl;
        a = dtsa; b = dtsb; fi = firq; di = dirq; fl = flvl;
        unique case ({dev_i == DEV_DTS, op_i})
          {1'b0, IOF_CONI}, {1'b1, IOF_CONI}, {1'b1, IOF_DATAI}, {1'b1, IOF_DATAO}: ;
          {1'b0, IOF_CONO}: begin
            fi = 1'b0; di = 1'b0;
            a[8:0] = wdata_i[8:0];
            b = 36'd0;
            begin
              logic quit;
              quit = 1'b0;
              if (wdata_i[12]) begin                       // deselect
                a[11:9] = 3'd0;
                for (int i = 0; i < 8; i++) u_fnc[i] <= F_MOVE;
                if (!wdata_i[13]) quit = 1'b1;
              end
              if (!quit && wdata_i[13]) begin              // select
                logic [2:0] i;
                a[11:9] = a[11:9] | wdata_i[11:9];
                i = a[11:9];
                if (!att_i[i]) begin
                  b = b | B_ILL | B_SELERR;
                  b = b & ~B_IDL;
                  quit = 1'b1;
                end else begin
                if (!u_act[i]) begin u_act[i] <= 1'b1; u_due[i] <= now_i + 32'd1000; end
                if (u_mot[i]) begin
                  unique case (u_st[i])
                    S_FEND, S_REND: b = b | B_END | B_IDL;
                    S_FBLK, S_RBLK: b = b | B_BLK | B_IDL;
                    S_RCHK, S_FCHK: b = b | B_CHK | B_IDL;
                    S_BLOCK:        b = b | B_DAT;
                    default: ;
                  endcase
                end else b = b | B_IDL;
                end
              end
              if (!quit && wdata_i[17:15] != 3'd0) begin   // stop, reverse, forward
                logic [2:0] i;
                logic       rv;
                i = a[11:9];
                rv = u_rev[i];
                if (!att_i[i]) begin
                  b = b | B_ILL;
                  b = b & ~B_IDL;
                end else if (wdata_i[17]) begin
                  if (u_mot[i]) u_fstop[i] <= 1'b1;
                  a = a & ~(A_FWDRV | A_RVDRV);
                end else begin
                  logic frev;
                  frev = u_frev[i];
                  u_fstop[i] <= 1'b0;
                  if (!u_mot[i]) begin
                    u_fstart[i] <= 1'b1;
                    b = b | B_DLY;
                    // Not re-timed if the select above just started it.
                    if (!u_act[i] && !wdata_i[13]) begin
                      u_act[i] <= 1'b1; u_due[i] <= now_i + 32'd10000;
                    end
                  end
                  a = a & ~(A_FWDRV | A_RVDRV);
                  unique case (wdata_i[16:15])
                    2'b10: if (rv) begin frev = 1'b1; a = a | A_RVDRV; end
                           else a = a | A_FWDRV;
                    2'b01: if (!rv) begin frev = 1'b1; a = a | A_RVDRV; end
                           else a = a | A_FWDRV;
                    2'b11: begin frev = 1'b1; a = a | (rv ? A_FWDRV : A_RVDRV); end
                    default: ;
                  endcase
                  u_frev[i] <= frev;
                end
              end
            end
          end
          {1'b0, IOF_DATAI}, {1'b0, IOF_DATAO}: begin
            if (op_i == IOF_DATAO) dtdb <= wdata_i;
            b = b & ~B_DATREQ;
            di = 1'b0;
          end
          {1'b1, IOF_CONO}: begin
            fi = 1'b0; di = 1'b0;
            if (wdata_i[1])                                // stop all others
              for (int i = 0; i < 8; i++)
                if (3'(i) != cur && u_mot[i]) u_fstop[i] <= 1'b1;
            b = {wdata_i[17:12], 12'd0, 18'd0} | (wdata_i[0] ? B_STOP : 36'd0);
          end
          default: ;
        endcase
        dtsa <= a; dtsb <= b; firq <= fi; dirq <= di; flvl <= fl;
      end else if (svc) begin
        // --------------------------------------------------- unit service
        // SIMH dt_svc for unit su; the next event is relative to now.
        logic [17:0] a;
        logic [35:0] b, d;
        logic        fi, di;
        logic [2:0]  fl, dl;
        logic [2:0]  fn, st;
        logic        fstop, fstart, frev, mot, rv, act;
        logic [6:0]  wd;
        logic [9:0]  bk;
        logic [31:0] dly;
        logic        is_cur;
        logic        rd, wr;
        logic [19:0] addr;
        a = dtsa; b = dtsb; d = 36'd0;
        fi = firq; di = dirq; fl = flvl; dl = dlvl;
        fn = u_fnc[su]; st = u_st[su];
        fstop = u_fstop[su]; fstart = u_fstart[su]; frev = u_frev[su];
        mot = u_mot[su]; rv = u_rev[su]; wd = u_wrd[su]; bk = u_blk[su];
        act = 1'b0; dly = 32'd0;
        is_cur = (cur == su);
        rd = 1'b0; wr = 1'b0;
        addr = {su, bk, wd};

        if (mot) begin
          if (fstop) begin
            // Stop: the tape coasts into the next block.
            act = 1'b1; dly = 32'(WRDTIM * 10);
            fstop = 1'b0;
            mot = 1'b0;
            st = S_BLOCK; wd = 7'o100;
            if (rv) begin
              if (bk == 10'd0) begin st = S_FEND; wd = 7'd0; end
              else bk = bk - 10'd1;
            end else if (bk <= 10'o1100) bk = bk + 10'd1;
          end else if (frev) begin
            act = 1'b1; dly = 32'(WRDTIM * 10);
            frev = 1'b0;
            rv = !rv;
          end else begin
            if (is_cur) b = (b | B_SPD) & ~(B_DLY | B_IDL);
            if (rv) begin
              if (is_cur) begin
                b = b | B_REV;
                a = (a & ~A_FWDRV) | A_RVDRV;
              end
              unique case (st)
                S_FEND: begin
                  fstop = 1'b1;
                  b = (b | B_END) & ~B_IDL;
                  if ((b & B_ENDENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                  act = 1'b1; dly = 32'(WRDTIM * 10);
                end
                S_FBLK: begin
                  logic [9:0] w;
                  act = 1'b1; dly = 32'(WRDTIM);
                  w = bk - 10'd1;
                  wd = 7'd0;
                  // Block 0 (SIMH's word goes to -1) also ends in the end zone.
                  if (w == 10'd0 || bk == 10'd0) begin st = S_FEND; bk = 10'd0; end
                  else begin st = S_RBLK; bk = w; end
                  b = (b & ~B_CHK) | B_IDL;
                  if ((b & B_STOP) != 0) a[8:6] = 3'd0;
                  unique case (fn)
                    F_MOVE, F_SRCH, F_WBLK, F_WALL, F_RALL, F_WRIT, F_READ: begin
                      if (fn == F_WALL || fn == F_RALL || fn == F_WRIT || fn == F_READ ||
                          (b & B_STOP) != 0) begin
                        fn = F_MOVE;
                        b = b | B_DONE;
                        if ((b & B_JOBENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                        b = b & ~B_STOP;
                      end
                    end
                    F_WMRK: begin
                      b = b | B_ILL;
                      if ((b & B_ILLENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    end
                    default: ;
                  endcase
                  if ((b & B_ERRS) != 0) fstop = 1'b1;
                  if (is_cur) fn = a[8:6];
                end
                S_FCHK: begin
                  act = 1'b1; dly = 32'(WRDTIM * 2);
                  st = S_FBLK; wd = 7'd0;
                  b = (b & ~(B_DAT | B_FIN)) | B_CHK;
                end
                S_BLOCK: begin
                  logic [6:0] w;
                  act = 1'b1; dly = 32'(WRDTIM);
                  b = b | B_DAT;
                  w = wd;
                  if (w == 7'd0) begin
                    st = S_FCHK;
                    wd = 7'd0;
                    b = (b & ~B_DAT) | B_FIN;
                  end else wd = w - 7'd1;
                  unique case (fn)
                    F_WMRK: begin
                      b = b | B_ILL;
                      if ((b & B_ILLENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    end
                    F_RALL, F_READ: if ((b & B_STOP) == 0) rd = 1'b1;
                    F_WRIT, F_WALL: begin
                      if ((b & B_STOP) == 0) begin
                        // dt_getword(&data, word != 0)
                        di = 1'b0;
                        if ((b & B_DATREQ) != 0) b = b | B_MIS;
                        else begin
                          d = dtdb;
                          if (w != 7'd0) begin
                            b = b | B_DATREQ;
                            if (a[5:3] != 3'd0) begin di = 1'b1; dl = a[5:3]; end
                          end
                        end
                      end else d = dtdb;
                      wr = 1'b1;
                    end
                    default: ;
                  endcase
                  if (w == 7'd0) b = (b & ~B_DAT) | B_FIN;
                end
                S_RCHK: begin
                  act = 1'b1; dly = 32'(WRDTIM * 2);
                  st = S_BLOCK; wd = 7'o177;
                  if ((b & B_STOP) != 0) a[8:6] = 3'd0;
                  if (is_cur) fn = a[8:6];
                  b = b & ~B_BLKRD;
                  unique case (fn)
                    F_WRIT, F_WALL: begin
                      b = b | B_DATREQ;
                      if (a[5:3] != 3'd0) begin di = 1'b1; dl = a[5:3]; end
                    end
                    F_SRCH: begin
                      b = (b | B_DONE) & ~B_STOP;
                      if ((b & B_JOBENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    end
                    F_WMRK: begin
                      b = b | B_ILL;
                      if ((b & B_ILLENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    end
                    default: ;
                  endcase
                  if ((b & B_ERRS) != 0) fstop = 1'b1;
                end
                S_RBLK: begin
                  act = 1'b1; dly = 32'(WRDTIM * 2);
                  d = {26'd0, bk};
                  st = S_RCHK; wd = 7'o177;
                  b = (b & ~B_END) | B_BLKRD;
                  if (is_cur) fn = a[8:6];
                  unique case (fn)
                    F_RALL, F_SRCH: begin
                      // dt_putword(&data)
                      di = 1'b0;
                      if ((b & B_DATREQ) != 0) b = b | B_MIS;
                      else begin
                        dtdb <= d;
                        b = b | B_DATREQ;
                        if (a[5:3] != 3'd0) begin di = 1'b1; dl = a[5:3]; end
                      end
                    end
                    F_WALL, F_WBLK: begin
                      di = 1'b0;
                      if ((b & B_DATREQ) != 0) b = b | B_MIS;
                    end
                    default: ;
                  endcase
                end
                S_REND: begin
                  act = 1'b1; dly = 32'(WRDTIM * 10);
                  bk = bk - 10'd1;
                  st = S_RBLK; wd = 7'd0;
                end
                default: ;
              endcase
            end else begin
              if (is_cur) begin
                b = b & ~B_REV;
                a = (a & ~A_RVDRV) | A_FWDRV;
              end
              unique case (st)
                S_FEND: begin
                  act = 1'b1; dly = 32'(WRDTIM * 10);
                  st = S_FBLK; bk = 10'd0; wd = 7'd0;
                  b = b & ~B_IDL;
                end
                S_FBLK: begin
                  act = 1'b1; dly = 32'(WRDTIM * 2);
                  b = (b & ~B_END) | B_BLKRD;
                  st = S_FCHK; wd = 7'd0;
                  d = {26'd0, bk};
                  if (is_cur) fn = a[8:6];
                  unique case (fn)
                    F_RALL, F_SRCH: begin
                      di = 1'b0;
                      if ((b & B_DATREQ) != 0) b = b | B_MIS;
                      else begin
                        dtdb <= d;
                        b = b | B_DATREQ;
                        if (a[5:3] != 3'd0) begin di = 1'b1; dl = a[5:3]; end
                      end
                    end
                    F_WALL, F_WBLK: begin
                      di = 1'b0;
                      if ((b & B_DATREQ) != 0) b = b | B_MIS;
                    end
                    F_WMRK: begin
                      b = b | B_ILL;
                      if ((b & B_ILLENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    end
                    default: ;
                  endcase
                end
                S_FCHK: begin
                  act = 1'b1; dly = 32'(WRDTIM * 2);
                  b = b & ~B_BLKRD;
                  st = S_BLOCK;
                  if ((b & B_STOP) != 0) a[8:6] = 3'd0;
                  if (is_cur) fn = a[8:6];
                  unique case (fn)
                    F_WRIT, F_WALL: begin
                      b = b | B_DATREQ;
                      if (a[5:3] != 3'd0) begin di = 1'b1; dl = a[5:3]; end
                    end
                    F_SRCH: begin
                      b = (b | B_DONE) & ~B_STOP;
                      if ((b & B_JOBENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    end
                    F_WMRK: begin
                      b = b | B_ILL;
                      if ((b & B_ILLENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    end
                    default: ;
                  endcase
                  if ((b & B_ERRS) != 0) fstop = 1'b1;
                end
                S_BLOCK: begin
                  logic [6:0] w;
                  act = 1'b1; dly = 32'(WRDTIM);
                  w = wd;
                  b = b | B_DAT;
                  if (w == 7'o177) begin
                    st = S_RCHK;
                    b = b | B_FIN;
                  end else wd = w + 7'd1;
                  unique case (fn)
                    F_WMRK: begin
                      b = b | B_ILL;
                      if ((b & B_ILLENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    end
                    F_RALL, F_READ: begin
                      if ((b & B_STOP) == 0) rd = 1'b1;
                      else fn = F_MOVE;
                    end
                    F_WRIT: begin
                      if ((b & B_STOP) == 0) begin
                        di = 1'b0;
                        if ((b & B_DATREQ) != 0) b = b | B_MIS;
                        else begin
                          d = dtdb;
                          if (w != 7'o177) begin
                            b = b | B_DATREQ;
                            if (a[5:3] != 3'd0) begin di = 1'b1; dl = a[5:3]; end
                          end
                        end
                      end else begin
                        fn = F_MOVE;
                        d = dtdb;
                      end
                      wr = 1'b1;
                    end
                    default: ;
                  endcase
                  if (w == 7'o177) b = (b & ~B_DAT) | B_FIN;
                end
                S_RCHK: begin
                  act = 1'b1; dly = 32'(WRDTIM * 2);
                  st = S_RBLK; wd = 7'd0;
                  b = (b & ~(B_DAT | B_FIN)) | B_CHK;
                end
                S_RBLK: begin
                  logic [9:0] w;
                  act = 1'b1; dly = 32'(WRDTIM * 2);
                  b = (b & ~B_CHK) | B_IDL;
                  if (is_cur) fn = a[8:6];
                  w = bk + 10'd1;
                  bk = w;
                  if (w > 10'o1101) begin st = S_REND; wd = 7'o177; end
                  else begin st = S_FBLK; wd = 7'd0; end
                  if ((b & B_STOP) != 0) a[8:6] = 3'd0;
                  if (fn == F_WALL || fn == F_RALL || fn == F_WRIT || fn == F_READ ||
                      fn == F_WMRK || (b & B_STOP) != 0) begin
                    fn = F_MOVE;
                    b = b | B_DONE;
                    if ((b & B_JOBENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                    b = b & ~B_STOP;
                  end
                  if ((b & B_ERRS) != 0) fstop = 1'b1;
                end
                S_REND: begin
                  fstop = 1'b1;
                  b = (b & ~B_IDL) | B_END;
                  if ((b & B_ENDENB) != 0) begin fi = 1'b1; fl = a[2:0]; end
                  act = 1'b1; dly = 32'(WRDTIM * 10);
                end
                default: ;
              endcase
            end
          end
        end else if (fstart) begin
          act = 1'b1; dly = 32'(WRDTIM * 10);
          fstart = 1'b0;
          fn = is_cur ? a[8:6] : F_MOVE;
          mot = 1'b1;
          if (frev) begin frev = 1'b0; rv = !rv; end
        end

        // Data words: a read loads dtdb a cycle later (dt_putword); a
        // write stores the word at the position before it advanced.
        if (rd) begin
          di = 1'b0;
          if ((b & B_DATREQ) != 0) b = b | B_MIS;
          else begin
            rd_addr_o <= addr;
            ld_pend <= 1'b1;
            b = b | B_DATREQ;
            if (a[5:3] != 3'd0) begin di = 1'b1; dl = a[5:3]; end
          end
        end
        if (wr) begin
          wr_o <= 1'b1;
          wr_addr_o <= addr;
          wr_data_o <= d;
        end

        dtsa <= a; dtsb <= b; firq <= fi; dirq <= di; flvl <= fl; dlvl <= dl;
        u_fnc[su] <= fn; u_st[su] <= st; u_fstop[su] <= fstop; u_fstart[su] <= fstart;
        u_frev[su] <= frev; u_mot[su] <= mot; u_rev[su] <= rv; u_wrd[su] <= wd;
        u_blk[su] <= bk; u_act[su] <= act;
        if (act) u_due[su] <= chk_now + dly;
      end
    end
  end

endmodule

`endif
