`timescale 1ns/1ps
// RF11 fixed-head disk controller (177460-177476, vector 204, BR5) with two
// RS11 platters, and RK11 cartridge disk controller (177400-177412, vector
// 220, BR5) with one RK05 drive (unit 0). Both move data by NPR (DMA)
// through a memory port of their own. Register behaviour and timing follow
// SIMH pdp11_rf.c and pdp11_rk.c, the reference model:
//
// * RF11: GO schedules the transfer for when the platter reaches the
//   addressed word. The rotational position is (count / 10) mod 2048, where
//   count is the processor's instruction count (SIMH sim_gtime with
//   rf_time = 10). The whole word count then moves in one burst (SIMH
//   rf_burst = 1).
// * RK11: GO schedules the transfer 10 counts per cylinder of seek plus 10
//   (rk_swait = rk_rwait = 10); the whole transfer moves at once.
//
// The disk surfaces live on the host side of a simple word port (dsk_*):
// a read request is answered on dsk_rdata_i in the next cycle.
//
// ASSUMPTION A13: while a controller transfers, it holds the processor
// (hold_o) so the burst and the DONE interrupt happen between two counts,
// as SIMH's event service does. A real NPR device interleaves its cycles
// with the processor's.
// ASSUMPTION A14: RKDS reports sector counter 0 (SIMH draws it from rand());
// the RK11 format (FMT) and inhibit-increment (INH) modes are not modelled,
// and drives 1-7 are present but not attached. First Edition UNIX uses
// none of these.
`ifndef PDP11_DISK_SV
`define PDP11_DISK_SV

module pdp11_disk #(
    parameter int RF_WORDS = 524288,          // 2 platters (SIMH "set rf 2p")
    parameter int RK_WORDS = 203 * 2 * 12 * 256,
    // Simulated time at power-up, in counts. It sets the RF11 rotational
    // position the first transfer starts from.
    // ASSUMPTION A16: SIMH's simulated time is 16667 when the first
    // instruction runs (its line-clock calibration starts the clock at
    // 1/60 s), so the platter starts at word (16667 / 10) mod 2048.
    parameter longint TIME0 = 16667
) (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        bus_reset_i,
    input  logic [15:0] addr_i,
    input  logic        we_i,
    input  logic        byte_i,
    input  logic [15:0] wdata_i,
    output logic [15:0] rdata_o,
    output logic        hit_o,
    input  logic        count_i,
    input  logic [17:0] mem_bytes_i,          // installed memory, bytes
    // interrupts (both BR5; RK above RF in SIMH's order)
    output logic        rk_req_o,
    output logic        rf_req_o,
    input  logic        rk_ack_i,
    input  logic        rf_ack_i,
    // NPR memory port and processor hold; a due transfer waits while
    // another controller holds the processor (defer_i)
    input  logic        defer_i,
    output logic        hold_o,
    output logic [14:0] dma_addr_o,           // word address
    output logic        dma_we_o,
    output logic [15:0] dma_wdata_o,
    input  logic [15:0] dma_rdata_i,
    // host disk port
    input  logic        rf_attached_i,
    input  logic        rk_attached_i,
    output logic        dsk_unit_o,           // 0 = RF, 1 = RK0
    output logic [21:0] dsk_addr_o,           // word address on the disk
    output logic        dsk_rd_o,
    output logic        dsk_we_o,
    output logic [15:0] dsk_wdata_o,
    input  logic [15:0] dsk_rdata_i
);
  // ---------------------------------------------------------------- time
  logic [39:0] now_q;
  // RF11 rotational position, (now_q / 10) mod 2048 as SIMH's GET_POS,
  // kept by a divide-by-ten prescaler and a word counter instead of a
  // divider (now_q advances by at most one count per cycle).
  logic [3:0]  rf_sub_q;
  logic [10:0] rf_pos;

  // ---------------------------------------------------------------- RF11
  localparam logic [15:0] RFCS_ERR = 16'o100000, RFCS_FRZ = 16'o040000,
      RFCS_WCHK = 16'o020000, RFCS_NED = 16'o004000, RFCS_WLK = 16'o002000,
      RFCS_DONE = 16'o000200, RFCS_IE = 16'o000100, RFCS_W = 16'o000176;
  localparam logic [15:0] RFDAE_ALLERR = 16'o176000, RFDAE_NXM = 16'o002000,
      RFDAE_R = 16'o176677, RFDAE_W = 16'o000677;

  logic [15:0] rf_cs, rf_wc, rf_cma, rf_da, rf_dae, rf_dbr, rf_maint;
  logic [1:0]  rf_func;
  logic        rf_busy, rf_req;
  logic [39:0] rf_due;
  wire [21:0]  rf_dafull = {rf_dae[5:0], rf_da};
  wire         rf_ned = (32'(rf_dafull) >= RF_WORDS);
  // Dynamic CS bits (SIMH update_rfcs): NED from the address, FRZ from DAE
  // errors, ERR from any error.
  logic [15:0] rf_cs_rd;
  always_comb begin
    rf_cs_rd = rf_cs & ~(RFCS_NED | RFCS_FRZ | RFCS_ERR);
    if (rf_ned) rf_cs_rd |= RFCS_NED;
    if ((rf_dae & RFDAE_ALLERR) != 16'd0) rf_cs_rd |= RFCS_FRZ;
    if ((rf_cs_rd & 16'o076000) != 16'd0) rf_cs_rd |= RFCS_ERR;
  end

  // ---------------------------------------------------------------- RK11
  localparam logic [15:0] RKER_WCE = 16'o000001, RKER_NXS = 16'o000040,
      RKER_NXC = 16'o000100, RKER_NXM = 16'o002000,
      RKER_PGE = 16'o004000, RKER_WLK = 16'o020000, RKER_OVR = 16'o040000,
      RKER_DRE = 16'o100000, RKER_IMP = 16'o177743, RKER_HARD = 16'o177740;
  localparam logic [15:0] RKCS_REAL = 16'o026776, RKCS_RW = 16'o006576,
      RKCS_SCP = 16'o020000, RKCS_FMT = 16'o002000, RKCS_SSE = 16'o000400;
  localparam logic [2:0] F_CTLRESET = 3'd0, F_WRITE = 3'd1, F_READ = 3'd2,
      F_SEEK = 3'd4, F_RCHK = 3'd5, F_DRVRESET = 3'd6, F_WLK = 3'd7;

  logic [15:0] rkcs, rker, rkwc, rkba, rkda, rkds_id;
  logic [8:0]  rkintq;                  // bit 0 controller, bit d+1 drive d
  logic        rk_int;
  logic        rk_busy, rk_swlk;        // drive 0 activity and soft lock
  logic [2:0]  rk_ufunc;
  logic [7:0]  rk_cyl;                  // drive 0 cylinder
  logic [39:0] rk_due;

  logic [15:0] rkcs_rd;
  always_comb begin
    rkcs_rd = rkcs & RKCS_REAL;
    if (rker != 16'd0) rkcs_rd |= 16'o100000;
    if ((rker & RKER_HARD) != 16'd0) rkcs_rd |= 16'o040000;
  end
  wire [2:0] rk_drv = rkda[15:13];
  wire [3:0] rk_sect = rkda[3:0];
  wire [7:0] rk_cy = rkda[12:5];
  wire [15:0] rkds_rd = rkds_id | 16'o004400 | (rk_drv == 3'd0 ?
      ((rk_attached_i ? 16'o000200 : 16'd0) | (!rk_busy ? 16'o000100 : 16'd0) |
       (rk_swlk ? 16'o000040 : 16'd0)) : 16'o000100) |
      ((rk_sect == 4'd0) ? 16'o000020 : 16'd0);

  // ---------------------------------------------------------------- bus
  wire sel_rf = (addr_i[15:4] == 12'(16'o177460 >> 4));
  wire sel_rk = (addr_i[15:4] == 12'(16'o177400 >> 4)) && (addr_i[3:1] <= 3'd5);
  assign hit_o = sel_rf || sel_rk;

  always_comb begin
    rdata_o = 16'd0;
    if (sel_rf) begin
      unique case (addr_i[3:1])
        3'd0: rdata_o = rf_cs_rd;
        3'd1: rdata_o = rf_wc;
        3'd2: rdata_o = rf_cma;
        3'd3: rdata_o = rf_da;
        3'd4: rdata_o = rf_dae & RFDAE_R;
        3'd5: rdata_o = rf_dbr;
        3'd6: rdata_o = rf_maint;
        default: rdata_o = {5'd0, rf_pos};
      endcase
    end
    if (sel_rk) begin
      unique case (addr_i[3:1])
        3'd0: rdata_o = rkds_rd;
        3'd1: rdata_o = rker & RKER_IMP;
        3'd2: rdata_o = rkcs_rd;
        3'd3: rdata_o = rkwc;
        3'd4: rdata_o = rkba;
        default: rdata_o = rkda;
      endcase
    end
  end

  // Byte-write merge (SIMH: (reg & 0377) | (data << 8) for the odd byte).
  function automatic logic [15:0] merge(input logic [15:0] old, input logic [15:0] d,
                                        input logic bw, input logic odd);
    if (!bw) merge = d;
    else if (odd) merge = {d[7:0], old[7:0]};
    else merge = {old[15:8], d[7:0]};
  endfunction

  // ---------------------------------------------------------------- transfer engine
  typedef enum logic [2:0] {X_IDLE, X_RFRUN, X_RFDATA, X_RKRUN, X_RKDATA, X_RKPAD, X_DONE}
      xstate_t;
  xstate_t xs;
  logic [17:0] x_ma;            // byte address
  logic [21:0] x_da;            // disk word address
  logic [16:0] x_left;          // RK words still to move
  logic [16:0] x_cnt;           // RK words moved
  logic [16:0] x_pad;           // RK zero words to the end of the sector
  logic        x_rk;            // the transfer belongs to the RK11

  wire [17:0] rf_ma_full = {rf_cs[5:4], rf_cma};
  wire        x_nxm = (x_ma >= mem_bytes_i);

  // RK disk address of the selected sector.
  wire [21:0] rk_da_words = 22'((32'(rkda[12:4]) * 12 + 32'(rk_sect)) * 256);

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      now_q <= 40'(TIME0);
      rf_sub_q <= 4'(TIME0 % 10);
      rf_pos <= 11'((TIME0 / 10) % 2048);
      rf_cs <= RFCS_DONE; rf_wc <= 16'd0; rf_cma <= 16'd0; rf_da <= 16'd0;
      rf_dae <= 16'd0; rf_dbr <= 16'd0; rf_maint <= 16'd0; rf_func <= 2'd0;
      rf_busy <= 1'b0; rf_req <= 1'b0; rf_due <= 40'd0;
      rkcs <= 16'o200; rker <= 16'd0; rkwc <= 16'd0; rkba <= 16'd0; rkda <= 16'd0;
      rkds_id <= 16'd0; rkintq <= 9'd0; rk_int <= 1'b0; rk_busy <= 1'b0;
      rk_swlk <= 1'b0; rk_ufunc <= 3'd0; rk_cyl <= 8'd0; rk_due <= 40'd0;
      xs <= X_IDLE; x_ma <= 18'd0; x_da <= 22'd0; x_left <= 17'd0; x_cnt <= 17'd0;
      x_pad <= 17'd0;
      hold_o <= 1'b0; x_rk <= 1'b0;
      dsk_unit_o <= 1'b0; dsk_addr_o <= 22'd0; dsk_rd_o <= 1'b0; dsk_we_o <= 1'b0;
      dsk_wdata_o <= 16'd0;
    end else begin
      now_q <= now_q + {39'd0, count_i};
      if (count_i) begin
        if (rf_sub_q == 4'd9) begin
          rf_sub_q <= 4'd0;
          rf_pos <= rf_pos + 11'd1;
        end else begin
          rf_sub_q <= rf_sub_q + 4'd1;
        end
      end
      dsk_rd_o <= 1'b0;
      dsk_we_o <= 1'b0;

      if (rf_ack_i) rf_req <= 1'b0;
      if (rk_ack_i) begin
        // SIMH rk_inta: take the lowest queued request; the request line
        // comes back if more are queued.
        logic [8:0] q;
        q = rkintq;
        for (int i = 8; i >= 0; i--) if (rkintq[i]) q = rkintq & ~(9'd1 << i);
        rkintq <= q;
        rk_int <= (q != 9'd0);
        if (rkintq[0]) rkds_id <= {rk_drv, 13'd0};
        else for (int i = 8; i >= 1; i--) if (rkintq[i]) rkds_id <= {3'(i - 1), 13'd0};
      end

      // ------------------------------------------------ transfer engine
      unique case (xs)
        X_IDLE: begin
          if (defer_i) begin
            // the TC11 has the memory port
          end else if (rk_busy && now_q >= rk_due) begin
            rk_busy <= 1'b0;
            if (rk_ufunc == F_SEEK) begin
              rkcs <= rkcs | RKCS_SCP;
              if (rkcs[6]) begin
                rkintq <= rkintq | 9'b10;
                if (rkcs[7]) rk_int <= 1'b1;
              end else begin
                rkintq <= 9'd0; rk_int <= 1'b0;
              end
            end else if (!rk_attached_i) begin
              rker <= rker | RKER_DRE;
              xs <= X_DONE;
              x_rk <= 1'b1;
              hold_o <= 1'b1;
            end else begin
              // wc = 0200000 - rkwc, trimmed at the end of the disk.
              logic [16:0] wc;
              wc = 17'h10000 - {1'b0, rkwc};
              if (32'(rk_da_words) + 32'(wc) > RK_WORDS) begin
                wc = 17'(RK_WORDS - 32'(rk_da_words));
                rker <= rker | RKER_OVR;
              end
              x_left <= wc;
              x_cnt <= 17'd0;
              x_ma <= {rkcs[5:4], rkba};
              x_da <= rk_da_words;
              hold_o <= 1'b1;
              x_rk <= 1'b1;
              xs <= X_RKRUN;
            end
          end else if (rf_busy && now_q >= rf_due) begin
            rf_busy <= 1'b0;
            hold_o <= 1'b1;
            x_rk <= 1'b0;
            x_ma <= rf_ma_full;
            x_da <= rf_dafull;
            xs <= rf_attached_i ? X_RFRUN : X_DONE;
          end
        end

        // RF11 burst (SIMH rf_svc). One word per pass; a read takes a
        // second cycle for the disk data.
        X_RFRUN: begin
          if (32'(x_da) >= RF_WORDS) begin
            xs <= X_DONE;                          // NED comes from the address
            rf_da <= x_da[15:0]; rf_dae <= {rf_dae[15:6], x_da[21:16]};
            rf_cma <= x_ma[15:0]; rf_cs <= {rf_cs[15:6], x_ma[17:16], rf_cs[3:0]};
          end else if (rf_func == 2'd2) begin      // read
            dsk_unit_o <= 1'b0; dsk_addr_o <= x_da; dsk_rd_o <= 1'b1;
            xs <= X_RFDATA;
          end else if (x_nxm) begin                // write or write check: memory first
            xs <= X_DONE;
            rf_da <= x_da[15:0]; rf_dae <= {rf_dae[15:6], x_da[21:16]} | RFDAE_NXM;
            rf_cma <= x_ma[15:0]; rf_cs <= {rf_cs[15:6], x_ma[17:16], rf_cs[3:0]};
          end else if (rf_func == 2'd3) begin      // write check
            dsk_unit_o <= 1'b0; dsk_addr_o <= x_da; dsk_rd_o <= 1'b1;
            xs <= X_RFDATA;
          end else begin                           // write
            dsk_unit_o <= 1'b0; dsk_addr_o <= x_da; dsk_we_o <= 1'b1;
            dsk_wdata_o <= dma_rdata_i;
            rf_dbr <= dma_rdata_i;
            begin
              logic [21:0] nda; logic [17:0] nma; logic [15:0] nwc;
              nda = x_da + 22'd1;
              nma = rf_dae[8] ? x_ma : x_ma + 18'd2;
              nwc = rf_wc + 16'd1;
              x_da <= nda; x_ma <= nma; rf_wc <= nwc;
              if (nwc == 16'd0) begin
                xs <= X_DONE;
                rf_da <= nda[15:0]; rf_dae <= {rf_dae[15:6], nda[21:16]};
                rf_cma <= nma[15:0]; rf_cs <= {rf_cs[15:6], nma[17:16], rf_cs[3:0]};
              end
            end
          end
        end
        X_RFDATA: begin
          logic stop;
          stop = 1'b0;
          rf_dbr <= dsk_rdata_i;
          if (rf_func == 2'd2) begin
            if (x_nxm) begin
              stop = 1'b1;
              rf_dae <= {rf_dae[15:6], x_da[21:16]} | RFDAE_NXM;
            end
          end else if (dsk_rdata_i != dma_rdata_i) begin
            stop = 1'b1;
            rf_cs <= {rf_cs[15:6], x_ma[17:16], rf_cs[3:0]} | RFCS_WCHK;
            rf_dae <= {rf_dae[15:6], x_da[21:16]};
          end
          if (stop) begin
            xs <= X_DONE;
            rf_da <= x_da[15:0]; rf_cma <= x_ma[15:0];
            if (rf_func == 2'd2) rf_cs <= {rf_cs[15:6], x_ma[17:16], rf_cs[3:0]};
          end else begin
            logic [21:0] nda; logic [17:0] nma; logic [15:0] nwc;
            nda = x_da + 22'd1;
            nma = rf_dae[8] ? x_ma : x_ma + 18'd2;
            nwc = rf_wc + 16'd1;
            x_da <= nda; x_ma <= nma; rf_wc <= nwc;
            if (nwc == 16'd0) begin
              xs <= X_DONE;
              rf_da <= nda[15:0]; rf_dae <= {rf_dae[15:6], nda[21:16]};
              rf_cma <= nma[15:0]; rf_cs <= {rf_cs[15:6], nma[17:16], rf_cs[3:0]};
            end else xs <= X_RFRUN;
          end
        end

        // RK11 transfer (SIMH rk_svc).
        X_RKRUN: begin
          if (x_left == 17'd0 || rk_ufunc == F_RCHK) begin
            // All moved (or a read check, which moves nothing).
            logic [16:0] moved;
            moved = (rk_ufunc == F_RCHK) ? x_left : x_cnt;
            if (rk_ufunc == F_WRITE && moved != 17'd0 && moved[7:0] != 8'd0) begin
              x_pad <= 17'd256 - {9'd0, moved[7:0]};
              x_cnt <= moved;
              xs <= X_RKPAD;
            end else begin
              x_cnt <= moved;
              xs <= X_RKPAD;
              x_pad <= 17'd0;
            end
          end else if (rk_ufunc == F_READ) begin
            dsk_unit_o <= 1'b1; dsk_addr_o <= x_da; dsk_rd_o <= 1'b1;
            xs <= X_RKDATA;
          end else if (x_nxm) begin
            rker <= rker | RKER_NXM;
            x_left <= 17'd0;
          end else if (rk_ufunc == F_WRITE) begin
            dsk_unit_o <= 1'b1; dsk_addr_o <= x_da; dsk_we_o <= 1'b1;
            dsk_wdata_o <= dma_rdata_i;
            x_da <= x_da + 22'd1; x_ma <= x_ma + 18'd2;
            x_left <= x_left - 17'd1; x_cnt <= x_cnt + 17'd1;
          end else begin                           // write check
            dsk_unit_o <= 1'b1; dsk_addr_o <= x_da; dsk_rd_o <= 1'b1;
            xs <= X_RKDATA;
          end
        end
        X_RKDATA: begin
          xs <= X_RKRUN;
          if (rk_ufunc == F_READ) begin
            if (x_nxm) begin
              rker <= rker | RKER_NXM;
              x_left <= 17'd0;
            end else begin
              x_da <= x_da + 22'd1; x_ma <= x_ma + 18'd2;
              x_left <= x_left - 17'd1; x_cnt <= x_cnt + 17'd1;
            end
          end else begin                           // write check
            logic sse_stop;
            sse_stop = 1'b0;
            if (dsk_rdata_i != dma_rdata_i) begin
              rker <= rker | RKER_WCE;
              if ((rkcs & RKCS_SSE) != 16'd0) sse_stop = 1'b1;
            end
            x_da <= x_da + 22'd1;
            if (sse_stop) x_left <= 17'd0;
            else begin
              x_ma <= x_ma + 18'd2;
              x_left <= x_left - 17'd1; x_cnt <= x_cnt + 17'd1;
            end
          end
        end
        X_RKPAD: begin
          if (x_pad != 17'd0) begin
            dsk_unit_o <= 1'b1; dsk_addr_o <= x_da; dsk_we_o <= 1'b1;
            dsk_wdata_o <= 16'd0;
            x_da <= x_da + 22'd1;
            x_pad <= x_pad - 17'd1;
          end else begin
            // Final registers: word count, bus address, disk address
            // rounded up to the next sector.
            logic [21:0] da; logic [17:0] ma; logic [12:0] sec; logic [8:0] trk;
            ma = {rkcs[5:4], rkba} + {x_cnt, 1'b0};
            da = rk_da_words + 22'(x_cnt) + 22'd255;
            sec = 13'(da / 22'd256);
            trk = 9'(sec / 13'd12);
            rkwc <= rkwc + x_cnt[15:0];
            rkba <= ma[15:0];
            rkcs <= {rkcs[15:6], ma[17:16], rkcs[3:0]};
            rk_cyl <= trk[8:1];
            rkda <= {rkda[15:13], trk, 4'(sec % 13'd12)};
            xs <= X_DONE;
          end
        end
        X_DONE: begin
          // DONE and the interrupt, then release the processor.
          hold_o <= 1'b0;
          xs <= X_IDLE;
          if (x_rk) begin
            rkcs <= rkcs | 16'o200;
            if (rkcs[6]) begin rkintq <= rkintq | 9'd1; rk_int <= 1'b1; end
            else begin rkintq <= 9'd0; rk_int <= 1'b0; end
          end else begin
            rf_cs <= rf_cs | RFCS_DONE;
            if (rf_cs[6] && !rf_cs[7]) rf_req <= 1'b1;
          end
        end
        default: xs <= X_IDLE;
      endcase

      // ------------------------------------------------ register writes
      if (we_i && sel_rf) begin
        unique case (addr_i[3:1])
          3'd0: begin
            logic [15:0] d, cs;
            cs = rf_cs;
            d = merge(rf_cs, wdata_i, byte_i, addr_i[0]);
            if (d[8]) begin                         // CLR: controller reset
              cs = RFCS_DONE;
              rf_da <= 16'd0; rf_dae <= 16'd0; rf_dbr <= 16'd0; rf_cma <= 16'd0;
              rf_wc <= 16'd0; rf_maint <= 16'd0; rf_req <= 1'b0; rf_busy <= 1'b0;
            end
            if (!d[6]) rf_req <= 1'b0;
            else if ((cs & (RFCS_DONE | RFCS_IE)) == RFCS_DONE) rf_req <= 1'b1;
            cs = (cs & ~RFCS_W) | (d & RFCS_W);
            if (cs[7] && d[0] && cs[2:1] != 2'd0) begin
              logic [11:0] t;
              t = {1'b0, (d[8] ? 11'd0 : rf_da[10:0])} - {1'b0, rf_pos};
              if (t[11]) t = t + 12'd2048;
              rf_func <= cs[2:1];
              rf_due <= now_q + 40'(t) * 40'd10;
              rf_busy <= 1'b1;
              cs = cs & ~(RFCS_WCHK | 16'o010000 | RFCS_NED | RFCS_WLK | 16'o001000 | RFCS_DONE);
              rf_req <= 1'b0;
            end
            rf_cs <= cs;
          end
          3'd1: rf_wc <= merge(rf_wc, wdata_i, byte_i, addr_i[0]);
          3'd2: rf_cma <= merge(rf_cma, wdata_i, byte_i, addr_i[0]) & 16'o177776;
          3'd3: rf_da <= merge(rf_da, wdata_i, byte_i, addr_i[0]);
          3'd4: rf_dae <= (rf_dae & ~RFDAE_W) | (merge(rf_dae, wdata_i, byte_i, addr_i[0]) & RFDAE_W);
          3'd5: rf_dbr <= wdata_i;
          3'd6: rf_maint <= wdata_i;
          default: ;
        endcase
      end

      if (we_i && sel_rk) begin
        unique case (addr_i[3:1])
          3'd2: begin
            logic [15:0] d, cs;
            cs = rkcs & RKCS_REAL;
            d = merge(cs, wdata_i, byte_i, addr_i[0]);
            if (!d[6]) begin rkintq <= 9'd0; rk_int <= 1'b0; end
            else if (cs[7] && !cs[6]) begin rkintq <= rkintq | 9'd1; rk_int <= 1'b1; end
            cs = (cs & ~RKCS_RW) | (d & RKCS_RW);
            if (cs[7] && d[0]) begin
              // SIMH rk_go
              logic [2:0] f; logic [15:0] err; logic seterr; logic [7:0] cyl; logic [3:0] sec;
              f = cs[3:1];
              err = 16'd0; seterr = 1'b0;
              if (f == F_CTLRESET) begin
                rker <= 16'd0; rkda <= 16'd0; rkba <= 16'd0;
                cs = 16'o200; rkintq <= 9'd0; rk_int <= 1'b0;
              end else begin
                rker <= rker & ~16'o000003;
                cs = cs & ~RKCS_SCP & ~16'o200;      // clear search complete, done
                rkintq <= rkintq & ~9'd1;
                rk_int <= 1'b0;
                cyl = rk_cy; sec = rk_sect;
                if (rk_drv != 3'd0 || !rk_attached_i || rk_busy) begin
                  err = RKER_DRE; seterr = 1'b1;
                end else if ((cs & RKCS_FMT) != 16'd0 && f != F_READ && f != F_WRITE) begin
                  err = RKER_PGE; seterr = 1'b1;
                end else if (f == F_WRITE && rk_swlk) begin
                  err = RKER_WLK; seterr = 1'b1;
                end else if (f == F_WLK) begin
                  rk_swlk <= 1'b1; seterr = 1'b1;
                end else begin
                  logic [2:0] uf;
                  uf = f;
                  if (f == F_DRVRESET) begin
                    rk_swlk <= 1'b0; cyl = 8'd0; sec = 4'd0; uf = F_SEEK;
                  end
                  if (sec >= 4'd12) begin err = RKER_NXS; seterr = 1'b1; end
                  else if (cyl >= 8'd203) begin err = RKER_NXC; seterr = 1'b1; end
                  else begin
                    logic [39:0] i;
                    i = 40'(8'(cyl > rk_cyl ? cyl - rk_cyl : rk_cyl - cyl)) * 40'd10;
                    if (uf == F_SEEK) begin
                      seterr = 1'b1;                   // done at once
                      rk_due <= now_q + ((i < 40'd10) ? 40'd10 : i);
                    end else rk_due <= now_q + i + 40'd10;
                    rk_busy <= 1'b1;
                    rk_ufunc <= uf;
                    rk_cyl <= cyl;
                  end
                end
                if (seterr) begin                     // SIMH rk_set_done(err)
                  if (err != 16'd0) rker <= (rker & ~16'o000003) | err;
                  cs = cs | 16'o200;
                  if (cs[6]) begin rkintq <= (rkintq & ~9'd1) | 9'd1; rk_int <= 1'b1; end
                  else begin rkintq <= 9'd0; rk_int <= 1'b0; end
                end
              end
            end
            rkcs <= cs;
          end
          3'd3: rkwc <= merge(rkwc, wdata_i, byte_i, addr_i[0]);
          3'd4: rkba <= merge(rkba, wdata_i, byte_i, addr_i[0]) & 16'o177776;
          3'd5: if (rkcs[7]) rkda <= merge(rkda, wdata_i, byte_i, addr_i[0]);
          default: ;
        endcase
      end

      if (bus_reset_i) begin
        rf_cs <= RFCS_DONE; rf_da <= 16'd0; rf_dae <= 16'd0; rf_dbr <= 16'd0;
        rf_cma <= 16'd0; rf_wc <= 16'd0; rf_maint <= 16'd0; rf_req <= 1'b0;
        rf_busy <= 1'b0;
        rkcs <= 16'o200; rker <= 16'd0; rkwc <= 16'd0; rkba <= 16'd0; rkda <= 16'd0;
        rkds_id <= 16'd0; rkintq <= 9'd0; rk_int <= 1'b0; rk_busy <= 1'b0;
        rk_cyl <= 8'd0; rk_ufunc <= 3'd0;
      end
    end
  end

  assign rk_req_o = rk_int;
  assign rf_req_o = rf_req;

  // NPR memory port: write checks and writes read memory at x_ma; a read
  // stores the disk word in the cycle it arrives.
  assign dma_addr_o = x_ma[15:1];
  assign dma_wdata_o = dsk_rdata_i;
  assign dma_we_o = !x_nxm && ((xs == X_RFDATA && rf_func == 2'd2) ||
                               (xs == X_RKDATA && rk_ufunc == F_READ));
endmodule

`endif
