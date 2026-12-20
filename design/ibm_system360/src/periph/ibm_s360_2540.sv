// IBM 2540 Card Read Punch Adapter (reader 0x00C / punch 0x00D).
//
// Parameterizable for reader (IS_PUNCH=0) or punch (IS_PUNCH=1) (#405).
// Reader mode:
//   - External/host card deck buffer (up to 4 cards of 80 bytes = 320 bytes,
//     loaded via card_wr_en/card_wr_data/card_commit + eof_key).
//   - CCW 0x02 (and any cmd[1:0]==2'b10): reads one 80-byte card; empty deck
//     with eof_key returns CE|DE|UE (Unit Exception = EOF); empty deck without
//     eof_key sets sense 0x40 (Intervention Required) and returns CE|DE|UC.
//   - CCW 0x03 (and cmd[1:0]==2'b11): NOP/Control -> CE|DE.
//   - CCW 0x04: Sense -> returns 1-byte sense and clears it.
// Punch mode (IS_PUNCH=1):
//   - CCW 0x01 (and cmd[1:0]==2'b01): streams up to 80 punched bytes to
//     punch_valid/punch_data and pulses punch_done on card completion.

`ifndef IBM_S360_2540_SV
`define IBM_S360_2540_SV

`timescale 1ns/1ps

module ibm_s360_2540 #(
    parameter bit IS_PUNCH = 1'b0,
    parameter int CARD_LEN = 80
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       sys_reset = 1'b0,

    // Channel device adapter interface
    output logic       dev_ready,
    input  logic       dev_cmd_valid,
    input  logic [7:0] dev_cmd_code,
    input  logic       dev_wr_valid,
    input  logic [7:0] dev_wr_data,
    output logic       dev_wr_ready,
    input  logic       dev_rd_req,
    output logic       dev_rd_valid,
    output logic [7:0] dev_rd_data,
    output logic       dev_rd_eof,
    output logic       dev_done,
    output logic [7:0] dev_status,
    input  logic       dev_halt_req,

    // Host card hopper / punch interface
    input  logic       online,
    input  logic       eof_key,
    input  logic       card_wr_en,
    input  logic [7:0] card_wr_data,
    input  logic       card_commit,
    output logic [2:0] cards_queued,
    output logic       punch_valid,
    output logic [7:0] punch_data,
    output logic       punch_done
);

  `include "ibm_s360_defs.svh"

  localparam int DECK_BYTES = 4 * CARD_LEN;

  typedef enum logic [2:0] {
    P_IDLE   = 3'd0,
    P_READ   = 3'd1,
    P_PUNCH  = 3'd2,
    P_SENSE  = 3'd3,
    P_FINISH = 3'd4
  } p2540_state_e;

  p2540_state_e state;
  logic [7:0] sense_q;
  logic [7:0] fin_stat_q;
  logic [2:0] idle_cnt_q;
  logic       punch_done_q;

  // 4-card circular hopper buffer (reader mode)
  logic [7:0] deck_mem [0:DECK_BYTES-1];
  logic [8:0] wr_pos_q;
  logic [8:0] rd_pos_q;
  logic [6:0] byte_cnt_q;
  logic [2:0] cards_q;
  logic       eof_latched_q;

  assign cards_queued = cards_q;
  assign dev_ready    = IS_PUNCH ? online : (online && ((cards_q != 3'd0) || eof_key || eof_latched_q));
  assign punch_valid  = IS_PUNCH && (state == P_PUNCH) && dev_wr_valid && (byte_cnt_q < CARD_LEN[6:0]);
  assign punch_data   = dev_wr_data;
  assign punch_done   = punch_done_q;

  always_comb begin
    dev_wr_ready = 1'b0;
    dev_rd_valid = 1'b0;
    dev_rd_data  = 8'd0;
    dev_rd_eof   = 1'b0;
    dev_done     = 1'b0;
    dev_status   = fin_stat_q;

    case (state)
      P_READ: begin
        if (byte_cnt_q < CARD_LEN[6:0]) begin
          dev_rd_valid = (idle_cnt_q < 3'd6);
          dev_rd_data  = deck_mem[rd_pos_q];
        end else begin
          dev_rd_eof = 1'b1;
          dev_done   = 1'b1;
          dev_status = US_CE | US_DE;
        end
      end
      P_PUNCH: begin
        dev_wr_ready = (byte_cnt_q < CARD_LEN[6:0]);
      end
      P_SENSE: begin
        dev_rd_valid = 1'b1;
        dev_rd_data  = sense_q | (!dev_ready ? 8'h40 : 8'h00);
      end
      P_FINISH: begin
        dev_done   = 1'b1;
        dev_status = fin_stat_q;
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state         <= P_IDLE;
      sense_q       <= 8'd0;
      fin_stat_q    <= 8'd0;
      idle_cnt_q    <= 3'd0;
      punch_done_q  <= 1'b0;
      wr_pos_q      <= 9'd0;
      rd_pos_q      <= 9'd0;
      byte_cnt_q    <= 7'd0;
      cards_q       <= 3'd0;
      eof_latched_q <= 1'b0;
    end else if (sys_reset) begin
      // System Reset / LOAD resets controller state without emptying hopper (#39).
      // If a card read was in progress, advance rd_pos_q to the next card boundary (#35).
      if (!IS_PUNCH && (state == P_READ) && (byte_cnt_q < CARD_LEN[6:0])) begin
        logic [9:0] rem_pos;
        rem_pos = {1'b0, rd_pos_q} + {3'd0, (CARD_LEN[6:0] - byte_cnt_q)};
        rd_pos_q <= (rem_pos >= DECK_BYTES[9:0]) ? (rem_pos[8:0] - DECK_BYTES[8:0]) : rem_pos[8:0];
      end
      state        <= P_IDLE;
      sense_q      <= 8'd0;
      fin_stat_q   <= 8'd0;
      idle_cnt_q   <= 3'd0;
      punch_done_q <= 1'b0;
      byte_cnt_q   <= 7'd0;
    end else begin
      punch_done_q <= 1'b0;

      if (eof_key) begin
        eof_latched_q <= 1'b1;
      end

      // Host card deck loading
      if (!IS_PUNCH && card_wr_en && (cards_q < 3'd4)) begin
        deck_mem[wr_pos_q] <= card_wr_data;
        wr_pos_q           <= (wr_pos_q == (DECK_BYTES[8:0] - 9'd1)) ? 9'd0 : (wr_pos_q + 9'd1);
      end
      if (!IS_PUNCH && card_commit && (cards_q < 3'd4)) begin
        cards_q <= cards_q + 3'd1;
      end

      if (dev_halt_req) begin
        if (!IS_PUNCH && (state == P_READ) && (byte_cnt_q < CARD_LEN[6:0])) begin
          logic [9:0] rem_pos;
          rem_pos = {1'b0, rd_pos_q} + {3'd0, (CARD_LEN[6:0] - byte_cnt_q)};
          rd_pos_q <= (rem_pos >= DECK_BYTES[9:0]) ? (rem_pos[8:0] - DECK_BYTES[8:0]) : rem_pos[8:0];
        end
        state <= P_IDLE;
      end else begin
        case (state)
          P_IDLE: begin
            if (dev_cmd_valid) begin
              idle_cnt_q <= 3'd0;
              byte_cnt_q <= 7'd0;
              if (dev_cmd_code == 8'h04) begin
                state <= P_SENSE;
              end else if (dev_cmd_code[1:0] == 2'b11) begin
                fin_stat_q <= US_CE | US_DE;
                state      <= P_FINISH;
              end else if (!IS_PUNCH && (dev_cmd_code[1:0] == 2'b10)) begin
                if (cards_q != 3'd0) begin
                  cards_q <= cards_q - 3'd1;
                  state   <= P_READ;
                end else if (eof_key || eof_latched_q) begin
                  eof_latched_q <= 1'b0;
                  fin_stat_q    <= US_CE | US_DE | US_UE; // EOF
                  state         <= P_FINISH;
                end else begin
                  sense_q    <= 8'h40; // Intervention Required
                  fin_stat_q <= US_CE | US_DE | US_UC;
                  state      <= P_FINISH;
                end
              end else if (IS_PUNCH && (dev_cmd_code[1:0] == 2'b01)) begin
                state <= P_PUNCH;
              end else begin
                sense_q    <= 8'h80; // Command Reject
                fin_stat_q <= US_CE | US_DE | US_UC;
                state      <= P_FINISH;
              end
            end
          end

          P_READ: begin
            if (byte_cnt_q < CARD_LEN[6:0]) begin
              if (dev_rd_req && (idle_cnt_q < 3'd6)) begin
                rd_pos_q   <= (rd_pos_q == (DECK_BYTES[8:0] - 9'd1)) ? 9'd0 : (rd_pos_q + 9'd1);
                byte_cnt_q <= byte_cnt_q + 7'd1;
                idle_cnt_q <= 3'd0;
              end else if (idle_cnt_q == 3'd6) begin
                // Channel terminated read early (e.g. 24-byte Card IPL): advance past remaining columns
                rd_pos_q   <= (rd_pos_q == (DECK_BYTES[8:0] - 9'd1)) ? 9'd0 : (rd_pos_q + 9'd1);
                byte_cnt_q <= byte_cnt_q + 7'd1;
              end else begin
                idle_cnt_q <= idle_cnt_q + 3'd1;
              end
            end else begin
              state <= P_IDLE;
            end
          end

          P_PUNCH: begin
            if (dev_wr_valid && (byte_cnt_q < CARD_LEN[6:0])) begin
              byte_cnt_q <= byte_cnt_q + 7'd1;
              idle_cnt_q <= 3'd0;
            end else if ((byte_cnt_q == CARD_LEN[6:0]) || (idle_cnt_q == 3'd6)) begin
              punch_done_q <= 1'b1;
              fin_stat_q   <= US_CE | US_DE;
              state        <= P_FINISH;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
            end
          end

          P_SENSE: begin
            if (dev_rd_req) begin
              sense_q    <= 8'd0;
              fin_stat_q <= US_CE | US_DE;
              state      <= P_FINISH;
            end
          end

          P_FINISH: state <= P_IDLE;

          default: state <= P_IDLE;
        endcase
      end
    end
  end

endmodule

`endif
