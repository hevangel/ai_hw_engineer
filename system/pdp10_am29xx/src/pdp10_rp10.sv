`timescale 1ns/1ps
// RP10 disk control (device 250) with eight RP03 drives on a DF10 data
// channel, following SIMH's kx10_dp.c and kx10_df.c, the oracle.
//
// The DF10 has its own port on core (the KA10's memories had four ports;
// a data channel used one). It runs a channel program of control words at
// the initial control word address (ICWA) from DATAO: a word with a
// non-zero left half is IOWD -count,,address-1 (address 0 skips the
// words), one with a zero left half jumps to its right half, and a zero
// word (or a jump to itself) ends the program. At the end it writes the
// control word (CCW,,CDA) to ICWA+1.
//
// A drive is an RP03 (406 cylinders, 20 surfaces, 10 sectors of 128 words),
// its pack the host's image in SIMH's format (one 64-bit word per 36-bit
// word). A read asks for the word at a registered address and takes it a
// cycle later; a write is a strobe. Header writing is off, as SIMH's
// default (WRITE HEADER is ILLEGAL WRITE and DATAI shows WRITE HEADER
// LOCK).
//
// Timing is SIMH's, in counts: 150 from DATAO to the drive's first
// service, 50 to the first word of a sector, 25 per word; a seek moves 100
// cylinders per 4,000 counts while more than 100 away, 10 per 1,000 while
// more than 9, then 1 per 500. Services fall due at a tick word as in the
// rest of the I/O. A service that references core holds the processor:
// busy_o makes the microcode wait in the word after the tick until the
// channel has finished, so the service is one step as in SIMH. When more
// than one drive is due at a check they run in unit order (ASSUMPTION, as
// A17 for the TD10).
//
// Only the first control (250) is built; SIMH also has a second at 254
// with no drives (A20).
`ifndef PDP10_RP10_SV
`define PDP10_RP10_SV

module pdp10_rp10 (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [2:0]  op_i,
    input  logic [6:0]  dev_i,
    input  logic [35:0] wdata_i,
    output logic [35:0] rdata_o,
    output logic        sel_o,          // dev_i is 250
    output logic        irq_o,
    output logic [2:0]  lvl_o,
    input  logic [7:0]  att_i,          // a pack is on the drive
    input  logic [7:0]  wprt_i,         // the drive is write-protected
    output logic [26:0] rd_addr_o,      // {unit, word on the pack}
    input  logic [35:0] rd_data_i,      // word at rd_addr_o, a cycle later
    output logic        wr_o,
    output logic [26:0] wr_addr_o,
    output logic [35:0] wr_data_o,
    output logic [17:0] ch_addr_o,      // DF10 core port
    input  logic [35:0] ch_rdata_i,
    output logic        ch_we_o,
    output logic [35:0] ch_wdata_o,
    input  logic [18:0] mem_size_i,
    input  logic [31:0] now_i,          // count before this word
    input  logic [1:0]  count_i,
    input  logic        evchk_i,
    output logic        busy_o          // the channel holds the processor
);

  `include "pdp10_defs.svh"

  localparam logic [6:0] DEV_DP = 7'o052;     // 250

  // Commands (DATAO bits 0-2).
  localparam logic [2:0] C_RD = 3'd0, C_WR = 3'd1, C_RV = 3'd2, C_WH = 3'd3,
                         C_SK = 3'd4, C_CL = 3'd5, C_NO = 3'd6, C_RC = 3'd7;
  // RP03 geometry.
  localparam int NSECT = 10, NSURF = 20, NCYL = 406;

  // Drive status (CONI, with the DF10 status).
  localparam logic [26:0] S_BUSY = 27'o20, S_SUF = 27'o100, S_SEC = 27'o200,
                          S_ILLCMD = 27'o400, S_ILLWR = 27'o1000, S_NOTRDY = 27'o2000,
                          S_PRT = 27'o4000, S_NXM = 27'o10000, S_SRC = 27'o40000,
                          S_ENDCYL = 27'o200000, S_SRCDONE = 27'o400000,
                          S_NODRV = 27'o4000000;
  localparam logic [26:0] CLRMSK = 27'o177710, CLRMSK2 = 27'o176000000;
  // DF10 status bits.
  localparam logic [17:0] D_PIEN = 18'o10, D_BUSY = 18'o20, D_CCW = 18'o40;

  // ---------------------------------------------------------------- state
  logic [17:0] dfst, cia, ccw, wcr, cda;
  logic [35:0] buf_q;
  logic        irq;
  logic [2:0]  lvl;
  logic [2:0]  cur;                    // dp_cur_unit
  logic [4:0]  scnt;                   // DATAI's sector counter
  logic        init_q;

  // Per drive: SIMH's UFLAGS (command, sector, surface, cylinder, seek
  // done, seeking, done), STATUS, CUR_CYL, DATAPTR and its buffer state,
  // and the event.
  logic [2:0]  u_cmd  [8];
  logic [3:0]  u_sect [8];
  logic [4:0]  u_surf [8];
  logic [8:0]  u_cyl  [8];
  logic        u_sdone[8];
  logic        u_sst  [8];
  logic        u_done [8];
  logic [26:0] u_stat [8];
  logic [9:0]  u_ccyl [8];
  logic [7:0]  u_dptr [8];
  logic        u_bufv [8];
  logic [16:0] u_da   [8];             // sector being transferred
  logic        u_act  [8];
  logic [31:0] u_due  [8];

  wire [31:0] now_ev = now_i + 32'(count_i);

  // ---------------------------------------------------------------- service engine
  typedef enum logic [4:0] {
    P_IDLE, P_PICK, P_SEC, P_EC2, P_EC3, P_RDW, P_RDW2, P_WRW2, P_XEND, P_FILL,
    P_SECW, P_CLR, P_RES,
    D_READ, D_RD2, D_WRITE, D_WR2, D_FETCH, D_FJMP, D_RET1, D_FIN
  } st_t;
  st_t         st, ret_st, fcont, fin_ret;
  logic [2:0]  su;                     // drive being serviced
  logic [31:0] chk_now;
  logic        r_q;                    // result of the last DF10 operation
  logic [17:0] fin_flags;

  // Lowest drive due at the check (P_PICK), or at this tick (to start).
  logic       due_any, tick_due;
  logic [2:0] due_u;
  always_comb begin
    due_any = 1'b0; due_u = 3'd0; tick_due = 1'b0;
    for (int i = 7; i >= 0; i--) begin
      if (u_act[i] && chk_now >= u_due[i]) begin due_any = 1'b1; due_u = 3'(i); end
      if (u_act[i] && now_ev >= u_due[i]) tick_due = 1'b1;
    end
  end

  assign busy_o = (st != P_IDLE);
  assign sel_o  = (dev_i == DEV_DP);
  assign irq_o  = irq;
  assign lvl_o  = lvl;

  // Drive word address of a sector and word.
  function automatic logic [23:0] dwa(input logic [16:0] da, input logic [7:0] w);
    dwa = {da, 7'd0} + 24'(w);
  endfunction

  // CONI and DATAI.
  wire [4:0] scnt_use = (scnt > 5'd20) ? 5'd0 : scnt;
  logic [9:0] c;
  always_comb begin
    rdata_o = 36'd0;
    c = u_ccyl[cur];
    if (op_i == IOF_DATAI) begin
      rdata_o = {cur, 33'd0} | 36'o1000000 | 36'o2000;      // WRITE HEADER LOCK, RP03
      if (att_i[cur]) begin
        rdata_o = rdata_o | 36'o20000000 | (36'(c[7:0]) << 25);
        if (c[8]) rdata_o = rdata_o | 36'o4000;
        rdata_o = rdata_o | ((36'(scnt_use) << 13) & 36'o760000);
        if (!u_sst[cur]) rdata_o = rdata_o | 36'o40000000;   // ON CYLINDER
        if (wprt_i[cur]) rdata_o = rdata_o | 36'o2000000 | 36'o1000000;
      end
      for (int i = 0; i < 8; i++) if (u_sdone[i]) rdata_o = rdata_o | (36'o400 >> i);
    end else begin
      rdata_o = {18'd0, dfst} | {9'd0, u_stat[cur]};
    end
  end

  // CONO's effect on the channel's control word: a stop (finish) and a
  // store of the control word each write CCW,,CDA to ICWA+1, counting CDA
  // on if words remain (SIMH df10_writecw).
  wire        io = (op_i != IOF_NONE) && sel_o;
  wire        cono = io && op_i == IOF_CONO;
  logic       cono_cw;
  logic [17:0] cono_cda;
  always_comb begin
    cono_cw = cono && (wdata_i[4] || wdata_i[5]);
    cono_cda = cda;
    if (cono && wdata_i[4] && wcr != 18'd0) cono_cda = cono_cda + 18'd1;
    if (cono && wdata_i[5] && wcr != 18'd0) cono_cda = cono_cda + 18'd1;
  end

  // Core port: the DF10's reference in this state.
  logic        ch_rd_nxm;
  always_comb begin
    ch_addr_o = 18'd0;
    ch_we_o = 1'b0;
    ch_wdata_o = 36'd0;
    unique case (st)
      D_FETCH, D_FJMP: ch_addr_o = ccw;
      D_RD2: ch_addr_o = cda + 18'd1;
      D_WR2: begin
        ch_addr_o = cda + 18'd1;
        ch_wdata_o = buf_q;
        ch_we_o = (cda != 18'd0) && ({1'b0, cda} <= mem_size_i) &&
                  ({1'b0, cda + 18'd1} < mem_size_i);
      end
      D_FIN: begin
        ch_addr_o = {cia[17:1], 1'b1};
        ch_wdata_o = {ccw, cda + ((wcr != 18'd0) ? 18'd1 : 18'd0)};
        ch_we_o = ({1'b0, cia[17:1], 1'b1} < mem_size_i);
      end
      default: ;
    endcase
    // CONO's control-word writes (stop, store CCW) come from the I/O path.
    if (st == P_IDLE && cono_cw) begin
      ch_addr_o = {cia[17:1], 1'b1};
      ch_wdata_o = {ccw, cono_cda};
      ch_we_o = ({1'b0, cia[17:1], 1'b1} < mem_size_i);
    end
    ch_rd_nxm = ({1'b0, ch_addr_o} >= mem_size_i);
  end

  // Next position after a sector (SIMH: on the last sector of the last
  // surface END OF CYLINDER is set and the position is left as it was).
  // Returns END OF CYLINDER.
  function automatic logic advance(input logic [3:0] sc, input logic [4:0] sf,
                                   output logic [3:0] nsc, output logic [4:0] nsf);
    nsc = sc; nsf = sf; advance = 1'b0;
    if (32'(sc) + 1 >= NSECT) begin
      if (32'(sf) + 1 >= NSURF) advance = 1'b1;
      else begin nsc = 4'd0; nsf = sf + 5'd1; end
    end else nsc = sc + 4'd1;
  endfunction

  // Process a control word read from core (SIMH df10_fetch's loop body).
  task automatic fetch_word(input logic [35:0] w);
    if (w[35:18] == 18'd0) begin
      if (w[17:0] == 18'd0 || w[17:0] == ccw) begin
        fin_flags <= 18'd0; fin_ret <= ret_st; st <= D_FIN;
      end else begin
        ccw <= w[17:0];
        st <= D_FJMP;
      end
    end else begin
      wcr <= w[35:18];
      cda <= w[17:0];
      ccw <= ccw + 18'd1;
      st <= fcont;
    end
  endtask

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      dfst <= 18'd0; cia <= 18'd0; ccw <= 18'd0; wcr <= 18'd0; cda <= 18'd0;
      buf_q <= 36'd0; irq <= 1'b0; lvl <= 3'd0; cur <= 3'd0; scnt <= 5'd0;
      init_q <= 1'b0;
      st <= P_IDLE; ret_st <= P_IDLE; fcont <= P_IDLE; fin_ret <= P_IDLE;
      su <= 3'd0; chk_now <= 32'd0; r_q <= 1'b0; fin_flags <= 18'd0;
      rd_addr_o <= 27'd0; wr_o <= 1'b0; wr_addr_o <= 27'd0; wr_data_o <= 36'd0;
      for (int i = 0; i < 8; i++) begin
        u_cmd[i] <= C_RD; u_sect[i] <= 4'd0; u_surf[i] <= 5'd0; u_cyl[i] <= 9'd0;
        u_sdone[i] <= 1'b0; u_sst[i] <= 1'b0; u_done[i] <= 1'b0; u_stat[i] <= 27'd0;
        u_ccyl[i] <= 10'd0; u_dptr[i] <= 8'd0; u_bufv[i] <= 1'b0; u_da[i] <= 17'd0;
        u_act[i] <= 1'b0; u_due[i] <= 32'd0;
      end
    end else begin
      wr_o <= 1'b0;
      // A pack mounted before the run: SIMH's dp_attach leaves the drive
      // with SEEK DONE (its attention bit) set.
      if (!init_q) begin
        init_q <= 1'b1;
        for (int i = 0; i < 8; i++) if (att_i[i]) begin u_sdone[i] <= 1'b1; u_cmd[i] <= C_NO; end
      end

      // ------------------------------------------------------------ I/O
      if (io) begin
        logic [17:0] s;
        logic        q, ir;
        logic [2:0]  lv;
        s = dfst; ir = irq; lv = lvl;
        unique case (op_i)
          IOF_CONI: ;
          IOF_DATAI: if (att_i[cur]) scnt <= scnt_use + 5'd1;
          IOF_CONO: begin
            logic [26:0] us;
            logic        any;
            us = u_stat[cur];
            ir = 1'b0;
            s = (s & ~18'o7) | {15'd0, wdata_i[2:0]};
            if (wdata_i[4]) begin                       // stop the channel
              u_act[cur] <= 1'b0;
              s = s & ~D_BUSY;
              s = s | D_PIEN;
              if (s[2:0] != 3'd0) begin ir = 1'b1; lv = s[2:0]; end
              us = us & ~S_BUSY;
            end
            us = us & ~(wdata_i[26:0] & CLRMSK);
            if (wdata_i[11]) us = us & ~CLRMSK2;
            if (wdata_i[5]) s = s | D_CCW;               // store control word
            if (wdata_i[4] || wdata_i[5]) cda <= cono_cda;
            if (wdata_i[3]) begin
              u_done[cur] <= 1'b0;
              any = 1'b0;
              for (int i = 0; i < 8; i++) if (u_sdone[i]) any = 1'b1;
              if (!any) s = s & ~D_PIEN;
              else begin
                s = s | D_PIEN;
                if (s[2:0] != 3'd0) begin ir = 1'b1; lv = s[2:0]; end
              end
            end
            if (u_done[cur] && !wdata_i[3]) begin
              s = s | D_PIEN;
              if (s[2:0] != 3'd0) begin ir = 1'b1; lv = s[2:0]; end
            end
            u_stat[cur] <= us;
          end
          IOF_DATAO: begin
            if ((dfst & D_BUSY) != 18'd0) u_stat[cur] <= u_stat[cur] | S_ILLCMD;
            else begin
              logic [2:0]  u, cm;
              logic [8:0]  cy;
              logic [26:0] us;
              logic        start, sd;
              ir = 1'b0;
              s = s & ~(D_PIEN | D_CCW);
              u = wdata_i[32:30];
              cm = wdata_i[35:33];
              cur <= u;
              us = u_stat[u];
              if ((us & S_NOTRDY) == 27'd0)
                us = us & ~(S_SUF | S_SEC | S_SRC | S_NXM | S_ILLWR | S_NODRV | S_NOTRDY |
                            S_ILLCMD | S_ENDCYL | S_SRCDONE);
              cy = {wdata_i[16], wdata_i[29:22]};
              start = 1'b0;
              unique case (cm)
                C_WH, C_WR, C_RD, C_RV: begin
                  if (cm == C_WH || (cm == C_WR && wprt_i[u])) begin
                    u_done[u] <= 1'b1;
                    us = us | S_ILLWR;
                    s = s | D_PIEN;
                    if (s[2:0] != 3'd0) begin ir = 1'b1; lv = s[2:0]; end
                  end else if (!att_i[u]) begin
                    u_done[u] <= 1'b1;
                    us = us | S_NOTRDY;
                    s = s | D_PIEN;
                    if (s[2:0] != 3'd0) begin ir = 1'b1; lv = s[2:0]; end
                  end else begin
                    u_cmd[u] <= cm; u_surf[u] <= wdata_i[21:17]; u_sect[u] <= wdata_i[15:12];
                    u_cyl[u] <= cy; u_sdone[u] <= 1'b0; u_sst[u] <= 1'b0; u_done[u] <= 1'b0;
                    u_dptr[u] <= 8'd0; u_bufv[u] <= 1'b0;
                    cia <= {9'd0, wdata_i[8:1], 1'b0};
                    ccw <= {9'd0, wdata_i[8:1], 1'b0};
                    wcr <= 18'd0;
                    s = s | D_BUSY;
                    us = us | S_BUSY;
                    start = 1'b1;
                  end
                end
                C_SK, C_RC: begin
                  us = us | S_NOTRDY;
                  if (att_i[u]) begin
                    u_cmd[u] <= cm; u_surf[u] <= 5'd0; u_sect[u] <= 4'd0;
                    u_cyl[u] <= (cm == C_RC) ? 9'd0 : cy;
                    u_sdone[u] <= 1'b0; u_sst[u] <= 1'b1; u_done[u] <= 1'b0;
                    start = 1'b1;
                  end
                end
                default: begin                           // CL, NO
                  sd = 1'b0;
                  if (cm == C_CL) u_done[u] <= 1'b0;
                  for (int i = 0; i < 8; i++) begin
                    if (cm == C_CL && wdata_i[8 - i]) u_sdone[i] <= 1'b0;
                    else if (u_sdone[i]) sd = 1'b1;
                  end
                  if (sd) begin
                    s = s | D_PIEN;
                    if (s[2:0] != 3'd0) begin ir = 1'b1; lv = s[2:0]; end
                  end
                end
              endcase
              u_stat[u] <= us;
              // DATAO reads its word first, so the drive counts from now_ev.
              if (start && !u_act[u]) begin u_act[u] <= 1'b1; u_due[u] <= now_ev + 32'd150; end
            end
          end
          default: ;
        endcase
        dfst <= s; irq <= ir; lvl <= lv;
      end

      // ------------------------------------------------------------ service
      unique case (st)
        P_IDLE: if (evchk_i && tick_due) begin chk_now <= now_ev; st <= P_PICK; end

        P_PICK: if (!due_any) st <= P_IDLE;
        else begin
          logic [2:0] u;
          u = due_u;
          su <= u;
          u_act[u] <= 1'b0;
          unique case (u_cmd[u])
            C_SK, C_RC: begin
              st <= P_PICK;
              if (u_sst[u]) begin
                logic signed [10:0] diff;
                logic signed [10:0] sg;
                logic        fin;
                logic [9:0]  nc;
                diff = $signed({2'b0, u_cyl[u]}) - $signed({1'b0, u_ccyl[u]});
                sg = (diff < 0) ? -11'sd1 : 11'sd1;
                fin = 1'b0;
                nc = u_ccyl[u];
                if (diff == 0) fin = 1'b1;
                else if (diff < 10 && diff > -10) begin
                  nc = 10'(32'(u_ccyl[u]) + 32'(sg));
                  if (nc > 10'(NCYL)) begin fin = 1'b1; nc = 10'(NCYL); end
                  else begin u_act[u] <= 1'b1; u_due[u] <= chk_now + 32'd500; end
                end else if (diff > 100 || diff < -100) begin
                  nc = 10'(32'(u_ccyl[u]) + 32'(sg) * 100);
                  u_act[u] <= 1'b1; u_due[u] <= chk_now + 32'd4000;
                end else begin
                  nc = 10'(32'(u_ccyl[u]) + 32'(sg) * 10);
                  u_act[u] <= 1'b1; u_due[u] <= chk_now + 32'd1000;
                end
                u_ccyl[u] <= nc;
                if (fin) begin
                  u_sdone[u] <= 1'b1; u_sst[u] <= 1'b0;
                  u_stat[u] <= u_stat[u] & ~S_NOTRDY;
                  if ((dfst & D_BUSY) == 18'd0) begin
                    dfst <= dfst | D_PIEN;
                    if (dfst[2:0] != 3'd0) begin irq <= 1'b1; lvl <= dfst[2:0]; end
                  end
                end
              end
            end
            C_RD, C_RV, C_WR: begin
              if (!u_bufv[u]) st <= P_SEC;
              else if (u_cmd[u] == C_WR) begin ret_st <= P_WRW2; st <= D_READ; end
              else st <= P_RDW;
            end
            default: st <= P_PICK;
          endcase
        end

        // Start of a sector: the checks, then the position.
        P_SEC: begin
          logic [26:0] us;
          us = u_stat[su] | S_SRCDONE;
          if ((us & S_ENDCYL) != 27'd0) begin
            if (u_cmd[su] == C_WR) begin ret_st <= P_EC2; st <= D_READ; end
            else begin
              u_done[su] <= 1'b1; us = us & ~S_BUSY;
              fin_flags <= 18'd0; fin_ret <= P_PICK; st <= D_FIN;
            end
          end else begin
            if (32'(u_sect[su]) >= NSECT) begin us = us & ~S_BUSY; us = us | S_SEC; end
            if (32'(u_surf[su]) >= NSURF) begin us = us & ~S_BUSY; us = us | S_SUF; end
            if ({1'b0, u_cyl[su]} != u_ccyl[su]) begin us = us & ~S_BUSY; us = us | S_SRC; end
            if ((us & S_BUSY) == 27'd0) begin
              u_done[su] <= 1'b1;
              fin_flags <= 18'd0; fin_ret <= P_PICK; st <= D_FIN;
            end else begin
              u_da[su] <= 17'((32'(u_cyl[su]) * NSURF + 32'(u_surf[su])) * NSECT + 32'(u_sect[su]));
              u_bufv[su] <= 1'b1;
              u_dptr[su] <= 8'd0;
              if (u_cmd[su] != C_WR) begin
                logic [3:0] nsc;
                logic [4:0] nsf;
                if (advance(u_sect[su], u_surf[su], nsc, nsf)) us = us | S_ENDCYL;
                u_sect[su] <= nsc; u_surf[su] <= nsf;
              end
              u_act[su] <= 1'b1; u_due[su] <= chk_now + 32'd50;
              st <= P_PICK;
            end
          end
          u_stat[su] <= us;
        end
        P_EC2: if (r_q) begin ret_st <= P_EC3; st <= D_READ; end else st <= P_EC3;
        P_EC3: begin
          u_done[su] <= 1'b1;
          u_stat[su] <= u_stat[su] & ~S_BUSY;
          fin_flags <= 18'd0; fin_ret <= P_PICK; st <= D_FIN;
        end

        // One word: pack to core, or core to pack.
        P_RDW: begin rd_addr_o <= {su, dwa(u_da[su], u_dptr[su])}; st <= P_RDW2; end
        P_RDW2: begin buf_q <= rd_data_i; ret_st <= P_XEND; st <= D_WRITE; end
        P_WRW2: begin
          wr_o <= 1'b1;
          wr_addr_o <= {su, dwa(u_da[su], u_dptr[su])};
          wr_data_o <= buf_q;
          st <= P_XEND;
        end
        P_XEND: begin
          logic [7:0] n;
          n = u_dptr[su] + 8'd1;
          u_dptr[su] <= n;
          if (n >= 8'd128 || !r_q) begin
            if (u_cmd[su] == C_WR) st <= (n >= 8'd128) ? P_SECW : P_FILL;
            else st <= P_CLR;
          end else st <= P_RES;
        end
        // The rest of a short sector is written as zeros.
        P_FILL: begin
          wr_o <= 1'b1;
          wr_addr_o <= {su, dwa(u_da[su], u_dptr[su])};
          wr_data_o <= 36'd0;
          u_dptr[su] <= u_dptr[su] + 8'd1;
          if (u_dptr[su] == 8'd127) st <= P_SECW;
        end
        P_SECW: begin
          logic [3:0] nsc;
          logic [4:0] nsf;
          u_stat[su] <= u_stat[su] | S_SRCDONE |
                        (advance(u_sect[su], u_surf[su], nsc, nsf) ? S_ENDCYL : 27'd0);
          u_sect[su] <= nsc; u_surf[su] <= nsf;
          st <= P_CLR;
        end
        P_CLR: begin u_dptr[su] <= 8'd0; u_bufv[su] <= 1'b0; st <= P_RES; end
        P_RES: begin
          if (r_q) begin u_act[su] <= 1'b1; u_due[su] <= chk_now + 32'd25; end
          else begin
            u_stat[su] <= u_stat[su] & ~(S_SRCDONE | S_ENDCYL | S_BUSY);
            u_done[su] <= 1'b1;
          end
          st <= P_PICK;
        end

        // -------------------------------------------------------- DF10
        // df10_read: the next word from core into buf_q.
        D_READ: if (wcr == 18'd0) begin fcont <= D_RD2; st <= D_FETCH; end else st <= D_RD2;
        D_RD2: begin
          logic [17:0] n;
          n = wcr + 18'd1;
          wcr <= n;
          st <= (n == 18'd0) ? D_FETCH : D_RET1;
          fcont <= D_RET1;
          if (cda != 18'd0) begin
            if ({1'b0, cda} > mem_size_i) begin
              fin_flags <= 18'o10000; fin_ret <= ret_st; st <= D_FIN;
            end else begin
              cda <= cda + 18'd1;
              if (ch_rd_nxm) begin fin_flags <= 18'o10000; fin_ret <= ret_st; st <= D_FIN; end
              else buf_q <= ch_rdata_i;
            end
          end else buf_q <= 36'd0;
        end
        // df10_write: buf_q to the next word of core.
        D_WRITE: if (wcr == 18'd0) begin fcont <= D_WR2; st <= D_FETCH; end else st <= D_WR2;
        D_WR2: begin
          logic [17:0] n;
          n = wcr + 18'd1;
          wcr <= n;
          st <= (n == 18'd0) ? D_FETCH : D_RET1;
          fcont <= D_RET1;
          if (cda != 18'd0) begin
            if ({1'b0, cda} > mem_size_i) begin
              fin_flags <= 18'o10000; fin_ret <= ret_st; st <= D_FIN;
            end else begin
              cda <= cda + 18'd1;
              if (ch_rd_nxm) begin fin_flags <= 18'o10000; fin_ret <= ret_st; st <= D_FIN; end
            end
          end
        end
        // df10_fetch: the control word at CCW (SIMH's first read reports
        // a missing word with flags 12, its later ones with 1 << 12).
        D_FETCH: if (ch_rd_nxm) begin fin_flags <= 18'd12; fin_ret <= ret_st; st <= D_FIN; end
                 else fetch_word(ch_rdata_i);
        D_FJMP:  if (ch_rd_nxm) begin fin_flags <= 18'o10000; fin_ret <= ret_st; st <= D_FIN; end
                 else fetch_word(ch_rdata_i);
        D_RET1: begin r_q <= 1'b1; st <= ret_st; end
        // df10_finish_op: channel idle, flags, control word to ICWA+1,
        // interrupt. The operation it ends returns 0.
        D_FIN: begin
          logic [17:0] s;
          s = (dfst & ~D_BUSY) | fin_flags | D_PIEN;
          dfst <= s;
          if (wcr != 18'd0) cda <= cda + 18'd1;
          if (s[2:0] != 3'd0) begin irq <= 1'b1; lvl <= s[2:0]; end
          r_q <= 1'b0;
          st <= fin_ret;
        end
        default: st <= P_IDLE;
      endcase
    end
  end
endmodule

`endif
