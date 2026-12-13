// IBM 1052 Printer-Keyboard Operator Console Adapter (default unit 0x01F).
//
// Supported S/360 CCW commands (#404):
//   0x01  Write (no carrier return)  -> streams EBCDIC bytes to tx_valid/tx_data
//   0x09  Write with Auto CR         -> streams EBCDIC bytes, pulses tx_cr at end
//   0x0A  Read Inquiry               -> streams operator RX FIFO bytes to channel
//   0x0B  Audible Alarm              -> pulses alarm_pulse
//   0x03  No-Op                      -> immediate CE|DE
//   0x04  Sense                      -> returns 1-byte sense and clears it
//   other                            -> Command Reject (sense 0x80, CE|DE|UC)

`ifndef IBM_S360_1052_SV
`define IBM_S360_1052_SV

`timescale 1ns/1ps

module ibm_s360_1052 #(
    parameter int RX_DEPTH = 64
) (
    input  logic       clk,
    input  logic       rst_n,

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

    // Host console interface
    input  logic       online,
    output logic       tx_valid,
    output logic [7:0] tx_data,
    output logic       tx_cr,
    output logic       alarm_pulse,
    output logic       proceed_lamp,
    input  logic       rx_push,
    input  logic [7:0] rx_data,
    input  logic       rx_commit
);

  `include "ibm_s360_defs.svh"

  typedef enum logic [2:0] {
    C_IDLE   = 3'd0,
    C_WRITE  = 3'd1,
    C_READ   = 3'd2,
    C_SENSE  = 3'd3,
    C_FINISH = 3'd4
  } c1052_state_e;

  c1052_state_e state;
  logic [7:0] cmd_q;
  logic [7:0] sense_q;
  logic [7:0] fin_stat_q;
  logic [2:0] idle_cnt_q;
  logic       tx_cr_q;
  logic       alarm_q;

  // Simple operator keyboard input buffer (EBCDIC line committed by rx_commit)
  logic [7:0] rx_mem [0:RX_DEPTH-1];
  logic [6:0] rx_wr_ptr_q;
  logic [6:0] rx_rd_ptr_q;
  logic       rx_line_ready_q;

  assign dev_ready    = online;
  assign proceed_lamp = (state == C_READ);
  assign tx_valid     = (state == C_WRITE) && dev_wr_valid;
  assign tx_data      = dev_wr_data;
  assign tx_cr        = tx_cr_q;
  assign alarm_pulse  = alarm_q;

  always_comb begin
    dev_wr_ready = 1'b0;
    dev_rd_valid = 1'b0;
    dev_rd_data  = 8'd0;
    dev_rd_eof   = 1'b0;
    dev_done     = 1'b0;
    dev_status   = fin_stat_q;

    case (state)
      C_WRITE: begin
        dev_wr_ready = 1'b1;
      end
      C_READ: begin
        if (rx_line_ready_q) begin
          if (rx_rd_ptr_q < rx_wr_ptr_q) begin
            dev_rd_valid = (idle_cnt_q < 3'd6);
            dev_rd_data  = rx_mem[rx_rd_ptr_q[5:0]];
          end else begin
            dev_rd_eof = 1'b1;
            dev_done   = 1'b1;
            dev_status = US_CE | US_DE;
          end
        end
      end
      C_SENSE: begin
        dev_rd_valid = 1'b1;
        dev_rd_data  = sense_q | (!online ? 8'h40 : 8'h00);
      end
      C_FINISH: begin
        dev_done   = 1'b1;
        dev_status = fin_stat_q;
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state           <= C_IDLE;
      cmd_q           <= 8'd0;
      sense_q         <= 8'd0;
      fin_stat_q      <= 8'd0;
      idle_cnt_q      <= 3'd0;
      tx_cr_q         <= 1'b0;
      alarm_q         <= 1'b0;
      rx_wr_ptr_q     <= 7'd0;
      rx_rd_ptr_q     <= 7'd0;
      rx_line_ready_q <= 1'b0;
    end else begin
      tx_cr_q <= 1'b0;
      alarm_q <= 1'b0;

      // Host keyboard line loading
      if (rx_push && !rx_line_ready_q && (rx_wr_ptr_q < RX_DEPTH[6:0])) begin
        rx_mem[rx_wr_ptr_q[5:0]] <= rx_data;
        rx_wr_ptr_q              <= rx_wr_ptr_q + 7'd1;
      end
      if (rx_commit) begin
        rx_line_ready_q <= 1'b1;
      end

      if (dev_halt_req) begin
        if (state == C_READ) begin
          rx_wr_ptr_q     <= 7'd0;
          rx_rd_ptr_q     <= 7'd0;
          rx_line_ready_q <= 1'b0;
        end
        state <= C_IDLE;
      end else begin
        case (state)
          C_IDLE: begin
            if (dev_cmd_valid) begin
              cmd_q      <= dev_cmd_code;
              idle_cnt_q <= 3'd0;
              case (dev_cmd_code)
                8'h01, 8'h09: state <= C_WRITE;
                8'h0A:        state <= C_READ;
                8'h0B: begin
                  alarm_q    <= 1'b1;
                  fin_stat_q <= US_CE | US_DE;
                  state      <= C_FINISH;
                end
                8'h03: begin
                  fin_stat_q <= US_CE | US_DE;
                  state      <= C_FINISH;
                end
                8'h04: begin
                  state <= C_SENSE;
                end
                default: begin
                  sense_q    <= 8'h80; // Command Reject
                  fin_stat_q <= US_CE | US_DE | US_UC;
                  state      <= C_FINISH;
                end
              endcase
            end
          end

          C_WRITE: begin
            if (dev_wr_valid) begin
              idle_cnt_q <= 3'd0;
            end else if (idle_cnt_q == 3'd6) begin
              if (cmd_q == 8'h09) begin
                tx_cr_q <= 1'b1;
              end
              fin_stat_q <= US_CE | US_DE;
              state      <= C_FINISH;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
            end
          end

          C_READ: begin
            if (rx_line_ready_q) begin
              if (rx_rd_ptr_q < rx_wr_ptr_q) begin
                if (dev_rd_req && (idle_cnt_q < 3'd6)) begin
                  rx_rd_ptr_q <= rx_rd_ptr_q + 7'd1;
                  idle_cnt_q  <= 3'd0;
                end else if (idle_cnt_q == 3'd6) begin
                  // Channel stopped reading early (CCW count < line length): discard rest and finish
                  rx_wr_ptr_q     <= 7'd0;
                  rx_rd_ptr_q     <= 7'd0;
                  rx_line_ready_q <= 1'b0;
                  fin_stat_q      <= US_CE | US_DE;
                  state           <= C_FINISH;
                end else begin
                  idle_cnt_q <= idle_cnt_q + 3'd1;
                end
              end else begin
                rx_wr_ptr_q     <= 7'd0;
                rx_rd_ptr_q     <= 7'd0;
                rx_line_ready_q <= 1'b0;
                state           <= C_IDLE;
              end
            end
          end

          C_SENSE: begin
            if (dev_rd_req) begin
              sense_q    <= 8'd0;
              fin_stat_q <= US_CE | US_DE;
              state      <= C_FINISH;
            end
          end

          C_FINISH: begin
            state <= C_IDLE;
          end

          default: state <= C_IDLE;
        endcase
      end
    end
  end

endmodule

`endif
