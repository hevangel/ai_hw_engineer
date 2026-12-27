// IBM 2702 Transmission Control Unit & IBM 2741 Communications Terminal Adapter
// (default Channel 0 Multiplexer subchannel address 0x040; #409).
//
// Reference:
//   - IBM 2702 Transmission Control Component Description (Form A22-6846)
//   - IBM 2741 Communications Terminal (Form GA24-3415)
//
// Supported S/360 2702 CCW commands:
//   0x27  Enable       -> answers/enables line (line_enabled=1), CE|DE
//   0x2F  Disable      -> drops line (line_enabled=0), CE|DE
//   0x14  Prepare      -> monitors enabled line for 2741 ATTN key -> ATTN|CE|DE
//   0x01  Write        -> streams bytes to 2741 printer, pulses tx_eob at end
//   0x09  Write Break  -> streams bytes to 2741 printer, pulses tx_break at end
//   0x02  Read         -> unlocks 2741 keyboard, reads line until EOB or ATTN
//   0x03  No-Op        -> immediate CE|DE
//   0x04  Sense        -> returns 1-byte 2702 sense (works even when offline)
//   other              -> Command Reject (sense 0x80, CE|DE|UC)

`ifndef IBM_S360_2702_SV
`define IBM_S360_2702_SV

`timescale 1ns/1ps

module ibm_s360_2702 #(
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

    // 2702 / 2741 terminal interface
    input  logic       online,        // 2741 power + dataset present
    output logic       line_enabled,  // 2702 line enabled (DTR)
    output logic       kbd_unlocked,  // 2741 keyboard unlock solenoid
    output logic       tx_valid,
    output logic [7:0] tx_data,
    output logic       tx_eob,        // end-of-block / Circle-D turnaround pulse
    output logic       tx_break,      // line break pulse (Write Break 0x09)
    input  logic       rx_push,       // host pushes 2741 input byte
    input  logic [7:0] rx_data,
    input  logic       rx_eob,        // host commits 2741 input line (Return/EOB)
    input  logic       attn_key       // 2741 ATTN key pulse
);

  `include "ibm_s360_defs.svh"

  localparam logic [7:0] CMD_WRITE   = 8'h01;
  localparam logic [7:0] CMD_READ    = 8'h02;
  localparam logic [7:0] CMD_NOP     = 8'h03;
  localparam logic [7:0] CMD_SENSE   = 8'h04;
  localparam logic [7:0] CMD_WR_BRK  = 8'h09;
  localparam logic [7:0] CMD_PREPARE = 8'h14;
  localparam logic [7:0] CMD_ENABLE  = 8'h27;
  localparam logic [7:0] CMD_DISABLE = 8'h2F;

  // 2702 Sense byte bits (A22-6846):
  localparam logic [7:0] SNS_CMD_REJ = 8'h80; // Command Reject
  localparam logic [7:0] SNS_INT_REQ = 8'h40; // Intervention Required

  typedef enum logic [2:0] {
    T_IDLE    = 3'd0,
    T_WRITE   = 3'd1,
    T_READ    = 3'd2,
    T_PREPARE = 3'd3,
    T_SENSE   = 3'd4,
    T_FINISH  = 3'd5
  } t2702_state_e;

  t2702_state_e state;
  logic [7:0] cmd_q;
  logic [7:0] sense_q;
  logic [7:0] fin_stat_q;
  logic [2:0] idle_cnt_q;
  logic       line_enabled_q;
  logic       tx_eob_q;
  logic       tx_break_q;
  logic       attn_key_d;
  logic       attn_pend_q;
  logic       attn_rise;

  assign attn_rise = attn_key && !attn_key_d;

  // 2741 keyboard input buffer (committed by rx_eob)
  logic [7:0] rx_mem [0:RX_DEPTH-1];
  logic [6:0] rx_wr_ptr_q;
  logic [6:0] rx_rd_ptr_q;
  logic       rx_line_ready_q;

  assign dev_ready    = online;
  assign line_enabled = line_enabled_q && online;
  assign kbd_unlocked = (state == T_READ) && line_enabled_q && online;
  assign tx_valid     = (state == T_WRITE) && dev_wr_valid;
  assign tx_data      = dev_wr_data;
  assign tx_eob       = tx_eob_q;
  assign tx_break     = tx_break_q;

  always_comb begin
    dev_wr_ready = 1'b0;
    dev_rd_valid = 1'b0;
    dev_rd_data  = 8'd0;
    dev_rd_eof   = 1'b0;
    dev_done     = 1'b0;
    dev_status   = fin_stat_q;

    case (state)
      T_WRITE: begin
        dev_wr_ready = 1'b1;
      end
      T_READ: begin
        if (online && line_enabled_q && !attn_pend_q && !attn_rise && rx_line_ready_q) begin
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
      T_SENSE: begin
        dev_rd_valid = 1'b1;
        dev_rd_data  = sense_q | ((!online || !line_enabled_q) ? SNS_INT_REQ : 8'h00);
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
      state           <= T_IDLE;
      cmd_q           <= 8'd0;
      sense_q         <= 8'd0;
      fin_stat_q      <= US_CE | US_DE;
      idle_cnt_q      <= 3'd0;
      line_enabled_q  <= 1'b0;
      tx_eob_q        <= 1'b0;
      tx_break_q      <= 1'b0;
      attn_key_d      <= 1'b0;
      attn_pend_q     <= 1'b0;
      rx_wr_ptr_q     <= 7'd0;
      rx_rd_ptr_q     <= 7'd0;
      rx_line_ready_q <= 1'b0;
    end else begin
      tx_eob_q   <= 1'b0;
      tx_break_q <= 1'b0;
      attn_key_d <= attn_key;

      // Drop line enable if terminal goes offline
      if (!online) begin
        line_enabled_q <= 1'b0;
      end

      // Latch rising edge of 2741 ATTN key while online & enabled
      if (attn_rise && online && line_enabled_q) begin
        attn_pend_q <= 1'b1;
      end

      // Host 2741 keyboard RX push/commit
      if (rx_push && !rx_line_ready_q && (rx_wr_ptr_q < 7'(RX_DEPTH))) begin
        rx_mem[rx_wr_ptr_q[5:0]] <= rx_data;
        rx_wr_ptr_q              <= rx_wr_ptr_q + 7'd1;
      end
      if (rx_eob && !rx_line_ready_q) begin
        rx_line_ready_q <= 1'b1;
      end

      if (dev_halt_req) begin
        state           <= T_IDLE;
        idle_cnt_q      <= 3'd0;
        rx_wr_ptr_q     <= 7'd0;
        rx_rd_ptr_q     <= 7'd0;
        rx_line_ready_q <= 1'b0;
      end else begin
        case (state)
          T_IDLE: begin
            idle_cnt_q <= 3'd0;
            if (dev_cmd_valid) begin
              cmd_q <= dev_cmd_code;
              case (dev_cmd_code)
                CMD_SENSE: begin
                  state <= T_SENSE;
                end
                CMD_NOP: begin
                  sense_q    <= 8'd0;
                  fin_stat_q <= US_CE | US_DE;
                  state      <= T_FINISH;
                end
                CMD_ENABLE: begin
                  if (!online) begin
                    sense_q    <= SNS_INT_REQ;
                    fin_stat_q <= US_CE | US_DE | US_UC;
                  end else begin
                    line_enabled_q <= 1'b1;
                    sense_q        <= 8'd0;
                    fin_stat_q     <= US_CE | US_DE;
                  end
                  state <= T_FINISH;
                end
                CMD_DISABLE: begin
                  line_enabled_q <= 1'b0;
                  attn_pend_q    <= 1'b0;
                  sense_q        <= 8'd0;
                  fin_stat_q     <= US_CE | US_DE;
                  state          <= T_FINISH;
                end
                CMD_WRITE, CMD_WR_BRK: begin
                  if (!online || !line_enabled_q) begin
                    sense_q    <= SNS_INT_REQ;
                    fin_stat_q <= US_CE | US_DE | US_UC;
                    state      <= T_FINISH;
                  end else begin
                    sense_q    <= 8'd0;
                    idle_cnt_q <= 3'd0;
                    state      <= T_WRITE;
                  end
                end
                CMD_READ: begin
                  if (!online || !line_enabled_q) begin
                    sense_q    <= SNS_INT_REQ;
                    fin_stat_q <= US_CE | US_DE | US_UC;
                    state      <= T_FINISH;
                  end else begin
                    sense_q    <= 8'd0;
                    idle_cnt_q <= 3'd0;
                    state      <= T_READ;
                  end
                end
                CMD_PREPARE: begin
                  if (!online || !line_enabled_q) begin
                    sense_q    <= SNS_INT_REQ;
                    fin_stat_q <= US_CE | US_DE | US_UC;
                    state      <= T_FINISH;
                  end else begin
                    sense_q <= 8'd0;
                    state   <= T_PREPARE;
                  end
                end
                default: begin
                  sense_q    <= SNS_CMD_REJ;
                  fin_stat_q <= US_CE | US_DE | US_UC;
                  state      <= T_FINISH;
                end
              endcase
            end
          end

          T_WRITE: begin
            if (!online || !line_enabled_q) begin
              sense_q    <= SNS_INT_REQ;
              fin_stat_q <= US_CE | US_DE | US_UC;
              state      <= T_FINISH;
            end else if (dev_wr_valid) begin
              idle_cnt_q <= 3'd0;
            end else if (idle_cnt_q == 3'd6) begin
              tx_eob_q   <= (cmd_q == CMD_WRITE);
              tx_break_q <= (cmd_q == CMD_WR_BRK);
              fin_stat_q <= US_CE | US_DE;
              state      <= T_FINISH;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
            end
          end

          T_READ: begin
            if (!online || !line_enabled_q) begin
              sense_q    <= SNS_INT_REQ;
              fin_stat_q <= US_CE | US_DE | US_UC;
              state      <= T_FINISH;
            end else if (attn_pend_q || attn_rise) begin
              attn_pend_q     <= 1'b0;
              rx_wr_ptr_q     <= 7'd0;
              rx_rd_ptr_q     <= 7'd0;
              rx_line_ready_q <= 1'b0;
              fin_stat_q      <= US_ATTN | US_CE | US_DE;
              state           <= T_FINISH;
            end else if (rx_line_ready_q) begin
              if (rx_rd_ptr_q < rx_wr_ptr_q) begin
                if (dev_rd_req) begin
                  rx_rd_ptr_q <= rx_rd_ptr_q + 7'd1;
                  idle_cnt_q  <= 3'd0;
                end else if (idle_cnt_q == 3'd6) begin
                  // Channel stopped requesting (short CCW count): discard rest of line
                  rx_wr_ptr_q     <= 7'd0;
                  rx_rd_ptr_q     <= 7'd0;
                  rx_line_ready_q <= 1'b0;
                  fin_stat_q      <= US_CE | US_DE;
                  state           <= T_FINISH;
                end else begin
                  idle_cnt_q <= idle_cnt_q + 3'd1;
                end
              end else begin
                rx_wr_ptr_q     <= 7'd0;
                rx_rd_ptr_q     <= 7'd0;
                rx_line_ready_q <= 1'b0;
                state           <= T_IDLE;
              end
            end
          end

          T_PREPARE: begin
            if (!online || !line_enabled_q) begin
              sense_q    <= SNS_INT_REQ;
              fin_stat_q <= US_CE | US_DE | US_UC;
              state      <= T_FINISH;
            end else if (attn_pend_q || attn_rise) begin
              attn_pend_q <= 1'b0;
              fin_stat_q  <= US_ATTN | US_CE | US_DE;
              state       <= T_FINISH;
            end
          end

          T_SENSE: begin
            if (dev_rd_req) begin
              sense_q    <= 8'd0;
              fin_stat_q <= US_CE | US_DE;
              state      <= T_FINISH;
            end else if (idle_cnt_q == 3'd6) begin
              fin_stat_q <= US_CE | US_DE;
              state      <= T_FINISH;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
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

endmodule

`endif
