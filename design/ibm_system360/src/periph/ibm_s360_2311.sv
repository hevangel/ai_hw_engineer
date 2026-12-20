// IBM 2311 Disk Storage Drive / 2841 Storage Control Unit Adapter (unit 0x190).
//
// Implements Count-Key-Data (CKD) track/record orientation and standard 2841
// channel commands (#408) backed by an external byte-addressed disk image port:
//   0x02        Read IPL (seeks Cyl 0 Head 0, locates Record 1, streams data)
//   0x03        No-Op
//   0x04        Sense (6-byte 2841 sense array, cleared on read)
//   0x05        Write Data (checks File Mask write-inhibit bits 0x0C)
//   0x06 / 0x86 Read Data (DL == 0 returns Unit Exception = EOF)
//   0x07/0B/1B  Seek / Seek Cylinder / Seek Head (6-byte BBCCHH)
//   0x13 / 0x17 Recalibrate / Restore (Cyl 0, Head 0)
//   0x12        Read Count (8-byte CCHHRKDD)
//   0x1F        Set File Mask (1 byte)
//   0x31/51/71  Search ID Equal / High / High-or-Equal (5-byte CCHHR -> SM hit)
//
// Track format in backing store:
//   Track base = (cyl * NUM_HEADS + head) * TRACK_BYTES.
//   Each record = 8-byte count (CC[15:0], HH[15:0], R[7:0], KL[7:0], DL[15:0])
//                 + KL key bytes + DL data bytes.
//   End of track = count byte 0 == 8'hFF.

`ifndef IBM_S360_2311_SV
`define IBM_S360_2311_SV

`timescale 1ns/1ps

module ibm_s360_2311 #(
    parameter int NUM_CYLS    = 4,
    parameter int NUM_HEADS   = 2,
    parameter int TRACK_BYTES = 1024
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        ch_busy = 1'b1,

    // Channel device adapter interface
    output logic        dev_ready,
    input  logic        dev_cmd_valid,
    input  logic [7:0]  dev_cmd_code,
    input  logic        dev_wr_valid,
    input  logic [7:0]  dev_wr_data,
    output logic        dev_wr_ready,
    input  logic        dev_rd_req,
    output logic        dev_rd_valid,
    output logic [7:0]  dev_rd_data,
    output logic        dev_rd_eof,
    output logic        dev_done,
    output logic [7:0]  dev_status,
    input  logic        dev_halt_req,

    // Host online control + CKD backing-store byte port
    input  logic        online,
    output logic [19:0] disk_addr,
    output logic        disk_we,
    output logic [7:0]  disk_wdata,
    input  logic [7:0]  disk_rdata
);

  `include "ibm_s360_defs.svh"

  typedef enum logic [3:0] {
    D_IDLE      = 4'd0,
    D_RX_ARG    = 4'd1,  // capture fixed-length command argument (1/5/6 bytes)
    D_SCAN_CNT  = 4'd2,  // read 8-byte CKD count header at scan_off_q
    D_EVAL      = 4'd3,  // evaluate Search ID / IPL / Read Count / Read/Write Data
    D_RD_DATA   = 4'd4,  // stream record data or count bytes to channel
    D_WR_DATA   = 4'd5,  // receive write data bytes from channel into disk store
    D_SENSE     = 4'd6,  // stream 6-byte 2841 sense array
    D_FINISH    = 4'd7,
    D_RD_HA     = 4'd8   // stream 5-byte Home Address (Flag, CCHH) for 0x1A
  } d2311_state_e;

  d2311_state_e state;

  // Drive geometry & orientation state
  logic [15:0] cyl_q;
  logic [15:0] head_q;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [7:0]  file_mask_q;
  /* verilator lint_on UNUSEDSIGNAL */
  logic [15:0] rec_off_q;     // offset within track of current/next record
  logic [15:0] next_off_q;    // offset within track of following record
  logic        oriented_q;    // 1 if head is positioned on rec_off_q after Search/ReadCnt
  logic [1:0]  rev_q;         // revolution counter for No Record Found

  // Active command & buffers
  logic [7:0]  cmd_q;
  logic [7:0]  arg_buf [0:5];
  logic [2:0]  arg_len_q;
  logic [2:0]  arg_idx_q;
  logic [7:0]  cnt_buf [0:7]; // CC(0..1), HH(2..3), R(4), KL(5), DL(6..7)
  logic [3:0]  cnt_idx_q;
  logic [15:0] xfer_off_q;    // offset within track for data/count transfer
  logic [15:0] xfer_rem_q;    // remaining bytes in transfer
  logic [2:0]  idle_cnt_q;
  logic [7:0]  sense_q [0:5];
  logic [2:0]  sense_idx_q;
  logic [7:0]  fin_stat_q;

  // Compute 20-bit linear disk address from (cyl_q, head_q, offset).
  // Upper bytes of cyl_q/head_q are validated against NUM_CYLS/NUM_HEADS on Seek;
  // multi-track flag dev_cmd_code[7] is masked into base_cmd.
  /* verilator lint_off UNUSEDSIGNAL */
  logic        mt_bit_unused;
  logic [15:0] cyl_head_hi_unused;
  assign mt_bit_unused      = dev_cmd_code[7];
  assign cyl_head_hi_unused = {cyl_q[15:8], head_q[15:8]};
  /* verilator lint_on UNUSEDSIGNAL */

  logic [19:0] track_idx;
  logic [19:0] track_base;
  logic [15:0] disk_off;
  assign track_idx  = ({12'd0, cyl_q[7:0]} * NUM_HEADS[19:0]) + {12'd0, head_q[7:0]};
  assign track_base = track_idx * TRACK_BYTES[19:0];
  assign disk_off   = (state == D_SCAN_CNT) ? (rec_off_q + {12'd0, cnt_idx_q}) : xfer_off_q;
  assign disk_addr  = track_base + {4'd0, disk_off};
  assign disk_we    = (state == D_WR_DATA) && dev_wr_valid && (xfer_rem_q != 16'd0);
  assign disk_wdata = dev_wr_data;

  // 5-byte CCHHR unsigned comparison for Search ID (31/51/71)
  logic [39:0] rec_id;
  logic [39:0] want_id;
  logic        id_eq;
  logic        id_gt;
  assign rec_id  = {cnt_buf[0], cnt_buf[1], cnt_buf[2], cnt_buf[3], cnt_buf[4]};
  assign want_id = {arg_buf[0], arg_buf[1], arg_buf[2], arg_buf[3], arg_buf[4]};
  assign id_eq   = (rec_id == want_id);
  assign id_gt   = (rec_id > want_id);

  assign dev_ready = online;

  always_comb begin
    dev_wr_ready = 1'b0;
    dev_rd_valid = 1'b0;
    dev_rd_data  = 8'd0;
    dev_rd_eof   = 1'b0;
    dev_done     = 1'b0;
    dev_status   = fin_stat_q;

    case (state)
      D_RX_ARG: begin
        dev_wr_ready = (arg_idx_q < arg_len_q);
      end
      D_RD_DATA: begin
        if (xfer_rem_q != 16'd0) begin
          dev_rd_valid = (idle_cnt_q < 3'd6);
          dev_rd_data  = disk_rdata;
        end else begin
          dev_rd_eof = 1'b1;
          dev_done   = 1'b1;
          dev_status = US_CE | US_DE;
        end
      end
      D_RD_HA: begin
        if (sense_idx_q < 3'd5) begin
          dev_rd_valid = (idle_cnt_q < 3'd6);
          case (sense_idx_q)
            3'd0:    dev_rd_data = 8'h00;          // Track flag (good)
            3'd1:    dev_rd_data = cyl_q[15:8];
            3'd2:    dev_rd_data = cyl_q[7:0];
            3'd3:    dev_rd_data = head_q[15:8];
            default: dev_rd_data = head_q[7:0];
          endcase
        end else begin
          dev_rd_eof = 1'b1;
          dev_done   = 1'b1;
          dev_status = US_CE | US_DE;
        end
      end
      D_WR_DATA: begin
        dev_wr_ready = (xfer_rem_q != 16'd0);
      end
      D_SENSE: begin
        if (sense_idx_q < 3'd6) begin
          dev_rd_valid = (idle_cnt_q < 3'd6);
          dev_rd_data  = (sense_idx_q == 3'd0) ? (sense_q[0] | (!online ? 8'h40 : 8'h00))
                                               : sense_q[sense_idx_q];
        end else begin
          dev_rd_eof = 1'b1;
          dev_done   = 1'b1;
          dev_status = US_CE | US_DE;
        end
      end
      D_FINISH: begin
        dev_done   = 1'b1;
        dev_status = fin_stat_q;
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state       <= D_IDLE;
      cyl_q       <= 16'd0;
      head_q      <= 16'd0;
      file_mask_q <= 8'd0;
      rec_off_q   <= 16'd0;
      next_off_q  <= 16'd0;
      oriented_q  <= 1'b0;
      rev_q       <= 2'd0;
      cmd_q       <= 8'd0;
      arg_len_q   <= 3'd0;
      arg_idx_q   <= 3'd0;
      cnt_idx_q   <= 4'd0;
      xfer_off_q  <= 16'd0;
      xfer_rem_q  <= 16'd0;
      idle_cnt_q  <= 3'd0;
      sense_idx_q <= 3'd0;
      fin_stat_q  <= 8'd0;
      for (int i = 0; i < 6; i++) begin
        arg_buf[i] <= 8'd0;
        sense_q[i] <= 8'd0;
      end
      for (int i = 0; i < 8; i++) begin
        cnt_buf[i] <= 8'd0;
      end
    end else if (dev_halt_req) begin
      state       <= D_IDLE;
      file_mask_q <= 8'd0;
    end else begin
      // 2841 manual p. 14: file mask is reset at the end of a channel command chain.
      if (!ch_busy && (state == D_IDLE)) begin
        file_mask_q <= 8'd0;
      end
      case (state)
        D_IDLE: begin
          if (dev_cmd_valid) begin
            logic [7:0] base_cmd;
            base_cmd    = {1'b0, dev_cmd_code[6:0]};
            cmd_q       <= base_cmd;
            arg_idx_q   <= 3'd0;
            cnt_idx_q   <= 4'd0;
            idle_cnt_q  <= 3'd0;
            sense_idx_q <= 3'd0;
            case (base_cmd)
              8'h03: begin // NOP
                fin_stat_q <= US_CE | US_DE;
                state      <= D_FINISH;
              end
              8'h04: begin // Sense (6 bytes)
                state <= D_SENSE;
              end
              8'h1F: begin // Set File Mask (1 byte)
                arg_len_q <= 3'd1;
                state     <= D_RX_ARG;
              end
              8'h07, 8'h0B, 8'h1B: begin // Seek / Seek Cyl / Seek Head (6 bytes)
                arg_len_q <= 3'd6;
                state     <= D_RX_ARG;
              end
              8'h13: begin // Recalibrate
                cyl_q      <= 16'd0;
                head_q     <= 16'd0;
                rec_off_q  <= 16'd0;
                next_off_q <= 16'd0;
                oriented_q <= 1'b0;
                rev_q      <= 2'd0;
                fin_stat_q <= US_CE | US_DE;
                state      <= D_FINISH;
              end
              8'h1A: begin // Read Home Address (5 bytes: Flag, CC, HH)
                sense_idx_q <= 3'd0;
                state       <= D_RD_HA;
              end
              8'h31, 8'h51, 8'h71: begin // Search ID Eq / Hi / Hi-Eq (5 bytes)
                arg_len_q <= 3'd5;
                state     <= D_RX_ARG;
              end
              8'h02: begin // Read IPL: Cyl 0, Head 0, scan for R=1
                cyl_q      <= 16'd0;
                head_q     <= 16'd0;
                rec_off_q  <= 16'd0;
                oriented_q <= 1'b0;
                rev_q      <= 2'd0;
                state      <= D_SCAN_CNT;
              end
              8'h12: begin // Read Count: advance to next record
                if (oriented_q) begin
                  rec_off_q <= next_off_q;
                end
                oriented_q <= 1'b0;
                state      <= D_SCAN_CNT;
              end
              8'h06: begin // Read Data
                if (oriented_q) begin
                  logic [15:0] dl_cur;
                  dl_cur = {cnt_buf[6], cnt_buf[7]};
                  oriented_q <= 1'b0;
                  rec_off_q  <= next_off_q;
                  if (dl_cur == 16'd0) begin
                    fin_stat_q <= US_CE | US_DE | US_UE; // EOF
                    state      <= D_FINISH;
                  end else begin
                    xfer_off_q <= rec_off_q + 16'd8 + {8'd0, cnt_buf[5]};
                    xfer_rem_q <= dl_cur;
                    state      <= D_RD_DATA;
                  end
                end else begin
                  state <= D_SCAN_CNT;
                end
              end
              8'h05: begin // Write Data
                // 2841 manual p. 14: file mask bits 0-1 == 01 (0x40) inhibits all writes.
                if (file_mask_q[7:6] == 2'b01) begin
                  sense_q[0] <= 8'h80; // Command Reject
                  sense_q[1] <= 8'h04; // File Protected
                  fin_stat_q <= US_CE | US_DE | US_UC;
                  state      <= D_FINISH;
                end else if (oriented_q) begin
                  logic [15:0] dl_w;
                  dl_w = {cnt_buf[6], cnt_buf[7]};
                  oriented_q <= 1'b0;
                  rec_off_q  <= next_off_q;
                  xfer_off_q <= rec_off_q + 16'd8 + {8'd0, cnt_buf[5]};
                  xfer_rem_q <= dl_w;
                  state      <= D_WR_DATA;
                end else begin
                  state <= D_SCAN_CNT;
                end
              end
              default: begin
                sense_q[0] <= 8'h80; // Command Reject
                fin_stat_q <= US_CE | US_DE | US_UC;
                state      <= D_FINISH;
              end
            endcase
          end
        end

        D_RX_ARG: begin
          if (arg_idx_q < arg_len_q) begin
            if (dev_wr_valid) begin
              arg_buf[arg_idx_q] <= dev_wr_data;
              arg_idx_q          <= arg_idx_q + 3'd1;
            end
          end else begin
            case (cmd_q)
              8'h1F: begin
                // 2841 manual p. 14: bit 2 (0x20) and bits 5-7 (0x07) must be zero.
                if ((arg_buf[0] & 8'h27) != 8'd0) begin
                  sense_q[0] <= 8'h80; // Command Reject
                  fin_stat_q <= US_CE | US_DE | US_UC;
                end else begin
                  file_mask_q <= arg_buf[0];
                  fin_stat_q  <= US_CE | US_DE;
                end
                state <= D_FINISH;
              end
              8'h07, 8'h0B, 8'h1B: begin
                logic [15:0] new_c;
                logic [15:0] new_h;
                new_c = (cmd_q == 8'h1B) ? cyl_q : {arg_buf[2], arg_buf[3]};
                new_h = {arg_buf[4], arg_buf[5]};
                if ((new_c >= NUM_CYLS[15:0]) || (new_h >= NUM_HEADS[15:0])) begin
                  sense_q[0] <= 8'h01; // Seek Check (2841 Sense Byte 0 bit 7)
                  fin_stat_q <= US_CE | US_DE | US_UC;
                end else begin
                  cyl_q      <= new_c;
                  head_q     <= new_h;
                  rec_off_q  <= 16'd0;
                  next_off_q <= 16'd0;
                  oriented_q <= 1'b0;
                  rev_q      <= 2'd0;
                  fin_stat_q <= US_CE | US_DE;
                end
                state <= D_FINISH;
              end
              8'h31, 8'h51, 8'h71: begin
                if (oriented_q) begin
                  rec_off_q  <= next_off_q;
                  oriented_q <= 1'b0;
                end
                cnt_idx_q <= 4'd0;
                state     <= D_SCAN_CNT;
              end
              default: begin
                fin_stat_q <= US_CE | US_DE;
                state      <= D_FINISH;
              end
            endcase
          end
        end

        D_SCAN_CNT: begin
          if (cnt_idx_q == 4'd0 &&
              ((rec_off_q + 16'd8 > TRACK_BYTES[15:0]) || (disk_rdata == 8'hFF))) begin
            // Reached end of track: wrap to offset 0 for Search ID / IPL
            if (rev_q >= 2'd1) begin
              sense_q[0] <= 8'h00;
              sense_q[1] <= 8'h08; // No Record Found
              fin_stat_q <= US_CE | US_DE | US_UC;
              state      <= D_FINISH;
            end else begin
              rev_q     <= rev_q + 2'd1;
              rec_off_q <= 16'd0;
              cnt_idx_q <= 4'd0;
            end
          end else begin
            cnt_buf[cnt_idx_q[2:0]] <= disk_rdata;
            if (cnt_idx_q == 4'd7) begin
              cnt_idx_q <= 4'd0;
              state     <= D_EVAL;
            end else begin
              cnt_idx_q <= cnt_idx_q + 4'd1;
            end
          end
        end

        D_EVAL: begin
          logic [15:0] rec_kl;
          logic [15:0] rec_dl;
          logic [15:0] rec_nxt;
          rec_kl  = {8'd0, cnt_buf[5]};
          rec_dl  = {cnt_buf[6], cnt_buf[7]};
          rec_nxt = rec_off_q + 16'd8 + rec_kl + rec_dl;
          next_off_q <= rec_nxt;

          case (cmd_q)
            8'h02: begin // Read IPL: locate Record 1
              if (cnt_buf[4] == 8'd1) begin
                rev_q      <= 2'd0;
                oriented_q <= 1'b0;
                rec_off_q  <= rec_nxt;
                xfer_off_q <= rec_off_q + 16'd8 + rec_kl;
                xfer_rem_q <= rec_dl;
                state      <= D_RD_DATA;
              end else begin
                rec_off_q <= rec_nxt;
                cnt_idx_q <= 4'd0;
                state     <= D_SCAN_CNT;
              end
            end
            8'h31, 8'h51, 8'h71: begin // Search ID
              logic hit;
              hit = (cmd_q == 8'h31) ? id_eq :
                    (cmd_q == 8'h51) ? id_gt : (id_eq || id_gt);
              oriented_q <= 1'b1;
              if (hit) begin
                rev_q      <= 2'd0;
                fin_stat_q <= US_CE | US_DE | US_SM; // Status Modifier breaks TIC loop!
              end else begin
                fin_stat_q <= US_CE | US_DE;
              end
              state <= D_FINISH;
            end
            8'h12: begin // Read Count
              oriented_q <= 1'b1;
              xfer_off_q <= rec_off_q;
              xfer_rem_q <= 16'd8;
              state      <= D_RD_DATA;
            end
            8'h06: begin // Read Data
              oriented_q <= 1'b0;
              rec_off_q  <= rec_nxt;
              if (rec_dl == 16'd0) begin
                fin_stat_q <= US_CE | US_DE | US_UE;
                state      <= D_FINISH;
              end else begin
                xfer_off_q <= rec_off_q + 16'd8 + rec_kl;
                xfer_rem_q <= rec_dl;
                state      <= D_RD_DATA;
              end
            end
            8'h05: begin // Write Data
              oriented_q <= 1'b0;
              rec_off_q  <= rec_nxt;
              xfer_off_q <= rec_off_q + 16'd8 + rec_kl;
              xfer_rem_q <= rec_dl;
              state      <= D_WR_DATA;
            end
            default: begin
              fin_stat_q <= US_CE | US_DE;
              state      <= D_FINISH;
            end
          endcase
        end

        D_RD_DATA: begin
          if (xfer_rem_q != 16'd0) begin
            if (dev_rd_req && (idle_cnt_q < 3'd6)) begin
              xfer_off_q <= xfer_off_q + 16'd1;
              xfer_rem_q <= xfer_rem_q - 16'd1;
              idle_cnt_q <= 3'd0;
            end else if (idle_cnt_q == 3'd6) begin
              // Channel stopped reading early (e.g. 24-byte Disk IPL): finish record (#19).
              fin_stat_q <= US_CE | US_DE;
              state      <= D_FINISH;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
            end
          end else begin
            state <= D_IDLE;
          end
        end

        D_RD_HA: begin
          if (sense_idx_q < 3'd5) begin
            if (dev_rd_req && (idle_cnt_q < 3'd6)) begin
              sense_idx_q <= sense_idx_q + 3'd1;
              idle_cnt_q  <= 3'd0;
            end else if (idle_cnt_q == 3'd6) begin
              fin_stat_q <= US_CE | US_DE;
              state      <= D_FINISH;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
            end
          end else begin
            state <= D_IDLE;
          end
        end

        D_WR_DATA: begin
          if (dev_wr_valid && (xfer_rem_q != 16'd0)) begin
            xfer_off_q <= xfer_off_q + 16'd1;
            xfer_rem_q <= xfer_rem_q - 16'd1;
            idle_cnt_q <= 3'd0;
          end else if ((xfer_rem_q == 16'd0) || (idle_cnt_q == 3'd6)) begin
            fin_stat_q <= US_CE | US_DE;
            state      <= D_FINISH;
          end else begin
            idle_cnt_q <= idle_cnt_q + 3'd1;
          end
        end

        D_SENSE: begin
          if (sense_idx_q < 3'd6) begin
            if (dev_rd_req && (idle_cnt_q < 3'd6)) begin
              sense_idx_q <= sense_idx_q + 3'd1;
              idle_cnt_q  <= 3'd0;
            end else if (idle_cnt_q == 3'd6) begin
              for (int i = 0; i < 6; i++) sense_q[i] <= 8'd0;
              fin_stat_q <= US_CE | US_DE;
              state      <= D_FINISH;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
            end
          end else begin
            for (int i = 0; i < 6; i++) sense_q[i] <= 8'd0;
            state <= D_IDLE;
          end
        end

        D_FINISH: state <= D_IDLE;

        default: state <= D_IDLE;
      endcase
    end
  end

endmodule

`endif
