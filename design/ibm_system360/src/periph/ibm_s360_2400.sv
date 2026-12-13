// IBM 2400-Series Magnetic Tape Unit / 2803 Tape Control Unit (default 0x180).
//
// Synthesizable S/360 magnetic tape controller (#407) operating over an
// external byte-addressed AWS-format tape image port (6-byte block headers:
// little-endian cur_len[15:0], prev_len[15:0], flags[7:0], rsvd[7:0]):
//   flags = 0xA0  complete data block (begin + end of record)
//   flags = 0x40  Tape Mark (TM)
//   flags = 0x00  End of recorded tape (EOT, cur_len == 0)
//
// Supported S/360 CCW commands (IBM Form A22-6862):
//   0x01  Write                 -> writes AWS data block (checks write_ring)
//   0x02  Read Forward          -> reads block (or US_UE on Tape Mark); supports Tape IPL
//   0x03  No-Op                 -> immediate CE|DE
//   0x04  Sense                 -> returns 6-byte 2400/2803 sense data
//   0x07  Rewind                -> seeks to Load Point (pos = 0)
//   0x0C  Read Backward         -> backs up 1 block and streams bytes in reverse order
//   0x0F  Rewind and Unload     -> seeks to Load Point, pulses unload_pulse, goes offline
//   0x17  Erase Gap             -> checks write_ring, immediate CE|DE
//   0x1F  Write Tape Mark (WTM) -> writes 6-byte TM header (checks write_ring)
//   0x27  Backspace Block (BSB) -> backs up 1 block (US_UE if TM, US_UC at Load Point)
//   0x2F  Backspace File  (BSF) -> backs up past Tape Mark (or US_UC at Load Point)
//   0x37  Forward Space Block   -> advances 1 block (US_UE if TM, US_UC at EOT)
//   0x3F  Forward Space File    -> advances past Tape Mark (or US_UC at EOT)
//   0xC3/0xD3/0xCB Set Mode     -> latches density/mode, immediate CE|DE

`ifndef IBM_S360_2400_SV
`define IBM_S360_2400_SV

`timescale 1ns/1ps

module ibm_s360_2400 #(
    parameter int TAPE_BYTES = 16384
) (
    input  logic        clk,
    input  logic        rst_n,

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

    // Host tape transport control & status
    input  logic        online,       // Tape mounted and ready
    input  logic        write_ring,   // File-protect ring installed (1 = writable)
    output logic        at_load_pt,   // 1 when tape is at BOT (pos == 0)
    output logic        unload_pulse, // 1-cycle pulse on Rewind and Unload (0x0F)
    output logic [19:0] cur_pos,

    // External byte-addressed AWS tape backing-store port (combinational read)
    output logic [19:0] tape_addr,
    output logic        tape_we,
    output logic [7:0]  tape_wdata,
    input  logic [7:0]  tape_rdata
);

  `include "ibm_s360_defs.svh"

  localparam logic [19:0] MAX_TAPE_POS = TAPE_BYTES[19:0];

  // Sense byte 0 bits (A22-6862)
  localparam logic [7:0] S0_CMD_REJ = 8'h80;
  localparam logic [7:0] S0_INT_REQ = 8'h40;
  localparam logic [7:0] S0_DATA_CK = 8'h08;

  // Sense byte 1 bits (A22-6862)
  localparam logic [7:0] S1_READY   = 8'h40;
  localparam logic [7:0] S1_NOT_RDY = 8'h20;
  localparam logic [7:0] S1_LOAD_PT = 8'h08;
  localparam logic [7:0] S1_WR_STAT = 8'h04;
  localparam logic [7:0] S1_FIL_PRT = 8'h02;

  typedef enum logic [3:0] {
    T_IDLE       = 4'd0,
    T_HDR_RD     = 4'd1,  // Read 6-byte AWS header at pos_q
    T_HDR_DEC    = 4'd2,  // Decode header for RD/RDB/FSB/FSF/BSB/BSF
    T_RD_DATA    = 4'd3,  // Stream block data forward or backward to channel
    T_WR_DATA    = 4'd4,  // Stream block data from channel to pos_q + 6 + idx
    T_WR_HDR     = 4'd5,  // Write 6-byte AWS header at pos_q (or TM header)
    T_WR_EOT     = 4'd6,  // Write 6-byte EOT sentinel at new pos_q
    T_SENSE      = 4'd7,  // Stream 6 sense bytes to channel
    T_FINISH     = 4'd8
  } t2400_state_e;

  t2400_state_e state;

  logic [7:0]  cmd_q;
  logic [7:0]  mode_q;
  logic [7:0]  sense0_q;
  logic        wr_stat_q;
  logic        unloaded_q;
  logic        unload_pulse_q;
  logic [7:0]  fin_stat_q;

  logic [19:0] pos_q;
  logic [15:0] prev_len_q;

  // Header buffer & counters
  logic [7:0]  hdr_q [0:5];
  logic [2:0]  hdr_idx_q;
  logic [15:0] rec_len_q;
  logic [15:0] xfer_idx_q;
  logic [2:0]  idle_cnt_q;
  logic        is_wtm_q;

  wire         unit_ready = online && !unloaded_q;
  wire [15:0]  hdr_cur_len  = {hdr_q[1], hdr_q[0]};
  wire [15:0]  hdr_prev_len = {hdr_q[3], hdr_q[2]};
  wire [7:0]   hdr_flags    = hdr_q[4];
  wire         hdr_is_tm    = (hdr_flags == 8'h40);
  wire         hdr_is_eot   = (hdr_flags == 8'h00) && (hdr_cur_len == 16'd0);

  // Live Sense Byte 1
  wire [7:0] sense1_live =
      (unit_ready ? S1_READY : S1_NOT_RDY) |
      ((pos_q == 20'd0) ? S1_LOAD_PT : 8'h00) |
      (wr_stat_q ? S1_WR_STAT : 8'h00) |
      (!write_ring ? S1_FIL_PRT : 8'h00);

  assign dev_ready    = unit_ready;
  assign at_load_pt   = (pos_q == 20'd0);
  assign unload_pulse = unload_pulse_q;
  assign cur_pos      = pos_q;

  // Backing-store address & write control
  logic [19:0] rd_byte_addr;
  always_comb begin
    if (cmd_q == 8'h0C) begin
      // Read Backward: stream from last byte (rec_len_q - 1) down to 0
      rd_byte_addr = pos_q + 20'd6 + {4'd0, rec_len_q} - 20'd1 - {4'd0, xfer_idx_q};
    end else begin
      rd_byte_addr = pos_q + 20'd6 + {4'd0, xfer_idx_q};
    end
  end

  logic [7:0] hdr_wr_byte;
  always_comb begin
    case (hdr_idx_q)
      3'd0:    hdr_wr_byte = is_wtm_q ? 8'h00 : rec_len_q[7:0];
      3'd1:    hdr_wr_byte = is_wtm_q ? 8'h00 : rec_len_q[15:8];
      3'd2:    hdr_wr_byte = prev_len_q[7:0];
      3'd3:    hdr_wr_byte = prev_len_q[15:8];
      3'd4:    hdr_wr_byte = is_wtm_q ? 8'h40 : 8'hA0;
      default: hdr_wr_byte = 8'h00;
    endcase
  end

  logic [7:0] eot_wr_byte;
  always_comb begin
    case (hdr_idx_q)
      3'd2:    eot_wr_byte = prev_len_q[7:0];
      3'd3:    eot_wr_byte = prev_len_q[15:8];
      default: eot_wr_byte = 8'h00;
    endcase
  end

  always_comb begin
    tape_addr  = pos_q;
    tape_we    = 1'b0;
    tape_wdata = 8'd0;

    case (state)
      T_HDR_RD: begin
        tape_addr = pos_q + {17'd0, hdr_idx_q};
      end
      T_RD_DATA: begin
        tape_addr = rd_byte_addr;
      end
      T_WR_DATA: begin
        tape_addr  = pos_q + 20'd6 + {4'd0, xfer_idx_q};
        tape_we    = dev_wr_valid && ((pos_q + 20'd6 + {4'd0, xfer_idx_q}) < MAX_TAPE_POS);
        tape_wdata = dev_wr_data;
      end
      T_WR_HDR: begin
        tape_addr  = pos_q + {17'd0, hdr_idx_q};
        tape_we    = (pos_q + {17'd0, hdr_idx_q}) < MAX_TAPE_POS;
        tape_wdata = hdr_wr_byte;
      end
      T_WR_EOT: begin
        tape_addr  = pos_q + {17'd0, hdr_idx_q};
        tape_we    = (pos_q + {17'd0, hdr_idx_q}) < MAX_TAPE_POS;
        tape_wdata = eot_wr_byte;
      end
      default: ;
    endcase
  end

  // Channel adapter outputs
  always_comb begin
    dev_wr_ready = 1'b0;
    dev_rd_valid = 1'b0;
    dev_rd_data  = 8'd0;
    dev_rd_eof   = 1'b0;
    dev_done     = 1'b0;
    dev_status   = fin_stat_q;

    case (state)
      T_WR_DATA: begin
        dev_wr_ready = 1'b1;
      end
      T_RD_DATA: begin
        if (xfer_idx_q < rec_len_q) begin
          dev_rd_valid = 1'b1;
          dev_rd_data  = tape_rdata;
        end else begin
          dev_rd_eof = 1'b1;
          dev_done   = 1'b1;
          dev_status = US_CE | US_DE;
        end
      end
      T_SENSE: begin
        if (hdr_idx_q < 3'd6) begin
          dev_rd_valid = 1'b1;
          case (hdr_idx_q)
            3'd0:    dev_rd_data = sense0_q;
            3'd1:    dev_rd_data = sense1_live;
            default: dev_rd_data = 8'h00;
          endcase
        end else begin
          dev_rd_eof = 1'b1;
          dev_done   = 1'b1;
          dev_status = US_CE | US_DE;
        end
      end
      T_FINISH: begin
        dev_done   = 1'b1;
        dev_status = fin_stat_q;
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state          <= T_IDLE;
      cmd_q          <= 8'd0;
      mode_q         <= 8'hC3; // default 9-track 800 BPI
      sense0_q       <= 8'd0;
      wr_stat_q      <= 1'b0;
      unloaded_q     <= 1'b0;
      unload_pulse_q <= 1'b0;
      fin_stat_q     <= 8'd0;
      pos_q          <= 20'd0;
      prev_len_q     <= 16'd0;
      hdr_idx_q      <= 3'd0;
      rec_len_q      <= 16'd0;
      xfer_idx_q     <= 16'd0;
      idle_cnt_q     <= 3'd0;
      is_wtm_q       <= 1'b0;
      for (int i = 0; i < 6; i++) hdr_q[i] <= 8'd0;
    end else begin
      unload_pulse_q <= 1'b0;

      // Reloading online after an unload clears unloaded_q
      if (!online) begin
        unloaded_q <= 1'b0;
      end

      if (dev_halt_req) begin
        state <= T_IDLE;
      end else begin
        case (state)
          T_IDLE: begin
            if (dev_cmd_valid) begin
              cmd_q      <= dev_cmd_code;
              hdr_idx_q  <= 3'd0;
              xfer_idx_q <= 16'd0;
              idle_cnt_q <= 3'd0;
              is_wtm_q   <= 1'b0;

              // Sense (0x04) works even if not ready
              if (dev_cmd_code == 8'h04) begin
                state <= T_SENSE;
              end else if (!unit_ready) begin
                sense0_q   <= S0_INT_REQ;
                fin_stat_q <= US_CE | US_DE | US_UC;
                state      <= T_FINISH;
              end else begin
                sense0_q  <= 8'd0;
                wr_stat_q <= 1'b0;
                case (dev_cmd_code)
                  8'h03: begin // No-Op
                    fin_stat_q <= US_CE | US_DE;
                    state      <= T_FINISH;
                  end
                  8'h07: begin // Rewind
                    pos_q      <= 20'd0;
                    prev_len_q <= 16'd0;
                    fin_stat_q <= US_CE | US_DE;
                    state      <= T_FINISH;
                  end
                  8'h0F: begin // Rewind and Unload
                    pos_q          <= 20'd0;
                    prev_len_q     <= 16'd0;
                    unloaded_q     <= 1'b1;
                    unload_pulse_q <= 1'b1;
                    fin_stat_q     <= US_CE | US_DE;
                    state          <= T_FINISH;
                  end
                  8'h17: begin // Erase Gap
                    if (!write_ring) begin
                      sense0_q   <= S0_CMD_REJ;
                      fin_stat_q <= US_CE | US_DE | US_UC;
                    end else begin
                      wr_stat_q  <= 1'b1;
                      fin_stat_q <= US_CE | US_DE;
                    end
                    state <= T_FINISH;
                  end
                  8'h01: begin // Write
                    if (!write_ring) begin
                      sense0_q   <= S0_CMD_REJ;
                      fin_stat_q <= US_CE | US_DE | US_UC;
                      state      <= T_FINISH;
                    end else begin
                      wr_stat_q <= 1'b1;
                      state     <= T_WR_DATA;
                    end
                  end
                  8'h1F: begin // Write Tape Mark
                    if (!write_ring) begin
                      sense0_q   <= S0_CMD_REJ;
                      fin_stat_q <= US_CE | US_DE | US_UC;
                      state      <= T_FINISH;
                    end else begin
                      wr_stat_q <= 1'b1;
                      is_wtm_q  <= 1'b1;
                      rec_len_q <= 16'd0;
                      state     <= T_WR_HDR;
                    end
                  end
                  8'h02, 8'h37, 8'h3F: begin // Read Forward, FSB, FSF
                    state <= T_HDR_RD;
                  end
                  8'h0C, 8'h27, 8'h2F: begin // Read Backward, BSB, BSF
                    if (pos_q == 20'd0) begin
                      // Already at Load Point -> Unit Check
                      fin_stat_q <= US_CE | US_DE | US_UC;
                      state      <= T_FINISH;
                    end else begin
                      pos_q <= pos_q - 20'd6 - {4'd0, prev_len_q};
                      state <= T_HDR_RD;
                    end
                  end
                  8'hC3, 8'hD3, 8'hCB, 8'h13, 8'h23, 8'h33,
                  8'h53, 8'h63, 8'h73, 8'h93, 8'hA3, 8'hB3: begin // Set Mode
                    mode_q     <= dev_cmd_code;
                    fin_stat_q <= US_CE | US_DE;
                    state      <= T_FINISH;
                  end
                  default: begin
                    sense0_q   <= S0_CMD_REJ;
                    fin_stat_q <= US_CE | US_DE | US_UC;
                    state      <= T_FINISH;
                  end
                endcase
              end
            end
          end

          T_HDR_RD: begin
            hdr_q[hdr_idx_q] <= tape_rdata;
            if (hdr_idx_q == 3'd5) begin
              hdr_idx_q <= 3'd0;
              state     <= T_HDR_DEC;
            end else begin
              hdr_idx_q <= hdr_idx_q + 3'd1;
            end
          end

          T_HDR_DEC: begin
            case (cmd_q)
              8'h02: begin // Read Forward
                if (hdr_is_tm) begin
                  pos_q      <= pos_q + 20'd6;
                  prev_len_q <= 16'd0;
                  fin_stat_q <= US_CE | US_DE | US_UE;
                  state      <= T_FINISH;
                end else if (hdr_is_eot) begin
                  sense0_q   <= S0_DATA_CK;
                  fin_stat_q <= US_CE | US_DE | US_UC;
                  state      <= T_FINISH;
                end else begin
                  rec_len_q  <= hdr_cur_len;
                  xfer_idx_q <= 16'd0;
                  idle_cnt_q <= 3'd0;
                  state      <= T_RD_DATA;
                end
              end
              8'h0C: begin // Read Backward (pos_q already backed up to block start)
                prev_len_q <= hdr_prev_len;
                if (hdr_is_tm) begin
                  fin_stat_q <= US_CE | US_DE | US_UE;
                  state      <= T_FINISH;
                end else begin
                  rec_len_q  <= hdr_cur_len;
                  xfer_idx_q <= 16'd0;
                  idle_cnt_q <= 3'd0;
                  state      <= T_RD_DATA;
                end
              end
              8'h37: begin // Forward Space Block
                if (hdr_is_tm) begin
                  pos_q      <= pos_q + 20'd6;
                  prev_len_q <= 16'd0;
                  fin_stat_q <= US_CE | US_DE | US_UE;
                  state      <= T_FINISH;
                end else if (hdr_is_eot) begin
                  sense0_q   <= S0_DATA_CK;
                  fin_stat_q <= US_CE | US_DE | US_UC;
                  state      <= T_FINISH;
                end else begin
                  pos_q      <= pos_q + 20'd6 + {4'd0, hdr_cur_len};
                  prev_len_q <= hdr_cur_len;
                  fin_stat_q <= US_CE | US_DE;
                  state      <= T_FINISH;
                end
              end
              8'h3F: begin // Forward Space File
                if (hdr_is_tm) begin
                  pos_q      <= pos_q + 20'd6;
                  prev_len_q <= 16'd0;
                  fin_stat_q <= US_CE | US_DE;
                  state      <= T_FINISH;
                end else if (hdr_is_eot) begin
                  sense0_q   <= S0_DATA_CK;
                  fin_stat_q <= US_CE | US_DE | US_UC;
                  state      <= T_FINISH;
                end else begin
                  pos_q      <= pos_q + 20'd6 + {4'd0, hdr_cur_len};
                  prev_len_q <= hdr_cur_len;
                  hdr_idx_q  <= 3'd0;
                  state      <= T_HDR_RD;
                end
              end
              8'h27: begin // Backspace Block
                prev_len_q <= hdr_prev_len;
                if (hdr_is_tm) begin
                  fin_stat_q <= US_CE | US_DE | US_UE;
                end else begin
                  fin_stat_q <= US_CE | US_DE;
                end
                state <= T_FINISH;
              end
              8'h2F: begin // Backspace File
                prev_len_q <= hdr_prev_len;
                if (hdr_is_tm) begin
                  fin_stat_q <= US_CE | US_DE;
                  state      <= T_FINISH;
                end else if (pos_q == 20'd0) begin
                  fin_stat_q <= US_CE | US_DE | US_UC;
                  state      <= T_FINISH;
                end else begin
                  pos_q     <= pos_q - 20'd6 - {4'd0, hdr_prev_len};
                  hdr_idx_q <= 3'd0;
                  state     <= T_HDR_RD;
                end
              end
              default: begin
                fin_stat_q <= US_CE | US_DE;
                state      <= T_FINISH;
              end
            endcase
          end

          T_RD_DATA: begin
            if (xfer_idx_q < rec_len_q) begin
              if (dev_rd_req && (idle_cnt_q < 3'd6)) begin
                xfer_idx_q <= xfer_idx_q + 16'd1;
                idle_cnt_q <= 3'd0;
              end else if (idle_cnt_q == 3'd6) begin
                // Channel terminated early (CCW count < rec_len_q, e.g. 24-byte Tape IPL):
                // advance past record and signal CE|DE so channel completes cleanly (#19).
                if (cmd_q == 8'h02) begin
                  pos_q      <= pos_q + 20'd6 + {4'd0, rec_len_q};
                  prev_len_q <= rec_len_q;
                end
                fin_stat_q <= US_CE | US_DE;
                state      <= T_FINISH;
              end else begin
                idle_cnt_q <= idle_cnt_q + 3'd1;
              end
            end else begin
              // End of block reached: advance pos_q for Read Forward
              if (cmd_q == 8'h02) begin
                pos_q      <= pos_q + 20'd6 + {4'd0, rec_len_q};
                prev_len_q <= rec_len_q;
              end
              state <= T_IDLE;
            end
          end

          T_WR_DATA: begin
            if (dev_wr_valid) begin
              xfer_idx_q <= xfer_idx_q + 16'd1;
              idle_cnt_q <= 3'd0;
            end else if (idle_cnt_q == 3'd6) begin
              rec_len_q <= xfer_idx_q;
              hdr_idx_q <= 3'd0;
              state     <= T_WR_HDR;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
            end
          end

          T_WR_HDR: begin
            if (hdr_idx_q == 3'd5) begin
              pos_q      <= pos_q + 20'd6 + (is_wtm_q ? 20'd0 : {4'd0, rec_len_q});
              prev_len_q <= is_wtm_q ? 16'd0 : rec_len_q;
              hdr_idx_q  <= 3'd0;
              state      <= T_WR_EOT;
            end else begin
              hdr_idx_q <= hdr_idx_q + 3'd1;
            end
          end

          T_WR_EOT: begin
            if (hdr_idx_q == 3'd5) begin
              hdr_idx_q  <= 3'd0;
              fin_stat_q <= US_CE | US_DE;
              state      <= T_FINISH;
            end else begin
              hdr_idx_q <= hdr_idx_q + 3'd1;
            end
          end

          T_SENSE: begin
            if (hdr_idx_q < 3'd6) begin
              if (dev_rd_req && (idle_cnt_q < 3'd6)) begin
                hdr_idx_q  <= hdr_idx_q + 3'd1;
                idle_cnt_q <= 3'd0;
              end else if (idle_cnt_q == 3'd6) begin
                sense0_q   <= 8'd0;
                fin_stat_q <= US_CE | US_DE;
                state      <= T_FINISH;
              end else begin
                idle_cnt_q <= idle_cnt_q + 3'd1;
              end
            end else begin
              sense0_q <= 8'd0;
              state    <= T_IDLE;
            end
          end

          T_FINISH: begin
            state <= T_IDLE;
          end

          default: state <= T_IDLE;
        endcase
      end
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  wire _unused_ok = &{1'b0, mode_q};
  /* verilator lint_on UNUSEDSIGNAL */

endmodule

`endif
